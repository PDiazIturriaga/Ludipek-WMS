-- =====================================================================
-- LUDIPEK WMS · 75 INVENTARIO GENERAL (toma de inventario total con la bodega detenida)
-- Módulo aparte del cíclico y de Inventario. Flujo:
--   1. PC crea el evento (INV-2026-01) ............................ wms_invgen_crear
--   2. PC "Fotografiar WMS": congela el stock y crea una tarea por ubicación (ID de conteo CNT-000123)
--      Altura (racks nivel 02+), Picking (nivel 01, FARMACIA, ESTANTE-GIWI) y Otras (arena, mermas, zonas)
--   3. PC "Fotografiar NetSuite": el PC lee NetSuite por SuiteQL y lo guarda .. wms_invgen_cargar_foto_ns
--   4. PC asigna pasillos a usuarios (sin cruces: una ubicación solo la cuenta su asignado)
--   5. Celular: escanear ubicación → altura por LPN + cajas; picking por SKU + lote + cajas; o VACÍA.
--      Conteo CIEGO: el celular nunca ve la cantidad del sistema.
--   6. Cualquier diferencia → reconteo automático por OTRO usuario. Vale el conteo que coincide
--      con el sistema o con un conteo anterior; en la ronda 3 vale el tercer conteo.
--   7. PC: tablero en vivo, conciliación físico vs WMS vs NetSuite, ajustes WMS y archivo para NetSuite.
-- Requiere 15 (bodegas), 31 (módulos). Se puede ejecutar más de una vez.
-- =====================================================================
begin;

-- ---------------------------------------------------------------- tablas
create table if not exists public.wms_invgen_eventos (
  id              bigserial primary key,
  codigo          text not null unique,
  bodega          text not null,
  nombre          text,
  estado          text not null default 'PREPARACION'
                  check (estado in ('PREPARACION', 'CONTEO', 'AJUSTADO', 'CERRADO', 'ANULADO')),
  foto_wms_en     timestamptz, foto_wms_por text,
  foto_ns_en      timestamptz, foto_ns_por text,
  ns_ubicaciones  text[] not null default '{}',     -- ubicaciones de NetSuite que corresponden a la bodega
  ajustado_en     timestamptz, ajustado_por text,
  creado_por      text, creado_en timestamptz not null default now(),
  cerrado_por     text, cerrado_en timestamptz
);
create unique index if not exists ux_invgen_un_activo on public.wms_invgen_eventos (bodega)
  where estado in ('PREPARACION', 'CONTEO');

create table if not exists public.wms_invgen_foto_wms (
  id          bigserial primary key,
  evento_id   bigint not null references public.wms_invgen_eventos(id) on delete cascade,
  ubicacion   text not null,
  lpn         text,
  sku         text not null,
  lote        text not null default 'S/L',
  vencimiento date,
  cajas       integer not null default 0,
  unidades    integer not null default 0
);
create index if not exists ix_invgen_foto_wms on public.wms_invgen_foto_wms (evento_id, ubicacion);
create index if not exists ix_invgen_foto_wms_lpn on public.wms_invgen_foto_wms (evento_id, lpn);

create table if not exists public.wms_invgen_foto_ns (
  id          bigserial primary key,
  evento_id   bigint not null references public.wms_invgen_eventos(id) on delete cascade,
  ubicacion_ns text not null default '',
  sku         text not null,
  lote        text not null default 'S/L',
  vencimiento date,
  cantidad    numeric not null default 0,
  costo_unit  numeric
);
create index if not exists ix_invgen_foto_ns on public.wms_invgen_foto_ns (evento_id, sku);

-- Ubicaciones del evento (una fila por ubicación: su estado final)
create table if not exists public.wms_invgen_ubicaciones (
  evento_id     bigint not null references public.wms_invgen_eventos(id) on delete cascade,
  ubicacion     text not null,
  tipo          text not null check (tipo in ('ALTURA', 'PICKING', 'OTRAS')),
  pasillo       text not null,
  orden         integer not null default 0,
  estado        text not null default 'PENDIENTE'
                check (estado in ('PENDIENTE', 'EN_RECONTEO', 'OK', 'DIFERENCIA')),
  tarea_final   bigint,
  primary key (evento_id, ubicacion)
);

create table if not exists public.wms_invgen_asignaciones (
  evento_id   bigint not null references public.wms_invgen_eventos(id) on delete cascade,
  pasillo     text not null,
  tipo        text not null,
  usuario     text not null,
  asignado_por text, asignado_en timestamptz not null default now(),
  primary key (evento_id, pasillo, tipo)
);

-- Tareas de conteo (ronda 1 = conteo, 2 y 3 = reconteos). El ID de conteo es CNT-<id>.
create table if not exists public.wms_invgen_tareas (
  id            bigserial primary key,
  evento_id     bigint not null references public.wms_invgen_eventos(id) on delete cascade,
  ubicacion     text not null,
  tipo          text not null,
  pasillo       text not null,
  ronda         integer not null default 1,
  asignado_a    text,
  estado        text not null default 'PENDIENTE'
                check (estado in ('PENDIENTE', 'OK', 'DIFERENCIA', 'CONFIRMADA', 'ANULADA')),
  resultado     text,                 -- VACIA | CON_STOCK
  contado_por   text,
  contado_en    timestamptz,
  creado_en     timestamptz not null default now()
);
create index if not exists ix_invgen_tareas_ev on public.wms_invgen_tareas (evento_id, estado);
create index if not exists ix_invgen_tareas_usr on public.wms_invgen_tareas (evento_id, asignado_a, estado);
create unique index if not exists ux_invgen_tarea_ronda on public.wms_invgen_tareas (evento_id, ubicacion, ronda)
  where estado <> 'ANULADA';

create table if not exists public.wms_invgen_conteos (
  id          bigserial primary key,
  tarea_id    bigint not null references public.wms_invgen_tareas(id) on delete cascade,
  evento_id   bigint not null,
  ubicacion   text not null,
  lpn         text,
  sku         text not null,
  lote        text not null default 'S/L',
  vencimiento date,
  cajas       integer not null default 0,
  sueltas     integer not null default 0,
  unidades    integer not null default 0,
  hallazgo    boolean not null default false,   -- LPN/SKU que no estaba en la foto de esa ubicación
  motivo      text,
  usuario     text,
  creado_en   timestamptz not null default now()
);
create index if not exists ix_invgen_conteos_t on public.wms_invgen_conteos (tarea_id);
create index if not exists ix_invgen_conteos_ev on public.wms_invgen_conteos (evento_id, sku);

