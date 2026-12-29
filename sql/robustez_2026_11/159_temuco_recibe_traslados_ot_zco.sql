-- =====================================================================
-- LUDIPEK WMS · 159 TEMUCO RECIBE SUS OT-ZCO EN EL WMS (28-12-2026)   (requiere 13, 39, 40, 102, 129, 141 y 155)
--
-- Hasta ahora (script 129) las OT-ZCO pasaban por Concepción y Temuco las recibía fuera del WMS.
-- Desde este script:
--   · El camión sigue igual: Santiago carga la OT-ZCO, pasa por Concepción y ahí se transborda (Concepción no la recibe).
--   · Temuco la recibe en el celular (Recepción de traslados) y el stock entra al andén de Bodega Temuco,
--     listo para Almacenamiento con el mismo LPN.
--   · El PC de Temuco revisa enviado vs recibido, cierra con pallets que no llegaron, corrige y saca el acta.
--   · Al cerrarse la recepción se envía el acta por correo a los destinatarios del tipo
--     TRASLADOS_TEMUCO (o TRASLADOS_CONCEPCION para las OT-CCP). Sin destinatarios no se envía nada.
--
-- Qué cambia en la base (se modifica la versión que está en la base, solo en los puntos indicados):
--   1) wms_bodega_destino_ot(numero)        nueva: OT-ZCO-… = Bodega Temuco, el resto = Bodega Concepcion.
--   2) wms_recibir_pallet_traslado           la bodega que recibe sale de la OT (antes fija Concepción) y ya no rechaza las OT-ZCO.
--   3) wms_cerrar_recepcion_traslado         los pallets que no llegaron y su kardex quedan en la bodega de la OT.
--   4) wms_corregir_recepcion_pallet_traslado  corrige en la bodega de la OT.
--   5) wms_traslados_destino(bodega, solo_abiertos)  nueva: la bandeja de la bodega que recibe (Concepción o Temuco).
--      wms_traslados_ccp(boolean) queda igual (Concepción con la app antigua sigue viendo solo sus OT).
--   6) wms_traslado_avisos + wms_traslado_aviso_tomar / _marcar: cola del correo con el acta.
-- Concepción no cambia: sus OT-CCP siguen entrando a Bodega Concepcion igual que hoy.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

-- ---------------------------------------------------------------------
-- 1) Bodega que recibe una OT
-- ---------------------------------------------------------------------
create or replace function public.wms_bodega_destino_ot(p_numero_ot text)
returns text language sql immutable set search_path = public as $$
  select case when upper(btrim(coalesce(p_numero_ot, ''))) like 'OT-ZCO-%' then 'Bodega Temuco' else 'Bodega Concepcion' end;
$$;
grant execute on function public.wms_bodega_destino_ot(text) to anon, authenticated, service_role;

-- ---------------------------------------------------------------------
-- 2) 3) 4) 5) Cambios puntuales sobre las funciones que están en la base
-- ---------------------------------------------------------------------
do $$
declare
  v_def text;
  v_old text;
  v_new text;
  v_129 text := 'if upper(o.numero_ov) like ''OT-ZCO-%'' then raise exception ''WMS: % va a Temuco: pasa por Concepción sin recibirse (cámbielo al camión de Temuco)'', o.numero_ov; end if;';
  v_asig text := 'v_bodega := public.wms_bodega_destino_ot(o.numero_ov);';
  v_nom text := '(case when v_bodega = ''Bodega Temuco'' then ''Temuco'' else ''Concepción'' end)';
  v_nom_o text := '(case when public.wms_bodega_destino_ot(o.numero_ov) = ''Bodega Temuco'' then ''Temuco'' else ''Concepción'' end)';

  -- cuántas veces aparece un texto
  n int;
