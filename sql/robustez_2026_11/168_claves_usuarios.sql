-- =====================================================================
-- 168 · CLAVES DE USUARIOS: CAMBIO OBLIGATORIO, "OLVIDÉ MI CLAVE" Y RESETEO
-- ---------------------------------------------------------------------
-- 1. wms_usuarios.debe_cambiar_clave: toda clave puesta por un administrador
--    (usuario nuevo, clave genérica o reseteo) queda como TEMPORAL. Al entrar
--    con ella, el celular y el PC obligan a poner una clave propia.
-- 2. wms_cambiar_mi_clave: el usuario cambia su clave (pide la actual).
--    Regla: 6 o más caracteres, números, letras o ambos; no puede ser igual a
--    la actual ni al usuario, ni 111111 / 123456 / 654321.
-- 3. wms_solicitar_reseteo_clave: "¿Olvidó su clave?" en el login. La solicitud
--    llega al portal del PC. No revela si el usuario existe.
-- 4. wms_resetear_clave (solo PC): admin o supervisor (de su bodega) genera una
--    clave temporal de 6 dígitos, cierra las sesiones abiertas del usuario y
--    resuelve sus solicitudes. La clave temporal NO se guarda en ningún lado
--    (solo cifrada); se muestra una vez en el PC para dictarla.
-- 5. wms_claves_panel (solo PC): solicitudes, usuarios e historial.
-- 6. wms_claves_log: historial de quién reseteó/cambió qué y cuándo.
-- 7. wms_login devuelve debe_cambiar_clave; el portero deja pasar la
--    solicitud de reseteo sin sesión (está en la pantalla de login).
--
-- NO obliga todavía a los usuarios actuales: eso es el script 168b.
-- Ejecutar completo, sin seleccionar texto. Todo o nada.
-- =====================================================================
begin;

-- ------------------------------------------------------------------ 1. columnas y tablas
alter table public.wms_usuarios add column if not exists debe_cambiar_clave boolean not null default false;
alter table public.wms_usuarios add column if not exists clave_cambiada_en timestamptz;

create table if not exists public.wms_solicitudes_clave (
  id           bigserial primary key,
  usuario      text not null,
  bodega       text,
  origen       text,
  estado       text not null default 'PENDIENTE',     -- PENDIENTE | RESUELTA | DESCARTADA
  creada_en    timestamptz not null default now(),
  resuelta_por text,
  resuelta_en  timestamptz
);
create index if not exists idx_solicitudes_clave_pend on public.wms_solicitudes_clave (estado, creada_en);

create table if not exists public.wms_claves_log (
  id      bigserial primary key,
  usuario text not null,
  accion  text not null,          -- RESETEO | CAMBIO_PROPIO | SOLICITUD | SOLICITUD_DESCARTADA
  por     text,
  origen  text,
  en      timestamptz not null default now()
);
create index if not exists idx_claves_log_en on public.wms_claves_log (en desc);

-- Solo las funciones escriben y leen (sin políticas para anon/authenticated)
alter table public.wms_solicitudes_clave enable row level security;
alter table public.wms_claves_log enable row level security;
revoke all on public.wms_solicitudes_clave, public.wms_claves_log from anon, authenticated;

-- ------------------------------------------------------------------ 2. trigger: clave puesta por otro = temporal
create or replace function public.wms_trg_clave_temporal()
returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' or new.password is distinct from old.password then
    -- wms_cambiar_mi_clave marca wms.cambio_propio = 1; cualquier otra escritura (PC, reseteo) deja la clave temporal
    new.debe_cambiar_clave := coalesce(current_setting('wms.cambio_propio', true), '') <> '1';
    if not new.debe_cambiar_clave then
      new.clave_cambiada_en := now();
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_clave_temporal on public.wms_usuarios;
create trigger trg_clave_temporal
  before insert or update of password on public.wms_usuarios
  for each row execute function public.wms_trg_clave_temporal();

-- ------------------------------------------------------------------ 3. reglas de una clave nueva
create or replace function public.wms_clave_problema(p_usuario text, p_clave text)
returns text language sql immutable as $$
  select case
    when length(coalesce(p_clave, '')) < 6 then 'La clave debe tener al menos 6 caracteres.'
    when length(p_clave) > 30 then 'La clave puede tener como máximo 30 caracteres.'
    when p_clave !~ '^[A-Za-z0-9ñÑ]+$' then 'Use solo números y letras (sin espacios ni símbolos).'
    when p_clave ~ '^(.)\1+$' then 'La clave no puede ser el mismo carácter repetido.'
    when position(p_clave in '01234567890') > 0 or position(p_clave in '09876543210') > 0
      then 'La clave no puede ser una secuencia como 123456.'
    when upper(p_clave) = upper(btrim(coalesce(p_usuario, ''))) then 'La clave no puede ser igual a su usuario.'
    else null end;
