-- =====================================================================
-- LUDIPEK WMS · 174 INVENTARIO GENERAL: VARIAS PERSONAS EN LA MISMA UBICACIÓN (zonas grandes)   (requiere 163)
-- ---------------------------------------------------------------------
-- En Estantería (ESTANTE-GIWI), Farmacia, Arena Bodega E (BE), Arena Marketing (MK) y Merma (ME) hay pocas
-- ubicaciones muy grandes: con la regla de 163 (al abrir una ubicación queda tomada) no se podía sumar gente.
-- En esos pasillos, ronda 1:
--   · La ubicación NO se toma: todo el equipo (principal + equipo) la puede contar a la vez.
--   · Cada persona guarda SU PARTE (wms_invgen_parte_guardar): no cierra la ubicación y la puede corregir.
--   · Cualquiera del equipo la CIERRA (wms_invgen_parte_cerrar): el WMS suma las partes de todos y registra el
--     conteo con la misma función de siempre (wms_invgen_registrar), así que el resultado, la comparación y los
--     reconteos funcionan igual que antes. Las partes quedan guardadas (quién contó qué).
-- Reconteos (ronda 2+) y los demás pasillos: sin cambios.
-- Cambia wms_invgen_tomar y wms_invgen_mis_tareas (mismo resultado de antes + 'zona_compartida' y 'partes').
-- No toca stock ni kardex. Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

-- Pasillos donde varias personas cuentan la misma ubicación
create or replace function public.wms_invgen_pasillo_compartido(p_pasillo text)
returns boolean language sql immutable as $$
  select upper(btrim(coalesce(p_pasillo, ''))) in ('ESTANTE-GIWI', 'FARMACIA', 'BE', 'MK', 'ME');
$$;

create table if not exists public.wms_invgen_partes (
  tarea_id    bigint not null references public.wms_invgen_tareas(id) on delete cascade,
  usuario     text not null,
  lineas      jsonb not null default '[]'::jsonb,
  unidades    integer not null default 0,
  guardado_en timestamptz not null default now(),
  primary key (tarea_id, usuario)
);
alter table public.wms_invgen_partes enable row level security;
revoke all on public.wms_invgen_partes from anon, authenticated;
grant select, insert, update, delete on public.wms_invgen_partes to service_role;

-- Partes de una tarea (para el celular)
create or replace function public.wms_invgen_partes_json(p_tarea bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('usuario', usuario, 'unidades', unidades,
                  'lineas_n', jsonb_array_length(lineas), 'lineas', lineas, 'guardado_en', guardado_en) order by guardado_en), '[]'::jsonb)
    from wms_invgen_partes where tarea_id = p_tarea;
$$;

