-- =====================================================================
-- 170 · CENTRO DE NOTIFICACIONES DEL CELULAR
-- ---------------------------------------------------------------------
-- Hasta ahora el celular adivinaba qué era "nuevo" comparando las tareas
-- pendientes con lo que ya había visto. Si se asignaba un pasillo cuyas
-- tareas tenían números más bajos, o un reconteo dentro de algo ya avisado,
-- no aparecía nada. Ahora, como en un WMS de clase mundial, el SERVIDOR deja
-- una notificación por usuario cada vez que se le asigna algo:
--   · tarea de conteo del PC (pasillo, vacías o cíclico SKU)
--   · pasillo del inventario general (o se suma a un equipo)
--   · reconteos del inventario general (se agrupan: "5 ubicaciones para recontar")
--   · inventario que pasa a CONTEO con pasillos ya asignados
-- Cada notificación queda registrada: a quién, qué, cuándo y cuándo la leyó.
-- El celular las consulta cada 15 s, las muestra flotando, con vibración y
-- sonido, y las guarda en la campana (centro de notificaciones).
-- No cambia ninguna regla de negocio: solo agrega la tabla, los avisos y 4 funciones.
-- Ejecutar completo, sin seleccionar texto. Todo o nada.
-- =====================================================================
begin;

create sequence if not exists public.wms_notificaciones_version_seq;
create table if not exists public.wms_notificaciones (
  id             bigserial primary key,
  usuario        text not null,
  bodega         text,
  tipo           text not null,          -- CONTEO | INVGEN | RECONTEO | MENSAJE
  titulo         text not null,
  detalle        text,
  modulo         integer,                -- módulo del celular que abre (3, 6, 7, 16)
  ref            text,                   -- clave para agrupar avisos seguidos
  datos          jsonb,                  -- p. ej. la tarea de conteo a abrir
  cantidad       integer not null default 1,
  unidad         text,
  items          text[] not null default '{}',
  version        bigint not null default nextval('public.wms_notificaciones_version_seq'),
  creada_en      timestamptz not null default now(),
  actualizada_en timestamptz not null default now(),
  leida_en       timestamptz
);
create index if not exists idx_notif_usuario_version on public.wms_notificaciones (usuario, version desc);
create index if not exists idx_notif_usuario_sin_leer on public.wms_notificaciones (usuario) where leida_en is null;
alter table public.wms_notificaciones enable row level security;
revoke all on public.wms_notificaciones from anon, authenticated;

-- ------------------------------------------------------------------ crear (o sumar a una sin leer de los últimos 30 min)
create or replace function public.wms_notificar(
  p_usuario text, p_bodega text, p_tipo text, p_titulo text, p_detalle text, p_modulo integer,
  p_ref text default null, p_datos jsonb default null, p_item text default null, p_cantidad integer default 1,
  p_unidad text default null, p_agrupar boolean default false)
returns bigint language plpgsql security definer set search_path = public as $$
declare
  v_usr text := upper(btrim(coalesce(p_usuario, '')));
  v_id bigint;
  n record;
begin
  if v_usr = '' then return null; end if;
  if p_agrupar and p_ref is not null then
    select id into v_id from wms_notificaciones
     where usuario = v_usr and ref = p_ref and leida_en is null and actualizada_en > now() - interval '30 minutes'
     order by id desc limit 1 for update;
  end if;
  if v_id is null then
    insert into wms_notificaciones (usuario, bodega, tipo, titulo, detalle, modulo, ref, datos, cantidad, unidad, items)
    values (v_usr, p_bodega, p_tipo, p_titulo, p_detalle, p_modulo, p_ref, p_datos, greatest(coalesce(p_cantidad, 1), 0),
            p_unidad, case when p_item is null then '{}' else array[p_item] end)
    returning id into v_id;
  else
    update wms_notificaciones
       set cantidad = cantidad + greatest(coalesce(p_cantidad, 1), 0),
           items = case when p_item is null or p_item = any (items) then items else items || p_item end,
           titulo = p_titulo, version = nextval('public.wms_notificaciones_version_seq'), actualizada_en = now()
     where id = v_id;
  end if;
  -- detalle de las agrupadas: "234 ubicación(es) por contar · A Altura, B Altura"
  if p_unidad is not null then
    select * into n from wms_notificaciones where id = v_id;
    update wms_notificaciones
       set detalle = n.cantidad || ' ' || n.unidad
                     || case when cardinality(n.items) > 0
                             then ' · ' || array_to_string(n.items[1:6], ', ')
                                  || case when cardinality(n.items) > 6 then ' +' || (cardinality(n.items) - 6) else '' end
                             else '' end
     where id = v_id;
  end if;
  return v_id;
