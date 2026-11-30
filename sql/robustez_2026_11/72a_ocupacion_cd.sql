-- =====================================================================
-- LUDIPEK WMS · 72a OCUPACIÓN DEL CD (medición semanal ubicación por ubicación)  (requiere 15)
-- Reemplaza la planilla "Ocupación de CD" del jefe de operaciones:
--   · Racks: cada ubicación del WMS (A-01-02, C-12-03...) con su % de uso y familia/marca.
--   · Piso de rebalse: zonas PIA0, PIA1, PIA2, PIA3, PIA4, PIA E, CD2, MKT y PASILLO, con pallets por marca.
-- Resultados iguales a la planilla: Total CD, Pallets CD, % Uso CD, Uso libre, Racks (ubicaciones
-- ocupadas / total), Piso (pallets / capacidad), Pallets pasillo y uso por marca.
-- 72a = tablas, catálogos y funciones · 72b = histórico 2026 cargado desde la planilla.
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

-- ---------- catálogos ----------
create table if not exists public.wms_ocupacion_marcas (
  nombre  text primary key,
  grupo   text not null default 'RESTO',      -- columnas de la planilla: INABA, AMERICA LITTER, GIGWI, PREMIER, RESTO
  orden   integer not null default 100,
  activo  boolean not null default true
);
insert into public.wms_ocupacion_marcas (nombre, grupo, orden) values
  ('Inaba', 'INABA', 10), ('GiGwi', 'GIGWI', 20), ('PremierPet', 'PREMIER', 30), ('America Litter', 'AMERICA LITTER', 40),
  ('Feral', 'RESTO', 50), ('TwoBrothers', 'RESTO', 60), ('NaturaNourish', 'RESTO', 70), ('ZeroPelo', 'RESTO', 80),
  ('Trixie', 'RESTO', 90), ('Litter Genie', 'RESTO', 100), ('VetPlus', 'RESTO', 110), ('Refill', 'RESTO', 120),
  ('Arena', 'RESTO', 130), ('MKT', 'RESTO', 140), ('NN', 'RESTO', 150), ('Otro', 'RESTO', 999)
on conflict (nombre) do nothing;

create table if not exists public.wms_ocupacion_zonas (
  bodega      text not null default 'Bodega Santiago',
  codigo      text not null,
  nombre      text,
  tipo        text not null default 'PISO' check (tipo in ('PISO', 'PASILLO')),
  capacidad   integer not null default 0,            -- pallets
  orden       integer not null default 100,
  activo      boolean not null default true,
  primary key (bodega, codigo)
);
insert into public.wms_ocupacion_zonas (bodega, codigo, nombre, tipo, capacidad, orden) values
  ('Bodega Santiago', 'PIA0', 'Piso PIA0', 'PISO', 0, 10),
  ('Bodega Santiago', 'PIA1', 'Piso PIA1', 'PISO', 32, 20),
  ('Bodega Santiago', 'PIA2', 'Piso PIA2', 'PISO', 24, 30),
  ('Bodega Santiago', 'PIA3', 'Piso PIA3', 'PISO', 20, 40),
  ('Bodega Santiago', 'PIA4', 'Piso PIA4', 'PISO', 16, 50),
  ('Bodega Santiago', 'PIA E', 'Bodega E (piso y altura)', 'PISO', 380, 60),
  ('Bodega Santiago', 'CD2', 'CD2', 'PISO', 296, 70),
  ('Bodega Santiago', 'MKT', 'Marketing', 'PISO', 0, 80),
  ('Bodega Santiago', 'PASILLO', 'Pasillos', 'PASILLO', 0, 90)
on conflict (bodega, codigo) do nothing;

-- ---------- mediciones ----------
create table if not exists public.wms_ocupacion_mediciones (
  id              bigserial primary key,
  bodega          text not null,
  fecha           date not null,
  anio            integer not null,
  semana          integer not null,                 -- igual a WEEKNUM() de Excel
  mes             text not null,
  estado          text not null default 'ABIERTA' check (estado in ('ABIERTA', 'CERRADA')),
  origen          text not null default 'WMS',      -- WMS | PLANILLA (histórico cargado)
  total_racks     integer, pallets_racks integer,
  total_piso      integer, pallets_piso integer, pallets_pasillo integer,
  marcas          jsonb not null default '{}'::jsonb,   -- {"Inaba":{"rack":n,"piso":n}, ...}
  creado_por      text, creado_en timestamptz not null default now(),
  cerrado_por     text, cerrado_en timestamptz
);
create unique index if not exists ux_ocupacion_semana on public.wms_ocupacion_mediciones (bodega, anio, semana);