begin
  -- ===================== 2) wms_recibir_pallet_traslado =====================
  v_def := pg_get_functiondef('public.wms_recibir_pallet_traslado(bigint, text, jsonb, text, text, text)'::regprocedure);
  if position('wms_bodega_destino_ot' in v_def) > 0 then
    raise notice 'WMS 159: wms_recibir_pallet_traslado ya estaba lista';
  else
    v_old := 'v_bodega constant text := ''Bodega Concepcion'';';
    n := (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old);
    if n <> 1 then raise exception 'WMS 159: en wms_recibir_pallet_traslado no encontré una sola vez "%" (hay %). No se cambió nada.', v_old, n; end if;
    v_def := replace(v_def, v_old, 'v_bodega text := ''Bodega Concepcion'';');

    if position(v_129 in v_def) > 0 then
      -- quitar el rechazo de las OT-ZCO (script 129) y en su lugar fijar la bodega de la OT
      v_def := replace(v_def, v_129, v_asig);
    else
      v_old := 'if upper(o.numero_ov) not like ''OT-%'' then raise exception ''WMS: % no es un traslado (OT)'', o.numero_ov; end if;';
      n := (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old);
      if n <> 1 then raise exception 'WMS 159: en wms_recibir_pallet_traslado no encontré una sola vez la validación de OT (hay %). No se cambió nada.', n; end if;
      v_def := replace(v_def, v_old, v_old || chr(10) || '  ' || v_asig);
    end if;

    -- textos (si no están, no importa)
    v_old := 'ya existe en Concepción. Pegue una etiqueta nueva sobre el pallet y escanéela.'', v_dest;';
    if position(v_old in v_def) > 0 then
      v_def := replace(v_def, v_old, 'ya existe en %. Pegue una etiqueta nueva sobre el pallet y escanéela.'', v_dest, ' || v_nom || ';');
    end if;
    v_old := '''Concepción comenzó a recibir (pallet ''';
    if position(v_old in v_def) > 0 then
      v_def := replace(v_def, v_old, v_nom || ' || '' comenzó a recibir (pallet ''');
    end if;
    execute v_def;
  end if;

  -- ===================== 3) wms_cerrar_recepcion_traslado =====================
  v_def := pg_get_functiondef('public.wms_cerrar_recepcion_traslado(bigint, text, text)'::regprocedure);
  if position('wms_bodega_destino_ot' in v_def) > 0 then
    raise notice 'WMS 159: wms_cerrar_recepcion_traslado ya estaba lista';
  else
    v_old := '''Bodega Santiago'', ''Bodega Concepcion'', ''NO_LLEGO''';
    n := (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old);
    if n <> 1 then raise exception 'WMS 159: en wms_cerrar_recepcion_traslado no encontré una sola vez la bodega del pallet que no llegó (hay %). No se cambió nada.', n; end if;
    v_def := replace(v_def, v_old, '''Bodega Santiago'', public.wms_bodega_destino_ot(o.numero_ov), ''NO_LLEGO''');

    v_old := 'select ''Bodega Concepcion'', v_usuario, ''DIFERENCIA_TRASLADO (''';
    n := (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old);
    if n <> 1 then raise exception 'WMS 159: en wms_cerrar_recepcion_traslado no encontré una sola vez el kardex del pallet que no llegó (hay %). No se cambió nada.', n; end if;
    v_def := replace(v_def, v_old, 'select public.wms_bodega_destino_ot(o.numero_ov), v_usuario, ''DIFERENCIA_TRASLADO (''');

    v_old := 'format(''Recepción en Concepción cerrada: %s pallet(s) recibidos%s%s'', v_recibidos,';
    if position(v_old in v_def) > 0 then
      v_def := replace(v_def, v_old, 'format(''Recepción en %s cerrada: %s pallet(s) recibidos%s%s'', ' || v_nom_o || ', v_recibidos,');
    end if;
    execute v_def;
  end if;

  -- ===================== 4) wms_corregir_recepcion_pallet_traslado =====================
  if to_regprocedure('public.wms_corregir_recepcion_pallet_traslado(bigint, text, jsonb, text, text, text)') is null then
    raise notice 'WMS 159: no está wms_corregir_recepcion_pallet_traslado (script 141): se omite';
  else
    v_def := pg_get_functiondef('public.wms_corregir_recepcion_pallet_traslado(bigint, text, jsonb, text, text, text)'::regprocedure);
    if position('wms_bodega_destino_ot' in v_def) > 0 then
      raise notice 'WMS 159: wms_corregir_recepcion_pallet_traslado ya estaba lista';
    else
      v_old := 'v_bodega constant text := ''Bodega Concepcion'';';
      n := (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old);
      if n <> 1 then raise exception 'WMS 159: en wms_corregir_recepcion_pallet_traslado no encontré una sola vez "%" (hay %). No se cambió nada.', v_old, n; end if;
      v_def := replace(v_def, v_old, 'v_bodega text := ''Bodega Concepcion'';');

      v_old := 'if upper(o.numero_ov) not like ''OT-%'' then raise exception ''WMS: % no es un traslado (OT)'', o.numero_ov; end if;';
      n := (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old);
      if n <> 1 then raise exception 'WMS 159: en wms_corregir_recepcion_pallet_traslado no encontré una sola vez la validación de OT (hay %). No se cambió nada.', n; end if;
      v_def := replace(v_def, v_old, v_old || chr(10) || '  ' || v_asig);

      v_old := 'ya se almacenó en Concepción. Corrija el stock con un conteo o ajuste de esa ubicación.'', v_dest;';
      if position(v_old in v_def) > 0 then
        v_def := replace(v_def, v_old, 'ya se almacenó en %. Corrija el stock con un conteo o ajuste de esa ubicación.'', v_dest, ' || v_nom || ';');
      end if;
      execute v_def;
    end if;
  end if;

  -- ===================== 5) wms_traslados_destino (copia de la bandeja con filtro por bodega) =====================
  v_def := pg_get_functiondef('public.wms_traslados_ccp(boolean)'::regprocedure);
  v_old := 'FUNCTION public.wms_traslados_ccp(p_solo_abiertos boolean DEFAULT true)';
  n := (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old);
  if n <> 1 then raise exception 'WMS 159: no encontré la cabecera de wms_traslados_ccp (hay %). No se cambió nada.', n; end if;
  v_def := replace(v_def, v_old, 'FUNCTION public.wms_traslados_destino(p_bodega text, p_solo_abiertos boolean DEFAULT true)');

  -- (sin wms_bodega_valida: la bandeja no depende de que esa función ya conozca Temuco)
  v_new := 'and public.wms_bodega_destino_ot(o.numero_ov) = (case when upper(coalesce(p_bodega, '''')) like ''%TEMUCO%'' then ''Bodega Temuco'' '
        || 'when upper(translate(coalesce(p_bodega, ''''), ''óÓ'', ''oO'')) like ''%CONCEPCION%'' then ''Bodega Concepcion'' else '''' end)';
  v_old := 'and upper(o.numero_ov) not like ''OT-ZCO-%''';
  n := (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old);
  if n = 1 then
    v_def := replace(v_def, v_old, v_new);
  elsif n = 0 then
    v_old := 'where upper(o.numero_ov) like ''OT-%''';
    n := (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old);
    if n <> 1 then raise exception 'WMS 159: no encontré una sola vez el filtro OT-%% en wms_traslados_ccp (hay %). No se cambió nada.', n; end if;
    v_def := replace(v_def, v_old, v_old || ' ' || v_new);
  else
    raise exception 'WMS 159: el filtro OT-ZCO aparece % veces en wms_traslados_ccp. No se cambió nada.', n;
  end if;
  execute v_def;