end $$;
revoke all on function public.wms_notificar(text, text, text, text, text, integer, text, jsonb, text, integer, text, boolean)
  from public, anon, authenticated;
grant execute on function public.wms_notificar(text, text, text, text, text, integer, text, jsonb, text, integer, text, boolean)
  to service_role;

-- ------------------------------------------------------------------ 1. tareas de conteo del PC
create or replace function public.wms_trg_notif_tarea_conteo()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if btrim(coalesce(new.usuario, '')) = '' or new.estado not in ('PENDIENTE', 'EN_PROCESO') then return null; end if;
  if tg_op = 'UPDATE' and upper(btrim(coalesce(old.usuario, ''))) = upper(btrim(new.usuario)) then return null; end if;
  perform public.wms_notificar(
    new.usuario, new.bodega, 'CONTEO',
    case new.tipo when 'VACIAS' then 'Auditar vacías · pasillo ' || coalesce(new.pasillo, '')
                  when 'SKU' then 'Cíclico SKU ' || coalesce(new.sku, '')
                  else 'Contar pasillo ' || coalesce(new.pasillo, '') end,
    case new.tipo when 'VACIAS' then 'Auditoría de ubicaciones vacías'
                  when 'SKU' then 'Conteo cíclico por SKU' else 'Conteo cíclico del pasillo' end,
    case new.tipo when 'VACIAS' then 6 when 'SKU' then 7 else 3 end,
    'C' || new.id,
    jsonb_build_object('id', new.id, 'tipo', new.tipo, 'pasillo', new.pasillo, 'sku', new.sku, 'estado', new.estado));
  return null;
end $$;
drop trigger if exists trg_notif_tarea_conteo on public.wms_asignaciones_pasillo;
create trigger trg_notif_tarea_conteo after insert or update of usuario on public.wms_asignaciones_pasillo
  for each row execute function public.wms_trg_notif_tarea_conteo();

-- ------------------------------------------------------------------ 2. pasillo del inventario general
-- Diferido al COMMIT: así las tareas ya quedaron asignadas y el conteo de ubicaciones es exacto.
create or replace function public.wms_trg_notif_invgen_asignacion()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  e record;
  v_n int;
begin
  if tg_op = 'UPDATE' and upper(btrim(coalesce(old.usuario, ''))) = upper(btrim(coalesce(new.usuario, ''))) then return null; end if;
  select * into e from wms_invgen_eventos where id = new.evento_id;
  if not found or e.estado <> 'CONTEO' then return null; end if;   -- antes de la foto se avisa al pasar a CONTEO
  select count(*) into v_n from wms_invgen_tareas
   where evento_id = new.evento_id and pasillo = new.pasillo and tipo = new.tipo and ronda = 1 and estado = 'PENDIENTE';
  if v_n = 0 then return null; end if;
  perform public.wms_notificar(new.usuario, e.bodega, 'INVGEN', 'Inventario general ' || e.codigo, null, 16,
                               'INVGEN|' || e.id || '|' || upper(btrim(new.usuario)), jsonb_build_object('evento_id', e.id),
                               new.pasillo || ' ' || initcap(new.tipo), v_n, 'ubicación(es) por contar', true);
  return null;
end $$;
drop trigger if exists trg_notif_invgen_asignacion on public.wms_invgen_asignaciones;
create constraint trigger trg_notif_invgen_asignacion after insert or update on public.wms_invgen_asignaciones
  deferrable initially deferred for each row execute function public.wms_trg_notif_invgen_asignacion();

