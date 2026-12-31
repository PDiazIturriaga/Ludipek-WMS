-- =====================================================================
-- LUDIPEK WMS · 173  PO POR LLEGAR CON SEMANA O MES ESTIMADO  (requiere 99)
-- ---------------------------------------------------------------------
-- El correo de próximos arribos a veces trae solo marca y PO, sin día. Ahora un arribo puede tener:
--   · ETA exacta (como antes, columna eta), o
--   · una ventana estimada: eta_desde / eta_hasta + el texto tal como se escribió ("Semana 2 enero", "Enero").
-- La ETA exacta siempre manda; la ventana se usa mientras no haya día.
-- Además se guardan las líneas (SKU y cantidad pendiente) de la OC de NetSuite de cada PO, para saber
-- qué y cuánto viene por semana: unidades y pallets estimados (ficha logística o "Cajas x Pallet" de la maestra).
-- Cambia solo las funciones del script 99 (wms_arribos_guardar y wms_arribos_programados), con el mismo
-- resultado de antes más los campos nuevos. Tablas y funciones nuevas aparte. Se puede ejecutar más de una vez.
-- Ejecutar completo, sin seleccionar texto.
-- =====================================================================
begin;

-- 1. Ventana estimada del arribo
alter table public.wms_arribos_programados add column if not exists eta_desde date;
alter table public.wms_arribos_programados add column if not exists eta_hasta date;
alter table public.wms_arribos_programados add column if not exists eta_texto text;

-- 2. Líneas de la OC de NetSuite (SKU, pedida, recibida en NetSuite). Las trae el PC con «Traer SKU de NetSuite».
create table if not exists public.wms_oc_lineas_ns (
  numero_oc      text not null,
  sku            text not null,
  descripcion    text,
  pedida         numeric not null default 0,
  recibida       numeric not null default 0,
  actualizado_en timestamptz not null default now(),
  actualizado_por text,
  primary key (numero_oc, sku)
);
alter table public.wms_oc_lineas_ns enable row level security;
revoke all on public.wms_oc_lineas_ns from anon, authenticated;
grant select, insert, update, delete on public.wms_oc_lineas_ns to service_role;

