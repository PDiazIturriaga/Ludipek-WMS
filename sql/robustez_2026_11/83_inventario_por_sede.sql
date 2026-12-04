-- =====================================================================
-- LUDIPEK WMS · 83 INVENTARIO POR SEDE: PERÚ Y CONCEPCIÓN  (requiere 80 y 81; reemplaza sus funciones)
--
-- Un solo motor de inventario, con TABLAS SEPARADAS por sede:
--   · Perú        → esquema "peru", funciones pe_*  (productos desde NetSuite; compara contra NetSuite)
--   · Concepción  → esquema "ccp",  funciones cc_*  (productos y ubicaciones desde el WMS; compara contra
--                                                    la foto del WMS de Concepción Y contra NetSuite)
-- Las funciones se generan desde UNA plantilla (abajo), así Perú y Concepción se comportan igual y un
-- arreglo se hace una sola vez. Conteo ciego por ubicación (zona de piso, mini rack, altura o picking):
-- ubicación → producto (etiqueta, EAN o descripción) → lote → cajas + sueltas, o VACÍA.
-- Agrega: foto del WMS, ubicaciones y maestra desde el WMS, conciliación con columna WMS y zona gris.
-- Módulos: APP_INVENTARIO_PERU (18) · APP_INVENTARIO_CCP (19) · PC_INVENTARIO_PERU · PC_INVENTARIO_CCP.
-- Cada usuario ve solo los módulos que se le liberen en Admin › Usuarios.
-- Se puede ejecutar más de una vez.
-- =====================================================================
-- ⚠ {pe,cc}_maestra_desde_wms y {pe,cc}_buscar_sku se corrigen en el script 85: si vuelve a ejecutar este script, ejecute 85 después.
begin;

do $do$
declare
  s record;
  v_tpl text := $TPL$
create schema if not exists {S};
revoke all on schema {S} from public, anon, authenticated;
grant usage on schema {S} to service_role;

-- ---------------------------------------------------------------- maestros
create table if not exists {S}.ubicaciones (
  codigo      text primary key,
  pasillo     text not null,
  tipo        text not null default 'ALTURA' check (tipo in ('ALTURA', 'PICKING', 'PISO')),
  nivel       integer,
  orden       integer not null default 0,
  activo      boolean not null default true,
  creado_por  text, creado_en timestamptz not null default now()
);

create table if not exists {S}.maestra (
  sku              text primary key,
  descripcion      text,
  marca            text,
  codigo_barras    text,
  unidades_por_caja integer not null default 1 check (unidades_por_caja >= 1),
  ns_id            text,
  activo           boolean not null default true,
  actualizado_en   timestamptz not null default now()
);
create index if not exists ix_{P}_maestra_ean on {S}.maestra (codigo_barras);

-- ---------------------------------------------------------------- inventario
create table if not exists {S}.inventarios (
  id             bigserial primary key,
  codigo         text not null unique,
  nombre         text,
  estado         text not null default 'PREPARACION' check (estado in ('PREPARACION', 'CONTEO', 'CERRADO', 'ANULADO')),
  iniciado_en    timestamptz, iniciado_por text,
  foto_ns_en     timestamptz, foto_ns_por text,
  ns_ubicaciones text[] not null default '{}',
  stock_cargado  boolean not null default false,
  creado_por     text, creado_en timestamptz not null default now(),
  cerrado_por    text, cerrado_en timestamptz
);
create unique index if not exists ux_{P}_inv_abierto on {S}.inventarios ((true)) where estado in ('PREPARACION', 'CONTEO');

create table if not exists {S}.foto_ns (
  id            bigserial primary key,
  inventario_id bigint not null references {S}.inventarios(id) on delete cascade,
  ubicacion_ns  text not null default '',
  sku           text not null,
  lote          text not null default 'S/L',
  vencimiento   date,
  cantidad      numeric not null default 0,
  costo_unit    numeric
);
create index if not exists ix_{P}_foto_ns on {S}.foto_ns (inventario_id, sku);

create table if not exists {S}.inv_ubicaciones (
  inventario_id bigint not null references {S}.inventarios(id) on delete cascade,
  ubicacion     text not null,
  tipo          text not null,
  pasillo       text not null,
  orden         integer not null default 0,
  estado        text not null default 'PENDIENTE' check (estado in ('PENDIENTE', 'CONTADA', 'EN_RECONTEO')),
  tarea_final   bigint,
  primary key (inventario_id, ubicacion)
);

create table if not exists {S}.asignaciones (
  inventario_id bigint not null references {S}.inventarios(id) on delete cascade,
  pasillo       text not null,
  tipo          text not null,
  usuario       text not null,
  asignado_por  text, asignado_en timestamptz not null default now(),
  primary key (inventario_id, pasillo, tipo)
);

create table if not exists {S}.tareas (
  id            bigserial primary key,
  inventario_id bigint not null references {S}.inventarios(id) on delete cascade,
  ubicacion     text not null,
  tipo          text not null,
  pasillo       text not null,
  ronda         integer not null default 1,
  motivo        text not null default 'CONTEO',
  asignado_a    text,
  estado        text not null default 'PENDIENTE' check (estado in ('PENDIENTE', 'CONTADA', 'ANULADA')),
  resultado     text,
  contado_por   text, contado_en timestamptz,
  creado_en     timestamptz not null default now()
);
create index if not exists ix_{P}_tareas on {S}.tareas (inventario_id, estado);
create index if not exists ix_{P}_tareas_usr on {S}.tareas (inventario_id, asignado_a, estado);

create table if not exists {S}.conteos (
  id            bigserial primary key,
  tarea_id      bigint not null references {S}.tareas(id) on delete cascade,
  inventario_id bigint not null,
  ubicacion     text not null,
  sku           text not null,
  lote          text not null default 'S/L',
  vencimiento   date,
  cajas         integer not null default 0,
  sueltas       integer not null default 0,
  unidades      integer not null default 0,
  nuevo_sku     boolean not null default false,   -- SKU que no estaba en la maestra de {N}
  usuario       text,
  creado_en     timestamptz not null default now()
);
create index if not exists ix_{P}_conteos on {S}.conteos (tarea_id);
create index if not exists ix_{P}_conteos_inv on {S}.conteos (inventario_id, sku);

-- Stock del WMS {N} (se llena al cerrar el primer inventario con "cargar como stock inicial")
create table if not exists {S}.stock (
  id            bigserial primary key,
  ubicacion     text not null,
  sku           text not null,
  lote          text not null default 'S/L',
  vencimiento   date,
  unidades      integer not null default 0,
  inventario_id bigint,
  actualizado_en timestamptz not null default now()
);
create index if not exists ix_{P}_stock on {S}.stock (sku, lote);

do $$
declare t text;
begin
  foreach t in array array['ubicaciones', 'maestra', 'inventarios', 'foto_ns', 'inv_ubicaciones', 'asignaciones',
                           'tareas', 'conteos', 'stock'] loop
    execute format('alter table {S}.%I enable row level security', t);
    execute format('revoke all on {S}.%I from public, anon, authenticated', t);
    execute format('grant select, insert, update, delete on {S}.%I to service_role', t);
  end loop;
end $$;
grant usage, select on all sequences in schema {S} to service_role;

-- ---------------------------------------------------------------- utilidades
create or replace function public.{P}_lote(p text)
returns text language sql immutable as $$
  select coalesce(nullif(upper(regexp_replace(coalesce(p, ''), '^[[:space:]]+|[[:space:]]+$', '', 'g')), ''), 'S/L');
$$;