-- ------------------------------------------------------------------ 3. reconteos del inventario general (agrupados)
create or replace function public.wms_trg_notif_invgen_reconteo()
returns trigger language plpgsql security definer set search_path = public as $$
declare e record;
begin
  if new.ronda <= 1 or new.estado <> 'PENDIENTE' or btrim(coalesce(new.asignado_a, '')) = '' then return null; end if;
  if tg_op = 'UPDATE' and upper(btrim(coalesce(old.asignado_a, ''))) = upper(btrim(new.asignado_a)) then return null; end if;
  select * into e from wms_invgen_eventos where id = new.evento_id;
  if not found or e.estado <> 'CONTEO' then return null; end if;
  perform public.wms_notificar(new.asignado_a, e.bodega, 'RECONTEO', 'Reconteos · inventario ' || e.codigo, null, 16,
                               'RECONTEO|' || e.id || '|' || upper(btrim(new.asignado_a)), jsonb_build_object('evento_id', e.id),
                               new.ubicacion, 1, 'ubicación(es) para recontar', true);
  return null;
end $$;
drop trigger if exists trg_notif_invgen_reconteo on public.wms_invgen_tareas;
create trigger trg_notif_invgen_reconteo after insert or update of asignado_a on public.wms_invgen_tareas
  for each row execute function public.wms_trg_notif_invgen_reconteo();

-- ------------------------------------------------------------------ 4. inventario que pasa a CONTEO (pasillos asignados antes de la foto)
create or replace function public.wms_trg_notif_invgen_conteo()
returns trigger language plpgsql security definer set search_path = public as $$
declare r record;
begin
  if new.estado <> 'CONTEO' or old.estado = 'CONTEO' then return null; end if;
  for r in
    select a.usuario, a.pasillo, a.tipo, count(t.id) n
      from wms_invgen_asignaciones a
      join wms_invgen_tareas t on t.evento_id = a.evento_id and t.pasillo = a.pasillo and t.tipo = a.tipo
                              and t.ronda = 1 and t.estado = 'PENDIENTE'
     where a.evento_id = new.id
     group by a.usuario, a.pasillo, a.tipo
  loop
    perform public.wms_notificar(r.usuario, new.bodega, 'INVGEN', 'Inventario general ' || new.codigo, null, 16,
                                 'INVGEN|' || new.id || '|' || upper(btrim(r.usuario)), jsonb_build_object('evento_id', new.id),
                                 r.pasillo || ' ' || initcap(r.tipo), r.n::int, 'ubicación(es) por contar', true);
  end loop;
  return null;
end $$;
drop trigger if exists trg_notif_invgen_conteo on public.wms_invgen_eventos;
create constraint trigger trg_notif_invgen_conteo after update on public.wms_invgen_eventos
  deferrable initially deferred for each row execute function public.wms_trg_notif_invgen_conteo();

-- ------------------------------------------------------------------ 5. se suma a un equipo de pasillo (script 163)
create or replace function public.wms_trg_notif_invgen_equipo()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  e record;
  v_n int;
begin
  select * into e from wms_invgen_eventos where id = new.evento_id;
  if not found or e.estado <> 'CONTEO' then return null; end if;
  select count(*) into v_n from wms_invgen_tareas
   where evento_id = new.evento_id and pasillo = new.pasillo and tipo = new.tipo and ronda = 1 and estado = 'PENDIENTE';
  if v_n = 0 then return null; end if;
  perform public.wms_notificar(new.usuario, e.bodega, 'INVGEN', 'Inventario general ' || e.codigo, null, 16,
                               'INVGEN|' || e.id || '|' || upper(btrim(new.usuario)), jsonb_build_object('evento_id', e.id),
                               new.pasillo || ' ' || initcap(new.tipo) || ' (equipo)', v_n, 'ubicación(es) por contar', true);
  return null;
