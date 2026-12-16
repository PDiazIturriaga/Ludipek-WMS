-- LUDIPEK WMS · 114a PEDIDOS EN PICKING, PACKING O POR FACTURAR (solo lectura)
-- Lista los pedidos que el chequeo previo del inventario cuenta como "en proceso", para marcar cuáles son de prueba.
-- sin_iniciar = true: no tiene nada pickeado y se puede anular sin tocar stock.
-- sin_iniciar = false: ya movió stock (pickeado o en packing): anularlo exige devolver primero lo pickeado.
-- Devuelve una sola celda (para que no se corte en 100 filas): descargarla como CSV.
select json_agg(t) as pedidos
from (
    select o.id,
           o.numero_ov,
           o.cliente_nombre,
           o.canal_venta,
           o.fecha_emision_ns::date as fecha_ns,
           o.created_at::date as creada_en_wms,
           upper(coalesce(nullif(btrim(o.estado_ns), ''), nullif(btrim(o.estado), ''), 'PENDIENTE')) as estado,
           o.operador_asignado,
           (select count(*) from netsuite_detalle_ov d where d.orden_id = o.id) as lineas,
           public.wms_ov_sin_iniciar(o.id) as sin_iniciar
      from netsuite_ordenes_venta o
     where o.bodega = 'Bodega Santiago'
       and upper(coalesce(nullif(btrim(o.estado_ns), ''), nullif(btrim(o.estado), ''), 'PENDIENTE'))
           in ('PENDIENTE_PICKING', 'PENDIENTE', 'PICKING_EN_PROCESO', 'PENDIENTE_PACKING', 'PENDIENTE_FACTURACION')
     order by o.created_at, o.numero_ov
) t;
