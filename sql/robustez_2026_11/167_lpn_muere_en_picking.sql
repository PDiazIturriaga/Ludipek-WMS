-- =====================================================================
-- 167 · EL LPN MUERE EN PICKING
-- ---------------------------------------------------------------------
-- Regla: en una ubicación de picking (nivel 01 de los racks, ESTANTE-GIWI,
-- FARMACIA, estantes de Perú y Temuco, ZONA-PICKING) el stock queda solo por
-- SKU + lote + cantidad, SIN LPN. El LPN sigue vivo en la reserva (altura)
-- con su saldo.
--
-- Por qué: al bajar cajas de un pallet a picking, la fila de picking
-- conservaba el LPN. Así el mismo LPN figuraba en dos ubicaciones y el módulo
-- de etiquetas (y otras consultas) sumaba picking + altura.
--
-- Qué hace:
--   1. Bitácora wms_lpn_cerrados_picking: qué LPN, qué SKU/lote, cuánto, dónde y
--      cuándo se cerró en picking. El kardex (historial_movimientos) ya guarda
--      cada bajada con su LPN de origen y no se toca.
--   2. wms_sumar_en_ubicacion: al entrar stock a picking, quita el LPN y lo junta
--      con la misma fila SKU + lote (no se crean filas repetidas).
--   3. Trigger de normalización: red de seguridad; nada queda con LPN en picking.
--   4. wms_registrar_conteo: el cíclico en picking cuenta por SKU + lote.
--   5. wms_consolidar_picking (PC): mueve con la misma regla.
--   6. Limpieza de lo que hoy hay en picking con LPN: junta las filas por
--      ubicación + SKU + lote, deja el LPN en la bitácora y verifica que las
--      unidades totales de picking no cambien. No escribe kardex (no cambia
--      ninguna cantidad).
--
-- Ejecutar completo, sin seleccionar texto. Todo o nada.
-- =====================================================================
begin;

-- ------------------------------------------------------------------ 1. bitácora
create table if not exists public.wms_lpn_cerrados_picking (
  id          bigserial primary key,
  bodega      text,
  ubicacion   text,
  lpn         text,
  sku         text,
  lote        text,
  vencimiento text,
  cajas       integer,
  unidades    integer,
  motivo      text,
  usuario     text,
  cerrado_en  timestamptz not null default now()
);
create index if not exists idx_lpn_cerrados_picking_lpn on public.wms_lpn_cerrados_picking (bodega, lpn);
alter table public.wms_lpn_cerrados_picking enable row level security;
drop policy if exists lpn_cerrados_lectura on public.wms_lpn_cerrados_picking;
create policy lpn_cerrados_lectura on public.wms_lpn_cerrados_picking for select to anon, authenticated using (true);
revoke insert, update, delete, truncate on public.wms_lpn_cerrados_picking from anon, authenticated;

-- ¿Esta ubicación es de picking (sin LPN)?
create or replace function public.wms_ubicacion_sin_lpn(p text)
returns boolean language sql immutable as $$
  select public.wms_es_ubicacion_picking(p) or upper(btrim(coalesce(p, ''))) = 'ZONA-PICKING';
$$;

create or replace function public.wms_registrar_lpn_cerrado(
  p_bodega text, p_ubicacion text, p_lpn text, p_sku text, p_lote text, p_venc text,
  p_cajas integer, p_unidades integer, p_motivo text)
returns void language sql security definer set search_path = public as $$
  insert into public.wms_lpn_cerrados_picking (bodega, ubicacion, lpn, sku, lote, vencimiento, cajas, unidades, motivo, usuario)
  select p_bodega, upper(btrim(p_ubicacion)), upper(btrim(p_lpn)), p_sku, p_lote, p_venc, coalesce(p_cajas, 0), coalesce(p_unidades, 0),
         p_motivo, coalesce(nullif(current_setting('wms.usuario', true), ''), 'SISTEMA')
   where nullif(btrim(coalesce(p_lpn, '')), '') is not null;
$$;
revoke all on function public.wms_registrar_lpn_cerrado(text, text, text, text, text, text, integer, integer, text) from public, anon, authenticated;
grant execute on function public.wms_registrar_lpn_cerrado(text, text, text, text, text, text, integer, integer, text) to service_role;
grant execute on function public.wms_ubicacion_sin_lpn(text) to anon, authenticated, service_role;

