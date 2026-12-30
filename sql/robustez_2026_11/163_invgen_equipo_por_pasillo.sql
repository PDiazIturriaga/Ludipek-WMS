-- =====================================================================
-- LUDIPEK WMS · 163 INVENTARIO GENERAL: VARIAS PERSONAS EN UN MISMO PASILLO (30-12-2026)   (requiere 75 y 125)
--
-- Hasta ahora cada pasillo (y tipo: altura / picking / otras) tenía un solo contador. Ahora el PC puede sumar
-- un EQUIPO al pasillo (por ejemplo 3 personas en ESTANTE-GIWI):
--   · Todos los del equipo ven en el celular las ubicaciones pendientes del pasillo.
--   · Al abrir una ubicación, el celular la TOMA (wms_invgen_tomar): queda a nombre de esa persona y los demás
--     la ven "en uso por …". Si quien la tomó no la guarda en 20 minutos, otro la puede tomar.
--   · Los reconteos siguen siendo personales (los asigna el supervisor), como hoy.
-- El contador principal de cada pasillo sigue igual (wms_invgen_asignaciones); el equipo es adicional.
-- Qué cambia: tabla nueva wms_invgen_equipo, columna tomada_en en wms_invgen_tareas, funciones nuevas
-- wms_invgen_equipo_fijar / wms_invgen_equipo_lista / wms_invgen_tomar, y wms_invgen_mis_tareas muestra
-- también las del equipo (mismo resultado de antes + 'compartida' y 'en_uso_por').
-- No toca conteos, stock ni kardex. Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

create table if not exists public.wms_invgen_equipo (
  evento_id    bigint not null references public.wms_invgen_eventos(id) on delete cascade,
  pasillo      text not null,
  tipo         text not null,
  usuario      text not null,
  asignado_por text,
  asignado_en  timestamptz not null default now(),
  primary key (evento_id, pasillo, tipo, usuario)
);
alter table public.wms_invgen_equipo enable row level security;
revoke all on public.wms_invgen_equipo from anon, authenticated;
grant select, insert, update, delete on public.wms_invgen_equipo to service_role;

alter table public.wms_invgen_tareas add column if not exists tomada_en timestamptz;

-- ¿El usuario puede contar las ubicaciones de ese pasillo? (principal o del equipo)
create or replace function public.wms_invgen_en_equipo(p_evento bigint, p_pasillo text, p_tipo text, p_usuario text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from wms_invgen_equipo q
                  where q.evento_id = p_evento and q.pasillo = p_pasillo and q.tipo = p_tipo
                    and upper(q.usuario) = upper(btrim(coalesce(p_usuario, ''))))
      or exists (select 1 from wms_invgen_asignaciones a
                  where a.evento_id = p_evento and a.pasillo = p_pasillo and a.tipo = p_tipo
                    and upper(a.usuario) = upper(btrim(coalesce(p_usuario, ''))));
$$;

-- PC: fijar el equipo de un pasillo (lista completa; vacía = sin equipo)
create or replace function public.wms_invgen_equipo_fijar(p_evento bigint, p_pasillo text, p_tipo text, p_usuarios text[],
                                                          p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.wms_contexto(p_usuario, 'PC');
  v_pas text := upper(btrim(coalesce(p_pasillo, '')));
  v_tipo text := upper(btrim(coalesce(p_tipo, '')));
  v_lista text[];
begin
  if not exists (select 1 from wms_invgen_eventos where id = p_evento and estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: el inventario no está en preparación ni en conteo';
  end if;
  select coalesce(array_agg(distinct u), '{}') into v_lista
    from (select upper(btrim(x)) u from unnest(coalesce(p_usuarios, '{}')) x where btrim(coalesce(x, '')) <> '') q;
  delete from wms_invgen_equipo
   where evento_id = p_evento and pasillo = v_pas and tipo = v_tipo and not (upper(usuario) = any (v_lista));
  insert into wms_invgen_equipo (evento_id, pasillo, tipo, usuario, asignado_por)
  select p_evento, v_pas, v_tipo, u, v_usr from unnest(v_lista) u
  on conflict (evento_id, pasillo, tipo, usuario) do nothing;
  return jsonb_build_object('pasillo', v_pas, 'tipo', v_tipo, 'equipo', to_jsonb(v_lista));
end $$;

-- PC: equipos de un inventario
create or replace function public.wms_invgen_equipo_lista(p_evento bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('pasillo', pasillo, 'tipo', tipo, 'usuarios', usuarios) order by pasillo, tipo), '[]'::jsonb)
    from (select pasillo, tipo, jsonb_agg(usuario order by usuario) usuarios
            from wms_invgen_equipo where evento_id = p_evento group by pasillo, tipo) q;
$$;

-- Celular: tomar una ubicación al abrirla. Si es de otro del equipo y nadie la está contando, pasa a ser suya.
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

-- Mis tareas: las mías (como siempre) + las pendientes de los pasillos con equipo donde estoy (principal o equipo)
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
                  'en_uso_por', case when upper(coalesce(t.asignado_a, '')) <> upper(coalesce(v_usr, ''))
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

revoke all on function public.wms_invgen_equipo_fijar(bigint, text, text, text[], text), public.wms_invgen_equipo_lista(bigint)
  from public, anon, authenticated;
grant execute on function public.wms_invgen_equipo_fijar(bigint, text, text, text[], text), public.wms_invgen_equipo_lista(bigint)
  to service_role;
grant execute on function public.wms_invgen_tomar(bigint, text), public.wms_invgen_en_equipo(bigint, text, text, text)
  to anon, authenticated, service_role;
grant execute on function public.wms_invgen_mis_tareas(text, text) to anon, authenticated, service_role;

notify pgrst, 'reload schema';
commit;

-- Verificación (solo lectura): todo true
select json_build_object(
  'tabla_equipo', to_regclass('public.wms_invgen_equipo') is not null,
  'columna_tomada_en', exists (select 1 from information_schema.columns
                                where table_schema = 'public' and table_name = 'wms_invgen_tareas' and column_name = 'tomada_en'),
  'tomar', to_regprocedure('public.wms_invgen_tomar(bigint, text)') is not null,
  'fijar_equipo', to_regprocedure('public.wms_invgen_equipo_fijar(bigint, text, text, text[], text)') is not null,
  'mis_tareas_con_equipo', position('wms_invgen_equipo' in pg_get_functiondef('public.wms_invgen_mis_tareas(text, text)'::regprocedure)) > 0
) as resultado_163;
-- FIN 163
