-- =====================================================================
-- LUDIPEK WMS · 124 MAESTRA: PICKING FIJO SINCRONIZADO CON EL PANEL (16-12-2026)
--
-- Desde ahora la ubicación de picking fija vive solo en wms_ubicacion_picking_sku (panel del PC
-- Mov. Stock › Picking fijo por SKU, y el campo "Picking fijo" de la Maestra, que guarda en esa misma tabla).
-- La columna maestra_sku.ubicacion_picking_fija queda como copia. Este script la deja igual a la tabla:
--   · el valor de Bodega Santiago (o de otra bodega si el SKU solo tiene picking allá);
--   · vacío (null) donde la Maestra tenía "-" o una ubicación que ya no está asignada.
-- No toca stock, kardex ni asignaciones. Se puede ejecutar más de una vez.
-- =====================================================================
do $$
begin
  update public.maestra_sku m
     set ubicacion_picking_fija = x.ubicacion
    from (select m2.ctid as fila,
                 coalesce((select p.ubicacion from public.wms_ubicacion_picking_sku p
                            where p.bodega = 'Bodega Santiago' and p.sku = regexp_replace(upper(m2.sku), '-FA$', '')),
                          (select min(p.ubicacion) from public.wms_ubicacion_picking_sku p
                            where p.sku = regexp_replace(upper(m2.sku), '-FA$', ''))) as ubicacion
            from public.maestra_sku m2) x
   where m.ctid = x.fila
     and (m.ubicacion_picking_fija = '-'
          or coalesce(m.ubicacion_picking_fija, '') <> coalesce(x.ubicacion, ''));
end $$;

-- Verificación (solo lectura): debe dar 0 en las dos columnas
-- select count(*) filter (where ubicacion_picking_fija = '-') as con_guion,
--        count(*) filter (where coalesce(ubicacion_picking_fija, '') <> coalesce((select p.ubicacion from wms_ubicacion_picking_sku p
--          where p.bodega = 'Bodega Santiago' and p.sku = regexp_replace(upper(m.sku), '-FA$', '')), ubicacion_picking_fija, '')) as distintas
--   from maestra_sku m;
-- FIN 124
