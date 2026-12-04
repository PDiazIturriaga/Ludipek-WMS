-- =====================================================================
-- LUDIPEK WMS · 89 RECORDAR LA SESIÓN DEL PC Y CERRARLA POR INACTIVIDAD
--
-- Problema: el WMS del PC guarda la sesión en la memoria del servidor. Cada despliegue (git push), reinicio,
-- recarga de la página o pestaña suspendida por Chrome devolvía a la pantalla de inicio de sesión aunque la
-- persona estuviera trabajando.
-- Solución:
--   · Al entrar, el PC crea un "token de sesión" y lo guarda en el navegador (en la base solo queda su hash).
--   · Si la página se reconecta (reinicio, recarga), el PC retoma la sesión con ese token, sin contraseña,
--     siempre que: no esté cerrada, no hayan pasado las horas de la sesión (sesion_horas_pc, 14 por defecto)
--     y haya habido actividad en los últimos minutos de inactividad (pc_minutos_inactividad, 15 por defecto).
--   · El PC avisa actividad (latido) mientras la persona trabaja; a los 15 minutos sin uso cierra la sesión.
--   · "Cerrar sesión", el cierre por inactividad y la sesión vencida invalidan el token.
-- Funciona con el PC en modo SESION (llave pública: re-vincula la sesión de Supabase) y con llave maestra.
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

create extension if not exists pgcrypto;

create table if not exists public.wms_pc_recordar (
  id            bigserial primary key,
  token_hash    text not null unique,
  usuario_id    bigint not null,
  usuario       text not null,
  bodega        text,
  equipo        text,
  creada_en     timestamptz not null default now(),
  ultimo_uso    timestamptz not null default now(),
  expira_en     timestamptz not null,
  cerrada_en    timestamptz,
  motivo_cierre text
);
create index if not exists ix_pc_recordar_usuario on public.wms_pc_recordar (usuario, cerrada_en);
alter table public.wms_pc_recordar enable row level security;
revoke all on public.wms_pc_recordar from public, anon, authenticated;
grant select, insert, update, delete on public.wms_pc_recordar to service_role;

do $$
begin
  if to_regclass('public.wms_config') is not null then
    insert into public.wms_config (clave, valor, descripcion)
    values ('pc_minutos_inactividad', '15', 'Minutos sin uso tras los que el PC cierra la sesión (y deja de poder retomarla).')
    on conflict (clave) do nothing;
  end if;
exception when others then
  raise notice 'wms_config sin la columna esperada (%): se usan 15 minutos por defecto', sqlerrm;
end $$;

create or replace function public.wms_pc_minutos_inactividad()
returns integer language plpgsql stable security definer set search_path = public as $$
declare v int;
begin
  begin
    select nullif(valor, '')::int into v from wms_config where clave = 'pc_minutos_inactividad';
  exception when others then v := null;
  end;
  return greatest(coalesce(v, 15), 1);
end $$;

create or replace function public.wms_pc_hash(p_token text)
returns text language sql immutable set search_path = public, extensions as $$
  select encode(digest(coalesce(p_token, ''), 'sha256'), 'hex');
$$;

