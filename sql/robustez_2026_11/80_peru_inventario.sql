-- =====================================================================
-- LUDIPEK WMS · 80 PERÚ: ESQUEMA PROPIO E INVENTARIO GENERAL  (requiere 04, 31)
-- Perú trabaja en un esquema aparte ("peru"), separado de las tablas de Chile, en el mismo proyecto
-- (mismo login, usuarios, sesiones y respaldos). Los usuarios de Perú tienen bodega = 'Bodega Peru':
-- en el PC y en el celular solo ven el módulo de Inventario Perú.
--
-- Como Perú aún no tiene stock en el WMS, el conteo es:
--   1. Productos desde NetSuite (subsidiaria Perú) y ubicaciones creadas en el PC (generador o Excel),
--      con etiquetas propias impresas desde el PC (ubicaciones y SKU).
--   2. Inventario: una tarea por ubicación (ID de conteo PE-000123), asignada por pasillo. Conteo CIEGO.
--   3. Foto de NetSuite = stock teórico por SKU y lote.
--   4. Reconteo dirigido: los SKU-lote con diferencia contra NetSuite se recuentan en TODAS las ubicaciones
--      donde se encontraron, por OTRO usuario. Vale el último conteo de cada ubicación.
--   5. Cierre: archivo de ajuste para NetSuite y el físico queda como STOCK INICIAL del WMS Perú.
-- Todas las funciones se llaman pe_* (esquema public) y leen/escriben solo el esquema peru.
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

create schema if not exists peru;
revoke all on schema peru from public, anon, authenticated;
grant usage on schema peru to service_role;

-- ---------------------------------------------------------------- maestros
create table if not exists peru.ubicaciones (
  codigo      text primary key,
  pasillo     text not null,
  tipo        text not null default 'ALTURA' check (tipo in ('ALTURA', 'PICKING', 'PISO')),
  nivel       integer,
  orden       integer not null default 0,
  activo      boolean not null default true,
  creado_por  text, creado_en timestamptz not null default now()
);

create table if not exists peru.maestra (
  sku              text primary key,
  descripcion      text,
  marca            text,
  codigo_barras    text,
  unidades_por_caja integer not null default 1 check (unidades_por_caja >= 1),
  ns_id            text,
  activo           boolean not null default true,
  actualizado_en   timestamptz not null default now()
);
create index if not exists ix_pe_maestra_ean on peru.maestra (codigo_barras);

