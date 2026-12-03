-- =====================================================================
-- LUDIPEK WMS · 82 LLEGADAS DE CONTENEDORES  (requiere 45, 46 y 48)
-- Módulo propio "Llegadas de contenedores" en el PC y tarjeta "Próximas llegadas" en el Dashboard.
--
-- Ciclo de cada contenedor (en orden cronológico):
--   1. PL INFORMADO  · Ricci informa el packing list antes de la liberación: se carga al WMS de inmediato
--                       (wms_pl_preaviso), sin esperar la agenda. Queda "Por agendar".
--   2. AGENDADO      · Marco da fecha y hora (agenda: correo pegado o "Agendar" en el contenedor).
--                       Programado / Llega hoy / Atrasado (pasó la cita y no ha llegado).
--   3. RECEPCIONADO  · al escanear el primer pallet en el WMS queda marcado el día y la hora de llegada
--                       (y el último pallet, pallets y unidades). No se registra nada a mano.
--
-- wms_llegadas_contenedores(bodega, desde, hasta): un registro por contenedor con sus OC, PL, cita y
--   recepción. Trae los "Por agendar" siempre y el resto por fecha (cita, o día de recepción si ya llegó).
-- Una recepción se asigna a un contenedor por el número de contenedor escaneado, o por la OC cuando
-- la OC tiene un solo contenedor (en el celular, lo recibido con OC queda como 'PO-<id>').
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

alter table public.wms_pl_contenedores add column if not exists bodega text;