end $$;

grant execute on function public.wms_traslados_destino(text, boolean) to anon, authenticated, service_role;

-- ---------------------------------------------------------------------
-- 6) Correo con el acta al cerrar la recepción de una OT
-- ---------------------------------------------------------------------
create table if not exists public.wms_traslado_avisos (
  orden_id        bigint primary key,
  numero_ot       text not null,
  bodega          text not null,
  estado_ot       text,
  aviso_estado    text not null default 'PENDIENTE'
                  check (aviso_estado in ('PENDIENTE', 'ENVIANDO', 'ENVIADO', 'ERROR', 'SIN_DESTINATARIOS')),
  aviso_intentos  integer not null default 0,
  aviso_tomado_en timestamptz,
  aviso_enviado_a text,
  aviso_error     text,
  creado_en       timestamptz not null default now()
);
create index if not exists ix_traslado_avisos_estado on public.wms_traslado_avisos (aviso_estado);
alter table public.wms_traslado_avisos enable row level security;
revoke all on public.wms_traslado_avisos from anon, authenticated;
grant select, insert, update, delete on public.wms_traslado_avisos to service_role;

create or replace function public.wms_traslado_tipo_destinatarios(p_bodega text)
returns text language sql immutable set search_path = public as $$
  select case when p_bodega = 'Bodega Temuco' then 'TRASLADOS_TEMUCO' else 'TRASLADOS_CONCEPCION' end;