-- Reemplaza las líneas de las OC indicadas. p_filas: [{numero_oc|oc, sku, descripcion, pedida, recibida}]
create or replace function public.wms_oc_lineas_guardar(p_ocs text[], p_filas jsonb, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_ocs text[]; v_n int;
begin
  select coalesce(array_agg(distinct public.wms_numero_oc(x)) filter (where nullif(btrim(coalesce(x, '')), '') is not null), '{}')
    into v_ocs from unnest(coalesce(p_ocs, '{}')) x;
  delete from wms_oc_lineas_ns where numero_oc = any (v_ocs);
  insert into wms_oc_lineas_ns (numero_oc, sku, descripcion, pedida, recibida, actualizado_por)
  select public.wms_numero_oc(coalesce(f->>'numero_oc', f->>'oc')), upper(btrim(f->>'sku')), max(f->>'descripcion'),
         sum(coalesce(nullif(f->>'pedida', '')::numeric, 0)), sum(coalesce(nullif(f->>'recibida', '')::numeric, 0)), p_usuario
    from jsonb_array_elements(coalesce(p_filas, '[]'::jsonb)) f
   where nullif(btrim(coalesce(f->>'sku', '')), '') is not null
     and public.wms_numero_oc(coalesce(f->>'numero_oc', f->>'oc')) = any (v_ocs)
   group by 1, 2;
  get diagnostics v_n = row_count;
  return jsonb_build_object('ocs', cardinality(v_ocs), 'lineas', v_n);
end $$;

-- 3. Unidades por pallet de un SKU: ficha logística o maestra (Cajas x Pallet × unidades por caja). 0 = sin dato.
do $do$
declare
  v_ficha   boolean := to_regclass('public.wms_sku_logistica') is not null;
  v_maestra boolean := exists (select 1 from information_schema.columns
                                where table_schema = 'public' and table_name = 'maestra_sku' and column_name = 'cajas_por_pallet');
begin
  execute $q$
    create or replace function public.wms_pallet_unidades_sku(p_sku text)
    returns integer language sql stable security definer set search_path = public as $$
      select coalesce($q$ ||
        case when v_ficha then $q$(select max(l.pallet_unidades)::int from wms_sku_logistica l
                                    where upper(l.sku) = upper(btrim(p_sku)) and l.pallet_unidades > 0), $q$ else '' end ||
        case when v_maestra then $q$(select (max(m.cajas_por_pallet) filter (where m.cajas_por_pallet > 0)
                     * greatest(coalesce(max(m.multiplo) filter (where upper(coalesce(m.unidad_medida, '')) in ('CAJA', 'CAJA_MASTER')), 1), 1))::int
                    from maestra_sku m where upper(m.sku) = upper(btrim(p_sku))), $q$ else '' end || $q$0);
    $$;$q$;
end $do$;

-- 4. Guardar arribos (99) + ventana estimada: [{id?, marca, po, eta, eta_desde, eta_hasta, eta_texto, bodega?, observacion?, oc?}]
create or replace function public.wms_arribos_guardar(p_filas jsonb, p_bodega text, p_usuario text default null,
                                                      p_origen text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  f jsonb; v_bod text; v_po text; v_id bigint; v_nuevos int := 0; v_act int := 0;
  v_desde date; v_hasta date; v_texto text;
begin
  for f in select * from jsonb_array_elements(coalesce(p_filas, '[]'::jsonb)) loop
    v_po := nullif(btrim(coalesce(f->>'po', '')), '');
    if v_po is null then continue; end if;
    v_bod := public.wms_bodega_valida(coalesce(nullif(f->>'bodega', ''), p_bodega));
    v_desde := nullif(f->>'eta_desde', '')::date;
    v_hasta := coalesce(nullif(f->>'eta_hasta', '')::date, v_desde);
    v_texto := nullif(btrim(coalesce(f->>'eta_texto', '')), '');
    if v_desde is not null and v_hasta < v_desde then
      raise exception 'WMS: la ventana estimada de % termina antes de empezar.', v_po;
    end if;
    if nullif(f->>'id', '') is not null then
      update wms_arribos_programados
         set marca = nullif(btrim(coalesce(f->>'marca', '')), ''), po = v_po, eta = nullif(f->>'eta', '')::date,
             eta_desde = case when f ? 'eta_desde' then v_desde else eta_desde end,
             eta_hasta = case when f ? 'eta_desde' then v_hasta else eta_hasta end,
             eta_texto = case when f ? 'eta_texto' then v_texto else eta_texto end,
             bodega = v_bod, observacion = nullif(btrim(coalesce(f->>'observacion', '')), ''),
             oc_manual = case when f ? 'oc' then nullif(btrim(coalesce(f->>'oc', '')), '') else oc_manual end,
             actualizado_por = p_usuario, actualizado_en = now()
       where id = (f->>'id')::bigint and not anulado returning id into v_id;
      if v_id is null then raise exception 'WMS: el arribo % ya no existe.', f->>'id'; end if;
      v_act := v_act + 1;
    else
      update wms_arribos_programados
         set marca = coalesce(nullif(btrim(coalesce(f->>'marca', '')), ''), marca), eta = coalesce(nullif(f->>'eta', '')::date, eta),
             eta_desde = coalesce(v_desde, eta_desde), eta_hasta = case when v_desde is not null then v_hasta else eta_hasta end,
             eta_texto = coalesce(v_texto, eta_texto),
             actualizado_por = p_usuario, actualizado_en = now()
       where bodega = v_bod and upper(btrim(po)) = upper(v_po) and not anulado returning id into v_id;
      if v_id is null then
        insert into wms_arribos_programados (bodega, marca, po, eta, eta_desde, eta_hasta, eta_texto, observacion, origen,
                                             creado_por, actualizado_por)
        values (v_bod, nullif(btrim(coalesce(f->>'marca', '')), ''), v_po, nullif(f->>'eta', '')::date, v_desde, v_hasta, v_texto,
                nullif(btrim(coalesce(f->>'observacion', '')), ''), p_origen, p_usuario, p_usuario);
        v_nuevos := v_nuevos + 1;
      else
        v_act := v_act + 1;
      end if;
    end if;
    v_id := null;
  end loop;
  return jsonb_build_object('nuevos', v_nuevos, 'actualizados', v_act);
end $$;

-- 5. Arribos de la bodega (99) + ventana estimada y volumen pendiente de la OC
create or replace function public.wms_arribos_programados(p_bodega text)
returns jsonb language sql stable security definer set search_path = public as $$
  with b as (select public.wms_bodega_valida(p_bodega) b),
  a as (select x.*, public.wms_arribo_oc(x.po, x.marca, x.oc_manual) oc
          from wms_arribos_programados x, b where x.bodega = b.b and not x.anulado),
  c as (select a.id, cn from a, unnest(a.contenedores) cn),
  est as (
    select c.id, c.cn,
           (select min(coalesce(r.fecha_recepcion, r.created_at)) from registro_recepcion r
             where public.wms_contenedor_normal(r.contenedor) = c.cn) llego_en,
           (select max(g.fecha_cita) from wms_agenda_contenedores g
             where g.estado = 'AGENDADO' and public.wms_contenedor_normal(g.contenedor) = c.cn) cita,
           (select max(g.hora_cita) from wms_agenda_contenedores g
             where g.estado = 'AGENDADO' and public.wms_contenedor_normal(g.contenedor) = c.cn) hora,
           exists (select 1 from wms_pl_contenedores p where p.contenedor = c.cn) pl
      from c),
  det as (
    select id,
           jsonb_agg(jsonb_build_object('contenedor', cn, 'pl_cargado', pl, 'fecha_cita', cita, 'hora_cita', hora, 'llego_en', llego_en,
                     'estado', case when llego_en is not null then 'LLEGO' when cita is not null then 'AGENDADO'
                                    when pl then 'PL_CARGADO' else 'EN_CAMINO' end) order by cn) conts,
           bool_and(llego_en is not null) todos_llegaron, max(llego_en) ultimo
      from est group by id),
  -- lo pendiente de la OC por SKU (pedida - recibida en NetSuite) y sus pallets estimados
  lin as (
    select a.id, l.sku, l.descripcion, greatest(l.pedida - l.recibida, 0) pend, public.wms_pallet_unidades_sku(l.sku) pu, l.actualizado_en
      from a join wms_oc_lineas_ns l on l.numero_oc = a.oc->>'numero_oc'),
  vol as (
    select id, jsonb_build_object(
             'unidades', sum(pend), 'skus', count(*) filter (where pend > 0),
             'pallets', coalesce(sum(ceil(pend / pu)) filter (where pend > 0 and pu > 0), 0),
             'skus_sin_pallet', count(*) filter (where pend > 0 and coalesce(pu, 0) = 0),
             'leido_en', max(actualizado_en),
             'lineas', jsonb_agg(jsonb_build_object('sku', sku, 'descripcion', descripcion, 'unidades', pend,
                                 'pallets', case when pu > 0 then ceil(pend / pu) end) order by pend desc) filter (where pend > 0)) v
      from lin group by id)
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', a.id, 'bodega', a.bodega, 'marca', a.marca, 'po', a.po, 'eta', a.eta, 'observacion', a.observacion,
           'eta_desde', a.eta_desde, 'eta_hasta', a.eta_hasta, 'eta_texto', a.eta_texto, 'volumen', v.v,
           'contenedores', coalesce(d.conts, '[]'::jsonb),
           'oc', a.oc, 'oc_manual', a.oc_manual,
           -- contenedores que el WMS ya conoce para esa OC (PL cargado o agenda): se sugieren al asignar
           'contenedores_oc', coalesce((select jsonb_agg(distinct x.cn) from (
                 select p.contenedor cn from wms_pl_contenedores p
                  where public.wms_numero_oc(p.numero_oc) = a.oc->>'numero_oc'
                 union select public.wms_contenedor_normal(g.contenedor) from wms_agenda_contenedores g
                  where g.estado = 'AGENDADO' and public.wms_numero_oc(g.numero_oc) = a.oc->>'numero_oc') x
               where x.cn is not null and a.oc->>'numero_oc' is not null), '[]'::jsonb),
           'estado', case when cardinality(a.contenedores) = 0 then 'SIN_CONTENEDOR'
                          when d.todos_llegaron then 'LLEGO' else 'CON_CONTENEDOR' end,
           'creado_por', a.creado_por, 'actualizado_en', a.actualizado_en)
         order by coalesce(a.eta, a.eta_desde) nulls last, a.marca, a.po), '[]'::jsonb)
    from a left join det d on d.id = a.id left join vol v on v.id = a.id
   where not coalesce(d.todos_llegaron and d.ultimo < now() - interval '15 days', false);
