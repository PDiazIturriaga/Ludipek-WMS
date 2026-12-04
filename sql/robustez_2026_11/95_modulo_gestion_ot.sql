-- =====================================================================
-- LUDIPEK WMS · 95 MÓDULO "GESTIÓN DE OT" EN EL PC
--
-- Registra el permiso PC_GESTION_OT (crear OT desde Excel y avance de la OT a Concepción) y se lo da a quien
-- ya tenía Olas y packing o Cargas de camión, que es donde estaban esas opciones. Sin este script el PC igual
-- muestra el módulo a quien tiene PC_OLAS o PC_CARGAS; el script sirve para poder darlo o quitarlo en
-- Maestra › Usuarios. Requiere 93. Se puede ejecutar más de una vez.
-- =====================================================================
begin;

do $$
begin
  if to_regclass('public.wms_modulos_app') is not null then
    insert into public.wms_modulos_app (codigo, plataforma, nombre, descripcion, orden, indice_app, reemplaza, activo) values
      ('PC_GESTION_OT', 'PC', 'Gestión de OT', 'Crear OT de traslado desde Excel y avance de la OT a Concepción',
       13, null, '{}', true)
    on conflict (codigo) do update set descripcion = excluded.descripcion, nombre = excluded.nombre;
  end if;
  if to_regclass('public.wms_perfiles_usuario') is not null then
    update public.wms_perfiles_usuario set modulos_pc = array_append(modulos_pc, 'PC_GESTION_OT')
     where ('PC_OLAS' = any(modulos_pc) or 'PC_CARGAS' = any(modulos_pc)) and not ('PC_GESTION_OT' = any(modulos_pc));
  end if;
  if to_regclass('public.wms_usuarios') is not null then
    begin
      update public.wms_usuarios set modulos_pc = array_append(modulos_pc, 'PC_GESTION_OT')
       where ('PC_OLAS' = any(modulos_pc) or 'PC_CARGAS' = any(modulos_pc)) and not ('PC_GESTION_OT' = any(modulos_pc));
    exception when others then
      raise notice 'modulos_pc de wms_usuarios no es text[]: el PC igual muestra Gestión de OT a quien tiene PC_OLAS o PC_CARGAS';
    end;
  end if;
end $$;

commit;
-- FIN 95