-- ---------------------------------------------------------------- inventario
create table if not exists peru.inventarios (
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
create unique index if not exists ux_pe_inv_abierto on peru.inventarios ((true)) where estado in ('PREPARACION', 'CONTEO');

create table if not exists peru.foto_ns (
  id            bigserial primary key,
  inventario_id bigint not null references peru.inventarios(id) on delete cascade,
  ubicacion_ns  text not null default '',
  sku           text not null,
  lote          text not null default 'S/L',
  vencimiento   date,
  cantidad      numeric not null default 0,
  costo_unit    numeric
);
create index if not exists ix_pe_foto_ns on peru.foto_ns (inventario_id, sku);

create table if not exists peru.inv_ubicaciones (
  inventario_id bigint not null references peru.inventarios(id) on delete cascade,
  ubicacion     text not null,
  tipo          text not null,
  pasillo       text not null,
  orden         integer not null default 0,
  estado        text not null default 'PENDIENTE' check (estado in ('PENDIENTE', 'CONTADA', 'EN_RECONTEO')),
  tarea_final   bigint,
  primary key (inventario_id, ubicacion)
);

create table if not exists peru.asignaciones (
  inventario_id bigint not null references peru.inventarios(id) on delete cascade,
  pasillo       text not null,
  tipo          text not null,
  usuario       text not null,
  asignado_por  text, asignado_en timestamptz not null default now(),
  primary key (inventario_id, pasillo, tipo)
);

create table if not exists peru.tareas (
  id            bigserial primary key,
  inventario_id bigint not null references peru.inventarios(id) on delete cascade,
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
create index if not exists ix_pe_tareas on peru.tareas (inventario_id, estado);
create index if not exists ix_pe_tareas_usr on peru.tareas (inventario_id, asignado_a, estado);

create table if not exists peru.conteos (
  id            bigserial primary key,
  tarea_id      bigint not null references peru.tareas(id) on delete cascade,
  inventario_id bigint not null,
  ubicacion     text not null,
  sku           text not null,
  lote          text not null default 'S/L',
  vencimiento   date,
  cajas         integer not null default 0,
  sueltas       integer not null default 0,
  unidades      integer not null default 0,
  nuevo_sku     boolean not null default false,   -- SKU que no estaba en la maestra de Perú
  usuario       text,
  creado_en     timestamptz not null default now()
);
create index if not exists ix_pe_conteos on peru.conteos (tarea_id);
create index if not exists ix_pe_conteos_inv on peru.conteos (inventario_id, sku);

-- Stock del WMS Perú (se llena al cerrar el primer inventario con "cargar como stock inicial")
create table if not exists peru.stock (
  id            bigserial primary key,
  ubicacion     text not null,
  sku           text not null,
  lote          text not null default 'S/L',
  vencimiento   date,
  unidades      integer not null default 0,
  inventario_id bigint,
  actualizado_en timestamptz not null default now()
);
create index if not exists ix_pe_stock on peru.stock (sku, lote);

do $$
declare t text;
begin
  foreach t in array array['ubicaciones', 'maestra', 'inventarios', 'foto_ns', 'inv_ubicaciones', 'asignaciones',
                           'tareas', 'conteos', 'stock'] loop
    execute format('alter table peru.%I enable row level security', t);
    execute format('revoke all on peru.%I from public, anon, authenticated', t);
    execute format('grant select, insert, update, delete on peru.%I to service_role', t);
  end loop;
end $$;
grant usage, select on all sequences in schema peru to service_role;

-- ---------------------------------------------------------------- utilidades
create or replace function public.pe_lote(p text)
returns text language sql immutable as $$
  select coalesce(nullif(upper(regexp_replace(coalesce(p, ''), '^[[:space:]]+|[[:space:]]+$', '', 'g')), ''), 'S/L');
$$;

create or replace function public.pe_sku(p text)
returns text language sql immutable as $$
  select upper(regexp_replace(coalesce(p, ''), '[[:space:]]+', '', 'g'));
$$;

create or replace function public.pe_cnt(p_id bigint)
returns text language sql immutable as $$ select 'PE-' || lpad(p_id::text, 6, '0'); $$;

create or replace function public.pe_fecha(p text)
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

create or replace function public.pe_usuario(p_usuario text)
returns text language sql stable as $$
  select upper(btrim(coalesce(public.wms_usuario_efectivo(p_usuario), p_usuario, '')));
$$;

-- ---------------------------------------------------------------- PC: ubicaciones
-- Generador: pasillos A..F, columnas 1..N, niveles 1..M → A-01-01. Nivel de picking (por defecto 1) = PICKING.
create or replace function public.pe_ubicaciones_generar(p_pasillos text[], p_columnas integer, p_niveles integer,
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
        insert into peru.ubicaciones (codigo, pasillo, tipo, nivel, orden, creado_por)
        values (v_cod, v_pas, case when n = coalesce(p_nivel_picking, 1) then 'PICKING' else 'ALTURA' end, n,
                c * 100 + n, nullif(upper(btrim(coalesce(p_usuario, ''))), ''))
        on conflict (codigo) do nothing;
        if found then v_nuevas := v_nuevas + 1; end if;
      end loop;
    end loop;
  end loop;
  return jsonb_build_object('creadas', v_nuevas, 'total', (select count(*) from peru.ubicaciones where activo));
end $$;

-- Desde Excel: [{"codigo":"PISO-01","tipo":"PISO","pasillo":"PISO"}, ...]
create or replace function public.pe_ubicaciones_cargar(p_filas jsonb, p_usuario text default null)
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
    insert into peru.ubicaciones (codigo, pasillo, tipo, nivel, orden, creado_por)
    values (v_cod, coalesce(nullif(upper(btrim(r->>'pasillo')), ''), split_part(v_cod, '-', 1)), v_tipo,
            case when v_cod ~ '-[0-9]{2}$' then right(v_cod, 2)::int end, coalesce((r->>'orden')::int, 0),
            nullif(upper(btrim(coalesce(p_usuario, ''))), ''))
    on conflict (codigo) do update set tipo = excluded.tipo, pasillo = excluded.pasillo, activo = true;
    n := n + 1;
  end loop;
  return jsonb_build_object('cargadas', n, 'total', (select count(*) from peru.ubicaciones where activo));
end $$;

create or replace function public.pe_ubicaciones_lista()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(u) order by u.pasillo, u.orden, u.codigo), '[]'::jsonb) from peru.ubicaciones u;
$$;

create or replace function public.pe_ubicacion_activar(p_codigo text, p_activo boolean)
returns void language sql security definer set search_path = public as $$
  update peru.ubicaciones set activo = p_activo where codigo = upper(btrim(p_codigo));
$$;

-- ---------------------------------------------------------------- PC: maestra (desde NetSuite)
-- [{"sku":"X","descripcion":"..","marca":"..","codigo_barras":"..","unidades_por_caja":12,"ns_id":"123"}]
create or replace function public.pe_maestra_cargar(p_filas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb; n int := 0; v_sku text;
begin
  for r in select * from jsonb_array_elements(coalesce(p_filas, '[]'::jsonb)) loop
    v_sku := public.pe_sku(r->>'sku');
    continue when v_sku = '';
    insert into peru.maestra (sku, descripcion, marca, codigo_barras, unidades_por_caja, ns_id)
    values (v_sku, nullif(btrim(r->>'descripcion'), ''), nullif(btrim(r->>'marca'), ''), nullif(btrim(r->>'codigo_barras'), ''),
            greatest(coalesce((r->>'unidades_por_caja')::int, 1), 1), nullif(btrim(r->>'ns_id'), ''))
    on conflict (sku) do update
      set descripcion = coalesce(excluded.descripcion, peru.maestra.descripcion),
          marca = coalesce(excluded.marca, peru.maestra.marca),
          codigo_barras = coalesce(peru.maestra.codigo_barras, excluded.codigo_barras),   -- no pisa lo editado en el WMS
          ns_id = coalesce(excluded.ns_id, peru.maestra.ns_id),
          actualizado_en = now();
    n := n + 1;
  end loop;
  return jsonb_build_object('cargados', n, 'total', (select count(*) from peru.maestra where activo));
end $$;

create or replace function public.pe_maestra_lista()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(m) order by m.sku), '[]'::jsonb) from peru.maestra m;
$$;