do $$
declare t text;
begin
  foreach t in array array['wms_invgen_eventos', 'wms_invgen_foto_wms', 'wms_invgen_foto_ns', 'wms_invgen_ubicaciones',
                           'wms_invgen_asignaciones', 'wms_invgen_tareas', 'wms_invgen_conteos'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
  end loop;
end $$;
grant usage, select on all sequences in schema public to service_role;

-- ---------------------------------------------------------------- utilidades
create or replace function public.wms_invgen_tipo(p text)
returns text language sql immutable as $$
  select case
           when public.wms_es_ubicacion_picking(p) then 'PICKING'
           when upper(btrim(coalesce(p, ''))) ~ '^[A-Z]-[0-9]{2}-[0-9]{2}$' then 'ALTURA'
           else 'OTRAS'
         end;
$$;

create or replace function public.wms_invgen_pasillo(p text)
returns text language sql immutable as $$
  select case
           when upper(btrim(coalesce(p, ''))) ~ '^[A-Z]{1,2}-[0-9]{2}-[0-9]{2}$' then split_part(upper(btrim(p)), '-', 1)
           else upper(btrim(coalesce(p, '')))
         end;
$$;

-- Lote normalizado sin espacios ni saltos de línea al inicio o al final (lecturas GS1 / NetSuite)
create or replace function public.wms_invgen_lote(p text)
returns text language sql stable as $$
  select public.wms_normalizar_lote(regexp_replace(coalesce(p, ''), '^[[:space:]]+|[[:space:]]+$', '', 'g'));
$$;

create or replace function public.wms_invgen_cnt(p_id bigint)
returns text language sql immutable as $$ select 'CNT-' || lpad(p_id::text, 6, '0'); $$;

-- Firma de lo que hay en una ubicación (para comparar conteos entre sí y con el sistema).
-- Altura/Otras: por LPN + SKU + lote. Picking: por SKU + lote (no lleva LPN).
create or replace function public.wms_invgen_firma_sistema(p_evento bigint, p_ubic text, p_tipo text)
returns text language sql stable as $$
  select coalesce(string_agg(k || '=' || u, ';' order by k), '')
    from (select case when p_tipo = 'PICKING' then '' else coalesce(upper(lpn), '') || '|' end || sku || '|' || lote k,
                 sum(unidades) u
            from public.wms_invgen_foto_wms
           where evento_id = p_evento and ubicacion = p_ubic
           group by 1 having sum(unidades) <> 0) x;
$$;

create or replace function public.wms_invgen_firma_tarea(p_tarea bigint)
returns text language sql stable as $$
  select coalesce(string_agg(k || '=' || u, ';' order by k), '')
    from (select case when t.tipo = 'PICKING' then '' else coalesce(upper(c.lpn), '') || '|' end || c.sku || '|' || c.lote k,
                 sum(c.unidades) u
            from public.wms_invgen_conteos c join public.wms_invgen_tareas t on t.id = c.tarea_id
           where c.tarea_id = p_tarea
           group by 1 having sum(c.unidades) <> 0) x;
$$;

-- ---------------------------------------------------------------- PC: evento
create or replace function public.wms_invgen_crear(p_bodega text, p_nombre text default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_bod text := public.wms_bodega_valida(p_bodega);
  v_usr text := public.wms_contexto(p_usuario, 'PC');
  v_anio int := extract(year from now() at time zone 'America/Santiago')::int;
  v_n int;
  e record;
begin
  if exists (select 1 from wms_invgen_eventos where bodega = v_bod and estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: ya hay un inventario general abierto en %. Ciérrelo o anúlelo antes de crear otro.', v_bod;
  end if;
  select count(*) + 1 into v_n from wms_invgen_eventos where codigo like 'INV-' || v_anio || '-%';
  insert into wms_invgen_eventos (codigo, bodega, nombre, creado_por)
  values ('INV-' || v_anio || '-' || lpad(v_n::text, 2, '0') || case when v_bod ilike '%concep%' then '-CCP' else '' end,
          v_bod, nullif(btrim(coalesce(p_nombre, '')), ''), v_usr)
  returning * into e;
  return to_jsonb(e);
end $$;

create or replace function public.wms_invgen_eventos_lista(p_bodega text)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(e) order by e.id desc), '[]'::jsonb)
    from wms_invgen_eventos e where e.bodega = public.wms_bodega_valida(p_bodega);
$$;

create or replace function public.wms_invgen_anular(p_evento bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_usr text := public.wms_contexto(p_usuario, 'PC');
begin
  update wms_invgen_eventos set estado = 'ANULADO', cerrado_por = v_usr, cerrado_en = now()
   where id = p_evento and estado in ('PREPARACION', 'CONTEO');
  if not found then raise exception 'WMS: solo se anula un inventario en preparación o en conteo'; end if;
  return jsonb_build_object('id', p_evento, 'estado', 'ANULADO');
end $$;

-- Foto del WMS: congela el stock y crea las tareas de la ronda 1 (una por ubicación).
-- Se puede volver a sacar mientras nadie haya contado (ej. se procesó algo pendiente).
create or replace function public.wms_invgen_foto_wms(p_evento bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.wms_contexto(p_usuario, 'PC');
  e record;
  v_ubic int; v_filas int;
begin
  select * into e from wms_invgen_eventos where id = p_evento for update;
  if not found or e.estado not in ('PREPARACION', 'CONTEO') then
    raise exception 'WMS: el inventario no está en preparación ni en conteo';
  end if;
  if exists (select 1 from wms_invgen_tareas where evento_id = p_evento and contado_en is not null) then
    raise exception 'WMS: ya hay conteos registrados; la foto del WMS no se puede volver a sacar';
  end if;

  delete from wms_invgen_foto_wms where evento_id = p_evento;
  insert into wms_invgen_foto_wms (evento_id, ubicacion, lpn, sku, lote, vencimiento, cajas, unidades)
  select p_evento, upper(btrim(i.codigo_ubicacion)), nullif(upper(btrim(coalesce(i.lpn, i.lpn_origen, ''))), ''),
         public.wms_normalizar_sku(i.sku), public.wms_invgen_lote(i.lote),
         coalesce(i.fecha_vencimiento, public.wms_fecha_desde_texto(i.fecha_vencimiento_cl)),
         coalesce(i.cajas, 0), coalesce(i.cantidad_unidades, 0)
    from bodega_inventario_ubicacion i
   where i.bodega = e.bodega and coalesce(i.cantidad_unidades, 0) > 0
     and exists (select 1 from bodega_ubicaciones u where u.bodega = e.bodega
                  and upper(btrim(u.codigo_ubicacion)) = upper(btrim(i.codigo_ubicacion)));
  get diagnostics v_filas = row_count;

  delete from wms_invgen_tareas where evento_id = p_evento;
  delete from wms_invgen_ubicaciones where evento_id = p_evento;
  insert into wms_invgen_ubicaciones (evento_id, ubicacion, tipo, pasillo, orden)
  select p_evento, c, public.wms_invgen_tipo(c), public.wms_invgen_pasillo(c), row_number() over (order by c)
    from (select distinct upper(btrim(u.codigo_ubicacion)) c
            from bodega_ubicaciones u
           where u.bodega = e.bodega
             and (coalesce(u.estado, '') not ilike 'bloque%' and coalesce(u.estado_ubicacion, '') not ilike 'bloque%'
                  or exists (select 1 from wms_invgen_foto_wms f where f.evento_id = p_evento
                              and f.ubicacion = upper(btrim(u.codigo_ubicacion))))) x;
  get diagnostics v_ubic = row_count;

  insert into wms_invgen_tareas (evento_id, ubicacion, tipo, pasillo, ronda, asignado_a)
  select u.evento_id, u.ubicacion, u.tipo, u.pasillo, 1, a.usuario
    from wms_invgen_ubicaciones u
    left join wms_invgen_asignaciones a on a.evento_id = u.evento_id and a.pasillo = u.pasillo and a.tipo = u.tipo
   where u.evento_id = p_evento;

  update wms_invgen_eventos set estado = 'CONTEO', foto_wms_en = now(), foto_wms_por = v_usr where id = p_evento;
  return jsonb_build_object('ubicaciones', v_ubic, 'filas_stock', v_filas, 'foto_en', now());
end $$;

-- Foto de NetSuite: el PC la lee por SuiteQL y la envía.
-- p_filas = [{"ubicacion_ns":"Santiago","sku":"X","lote":"L1","vencimiento":"2027-01-31","cantidad":10,"costo_unit":1500}]
create or replace function public.wms_invgen_cargar_foto_ns(p_evento bigint, p_filas jsonb, p_ubicaciones_ns text[] default null,
                                                            p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.wms_contexto(p_usuario, 'PC');
  n int;
begin
  if not exists (select 1 from wms_invgen_eventos where id = p_evento and estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: el inventario no está en preparación ni en conteo';
  end if;
  delete from wms_invgen_foto_ns where evento_id = p_evento;
  insert into wms_invgen_foto_ns (evento_id, ubicacion_ns, sku, lote, vencimiento, cantidad, costo_unit)
  select p_evento, coalesce(r->>'ubicacion_ns', ''), public.wms_normalizar_sku(r->>'sku'), public.wms_invgen_lote(r->>'lote'),
         public.wms_fecha_desde_texto(r->>'vencimiento'), coalesce((r->>'cantidad')::numeric, 0), (r->>'costo_unit')::numeric
    from jsonb_array_elements(coalesce(p_filas, '[]'::jsonb)) r
   where coalesce(r->>'sku', '') <> '';
  get diagnostics n = row_count;
  update wms_invgen_eventos
     set foto_ns_en = now(), foto_ns_por = v_usr,
         ns_ubicaciones = coalesce(p_ubicaciones_ns, ns_ubicaciones)
   where id = p_evento;
  return jsonb_build_object('filas', n, 'foto_en', now());
end $$;

-- Asignar (o quitar con p_asignado null) un pasillo + tipo a un usuario.
-- Mueve las tareas pendientes de la ronda 1 de ese pasillo. Los reconteos se asignan aparte.
create or replace function public.wms_invgen_asignar(p_evento bigint, p_pasillo text, p_tipo text, p_asignado text,
                                                     p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.wms_contexto(p_usuario, 'PC');
  v_pas text := upper(btrim(coalesce(p_pasillo, '')));
  v_tipo text := upper(btrim(coalesce(p_tipo, '')));
  v_asig text := nullif(upper(btrim(coalesce(p_asignado, ''))), '');
  n int;
begin
  if not exists (select 1 from wms_invgen_eventos where id = p_evento and estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: el inventario no está en preparación ni en conteo';
  end if;
  if v_asig is null then
    delete from wms_invgen_asignaciones where evento_id = p_evento and pasillo = v_pas and tipo = v_tipo;
  else
    insert into wms_invgen_asignaciones (evento_id, pasillo, tipo, usuario, asignado_por)
    values (p_evento, v_pas, v_tipo, v_asig, v_usr)
    on conflict (evento_id, pasillo, tipo) do update
      set usuario = excluded.usuario, asignado_por = excluded.asignado_por, asignado_en = now();
  end if;
  update wms_invgen_tareas set asignado_a = v_asig
   where evento_id = p_evento and pasillo = v_pas and tipo = v_tipo and ronda = 1 and estado = 'PENDIENTE';
  get diagnostics n = row_count;
  return jsonb_build_object('pasillo', v_pas, 'tipo', v_tipo, 'usuario', v_asig, 'tareas', n);
end $$;

-- Asignar un reconteo puntual (o cualquier tarea pendiente) a otro usuario
create or replace function public.wms_invgen_asignar_tarea(p_tarea bigint, p_asignado text, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_asig text := nullif(upper(btrim(coalesce(p_asignado, ''))), '');
  t record;
begin
  perform public.wms_contexto(p_usuario, 'PC');
  select * into t from wms_invgen_tareas where id = p_tarea and estado = 'PENDIENTE' for update;
  if not found then raise exception 'WMS: la tarea no está pendiente'; end if;
  if t.ronda > 1 and v_asig is not null and exists (
       select 1 from wms_invgen_tareas x where x.evento_id = t.evento_id and x.ubicacion = t.ubicacion
          and x.ronda < t.ronda and upper(coalesce(x.contado_por, '')) = v_asig) then
    raise exception 'WMS: el reconteo debe hacerlo un usuario distinto a quien ya contó %', t.ubicacion;
  end if;
  update wms_invgen_tareas set asignado_a = v_asig where id = p_tarea;
  return jsonb_build_object('id', p_tarea, 'conteo', public.wms_invgen_cnt(p_tarea), 'asignado_a', v_asig);
end $$;

-- ---------------------------------------------------------------- celular
-- Inventario activo de la bodega y las tareas del usuario (sin cantidades del sistema: conteo ciego)
create or replace function public.wms_invgen_mis_tareas(p_bodega text, p_usuario text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_usr text := public.wms_usuario_efectivo(p_usuario);
  e record;
begin
  select * into e from wms_invgen_eventos
   where bodega = public.wms_bodega_valida(p_bodega) and estado = 'CONTEO' order by id desc limit 1;
  if not found then
    return jsonb_build_object('evento', null);
  end if;
  return jsonb_build_object(
    'evento', jsonb_build_object('id', e.id, 'codigo', e.codigo, 'nombre', e.nombre),
    'usuario', v_usr,
    'tareas', coalesce((select jsonb_agg(jsonb_build_object(
                  'id', t.id, 'conteo', public.wms_invgen_cnt(t.id), 'ubicacion', t.ubicacion, 'tipo', t.tipo,
                  'pasillo', t.pasillo, 'ronda', t.ronda, 'estado', t.estado, 'resultado', t.resultado,
                  'contado_en', t.contado_en)
                order by (t.estado <> 'PENDIENTE'), t.ronda desc, u.orden)
                from wms_invgen_tareas t join wms_invgen_ubicaciones u on u.evento_id = t.evento_id and u.ubicacion = t.ubicacion
               where t.evento_id = e.id and t.estado <> 'ANULADA'
                 and (upper(coalesce(t.asignado_a, '')) = v_usr or upper(coalesce(t.contado_por, '')) = v_usr)), '[]'::jsonb));
end $$;

-- Datos de un LPN escaneado (SKU, lote, vencimiento, múltiplo) SIN cantidades.
-- en_ubicacion = el WMS lo tenía en la ubicación que se cuenta (si no, el celular pide motivo de hallazgo).
drop function if exists public.wms_invgen_lpn_info(bigint, text);
create or replace function public.wms_invgen_lpn_info(p_evento bigint, p_lpn text, p_ubicacion text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce((
    select jsonb_build_object('lpn', f.lpn, 'sku', f.sku, 'lote', f.lote, 'vencimiento', f.vencimiento,
                              'descripcion', m.descripcion, 'multiplo', coalesce(nullif(m.multiplo, 0), 1), 'conocido', true,
                              'en_ubicacion', f.ubicacion = upper(btrim(coalesce(p_ubicacion, ''))))
      from wms_invgen_foto_wms f
      left join maestra_sku m on upper(m.sku) = f.sku
     where f.evento_id = p_evento and upper(f.lpn) = upper(btrim(coalesce(p_lpn, '')))
     order by (f.ubicacion = upper(btrim(coalesce(p_ubicacion, '')))) desc, f.unidades desc limit 1),
    jsonb_build_object('lpn', upper(btrim(coalesce(p_lpn, ''))), 'conocido', false, 'en_ubicacion', false));
$$;

-- Lotes que el WMS tenía de un SKU (para elegir en picking; sin cantidades)
drop function if exists public.wms_invgen_lotes_sku(bigint, text);
create or replace function public.wms_invgen_lotes_sku(p_evento bigint, p_sku text, p_ubicacion text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'sku', s.sku, 'descripcion', m.descripcion, 'multiplo', coalesce(nullif(m.multiplo, 0), 1),
    'en_ubicacion', exists (select 1 from wms_invgen_foto_wms f where f.evento_id = p_evento and f.sku = s.sku
                             and f.ubicacion = upper(btrim(coalesce(p_ubicacion, '')))),
    'lotes', coalesce((select jsonb_agg(distinct jsonb_build_object('lote', f.lote, 'vencimiento', f.vencimiento))
                         from wms_invgen_foto_wms f where f.evento_id = p_evento and f.sku = s.sku), '[]'::jsonb))
    from (select coalesce((select upper(x.sku) from maestra_sku x
                             where upper(x.sku) = public.wms_normalizar_sku(p_sku)
                                or btrim(x.codigo_barras) = btrim(coalesce(p_sku, '')) limit 1),
                          public.wms_normalizar_sku(p_sku)) sku) s
    left join lateral (select x.descripcion, x.multiplo from maestra_sku x where upper(x.sku) = s.sku
                        order by x.activo desc nulls last limit 1) m on true;
$$;

-- Registrar el conteo de una tarea.
-- p_lineas = [{"lpn":"LPN-1","sku":"X","lote":"L","vencimiento":"2027-01-31","cajas":10,"sueltas":0,"motivo":null}]
-- p_vacia = true → la ubicación está vacía (sin líneas).
create or replace function public.wms_invgen_registrar(p_tarea bigint, p_lineas jsonb, p_vacia boolean default false,
                                                       p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.wms_contexto(p_usuario, 'RF');
  t record;
  r jsonb;
  v_sku text; v_lote text; v_mult int; v_unid int; v_cajas int; v_sueltas int; v_lpn text;
  v_firma text; v_sist text; v_estado text; v_resultado text; v_siguiente bigint; v_nuevo_asig text;
  v_hall boolean;
begin
  select * into t from wms_invgen_tareas where id = p_tarea for update;
  if not found then raise exception 'WMS: conteo % no existe', p_tarea; end if;
  if t.estado <> 'PENDIENTE' then
    raise exception 'WMS: % (%) ya fue contado', public.wms_invgen_cnt(t.id), t.ubicacion;
  end if;
  if not exists (select 1 from wms_invgen_eventos where id = t.evento_id and estado = 'CONTEO') then
    raise exception 'WMS: el inventario general no está en conteo';
  end if;
  if upper(coalesce(t.asignado_a, '')) <> v_usr and not public.wms_es_admin(v_usr) then
    raise exception 'WMS: % está asignada a %', t.ubicacion, coalesce(t.asignado_a, 'nadie (pida que se la asignen)');
  end if;
  if t.ronda > 1 and exists (select 1 from wms_invgen_tareas x where x.evento_id = t.evento_id and x.ubicacion = t.ubicacion
                                and x.ronda < t.ronda and upper(coalesce(x.contado_por, '')) = v_usr) then
    raise exception 'WMS: el reconteo de % lo debe hacer otro usuario', t.ubicacion;
  end if;
  if not coalesce(p_vacia, false) and jsonb_array_length(coalesce(p_lineas, '[]'::jsonb)) = 0 then
    raise exception 'WMS: ingrese lo contado o marque la ubicación como VACÍA';
  end if;

  delete from wms_invgen_conteos where tarea_id = p_tarea;
  if not coalesce(p_vacia, false) then
    for r in select * from jsonb_array_elements(p_lineas) loop
      v_sku := public.wms_normalizar_sku(r->>'sku');
      if v_sku = '' then raise exception 'WMS: falta el SKU en una línea'; end if;
      v_lote := public.wms_invgen_lote(r->>'lote');
      v_lpn := case when t.tipo = 'PICKING' then null else nullif(upper(btrim(coalesce(r->>'lpn', ''))), '') end;
      select coalesce(nullif(multiplo, 0), 1) into v_mult from maestra_sku where upper(sku) = v_sku limit 1;
      v_mult := coalesce(v_mult, 1);
      v_cajas := greatest(coalesce((r->>'cajas')::int, 0), 0);
      v_sueltas := greatest(coalesce((r->>'sueltas')::int, 0), 0);
      v_unid := v_cajas * v_mult + v_sueltas;
      if v_unid <= 0 then raise exception 'WMS: la línea de % no tiene cantidad', v_sku; end if;
      v_hall := not exists (select 1 from wms_invgen_foto_wms f where f.evento_id = t.evento_id and f.ubicacion = t.ubicacion
                               and f.sku = v_sku and (v_lpn is null or upper(coalesce(f.lpn, '')) = v_lpn));
      if v_hall and coalesce(btrim(r->>'motivo'), '') = '' then
        raise exception 'WMS: % no estaba en % según el WMS: indique el motivo del hallazgo', coalesce(v_lpn, v_sku), t.ubicacion;
      end if;
      insert into wms_invgen_conteos (tarea_id, evento_id, ubicacion, lpn, sku, lote, vencimiento, cajas, sueltas, unidades,
                                      hallazgo, motivo, usuario)
      values (p_tarea, t.evento_id, t.ubicacion, v_lpn, v_sku, v_lote,
              coalesce(public.wms_fecha_desde_texto(r->>'vencimiento'),   -- sin fecha: la que el WMS tenía para ese SKU + lote
                       (select min(f.vencimiento) from wms_invgen_foto_wms f where f.evento_id = t.evento_id and f.sku = v_sku and f.lote = v_lote)),
              v_cajas, v_sueltas, v_unid, v_hall, nullif(btrim(coalesce(r->>'motivo', '')), ''), v_usr);
    end loop;
  end if;

  v_resultado := case when coalesce(p_vacia, false) then 'VACIA' else 'CON_STOCK' end;
  v_firma := public.wms_invgen_firma_tarea(p_tarea);
  v_sist := public.wms_invgen_firma_sistema(t.evento_id, t.ubicacion, t.tipo);

  if v_firma = v_sist then
    v_estado := 'OK';
  elsif exists (select 1 from wms_invgen_tareas x where x.evento_id = t.evento_id and x.ubicacion = t.ubicacion
                   and x.ronda < t.ronda and x.estado = 'DIFERENCIA' and public.wms_invgen_firma_tarea(x.id) = v_firma) then
    v_estado := 'CONFIRMADA';        -- dos conteos coinciden entre sí: la diferencia es real
  elsif t.ronda >= 3 then
    v_estado := 'CONFIRMADA';        -- tercer conteo (supervisor): vale este
  else
    v_estado := 'DIFERENCIA';
  end if;

  update wms_invgen_tareas set estado = v_estado, resultado = v_resultado, contado_por = v_usr, contado_en = now()
   where id = p_tarea;

  if v_estado = 'DIFERENCIA' then
    -- Reconteo automático por OTRO usuario: el del evento con menos pendientes que no haya contado esta ubicación
    select a.usuario into v_nuevo_asig
      from (select distinct usuario from wms_invgen_asignaciones where evento_id = t.evento_id) a
     where upper(a.usuario) <> v_usr
       and not exists (select 1 from wms_invgen_tareas x where x.evento_id = t.evento_id and x.ubicacion = t.ubicacion
                          and upper(coalesce(x.contado_por, '')) = upper(a.usuario))
     order by (select count(*) from wms_invgen_tareas p where p.evento_id = t.evento_id and p.estado = 'PENDIENTE'
                and upper(coalesce(p.asignado_a, '')) = upper(a.usuario)), a.usuario
     limit 1;
    insert into wms_invgen_tareas (evento_id, ubicacion, tipo, pasillo, ronda, asignado_a)
    values (t.evento_id, t.ubicacion, t.tipo, t.pasillo, t.ronda + 1, v_nuevo_asig)
    returning id into v_siguiente;
    update wms_invgen_ubicaciones set estado = 'EN_RECONTEO' where evento_id = t.evento_id and ubicacion = t.ubicacion;
  else
    update wms_invgen_ubicaciones set estado = case when v_estado = 'OK' then 'OK' else 'DIFERENCIA' end, tarea_final = p_tarea
     where evento_id = t.evento_id and ubicacion = t.ubicacion;
  end if;

  -- El celular solo sabe si quedó cerrada o si va a reconteo (sin cantidades)
  return jsonb_build_object('conteo', public.wms_invgen_cnt(p_tarea), 'ubicacion', t.ubicacion,
                            'estado', case when v_estado = 'DIFERENCIA' then 'RECONTEO' else 'REGISTRADO' end,
                            'reconteo', case when v_siguiente is null then null else public.wms_invgen_cnt(v_siguiente) end,
                            'reconteo_asignado_a', v_nuevo_asig);
end $$;

-- ---------------------------------------------------------------- PC: tablero en vivo
create or replace function public.wms_invgen_tablero(p_evento bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  with e as (select * from wms_invgen_eventos where id = p_evento),
  u as (select * from wms_invgen_ubicaciones where evento_id = p_evento),
  t as (select * from wms_invgen_tareas where evento_id = p_evento and estado <> 'ANULADA'),
  por_usr as (
    select coalesce(t.asignado_a, 'SIN ASIGNAR') usuario,
           count(*) total,
           count(*) filter (where t.estado <> 'PENDIENTE') contadas,
           count(*) filter (where t.estado = 'PENDIENTE') pendientes,
           count(*) filter (where t.estado = 'PENDIENTE' and t.ronda > 1) reconteos_pend,
           count(*) filter (where t.estado in ('DIFERENCIA', 'CONFIRMADA')) con_diferencia,
           count(*) filter (where t.resultado = 'VACIA') vacias,
           min(t.contado_en) primero, max(t.contado_en) ultimo,
           string_agg(distinct t.pasillo || ' ' || initcap(t.tipo), ', ') pasillos
      from t group by 1
  )
  select jsonb_build_object(
    'evento', (select to_jsonb(e) from e),
    'movimientos_post_foto', (select count(*) from historial_movimientos h, e
                               where h.bodega = e.bodega and e.foto_wms_en is not null and h.fecha > e.foto_wms_en
                                 and h.tipo_movimiento not like 'AJUSTE_INV_GENERAL%'),
    'resumen', (select jsonb_build_object(
        'ubicaciones', count(*),
        'pendientes', count(*) filter (where estado = 'PENDIENTE'),
        'en_reconteo', count(*) filter (where estado = 'EN_RECONTEO'),
        'ok', count(*) filter (where estado = 'OK'),
        'diferencia', count(*) filter (where estado = 'DIFERENCIA'),
        'vacias', (select count(*) from t where t.resultado = 'VACIA' and t.id in (select tarea_final from u)),
        'sin_asignar', (select count(*) from t where t.estado = 'PENDIENTE' and t.asignado_a is null),
        'por_tipo', (select jsonb_object_agg(tipo, jsonb_build_object('total', n, 'cerradas', c)) from (
                       select tipo, count(*) n, count(*) filter (where estado in ('OK', 'DIFERENCIA')) c from u group by tipo) x)
      ) from u),
    'usuarios', coalesce((select jsonb_agg(jsonb_build_object(
        'usuario', usuario, 'total', total, 'contadas', contadas, 'pendientes', pendientes,
        'reconteos_pend', reconteos_pend, 'con_diferencia', con_diferencia, 'vacias', vacias, 'pasillos', pasillos,
        'primero', primero, 'ultimo', ultimo,
        'ritmo_hora', case when contadas > 1 and ultimo > primero
                           then round(contadas / greatest(extract(epoch from ultimo - primero) / 3600.0, 0.05), 1) end)
        order by usuario = 'SIN ASIGNAR', usuario) from por_usr), '[]'::jsonb),
    'pasillos', coalesce((select jsonb_agg(jsonb_build_object(
        'pasillo', pasillo, 'tipo', tipo, 'total', n, 'pendientes', p, 'en_reconteo', r, 'ok', ok, 'diferencia', d,
        'asignado', (select a.usuario from wms_invgen_asignaciones a where a.evento_id = p_evento and a.pasillo = x.pasillo and a.tipo = x.tipo))
        order by tipo, pasillo) from (
          select pasillo, tipo, count(*) n, count(*) filter (where estado = 'PENDIENTE') p,
                 count(*) filter (where estado = 'EN_RECONTEO') r, count(*) filter (where estado = 'OK') ok,
                 count(*) filter (where estado = 'DIFERENCIA') d
            from u group by pasillo, tipo) x), '[]'::jsonb),
    'ultimos', coalesce((select jsonb_agg(z order by z->>'contado_en' desc) from (
        select jsonb_build_object('id', t.id, 'conteo', public.wms_invgen_cnt(t.id), 'ubicacion', t.ubicacion, 'tipo', t.tipo,
               'ronda', t.ronda, 'usuario', t.contado_por, 'contado_en', t.contado_en, 'estado', t.estado, 'resultado', t.resultado,
               'sistema_un', (select coalesce(sum(f.unidades), 0) from wms_invgen_foto_wms f where f.evento_id = p_evento and f.ubicacion = t.ubicacion),
               'fisico_un', (select coalesce(sum(c.unidades), 0) from wms_invgen_conteos c where c.tarea_id = t.id),
               'lineas', (select count(*) from wms_invgen_conteos c where c.tarea_id = t.id),
               'hallazgos', (select count(*) from wms_invgen_conteos c where c.tarea_id = t.id and c.hallazgo)) z
          from t where t.contado_en is not null order by t.contado_en desc limit 300) q), '[]'::jsonb),
    'reconteos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'conteo', public.wms_invgen_cnt(t.id),
        'ubicacion', t.ubicacion, 'ronda', t.ronda, 'asignado_a', t.asignado_a,
        'contaron', (select string_agg(x.contado_por, ', ' order by x.ronda) from t x where x.ubicacion = t.ubicacion and x.contado_en is not null))
        order by t.id) from t where t.estado = 'PENDIENTE' and t.ronda > 1), '[]'::jsonb));
$$;

-- Detalle de una ubicación: sistema vs cada conteo (PC)
create or replace function public.wms_invgen_detalle_ubicacion(p_evento bigint, p_ubicacion text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'ubicacion', upper(btrim(p_ubicacion)),
    'sistema', coalesce((select jsonb_agg(jsonb_build_object('lpn', lpn, 'sku', sku, 'lote', lote, 'vencimiento', vencimiento,
                         'cajas', cajas, 'unidades', unidades) order by sku, lote, lpn)
                         from wms_invgen_foto_wms where evento_id = p_evento and ubicacion = upper(btrim(p_ubicacion))), '[]'::jsonb),
    'conteos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'conteo', public.wms_invgen_cnt(t.id), 'ronda', t.ronda,
                         'estado', t.estado, 'usuario', t.contado_por, 'contado_en', t.contado_en, 'asignado_a', t.asignado_a,
                         'lineas', coalesce((select jsonb_agg(jsonb_build_object('lpn', c.lpn, 'sku', c.sku, 'lote', c.lote,
                                       'vencimiento', c.vencimiento, 'cajas', c.cajas, 'sueltas', c.sueltas, 'unidades', c.unidades,
                                       'hallazgo', c.hallazgo, 'motivo', c.motivo) order by c.sku, c.lote)
                                     from wms_invgen_conteos c where c.tarea_id = t.id), '[]'::jsonb)) order by t.ronda)
                         from wms_invgen_tareas t where t.evento_id = p_evento and t.ubicacion = upper(btrim(p_ubicacion))
                           and t.estado <> 'ANULADA'), '[]'::jsonb));
$$;

-- ---------------------------------------------------------------- conciliación
-- Físico = conteo que cerró cada ubicación (OK o DIFERENCIA confirmada). Ubicaciones sin cerrar: se toma el sistema.
create or replace function public.wms_invgen_conciliacion(p_evento bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  with e as (select * from wms_invgen_eventos where id = p_evento),
  fisico as (
    select c.sku, c.lote, sum(c.unidades) un
      from wms_invgen_ubicaciones u join wms_invgen_conteos c on c.tarea_id = u.tarea_final
     where u.evento_id = p_evento and u.estado in ('OK', 'DIFERENCIA')
     group by 1, 2
    union all
    select f.sku, f.lote, sum(f.unidades)
      from wms_invgen_ubicaciones u join wms_invgen_foto_wms f on f.evento_id = u.evento_id and f.ubicacion = u.ubicacion
     where u.evento_id = p_evento and u.estado in ('PENDIENTE', 'EN_RECONTEO')
     group by 1, 2
  ),
  fis as (select sku, lote, sum(un) un from fisico group by 1, 2),
  wms as (select sku, lote, sum(unidades) un, min(vencimiento) venc from wms_invgen_foto_wms where evento_id = p_evento group by 1, 2),
  ns as (select n.sku, n.lote, sum(n.cantidad) un, max(n.costo_unit) costo, min(n.vencimiento) venc
           from wms_invgen_foto_ns n, e
          where n.evento_id = p_evento and (cardinality(e.ns_ubicaciones) = 0 or n.ubicacion_ns = any(e.ns_ubicaciones))
          group by 1, 2),
  k as (select sku, lote from fis union select sku, lote from wms union select sku, lote from ns),
  filas as (
    select k.sku, k.lote, m.descripcion, m.marca, coalesce(wms.venc, ns.venc) venc,
           coalesce(fis.un, 0) fisico, coalesce(wms.un, 0) wms, ns.un ns, ns.costo,
           coalesce(fis.un, 0) - coalesce(wms.un, 0) dif_wms,
           case when ns.un is null and (select foto_ns_en from e) is null then null else coalesce(fis.un, 0) - coalesce(ns.un, 0) end dif_ns
      from k left join fis on fis.sku = k.sku and fis.lote = k.lote
             left join wms on wms.sku = k.sku and wms.lote = k.lote
             left join ns on ns.sku = k.sku and ns.lote = k.lote
             left join lateral (select x.descripcion, x.marca from maestra_sku x where upper(x.sku) = k.sku
                                 order by x.activo desc nulls last limit 1) m on true
  )
  select jsonb_build_object(
    'filas', coalesce((select jsonb_agg(jsonb_build_object(
        'sku', sku, 'lote', lote, 'descripcion', descripcion, 'marca', marca, 'vencimiento', venc,
        'fisico', fisico, 'wms', wms, 'ns', ns, 'costo_unit', costo, 'dif_wms', dif_wms, 'dif_ns', dif_ns,
        'valor_dif_ns', case when dif_ns is not null and costo is not null then round(dif_ns * costo) end,
        'clasificacion', case
            when dif_wms = 0 and coalesce(dif_ns, 0) = 0 then 'OK'
            when dif_wms <> 0 and coalesce(dif_ns, 0) = 0 then 'AJUSTAR SOLO WMS'
            when dif_wms = 0 and coalesce(dif_ns, 0) <> 0 then 'AJUSTAR SOLO NETSUITE'
            else 'AJUSTAR WMS Y NETSUITE' end)
        order by abs(dif_wms) + abs(coalesce(dif_ns, 0)) desc, sku, lote) from filas), '[]'::jsonb),
    'kpi', (select jsonb_build_object(
        'ubicaciones', count(*),
        'cerradas', count(*) filter (where estado in ('OK', 'DIFERENCIA')),
        'exactitud_ubicaciones', case when count(*) filter (where estado in ('OK', 'DIFERENCIA')) > 0
             then round(count(*) filter (where estado = 'OK')::numeric / count(*) filter (where estado in ('OK', 'DIFERENCIA')), 4) end)
        from wms_invgen_ubicaciones where evento_id = p_evento),
    'kpi_sku', (select jsonb_build_object(
        'skus_lote', count(*), 'ok_wms', count(*) filter (where dif_wms = 0),
        'exactitud_wms', case when count(*) > 0 then round(count(*) filter (where dif_wms = 0)::numeric / count(*), 4) end,
        'ok_ns', count(*) filter (where coalesce(dif_ns, 0) = 0),
        'exactitud_ns', case when count(*) > 0 then round(count(*) filter (where coalesce(dif_ns, 0) = 0)::numeric / count(*), 4) end,
        'unidades_fisico', sum(fisico), 'unidades_wms', sum(wms), 'unidades_ns', sum(ns),
        'dif_wms_neta', sum(dif_wms), 'dif_wms_abs', sum(abs(dif_wms)),
        'dif_ns_neta', sum(dif_ns), 'dif_ns_abs', sum(abs(dif_ns)),
        'valor_ns_neto', sum(dif_ns * costo), 'valor_ns_abs', sum(abs(dif_ns) * costo)) from filas),
    'ubicaciones_dif', coalesce((select jsonb_agg(jsonb_build_object('ubicacion', u.ubicacion, 'tipo', u.tipo, 'conteo', public.wms_invgen_cnt(u.tarea_final),
        'sistema_un', (select coalesce(sum(f.unidades), 0) from wms_invgen_foto_wms f where f.evento_id = p_evento and f.ubicacion = u.ubicacion),
        'fisico_un', (select coalesce(sum(c.unidades), 0) from wms_invgen_conteos c where c.tarea_id = u.tarea_final),
        'rondas', (select max(ronda) from wms_invgen_tareas x where x.evento_id = p_evento and x.ubicacion = u.ubicacion and x.estado <> 'ANULADA'))
        order by u.ubicacion) from wms_invgen_ubicaciones u where u.evento_id = p_evento and u.estado = 'DIFERENCIA'), '[]'::jsonb));
$$;

-- ---------------------------------------------------------------- ajustes WMS
-- Deja el WMS igual al físico en las ubicaciones con diferencia confirmada y registra el kardex
-- (AJUSTE_INV_GENERAL_POSITIVO / _NEGATIVO por SKU y lote). Exige todas las ubicaciones cerradas.
create or replace function public.wms_invgen_aplicar_ajustes(p_evento bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.wms_contexto(p_usuario, 'PC');
  e record;
  u record; d record; cl record;
  v_ubic int := 0; v_pos int := 0; v_neg int := 0;
begin
  select * into e from wms_invgen_eventos where id = p_evento for update;
  if not found or e.estado <> 'CONTEO' then raise exception 'WMS: el inventario no está en conteo'; end if;
  if exists (select 1 from wms_invgen_ubicaciones where evento_id = p_evento and estado in ('PENDIENTE', 'EN_RECONTEO')) then
    raise exception 'WMS: faltan % ubicaciones por cerrar (pendientes o en reconteo)',
      (select count(*) from wms_invgen_ubicaciones where evento_id = p_evento and estado in ('PENDIENTE', 'EN_RECONTEO'));
  end if;

  for u in select * from wms_invgen_ubicaciones where evento_id = p_evento and estado = 'DIFERENCIA' order by ubicacion loop
    v_ubic := v_ubic + 1;
    -- kardex neto por SKU + lote: físico - lo que hay hoy en el WMS
    for d in
      select k.sku, k.lote,
             coalesce((select sum(c.unidades) from wms_invgen_conteos c where c.tarea_id = u.tarea_final and c.sku = k.sku and c.lote = k.lote), 0)
           - coalesce((select sum(i.cantidad_unidades) from bodega_inventario_ubicacion i
                        where i.bodega = e.bodega and upper(btrim(i.codigo_ubicacion)) = u.ubicacion
                          and public.wms_normalizar_sku(i.sku) = k.sku and public.wms_invgen_lote(i.lote) = k.lote), 0) dif
        from (select c.sku, c.lote from wms_invgen_conteos c where c.tarea_id = u.tarea_final
              union
              select public.wms_normalizar_sku(i.sku), public.wms_invgen_lote(i.lote) from bodega_inventario_ubicacion i
               where i.bodega = e.bodega and upper(btrim(i.codigo_ubicacion)) = u.ubicacion) k
    loop
      if d.dif > 0 then
        perform public.wms_kardex(e.bodega, 'AJUSTE_INV_GENERAL_POSITIVO', null::text, d.sku, d.lote, e.codigo, u.ubicacion, 0, d.dif::int);
        v_pos := v_pos + 1;
      elsif d.dif < 0 then
        perform public.wms_kardex(e.bodega, 'AJUSTE_INV_GENERAL_NEGATIVO', null::text, d.sku, d.lote, u.ubicacion, e.codigo, 0, (-d.dif)::int);
        v_neg := v_neg + 1;
      end if;
    end loop;
    -- la ubicación queda exactamente como se contó
    delete from bodega_inventario_ubicacion where bodega = e.bodega and upper(btrim(codigo_ubicacion)) = u.ubicacion;
    for cl in select * from wms_invgen_conteos where tarea_id = u.tarea_final order by id loop
      perform public.wms_sumar_en_ubicacion(e.bodega, u.ubicacion, cl.sku, cl.lote, cl.lpn, public.wms_fecha_cl(cl.vencimiento),
                                            cl.cajas, cl.unidades);
    end loop;
    update bodega_inventario_ubicacion i
       set fecha_vencimiento = coalesce(i.fecha_vencimiento, public.wms_fecha_desde_texto(i.fecha_vencimiento_cl)),
           usuario = v_usr, fecha_auditoria = now()::text
     where i.bodega = e.bodega and upper(btrim(i.codigo_ubicacion)) = u.ubicacion;
  end loop;

  update wms_invgen_eventos set estado = 'AJUSTADO', ajustado_en = now(), ajustado_por = v_usr where id = p_evento;
  return jsonb_build_object('ubicaciones_ajustadas', v_ubic, 'movimientos_positivos', v_pos, 'movimientos_negativos', v_neg);
end $$;

create or replace function public.wms_invgen_cerrar(p_evento bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_usr text := public.wms_contexto(p_usuario, 'PC');
begin
  update wms_invgen_eventos set estado = 'CERRADO', cerrado_por = v_usr, cerrado_en = now()
   where id = p_evento and estado = 'AJUSTADO';
  if not found then raise exception 'WMS: primero aplique los ajustes del WMS'; end if;
  return jsonb_build_object('id', p_evento, 'estado', 'CERRADO');
end $$;

grant execute on function
  public.wms_invgen_tipo(text), public.wms_invgen_pasillo(text), public.wms_invgen_cnt(bigint), public.wms_invgen_lote(text),
  public.wms_invgen_firma_sistema(bigint, text, text), public.wms_invgen_firma_tarea(bigint),
  public.wms_invgen_mis_tareas(text, text), public.wms_invgen_lpn_info(bigint, text, text), public.wms_invgen_lotes_sku(bigint, text, text),
  public.wms_invgen_registrar(bigint, jsonb, boolean, text)
  to anon, authenticated, service_role;
-- Funciones de administración: solo el PC (service_role)
revoke execute on function
  public.wms_invgen_crear(text, text, text), public.wms_invgen_eventos_lista(text), public.wms_invgen_anular(bigint, text),
  public.wms_invgen_foto_wms(bigint, text), public.wms_invgen_cargar_foto_ns(bigint, jsonb, text[], text),
  public.wms_invgen_asignar(bigint, text, text, text, text), public.wms_invgen_asignar_tarea(bigint, text, text),
  public.wms_invgen_tablero(bigint), public.wms_invgen_detalle_ubicacion(bigint, text), public.wms_invgen_conciliacion(bigint),
  public.wms_invgen_aplicar_ajustes(bigint, text), public.wms_invgen_cerrar(bigint, text)
  from public, anon, authenticated;
grant execute on function
  public.wms_invgen_crear(text, text, text), public.wms_invgen_eventos_lista(text), public.wms_invgen_anular(bigint, text),
  public.wms_invgen_foto_wms(bigint, text), public.wms_invgen_cargar_foto_ns(bigint, jsonb, text[], text),
  public.wms_invgen_asignar(bigint, text, text, text, text), public.wms_invgen_asignar_tarea(bigint, text, text),
  public.wms_invgen_tablero(bigint), public.wms_invgen_detalle_ubicacion(bigint, text), public.wms_invgen_conciliacion(bigint),
  public.wms_invgen_aplicar_ajustes(bigint, text), public.wms_invgen_cerrar(bigint, text)
  to service_role;

-- ---------------------------------------------------------------- módulos y perfiles
do $$
begin
  if to_regclass('public.wms_modulos_app') is not null then
    insert into public.wms_modulos_app (codigo, plataforma, nombre, descripcion, orden, indice_app, reemplaza, activo) values
      ('APP_INVENTARIO_GENERAL', 'RF', 'Inventario general', 'Conteo total por pasillo asignado (app 2026.11.30.5)', 170, 16, '{}', true),
      ('PC_INVENTARIO_GENERAL', 'PC', 'Inventario general', 'Fotos WMS/NetSuite, asignación, tablero en vivo y ajustes', 55, null, '{}', true)
    on conflict (codigo) do update set indice_app = excluded.indice_app, descripcion = excluded.descripcion, nombre = excluded.nombre;
  end if;
  if to_regclass('public.wms_perfiles_usuario') is not null then
    update public.wms_perfiles_usuario set modulos_rf = array_append(modulos_rf, 'APP_INVENTARIO_GENERAL')
     where codigo in ('ADMINISTRADOR', 'JEFE_OPERACIONES', 'SUPERVISOR', 'INVENTARIO', 'OPERADOR_ALMACENAMIENTO')
       and not ('APP_INVENTARIO_GENERAL' = any(modulos_rf));
    update public.wms_perfiles_usuario set modulos_pc = array_append(modulos_pc, 'PC_INVENTARIO_GENERAL')
     where codigo in ('ADMINISTRADOR', 'JEFE_OPERACIONES', 'SUPERVISOR', 'INVENTARIO')
       and not ('PC_INVENTARIO_GENERAL' = any(modulos_pc));
  end if;
end $$;

commit;
-- FIN 75
