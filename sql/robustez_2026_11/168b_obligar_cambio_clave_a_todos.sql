-- =====================================================================
-- 168b · OBLIGAR A TODOS LOS USUARIOS ACTIVOS A CREAR SU CLAVE PERSONAL
-- ---------------------------------------------------------------------
-- Requiere el 168. Marca la clave actual de cada usuario activo como temporal:
-- la clave genérica SIGUE SIRVIENDO para entrar, pero al ingresar (celular o PC)
-- el sistema le pide crear su clave personal antes de operar.
-- No cierra sesiones abiertas: se pide en el próximo ingreso.
-- Conviene correrlo al inicio de un turno y avisar al equipo.
-- Ejecutar completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  v_n int;
begin
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'wms_usuarios' and column_name = 'debe_cambiar_clave') then
    raise exception '168b: primero ejecute 168_claves_usuarios.sql. No se cambió nada.';
  end if;
  update public.wms_usuarios set debe_cambiar_clave = true
   where coalesce(activo, false) and not debe_cambiar_clave;
  get diagnostics v_n = row_count;
  raise notice '168b: % usuarios activos deberán crear su clave personal al entrar', v_n;
end $$;

-- verificación
select json_build_object(
  'activos', (select count(*) from public.wms_usuarios where coalesce(activo, false)),
  'deben_cambiar_clave', (select count(*) from public.wms_usuarios where coalesce(activo, false) and debe_cambiar_clave)
) as resultado_168b;
-- FIN 168b