create or replace function public.pe_maestra_editar(p_sku text, p_unidades_por_caja integer, p_codigo_barras text default null)
returns void language sql security definer set search_path = public as $$
  update peru.maestra set unidades_por_caja = greatest(coalesce(p_unidades_por_caja, unidades_por_caja), 1),
                          codigo_barras = coalesce(nullif(btrim(p_codigo_barras), ''), codigo_barras),
                          actualizado_en = now()
   where sku = public.pe_sku(p_sku);
$$;

-- ---------------------------------------------------------------- PC: inventario
create or replace function public.pe_inv_crear(p_nombre text default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_anio int := extract(year from now() at time zone 'America/Lima')::int; v_n int; e peru.inventarios;
begin
  if exists (select 1 from peru.inventarios where estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: ya hay un inventario de Perú abierto. Ciérrelo o anúlelo antes de crear otro.';
  end if;
  select count(*) + 1 into v_n from peru.inventarios where codigo like 'PE-INV-' || v_anio || '-%';
  insert into peru.inventarios (codigo, nombre, creado_por)
  values ('PE-INV-' || v_anio || '-' || lpad(v_n::text, 2, '0'), nullif(btrim(coalesce(p_nombre, '')), ''),
          nullif(upper(btrim(coalesce(p_usuario, ''))), ''))
  returning * into e;
  return to_jsonb(e);
end $$;

create or replace function public.pe_inv_lista()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(e) order by e.id desc), '[]'::jsonb) from peru.inventarios e;
$$;