-- ------------------------------------------------------------------ 6. limpieza (antes de cambiar el trigger)
do $$
declare
  v_filas int;
  v_grupos int := 0;
  v_antes bigint;
  v_despues bigint;
  v_cajas_antes bigint;
  v_cajas_despues bigint;
  g record;
  v_keep bigint;
  v_cajas int;
  v_unid int;
  v_venc text;
begin
  select count(*) into v_filas from public.bodega_inventario_ubicacion
   where lpn is not null and public.wms_ubicacion_sin_lpn(codigo_ubicacion);
  if v_filas > 5000 then
    raise exception '167: % filas de picking con LPN; es más de lo esperado. No se cambió nada.', v_filas;
  end if;
  select coalesce(sum(cantidad_unidades), 0), coalesce(sum(coalesce(cajas, 0)), 0) into v_antes, v_cajas_antes
    from public.bodega_inventario_ubicacion where public.wms_ubicacion_sin_lpn(codigo_ubicacion);

  -- el registro de cada LPN que había en picking
  insert into public.wms_lpn_cerrados_picking (bodega, ubicacion, lpn, sku, lote, vencimiento, cajas, unidades, motivo, usuario)
  select bodega, codigo_ubicacion, lpn, sku, lote, fecha_vencimiento_cl, coalesce(cajas, 0), cantidad_unidades, 'LIMPIEZA_167', 'SCRIPT_167'
    from public.bodega_inventario_ubicacion
   where lpn is not null and public.wms_ubicacion_sin_lpn(codigo_ubicacion);

  for g in
    select bodega, codigo_ubicacion, sku, lote
      from public.bodega_inventario_ubicacion
     where public.wms_ubicacion_sin_lpn(codigo_ubicacion)
     group by bodega, codigo_ubicacion, sku, lote
    having bool_or(lpn is not null)
  loop
    -- se queda la fila sin LPN si ya existe; si no, la más antigua
    select id into v_keep from public.bodega_inventario_ubicacion
     where bodega is not distinct from g.bodega and codigo_ubicacion = g.codigo_ubicacion
       and sku = g.sku and lote is not distinct from g.lote
     order by (lpn is not null), id limit 1;
    select sum(coalesce(cajas, 0)), sum(cantidad_unidades) into v_cajas, v_unid
      from public.bodega_inventario_ubicacion
     where bodega is not distinct from g.bodega and codigo_ubicacion = g.codigo_ubicacion
       and sku = g.sku and lote is not distinct from g.lote;
    -- vencimiento: el más próximo (FEFO conservador)
    select fecha_vencimiento_cl into v_venc from public.bodega_inventario_ubicacion
     where bodega is not distinct from g.bodega and codigo_ubicacion = g.codigo_ubicacion
       and sku = g.sku and lote is not distinct from g.lote
       and public.wms_fecha_desde_texto(fecha_vencimiento_cl) is not null
     order by public.wms_fecha_desde_texto(fecha_vencimiento_cl) limit 1;
    delete from public.bodega_inventario_ubicacion
     where bodega is not distinct from g.bodega and codigo_ubicacion = g.codigo_ubicacion
       and sku = g.sku and lote is not distinct from g.lote and id <> v_keep;
    update public.bodega_inventario_ubicacion
       set lpn = null, cajas = v_cajas, cantidad_unidades = v_unid,
           fecha_vencimiento_cl = coalesce(v_venc, fecha_vencimiento_cl), auditor = 'SCRIPT_167', fecha = now()::text
     where id = v_keep;
    v_grupos := v_grupos + 1;
  end loop;

  select coalesce(sum(cantidad_unidades), 0), coalesce(sum(coalesce(cajas, 0)), 0) into v_despues, v_cajas_despues
    from public.bodega_inventario_ubicacion where public.wms_ubicacion_sin_lpn(codigo_ubicacion);
  if v_despues <> v_antes or v_cajas_despues <> v_cajas_antes then
    raise exception '167: las unidades de picking cambiaron (% -> % UN, % -> % cajas). No se cambió nada.',
      v_antes, v_despues, v_cajas_antes, v_cajas_despues;
  end if;
  if exists (select 1 from public.bodega_inventario_ubicacion where lpn is not null and public.wms_ubicacion_sin_lpn(codigo_ubicacion)) then
    raise exception '167: quedaron filas de picking con LPN. No se cambió nada.';
  end if;
  raise notice '167 limpieza: % filas de picking tenían LPN; % ubicación+SKU+lote ajustadas; % UN en picking (sin cambio)',
    v_filas, v_grupos, v_despues;
