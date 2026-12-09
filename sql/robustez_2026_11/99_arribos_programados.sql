-- =====================================================================
-- LUDIPEK WMS · 99  PRÓXIMOS ARRIBOS (PO con ETA, antes de saber el contenedor)  (requiere 48 y 82)
-- El correo de "Próximos arribos" trae marca, PO y ETA a CD, todavía sin contenedor. Se registran aquí
-- (pegando la tabla del correo o uno a uno) y después se les asigna el o los contenedores.
-- Con el contenedor asignado, el arribo sigue solo el ciclo de Llegadas (82): PL cargado → agendado →
-- recepcionado, buscando ese número de contenedor. No se registra nada a mano después de asignarlo.
-- Tabla y funciones nuevas: no cambia ninguna función existente. Se puede ejecutar más de una vez.
-- =====================================================================
begin;

create table if not exists public.wms_arribos_programados (
  id             bigserial primary key,
  bodega         text not null,
  marca          text,
  po             text not null,
  eta            date,
  contenedores   text[] not null default '{}',
  observacion    text,
  anulado        boolean not null default false,
  origen         text,
  creado_por     text,
  creado_en      timestamptz not null default now(),
  actualizado_por text,
  actualizado_en timestamptz not null default now()
);
create unique index if not exists ux_arribos_po_vigente
  on public.wms_arribos_programados (bodega, upper(btrim(po))) where not anulado;
alter table public.wms_arribos_programados enable row level security;

-- Guarda varias filas: [{id?, marca, po, eta (AAAA-MM-DD), bodega?, observacion?}]
-- Si la PO ya está registrada en esa bodega, actualiza la marca y la ETA (el correo trae la ETA nueva).
create or replace function public.wms_arribos_guardar(p_filas jsonb, p_bodega text, p_usuario text default null,
                                                      p_origen text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  f jsonb; v_bod text; v_po text; v_id bigint; v_nuevos int := 0; v_act int := 0;
begin
  for f in select * from jsonb_array_elements(coalesce(p_filas, '[]'::jsonb)) loop
    v_po := nullif(btrim(coalesce(f->>'po', '')), '');
    if v_po is null then continue; end if;
    v_bod := public.wms_bodega_valida(coalesce(nullif(f->>'bodega', ''), p_bodega));
    if nullif(f->>'id', '') is not null then
      update wms_arribos_programados
         set marca = nullif(btrim(coalesce(f->>'marca', '')), ''), po = v_po, eta = nullif(f->>'eta', '')::date,
             bodega = v_bod, observacion = nullif(btrim(coalesce(f->>'observacion', '')), ''),
             actualizado_por = p_usuario, actualizado_en = now()
       where id = (f->>'id')::bigint and not anulado returning id into v_id;
      if v_id is null then raise exception 'WMS: el arribo % ya no existe.', f->>'id'; end if;
      v_act := v_act + 1;
    else
      update wms_arribos_programados
         set marca = coalesce(nullif(btrim(coalesce(f->>'marca', '')), ''), marca), eta = coalesce(nullif(f->>'eta', '')::date, eta),
             actualizado_por = p_usuario, actualizado_en = now()
       where bodega = v_bod and upper(btrim(po)) = upper(v_po) and not anulado returning id into v_id;
      if v_id is null then
        insert into wms_arribos_programados (bodega, marca, po, eta, observacion, origen, creado_por, actualizado_por)
        values (v_bod, nullif(btrim(coalesce(f->>'marca', '')), ''), v_po, nullif(f->>'eta', '')::date,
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

-- Asigna los contenedores (reemplaza la lista). Vacío = sin contenedor.
create or replace function public.wms_arribo_contenedores(p_id bigint, p_contenedores text[], p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_lista text[]; c text;
begin
  select coalesce(array_agg(distinct public.wms_contenedor_normal(x)) filter (where public.wms_contenedor_normal(x) is not null), '{}')
    into v_lista from unnest(coalesce(p_contenedores, '{}')) x;
  foreach c in array v_lista loop
    if c !~ '^[A-Z]{4}[0-9]{7}$' then
      raise exception 'WMS: % no es un número de contenedor (4 letras y 7 números).', c;
    end if;
  end loop;
  update wms_arribos_programados set contenedores = v_lista, actualizado_por = p_usuario, actualizado_en = now()
   where id = p_id and not anulado;
  if not found then raise exception 'WMS: el arribo % ya no existe.', p_id; end if;
  return jsonb_build_object('id', p_id, 'contenedores', to_jsonb(v_lista));
end $$;

create or replace function public.wms_arribo_anular(p_id bigint, p_usuario text default null)
returns void language sql security definer set search_path = public as $$
  update wms_arribos_programados set anulado = true, actualizado_por = p_usuario, actualizado_en = now() where id = p_id;
$$;

-- Arribos de la bodega con el avance de cada contenedor. Los recepcionados se muestran 15 días más.
create or replace function public.wms_arribos_programados(p_bodega text)
returns jsonb language sql stable security definer set search_path = public as $$
  with b as (select public.wms_bodega_valida(p_bodega) b),
  a as (select x.* from wms_arribos_programados x, b where x.bodega = b.b and not x.anulado),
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
      from est group by id)
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', a.id, 'bodega', a.bodega, 'marca', a.marca, 'po', a.po, 'eta', a.eta, 'observacion', a.observacion,
           'contenedores', coalesce(d.conts, '[]'::jsonb),
           'estado', case when cardinality(a.contenedores) = 0 then 'SIN_CONTENEDOR'
                          when d.todos_llegaron then 'LLEGO' else 'CON_CONTENEDOR' end,
           'creado_por', a.creado_por, 'actualizado_en', a.actualizado_en)
         order by a.eta nulls last, a.marca, a.po), '[]'::jsonb)
    from a left join det d on d.id = a.id
   where not coalesce(d.todos_llegaron and d.ultimo < now() - interval '15 days', false);
$$;

grant execute on function public.wms_arribos_guardar(jsonb, text, text, text) to anon, authenticated, service_role;
grant execute on function public.wms_arribo_contenedores(bigint, text[], text) to anon, authenticated, service_role;
grant execute on function public.wms_arribo_anular(bigint, text) to anon, authenticated, service_role;
grant execute on function public.wms_arribos_programados(text) to anon, authenticated, service_role;

commit;
-- FIN 99