create or replace function public.pe_inv_anular(p_inv bigint, p_usuario text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  update peru.inventarios set estado = 'ANULADO', cerrado_por = upper(btrim(coalesce(p_usuario, ''))), cerrado_en = now()
   where id = p_inv and estado in ('PREPARACION', 'CONTEO');
  if not found then raise exception 'WMS: solo se anula un inventario en preparación o en conteo'; end if;
end $$;

-- Crea una tarea por ubicación activa (repetible mientras nadie haya contado)
create or replace function public.pe_inv_iniciar(p_inv bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare e peru.inventarios; n int;
begin
  select * into e from peru.inventarios where id = p_inv for update;
  if not found or e.estado not in ('PREPARACION', 'CONTEO') then raise exception 'WMS: el inventario no está abierto'; end if;
  if exists (select 1 from peru.tareas where inventario_id = p_inv and contado_en is not null) then
    raise exception 'WMS: ya hay conteos; no se pueden volver a generar las tareas';
  end if;
  if not exists (select 1 from peru.ubicaciones where activo) then
    raise exception 'WMS: primero cree las ubicaciones de Perú (Productos y ubicaciones)';
  end if;
  delete from peru.tareas where inventario_id = p_inv;
  delete from peru.inv_ubicaciones where inventario_id = p_inv;
  insert into peru.inv_ubicaciones (inventario_id, ubicacion, tipo, pasillo, orden)
  select p_inv, codigo, tipo, pasillo, row_number() over (order by pasillo, orden, codigo) from peru.ubicaciones where activo;
  get diagnostics n = row_count;
  insert into peru.tareas (inventario_id, ubicacion, tipo, pasillo, ronda, asignado_a)
  select u.inventario_id, u.ubicacion, u.tipo, u.pasillo, 1, a.usuario
    from peru.inv_ubicaciones u
    left join peru.asignaciones a on a.inventario_id = u.inventario_id and a.pasillo = u.pasillo and a.tipo = u.tipo
   where u.inventario_id = p_inv;
  update peru.inventarios set estado = 'CONTEO', iniciado_en = now(), iniciado_por = upper(btrim(coalesce(p_usuario, '')))
   where id = p_inv;
  return jsonb_build_object('ubicaciones', n);
end $$;

create or replace function public.pe_inv_cargar_foto_ns(p_inv bigint, p_filas jsonb, p_ubicaciones_ns text[] default null,
                                                        p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not exists (select 1 from peru.inventarios where id = p_inv and estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: el inventario no está abierto';
  end if;
  delete from peru.foto_ns where inventario_id = p_inv;
  insert into peru.foto_ns (inventario_id, ubicacion_ns, sku, lote, vencimiento, cantidad, costo_unit)
  select p_inv, coalesce(r->>'ubicacion_ns', ''), public.pe_sku(r->>'sku'), public.pe_lote(r->>'lote'),
         public.pe_fecha(r->>'vencimiento'), coalesce((r->>'cantidad')::numeric, 0), (r->>'costo_unit')::numeric
    from jsonb_array_elements(coalesce(p_filas, '[]'::jsonb)) r
   where coalesce(r->>'sku', '') <> '';
  get diagnostics n = row_count;
  update peru.inventarios set foto_ns_en = now(), foto_ns_por = upper(btrim(coalesce(p_usuario, ''))),
                              ns_ubicaciones = coalesce(p_ubicaciones_ns, ns_ubicaciones)
   where id = p_inv;
  return jsonb_build_object('filas', n);
end $$;

create or replace function public.pe_inv_asignar(p_inv bigint, p_pasillo text, p_tipo text, p_asignado text, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_pas text := upper(btrim(coalesce(p_pasillo, ''))); v_tipo text := upper(btrim(coalesce(p_tipo, '')));
        v_asig text := nullif(upper(btrim(coalesce(p_asignado, ''))), ''); n int;
begin
  if not exists (select 1 from peru.inventarios where id = p_inv and estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: el inventario no está abierto';
  end if;
  if v_asig is null then
    delete from peru.asignaciones where inventario_id = p_inv and pasillo = v_pas and tipo = v_tipo;
  else
    insert into peru.asignaciones (inventario_id, pasillo, tipo, usuario, asignado_por)
    values (p_inv, v_pas, v_tipo, v_asig, upper(btrim(coalesce(p_usuario, ''))))
    on conflict (inventario_id, pasillo, tipo) do update set usuario = excluded.usuario, asignado_por = excluded.asignado_por,
                                                             asignado_en = now();
  end if;
  update peru.tareas set asignado_a = v_asig
   where inventario_id = p_inv and pasillo = v_pas and tipo = v_tipo and ronda = 1 and estado = 'PENDIENTE';
  get diagnostics n = row_count;
  return jsonb_build_object('tareas', n);
end $$;

create or replace function public.pe_inv_asignar_tarea(p_tarea bigint, p_asignado text)
returns void language plpgsql security definer set search_path = public as $$
declare t peru.tareas; v_asig text := nullif(upper(btrim(coalesce(p_asignado, ''))), '');
begin
  select * into t from peru.tareas where id = p_tarea and estado = 'PENDIENTE' for update;
  if not found then raise exception 'WMS: la tarea no está pendiente'; end if;
  if t.ronda > 1 and v_asig is not null and exists (
       select 1 from peru.tareas x where x.inventario_id = t.inventario_id and x.ubicacion = t.ubicacion
          and x.ronda < t.ronda and upper(coalesce(x.contado_por, '')) = v_asig) then
    raise exception 'WMS: el reconteo debe hacerlo un usuario distinto a quien ya contó %', t.ubicacion;
  end if;
  update peru.tareas set asignado_a = v_asig where id = p_tarea;
end $$;

-- ---------------------------------------------------------------- celular
create or replace function public.pe_mis_tareas(p_usuario text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_usr text := public.pe_usuario(p_usuario); e peru.inventarios;
begin
  select * into e from peru.inventarios where estado = 'CONTEO' order by id desc limit 1;
  if not found then return jsonb_build_object('evento', null); end if;
  return jsonb_build_object(
    'evento', jsonb_build_object('id', e.id, 'codigo', e.codigo, 'nombre', e.nombre),
    'usuario', v_usr,
    'tareas', coalesce((select jsonb_agg(jsonb_build_object(
                  'id', t.id, 'conteo', public.pe_cnt(t.id), 'ubicacion', t.ubicacion, 'tipo', t.tipo, 'pasillo', t.pasillo,
                  'ronda', t.ronda, 'motivo', t.motivo, 'estado', t.estado, 'resultado', t.resultado, 'contado_en', t.contado_en)
                order by (t.estado <> 'PENDIENTE'), t.ronda desc, u.orden)
                from peru.tareas t join peru.inv_ubicaciones u on u.inventario_id = t.inventario_id and u.ubicacion = t.ubicacion
               where t.inventario_id = e.id and t.estado <> 'ANULADA'
                 and (upper(coalesce(t.asignado_a, '')) = v_usr or upper(coalesce(t.contado_por, '')) = v_usr)), '[]'::jsonb));
end $$;

-- Producto por etiqueta (SKU), código de barras o texto. Sin cantidades. Lotes conocidos = foto NetSuite.
create or replace function public.pe_buscar_sku(p_texto text)
returns jsonb language sql stable security definer set search_path = public as $$
  with q as (select btrim(coalesce(p_texto, '')) t),
  inv as (select id from peru.inventarios where estado = 'CONTEO' order by id desc limit 1),
  m as (
    select x.*, case when x.sku = public.pe_sku(q.t) or x.codigo_barras = q.t then 0 else 1 end prioridad
      from peru.maestra x, q
     where q.t <> '' and x.activo
       and (x.sku = public.pe_sku(q.t) or x.codigo_barras = q.t
            or (length(q.t) >= 3 and (x.sku ilike '%' || q.t || '%' or x.descripcion ilike '%' || q.t || '%')))
     order by prioridad, x.sku limit 25
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'sku', m.sku, 'descripcion', m.descripcion, 'marca', m.marca, 'multiplo', m.unidades_por_caja,
           'exacto', m.prioridad = 0,
           'lotes', coalesce((select jsonb_agg(distinct jsonb_build_object('lote', f.lote, 'vencimiento', f.vencimiento))
                                from peru.foto_ns f, inv where f.inventario_id = inv.id and f.sku = m.sku), '[]'::jsonb))
         order by m.prioridad, m.sku), '[]'::jsonb)
    from m;
$$;

-- Registrar el conteo de una ubicación.
-- p_lineas = [{"sku":"X","lote":"L","vencimiento":"31-12-2027","cajas":5,"sueltas":3}]   p_vacia = true si no hay nada
create or replace function public.pe_registrar(p_tarea bigint, p_lineas jsonb, p_vacia boolean default false,
                                               p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.pe_usuario(p_usuario);
  t peru.tareas; r jsonb; v_sku text; v_mult int; v_cajas int; v_sueltas int; v_unid int; v_nuevo boolean;
begin
  select * into t from peru.tareas where id = p_tarea for update;
  if not found then raise exception 'WMS: conteo % no existe', p_tarea; end if;
  if t.estado <> 'PENDIENTE' then raise exception 'WMS: % (%) ya fue contado', public.pe_cnt(t.id), t.ubicacion; end if;
  if not exists (select 1 from peru.inventarios where id = t.inventario_id and estado = 'CONTEO') then
    raise exception 'WMS: el inventario no está en conteo';
  end if;
  if upper(coalesce(t.asignado_a, '')) <> v_usr and not public.wms_es_admin(v_usr) then
    raise exception 'WMS: % está asignada a %', t.ubicacion, coalesce(t.asignado_a, 'nadie (pida que se la asignen)');
  end if;
  if t.ronda > 1 and exists (select 1 from peru.tareas x where x.inventario_id = t.inventario_id and x.ubicacion = t.ubicacion
                                and x.ronda < t.ronda and upper(coalesce(x.contado_por, '')) = v_usr) then
    raise exception 'WMS: el reconteo de % lo debe hacer otro usuario', t.ubicacion;
  end if;
  if not coalesce(p_vacia, false) and jsonb_array_length(coalesce(p_lineas, '[]'::jsonb)) = 0 then
    raise exception 'WMS: ingrese lo contado o marque la ubicación como VACÍA';
  end if;
  delete from peru.conteos where tarea_id = p_tarea;
  if not coalesce(p_vacia, false) then
    for r in select * from jsonb_array_elements(p_lineas) loop
      v_sku := public.pe_sku(r->>'sku');
      if v_sku = '' then raise exception 'WMS: falta el SKU en una línea'; end if;
      select unidades_por_caja into v_mult from peru.maestra where sku = v_sku;
      v_nuevo := not found;
      v_mult := coalesce(v_mult, greatest(coalesce((r->>'multiplo')::int, 1), 1));
      v_cajas := greatest(coalesce((r->>'cajas')::int, 0), 0);
      v_sueltas := greatest(coalesce((r->>'sueltas')::int, 0), 0);
      v_unid := v_cajas * v_mult + v_sueltas;
      if v_unid <= 0 then raise exception 'WMS: la línea de % no tiene cantidad', v_sku; end if;
      insert into peru.conteos (tarea_id, inventario_id, ubicacion, sku, lote, vencimiento, cajas, sueltas, unidades, nuevo_sku, usuario)
      values (p_tarea, t.inventario_id, t.ubicacion, v_sku, public.pe_lote(r->>'lote'), public.pe_fecha(r->>'vencimiento'),
              v_cajas, v_sueltas, v_unid, v_nuevo, v_usr);
    end loop;
  end if;
  update peru.tareas set estado = 'CONTADA', resultado = case when coalesce(p_vacia, false) then 'VACIA' else 'CON_STOCK' end,
                         contado_por = v_usr, contado_en = now()
   where id = p_tarea;
  -- vale el último conteo de la ubicación
  update peru.inv_ubicaciones u
     set tarea_final = p_tarea,
         estado = case when exists (select 1 from peru.tareas x where x.inventario_id = t.inventario_id and x.ubicacion = t.ubicacion
                                     and x.estado = 'PENDIENTE') then 'EN_RECONTEO' else 'CONTADA' end
   where u.inventario_id = t.inventario_id and u.ubicacion = t.ubicacion;
  return jsonb_build_object('conteo', public.pe_cnt(p_tarea), 'ubicacion', t.ubicacion, 'estado', 'REGISTRADO');
end $$;

-- ---------------------------------------------------------------- PC: tablero, conciliación, reconteo y cierre
create or replace function public.pe_inv_tablero(p_inv bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  with u as (select * from peru.inv_ubicaciones where inventario_id = p_inv),
  t as (select * from peru.tareas where inventario_id = p_inv and estado <> 'ANULADA'),
  por_usr as (
    select coalesce(t.asignado_a, 'SIN ASIGNAR') usuario, count(*) total,
           count(*) filter (where t.estado = 'CONTADA') contadas, count(*) filter (where t.estado = 'PENDIENTE') pendientes,
           count(*) filter (where t.estado = 'PENDIENTE' and t.ronda > 1) reconteos_pend,
           count(*) filter (where t.resultado = 'VACIA') vacias,
           min(t.contado_en) primero, max(t.contado_en) ultimo,
           string_agg(distinct t.pasillo || ' ' || initcap(t.tipo), ', ') pasillos
      from t group by 1)
  select jsonb_build_object(
    'evento', (select to_jsonb(e) from peru.inventarios e where e.id = p_inv),
    'resumen', (select jsonb_build_object('ubicaciones', count(*), 'pendientes', count(*) filter (where estado = 'PENDIENTE'),
                  'en_reconteo', count(*) filter (where estado = 'EN_RECONTEO'), 'contadas', count(*) filter (where estado = 'CONTADA'),
                  'vacias', (select count(*) from t where t.resultado = 'VACIA' and t.id in (select tarea_final from u)),
                  'sin_asignar', (select count(*) from t where t.estado = 'PENDIENTE' and t.asignado_a is null),
                  'skus_nuevos', (select count(distinct c.sku) from peru.conteos c where c.inventario_id = p_inv and c.nuevo_sku))
                from u),
    'usuarios', coalesce((select jsonb_agg(jsonb_build_object('usuario', usuario, 'total', total, 'contadas', contadas,
                  'pendientes', pendientes, 'reconteos_pend', reconteos_pend, 'vacias', vacias, 'pasillos', pasillos,
                  'primero', primero, 'ultimo', ultimo,
                  'ritmo_hora', case when contadas > 1 and ultimo > primero
                                     then round(contadas / greatest(extract(epoch from ultimo - primero) / 3600.0, 0.05), 1) end)
                  order by usuario = 'SIN ASIGNAR', usuario) from por_usr), '[]'::jsonb),
    'pasillos', coalesce((select jsonb_agg(jsonb_build_object('pasillo', pasillo, 'tipo', tipo, 'total', n, 'pendientes', p,
                  'en_reconteo', r, 'contadas', c,
                  'asignado', (select a.usuario from peru.asignaciones a where a.inventario_id = p_inv and a.pasillo = x.pasillo and a.tipo = x.tipo))
                  order by tipo, pasillo) from (
                    select pasillo, tipo, count(*) n, count(*) filter (where estado = 'PENDIENTE') p,
                           count(*) filter (where estado = 'EN_RECONTEO') r, count(*) filter (where estado = 'CONTADA') c
                      from u group by pasillo, tipo) x), '[]'::jsonb),
    'ultimos', coalesce((select jsonb_agg(z order by z->>'contado_en' desc) from (
                  select jsonb_build_object('id', t.id, 'conteo', public.pe_cnt(t.id), 'ubicacion', t.ubicacion, 'tipo', t.tipo,
                         'ronda', t.ronda, 'motivo', t.motivo, 'usuario', t.contado_por, 'contado_en', t.contado_en,
                         'resultado', t.resultado,
                         'unidades', (select coalesce(sum(c.unidades), 0) from peru.conteos c where c.tarea_id = t.id),
                         'skus', (select count(distinct c.sku) from peru.conteos c where c.tarea_id = t.id)) z
                    from t where t.contado_en is not null order by t.contado_en desc limit 300) q), '[]'::jsonb),
    'reconteos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'conteo', public.pe_cnt(t.id), 'ubicacion', t.ubicacion,
                  'ronda', t.ronda, 'motivo', t.motivo, 'asignado_a', t.asignado_a,
                  'contaron', (select string_agg(x.contado_por, ', ' order by x.ronda) from t x where x.ubicacion = t.ubicacion and x.contado_en is not null))
                  order by t.id) from t where t.estado = 'PENDIENTE' and t.ronda > 1), '[]'::jsonb));
$$;

create or replace function public.pe_inv_detalle_ubicacion(p_inv bigint, p_ubicacion text)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'conteo', public.pe_cnt(t.id), 'ronda', t.ronda, 'motivo', t.motivo,
           'estado', t.estado, 'usuario', t.contado_por, 'contado_en', t.contado_en, 'asignado_a', t.asignado_a,
           'lineas', coalesce((select jsonb_agg(jsonb_build_object('sku', c.sku, 'lote', c.lote, 'vencimiento', c.vencimiento,
                                 'cajas', c.cajas, 'sueltas', c.sueltas, 'unidades', c.unidades, 'nuevo_sku', c.nuevo_sku) order by c.sku)
                                from peru.conteos c where c.tarea_id = t.id), '[]'::jsonb)) order by t.ronda), '[]'::jsonb)
    from peru.tareas t where t.inventario_id = p_inv and t.ubicacion = upper(btrim(p_ubicacion)) and t.estado <> 'ANULADA';
