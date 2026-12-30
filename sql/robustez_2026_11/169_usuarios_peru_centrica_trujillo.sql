-- =====================================================================
-- 169 · USUARIOS PERÚ (CÉNTRICA Y TRUJILLO)
-- ---------------------------------------------------------------------
-- Usuario  = primera letra del nombre + primer apellido completo
-- Clave    = primera letra del nombre (mayúscula) + 1234   (ej. J1234)
--            Con el script 168 queda como clave TEMPORAL: al entrar, el
--            celular/PC les pide crear su clave personal (6+ caracteres).
-- Permisos = los mismos del usuario de Miguel (rol, módulos PC y celular, perfil).
-- Bodega   = la de cada uno (Céntrica o Trujillo).
-- Si el usuario ya existe, se actualiza con estos datos (no se duplica).
-- Ejecutar completo, sin seleccionar texto. Todo o nada.
-- =====================================================================
do $$
declare
  m record;
  v_n int;
  v_peru int;
  v_lista text;
  r record;
  v_id bigint;
  v_creados int := 0;
  v_actualizados int := 0;
begin
  -- 1. El usuario de Miguel (plantilla de permisos). Si hay más de un Miguel, se usa el de Perú.
  select count(*), count(*) filter (where upper(coalesce(bodega, '')) like '%PERU%'),
         string_agg(usuario || ' (' || coalesce(nombre_completo, '') || ' · ' || coalesce(bodega, '') || ')', ', ')
    into v_n, v_peru, v_lista
    from public.wms_usuarios where nombre_completo ilike '%miguel%' and coalesce(activo, false);
  if v_n = 1 then
    select * into m from public.wms_usuarios where nombre_completo ilike '%miguel%' and coalesce(activo, false);
  elsif v_peru = 1 then
    select * into m from public.wms_usuarios
     where nombre_completo ilike '%miguel%' and coalesce(activo, false) and upper(coalesce(bodega, '')) like '%PERU%';
  else
    raise exception '169: no se pudo elegir el usuario de Miguel: hay % (%). No se cambió nada.', v_n, coalesce(v_lista, 'ninguno');
  end if;
  raise notice '169: permisos copiados de % (%) · rol %', m.usuario, m.nombre_completo, m.rol;

  -- 2. Usuarios nuevos
  for r in
    select * from (values
      ('JCELIS',    'Jonathan Antony Celis Córdova', 'Bodega Peru Centrica', 'J1234'),
      ('EASTUCURI', 'Erick Dennis Astucuri Janampa', 'Bodega Peru Centrica', 'E1234'),
      ('RARIAS',    'Roger Arias Ortiz',             'Bodega Peru Centrica', 'R1234'),
      ('ETEJADA',   'Edson Diego Tejada Dávila',     'Bodega Peru Centrica', 'E1234'),
      ('VPURIZACA', 'Victoria Purizaca Timaná',      'Bodega Peru Trujillo', 'V1234')
    ) as t(usuario, nombre, bodega, clave)
  loop
    select id into v_id from public.wms_usuarios where upper(btrim(usuario)) = r.usuario limit 1;
    if v_id is null then
      insert into public.wms_usuarios (usuario, nombre_completo, password, rol, bodega, activo, modulos_pc, modulos_rf)
      values (r.usuario, r.nombre, r.clave, m.rol, r.bodega, true, m.modulos_pc, m.modulos_rf)
      returning id into v_id;
      v_creados := v_creados + 1;
    else
      update public.wms_usuarios
         set nombre_completo = r.nombre, password = r.clave, rol = m.rol, bodega = r.bodega, activo = true,
             modulos_pc = m.modulos_pc, modulos_rf = m.modulos_rf
       where id = v_id;
      v_actualizados := v_actualizados + 1;
    end if;
    -- columnas que no todas las bases tienen: perfil y pasillo asignado, igual que Miguel
    if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'wms_usuarios' and column_name = 'perfil') then
      execute 'update public.wms_usuarios set perfil = $1 where id = $2' using to_jsonb(m) ->> 'perfil', v_id;
    end if;
  end loop;

  raise notice '169: % usuarios creados y % actualizados', v_creados, v_actualizados;
end $$;

-- verificación: los 5 usuarios, su bodega y que tengan los mismos módulos que Miguel
select json_agg(json_build_object(
         'usuario', u.usuario, 'nombre', u.nombre_completo, 'bodega', u.bodega, 'rol', u.rol, 'activo', u.activo,
         'clave_cifrada', u.password ~ '^\$2[aby]\$',
         'clave_temporal', to_jsonb(u) ->> 'debe_cambiar_clave',
         'modulos_rf', u.modulos_rf, 'modulos_pc', u.modulos_pc) order by u.bodega, u.usuario) as resultado_169
  from public.wms_usuarios u
 where upper(u.usuario) in ('JCELIS', 'EASTUCURI', 'RARIAS', 'ETEJADA', 'VPURIZACA');
-- FIN 169