create or replace function public.{P}_sku(p text)
returns text language sql immutable as $$
  select upper(regexp_replace(coalesce(p, ''), '[[:space:]]+', '', 'g'));
$$;

create or replace function public.{P}_cnt(p_id bigint)
returns text language sql immutable as $$ select '{C}-' || lpad(p_id::text, 6, '0'); $$;

create or replace function public.{P}_fecha(p text)
returns date language plpgsql immutable as $$
declare t text := btrim(coalesce(p, ''));
begin
  if t = '' then return null; end if;
  if t ~ '^\d{4}-\d{1,2}-\d{1,2}' then return left(t, 10)::date; end if;
  if t ~ '^\d{1,2}[-/.]\d{1,2}[-/.]\d{4}' then
    return make_date(split_part(regexp_replace(t, '[/.]', '-', 'g'), '-', 3)::int,
                     split_part(regexp_replace(t, '[/.]', '-', 'g'), '-', 2)::int,
                     split_part(regexp_replace(t, '[/.]', '-', 'g'), '-', 1)::int);
  end if;
  return null;
exception when others then return null;
end $$;

create or replace function public.{P}_usuario(p_usuario text)
returns text language sql stable as $$
  select upper(btrim(coalesce(public.wms_usuario_efectivo(p_usuario), p_usuario, '')));
$$;

-- ---------------------------------------------------------------- PC: ubicaciones
-- Generador: pasillos A..F, columnas 1..N, niveles 1..M → A-01-01. Nivel de picking (por defecto 1) = PICKING.
create or replace function public.{P}_ubicaciones_generar(p_pasillos text[], p_columnas integer, p_niveles integer,
                                                         p_nivel_picking integer default 1, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_pas text; c int; n int; v_cod text; v_nuevas int := 0;
begin
  if coalesce(array_length(p_pasillos, 1), 0) = 0 or coalesce(p_columnas, 0) < 1 or coalesce(p_niveles, 0) < 1 then
    raise exception 'WMS: indique pasillos, columnas y niveles';
  end if;
  if p_columnas > 99 or p_niveles > 20 then raise exception 'WMS: máximo 99 columnas y 20 niveles por pasillo'; end if;
  foreach v_pas in array p_pasillos loop
    v_pas := upper(btrim(v_pas));
    continue when v_pas = '';
    for c in 1..p_columnas loop
      for n in 1..p_niveles loop
        v_cod := v_pas || '-' || lpad(c::text, 2, '0') || '-' || lpad(n::text, 2, '0');
        insert into {S}.ubicaciones (codigo, pasillo, tipo, nivel, orden, creado_por)
        values (v_cod, v_pas, case when n = coalesce(p_nivel_picking, 1) then 'PICKING' else 'ALTURA' end, n,
                c * 100 + n, nullif(upper(btrim(coalesce(p_usuario, ''))), ''))
        on conflict (codigo) do nothing;
        if found then v_nuevas := v_nuevas + 1; end if;
      end loop;
    end loop;
  end loop;
  return jsonb_build_object('creadas', v_nuevas, 'total', (select count(*) from {S}.ubicaciones where activo));
end $$;

-- Desde Excel: [{"codigo":"PISO-01","tipo":"PISO","pasillo":"PISO"}, ...]
create or replace function public.{P}_ubicaciones_cargar(p_filas jsonb, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb; v_cod text; v_tipo text; n int := 0;
begin
  for r in select * from jsonb_array_elements(coalesce(p_filas, '[]'::jsonb)) loop
    v_cod := upper(btrim(coalesce(r->>'codigo', '')));
    continue when v_cod = '';
    v_tipo := upper(btrim(coalesce(r->>'tipo', '')));
    if v_tipo not in ('ALTURA', 'PICKING', 'PISO') then
      v_tipo := case when v_cod ~ '^[A-Z]{1,2}-[0-9]{2}-01$' then 'PICKING'
                     when v_cod ~ '^[A-Z]{1,2}-[0-9]{2}-[0-9]{2}$' then 'ALTURA' else 'PISO' end;
    end if;
    insert into {S}.ubicaciones (codigo, pasillo, tipo, nivel, orden, creado_por)
    values (v_cod, coalesce(nullif(upper(btrim(r->>'pasillo')), ''), split_part(v_cod, '-', 1)), v_tipo,
            case when v_cod ~ '-[0-9]{2}$' then right(v_cod, 2)::int end, coalesce((r->>'orden')::int, 0),
            nullif(upper(btrim(coalesce(p_usuario, ''))), ''))
    on conflict (codigo) do update set tipo = excluded.tipo, pasillo = excluded.pasillo, activo = true;
    n := n + 1;
  end loop;
  return jsonb_build_object('cargadas', n, 'total', (select count(*) from {S}.ubicaciones where activo));
end $$;

create or replace function public.{P}_ubicaciones_lista()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(u) order by u.pasillo, u.orden, u.codigo), '[]'::jsonb) from {S}.ubicaciones u;
$$;

create or replace function public.{P}_ubicacion_activar(p_codigo text, p_activo boolean)
returns void language sql security definer set search_path = public as $$
  update {S}.ubicaciones set activo = p_activo where codigo = upper(btrim(p_codigo));
$$;

-- ---------------------------------------------------------------- PC: maestra (desde NetSuite)
-- [{"sku":"X","descripcion":"..","marca":"..","codigo_barras":"..","unidades_por_caja":12,"ns_id":"123"}]
create or replace function public.{P}_maestra_cargar(p_filas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb; n int := 0; v_sku text;
begin
  for r in select * from jsonb_array_elements(coalesce(p_filas, '[]'::jsonb)) loop
    v_sku := public.{P}_sku(r->>'sku');
    continue when v_sku = '';
    insert into {S}.maestra (sku, descripcion, marca, codigo_barras, unidades_por_caja, ns_id)
    values (v_sku, nullif(btrim(r->>'descripcion'), ''), nullif(btrim(r->>'marca'), ''), nullif(btrim(r->>'codigo_barras'), ''),
            greatest(coalesce((r->>'unidades_por_caja')::int, 1), 1), nullif(btrim(r->>'ns_id'), ''))
    on conflict (sku) do update
      set descripcion = coalesce(excluded.descripcion, {S}.maestra.descripcion),
          marca = coalesce(excluded.marca, {S}.maestra.marca),
          codigo_barras = coalesce({S}.maestra.codigo_barras, excluded.codigo_barras),   -- no pisa lo editado en el WMS
          ns_id = coalesce(excluded.ns_id, {S}.maestra.ns_id),
          actualizado_en = now();
    n := n + 1;
  end loop;
  return jsonb_build_object('cargados', n, 'total', (select count(*) from {S}.maestra where activo));
end $$;

create or replace function public.{P}_maestra_lista()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(m) order by m.sku), '[]'::jsonb) from {S}.maestra m;
$$;

create or replace function public.{P}_maestra_editar(p_sku text, p_unidades_por_caja integer, p_codigo_barras text default null)
returns void language sql security definer set search_path = public as $$
  update {S}.maestra set unidades_por_caja = greatest(coalesce(p_unidades_por_caja, unidades_por_caja), 1),
                          codigo_barras = coalesce(nullif(btrim(p_codigo_barras), ''), codigo_barras),
                          actualizado_en = now()
   where sku = public.{P}_sku(p_sku);
$$;