$$;

-- Físico = último conteo de cada ubicación. NetSuite = foto filtrada por las ubicaciones NS elegidas.
create or replace function public.pe_inv_conciliacion(p_inv bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  with e as (select * from peru.inventarios where id = p_inv),
  fis as (select c.sku, c.lote, sum(c.unidades) un, min(c.vencimiento) venc,
                 string_agg(distinct c.ubicacion, ', ') ubicaciones, bool_or(c.nuevo_sku) nuevo
            from peru.inv_ubicaciones u join peru.conteos c on c.tarea_id = u.tarea_final
           where u.inventario_id = p_inv group by 1, 2),
  ns as (select n.sku, n.lote, sum(n.cantidad) un, max(n.costo_unit) costo, min(n.vencimiento) venc
           from peru.foto_ns n, e
          where n.inventario_id = p_inv and (cardinality(e.ns_ubicaciones) = 0 or n.ubicacion_ns = any(e.ns_ubicaciones))
          group by 1, 2),
  k as (select sku, lote from fis union select sku, lote from ns),
  filas as (select k.sku, k.lote, m.descripcion, m.marca, coalesce(fis.venc, ns.venc) venc, fis.ubicaciones,
                   coalesce(fis.un, 0) fisico, ns.un ns, ns.costo, coalesce(fis.nuevo, false) nuevo,
                   coalesce(fis.un, 0) - coalesce(ns.un, 0) dif
              from k left join fis on fis.sku = k.sku and fis.lote = k.lote
                     left join ns on ns.sku = k.sku and ns.lote = k.lote
                     left join peru.maestra m on m.sku = k.sku)
  select jsonb_build_object(
    'filas', coalesce((select jsonb_agg(jsonb_build_object('sku', sku, 'lote', lote, 'descripcion', descripcion, 'marca', marca,
               'vencimiento', venc, 'ubicaciones', ubicaciones, 'fisico', fisico, 'ns', ns, 'costo_unit', costo, 'dif', dif,
               'valor_dif', case when costo is not null then round(dif * costo) end, 'sku_nuevo', nuevo,
               'clasificacion', case when dif = 0 then 'OK' when coalesce(fisico, 0) = 0 then 'NO ENCONTRADO'
                                     when ns is null then 'NO ESTÁ EN NETSUITE' when dif > 0 then 'SOBRANTE' else 'FALTANTE' end)
               order by abs(dif) desc, sku, lote) from filas), '[]'::jsonb),
    'kpi', (select jsonb_build_object('skus_lote', count(*), 'ok', count(*) filter (where dif = 0),
               'exactitud', case when count(*) > 0 then round(count(*) filter (where dif = 0)::numeric / count(*), 4) end,
               'unidades_fisico', sum(fisico), 'unidades_ns', sum(ns), 'dif_neta', sum(dif), 'dif_abs', sum(abs(dif)),
               'valor_neto', sum(dif * costo), 'valor_abs', sum(abs(dif) * costo)) from filas),
    'avance', (select jsonb_build_object('ubicaciones', count(*), 'contadas', count(*) filter (where estado = 'CONTADA'),
               'pendientes', count(*) filter (where estado <> 'CONTADA')) from peru.inv_ubicaciones where inventario_id = p_inv));
$$;

-- Reconteo dirigido: para cada SKU con diferencia (o los indicados), recontar TODAS las ubicaciones donde se encontró,
-- por un usuario distinto al último que contó cada ubicación.
create or replace function public.pe_inv_generar_reconteos(p_inv bigint, p_skus text[] default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_skus text[]; u record; v_asig text; v_n int := 0;
begin
  if not exists (select 1 from peru.inventarios where id = p_inv and estado = 'CONTEO') then
    raise exception 'WMS: el inventario no está en conteo';
  end if;
  if p_skus is not null and cardinality(p_skus) > 0 then
    v_skus := array(select public.pe_sku(x) from unnest(p_skus) x);
  else
    select array_agg(distinct f->>'sku') into v_skus
      from jsonb_array_elements(public.pe_inv_conciliacion(p_inv)->'filas') f
     where (f->>'dif')::numeric <> 0 and coalesce((f->>'fisico')::numeric, 0) > 0;
  end if;
  if coalesce(cardinality(v_skus), 0) = 0 then return jsonb_build_object('reconteos', 0, 'skus', 0); end if;

  for u in
    select iu.ubicacion, iu.tipo, iu.pasillo, tf.contado_por,
           string_agg(distinct c.sku, ', ') skus, (select max(ronda) from peru.tareas x
                                                    where x.inventario_id = p_inv and x.ubicacion = iu.ubicacion) ronda
      from peru.inv_ubicaciones iu
      join peru.tareas tf on tf.id = iu.tarea_final
      join peru.conteos c on c.tarea_id = iu.tarea_final and c.sku = any(v_skus)
     where iu.inventario_id = p_inv and iu.estado = 'CONTADA'
     group by iu.ubicacion, iu.tipo, iu.pasillo, tf.contado_por
  loop
    select a.usuario into v_asig
      from (select distinct usuario from peru.asignaciones where inventario_id = p_inv) a
     where upper(a.usuario) <> upper(coalesce(u.contado_por, ''))
     order by (select count(*) from peru.tareas p where p.inventario_id = p_inv and p.estado = 'PENDIENTE'
                and upper(coalesce(p.asignado_a, '')) = upper(a.usuario)), a.usuario
     limit 1;
    insert into peru.tareas (inventario_id, ubicacion, tipo, pasillo, ronda, motivo, asignado_a)
    values (p_inv, u.ubicacion, u.tipo, u.pasillo, u.ronda + 1, left('RECONTEO ' || u.skus, 200), v_asig);
    update peru.inv_ubicaciones set estado = 'EN_RECONTEO' where inventario_id = p_inv and ubicacion = u.ubicacion;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('reconteos', v_n, 'skus', cardinality(v_skus));
end $$;

-- Cierre: exige todo contado. Con p_cargar_stock, el físico queda como stock del WMS Perú (reemplaza el anterior).
create or replace function public.pe_inv_cerrar(p_inv bigint, p_cargar_stock boolean default true, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare n int := 0;
begin
  if not exists (select 1 from peru.inventarios where id = p_inv and estado = 'CONTEO') then
    raise exception 'WMS: el inventario no está en conteo';
  end if;
  if exists (select 1 from peru.tareas where inventario_id = p_inv and estado = 'PENDIENTE') then
    raise exception 'WMS: faltan % conteos o reconteos por hacer',
      (select count(*) from peru.tareas where inventario_id = p_inv and estado = 'PENDIENTE');
  end if;
  if p_cargar_stock then
    delete from peru.stock;
    insert into peru.stock (ubicacion, sku, lote, vencimiento, unidades, inventario_id)
    select c.ubicacion, c.sku, c.lote, min(c.vencimiento), sum(c.unidades), p_inv
      from peru.inv_ubicaciones u join peru.conteos c on c.tarea_id = u.tarea_final
     where u.inventario_id = p_inv
     group by c.ubicacion, c.sku, c.lote;
    get diagnostics n = row_count;
  end if;
  update peru.inventarios set estado = 'CERRADO', stock_cargado = p_cargar_stock,
                              cerrado_por = upper(btrim(coalesce(p_usuario, ''))), cerrado_en = now()
   where id = p_inv;
  return jsonb_build_object('estado', 'CERRADO', 'filas_stock', n);
end $$;

-- Datos completos para el Excel del PC (tareas, conteos, foto NetSuite)
create or replace function public.pe_inv_exportar(p_inv bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'tareas', coalesce((select jsonb_agg(to_jsonb(t) || jsonb_build_object('conteo', public.pe_cnt(t.id)) order by t.ubicacion, t.ronda)
                          from peru.tareas t where t.inventario_id = p_inv), '[]'::jsonb),
    'conteos', coalesce((select jsonb_agg(to_jsonb(c) || jsonb_build_object('conteo', public.pe_cnt(c.tarea_id)) order by c.ubicacion, c.sku)
                           from peru.conteos c where c.inventario_id = p_inv), '[]'::jsonb),
    'foto_ns', coalesce((select jsonb_agg(to_jsonb(f) order by f.sku, f.lote) from peru.foto_ns f where f.inventario_id = p_inv), '[]'::jsonb),
    'ubicaciones', coalesce((select jsonb_agg(to_jsonb(u) order by u.orden) from peru.inv_ubicaciones u where u.inventario_id = p_inv), '[]'::jsonb));
$$;

-- ---------------------------------------------------------------- permisos
do $$
declare f text;
begin
  -- celular (sesión del usuario)
  foreach f in array array['pe_mis_tareas(text)', 'pe_buscar_sku(text)', 'pe_registrar(bigint, jsonb, boolean, text)',
                           'pe_lote(text)', 'pe_sku(text)', 'pe_cnt(bigint)', 'pe_fecha(text)', 'pe_usuario(text)'] loop
    execute format('grant execute on function public.%s to anon, authenticated, service_role', f);
  end loop;
  -- solo el PC
  foreach f in array array['pe_ubicaciones_generar(text[], integer, integer, integer, text)', 'pe_ubicaciones_cargar(jsonb, text)',
                           'pe_ubicaciones_lista()', 'pe_ubicacion_activar(text, boolean)', 'pe_maestra_cargar(jsonb)',
                           'pe_maestra_lista()', 'pe_maestra_editar(text, integer, text)', 'pe_inv_crear(text, text)',
                           'pe_inv_lista()', 'pe_inv_anular(bigint, text)', 'pe_inv_iniciar(bigint, text)',
                           'pe_inv_cargar_foto_ns(bigint, jsonb, text[], text)', 'pe_inv_asignar(bigint, text, text, text, text)',
                           'pe_inv_asignar_tarea(bigint, text)', 'pe_inv_tablero(bigint)', 'pe_inv_detalle_ubicacion(bigint, text)',
                           'pe_inv_conciliacion(bigint)', 'pe_inv_generar_reconteos(bigint, text[], text)',
                           'pe_inv_cerrar(bigint, boolean, text)', 'pe_inv_exportar(bigint)'] loop
    execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;

-- Módulos (aparecen en Admin › Usuarios) y perfil para los usuarios de Perú
do $$
begin
  if to_regclass('public.wms_modulos_app') is not null then
    insert into public.wms_modulos_app (codigo, plataforma, nombre, descripcion, orden, indice_app, reemplaza, activo) values
      ('APP_INVENTARIO_PERU', 'RF', 'Inventario Perú', 'Conteo del inventario de Perú (app 2026.12.02.1)', 190, 18, '{}', true),
      ('PC_INVENTARIO_PERU', 'PC', 'Inventario Perú', 'Productos, ubicaciones, etiquetas, avance y cierre del inventario de Perú', 58, null, '{}', true)
    on conflict (codigo) do update set indice_app = excluded.indice_app, descripcion = excluded.descripcion, nombre = excluded.nombre;
  end if;
  if to_regclass('public.wms_perfiles_usuario') is not null then
    insert into public.wms_perfiles_usuario (codigo, nombre, rol, modulos_pc, modulos_rf)
    values ('PERU_INVENTARIO', 'Perú · Inventario', 'OPERADOR', '{PC_INVENTARIO_PERU}', '{APP_INVENTARIO_PERU}')
    on conflict (codigo) do nothing;
  end if;
exception when others then
  raise notice 'Perfil de Perú no creado (%). Asigne los módulos a mano en Admin › Usuarios.', sqlerrm;
end $$;

commit;

-- Revisión
select 'Esquema peru' as que, count(*) as tablas from information_schema.tables where table_schema = 'peru';
-- FIN 80
