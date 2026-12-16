-- =====================================================================
-- LUDIPEK WMS · 113 CORRELATIVOS LPN DE PERÚ (requiere 27 y 105)
--
-- Etiquetas LPN propias para las bodegas de Perú, sin cruzarse con Chile:
--   · Santiago     LPN-100001 … LPN-499999   (sin cambios)
--   · Concepción   LPN-500001 … (LPN-CCP-0001) (sin cambios)
--   · Céntrica     LPN-900001 … LPN-969999
--   · Trujillo     LPN-970001 … LPN-999999
-- Solo inserta las dos claves nuevas (no toca las de Chile). Se puede ejecutar más de una vez.
-- Ejecutar completo, como un solo bloque, en una pestaña nueva del SQL Editor.
-- =====================================================================
do $$
begin
  if to_regclass('public.wms_correlativos') is null then
    raise exception 'Falta el script 27 (wms_correlativos)';
  end if;
  -- 105 aplicado: wms_bodega_valida debe reconocer las bodegas de Perú
  if public.wms_bodega_valida('Bodega Peru Centrica') <> 'Bodega Peru Centrica'
     or public.wms_bodega_valida('Bodega Peru Trujillo') <> 'Bodega Peru Trujillo' then
    raise exception 'Falta el script 105 (bodegas de Perú)';
  end if;

  insert into public.wms_correlativos (clave, ultimo, descripcion, actualizado_por) values
    ('LPN|Bodega Peru Centrica',
     greatest(900000, coalesce(public.wms_max_lpn_rango('Bodega Peru Centrica', 900000, 969999), 0)),
     'Último LPN impreso en Perú · Céntrica (LPN-9xxxxx)', 'SCRIPT 113'),
    ('LPN|Bodega Peru Trujillo',
     greatest(970000, coalesce(public.wms_max_lpn_rango('Bodega Peru Trujillo', 970000, 999999), 0)),
     'Último LPN impreso en Perú · Trujillo (LPN-97xxxx)', 'SCRIPT 113')
  on conflict (clave) do nothing;

  raise notice 'Correlativos LPN: %',
    (select string_agg(clave || ' = ' || ultimo, ' · ' order by clave) from public.wms_correlativos where clave like 'LPN|%');
end $$;
-- FIN 113