-- ---------------------------------------------------------------- PC: inventario
create or replace function public.{P}_inv_crear(p_nombre text default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_anio int := extract(year from now() at time zone '{TZ}')::int; v_n int; e {S}.inventarios;
begin
  if exists (select 1 from {S}.inventarios where estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: ya hay un inventario de {N} abierto. Ciérrelo o anúlelo antes de crear otro.';
  end if;
  select count(*) + 1 into v_n from {S}.inventarios where codigo like '{C}-INV-' || v_anio || '-%';
  insert into {S}.inventarios (codigo, nombre, creado_por)
  values ('{C}-INV-' || v_anio || '-' || lpad(v_n::text, 2, '0'), nullif(btrim(coalesce(p_nombre, '')), ''),
          nullif(upper(btrim(coalesce(p_usuario, ''))), ''))
  returning * into e;
  return to_jsonb(e);
end $$;

create or replace function public.{P}_inv_lista()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(e) order by e.id desc), '[]'::jsonb) from {S}.inventarios e;
$$;

create or replace function public.{P}_inv_anular(p_inv bigint, p_usuario text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  update {S}.inventarios set estado = 'ANULADO', cerrado_por = upper(btrim(coalesce(p_usuario, ''))), cerrado_en = now()
   where id = p_inv and estado in ('PREPARACION', 'CONTEO');
  if not found then raise exception 'WMS: solo se anula un inventario en preparación o en conteo'; end if;
end $$;

-- Crea una tarea por ubicación activa (repetible mientras nadie haya contado)
create or replace function public.{P}_inv_iniciar(p_inv bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare e {S}.inventarios; n int;
begin
  select * into e from {S}.inventarios where id = p_inv for update;
  if not found or e.estado not in ('PREPARACION', 'CONTEO') then raise exception 'WMS: el inventario no está abierto'; end if;
  if exists (select 1 from {S}.tareas where inventario_id = p_inv and contado_en is not null) then
    raise exception 'WMS: ya hay conteos; no se pueden volver a generar las tareas';
  end if;
  if not exists (select 1 from {S}.ubicaciones where activo) then
    raise exception 'WMS: primero cree las ubicaciones de {N} (Productos y ubicaciones)';
  end if;
  delete from {S}.tareas where inventario_id = p_inv;
  delete from {S}.inv_ubicaciones where inventario_id = p_inv;
  insert into {S}.inv_ubicaciones (inventario_id, ubicacion, tipo, pasillo, orden)
  select p_inv, codigo, tipo, pasillo, row_number() over (order by pasillo, orden, codigo) from {S}.ubicaciones where activo;
  get diagnostics n = row_count;
  insert into {S}.tareas (inventario_id, ubicacion, tipo, pasillo, ronda, asignado_a)
  select u.inventario_id, u.ubicacion, u.tipo, u.pasillo, 1, a.usuario
    from {S}.inv_ubicaciones u
    left join {S}.asignaciones a on a.inventario_id = u.inventario_id and a.pasillo = u.pasillo and a.tipo = u.tipo
   where u.inventario_id = p_inv;
  update {S}.inventarios set estado = 'CONTEO', iniciado_en = now(), iniciado_por = upper(btrim(coalesce(p_usuario, '')))
   where id = p_inv;
  return jsonb_build_object('ubicaciones', n);
end $$;

create or replace function public.{P}_inv_cargar_foto_ns(p_inv bigint, p_filas jsonb, p_ubicaciones_ns text[] default null,
                                                        p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not exists (select 1 from {S}.inventarios where id = p_inv and estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: el inventario no está abierto';
  end if;
  delete from {S}.foto_ns where inventario_id = p_inv;
  insert into {S}.foto_ns (inventario_id, ubicacion_ns, sku, lote, vencimiento, cantidad, costo_unit)
  select p_inv, coalesce(r->>'ubicacion_ns', ''), public.{P}_sku(r->>'sku'), public.{P}_lote(r->>'lote'),
         public.{P}_fecha(r->>'vencimiento'), coalesce((r->>'cantidad')::numeric, 0), (r->>'costo_unit')::numeric
    from jsonb_array_elements(coalesce(p_filas, '[]'::jsonb)) r
   where coalesce(r->>'sku', '') <> '';
  get diagnostics n = row_count;
  update {S}.inventarios set foto_ns_en = now(), foto_ns_por = upper(btrim(coalesce(p_usuario, ''))),
                              ns_ubicaciones = coalesce(p_ubicaciones_ns, ns_ubicaciones)
   where id = p_inv;
  return jsonb_build_object('filas', n);
end $$;

create or replace function public.{P}_inv_asignar(p_inv bigint, p_pasillo text, p_tipo text, p_asignado text, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_pas text := upper(btrim(coalesce(p_pasillo, ''))); v_tipo text := upper(btrim(coalesce(p_tipo, '')));
        v_asig text := nullif(upper(btrim(coalesce(p_asignado, ''))), ''); n int;
begin
  if not exists (select 1 from {S}.inventarios where id = p_inv and estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: el inventario no está abierto';
  end if;
  if v_asig is null then
    delete from {S}.asignaciones where inventario_id = p_inv and pasillo = v_pas and tipo = v_tipo;
  else
    insert into {S}.asignaciones (inventario_id, pasillo, tipo, usuario, asignado_por)
    values (p_inv, v_pas, v_tipo, v_asig, upper(btrim(coalesce(p_usuario, ''))))
    on conflict (inventario_id, pasillo, tipo) do update set usuario = excluded.usuario, asignado_por = excluded.asignado_por,
                                                             asignado_en = now();
  end if;
  update {S}.tareas set asignado_a = v_asig
   where inventario_id = p_inv and pasillo = v_pas and tipo = v_tipo and ronda = 1 and estado = 'PENDIENTE';
  get diagnostics n = row_count;
  return jsonb_build_object('tareas', n);
end $$;

create or replace function public.{P}_inv_asignar_tarea(p_tarea bigint, p_asignado text)
returns void language plpgsql security definer set search_path = public as $$
declare t {S}.tareas; v_asig text := nullif(upper(btrim(coalesce(p_asignado, ''))), '');
begin
  select * into t from {S}.tareas where id = p_tarea and estado = 'PENDIENTE' for update;
  if not found then raise exception 'WMS: la tarea no está pendiente'; end if;
  if t.ronda > 1 and v_asig is not null and exists (
       select 1 from {S}.tareas x where x.inventario_id = t.inventario_id and x.ubicacion = t.ubicacion
          and x.ronda < t.ronda and upper(coalesce(x.contado_por, '')) = v_asig) then
    raise exception 'WMS: el reconteo debe hacerlo un usuario distinto a quien ya contó %', t.ubicacion;
  end if;
  update {S}.tareas set asignado_a = v_asig where id = p_tarea;
end $$;

-- ---------------------------------------------------------------- celular
create or replace function public.{P}_mis_tareas(p_usuario text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_usr text := public.{P}_usuario(p_usuario); e {S}.inventarios;
begin
  select * into e from {S}.inventarios where estado = 'CONTEO' order by id desc limit 1;
  if not found then return jsonb_build_object('evento', null); end if;
  return jsonb_build_object(
    'evento', jsonb_build_object('id', e.id, 'codigo', e.codigo, 'nombre', e.nombre),
    'usuario', v_usr,
    'tareas', coalesce((select jsonb_agg(jsonb_build_object(
                  'id', t.id, 'conteo', public.{P}_cnt(t.id), 'ubicacion', t.ubicacion, 'tipo', t.tipo, 'pasillo', t.pasillo,
                  'ronda', t.ronda, 'motivo', t.motivo, 'estado', t.estado, 'resultado', t.resultado, 'contado_en', t.contado_en)
                order by (t.estado <> 'PENDIENTE'), t.ronda desc, u.orden)
                from {S}.tareas t join {S}.inv_ubicaciones u on u.inventario_id = t.inventario_id and u.ubicacion = t.ubicacion
               where t.inventario_id = e.id and t.estado <> 'ANULADA'
                 and (upper(coalesce(t.asignado_a, '')) = v_usr or upper(coalesce(t.contado_por, '')) = v_usr)), '[]'::jsonb));
end $$;

-- Producto por etiqueta (SKU), código de barras o texto. Sin cantidades. Lotes conocidos = foto NetSuite.
create or replace function public.{P}_buscar_sku(p_texto text)
returns jsonb language sql stable security definer set search_path = public as $$
  with q as (select btrim(coalesce(p_texto, '')) t),
  inv as (select id from {S}.inventarios where estado = 'CONTEO' order by id desc limit 1),
  m as (
    select x.*, case when x.sku = public.{P}_sku(q.t) or x.codigo_barras = q.t then 0 else 1 end prioridad
      from {S}.maestra x, q
     where q.t <> '' and x.activo
       and (x.sku = public.{P}_sku(q.t) or x.codigo_barras = q.t
            or (length(q.t) >= 3 and (x.sku ilike '%' || q.t || '%' or x.descripcion ilike '%' || q.t || '%')))
     order by prioridad, x.sku limit 25
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'sku', m.sku, 'descripcion', m.descripcion, 'marca', m.marca, 'multiplo', m.unidades_por_caja,
           'exacto', m.prioridad = 0,
           'lotes', coalesce((select jsonb_agg(distinct jsonb_build_object('lote', f.lote, 'vencimiento', f.vencimiento))
                                from {S}.foto_ns f, inv where f.inventario_id = inv.id and f.sku = m.sku), '[]'::jsonb))
         order by m.prioridad, m.sku), '[]'::jsonb)
    from m;
$$;

-- Registrar el conteo de una ubicación.
-- p_lineas = [{"sku":"X","lote":"L","vencimiento":"31-12-2027","cajas":5,"sueltas":3}]   p_vacia = true si no hay nada
create or replace function public.{P}_registrar(p_tarea bigint, p_lineas jsonb, p_vacia boolean default false,
                                               p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.{P}_usuario(p_usuario);
  t {S}.tareas; r jsonb; v_sku text; v_mult int; v_cajas int; v_sueltas int; v_unid int; v_nuevo boolean;
begin
  select * into t from {S}.tareas where id = p_tarea for update;
  if not found then raise exception 'WMS: conteo % no existe', p_tarea; end if;
  if t.estado <> 'PENDIENTE' then raise exception 'WMS: % (%) ya fue contado', public.{P}_cnt(t.id), t.ubicacion; end if;
  if not exists (select 1 from {S}.inventarios where id = t.inventario_id and estado = 'CONTEO') then
    raise exception 'WMS: el inventario no está en conteo';
  end if;
  if upper(coalesce(t.asignado_a, '')) <> v_usr and not public.wms_es_admin(v_usr) then
    raise exception 'WMS: % está asignada a %', t.ubicacion, coalesce(t.asignado_a, 'nadie (pida que se la asignen)');
  end if;
  if t.ronda > 1 and exists (select 1 from {S}.tareas x where x.inventario_id = t.inventario_id and x.ubicacion = t.ubicacion
                                and x.ronda < t.ronda and upper(coalesce(x.contado_por, '')) = v_usr) then
    raise exception 'WMS: el reconteo de % lo debe hacer otro usuario', t.ubicacion;
  end if;
  if not coalesce(p_vacia, false) and jsonb_array_length(coalesce(p_lineas, '[]'::jsonb)) = 0 then
    raise exception 'WMS: ingrese lo contado o marque la ubicación como VACÍA';
  end if;
  delete from {S}.conteos where tarea_id = p_tarea;
  if not coalesce(p_vacia, false) then
    for r in select * from jsonb_array_elements(p_lineas) loop
      v_sku := public.{P}_sku(r->>'sku');
      if v_sku = '' then raise exception 'WMS: falta el SKU en una línea'; end if;
      select unidades_por_caja into v_mult from {S}.maestra where sku = v_sku;
      v_nuevo := not found;
      v_mult := coalesce(v_mult, greatest(coalesce((r->>'multiplo')::int, 1), 1));
      v_cajas := greatest(coalesce((r->>'cajas')::int, 0), 0);
      v_sueltas := greatest(coalesce((r->>'sueltas')::int, 0), 0);
      v_unid := v_cajas * v_mult + v_sueltas;
      if v_unid <= 0 then raise exception 'WMS: la línea de % no tiene cantidad', v_sku; end if;
      insert into {S}.conteos (tarea_id, inventario_id, ubicacion, sku, lote, vencimiento, cajas, sueltas, unidades, nuevo_sku, usuario)
      values (p_tarea, t.inventario_id, t.ubicacion, v_sku, public.{P}_lote(r->>'lote'), public.{P}_fecha(r->>'vencimiento'),
              v_cajas, v_sueltas, v_unid, v_nuevo, v_usr);
    end loop;
  end if;
  update {S}.tareas set estado = 'CONTADA', resultado = case when coalesce(p_vacia, false) then 'VACIA' else 'CON_STOCK' end,
                         contado_por = v_usr, contado_en = now()
   where id = p_tarea;
  -- vale el último conteo de la ubicación
  update {S}.inv_ubicaciones u
     set tarea_final = p_tarea,
         estado = case when exists (select 1 from {S}.tareas x where x.inventario_id = t.inventario_id and x.ubicacion = t.ubicacion
                                     and x.estado = 'PENDIENTE') then 'EN_RECONTEO' else 'CONTADA' end
   where u.inventario_id = t.inventario_id and u.ubicacion = t.ubicacion;
  return jsonb_build_object('conteo', public.{P}_cnt(p_tarea), 'ubicacion', t.ubicacion, 'estado', 'REGISTRADO');
end $$;

-- ---------------------------------------------------------------- PC: tablero, conciliación, reconteo y cierre
create or replace function public.{P}_inv_tablero(p_inv bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  with u as (select * from {S}.inv_ubicaciones where inventario_id = p_inv),
  t as (select * from {S}.tareas where inventario_id = p_inv and estado <> 'ANULADA'),
  por_usr as (
    select coalesce(t.asignado_a, 'SIN ASIGNAR') usuario, count(*) total,
           count(*) filter (where t.estado = 'CONTADA') contadas, count(*) filter (where t.estado = 'PENDIENTE') pendientes,
           count(*) filter (where t.estado = 'PENDIENTE' and t.ronda > 1) reconteos_pend,
           count(*) filter (where t.resultado = 'VACIA') vacias,
           min(t.contado_en) primero, max(t.contado_en) ultimo,
           string_agg(distinct t.pasillo || ' ' || initcap(t.tipo), ', ') pasillos
      from t group by 1)
  select jsonb_build_object(
    'evento', (select to_jsonb(e) from {S}.inventarios e where e.id = p_inv),
    'resumen', (select jsonb_build_object('ubicaciones', count(*), 'pendientes', count(*) filter (where estado = 'PENDIENTE'),
                  'en_reconteo', count(*) filter (where estado = 'EN_RECONTEO'), 'contadas', count(*) filter (where estado = 'CONTADA'),
                  'vacias', (select count(*) from t where t.resultado = 'VACIA' and t.id in (select tarea_final from u)),
                  'sin_asignar', (select count(*) from t where t.estado = 'PENDIENTE' and t.asignado_a is null),
                  'skus_nuevos', (select count(distinct c.sku) from {S}.conteos c where c.inventario_id = p_inv and c.nuevo_sku))
                from u),
    'usuarios', coalesce((select jsonb_agg(jsonb_build_object('usuario', usuario, 'total', total, 'contadas', contadas,
                  'pendientes', pendientes, 'reconteos_pend', reconteos_pend, 'vacias', vacias, 'pasillos', pasillos,
                  'primero', primero, 'ultimo', ultimo,
                  'ritmo_hora', case when contadas > 1 and ultimo > primero
                                     then round(contadas / greatest(extract(epoch from ultimo - primero) / 3600.0, 0.05), 1) end)
                  order by usuario = 'SIN ASIGNAR', usuario) from por_usr), '[]'::jsonb),
    'pasillos', coalesce((select jsonb_agg(jsonb_build_object('pasillo', pasillo, 'tipo', tipo, 'total', n, 'pendientes', p,
                  'en_reconteo', r, 'contadas', c,
                  'asignado', (select a.usuario from {S}.asignaciones a where a.inventario_id = p_inv and a.pasillo = x.pasillo and a.tipo = x.tipo))
                  order by tipo, pasillo) from (
                    select pasillo, tipo, count(*) n, count(*) filter (where estado = 'PENDIENTE') p,
                           count(*) filter (where estado = 'EN_RECONTEO') r, count(*) filter (where estado = 'CONTADA') c
                      from u group by pasillo, tipo) x), '[]'::jsonb),
    'ultimos', coalesce((select jsonb_agg(z order by z->>'contado_en' desc) from (
                  select jsonb_build_object('id', t.id, 'conteo', public.{P}_cnt(t.id), 'ubicacion', t.ubicacion, 'tipo', t.tipo,
                         'ronda', t.ronda, 'motivo', t.motivo, 'usuario', t.contado_por, 'contado_en', t.contado_en,
                         'resultado', t.resultado,
                         'unidades', (select coalesce(sum(c.unidades), 0) from {S}.conteos c where c.tarea_id = t.id),
                         'skus', (select count(distinct c.sku) from {S}.conteos c where c.tarea_id = t.id)) z
                    from t where t.contado_en is not null order by t.contado_en desc limit 300) q), '[]'::jsonb),
    'reconteos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'conteo', public.{P}_cnt(t.id), 'ubicacion', t.ubicacion,
                  'ronda', t.ronda, 'motivo', t.motivo, 'asignado_a', t.asignado_a,
                  'contaron', (select string_agg(x.contado_por, ', ' order by x.ronda) from t x where x.ubicacion = t.ubicacion and x.contado_en is not null))
                  order by t.id) from t where t.estado = 'PENDIENTE' and t.ronda > 1), '[]'::jsonb));
$$;

create or replace function public.{P}_inv_detalle_ubicacion(p_inv bigint, p_ubicacion text)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'conteo', public.{P}_cnt(t.id), 'ronda', t.ronda, 'motivo', t.motivo,
           'estado', t.estado, 'usuario', t.contado_por, 'contado_en', t.contado_en, 'asignado_a', t.asignado_a,
           'lineas', coalesce((select jsonb_agg(jsonb_build_object('sku', c.sku, 'lote', c.lote, 'vencimiento', c.vencimiento,
                                 'cajas', c.cajas, 'sueltas', c.sueltas, 'unidades', c.unidades, 'nuevo_sku', c.nuevo_sku) order by c.sku)
                                from {S}.conteos c where c.tarea_id = t.id), '[]'::jsonb)) order by t.ronda), '[]'::jsonb)
    from {S}.tareas t where t.inventario_id = p_inv and t.ubicacion = upper(btrim(p_ubicacion)) and t.estado <> 'ANULADA';
