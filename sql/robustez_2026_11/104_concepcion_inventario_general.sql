-- =====================================================================
-- LUDIPEK WMS · 104 CONCEPCIÓN: INVENTARIO CON "INVENTARIO GENERAL" + ZONAS ESPECIALES  (requiere 75 y 103)
--
-- Concepción ya trabaja dentro del WMS (recibe las OT y ubica con Almacenamiento), así que su inventario se hace
-- con el módulo "Inventario general", que al cerrar AJUSTA EL STOCK REAL del WMS de Concepción.
-- (El módulo "Inventario Concepción" del script 83 guardaba el resultado solo en sus propias tablas.)
--
-- A) Usuarios de Concepción: APP_INVENTARIO_CCP → APP_INVENTARIO_GENERAL (celular) y
--    PC_INVENTARIO_CCP → PC_INVENTARIO_GENERAL (PC). Perfil CCP_INVENTARIO igual.
--    El módulo viejo queda en el sistema (no se borra nada); solo deja de estar asignado en Concepción.
-- B) Pasillo para asignar el conteo: las posiciones de piso A-01 … M-04 se agrupan por letra (A, B, …) y las
--    columnas del playón 05 … 15 en "PLAYON". Santiago no cambia (sus códigos no tienen esa forma).
-- C) Zonas especiales de Concepción: ZONA-FECHA-CORTA y ZONA-MERMA-LITTER (no estaban creadas).
--    ZONA-MERMA-LITTER cuenta como merma (no es stock disponible), igual que ZONA-MERMA.
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

-- ---------------------------------------------------------------- A) permisos
update public.wms_usuarios
   set modulos_rf = array_append(array_remove(modulos_rf, 'APP_INVENTARIO_CCP'), 'APP_INVENTARIO_GENERAL')
 where bodega = 'Bodega Concepcion' and 'APP_INVENTARIO_CCP' = any(modulos_rf)
   and not ('APP_INVENTARIO_GENERAL' = any(modulos_rf));
update public.wms_usuarios
   set modulos_rf = array_remove(modulos_rf, 'APP_INVENTARIO_CCP')
 where bodega = 'Bodega Concepcion' and 'APP_INVENTARIO_CCP' = any(modulos_rf);
update public.wms_usuarios
   set modulos_pc = array_append(array_remove(modulos_pc, 'PC_INVENTARIO_CCP'), 'PC_INVENTARIO_GENERAL')
 where bodega = 'Bodega Concepcion' and 'PC_INVENTARIO_CCP' = any(modulos_pc)
   and not ('PC_INVENTARIO_GENERAL' = any(modulos_pc));
update public.wms_usuarios
   set modulos_pc = array_remove(modulos_pc, 'PC_INVENTARIO_CCP')
 where bodega = 'Bodega Concepcion' and 'PC_INVENTARIO_CCP' = any(modulos_pc);

update public.wms_perfiles_usuario
   set modulos_rf = array_append(array_remove(modulos_rf, 'APP_INVENTARIO_CCP'), 'APP_INVENTARIO_GENERAL')
 where codigo = 'CCP_INVENTARIO' and not ('APP_INVENTARIO_GENERAL' = any(modulos_rf));

-- ---------------------------------------------------------------- B) pasillos de Concepción
create or replace function public.wms_invgen_pasillo(p text)
returns text language sql immutable as $$
  select case
           when upper(btrim(coalesce(p, ''))) ~ '^[A-Z]{1,2}-[0-9]{2}-[0-9]{2}$' then split_part(upper(btrim(p)), '-', 1)
           when upper(btrim(coalesce(p, ''))) ~ '^[A-Z]{1,2}-[0-9]{2}$' then split_part(upper(btrim(p)), '-', 1)   -- piso A-01
           when upper(btrim(coalesce(p, ''))) ~ '^[0-9]{1,2}$' then 'PLAYON'                                     -- columnas 05..15
           else upper(btrim(coalesce(p, '')))
         end;
$$;

-- ---------------------------------------------------------------- C) zonas especiales de Concepción
insert into public.bodega_ubicaciones (codigo_ubicacion, zona, pasillo, rack, nivel, posicion, tipo_almacenamiento,
                                       tipo_ubicacion, estado, estado_ubicacion, bodega)
values ('ZONA-FECHA-CORTA', 'FECHA-CORTA', null, null, null, null, 'PALLET', 'ZONA_ESPECIAL', 'Habilitada', 'DISPONIBLE', 'Bodega Concepcion'),
       ('ZONA-MERMA-LITTER', 'MERMA-LITTER', null, null, null, null, 'PALLET', 'ZONA_ESPECIAL', 'Habilitada', 'DISPONIBLE', 'Bodega Concepcion')
on conflict (bodega, codigo_ubicacion) do update
  set zona = excluded.zona, tipo_ubicacion = excluded.tipo_ubicacion, estado = 'Habilitada', estado_ubicacion = 'DISPONIBLE';

create or replace function public.wms_es_ubicacion_merma(p text)
returns boolean language sql immutable as $$
  select upper(btrim(coalesce(p, ''))) in ('ZONA-MERMA', 'ZONA-MERMA-LITTER')
      or upper(btrim(coalesce(p, ''))) ~ '^ME-[0-9]{2}-[0-9]{2}$';
$$;

commit;

-- Verificación
select usuario, bodega, array_to_string(modulos_rf, ', ') celular, array_to_string(modulos_pc, ', ') pc
  from public.wms_usuarios where bodega = 'Bodega Concepcion' order by usuario;
-- FIN 104