$$;

grant execute on function public.wms_oc_lineas_guardar(text[], jsonb, text) to anon, authenticated, service_role;
grant execute on function public.wms_pallet_unidades_sku(text) to anon, authenticated, service_role;
grant execute on function public.wms_arribos_guardar(jsonb, text, text, text) to anon, authenticated, service_role;
grant execute on function public.wms_arribos_programados(text) to anon, authenticated, service_role;
-- (172) el gemelo la llama desde el PC: mismo permiso que las demás
do $$ begin
  if to_regprocedure('public.wms_unidades_por_pallet(text[])') is not null then
    execute 'grant execute on function public.wms_unidades_por_pallet(text[]) to anon, authenticated, service_role';
  end if;
end $$;

notify pgrst, 'reload schema';
commit;

-- verificación
select json_build_object(
  'arribos_vigentes', (select count(*) from public.wms_arribos_programados where not anulado),
  'con_eta_exacta', (select count(*) from public.wms_arribos_programados where not anulado and eta is not null),
  'con_ventana', (select count(*) from public.wms_arribos_programados where not anulado and eta is null and eta_desde is not null),
  'lineas_oc_guardadas', (select count(*) from public.wms_oc_lineas_ns),
  'funciones', (select json_agg(p.proname order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname in ('wms_oc_lineas_guardar', 'wms_pallet_unidades_sku',
                                                              'wms_arribos_guardar', 'wms_arribos_programados'))
) as resultado_173;
-- FIN 173
