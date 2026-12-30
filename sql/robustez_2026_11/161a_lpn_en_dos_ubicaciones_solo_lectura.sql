-- =====================================================================
-- LUDIPEK WMS · 161a LPN EN DOS O MÁS UBICACIONES  (SOLO LECTURA, no cambia nada)
-- Una fila por LPN. tipo: PICKING_Y_RESERVA (parte bajó a picking) · DOS_RESERVAS (dos posiciones de rack: no debería pasar) · OTRO
-- Ejecutar completo. Luego «Download → CSV» y adjuntar el archivo en el chat (no pegarlo).
-- =====================================================================
with stock as (
  select bodega, upper(btrim(codigo_ubicacion)) cod, upper(btrim(coalesce(lpn, ''))) lpn, sku,
         coalesce(cantidad_unidades, 0) unid
    from public.bodega_inventario_ubicacion
), doble as (
  select s.bodega, s.lpn,
         count(distinct s.cod) n_ubic,
         count(distinct s.cod) filter (where public.wms_es_ubicacion_picking(s.cod)) n_picking,
         bool_and(s.cod ~ '^[A-Z]-\d{2}-\d{2}$') todo_rack,
         string_agg(s.cod || ' ' || s.sku || ' ' || s.unid || 'UN', ' | ' order by s.cod) detalle
    from stock s
   where s.lpn <> ''
   group by s.bodega, s.lpn
  having count(distinct s.cod) > 1
)
select bodega, lpn,
       case when n_picking >= 1 and n_picking < n_ubic then 'PICKING_Y_RESERVA'
            when n_picking = 0 and todo_rack then 'DOS_RESERVAS' else 'OTRO' end tipo,
       n_ubic ubicaciones, detalle
  from doble
 order by bodega, tipo desc, lpn;
-- FIN 161a