-- Crea el token al entrar. Modo SESION: el usuario sale de la sesión de PC verificada (no de lo que se envíe).
-- Llave maestra: confía en p_usuario (el PC ya validó la contraseña con wms_login).
create or replace function public.wms_pc_recordar_crear(p_usuario text, p_bodega text default null, p_equipo text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_rol text := public.wms_rol_peticion();
  v_uid bigint; v_usr text; v_token text; v_horas int;
begin
  if v_rol in ('anon', 'authenticated') then
    select s.usuario_id, s.usuario into v_uid, v_usr from wms_sesiones s
     where s.auth_uid = auth.uid() and s.tipo = 'PC' and s.cerrada_en is null
     order by s.creada_en desc limit 1;
    if v_uid is null then raise exception 'WMS: SESION_PC_REQUERIDA: inicie sesión en el PC'; end if;
  else
    select id, upper(btrim(usuario)) into v_uid, v_usr from wms_usuarios
     where upper(btrim(usuario)) = upper(btrim(coalesce(p_usuario, ''))) and coalesce(activo, false) limit 1;
    if v_uid is null then raise exception 'WMS: usuario % no existe o está inactivo', p_usuario; end if;
  end if;
  begin
    select nullif(valor, '')::int into v_horas from wms_config where clave = 'sesion_horas_pc';
  exception when others then v_horas := null;
  end;
  v_token := encode(gen_random_bytes(32), 'hex');
  insert into wms_pc_recordar (token_hash, usuario_id, usuario, bodega, equipo, expira_en)
  values (public.wms_pc_hash(v_token), v_uid, v_usr, nullif(btrim(coalesce(p_bodega, '')), ''),
          left(nullif(btrim(coalesce(p_equipo, '')), ''), 80), now() + make_interval(hours => coalesce(v_horas, 14)));
  delete from wms_pc_recordar where creada_en < now() - interval '7 days';
  return jsonb_build_object('token', v_token, 'minutos_inactividad', public.wms_pc_minutos_inactividad());
end $$;

-- Retoma la sesión con el token. Devuelve los datos del usuario como wms_login (+ bodega elegida) o {error}.
create or replace function public.wms_pc_recordar_usar(p_token text, p_equipo text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  r wms_pc_recordar; u wms_usuarios; v_res jsonb; v_rol text; v_auth uuid;
  v_min int := public.wms_pc_minutos_inactividad();
begin
  select * into r from wms_pc_recordar where token_hash = public.wms_pc_hash(p_token) and cerrada_en is null;
  if r.id is null then return jsonb_build_object('error', 'NO_VALIDA'); end if;
  if r.expira_en < now() then
    update wms_pc_recordar set cerrada_en = now(), motivo_cierre = 'VENCIDA' where id = r.id;
    return jsonb_build_object('error', 'VENCIDA');
  end if;
  if r.ultimo_uso < now() - make_interval(mins => v_min) then
    update wms_pc_recordar set cerrada_en = now(), motivo_cierre = 'INACTIVIDAD' where id = r.id;
    return jsonb_build_object('error', 'INACTIVIDAD');
  end if;
  select * into u from wms_usuarios where id = r.usuario_id;
  if u.id is null or not coalesce(u.activo, false) then
    update wms_pc_recordar set cerrada_en = now(), motivo_cierre = 'USUARIO_INACTIVO' where id = r.id;
    return jsonb_build_object('error', 'USUARIO_INACTIVO');
  end if;
  v_res := jsonb_build_object('id', u.id, 'usuario', u.usuario, 'nombre_completo', u.nombre_completo, 'rol', u.rol,
                              'bodega', u.bodega, 'activo', u.activo, 'modulos_pc', to_jsonb(u.modulos_pc),
                              'modulos_rf', to_jsonb(u.modulos_rf), 'pasillo_asignado', u.pasillo_asignado);
  v_rol := public.wms_rol_peticion();
  if v_rol in ('anon', 'authenticated') then
    -- PC con llave pública: la nueva conexión (otro usuario anónimo de Supabase) queda como sesión de PC
    v_auth := auth.uid();
    if v_auth is null then
      raise exception 'WMS: SIN_SESION_SUPABASE: active "Allow anonymous sign-ins" en Supabase';
    end if;
    insert into wms_sesiones (auth_uid, usuario_id, usuario, nombre, rol, bodega, dispositivo, tipo, creada_en, ultimo_uso, cerrada_en)
    values (v_auth, u.id, upper(btrim(u.usuario)), u.nombre_completo, u.rol, u.bodega,
            left(coalesce(nullif(btrim(coalesce(p_equipo, '')), ''), r.equipo), 80), 'PC', r.creada_en, now(), null)
    on conflict (auth_uid) do update
      set usuario_id = excluded.usuario_id, usuario = excluded.usuario, nombre = excluded.nombre, rol = excluded.rol,
          bodega = excluded.bodega, dispositivo = excluded.dispositivo, tipo = 'PC',
          creada_en = excluded.creada_en, ultimo_uso = now(), cerrada_en = null;
  end if;
  update wms_pc_recordar set ultimo_uso = now() where id = r.id;
  return v_res || jsonb_build_object('sesion_verificada', true, 'tipo', 'PC', 'recordada', true,
                                     'bodega_elegida', r.bodega, 'minutos_inactividad', v_min);
end $$;

-- Actividad de la persona (el PC lo llama cada pocos minutos mientras trabaja). También guarda la bodega activa.
create or replace function public.wms_pc_recordar_latido(p_token text, p_bodega text default null)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare v_min int := public.wms_pc_minutos_inactividad();
begin
  -- un token que ya pasó el tiempo de inactividad no revive: queda cerrado
  update wms_pc_recordar set cerrada_en = now(), motivo_cierre = 'INACTIVIDAD'
   where token_hash = public.wms_pc_hash(p_token) and cerrada_en is null and ultimo_uso < now() - make_interval(mins => v_min);
  update wms_pc_recordar set ultimo_uso = now(), bodega = coalesce(nullif(btrim(coalesce(p_bodega, '')), ''), bodega)
   where token_hash = public.wms_pc_hash(p_token) and cerrada_en is null and expira_en > now();
  return found;
end $$;

create or replace function public.wms_pc_recordar_cerrar(p_token text, p_motivo text default 'CERRAR_SESION')
returns boolean language plpgsql security definer set search_path = public, extensions as $$
begin
  update wms_pc_recordar set cerrada_en = now(), motivo_cierre = left(upper(coalesce(p_motivo, 'CERRAR_SESION')), 30)
   where token_hash = public.wms_pc_hash(p_token) and cerrada_en is null;
  return found;
end $$;

revoke execute on function public.wms_pc_minutos_inactividad(), public.wms_pc_hash(text),
  public.wms_pc_recordar_crear(text, text, text), public.wms_pc_recordar_usar(text, text),
  public.wms_pc_recordar_latido(text, text), public.wms_pc_recordar_cerrar(text, text) from public;
grant execute on function public.wms_pc_minutos_inactividad() to anon, authenticated, service_role;
grant execute on function public.wms_pc_recordar_crear(text, text, text) to authenticated, service_role;      -- solo PC
grant execute on function public.wms_pc_recordar_usar(text, text), public.wms_pc_recordar_latido(text, text),
  public.wms_pc_recordar_cerrar(text, text) to anon, authenticated, service_role;                       -- protegidas por el token

-- El portero (wms_pre_request) deja pasar wms_pc_recordar_usar sin sesión, igual que el inicio de sesión.
-- Se edita la versión vigente (24 o 36) en vez de reescribirla.
do $$
declare v_def text; v_nuevo text;
begin
  if to_regprocedure('public.wms_pre_request()') is null then return; end if;
  v_def := pg_get_functiondef('public.wms_pre_request()'::regprocedure);
  if position('wms_pc_recordar_usar' in v_def) > 0 then return; end if;
  v_nuevo := replace(v_def, '''wms_version_minima'',', '''wms_version_minima'', ''wms_pc_recordar_usar'',');      -- versión 36
  v_nuevo := replace(v_nuevo, 'wms_version_minima)$', 'wms_version_minima|wms_pc_recordar_usar)$');           -- versión 24
  if v_nuevo = v_def then
    raise notice 'No se reconoció la lista del portero: revise wms_pre_request a mano.';
  else
    execute v_nuevo;
  end if;
end $$;

commit;
notify pgrst, 'reload config';
-- FIN 89