$$;

-- Reconteo dirigido: para cada SKU con diferencia (o los indicados), recontar TODAS las ubicaciones donde se encontró,
-- por un usuario distinto al último que contó cada ubicación.
create or replace function public.{P}_inv_generar_reconteos(p_inv bigint, p_skus text[] default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_skus text[]; u record; v_asig text; v_n int := 0;
begin
  if not exists (select 1 from {S}.inventarios where id = p_inv and estado = 'CONTEO') then
    raise exception 'WMS: el inventario no está en conteo';
  end if;
  if p_skus is not null and cardinality(p_skus) > 0 then
    v_skus := array(select public.{P}_sku(x) from unnest(p_skus) x);
  else
    select array_agg(distinct f->>'sku') into v_skus
      from jsonb_array_elements(public.{P}_inv_conciliacion(p_inv)->'filas') f
     where ((f->>'dif')::numeric <> 0 or coalesce((f->>'dif_wms')::numeric, 0) <> 0)
       and coalesce((f->>'fisico')::numeric, 0) > 0;
  end if;
  if coalesce(cardinality(v_skus), 0) = 0 then return jsonb_build_object('reconteos', 0, 'skus', 0); end if;

  for u in
    select iu.ubicacion, iu.tipo, iu.pasillo, tf.contado_por,
           string_agg(distinct c.sku, ', ') skus, (select max(ronda) from {S}.tareas x
                                                    where x.inventario_id = p_inv and x.ubicacion = iu.ubicacion) ronda
      from {S}.inv_ubicaciones iu
      join {S}.tareas tf on tf.id = iu.tarea_final
      join {S}.conteos c on c.tarea_id = iu.tarea_final and c.sku = any(v_skus)
     where iu.inventario_id = p_inv and iu.estado = 'CONTADA'
     group by iu.ubicacion, iu.tipo, iu.pasillo, tf.contado_por
  loop
    select a.usuario into v_asig
      from (select distinct usuario from {S}.asignaciones where inventario_id = p_inv) a
     where upper(a.usuario) <> upper(coalesce(u.contado_por, ''))
     order by (select count(*) from {S}.tareas p where p.inventario_id = p_inv and p.estado = 'PENDIENTE'
                and upper(coalesce(p.asignado_a, '')) = upper(a.usuario)), a.usuario
     limit 1;
    insert into {S}.tareas (inventario_id, ubicacion, tipo, pasillo, ronda, motivo, asignado_a)
    values (p_inv, u.ubicacion, u.tipo, u.pasillo, u.ronda + 1, left('RECONTEO ' || u.skus, 200), v_asig);
    update {S}.inv_ubicaciones set estado = 'EN_RECONTEO' where inventario_id = p_inv and ubicacion = u.ubicacion;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('reconteos', v_n, 'skus', cardinality(v_skus));
end $$;

-- Cierre: exige todo contado. Con p_cargar_stock, el físico queda como stock del WMS {N} (reemplaza el anterior).
create or replace function public.{P}_inv_cerrar(p_inv bigint, p_cargar_stock boolean default true, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare n int := 0;
begin
  if not exists (select 1 from {S}.inventarios where id = p_inv and estado = 'CONTEO') then
    raise exception 'WMS: el inventario no está en conteo';
  end if;
  if exists (select 1 from {S}.tareas where inventario_id = p_inv and estado = 'PENDIENTE') then
    raise exception 'WMS: faltan % conteos o reconteos por hacer',
      (select count(*) from {S}.tareas where inventario_id = p_inv and estado = 'PENDIENTE');
  end if;
  if p_cargar_stock then
    delete from {S}.stock;
    insert into {S}.stock (ubicacion, sku, lote, vencimiento, unidades, inventario_id)
    select c.ubicacion, c.sku, c.lote, min(c.vencimiento), sum(c.unidades), p_inv
      from {S}.inv_ubicaciones u join {S}.conteos c on c.tarea_id = u.tarea_final
     where u.inventario_id = p_inv
     group by c.ubicacion, c.sku, c.lote;
    get diagnostics n = row_count;
  end if;
  update {S}.inventarios set estado = 'CERRADO', stock_cargado = p_cargar_stock,
                              cerrado_por = upper(btrim(coalesce(p_usuario, ''))), cerrado_en = now()
   where id = p_inv;
  return jsonb_build_object('estado', 'CERRADO', 'filas_stock', n);
end $$;

create table if not exists {S}.zona_gris (
  id            bigserial primary key,
  inventario_id bigint not null references {S}.inventarios(id) on delete cascade,
  sku           text not null,
  lote          text not null default 'S/L',
  cantidad      numeric not null check (cantidad > 0),
  documento     text,
  cliente       text,
  ubicacion_ns  text,
  origen        text not null default 'MANUAL' check (origen in ('NETSUITE', 'EXCEL', 'MANUAL')),
  creado_por    text,
  creado_en     timestamptz not null default now()
);
create index if not exists ix_{P}_zona_gris on {S}.zona_gris (inventario_id, sku);
alter table {S}.zona_gris enable row level security;
revoke all on {S}.zona_gris from public, anon, authenticated;
grant select, insert, update, delete on {S}.zona_gris to service_role;
grant usage, select on all sequences in schema {S} to service_role;


-- ---------------------------------------------------------------- zona gris
-- p_filas = [{"sku","lote","cantidad","documento","cliente","ubicacion_ns"}]. p_reemplazar borra antes lo del mismo origen.
create or replace function public.{P}_inv_zona_gris_cargar(p_inv bigint, p_filas jsonb, p_origen text default 'EXCEL',
                                                          p_reemplazar boolean default true, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_origen text := upper(coalesce(p_origen, 'EXCEL')); n int;
begin
  if not exists (select 1 from {S}.inventarios where id = p_inv and estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: el inventario no está abierto';
  end if;
  if p_reemplazar then delete from {S}.zona_gris where inventario_id = p_inv and origen = v_origen; end if;
  insert into {S}.zona_gris (inventario_id, sku, lote, cantidad, documento, cliente, ubicacion_ns, origen, creado_por)
  select p_inv, public.{P}_sku(r->>'sku'), public.{P}_lote(r->>'lote'), (r->>'cantidad')::numeric,
         nullif(btrim(r->>'documento'), ''), nullif(btrim(r->>'cliente'), ''), nullif(btrim(r->>'ubicacion_ns'), ''),
         v_origen, nullif(upper(btrim(coalesce(p_usuario, ''))), '')
    from jsonb_array_elements(coalesce(p_filas, '[]'::jsonb)) r
   where public.{P}_sku(r->>'sku') <> '' and coalesce(nullif(btrim(r->>'cantidad'), '')::numeric, 0) > 0;
  get diagnostics n = row_count;
  return jsonb_build_object('cargadas', n,
                            'total', (select count(*) from {S}.zona_gris where inventario_id = p_inv),
                            'unidades', (select coalesce(sum(cantidad), 0) from {S}.zona_gris where inventario_id = p_inv));
end $$;

create or replace function public.{P}_inv_zona_gris_lista(p_inv bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(z) || jsonb_build_object('descripcion', m.descripcion) order by z.sku, z.lote, z.documento), '[]'::jsonb)
    from {S}.zona_gris z left join {S}.maestra m on m.sku = z.sku
   where z.inventario_id = p_inv;
$$;

create or replace function public.{P}_inv_zona_gris_borrar(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from {S}.zona_gris z using {S}.inventarios e
   where z.id = p_id and e.id = z.inventario_id and e.estado in ('PREPARACION', 'CONTEO');
  if not found then raise exception 'WMS: no se puede borrar (no existe o el inventario está cerrado)'; end if;
end $$;


-- ================================================================ AGREGADO 83: WMS como fuente (Concepción)
alter table {S}.inventarios add column if not exists foto_wms_en timestamptz;
alter table {S}.inventarios add column if not exists foto_wms_por text;
alter table {S}.inventarios add column if not exists bodega_wms text;

create table if not exists {S}.foto_wms (
  id            bigserial primary key,
  inventario_id bigint not null references {S}.inventarios(id) on delete cascade,
  ubicacion     text,
  sku           text not null,
  lote          text not null default 'S/L',
  vencimiento   date,
  unidades      numeric not null default 0,
  lpn           text
);
create index if not exists ix_{P}_foto_wms on {S}.foto_wms (inventario_id, sku);
alter table {S}.foto_wms enable row level security;
revoke all on {S}.foto_wms from public, anon, authenticated;
grant select, insert, update, delete on {S}.foto_wms to service_role;
grant usage, select on all sequences in schema {S} to service_role;

-- Foto del stock del WMS de la bodega (al iniciar el inventario). Se puede repetir mientras nadie haya contado.
create or replace function public.{P}_inv_foto_wms(p_inv bigint, p_bodega text, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare n int; v_bod text := public.wms_bodega_valida(p_bodega);
begin
  if not exists (select 1 from {S}.inventarios where id = p_inv and estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: el inventario no está abierto';
  end if;
  if exists (select 1 from {S}.tareas where inventario_id = p_inv and contado_en is not null) then
    raise exception 'WMS: ya hay conteos; la foto del WMS se toma antes de empezar a contar';
  end if;
  delete from {S}.foto_wms where inventario_id = p_inv;
  insert into {S}.foto_wms (inventario_id, ubicacion, sku, lote, vencimiento, unidades, lpn)
  select p_inv, upper(btrim(coalesce(b.codigo_ubicacion, ''))), public.{P}_sku(b.sku), public.{P}_lote(b.lote),
         coalesce(b.fecha_vencimiento, public.{P}_fecha(b.fecha_vencimiento_cl)), b.cantidad_unidades,
         nullif(btrim(coalesce(b.lpn, b.lpn_origen, '')), '')
    from public.bodega_inventario_ubicacion b
   where b.bodega = v_bod and coalesce(b.cantidad_unidades, 0) > 0;
  get diagnostics n = row_count;
  update {S}.inventarios set foto_wms_en = now(), foto_wms_por = upper(btrim(coalesce(p_usuario, ''))), bodega_wms = v_bod
   where id = p_inv;
  return jsonb_build_object('filas', n, 'unidades', (select coalesce(sum(unidades), 0) from {S}.foto_wms where inventario_id = p_inv));
end $$;

-- Ubicaciones desde el WMS de la bodega (maestra de ubicaciones + las que tienen stock)
create or replace function public.{P}_ubicaciones_desde_wms(p_bodega text, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_bod text := public.wms_bodega_valida(p_bodega); n int;
begin
  with u as (
    select upper(btrim(codigo_ubicacion)) cod, nullif(upper(btrim(coalesce(pasillo, zona, ''))), '') pas,
           upper(coalesce(tipo_ubicacion, tipo_almacenamiento, '')) t
      from public.bodega_ubicaciones where bodega = v_bod and nullif(btrim(codigo_ubicacion), '') is not null
    union
    select distinct upper(btrim(codigo_ubicacion)), null, ''
      from public.bodega_inventario_ubicacion where bodega = v_bod and nullif(btrim(codigo_ubicacion), '') is not null)
  insert into {S}.ubicaciones (codigo, pasillo, tipo, nivel, orden, creado_por)
  select cod, coalesce(max(pas), split_part(cod, '-', 1)),
         case when bool_or(t like '%PICK%') or cod ~ '^[A-Z]{1,2}-[0-9]{2}-01$' then 'PICKING'
              when cod ~ '^[A-Z]{1,2}-[0-9]{2}-[0-9]{2}$' then 'ALTURA' else 'PISO' end,
         case when cod ~ '-[0-9]{2}$' then right(cod, 2)::int end, 0, nullif(upper(btrim(coalesce(p_usuario, ''))), '')
    from u group by cod
  on conflict (codigo) do update set activo = true;
  get diagnostics n = row_count;
  return jsonb_build_object('cargadas', n, 'total', (select count(*) from {S}.ubicaciones where activo));
end $$;

-- Productos desde la maestra del WMS (SKU, descripción, EAN y unidades por caja)
create or replace function public.{P}_maestra_desde_wms()
returns jsonb language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into {S}.maestra (sku, descripcion, marca, codigo_barras, unidades_por_caja)
  select distinct on (public.{P}_sku(m.sku)) public.{P}_sku(m.sku), nullif(btrim(m.descripcion), ''), nullif(btrim(m.marca), ''),
         nullif(btrim(m.codigo_barras), ''), greatest(coalesce(m.multiplo, 1), 1)
    from public.maestra_sku m
   where coalesce(m.activo, true) and public.{P}_sku(m.sku) <> ''
   order by public.{P}_sku(m.sku), m.updated_at desc nulls last
  on conflict (sku) do update
    set descripcion = coalesce(excluded.descripcion, {S}.maestra.descripcion), marca = coalesce(excluded.marca, {S}.maestra.marca),
        codigo_barras = coalesce({S}.maestra.codigo_barras, excluded.codigo_barras),
        unidades_por_caja = excluded.unidades_por_caja, actualizado_en = now();
  get diagnostics n = row_count;
  return jsonb_build_object('cargados', n, 'total', (select count(*) from {S}.maestra where activo));
end $$;

-- ---------------------------------------------------------------- conciliación: físico (+ zona gris) vs NetSuite y vs WMS
create or replace function public.{P}_inv_conciliacion(p_inv bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  with e as (select * from {S}.inventarios where id = p_inv),
  fis as (select c.sku, c.lote, sum(c.unidades) un, min(c.vencimiento) venc,
                 string_agg(distinct c.ubicacion, ', ') ubicaciones, bool_or(c.nuevo_sku) nuevo
            from {S}.inv_ubicaciones u join {S}.conteos c on c.tarea_id = u.tarea_final
           where u.inventario_id = p_inv group by 1, 2),
  ns as (select n.sku, n.lote, sum(n.cantidad) un, max(n.costo_unit) costo, min(n.vencimiento) venc
           from {S}.foto_ns n, e
          where n.inventario_id = p_inv and (cardinality(e.ns_ubicaciones) = 0 or n.ubicacion_ns = any(e.ns_ubicaciones))
          group by 1, 2),
  wms as (select sku, lote, sum(unidades) un, string_agg(distinct ubicacion, ', ') ubic
            from {S}.foto_wms where inventario_id = p_inv group by 1, 2),
  zg as (select sku, lote, sum(cantidad) un, string_agg(distinct documento, ', ') docs
           from {S}.zona_gris where inventario_id = p_inv group by 1, 2),
  pool as (select sku, un, docs from zg where lote = 'S/L'),
  k as (select sku, lote from fis union select sku, lote from ns union select sku, lote from wms
        union select sku, lote from zg where lote <> 'S/L'),
  b as (select k.sku, k.lote, m.descripcion, coalesce(fis.venc, ns.venc) venc, fis.ubicaciones, wms.ubic ubic_wms,
               coalesce(fis.un, 0) fisico, ns.un ns, wms.un wms, ns.costo, coalesce(fis.nuevo, false) nuevo,
               case when k.lote <> 'S/L' then coalesce(zl.un, 0) else 0 end zg_lote,
               case when k.lote <> 'S/L' then zl.docs end docs_lote
          from k left join fis on fis.sku = k.sku and fis.lote = k.lote
                 left join ns on ns.sku = k.sku and ns.lote = k.lote
                 left join wms on wms.sku = k.sku and wms.lote = k.lote
                 left join zg zl on zl.sku = k.sku and zl.lote = k.lote
                 left join {S}.maestra m on m.sku = k.sku),
  b2 as (select b.*, greatest(coalesce(b.ns, 0) - b.fisico - b.zg_lote, 0) falt from b),
  b3 as (select b2.*, coalesce(p.un, 0) pool_un, p.docs pool_docs,
                sum(b2.falt) over (partition by b2.sku order by (b2.lote <> 'S/L'), b2.venc nulls last, b2.lote
                                   rows between unbounded preceding and current row) - b2.falt cum_prev
           from b2 left join pool p on p.sku = b2.sku),
  f as (select b3.*, b3.zg_lote + least(b3.falt, greatest(b3.pool_un - b3.cum_prev, 0)) zona_gris from b3),
  f2 as (select f.*, f.fisico + f.zona_gris - coalesce(f.ns, 0) dif, f.fisico - coalesce(f.wms, 0) dif_wms,
                nullif(concat_ws(', ', f.docs_lote, case when f.zona_gris > f.zg_lote then f.pool_docs end), '') docs
           from f),
  sin_aplicar as (select p.sku, p.un - coalesce((select sum(b2.falt) from b2 where b2.sku = p.sku), 0) resto, p.docs from pool p),
  hay as (select (select foto_wms_en is not null from e) wms, (select foto_ns_en is not null from e) ns)
  select jsonb_build_object(
    'tiene_wms', (select wms from hay), 'tiene_ns', (select ns from hay),
    'filas', coalesce((select jsonb_agg(jsonb_build_object('sku', sku, 'lote', lote, 'descripcion', descripcion,
               'vencimiento', venc, 'ubicaciones', ubicaciones, 'ubicaciones_wms', ubic_wms,
               'fisico', fisico, 'zona_gris', zona_gris, 'ns', ns, 'wms', wms, 'costo_unit', costo, 'documentos', docs,
               'dif', dif, 'dif_wms', dif_wms, 'valor_dif', case when costo is not null then round(dif * costo) end,
               'sku_nuevo', nuevo,
               'clasificacion_wms', case when not (select wms from hay) then null when dif_wms = 0 then 'OK'
                                         when fisico = 0 then 'NO ENCONTRADO' when wms is null then 'NO ESTÁ EN EL WMS'
                                         when dif_wms > 0 then 'SOBRANTE' else 'FALTANTE' end,
               'clasificacion', case when dif = 0 and zona_gris > 0 then 'OK CON ZONA GRIS' when dif = 0 then 'OK'
                                     when fisico = 0 and zona_gris = 0 then 'NO ENCONTRADO'
                                     when ns is null then 'NO ESTÁ EN NETSUITE' when dif > 0 then 'SOBRANTE' else 'FALTANTE' end)
               order by abs(dif) desc, abs(dif_wms) desc, sku, lote) from f2), '[]'::jsonb),
    'zona_gris_sin_aplicar', coalesce((select jsonb_agg(jsonb_build_object('sku', sku, 'cantidad', resto, 'documentos', docs) order by sku)
                                         from sin_aplicar where resto > 0), '[]'::jsonb),
    'kpi', (select jsonb_build_object('skus_lote', count(*), 'ok', count(*) filter (where dif = 0),
               'exactitud', case when count(*) > 0 then round(count(*) filter (where dif = 0)::numeric / count(*), 4) end,
               'exactitud_wms', case when (select wms from hay) and count(*) > 0
                                     then round(count(*) filter (where dif_wms = 0)::numeric / count(*), 4) end,
               'unidades_fisico', sum(fisico), 'unidades_ns', sum(ns), 'unidades_wms', sum(wms), 'unidades_zona_gris', sum(zona_gris),
               'zona_gris_sin_aplicar', (select coalesce(sum(resto), 0) from sin_aplicar where resto > 0),
               'dif_neta', sum(dif), 'dif_abs', sum(abs(dif)), 'dif_wms_neta', sum(dif_wms), 'dif_wms_abs', sum(abs(dif_wms)),
               'valor_neto', sum(dif * costo), 'valor_abs', sum(abs(dif) * costo)) from f2),
    'avance', (select jsonb_build_object('ubicaciones', count(*), 'contadas', count(*) filter (where estado = 'CONTADA'),
               'pendientes', count(*) filter (where estado <> 'CONTADA')) from {S}.inv_ubicaciones where inventario_id = p_inv));
$$;

create or replace function public.{P}_inv_exportar(p_inv bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'tareas', coalesce((select jsonb_agg(to_jsonb(t) || jsonb_build_object('conteo', public.{P}_cnt(t.id)) order by t.ubicacion, t.ronda)
                          from {S}.tareas t where t.inventario_id = p_inv), '[]'::jsonb),
    'conteos', coalesce((select jsonb_agg(to_jsonb(c) || jsonb_build_object('conteo', public.{P}_cnt(c.tarea_id)) order by c.ubicacion, c.sku)
                           from {S}.conteos c where c.inventario_id = p_inv), '[]'::jsonb),
    'foto_ns', coalesce((select jsonb_agg(to_jsonb(f) order by f.sku, f.lote) from {S}.foto_ns f where f.inventario_id = p_inv), '[]'::jsonb),
    'foto_wms', coalesce((select jsonb_agg(to_jsonb(f) order by f.ubicacion, f.sku) from {S}.foto_wms f where f.inventario_id = p_inv), '[]'::jsonb),
    'zona_gris', public.{P}_inv_zona_gris_lista(p_inv));
$$;

-- ---------------------------------------------------------------- permisos
grant execute on function public.{P}_mis_tareas(text), public.{P}_buscar_sku(text), public.{P}_registrar(bigint, jsonb, boolean, text),
  public.{P}_lote(text), public.{P}_sku(text), public.{P}_cnt(bigint), public.{P}_fecha(text), public.{P}_usuario(text)
  to anon, authenticated, service_role;
revoke execute on function
  public.{P}_ubicaciones_generar(text[], integer, integer, integer, text), public.{P}_ubicaciones_cargar(jsonb, text),
  public.{P}_ubicaciones_lista(), public.{P}_ubicacion_activar(text, boolean), public.{P}_ubicaciones_desde_wms(text, text),
  public.{P}_maestra_cargar(jsonb), public.{P}_maestra_lista(), public.{P}_maestra_editar(text, integer, text), public.{P}_maestra_desde_wms(),
  public.{P}_inv_crear(text, text), public.{P}_inv_lista(), public.{P}_inv_anular(bigint, text), public.{P}_inv_iniciar(bigint, text),
  public.{P}_inv_cargar_foto_ns(bigint, jsonb, text[], text), public.{P}_inv_foto_wms(bigint, text, text),
  public.{P}_inv_asignar(bigint, text, text, text, text), public.{P}_inv_asignar_tarea(bigint, text),
  public.{P}_inv_tablero(bigint), public.{P}_inv_detalle_ubicacion(bigint, text), public.{P}_inv_conciliacion(bigint),
  public.{P}_inv_generar_reconteos(bigint, text[], text), public.{P}_inv_cerrar(bigint, boolean, text), public.{P}_inv_exportar(bigint),
  public.{P}_inv_zona_gris_cargar(bigint, jsonb, text, boolean, text), public.{P}_inv_zona_gris_lista(bigint), public.{P}_inv_zona_gris_borrar(bigint)
  from public, anon, authenticated;
grant execute on function
  public.{P}_ubicaciones_generar(text[], integer, integer, integer, text), public.{P}_ubicaciones_cargar(jsonb, text),
  public.{P}_ubicaciones_lista(), public.{P}_ubicacion_activar(text, boolean), public.{P}_ubicaciones_desde_wms(text, text),
  public.{P}_maestra_cargar(jsonb), public.{P}_maestra_lista(), public.{P}_maestra_editar(text, integer, text), public.{P}_maestra_desde_wms(),
  public.{P}_inv_crear(text, text), public.{P}_inv_lista(), public.{P}_inv_anular(bigint, text), public.{P}_inv_iniciar(bigint, text),
  public.{P}_inv_cargar_foto_ns(bigint, jsonb, text[], text), public.{P}_inv_foto_wms(bigint, text, text),
  public.{P}_inv_asignar(bigint, text, text, text, text), public.{P}_inv_asignar_tarea(bigint, text),
  public.{P}_inv_tablero(bigint), public.{P}_inv_detalle_ubicacion(bigint, text), public.{P}_inv_conciliacion(bigint),
  public.{P}_inv_generar_reconteos(bigint, text[], text), public.{P}_inv_cerrar(bigint, boolean, text), public.{P}_inv_exportar(bigint),
  public.{P}_inv_zona_gris_cargar(bigint, jsonb, text, boolean, text), public.{P}_inv_zona_gris_lista(bigint), public.{P}_inv_zona_gris_borrar(bigint)
  to service_role;

$TPL$;
begin
  for s in select * from (values ('peru', 'pe', 'PE', 'America/Lima', 'Perú'),
                                  ('ccp', 'cc', 'CC', 'America/Santiago', 'Concepción')) v(esq, pre, cod, tz, nom) loop
    execute replace(replace(replace(replace(replace(v_tpl, '{S}', s.esq), '{P}', s.pre), '{C}', s.cod), '{TZ}', s.tz), '{N}', s.nom);
  end loop;
end $do$;

-- Módulos (Admin › Usuarios)
do $$
begin
  if to_regclass('public.wms_modulos_app') is not null then
    insert into public.wms_modulos_app (codigo, plataforma, nombre, descripcion, orden, indice_app, reemplaza, activo) values
      ('APP_INVENTARIO_PERU', 'RF', 'Inventario Perú', 'Conteo del inventario de Perú (app 2026.12.03.1)', 190, 18, '{}', true),
      ('APP_INVENTARIO_CCP', 'RF', 'Inventario Concepción', 'Conteo del inventario de Concepción (app 2026.12.03.1)', 191, 19, '{}', true),
      ('PC_INVENTARIO_PERU', 'PC', 'Inventario Perú', 'Productos, ubicaciones, avance, conciliación y cierre de Perú', 58, null, '{}', true),
      ('PC_INVENTARIO_CCP', 'PC', 'Inventario Concepción', 'Ubicaciones, avance y conciliación (WMS y NetSuite) de Concepción', 59, null, '{}', true)
    on conflict (codigo) do update set indice_app = excluded.indice_app, descripcion = excluded.descripcion, nombre = excluded.nombre;
  end if;
  if to_regclass('public.wms_perfiles_usuario') is not null then
    insert into public.wms_perfiles_usuario (codigo, nombre, rol, modulos_pc, modulos_rf)
    values ('CCP_INVENTARIO', 'Concepción · Inventario', 'OPERADOR', '{}', '{APP_INVENTARIO_CCP}')
    on conflict (codigo) do nothing;
  end if;
exception when others then
  raise notice 'Perfil de Concepción no creado (%). Asigne los módulos a mano en Admin › Usuarios.', sqlerrm;
end $$;

commit;
select 'peru' esquema, count(*) tablas from information_schema.tables where table_schema = 'peru'
union all select 'ccp', count(*) from information_schema.tables where table_schema = 'ccp';
-- FIN 83