-- Celular: tomar una ubicación al abrirla (163). En pasillos compartidos (ronda 1) no se toma: solo se valida el equipo.
create or replace function public.wms_invgen_tomar(p_tarea bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := upper(public.wms_contexto(p_usuario, 'wms_invgen_tomar'));
  t record;
begin
  select * into t from wms_invgen_tareas where id = p_tarea for update;
  if not found then raise exception 'WMS: la tarea % no existe', p_tarea; end if;
  if t.estado <> 'PENDIENTE' then
    raise exception 'WMS: % ya fue contada por %', t.ubicacion, coalesce(t.contado_por, 'otro usuario');
  end if;
  if t.ronda = 1 and public.wms_invgen_pasillo_compartido(t.pasillo) then
    if upper(coalesce(t.asignado_a, '')) <> v_usr and not public.wms_invgen_en_equipo(t.evento_id, t.pasillo, t.tipo, v_usr) then
      raise exception 'WMS: % no está en el equipo del pasillo % (pida que lo agreguen en el PC)', v_usr, t.pasillo;
    end if;
    return jsonb_build_object('id', t.id, 'ubicacion', t.ubicacion, 'asignado_a', t.asignado_a, 'zona_compartida', true);
  end if;
  if upper(coalesce(t.asignado_a, '')) <> v_usr then
    if t.ronda > 1 then
      raise exception 'WMS: el reconteo de % es de %', t.ubicacion, coalesce(t.asignado_a, 'quien asigne el supervisor');
    end if;
    if not exists (select 1 from wms_invgen_equipo q where q.evento_id = t.evento_id and q.pasillo = t.pasillo and q.tipo = t.tipo)
       or not public.wms_invgen_en_equipo(t.evento_id, t.pasillo, t.tipo, v_usr) then
      raise exception 'WMS: % no está en el equipo del pasillo % (pida que lo agreguen en el PC)', v_usr, t.pasillo;
    end if;
    if t.asignado_a is not null and t.tomada_en is not null and t.tomada_en > now() - interval '20 minutes' then
      raise exception 'WMS: % la está contando %. Elija otra ubicación.', t.ubicacion, t.asignado_a;
    end if;
  end if;
  update wms_invgen_tareas set asignado_a = v_usr, tomada_en = now() where id = t.id;
  return jsonb_build_object('id', t.id, 'ubicacion', t.ubicacion, 'asignado_a', v_usr);
end $$;

-- Valida que la tarea admite partes y que el usuario es del equipo; devuelve la tarea bloqueada
create or replace function public.wms_invgen_parte_validar(p_tarea bigint, p_usr text)
returns wms_invgen_tareas language plpgsql security definer set search_path = public as $$
declare t wms_invgen_tareas;
begin
  select * into t from wms_invgen_tareas where id = p_tarea for update;
  if not found then raise exception 'WMS: conteo % no existe', p_tarea; end if;
  if t.estado <> 'PENDIENTE' then
    raise exception 'WMS: % (%) ya fue contado por %', public.wms_invgen_cnt(t.id), t.ubicacion, coalesce(t.contado_por, 'otro usuario');
  end if;
  if not exists (select 1 from wms_invgen_eventos where id = t.evento_id and estado = 'CONTEO') then
    raise exception 'WMS: el inventario general no está en conteo';
  end if;
  if t.ronda <> 1 or not public.wms_invgen_pasillo_compartido(t.pasillo) then
    raise exception 'WMS: % no se cuenta por partes (solo Estantería, Farmacia, BE, MK y Merma, primer conteo)', t.ubicacion;
  end if;
  if upper(coalesce(t.asignado_a, '')) <> upper(p_usr) and not public.wms_invgen_en_equipo(t.evento_id, t.pasillo, t.tipo, p_usr)
     and not public.wms_es_admin(p_usr) then
    raise exception 'WMS: % no está en el equipo del pasillo % (pida que lo agreguen en el PC)', p_usr, t.pasillo;
  end if;
  return t;
end $$;

-- Guarda (reemplaza) la parte del usuario. p_lineas: las mismas líneas que wms_invgen_registrar (lpn, sku, lote,
-- vencimiento, cajas, sueltas, motivo; puede traer más campos del celular). Lista vacía = no contó nada.
create or replace function public.wms_invgen_parte_guardar(p_tarea bigint, p_lineas jsonb, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := upper(public.wms_contexto(p_usuario, 'RF'));
  t wms_invgen_tareas;
  v_un int := 0; r jsonb; v_sku text; v_mult int;
begin
  t := public.wms_invgen_parte_validar(p_tarea, v_usr);
  if jsonb_typeof(coalesce(p_lineas, '[]'::jsonb)) <> 'array' then raise exception 'WMS: líneas inválidas'; end if;
  for r in select * from jsonb_array_elements(coalesce(p_lineas, '[]'::jsonb)) loop
    v_sku := public.wms_normalizar_sku(r->>'sku');
    if v_sku = '' then raise exception 'WMS: falta el SKU en una línea'; end if;
    select c.mult_caja into v_mult from public.wms_maestra_caja(array[v_sku]) c limit 1;
    v_un := v_un + greatest(coalesce((r->>'cajas')::int, 0), 0) * greatest(coalesce(v_mult, 1), 1)
                 + greatest(coalesce((r->>'sueltas')::int, 0), 0);
  end loop;
  insert into wms_invgen_partes (tarea_id, usuario, lineas, unidades, guardado_en)
  values (p_tarea, v_usr, coalesce(p_lineas, '[]'::jsonb), v_un, now())
  on conflict (tarea_id, usuario) do update set lineas = excluded.lineas, unidades = excluded.unidades, guardado_en = now();
  return jsonb_build_object('conteo', public.wms_invgen_cnt(p_tarea), 'ubicacion', t.ubicacion, 'unidades', v_un,
                            'partes', public.wms_invgen_partes_json(p_tarea));
end $$;

-- Cierra la ubicación sumando las partes de todos. Si p_lineas viene (no null), primero guarda la parte del que cierra.
create or replace function public.wms_invgen_parte_cerrar(p_tarea bigint, p_lineas jsonb default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := upper(public.wms_contexto(p_usuario, 'RF'));
  t wms_invgen_tareas;
  v_lineas jsonb;
  v_res jsonb;
begin
  t := public.wms_invgen_parte_validar(p_tarea, v_usr);
  if p_lineas is not null then
    perform public.wms_invgen_parte_guardar(p_tarea, p_lineas, v_usr);
  end if;
  select coalesce(jsonb_agg(l order by p.guardado_en), '[]'::jsonb) into v_lineas
    from wms_invgen_partes p, jsonb_array_elements(p.lineas) l where p.tarea_id = p_tarea;
  -- quien cierra queda como contador de la tarea; el detalle por persona queda en wms_invgen_partes
  update wms_invgen_tareas set asignado_a = v_usr where id = p_tarea;
  v_res := public.wms_invgen_registrar(p_tarea, v_lineas, jsonb_array_length(v_lineas) = 0, v_usr);
  return v_res || jsonb_build_object('partes', (select jsonb_agg(jsonb_build_object('usuario', usuario, 'unidades', unidades)
                                                            order by guardado_en) from wms_invgen_partes where tarea_id = p_tarea));
end $$;

-- Mis tareas (163) + 'zona_compartida' y 'partes'. En zonas compartidas nadie aparece "en uso".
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
                  'contado_en', t.contado_en,
                  'compartida', upper(coalesce(t.asignado_a, '')) <> upper(coalesce(v_usr, '')),
                  'zona_compartida', t.ronda = 1 and public.wms_invgen_pasillo_compartido(t.pasillo),
                  'partes', case when t.ronda = 1 and public.wms_invgen_pasillo_compartido(t.pasillo) and t.estado = 'PENDIENTE'
                                 then public.wms_invgen_partes_json(t.id) end,
                  'en_uso_por', case when upper(coalesce(t.asignado_a, '')) <> upper(coalesce(v_usr, ''))
                                      and not (t.ronda = 1 and public.wms_invgen_pasillo_compartido(t.pasillo))
                                      and t.tomada_en > now() - interval '20 minutes' then t.asignado_a end)
                order by (t.estado <> 'PENDIENTE'), t.ronda desc, u.orden)
                from wms_invgen_tareas t join wms_invgen_ubicaciones u on u.evento_id = t.evento_id and u.ubicacion = t.ubicacion
               where t.evento_id = e.id and t.estado <> 'ANULADA'
                 and (upper(coalesce(t.asignado_a, '')) = v_usr or upper(coalesce(t.contado_por, '')) = v_usr
                      or (t.estado = 'PENDIENTE' and t.ronda = 1
                          and exists (select 1 from wms_invgen_equipo q
                                       where q.evento_id = t.evento_id and q.pasillo = t.pasillo and q.tipo = t.tipo)
                          and public.wms_invgen_en_equipo(t.evento_id, t.pasillo, t.tipo, v_usr)))), '[]'::jsonb));
