-- =====================================================================
-- LUDIPEK WMS · 161 DETALLE: LPN EN DOS UBICACIONES Y PALLETS EN ANDÉN  (SOLO LECTURA, no cambia nada)
-- Sigue al chequeo 160 (Santiago: 61 LPN en dos ubicaciones y 263 pallets en andén; Concepción: 9 en andén).
--   · lpn_doble: cada LPN con sus ubicaciones, SKU y unidades. Clasificado:
--       PICKING_Y_RESERVA = una parte del pallet bajó a picking (puede ser normal según cómo se reabastece)
--       DOS_RESERVAS      = el mismo pallet aparece en dos posiciones de rack (no debería pasar)
--       OTRO              = el resto (arena, zonas, piso)
--   · Lista COMPLETA (sin límite). Si el resultado es muy largo, use «Download → CSV» o copie la celda.
--   · anden: pallets con unidades en registro_recepcion que no están ALMACENADO ni CERRADO_SIN_UBICAR,
--       separados en "ya_en_stock" (el pallet ya está en una ubicación: el andén quedó sin marcar)
--       y "solo_en_anden" (de verdad sin ubicar), con la recepción más antigua y la más nueva.
-- Ejecutar completo en una pestaña nueva del SQL Editor y copiar el resultado.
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
         json_agg(json_build_object('ubicacion', s.cod, 'sku', s.sku, 'unidades', s.unid) order by s.cod) detalle
    from stock s
   where s.lpn <> ''
   group by s.bodega, s.lpn
  having count(distinct s.cod) > 1
), doble_cls as (
  select d.*, case when d.n_picking >= 1 and d.n_picking < d.n_ubic then 'PICKING_Y_RESERVA'
                   when d.n_picking = 0 and d.todo_rack then 'DOS_RESERVAS'
                   else 'OTRO' end tipo
    from doble d
), anden0 as (
  select r.bodega, upper(btrim(r.lpn)) lpn, min(r.fecha_recepcion::text) primera, max(r.fecha_recepcion::text) ultima,
         sum(coalesce(r.unidades_totales, 0)) unid,
         string_agg(distinct coalesce(r.documento_netsuite, ''), ', ') documento,
         string_agg(distinct coalesce(r.contenedor, ''), ', ') contenedor,
         string_agg(distinct r.sku, ', ') skus,
         string_agg(distinct coalesce(r.estado_pallet, '(vacío)'), ', ') estado_pallet
    from public.registro_recepcion r
   where coalesce(r.estado_pallet, '') not in ('ALMACENADO', 'CERRADO_SIN_UBICAR')
     and coalesce(r.unidades_totales, 0) > 0
     and coalesce(r.lpn, '') <> ''
   group by r.bodega, upper(btrim(r.lpn))
), anden as (
  select a.*, exists (select 1 from stock s where s.bodega = a.bodega and s.lpn = a.lpn) ya_en_stock,
         (select string_agg(distinct s.cod, ', ') from stock s where s.bodega = a.bodega and s.lpn = a.lpn) ubicado_en
    from anden0 a
)
select json_build_object(
  'lpn_doble_resumen', (select json_object_agg(bodega || ' · ' || tipo, n) from (
      select bodega, tipo, count(*) n from doble_cls group by 1, 2) q),
  'lpn_doble_detalle', (select json_agg(json_build_object('bodega', bodega, 'lpn', lpn, 'tipo', tipo, 'ubicaciones', detalle)
                                         order by bodega, tipo desc, lpn) from doble_cls),
  'anden_resumen', (select json_agg(json_build_object('bodega', bodega, 'ya_en_stock', ya_en_stock, 'pallets', n, 'unidades', u,
                                                      'recepcion_mas_antigua', a, 'recepcion_mas_nueva', z) order by bodega, ya_en_stock)
                      from (select bodega, ya_en_stock, count(*) n, sum(unid) u, min(primera) a, max(ultima) z
                              from anden group by 1, 2) q),
  'anden_detalle', (select json_agg(json_build_object('bodega', bodega, 'lpn', lpn, 'ya_en_stock', ya_en_stock,
                                                      'ubicado_en', ubicado_en, 'unidades', unid, 'skus', skus,
                                                      'documento', documento, 'contenedor', contenedor,
                                                      'estado_pallet', estado_pallet, 'recibido', left(primera, 16))
                                    order by bodega, ya_en_stock, primera) from anden)
) as detalle_161;
-- FIN 161