end $$;

-- ------------------------------------------------------------------ 2-5. reglas en las funciones
-- Parche por patrón: tolera saltos de línea de Windows (\r\n) y espacios distintos.
-- Si el patrón no aparece exactamente una vez, se anula todo y el error muestra el texto real.
create or replace function pg_temp.wms167_parche(p_def text, p_patron text, p_agregar text, p_nombre text, p_reemplazar boolean default false)
returns text language plpgsql as $f$
declare
  v_n int;
  v_pos int;
begin
  select count(*) into v_n from regexp_matches(p_def, p_patron, 'g');
  if v_n <> 1 then
    v_pos := greatest(coalesce(nullif(position('begin' in lower(p_def)), 0), 1) - 150, 1);
    raise exception '167: en % el patrón aparece % veces (se esperaba 1). No se cambió nada. Texto actual: %',
      p_nombre, v_n, left(regexp_replace(substr(p_def, v_pos), '\s+', ' ', 'g'), 700);
  end if;
  if p_reemplazar then
    return regexp_replace(p_def, p_patron, p_agregar);
  end if;
  return regexp_replace(p_def, '(' || p_patron || ')', '\1' || p_agregar);
end $f$;

do $do$
declare
  v_def text;
begin
  -- 2. wms_sumar_en_ubicacion
  v_def := replace(pg_get_functiondef('public.wms_sumar_en_ubicacion(text, text, text, text, text, text, integer, integer)'::regprocedure), E'\r', '');
  if position('wms_ubicacion_sin_lpn' in v_def) = 0 then
    if v_def !~ 'v_lpn\s+text' then
      raise exception '167: wms_sumar_en_ubicacion no tiene la variable v_lpn. No se cambió nada. Texto: %',
        left(regexp_replace(v_def, '\s+', ' ', 'g'), 900);
    end if;
    v_def := pg_temp.wms167_parche(v_def,
      'if\s+coalesce\(\s*p_unidades\s*,\s*0\s*\)\s*<=\s*0\s+then\s+return\s+null\s*;\s*end\s+if\s*;',
      E'\n  -- Script 167: en picking el LPN muere; queda solo SKU + lote (el kardex guarda el LPN de origen)\n'
      || E'  if v_lpn is not null and public.wms_ubicacion_sin_lpn(p_ubicacion) then\n'
      || E'    perform public.wms_registrar_lpn_cerrado(p_bodega, p_ubicacion, v_lpn, p_sku, v_lote, p_venc_cl, p_cajas, p_unidades, ''ENTRADA_A_PICKING'');\n'
      || E'    v_lpn := null;\n'
      || E'  end if;',
      'wms_sumar_en_ubicacion');
    execute v_def;
  end if;

  -- 3. trigger de normalización del inventario
  v_def := replace(pg_get_functiondef('public.wms_trg_inventario_normalizar()'::regprocedure), E'\r', '');
  if position('wms_ubicacion_sin_lpn' in v_def) = 0 then
    v_def := pg_temp.wms167_parche(v_def,
      'new\.lpn\s*:=\s*nullif\([^;]*\)\s*;',
      E'\n  -- Script 167: en picking no hay LPN\n'
      || E'  if new.lpn is not null and public.wms_ubicacion_sin_lpn(new.codigo_ubicacion) then\n'
      || E'    perform public.wms_registrar_lpn_cerrado(new.bodega, new.codigo_ubicacion, new.lpn, new.sku, new.lote,\n'
      || E'                                             new.fecha_vencimiento_cl, new.cajas, new.cantidad_unidades, ''ENTRADA_A_PICKING'');\n'
      || E'    new.lpn := null;\n'
      || E'  end if;',
      'wms_trg_inventario_normalizar');
    execute v_def;
  end if;

  -- 4. wms_registrar_conteo (cíclico)
  v_def := replace(pg_get_functiondef('public.wms_registrar_conteo(text, text, text, text, text, text, integer, text, bigint, text)'::regprocedure), E'\r', '');
  if position('wms_ubicacion_sin_lpn' in v_def) = 0 then
    v_def := pg_temp.wms167_parche(v_def,
      'v_unid\s*:=\s*p_cajas\s*\*\s*v_mult\s*;',
      E'\n  -- Script 167: en picking el conteo es por SKU + lote (sin LPN)\n'
      || E'  if public.wms_ubicacion_sin_lpn(v_ubic) then v_lpn := null; end if;',
      'wms_registrar_conteo');
    execute v_def;
  end if;

  -- 5. wms_consolidar_picking (PC: picking fuera de lugar)
  if to_regprocedure('public.wms_consolidar_picking(text, bigint[], text)') is not null then
    v_def := replace(pg_get_functiondef('public.wms_consolidar_picking(text, bigint[], text)'::regprocedure), E'\r', '');
    if position('wms_sumar_en_ubicacion' in v_def) = 0 then
      v_def := pg_temp.wms167_parche(v_def,
        'update\s+(public\.)?bodega_inventario_ubicacion\s+set\s+codigo_ubicacion\s*=\s*r\.ubicacion_asignada\s*,\s*updated_at\s*=\s*now\(\)\s+where\s+id\s*=\s*r\.id\s+and\s+cantidad_unidades\s*>\s*0\s*;',
        E'-- Script 167: se mueve con sumar para juntarlo con el mismo SKU + lote de picking (sin LPN)\n'
        || E'    delete from bodega_inventario_ubicacion where id = r.id and cantidad_unidades > 0 returning * into v_mov;\n'
        || E'    if v_mov.id is not null then\n'
        || E'      perform public.wms_sumar_en_ubicacion(v_mov.bodega, upper(btrim(r.ubicacion_asignada)), v_mov.sku, v_mov.lote, v_mov.lpn,\n'
        || E'                                            v_mov.fecha_vencimiento_cl, coalesce(v_mov.cajas, 0), v_mov.cantidad_unidades);\n'
        || E'    end if;',
        'wms_consolidar_picking', true);
      v_def := pg_temp.wms167_parche(v_def, '\mr\s+record\s*;', E'\n  v_mov record;', 'wms_consolidar_picking (declaración)');
      execute v_def;
    end if;
  end if;