end $$;

grant execute on function public.wms_invgen_pasillo_compartido(text), public.wms_invgen_partes_json(bigint),
  public.wms_invgen_tomar(bigint, text), public.wms_invgen_parte_guardar(bigint, jsonb, text),
  public.wms_invgen_parte_cerrar(bigint, jsonb, text), public.wms_invgen_mis_tareas(text, text)
  to anon, authenticated, service_role;
revoke all on function public.wms_invgen_parte_validar(bigint, text) from public, anon, authenticated;
grant execute on function public.wms_invgen_parte_validar(bigint, text) to service_role;

notify pgrst, 'reload schema';
commit;

-- verificación: pasillos compartidos del inventario en conteo
select json_build_object(
  'inventario', (select codigo from public.wms_invgen_eventos where estado = 'CONTEO' order by id desc limit 1),
  'ubicaciones_compartidas', (select json_agg(json_build_object('pasillo', t.pasillo, 'ubicacion', t.ubicacion, 'estado', t.estado)
                                              order by t.pasillo, t.ubicacion)
                                from public.wms_invgen_tareas t
                               where t.ronda = 1 and public.wms_invgen_pasillo_compartido(t.pasillo)
                                 and t.evento_id = (select id from public.wms_invgen_eventos where estado = 'CONTEO' order by id desc limit 1))
) as resultado_174;
-- FIN 174