$$;

-- ------------------------------------------------------------------ 4. cambiar mi clave (celular y PC)
create or replace function public.wms_cambiar_mi_clave(p_usuario text, p_actual text, p_nueva text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_login jsonb;
  v_nueva text := btrim(coalesce(p_nueva, ''));
  v_problema text;
  v_id bigint;
begin
  v_login := public.wms_login(p_usuario, p_actual);          -- valida la clave actual (con su pausa ante error)
  if v_login is null then
    return jsonb_build_object('ok', false, 'mensaje', 'La clave actual no es correcta.');
  end if;
  if v_login ? 'error' then
    return jsonb_build_object('ok', false, 'mensaje', 'Usuario inactivo. Contacte a su supervisor.');
  end if;
  v_problema := public.wms_clave_problema(v_login ->> 'usuario', v_nueva);
  if v_problema is not null then
    return jsonb_build_object('ok', false, 'mensaje', v_problema);
  end if;
  if v_nueva = btrim(coalesce(p_actual, '')) then
    return jsonb_build_object('ok', false, 'mensaje', 'La clave nueva debe ser distinta de la actual.');
  end if;
  v_id := (v_login ->> 'id')::bigint;
  perform set_config('wms.cambio_propio', '1', true);
  update wms_usuarios set password = v_nueva, updated_at = now() where id = v_id;
  perform set_config('wms.cambio_propio', '0', true);
  insert into wms_claves_log (usuario, accion, por, origen)
  values (upper(btrim(v_login ->> 'usuario')), 'CAMBIO_PROPIO', upper(btrim(v_login ->> 'usuario')), null);
  return jsonb_build_object('ok', true, 'mensaje', 'Clave actualizada.');
end $$;

-- ------------------------------------------------------------------ 5. "¿Olvidó su clave?" (sin sesión)
create or replace function public.wms_solicitar_reseteo_clave(p_usuario text, p_origen text default null, p_bodega text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := upper(btrim(coalesce(p_usuario, '')));
  u record;
  v_msg text := 'Solicitud enviada. Su supervisor verá el aviso en el PC y le dará una clave temporal.';
begin
  perform pg_sleep(0.5);                                        -- frena el abuso
  if v_usr = '' then
    return jsonb_build_object('ok', false, 'mensaje', 'Escriba su usuario.');
  end if;
  -- tope general: si alguien intenta llenar la bandeja, se ignora en silencio
  if (select count(*) from wms_solicitudes_clave where creada_en > now() - interval '1 hour') >= 40 then
    return jsonb_build_object('ok', true, 'mensaje', v_msg);
  end if;
  select * into u from wms_usuarios where upper(btrim(usuario)) = v_usr and coalesce(activo, false) limit 1;
  if found and not exists (select 1 from wms_solicitudes_clave where upper(usuario) = v_usr and estado = 'PENDIENTE') then
    insert into wms_solicitudes_clave (usuario, bodega, origen)
    values (v_usr, coalesce(u.bodega, p_bodega), left(nullif(btrim(coalesce(p_origen, '')), ''), 60));
    insert into wms_claves_log (usuario, accion, por, origen) values (v_usr, 'SOLICITUD', v_usr, left(p_origen, 60));
  end if;
  return jsonb_build_object('ok', true, 'mensaje', v_msg);    -- mismo mensaje exista o no el usuario
end $$;

-- ------------------------------------------------------------------ 6. permisos para resetear
create or replace function public.wms_puede_resetear(p_por text, p_objetivo text)
returns boolean language sql stable security definer set search_path = public as $$
  with a as (
    select upper(coalesce(rol, '')) || ' ' || upper(coalesce(to_jsonb(u) ->> 'perfil', '')) as rol, bodega
      from wms_usuarios u where upper(btrim(usuario)) = upper(btrim(coalesce(p_por, ''))) and coalesce(activo, false) limit 1),
  o as (select upper(coalesce(rol, '')) as rol, bodega from wms_usuarios
         where upper(btrim(usuario)) = upper(btrim(coalesce(p_objetivo, ''))) limit 1)
  select coalesce((
    select case
      when a.rol like '%ADMIN%' then true
      when (a.rol like '%SUPERVISOR%' or a.rol like '%JEFE%') and o.rol not like '%ADMIN%'
           and (o.bodega is not distinct from a.bodega or upper(coalesce(a.bodega, '')) ~ '(AMBAS|TODAS)') then true
      else false end
    from a, o), false);
$$;

-- ------------------------------------------------------------------ 7. resetear (solo PC)
create or replace function public.wms_resetear_clave(p_usuario text, p_por text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_usr text := upper(btrim(coalesce(p_usuario, '')));
  v_por text := upper(btrim(coalesce(p_por, '')));
  u record;
  v_tmp text;
  v_ses int := 0;
begin
  select * into u from wms_usuarios where upper(btrim(usuario)) = v_usr limit 1;
  if not found then raise exception 'WMS: el usuario % no existe', v_usr; end if;
  if v_usr = v_por then raise exception 'WMS: para su propia clave use "Cambiar mi clave"'; end if;
  if not public.wms_puede_resetear(v_por, v_usr) then
    raise exception 'WMS: % no puede resetear la clave de % (solo administradores, o supervisores de la misma bodega)', v_por, v_usr;
  end if;
  -- 6 dígitos al azar, sin repetir el mismo número ni secuencias
  loop
    v_tmp := lpad(((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 1000000)::text, 6, '0');
    exit when public.wms_clave_problema(v_usr, v_tmp) is null;
  end loop;
  perform set_config('wms.cambio_propio', '0', true);
  update wms_usuarios set password = v_tmp, updated_at = now() where id = u.id;    -- queda cifrada y temporal
  begin
    v_ses := public.wms_cerrar_sesiones_usuario(v_usr);
  exception when undefined_function then
    v_ses := 0;
  end;
  update wms_solicitudes_clave set estado = 'RESUELTA', resuelta_por = v_por, resuelta_en = now()
   where upper(usuario) = v_usr and estado = 'PENDIENTE';
  insert into wms_claves_log (usuario, accion, por, origen) values (v_usr, 'RESETEO', v_por, 'PC');
  return jsonb_build_object('usuario', v_usr, 'nombre', u.nombre_completo, 'clave_temporal', v_tmp, 'sesiones_cerradas', v_ses);
end $$;

create or replace function public.wms_descartar_solicitud_clave(p_id bigint, p_por text)
returns void language plpgsql security definer set search_path = public as $$
declare s record;
begin
  select * into s from wms_solicitudes_clave where id = p_id and estado = 'PENDIENTE' for update;
  if not found then return; end if;
  if not public.wms_puede_resetear(p_por, s.usuario) then
    raise exception 'WMS: no puede descartar solicitudes de %', s.usuario;
  end if;
  update wms_solicitudes_clave set estado = 'DESCARTADA', resuelta_por = upper(btrim(p_por)), resuelta_en = now() where id = p_id;
  insert into wms_claves_log (usuario, accion, por, origen) values (s.usuario, 'SOLICITUD_DESCARTADA', upper(btrim(p_por)), 'PC');
end $$;

-- ------------------------------------------------------------------ 8. panel del PC
create or replace function public.wms_claves_panel(p_por text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'solicitudes', coalesce((select jsonb_agg(jsonb_build_object(
          'id', s.id, 'usuario', s.usuario, 'nombre', u.nombre_completo, 'bodega', s.bodega, 'origen', s.origen,
          'creada_en', s.creada_en) order by s.creada_en)
        from wms_solicitudes_clave s left join wms_usuarios u on upper(btrim(u.usuario)) = s.usuario
       where s.estado = 'PENDIENTE' and public.wms_puede_resetear(p_por, s.usuario)), '[]'::jsonb),
    'usuarios', coalesce((select jsonb_agg(jsonb_build_object(
          'usuario', upper(btrim(u.usuario)), 'nombre', u.nombre_completo, 'rol', u.rol, 'bodega', u.bodega,
          'activo', coalesce(u.activo, false), 'debe_cambiar_clave', u.debe_cambiar_clave,
          'clave_cambiada_en', u.clave_cambiada_en,
          'puede', public.wms_puede_resetear(p_por, u.usuario)) order by upper(btrim(u.usuario)))
        from wms_usuarios u
       where public.wms_puede_resetear(p_por, u.usuario) or upper(btrim(u.usuario)) = upper(btrim(coalesce(p_por, '')))), '[]'::jsonb),
    'historial', coalesce((select jsonb_agg(x order by x->>'en' desc) from (
        select jsonb_build_object('usuario', l.usuario, 'accion', l.accion, 'por', l.por, 'origen', l.origen, 'en', l.en) x
          from wms_claves_log l
         where public.wms_puede_resetear(p_por, l.usuario) or l.usuario = upper(btrim(coalesce(p_por, '')))
         order by l.en desc limit 80) h), '[]'::jsonb));
$$;

-- ------------------------------------------------------------------ 9. permisos de ejecución
revoke all on function public.wms_clave_problema(text, text) from public;
grant execute on function public.wms_clave_problema(text, text) to anon, authenticated, service_role;
revoke all on function public.wms_cambiar_mi_clave(text, text, text) from public;
grant execute on function public.wms_cambiar_mi_clave(text, text, text) to anon, authenticated, service_role;
revoke all on function public.wms_solicitar_reseteo_clave(text, text, text) from public;
grant execute on function public.wms_solicitar_reseteo_clave(text, text, text) to anon, authenticated, service_role;
revoke all on function public.wms_puede_resetear(text, text) from public, anon, authenticated;
grant execute on function public.wms_puede_resetear(text, text) to service_role;
revoke all on function public.wms_resetear_clave(text, text) from public, anon, authenticated;
grant execute on function public.wms_resetear_clave(text, text) to service_role;
revoke all on function public.wms_descartar_solicitud_clave(bigint, text) from public, anon, authenticated;
grant execute on function public.wms_descartar_solicitud_clave(bigint, text) to service_role;
revoke all on function public.wms_claves_panel(text) from public, anon, authenticated;
grant execute on function public.wms_claves_panel(text) to service_role;

-- ------------------------------------------------------------------ 10. wms_login devuelve debe_cambiar_clave; portero
do $do$
declare
  v_def text;
  v_pat text;
  v_n int;
begin
  v_def := replace(pg_get_functiondef('public.wms_login(text, text)'::regprocedure), E'\r', '');
  if position('debe_cambiar_clave' in v_def) = 0 then
    v_pat := '''pasillo_asignado''\s*,\s*u\.pasillo_asignado\s*\)';
    select count(*) into v_n from regexp_matches(v_def, v_pat, 'g');
    if v_n <> 1 then
      raise exception '168: no se encontró el retorno de wms_login (% veces). No se cambió nada. Texto: %',
        v_n, left(regexp_replace(v_def, '\s+', ' ', 'g'), 900);
    end if;
    execute regexp_replace(v_def, '(' || v_pat || ')',
      '\1 || jsonb_build_object(''debe_cambiar_clave'', coalesce(u.debe_cambiar_clave, false))');
  end if;

  -- El portero (si está en modo OBLIGATORIO) deja pasar la solicitud de reseteo desde el login
  if to_regprocedure('public.wms_pre_request()') is not null then
    v_def := replace(pg_get_functiondef('public.wms_pre_request()'::regprocedure), E'\r', '');
    if position('wms_solicitar_reseteo_clave' in v_def) = 0 then
      select count(*) into v_n from regexp_matches(v_def, 'wms_version_minima\)', 'g');
      if v_n = 1 then
        execute replace(v_def, 'wms_version_minima)', 'wms_version_minima|wms_solicitar_reseteo_clave)');
      else
        raise notice '168: no se tocó wms_pre_request (patrón no encontrado). "Olvidé mi clave" funciona solo si el portero está en OPCIONAL.';
      end if;
    end if;
  end if;
end $do$;

-- ------------------------------------------------------------------ 11. módulo del PC
do $$
begin
  if to_regclass('public.wms_modulos_app') is not null then
    insert into public.wms_modulos_app (codigo, plataforma, nombre, descripcion, orden, indice_app, reemplaza, activo) values
      ('PC_CLAVES', 'PC', 'Claves de usuarios', 'Solicitudes "olvidé mi clave", reseteo con clave temporal e historial', 990, null, '{}', true)
    on conflict (codigo) do update set nombre = excluded.nombre, descripcion = excluded.descripcion;
  end if;
  if to_regclass('public.wms_perfiles_usuario') is not null then
    update public.wms_perfiles_usuario set modulos_pc = array_append(modulos_pc, 'PC_CLAVES')
     where codigo in ('ADMINISTRADOR', 'JEFE_OPERACIONES', 'SUPERVISOR') and not ('PC_CLAVES' = any(modulos_pc));
  end if;
end $$;

notify pgrst, 'reload schema';
commit;

-- ------------------------------------------------------------------ verificación (todo debe dar true)
select json_build_object(
  'columnas', exists (select 1 from information_schema.columns where table_name = 'wms_usuarios' and column_name = 'debe_cambiar_clave'),
  'trigger_clave_temporal', exists (select 1 from pg_trigger where tgname = 'trg_clave_temporal'),
  'login_devuelve_debe_cambiar', position('debe_cambiar_clave' in pg_get_functiondef('public.wms_login(text, text)'::regprocedure)) > 0,
  'portero_deja_solicitar', to_regprocedure('public.wms_pre_request()') is null
                            or position('wms_solicitar_reseteo_clave' in pg_get_functiondef('public.wms_pre_request()'::regprocedure)) > 0,
  'regla_123456_rechazada', public.wms_clave_problema('X', '123456') is not null,
  'regla_ab12cd_aceptada', public.wms_clave_problema('X', 'ab12cd') is null,
  'usuarios_con_clave_temporal', (select count(*) from public.wms_usuarios where debe_cambiar_clave)
) as resultado_168;
-- FIN 168