-- PL informado antes de la agenda (Ricci). Usa wms_pl_guardar (48) y deja la bodega.
create or replace function public.wms_pl_preaviso(p_numero_oc text, p_contenedor text, p_lineas jsonb,
                                                  p_referencia text default null, p_proveedor text default null,
                                                  p_eta date default null, p_bodega text default null,
                                                  p_nota text default null, p_archivo text default null,
                                                  p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  r := public.wms_pl_guardar(p_numero_oc, p_contenedor, p_lineas, p_referencia, p_proveedor,
                             (select a.id from asn_cabecera a
                               where public.wms_numero_oc(a.numero_oc) = public.wms_numero_oc(p_numero_oc)
                                 and (p_bodega is null or a.bodega = p_bodega)
                               order by a.id desc limit 1),
                             p_nota, p_archivo, p_usuario, p_eta);
  update wms_pl_contenedores set bodega = coalesce(public.wms_bodega_valida(p_bodega), bodega)
   where id = (r->>'id')::bigint;
  return r;
end $$;

create or replace function public.wms_llegadas_contenedores(p_bodega text, p_desde date, p_hasta date)
returns jsonb language sql stable security definer set search_path = public as $$
  with hoy as (select (now() at time zone 'America/Santiago')::date d),
  b as (select public.wms_bodega_valida(p_bodega) b),
  pls as (
    select p.contenedor cn, min(p.creado_en) pl_en, max(p.eta) eta, sum(p.unidades)::int un, sum(p.lineas)::int lineas,
           string_agg(distinct p.referencia_pl, ', ') ref, max(p.proveedor) prov, string_agg(distinct p.archivo, ', ') archivo,
           coalesce(max(p.bodega), max(a.bodega), 'Bodega Santiago') bod
      from wms_pl_contenedores p left join asn_cabecera a on a.id = p.asn_id
     where p.creado_en > now() - interval '240 days'
     group by p.contenedor),
  citas as (
    select distinct on (public.wms_contenedor_normal(g.contenedor)) public.wms_contenedor_normal(g.contenedor) cn, g.*
      from wms_agenda_contenedores g, b
     where g.bodega = b.b and g.estado = 'AGENDADO' and g.fecha_cita > (select d from hoy) - 240
     order by public.wms_contenedor_normal(g.contenedor), g.fecha_cita desc),
  conts as (select cn from citas union select pls.cn from pls, b where pls.bod = b.b),
  -- OC de cada contenedor y cuántos contenedores tiene cada OC
  oc_cont_todos as (
    select public.wms_numero_oc(numero_oc) n, contenedor cn from wms_pl_contenedores
    union select public.wms_numero_oc(numero_oc), public.wms_contenedor_normal(contenedor_referencia) from asn_cabecera
    union select numero_oc, public.wms_contenedor_normal(contenedor) from wms_agenda_contenedores where estado = 'AGENDADO'),
  oc_cont as (select distinct o.n, o.cn from oc_cont_todos o join conts k on k.cn = o.cn
               where nullif(btrim(coalesce(o.n, '')), '') is not null),
  oc_unico as (select n from oc_cont_todos where cn is not null and n is not null group by n having count(distinct cn) = 1),
  rr as (
    select public.wms_contenedor_normal(r.contenedor) c, coalesce(r.contenedor, '') craw, r.asn_id, r.lpn, r.unidades_totales un,
           coalesce(r.fecha_recepcion, r.created_at) t
      from registro_recepcion r
     where coalesce(r.fecha_recepcion, r.created_at) > now() - interval '260 days'),
  rec as (
    select cn, min(t) primera, max(t) ultima, count(distinct lpn)::int pallets, sum(un)::int unidades from (
      select k.cn, rr.t, rr.lpn, rr.un from conts k join rr on rr.c = k.cn
      union all
      select o.cn, rr.t, rr.lpn, rr.un
        from oc_cont o join oc_unico u on u.n = o.n
        join asn_cabecera a on public.wms_numero_oc(a.numero_oc) = o.n
        join rr on rr.asn_id = a.id and rr.craw ~* '^PO-') z
     group by cn),
  e as (
    select k.cn, c.id cita_id, coalesce(c.contenedor, k.cn) contenedor, c.fecha_cita, c.hora_cita, c.numero_oc oc_cita,
           c.referencia ref_cita, c.proveedor prov_cita, c.naviera, c.observacion, c.creado_en agendado_en,
           p.pl_en, p.eta, p.un, p.lineas, p.ref, p.prov, p.archivo,
           r.primera, r.ultima, r.pallets, r.unidades,
           case when r.primera is not null then 'LLEGO'
                when c.id is null then 'POR_AGENDAR'
                when c.fecha_cita < hoy.d then 'ATRASADO'
                when c.fecha_cita = hoy.d then 'HOY' else 'PROGRAMADO' end estado,
           coalesce((r.primera at time zone 'America/Santiago')::date, c.fecha_cita) fecha_cal
      from conts k cross join hoy
      left join citas c on c.cn = k.cn
      left join pls p on p.cn = k.cn
      left join rec r on r.cn = k.cn)
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', e.cita_id, 'contenedor', e.contenedor, 'fecha_cita', e.fecha_cita, 'hora_cita', e.hora_cita,
           'fecha', e.fecha_cal,
           'referencia', coalesce(e.ref_cita, e.ref), 'naviera', e.naviera, 'observacion', e.observacion,
           'pl_cargado', e.pl_en is not null, 'pl_informado_en', e.pl_en, 'eta', e.eta, 'archivo_pl', e.archivo,
           'unidades_pl', e.un, 'lineas_pl', e.lineas, 'agendado_en', e.agendado_en,
           'llego_en', e.primera, 'ultimo_pallet_en', e.ultima, 'pallets_recibidos', e.pallets, 'unidades_recibidas', e.unidades,
           'dias_pl_a_llegada', case when e.primera is not null and e.pl_en is not null
                                     then round(extract(epoch from e.primera - e.pl_en) / 86400.0, 1) end,
           'dias_atraso_cita', case when e.primera is not null and e.fecha_cita is not null
                                    then ((e.primera at time zone 'America/Santiago')::date - e.fecha_cita) end,
           'proveedor', coalesce(e.prov_cita, e.prov,
                                 (select n.proveedor from oc_cont o join wms_oc_netsuite n on n.numero_oc = o.n
                                   where o.cn = e.cn and n.proveedor is not null limit 1)),
           'ocs', coalesce((select jsonb_agg(jsonb_build_object('numero_oc', o.n, 'tranid', n.tranid, 'proveedor', n.proveedor,
                                     'estado_ns', n.estado_ns, 'fecha_esperada', n.fecha_esperada, 'unidades', n.unidades)
                                   order by o.n)
                              from oc_cont o left join wms_oc_netsuite n on n.numero_oc = o.n where o.cn = e.cn), '[]'::jsonb),
           'estado', e.estado)
         order by e.fecha_cal nulls first, e.hora_cita nulls last, e.contenedor), '[]'::jsonb)
    from e
   where e.estado = 'POR_AGENDAR' or e.fecha_cal between p_desde and p_hasta;
$$;

