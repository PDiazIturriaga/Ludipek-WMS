-- =====================================================================
-- LUDIPEK WMS · 82 LLEGADAS DE CONTENEDORES  (requiere 45, 46 y 48)
-- Módulo propio "Llegadas de contenedores" en el PC (calendario de llegadas + agenda y reportes) y
-- tarjeta "Próximas llegadas" en el Dashboard.
--
-- wms_llegadas_contenedores: cada cita de la agenda con sus OC (de la cita, del PL por contenedor y de
-- las OC cargadas en el WMS con ese contenedor), proveedor, PL, unidades del PL, llegada real y estado:
--   LLEGO · HOY · ATRASADO (pasó la fecha y no ha llegado) · PROGRAMADO
-- wms_agenda_reprogramar: cambia fecha y/u hora de una cita.
-- Permiso PC_LLEGADAS (quien ya tiene PC_RECEPCION también lo ve).
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

create or replace function public.wms_llegadas_contenedores(p_bodega text, p_desde date, p_hasta date)
returns jsonb language sql stable security definer set search_path = public as $$
  with hoy as (select (now() at time zone 'America/Santiago')::date d),
  c as (
    select g.*, public.wms_contenedor_normal(g.contenedor) cn,
           public.wms_cita_llegada(g.bodega, g.contenedor, g.numero_oc, g.fecha_cita) llego_en
      from wms_agenda_contenedores g
     where g.bodega = public.wms_bodega_valida(p_bodega) and g.estado = 'AGENDADO'
       and g.fecha_cita between p_desde and p_hasta),
  ocs as (
    select distinct c.id, x.n
      from c cross join lateral (
        select public.wms_numero_oc(c.numero_oc) n
        union select p.numero_oc from wms_pl_contenedores p where p.contenedor = c.cn
        union select public.wms_numero_oc(a.numero_oc) from asn_cabecera a
               where public.wms_contenedor_normal(a.contenedor_referencia) = c.cn) x
     where nullif(btrim(coalesce(x.n, '')), '') is not null)
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'contenedor', c.contenedor, 'fecha_cita', c.fecha_cita, 'hora_cita', c.hora_cita,
           'referencia', coalesce(c.referencia, (select p.referencia_pl from wms_pl_contenedores p
                                                  where p.contenedor = c.cn and p.referencia_pl is not null order by p.id desc limit 1)),
           'naviera', c.naviera, 'observacion', c.observacion, 'llego_en', c.llego_en,
           'proveedor', coalesce(c.proveedor,
                                 (select n.proveedor from ocs o join wms_oc_netsuite n on n.numero_oc = o.n
                                   where o.id = c.id and n.proveedor is not null limit 1),
                                 (select p.proveedor from wms_pl_contenedores p where p.contenedor = c.cn and p.proveedor is not null limit 1),
                                 (select a.proveedor from asn_cabecera a where public.wms_contenedor_normal(a.contenedor_referencia) = c.cn
                                     and a.proveedor is not null limit 1)),
           'ocs', coalesce((select jsonb_agg(jsonb_build_object('numero_oc', o.n, 'tranid', n.tranid, 'proveedor', n.proveedor,
                                     'estado_ns', n.estado_ns, 'fecha_esperada', n.fecha_esperada, 'unidades', n.unidades)
                                   order by o.n)
                              from ocs o left join wms_oc_netsuite n on n.numero_oc = o.n where o.id = c.id), '[]'::jsonb),
           'unidades_pl', (select sum(p.unidades) from wms_pl_contenedores p where p.contenedor = c.cn),
           'estado', case when c.llego_en is not null then 'LLEGO'
                          when c.fecha_cita < hoy.d then 'ATRASADO'
                          when c.fecha_cita = hoy.d then 'HOY' else 'PROGRAMADO' end)
         order by c.fecha_cita, c.hora_cita nulls last, c.contenedor), '[]'::jsonb)
    from c, hoy;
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
    -- ya había una cita (cancelada o no) para ese día: se reactiva esa y se cancela esta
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

revoke execute on function public.wms_llegadas_contenedores(text, date, date) from public, anon;
revoke execute on function public.wms_agenda_reprogramar(bigint, date, text, text) from public, anon;
grant execute on function public.wms_llegadas_contenedores(text, date, date) to authenticated, service_role;
grant execute on function public.wms_agenda_reprogramar(bigint, date, text, text) to authenticated, service_role;

do $$
begin
  if to_regclass('public.wms_modulos_app') is not null then
    insert into public.wms_modulos_app (codigo, plataforma, nombre, descripcion, orden, indice_app, reemplaza, activo) values
      ('PC_LLEGADAS', 'PC', 'Llegadas de contenedores', 'Calendario de llegadas, agenda de contenedores y reportes de recepción',
       12, null, '{}', true)
    on conflict (codigo) do update set descripcion = excluded.descripcion, nombre = excluded.nombre;
  end if;
  if to_regclass('public.wms_perfiles_usuario') is not null then
    update public.wms_perfiles_usuario set modulos_pc = array_append(modulos_pc, 'PC_LLEGADAS')
     where 'PC_RECEPCION' = any(modulos_pc) and not ('PC_LLEGADAS' = any(modulos_pc));
  end if;
  -- usuarios con permisos por módulo que ya veían Recepción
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
