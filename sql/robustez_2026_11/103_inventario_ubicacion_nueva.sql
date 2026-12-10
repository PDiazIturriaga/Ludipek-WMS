-- =====================================================================
-- LUDIPEK WMS · 103 INVENTARIO: CONTAR UNA UBICACIÓN QUE NO ESTÁ REGISTRADA  (requiere 75, 94, 96 y 83)
--
-- Hasta ahora el conteo solo podía hacerse en las ubicaciones que existían al "Fotografiar WMS" (Santiago)
-- o al "Generar tareas" (Concepción / Perú). Si en la bodega aparecía mercadería en un lugar que no está en
-- el sistema (un rincón, un pasillo de piso, una zona nueva), no había cómo contarla.
--
-- A) Inventario general (Santiago y cualquier bodega del WMS):
--    wms_invgen_agregar_ubicacion(bodega, ubicación, tipo, asignado, usuario)
--      · Desde el celular: el contador escanea/escribe la ubicación; si no está en el inventario, la agrega y
--        queda asignada a él. Desde el PC: el supervisor la agrega y elige a quién (o sin asignar).
--      · Si la ubicación no existe en la maestra de ubicaciones, se crea (zona especial, habilitada) para que
--        el ajuste del WMS pueda dejar el stock ahí.
--      · El WMS no tenía nada en ella: si se cuenta algo, va a reconteo por OTRO usuario (misma regla de
--        siempre) y, si se confirma, el ajuste lo carga. Si se cuenta VACÍA, queda OK.
--      · Si ya está en el inventario: si está pendiente y sin asignar, se asigna a quien la pide; si es de
--        otro usuario, avisa de quién es.
--    wms_invgen_ubicaciones_agregadas(evento): lista para el PC (quién, cuándo, estado).
-- B) Inventario por sede (Concepción cc_* y Perú pe_*), misma idea:
--    {cc,pe}_agregar_ubicacion(ubicación, tipo, asignado, usuario) y {cc,pe}_ubicaciones_agregadas(inv).
--
-- No cambia ninguna función existente. Se puede ejecutar más de una vez.
-- =====================================================================
begin;

-- ---------------------------------------------------------------- A) inventario general
alter table public.wms_invgen_ubicaciones add column if not exists agregada_por text;
alter table public.wms_invgen_ubicaciones add column if not exists agregada_en timestamptz;
alter table public.wms_invgen_ubicaciones add column if not exists creada_en_maestra boolean not null default false;

-- Código de ubicación escrito a mano: mayúsculas, sin espacios dobles, espacios → guion, sin guiones al final
create or replace function public.wms_inv_codigo_ubicacion(p text)
returns text language sql immutable as $$
  select regexp_replace(regexp_replace(regexp_replace(upper(btrim(coalesce(p, ''))), '\s+', '-', 'g'), '-{2,}', '-', 'g'), '^-+|-+$', '', 'g');
$$;