create or replace function public.wms_agenda_reprogramar(p_id bigint, p_fecha date, p_hora text default null, p_usuario text default null)
returns void language plpgsql security definer set search_path = public as $$
declare g wms_agenda_contenedores;
begin
  select * into g from wms_agenda_contenedores where id = p_id and estado = 'AGENDADO' for update;
  if not found then raise exception 'WMS: la cita no existe o está cancelada'; end if;
  if p_fecha is null then raise exception 'WMS: indique la nueva fecha'; end if;
  if p_fecha <> g.fecha_cita and exists (select 1 from wms_agenda_contenedores x
       where x.bodega = g.bodega and upper(x.contenedor) = upper(g.contenedor) and x.fecha_cita = p_fecha and x.id <> g.id) then
    update wms_agenda_contenedores set estado = 'AGENDADO', hora_cita = coalesce(nullif(btrim(p_hora), ''), hora_cita)
     where bodega = g.bodega and upper(contenedor) = upper(g.contenedor) and fecha_cita = p_fecha;
    update wms_agenda_contenedores set estado = 'CANCELADO',
           observacion = left(concat_ws(' · ', observacion, 'Reprogramada al ' || to_char(p_fecha, 'DD-MM-YYYY')), 500)
     where id = g.id;
    return;
  end if;
  update wms_agenda_contenedores
     set fecha_cita = p_fecha, hora_cita = coalesce(nullif(btrim(p_hora), ''), hora_cita),
         observacion = left(concat_ws(' · ', observacion,
                       'Reprogramada desde ' || to_char(g.fecha_cita, 'DD-MM-YYYY') || coalesce(' ' || g.hora_cita, '')
                       || ' por ' || coalesce(nullif(upper(btrim(p_usuario)), ''), 'PC')), 500)
   where id = g.id;
end $$;

-- Quitar un PL informado que no va a llegar (o se cargó con el contenedor equivocado)
create or replace function public.wms_pl_preaviso_eliminar(p_contenedor text, p_numero_oc text default null)
returns integer language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if exists (select 1 from registro_recepcion r where public.wms_contenedor_normal(r.contenedor) = public.wms_contenedor_normal(p_contenedor)) then
    raise exception 'WMS: el contenedor ya tiene pallets recibidos; no se puede quitar su PL';
  end if;
  delete from wms_pl_contenedores
   where contenedor = public.wms_contenedor_normal(p_contenedor)
     and (p_numero_oc is null or numero_oc = public.wms_numero_oc(p_numero_oc));
  get diagnostics n = row_count;
  return n;
end $$;

revoke execute on function public.wms_llegadas_contenedores(text, date, date) from public, anon;
revoke execute on function public.wms_agenda_reprogramar(bigint, date, text, text) from public, anon;
revoke execute on function public.wms_pl_preaviso(text, text, jsonb, text, text, date, text, text, text, text) from public, anon;
revoke execute on function public.wms_pl_preaviso_eliminar(text, text) from public, anon;
grant execute on function public.wms_llegadas_contenedores(text, date, date) to authenticated, service_role;
grant execute on function public.wms_agenda_reprogramar(bigint, date, text, text) to authenticated, service_role;
grant execute on function public.wms_pl_preaviso(text, text, jsonb, text, text, date, text, text, text, text) to authenticated, service_role;
grant execute on function public.wms_pl_preaviso_eliminar(text, text) to authenticated, service_role;

do $$
begin
  if to_regclass('public.wms_modulos_app') is not null then
    insert into public.wms_modulos_app (codigo, plataforma, nombre, descripcion, orden, indice_app, reemplaza, activo) values
      ('PC_LLEGADAS', 'PC', 'Llegadas de contenedores', 'PL informados, agenda, calendario de llegadas y reportes de recepción',
       12, null, '{}', true)
    on conflict (codigo) do update set descripcion = excluded.descripcion, nombre = excluded.nombre;
  end if;
  if to_regclass('public.wms_perfiles_usuario') is not null then
    update public.wms_perfiles_usuario set modulos_pc = array_append(modulos_pc, 'PC_LLEGADAS')
     where 'PC_RECEPCION' = any(modulos_pc) and not ('PC_LLEGADAS' = any(modulos_pc));
  end if;
  if to_regclass('public.wms_usuarios') is not null then
    begin
      update public.wms_usuarios set modulos_pc = array_append(modulos_pc, 'PC_LLEGADAS')
       where 'PC_RECEPCION' = any(modulos_pc) and not ('PC_LLEGADAS' = any(modulos_pc));
    exception when others then
      raise notice 'modulos_pc de wms_usuarios no es text[]: el PC igual muestra Llegadas a quien tiene PC_RECEPCION';
    end;
  end if;
end $$;

commit;
-- FIN 82
