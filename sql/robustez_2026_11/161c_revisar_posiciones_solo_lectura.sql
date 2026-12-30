-- =====================================================================
-- LUDIPEK WMS · 161c DETALLE DE LAS POSICIONES A REVISAR  (SOLO LECTURA, no cambia nada)
-- Todo lo que el WMS tiene en las ubicaciones que salieron raras en el 161a, con lote, vencimiento y cajas,
-- para comparar con lo que hay físicamente.
-- Ejecutar completo y adjuntar el resultado (Download → CSV).
-- =====================================================================
select i.codigo_ubicacion ubicacion, i.lpn, i.sku, i.lote, i.fecha_vencimiento_cl vencimiento,
       i.cajas, i.cantidad_unidades unidades, i.id
  from public.bodega_inventario_ubicacion i
 where i.bodega = 'Bodega Santiago'
   and upper(btrim(i.codigo_ubicacion)) in ('F-06-01', 'F-07-01', 'F-07-02', 'D-23-01', 'D-23-02', 'D-23-03',
                                             'D-24-01', 'D-24-02', 'D-24-03', 'D-18-03', 'D-17-01', 'D-17-02')
 order by i.codigo_ubicacion, i.lpn, i.sku, i.lote;
-- FIN 161c
