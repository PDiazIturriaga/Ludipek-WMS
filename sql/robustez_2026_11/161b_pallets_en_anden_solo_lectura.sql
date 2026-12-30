-- =====================================================================
-- LUDIPEK WMS · 161b PALLETS QUE FIGURAN EN ANDÉN  (SOLO LECTURA, no cambia nada)
-- Pallets con unidades en registro_recepcion que no están ALMACENADO ni CERRADO_SIN_UBICAR.
-- ya_en_stock = sí: el pallet ya está en una ubicación (la recepción quedó sin marcar) · no: de verdad sin ubicar.
-- Ejecutar completo. Luego «Download → CSV» y adjuntar el archivo en el chat (no pegarlo).
-- =====================================================================
with stock as (
  select bodega, upper(btrim(codigo_ubicacion)) cod, upper(btrim(coalesce(lpn, ''))) lpn
    from public.bodega_inventario_ubicacion
), anden as (
  select r.bodega, upper(btrim(r.lpn)) lpn, left(min(r.fecha_recepcion::text), 16) recibido,
         sum(coalesce(r.unidades_totales, 0)) unidades,
         string_agg(distinct r.sku, ', ') skus,
         string_agg(distinct coalesce(r.documento_netsuite, ''), ', ') documento,
         string_agg(distinct coalesce(r.estado_pallet, '(vacío)'), ', ') estado_pallet
    from public.registro_recepcion r
   where coalesce(r.estado_pallet, '') not in ('ALMACENADO', 'CERRADO_SIN_UBICAR')
     and coalesce(r.unidades_totales, 0) > 0
     and coalesce(r.lpn, '') <> ''
   group by r.bodega, upper(btrim(r.lpn))
)
select a.bodega, a.lpn,
       case when u.ubicado_en is null then 'no' else 'sí' end ya_en_stock,
       u.ubicado_en, a.unidades, a.skus, a.documento, a.estado_pallet, a.recibido
  from anden a
  left join lateral (select string_agg(distinct s.cod, ', ') ubicado_en from stock s
                      where s.bodega = a.bodega and s.lpn = a.lpn) u on true
 order by a.bodega, ya_en_stock, a.recibido;
-- FIN 161b