create or replace function public.wms_invgen_agregar_ubicacion(p_bodega text, p_ubicacion text, p_tipo text default null,
                                                              p_asignado text default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.wms_contexto(p_usuario, 'INVENTARIO');
  v_bod text := public.wms_bodega_valida(p_bodega);
  v_cod text := public.wms_inv_codigo_ubicacion(p_ubicacion);
  v_tipo text := upper(btrim(coalesce(p_tipo, '')));
  -- p_asignado null = quien la agrega (celular); '' = sin asignar (PC)
  v_asig text := case when p_asignado is null then v_usr else nullif(upper(btrim(p_asignado)), '') end;
  e record; u record; t record;
  v_nueva boolean := false;
  v_id bigint;
begin
  select * into e from wms_invgen_eventos where bodega = v_bod and estado = 'CONTEO' order by id desc limit 1 for update;
  if not found then raise exception 'WMS: no hay un inventario general en conteo en %', v_bod; end if;
  if v_cod !~ '^[A-Z0-9][A-Z0-9._/-]{1,29}$' then
    raise exception 'WMS: "%" no sirve como ubicación. Use letras, números y guiones (2 a 30), por ejemplo ZONA-ARENA-1 o A-45-01.',
      coalesce(p_ubicacion, '');
  end if;
  if v_cod ~ '^(LPN|SSCC)' or v_cod ~ '^[0-9]{12,}$' then
    raise exception 'WMS: % parece una etiqueta de pallet o de producto, no una ubicación.', v_cod;
  end if;
  if exists (select 1 from maestra_sku m where upper(m.sku) = v_cod or btrim(m.codigo_barras) = v_cod) then
    raise exception 'WMS: % es un producto de la maestra, no una ubicación.', v_cod;
  end if;

  -- ¿Ya está en este inventario?
  select * into u from wms_invgen_ubicaciones where evento_id = e.id and ubicacion = v_cod;
  if found then
    select * into t from wms_invgen_tareas where evento_id = e.id and ubicacion = v_cod and estado = 'PENDIENTE'
     order by ronda desc limit 1 for update;
    if found and t.asignado_a is null and t.ronda = 1 and v_asig is not null then
      update wms_invgen_tareas set asignado_a = v_asig where id = t.id;
      t.asignado_a := v_asig;
    elsif found and upper(coalesce(t.asignado_a, '')) <> coalesce(v_asig, '') and p_asignado is null then
      raise exception 'WMS: % ya está en el inventario y la cuenta %.', v_cod, coalesce(t.asignado_a, 'otro usuario');
    elsif not found then
      raise exception 'WMS: % ya fue contada en este inventario (%). Si hay que contarla de nuevo, pida un reconteo en el PC.',
        v_cod, u.estado;
    end if;
    return jsonb_build_object('id', t.id, 'conteo', public.wms_invgen_cnt(t.id), 'ubicacion', t.ubicacion, 'tipo', t.tipo,
      'pasillo', t.pasillo, 'ronda', t.ronda, 'estado', t.estado, 'resultado', t.resultado, 'contado_en', t.contado_en,
      'asignado_a', t.asignado_a, 'agregada', false, 'creada_en_maestra', false);
  end if;

  if v_tipo not in ('ALTURA', 'PICKING', 'OTRAS') then v_tipo := public.wms_invgen_tipo(v_cod); end if;

  -- En la maestra de ubicaciones (si no está). Si existe pero bloqueada, se cuenta igual y no se toca.
  if not exists (select 1 from bodega_ubicaciones where bodega = v_bod and upper(btrim(codigo_ubicacion)) = v_cod) then
    insert into bodega_ubicaciones (codigo_ubicacion, zona, pasillo, rack, nivel, posicion, tipo_almacenamiento,
                                    tipo_ubicacion, estado, estado_ubicacion, bodega)
    values (v_cod, left(public.wms_invgen_pasillo(v_cod), 50),
            case when v_cod ~ '^[A-Z]{1,2}-[0-9]{2}-[0-9]{2}$' then split_part(v_cod, '-', 1) end,
            case when v_cod ~ '^[A-Z]{1,2}-[0-9]{2}-[0-9]{2}$' then split_part(v_cod, '-', 2) end,
            case when v_cod ~ '^[A-Z]{1,2}-[0-9]{2}-[0-9]{2}$' then split_part(v_cod, '-', 3) end,
            null,
            case when v_tipo = 'PICKING' then 'ESTANTERIA' else 'PALLET' end,
            case when v_cod ~ '^[A-Z]{1,2}-[0-9]{2}-[0-9]{2}$' then null else 'ZONA_ESPECIAL' end,
            'Habilitada', 'DISPONIBLE', v_bod)
    on conflict (bodega, codigo_ubicacion) do nothing;
    v_nueva := true;
  end if;

  insert into wms_invgen_ubicaciones (evento_id, ubicacion, tipo, pasillo, orden, agregada_por, agregada_en, creada_en_maestra)
  values (e.id, v_cod, v_tipo, public.wms_invgen_pasillo(v_cod),
          coalesce((select max(orden) from wms_invgen_ubicaciones where evento_id = e.id), 0) + 1, v_usr, now(), v_nueva);
  insert into wms_invgen_tareas (evento_id, ubicacion, tipo, pasillo, ronda, asignado_a)
  values (e.id, v_cod, v_tipo, public.wms_invgen_pasillo(v_cod), 1, v_asig)
  returning * into t;

  return jsonb_build_object('id', t.id, 'conteo', public.wms_invgen_cnt(t.id), 'ubicacion', t.ubicacion, 'tipo', t.tipo,
    'pasillo', t.pasillo, 'ronda', t.ronda, 'estado', t.estado, 'resultado', t.resultado, 'contado_en', t.contado_en,
    'asignado_a', t.asignado_a, 'agregada', true, 'creada_en_maestra', v_nueva);
end $$;

create or replace function public.wms_invgen_ubicaciones_agregadas(p_evento bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'ubicacion', u.ubicacion, 'tipo', u.tipo, 'estado', u.estado, 'agregada_por', u.agregada_por,
           'agregada_en', u.agregada_en, 'creada_en_maestra', u.creada_en_maestra,
           'asignado_a', (select t.asignado_a from wms_invgen_tareas t where t.evento_id = u.evento_id and t.ubicacion = u.ubicacion
                           and t.estado <> 'ANULADA' order by t.ronda desc limit 1),
           'fisico_un', (select coalesce(sum(c.unidades), 0) from wms_invgen_conteos c where c.tarea_id = u.tarea_final))
         order by u.agregada_en desc), '[]'::jsonb)
    from wms_invgen_ubicaciones u
   where u.evento_id = p_evento and u.agregada_en is not null;