end $$;
do $$
begin
  if to_regclass('public.wms_invgen_equipo') is not null then
    execute 'drop trigger if exists trg_notif_invgen_equipo on public.wms_invgen_equipo';
    execute 'create trigger trg_notif_invgen_equipo after insert on public.wms_invgen_equipo
               for each row execute function public.wms_trg_notif_invgen_equipo()';
  end if;
end $$;

-- ------------------------------------------------------------------ 6. funciones del celular
-- Nuevas desde p_desde (versión); sin p_desde: todas las sin leer de los últimos 7 días (al entrar)
create or replace function public.wms_mis_notificaciones(p_bodega text, p_usuario text default null, p_desde bigint default null)
returns jsonb language sql stable security definer set search_path = public as $$
  with u as (select upper(btrim(coalesce(public.wms_usuario_efectivo(p_usuario), ''))) usr, public.wms_bodega_valida(p_bodega) bod),
  mias as (
    select n.* from wms_notificaciones n, u
     where n.usuario = u.usr and (n.bodega is null or n.bodega = u.bod) and n.creada_en > now() - interval '7 days')
  select jsonb_build_object(
    'version', coalesce((select max(version) from mias), coalesce(p_desde, 0)),
    'no_leidas', (select count(*) from mias where leida_en is null),
    'nuevas', coalesce((select jsonb_agg(jsonb_build_object(
        'id', id, 'tipo', tipo, 'titulo', titulo, 'detalle', detalle, 'modulo', modulo, 'datos', datos,
        'cantidad', cantidad, 'creada_en', creada_en, 'actualizada_en', actualizada_en) order by version)
      from (select * from mias where leida_en is null and (p_desde is null or version > p_desde)
             order by version desc limit 20) x), '[]'::jsonb));
$$;

-- Centro de notificaciones (campana): las últimas 40 de 7 días, leídas y sin leer
create or replace function public.wms_notificaciones_lista(p_bodega text, p_usuario text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', id, 'tipo', tipo, 'titulo', titulo, 'detalle', detalle, 'modulo', modulo, 'datos', datos,
      'creada_en', creada_en, 'actualizada_en', actualizada_en, 'leida', leida_en is not null) order by actualizada_en desc), '[]'::jsonb)
    from (select n.* from wms_notificaciones n
           where n.usuario = upper(btrim(coalesce(public.wms_usuario_efectivo(p_usuario), '')))
             and (n.bodega is null or n.bodega = public.wms_bodega_valida(p_bodega))
             and n.creada_en > now() - interval '7 days'
           order by n.actualizada_en desc limit 40) x;
$$;

-- Marcar leídas (p_ids null = todas las del usuario)
create or replace function public.wms_marcar_notificaciones(p_ids bigint[], p_usuario text default null)
returns integer language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  update wms_notificaciones set leida_en = now()
   where usuario = upper(btrim(coalesce(public.wms_usuario_efectivo(p_usuario), '')))
     and leida_en is null and (p_ids is null or id = any (p_ids));
  get diagnostics v_n = row_count;
  return v_n;
end $$;

grant execute on function public.wms_mis_notificaciones(text, text, bigint), public.wms_notificaciones_lista(text, text),
  public.wms_marcar_notificaciones(bigint[], text) to anon, authenticated, service_role;

notify pgrst, 'reload schema';
commit;

-- ------------------------------------------------------------------ verificación (todo true)
select json_build_object(
  'tabla', to_regclass('public.wms_notificaciones') is not null,
  'aviso_tareas_conteo', exists (select 1 from pg_trigger where tgname = 'trg_notif_tarea_conteo'),
  'aviso_pasillos_inventario', exists (select 1 from pg_trigger where tgname = 'trg_notif_invgen_asignacion'),
  'aviso_reconteos', exists (select 1 from pg_trigger where tgname = 'trg_notif_invgen_reconteo'),
  'aviso_inicio_conteo', exists (select 1 from pg_trigger where tgname = 'trg_notif_invgen_conteo'),
  'funciones_celular', to_regprocedure('public.wms_mis_notificaciones(text, text, bigint)') is not null
                       and to_regprocedure('public.wms_marcar_notificaciones(bigint[], text)') is not null
) as resultado_170;
-- FIN 170