$$;

create or replace function public.wms_traslado_aviso_tomar(p_equipo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  a record;
  v_tipo text;
  v_det jsonb;
begin
  -- OT cuya recepción se cerró en los últimos 3 días y que aún no están en la cola
  insert into wms_traslado_avisos (orden_id, numero_ot, bodega, estado_ot)
  select o.id, o.numero_ov, public.wms_bodega_destino_ot(o.numero_ov), upper(coalesce(o.estado_ns, o.estado))
    from netsuite_ordenes_venta o
   where upper(o.numero_ov) like 'OT-%'
     and upper(coalesce(o.estado_ns, o.estado)) in ('RECIBIDO_CCP', 'RECIBIDO_CCP_CON_DIFERENCIAS')
     and coalesce(o.updated_at, now()) > now() - interval '3 days'
  on conflict (orden_id) do nothing;

  -- sin destinatarios para esa bodega: no se envía
  update wms_traslado_avisos a2 set aviso_estado = 'SIN_DESTINATARIOS'
   where a2.aviso_estado = 'PENDIENTE'
     and not exists (select 1 from wms_destinatarios_reportes d
                      where d.tipo = public.wms_traslado_tipo_destinatarios(a2.bodega) and d.activo);
  update wms_traslado_avisos set aviso_estado = 'PENDIENTE'
   where aviso_estado = 'ENVIANDO' and aviso_tomado_en < now() - interval '15 minutes';

  select * into a from wms_traslado_avisos
   where aviso_estado = 'PENDIENTE'
      or (aviso_estado = 'ERROR' and aviso_intentos < 5 and aviso_tomado_en < now() - interval '10 minutes')
   order by creado_en, orden_id limit 1 for update skip locked;
  if not found then return null; end if;
  v_tipo := public.wms_traslado_tipo_destinatarios(a.bodega);
  update wms_traslado_avisos set aviso_estado = 'ENVIANDO', aviso_tomado_en = now(), aviso_intentos = aviso_intentos + 1
   where orden_id = a.orden_id;
  begin
    v_det := public.wms_traslado_ccp_detalle(a.orden_id);
  exception when others then
    update wms_traslado_avisos set aviso_estado = 'ERROR', aviso_error = left(sqlerrm, 400) where orden_id = a.orden_id;
    return null;
  end;
  return v_det
         || jsonb_build_object('aviso_bodega', a.bodega, 'aviso_tipo', v_tipo,
              'destinatarios', (select coalesce(jsonb_agg(correo order by correo), '[]'::jsonb)
                                  from wms_destinatarios_reportes where tipo = v_tipo and activo));
end $$;

create or replace function public.wms_traslado_aviso_marcar(p_orden_id bigint, p_ok boolean, p_error text default null, p_enviado_a text default null)
returns void language sql security definer set search_path = public as $$
  update wms_traslado_avisos
     set aviso_estado = case when p_ok then 'ENVIADO' else 'ERROR' end,
         aviso_error = case when p_ok then null else left(p_error, 400) end,
         aviso_enviado_a = case when p_ok then p_enviado_a else aviso_enviado_a end
   where orden_id = p_orden_id;
$$;

revoke all on function public.wms_traslado_aviso_tomar(text), public.wms_traslado_aviso_marcar(bigint, boolean, text, text)
  from public, anon, authenticated;
grant execute on function public.wms_traslado_aviso_tomar(text), public.wms_traslado_aviso_marcar(bigint, boolean, text, text)
  to service_role;
grant execute on function public.wms_traslado_tipo_destinatarios(text) to anon, authenticated, service_role;

-- Las OT que ya estaban recibidas antes de este script no mandan correo
insert into public.wms_traslado_avisos (orden_id, numero_ot, bodega, estado_ot, aviso_estado, aviso_error)
select o.id, o.numero_ov, public.wms_bodega_destino_ot(o.numero_ov), upper(coalesce(o.estado_ns, o.estado)),
       'SIN_DESTINATARIOS', 'Recibida antes del script 159'
  from public.netsuite_ordenes_venta o
 where upper(o.numero_ov) like 'OT-%'
   and upper(coalesce(o.estado_ns, o.estado)) in ('RECIBIDO_CCP', 'RECIBIDO_CCP_CON_DIFERENCIAS')
on conflict (orden_id) do nothing;

notify pgrst, 'reload schema';
commit;

-- =====================================================================
-- Verificación (solo lectura). Las cinco primeras deben decir true.
-- "ot_zco_en_camino" son las OT-ZCO que el WMS tiene en tránsito: desde ahora aparecen en la bandeja de Temuco.
-- Si alguna ya se recibió fuera del WMS, avísame antes de recibirla para no duplicar el stock.
-- =====================================================================
select json_build_object(
  'recibir_lista',   position('wms_bodega_destino_ot' in pg_get_functiondef('public.wms_recibir_pallet_traslado(bigint, text, jsonb, text, text, text)'::regprocedure)) > 0,
  'sin_rechazo_129', position('va a Temuco: pasa por Concepción' in pg_get_functiondef('public.wms_recibir_pallet_traslado(bigint, text, jsonb, text, text, text)'::regprocedure)) = 0,
  'cerrar_lista',    position('wms_bodega_destino_ot' in pg_get_functiondef('public.wms_cerrar_recepcion_traslado(bigint, text, text)'::regprocedure)) > 0,
  'bandeja_temuco',  to_regprocedure('public.wms_traslados_destino(text, boolean)') is not null,
  'cola_correo',     to_regclass('public.wms_traslado_avisos') is not null,
  'corregir_lista',  case when to_regprocedure('public.wms_corregir_recepcion_pallet_traslado(bigint, text, jsonb, text, text, text)') is null then null
                          else position('wms_bodega_destino_ot' in pg_get_functiondef('public.wms_corregir_recepcion_pallet_traslado(bigint, text, jsonb, text, text, text)'::regprocedure)) > 0 end,
  'bandeja_concepcion_abiertas', (select count(*) from public.wms_traslados_destino('Bodega Concepcion', true)),
  'bandeja_temuco_abiertas',     (select count(*) from public.wms_traslados_destino('Bodega Temuco', true)),
  'ot_zco_en_camino', (select coalesce(json_agg(json_build_object('ot', o.numero_ov, 'estado', upper(coalesce(o.estado_ns, o.estado)),
                                                                  'actualizada', to_char(o.updated_at at time zone 'America/Santiago', 'DD-MM-YYYY HH24:MI'))
                                                order by o.numero_ov), '[]'::json)
                         from public.netsuite_ordenes_venta o
                        where upper(o.numero_ov) like 'OT-ZCO-%'
                          and upper(coalesce(o.estado_ns, o.estado)) in ('EN_TRANSITO_CCP', 'RECEPCION_CCP_EN_PROCESO')),
  'destinatarios_temuco', (select count(*) from public.wms_destinatarios_reportes where tipo = 'TRASLADOS_TEMUCO' and activo)
) as resultado_159;
-- FIN 159