$$;

grant execute on function public.wms_inv_codigo_ubicacion(text) to anon, authenticated, service_role;
grant execute on function public.wms_invgen_agregar_ubicacion(text, text, text, text, text) to anon, authenticated, service_role;
revoke execute on function public.wms_invgen_ubicaciones_agregadas(bigint) from public, anon, authenticated;
grant execute on function public.wms_invgen_ubicaciones_agregadas(bigint) to service_role;

-- ---------------------------------------------------------------- B) inventario por sede (Concepción y Perú)
do $do$
declare
  s record;
  v_tpl text := $TPL$
alter table {S}.inv_ubicaciones add column if not exists agregada_por text;
alter table {S}.inv_ubicaciones add column if not exists agregada_en timestamptz;

create or replace function public.{P}_agregar_ubicacion(p_ubicacion text, p_tipo text default null,
                                                       p_asignado text default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.{P}_usuario(p_usuario);
  v_cod text := public.wms_inv_codigo_ubicacion(p_ubicacion);
  v_tipo text := upper(btrim(coalesce(p_tipo, '')));
  v_asig text := case when p_asignado is null then v_usr else nullif(upper(btrim(p_asignado)), '') end;
  e {S}.inventarios; u record; t {S}.tareas;
  v_pas text;
begin
  select * into e from {S}.inventarios where estado = 'CONTEO' order by id desc limit 1 for update;
  if not found then raise exception 'WMS: no hay un inventario de {N} en conteo'; end if;
  if v_cod !~ '^[A-Z0-9][A-Z0-9._/-]{1,29}$' then
    raise exception 'WMS: "%" no sirve como ubicación. Use letras, números y guiones (2 a 30), por ejemplo PISO-3 o A-45-01.',
      coalesce(p_ubicacion, '');
  end if;
  if v_cod ~ '^(LPN|SSCC)' or v_cod ~ '^[0-9]{12,}$' then
    raise exception 'WMS: % parece una etiqueta de pallet o de producto, no una ubicación.', v_cod;
  end if;
  if exists (select 1 from {S}.maestra m where m.sku = v_cod or m.codigo_barras = v_cod) then
    raise exception 'WMS: % es un producto, no una ubicación.', v_cod;
  end if;

  select * into u from {S}.inv_ubicaciones where inventario_id = e.id and ubicacion = v_cod;
  if found then
    select * into t from {S}.tareas where inventario_id = e.id and ubicacion = v_cod and estado = 'PENDIENTE'
     order by ronda desc limit 1 for update;
    if found and t.asignado_a is null and t.ronda = 1 and v_asig is not null then
      update {S}.tareas set asignado_a = v_asig where id = t.id;
      t.asignado_a := v_asig;
    elsif found and upper(coalesce(t.asignado_a, '')) <> coalesce(v_asig, '') and p_asignado is null then
      raise exception 'WMS: % ya está en el inventario y la cuenta %.', v_cod, coalesce(t.asignado_a, 'otro usuario');
    elsif not found then
      raise exception 'WMS: % ya fue contada en este inventario. Si hay que contarla de nuevo, pida un reconteo en el PC.', v_cod;
    end if;
    return jsonb_build_object('id', t.id, 'conteo', public.{P}_cnt(t.id), 'ubicacion', t.ubicacion, 'tipo', t.tipo,
      'pasillo', t.pasillo, 'ronda', t.ronda, 'motivo', t.motivo, 'estado', t.estado, 'resultado', t.resultado,
      'contado_en', t.contado_en, 'asignado_a', t.asignado_a, 'agregada', false);
  end if;

  if v_tipo = 'OTRAS' then v_tipo := 'PISO'; end if;
  if v_tipo not in ('ALTURA', 'PICKING', 'PISO') then
    v_tipo := case when v_cod ~ '^[A-Z]{1,2}-[0-9]{2}-01$' then 'PICKING'
                   when v_cod ~ '^[A-Z]{1,2}-[0-9]{2}-[0-9]{2}$' then 'ALTURA' else 'PISO' end;
  end if;
  v_pas := coalesce(nullif(split_part(v_cod, '-', 1), ''), v_cod);

  insert into {S}.ubicaciones (codigo, pasillo, tipo, nivel, orden, creado_por)
  values (v_cod, v_pas, v_tipo, case when v_cod ~ '-[0-9]{2}$' then right(v_cod, 2)::int end,
          coalesce((select max(orden) from {S}.ubicaciones), 0) + 1, v_usr)
  on conflict (codigo) do update set activo = true;

  insert into {S}.inv_ubicaciones (inventario_id, ubicacion, tipo, pasillo, orden, agregada_por, agregada_en)
  values (e.id, v_cod, v_tipo, v_pas, coalesce((select max(orden) from {S}.inv_ubicaciones where inventario_id = e.id), 0) + 1,
          v_usr, now());
  insert into {S}.tareas (inventario_id, ubicacion, tipo, pasillo, ronda, motivo, asignado_a)
  values (e.id, v_cod, v_tipo, v_pas, 1, 'UBICACIÓN NUEVA', v_asig)
  returning * into t;

  return jsonb_build_object('id', t.id, 'conteo', public.{P}_cnt(t.id), 'ubicacion', t.ubicacion, 'tipo', t.tipo,
    'pasillo', t.pasillo, 'ronda', t.ronda, 'motivo', t.motivo, 'estado', t.estado, 'resultado', t.resultado,
    'contado_en', t.contado_en, 'asignado_a', t.asignado_a, 'agregada', true);
end $$;

create or replace function public.{P}_ubicaciones_agregadas(p_inv bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'ubicacion', u.ubicacion, 'tipo', u.tipo, 'estado', u.estado, 'agregada_por', u.agregada_por,
           'agregada_en', u.agregada_en,
           'asignado_a', (select t.asignado_a from {S}.tareas t where t.inventario_id = u.inventario_id and t.ubicacion = u.ubicacion
                           and t.estado <> 'ANULADA' order by t.ronda desc limit 1),
           'fisico_un', (select coalesce(sum(c.unidades), 0) from {S}.conteos c where c.tarea_id = u.tarea_final))
         order by u.agregada_en desc), '[]'::jsonb)
    from {S}.inv_ubicaciones u
   where u.inventario_id = p_inv and u.agregada_en is not null;
$$;

grant execute on function public.{P}_agregar_ubicacion(text, text, text, text) to anon, authenticated, service_role;
revoke execute on function public.{P}_ubicaciones_agregadas(bigint) from public, anon, authenticated;
grant execute on function public.{P}_ubicaciones_agregadas(bigint) to service_role;
$TPL$;
begin
  for s in select * from (values ('peru', 'pe', 'Perú'), ('ccp', 'cc', 'Concepción')) v(esq, pre, nom) loop
    if to_regnamespace(s.esq) is not null then
      execute replace(replace(replace(v_tpl, '{S}', s.esq), '{P}', s.pre), '{N}', s.nom);
    end if;
  end loop;
end $do$;

commit;
-- FIN 103