create table if not exists public.wms_ocupacion_detalle (
  id            bigserial primary key,
  medicion_id   bigint not null references public.wms_ocupacion_mediciones(id) on delete cascade,
  tipo          text not null check (tipo in ('RACK', 'PISO')),
  ubicacion     text not null,
  familia       text not null default '',
  pct           numeric(5,2),          -- racks: 0 a 1
  pallets       integer,               -- piso: pallets de esa familia en la zona
  usuario       text,
  actualizado_en timestamptz not null default now(),
  unique (medicion_id, tipo, ubicacion, familia)
);
create index if not exists ix_ocupacion_detalle_med on public.wms_ocupacion_detalle (medicion_id);

alter table public.wms_ocupacion_marcas enable row level security;
alter table public.wms_ocupacion_zonas enable row level security;
alter table public.wms_ocupacion_mediciones enable row level security;
alter table public.wms_ocupacion_detalle enable row level security;
grant select, insert, update, delete on public.wms_ocupacion_marcas, public.wms_ocupacion_zonas,
  public.wms_ocupacion_mediciones, public.wms_ocupacion_detalle to service_role;
grant usage, select on sequence public.wms_ocupacion_mediciones_id_seq, public.wms_ocupacion_detalle_id_seq to service_role;

-- ---------- utilidades ----------
create or replace function public.wms_weeknum_excel(d date)
returns integer language sql immutable as $$
  -- WEEKNUM(fecha) de Excel (tipo 1): semanas de domingo a sábado; la semana 1 contiene el 1 de enero
  select ((extract(doy from d)::int - 1 + extract(dow from date_trunc('year', d))::int) / 7) + 1;
$$;

create or replace function public.wms_mes_es(d date)
returns text language sql immutable as $$
  select (array['Enero','Febrero','Marzo','Abril','Mayo','Junio','Julio','Agosto','Septiembre','Octubre','Noviembre','Diciembre'])
         [extract(month from d)::int];
$$;

create or replace function public.wms_ocupacion_es_rack(p text)
returns boolean language sql immutable as $$
  select upper(btrim(coalesce(p, ''))) ~ '^[A-Z]-[0-9]{2}-[0-9]{2}$';
$$;

-- Marca canónica (Inaba / INABA / inaba -> Inaba)
create or replace function public.wms_ocupacion_marca(p text)
returns text language sql stable as $$
  select coalesce((select m.nombre from public.wms_ocupacion_marcas m
                    where lower(replace(m.nombre, ' ', '')) = lower(replace(btrim(coalesce(p, '')), ' ', '')) limit 1),
                  nullif(btrim(coalesce(p, '')), ''));
$$;