end $do$;

notify pgrst, 'reload schema';
commit;

-- ------------------------------------------------------------------ verificación (todo debe dar true)
select json_build_object(
  'sumar_sin_lpn_en_picking', position('wms_ubicacion_sin_lpn' in pg_get_functiondef('public.wms_sumar_en_ubicacion(text, text, text, text, text, text, integer, integer)'::regprocedure)) > 0,
  'trigger_sin_lpn_en_picking', position('wms_ubicacion_sin_lpn' in pg_get_functiondef('public.wms_trg_inventario_normalizar()'::regprocedure)) > 0,
  'ciclico_sin_lpn_en_picking', position('wms_ubicacion_sin_lpn' in pg_get_functiondef('public.wms_registrar_conteo(text, text, text, text, text, text, integer, text, bigint, text)'::regprocedure)) > 0,
  'consolidar_usa_sumar', to_regprocedure('public.wms_consolidar_picking(text, bigint[], text)') is null
                          or position('wms_sumar_en_ubicacion' in pg_get_functiondef('public.wms_consolidar_picking(text, bigint[], text)'::regprocedure)) > 0,
  'picking_sin_lpn', not exists (select 1 from public.bodega_inventario_ubicacion where lpn is not null and public.wms_ubicacion_sin_lpn(codigo_ubicacion)),
  'lpn_cerrados_en_bitacora', (select count(*) from public.wms_lpn_cerrados_picking where motivo = 'LIMPIEZA_167'),
  'ejemplo_lpn_100397', (select json_agg(json_build_object('ubicacion', codigo_ubicacion, 'lpn', lpn, 'unidades', cantidad_unidades) order by codigo_ubicacion)
                           from public.bodega_inventario_ubicacion where sku = 'USA663' and lote = 'TEIH')
) as resultado_167;
-- FIN 167