-- ---------- abrir / leer ----------
-- Abre (o devuelve) la medición de la semana actual de la bodega.
create or replace function public.wms_ocupacion_abrir(p_bodega text, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_bod text := public.wms_bodega_valida(p_bodega);
  v_hoy date := (now() at time zone 'America/Santiago')::date;
  m record;
begin
  select * into m from wms_ocupacion_mediciones
   where bodega = v_bod and anio = extract(year from v_hoy)::int and semana = public.wms_weeknum_excel(v_hoy);
  if not found then
    insert into wms_ocupacion_mediciones (bodega, fecha, anio, semana, mes, creado_por)
    values (v_bod, v_hoy, extract(year from v_hoy)::int, public.wms_weeknum_excel(v_hoy), public.wms_mes_es(v_hoy),
            nullif(upper(btrim(coalesce(p_usuario, ''))), ''))
    returning * into m;
  end if;
  return jsonb_build_object('id', m.id, 'bodega', m.bodega, 'fecha', m.fecha, 'anio', m.anio, 'semana', m.semana,
                            'mes', m.mes, 'estado', m.estado,
                            'marcas', (select coalesce(jsonb_agg(nombre order by orden, nombre), '[]') from wms_ocupacion_marcas where activo));
end $$;

-- Lista para el celular y el PC: racks del WMS + zonas de piso, con lo registrado en la medición.
create or replace function public.wms_ocupacion_lista(p_medicion_id bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  with m as (select * from wms_ocupacion_mediciones where id = p_medicion_id),
  racks as (
    select upper(u.codigo_ubicacion) ubic
      from bodega_ubicaciones u, m
     where u.bodega = m.bodega and public.wms_ocupacion_es_rack(u.codigo_ubicacion)
       and coalesce(u.estado, '') not ilike 'bloque%' and coalesce(u.estado_ubicacion, '') not ilike 'bloque%'
  ),
  marca_wms as (   -- marca del stock que el WMS tiene en cada ubicación (para sugerirla)
    select upper(i.codigo_ubicacion) ubic,
           (array_agg(public.wms_ocupacion_marca(ms.marca) order by i.cantidad_unidades desc))[1] marca
      from bodega_inventario_ubicacion i
      join m on m.bodega = i.bodega
      left join maestra_sku ms on upper(ms.sku) = upper(i.sku)
     where i.cantidad_unidades > 0
     group by 1
  )
  select jsonb_build_object(
    'racks', coalesce((select jsonb_agg(jsonb_build_object(
                 'ubicacion', r.ubic, 'pasillo', split_part(r.ubic, '-', 1),
                 'pct', d.pct, 'familia', nullif(d.familia, ''), 'usuario', d.usuario,
                 'marca_wms', w.marca, 'con_stock', w.ubic is not null)
               order by r.ubic)
             from racks r
             left join wms_ocupacion_detalle d on d.medicion_id = p_medicion_id and d.tipo = 'RACK' and d.ubicacion = r.ubic
             left join marca_wms w on w.ubic = r.ubic), '[]'::jsonb),
    'zonas', coalesce((select jsonb_agg(jsonb_build_object(
                 'zona', z.codigo, 'nombre', z.nombre, 'tipo', z.tipo, 'capacidad', z.capacidad,
                 'lineas', coalesce((select jsonb_agg(jsonb_build_object('familia', d.familia, 'pallets', d.pallets) order by d.familia)
                                       from wms_ocupacion_detalle d
                                      where d.medicion_id = p_medicion_id and d.tipo = 'PISO' and d.ubicacion = z.codigo
                                        and coalesce(d.pallets, 0) > 0), '[]'::jsonb),
                 'revisada', exists (select 1 from wms_ocupacion_detalle d
                                      where d.medicion_id = p_medicion_id and d.tipo = 'PISO' and d.ubicacion = z.codigo))
               order by z.orden, z.codigo)
             from wms_ocupacion_zonas z, m where z.bodega = m.bodega and z.activo), '[]'::jsonb));
$$;

-- ---------- registrar ----------
create or replace function public.wms_ocupacion_registrar_rack(p_medicion_id bigint, p_ubicacion text, p_pct numeric,
                                                               p_familia text default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_pct numeric := round(least(greatest(coalesce(p_pct, 0), 0), 1), 2);
  v_fam text := case when coalesce(p_pct, 0) > 0 then public.wms_ocupacion_marca(p_familia) else '' end;
  v_ubic text := upper(btrim(coalesce(p_ubicacion, '')));
begin
  if not exists (select 1 from wms_ocupacion_mediciones where id = p_medicion_id and estado = 'ABIERTA') then
    raise exception 'WMS: la medición % no está abierta', p_medicion_id;
  end if;
  if v_pct > 0 and coalesce(v_fam, '') = '' then
    raise exception 'WMS: indique la familia o marca de la ubicación %', v_ubic;
  end if;
  delete from wms_ocupacion_detalle where medicion_id = p_medicion_id and tipo = 'RACK' and ubicacion = v_ubic;
  insert into wms_ocupacion_detalle (medicion_id, tipo, ubicacion, familia, pct, usuario)
  values (p_medicion_id, 'RACK', v_ubic, coalesce(v_fam, ''), v_pct, nullif(upper(btrim(coalesce(p_usuario, ''))), ''));
  return jsonb_build_object('ubicacion', v_ubic, 'pct', v_pct, 'familia', nullif(v_fam, ''));
end $$;

-- Piso: reemplaza las líneas de la zona. p_lineas = [{"familia":"Inaba","pallets":12}, ...]
create or replace function public.wms_ocupacion_registrar_piso(p_medicion_id bigint, p_zona text, p_lineas jsonb,
                                                               p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_zona text := upper(btrim(coalesce(p_zona, '')));
  v_tot int := 0;
  r jsonb;
begin
  if not exists (select 1 from wms_ocupacion_mediciones where id = p_medicion_id and estado = 'ABIERTA') then
    raise exception 'WMS: la medición % no está abierta', p_medicion_id;
  end if;
  delete from wms_ocupacion_detalle where medicion_id = p_medicion_id and tipo = 'PISO' and ubicacion = v_zona;
  for r in select * from jsonb_array_elements(coalesce(p_lineas, '[]'::jsonb)) loop
    if coalesce((r->>'pallets')::int, 0) > 0 then
      insert into wms_ocupacion_detalle (medicion_id, tipo, ubicacion, familia, pallets, usuario)
      values (p_medicion_id, 'PISO', v_zona, coalesce(public.wms_ocupacion_marca(r->>'familia'), 'Otro'),
              (r->>'pallets')::int, nullif(upper(btrim(coalesce(p_usuario, ''))), ''))
      on conflict (medicion_id, tipo, ubicacion, familia) do update set pallets = wms_ocupacion_detalle.pallets + excluded.pallets;
      v_tot := v_tot + (r->>'pallets')::int;
    end if;
  end loop;
  if v_tot = 0 then   -- zona revisada y vacía: queda registrada con 0
    insert into wms_ocupacion_detalle (medicion_id, tipo, ubicacion, familia, pallets, usuario)
    values (p_medicion_id, 'PISO', v_zona, '', 0, nullif(upper(btrim(coalesce(p_usuario, ''))), ''));
  end if;
  return jsonb_build_object('zona', v_zona, 'pallets', v_tot);
end $$;

-- ---------- resumen (mismos cálculos que la planilla) ----------
create or replace function public.wms_ocupacion_resumen(p_medicion_id bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  with m as (select * from wms_ocupacion_mediciones where id = p_medicion_id),
  vivo as (   -- medición abierta: se calcula con el detalle; cerrada o de la planilla: lo guardado
    select
      (select count(*) from bodega_ubicaciones u, m where u.bodega = m.bodega and public.wms_ocupacion_es_rack(u.codigo_ubicacion)
          and coalesce(u.estado, '') not ilike 'bloque%' and coalesce(u.estado_ubicacion, '') not ilike 'bloque%')::int total_racks,
      (select count(*) from wms_ocupacion_detalle d where d.medicion_id = p_medicion_id and d.tipo = 'RACK' and d.pct > 0)::int pallets_racks,
      (select coalesce(sum(z.capacidad), 0) from wms_ocupacion_zonas z, m where z.bodega = m.bodega and z.activo and z.tipo = 'PISO')::int total_piso,
      (select coalesce(sum(d.pallets), 0) from wms_ocupacion_detalle d join wms_ocupacion_zonas z
          on z.codigo = d.ubicacion and z.tipo = 'PISO' join m on m.bodega = z.bodega
        where d.medicion_id = p_medicion_id and d.tipo = 'PISO')::int pallets_piso,
      (select coalesce(sum(d.pallets), 0) from wms_ocupacion_detalle d join wms_ocupacion_zonas z
          on z.codigo = d.ubicacion and z.tipo = 'PASILLO' join m on m.bodega = z.bodega
        where d.medicion_id = p_medicion_id and d.tipo = 'PISO')::int pallets_pasillo,
      (select coalesce(jsonb_object_agg(fam, jsonb_build_object('rack', rk, 'piso', ps)), '{}'::jsonb) from (
          select d.familia fam,
                 count(*) filter (where d.tipo = 'RACK' and d.pct > 0)::int rk,
                 coalesce(sum(d.pallets) filter (where d.tipo = 'PISO' and d.ubicacion <> 'PASILLO'), 0)::int ps
            from wms_ocupacion_detalle d where d.medicion_id = p_medicion_id and d.familia <> ''
           group by 1) x) marcas,
      (select count(*) from wms_ocupacion_detalle d where d.medicion_id = p_medicion_id and d.tipo = 'RACK')::int racks_revisados
  ),
  base as (
    select m.*, case when m.estado = 'ABIERTA' then v.total_racks else coalesce(m.total_racks, v.total_racks) end tr,
           case when m.estado = 'ABIERTA' then v.pallets_racks else coalesce(m.pallets_racks, 0) end pr,
           case when m.estado = 'ABIERTA' then v.total_piso else coalesce(m.total_piso, v.total_piso) end tp,
           case when m.estado = 'ABIERTA' then v.pallets_piso else coalesce(m.pallets_piso, 0) end pp,
           case when m.estado = 'ABIERTA' then v.pallets_pasillo else coalesce(m.pallets_pasillo, 0) end pa,
           case when m.estado = 'ABIERTA' then v.marcas else m.marcas end mk,
           v.racks_revisados rr, v.total_racks tr_vivo
      from m, vivo v
  )
  select jsonb_build_object(
    'id', id, 'bodega', bodega, 'fecha', fecha, 'anio', anio, 'semana', semana, 'mes', mes, 'estado', estado, 'origen', origen,
    'total_racks', tr, 'pallets_racks', pr, 'total_piso', tp, 'pallets_piso', pp, 'pallets_pasillo', pa,
    'total_cd', tr + tp, 'pallets_cd', pr + pp,
    'pct_uso_cd', case when tr + tp > 0 then round((pr + pp)::numeric / (tr + tp), 4) end,
    'pct_uso_racks', case when tr > 0 then round(pr::numeric / tr, 4) end,
    'pct_uso_piso', case when tp > 0 then round(pp::numeric / tp, 4) end,
    'marcas', mk, 'racks_revisados', case when origen = 'WMS' then rr end, 'racks_total_wms', tr_vivo)
  from base;
$$;

create or replace function public.wms_ocupacion_cerrar(p_medicion_id bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r jsonb := public.wms_ocupacion_resumen(p_medicion_id);
begin
  update wms_ocupacion_mediciones
     set estado = 'CERRADA', total_racks = (r->>'total_racks')::int, pallets_racks = (r->>'pallets_racks')::int,
         total_piso = (r->>'total_piso')::int, pallets_piso = (r->>'pallets_piso')::int,
         pallets_pasillo = (r->>'pallets_pasillo')::int, marcas = coalesce(r->'marcas', '{}'::jsonb),
         cerrado_por = nullif(upper(btrim(coalesce(p_usuario, ''))), ''), cerrado_en = now()
   where id = p_medicion_id and estado = 'ABIERTA';
  if not found then raise exception 'WMS: la medición % no está abierta', p_medicion_id; end if;
  return public.wms_ocupacion_resumen(p_medicion_id);
end $$;

-- Reabrir una medición cerrada (corregir algo de la semana)
create or replace function public.wms_ocupacion_reabrir(p_medicion_id bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  update wms_ocupacion_mediciones set estado = 'ABIERTA', cerrado_por = null, cerrado_en = null
   where id = p_medicion_id and origen = 'WMS';
  if not found then raise exception 'WMS: solo se reabren mediciones hechas en el WMS'; end if;
  return public.wms_ocupacion_resumen(p_medicion_id);
end $$;

-- Historial (para el PC y el Excel): una fila por semana
create or replace function public.wms_ocupacion_historial(p_bodega text, p_anio integer default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(public.wms_ocupacion_resumen(m.id) order by m.anio, m.semana), '[]'::jsonb)
    from wms_ocupacion_mediciones m
   where m.bodega = public.wms_bodega_valida(p_bodega) and (p_anio is null or m.anio = p_anio);
$$;

-- Detalle de una medición (para el Excel: hoja Ubicaciones / Datos X semanas)
create or replace function public.wms_ocupacion_detalle_medicion(p_medicion_id bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('tipo', tipo, 'ubicacion', ubicacion, 'familia', nullif(familia, ''),
                                               'pct', pct, 'pallets', pallets) order by tipo, ubicacion, familia), '[]'::jsonb)
    from wms_ocupacion_detalle where medicion_id = p_medicion_id;
$$;

grant execute on function public.wms_weeknum_excel(date), public.wms_mes_es(date), public.wms_ocupacion_es_rack(text),
  public.wms_ocupacion_marca(text), public.wms_ocupacion_abrir(text, text), public.wms_ocupacion_lista(bigint),
  public.wms_ocupacion_registrar_rack(bigint, text, numeric, text, text),
  public.wms_ocupacion_registrar_piso(bigint, text, jsonb, text), public.wms_ocupacion_resumen(bigint),
  public.wms_ocupacion_cerrar(bigint, text), public.wms_ocupacion_reabrir(bigint, text),
  public.wms_ocupacion_historial(text, integer), public.wms_ocupacion_detalle_medicion(bigint)
  to anon, authenticated, service_role;

-- Módulo nuevo del celular (aparece en Admin › Usuarios)
do $$
begin
  if to_regclass('public.wms_modulos_app') is not null then
    insert into public.wms_modulos_app (codigo, plataforma, nombre, descripcion, orden, indice_app, reemplaza, activo)
    values ('APP_OCUPACION', 'RF', 'Ocupación de bodega', 'Medición semanal del % de uso de racks y piso (app 2026.11.30.2)',
            160, 15, '{RF_INVENTARIO}', true)
    on conflict (codigo) do update set indice_app = excluded.indice_app, reemplaza = excluded.reemplaza,
                                       descripcion = excluded.descripcion;
  end if;
  if to_regclass('public.wms_perfiles_usuario') is not null then
    update public.wms_perfiles_usuario set modulos_rf = array_append(modulos_rf, 'APP_OCUPACION')
     where codigo in ('ADMINISTRADOR', 'JEFE_OPERACIONES', 'SUPERVISOR', 'INVENTARIO')
       and not ('APP_OCUPACION' = any(modulos_rf));
  end if;
end $$;

commit;

-- Revisión
select codigo, nombre, tipo, capacidad from public.wms_ocupacion_zonas order by orden;
select public.wms_weeknum_excel(current_date) as semana_actual;

-- FIN 72a
