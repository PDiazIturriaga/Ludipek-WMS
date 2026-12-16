-- =====================================================================
-- LUDIPEK WMS · 117a DIAGNÓSTICO (SOLO LECTURA) JUICY BITES Y BFPDM-129921 (16-12-2026)
-- No cambia nada. Muestra dónde está el stock y los registros de estos SKU para armar el 117:
--   USA706L/707L/708L (y los antiguos USA706T/707T/708T) · BFPDM-129921 y BFPDM-I618954
-- Resultado en una sola celda (JSON). Descargar como CSV y enviarlo.
-- =====================================================================
with s(sku) as (values ('USA706L'),('USA707L'),('USA708L'),('USA706T'),('USA707T'),('USA708T'),
                       ('BFPDM-129921'),('BFPDM-I618954'))
select json_build_object(
  'maestra', (select json_agg(m order by m.sku, m.multiplo) from maestra_sku m
               where upper(m.sku) in (select sku from s)),
  'inventario', (select json_agg(i order by i.sku, i.codigo_ubicacion) from bodega_inventario_ubicacion i
                  where upper(i.sku) in (select sku from s)),
  'recepciones', (select json_agg(json_build_object('id', r.id, 'lpn', r.lpn, 'sku', r.sku, 'lote', r.lote,
                     'venc', r.fecha_vencimiento, 'multiplo', r.multiplo_aplicado, 'cajas', r.cajas,
                     'sueltas', r.unidades_sueltas, 'unidades', r.unidades_totales, 'destino', r.ubicacion_destino,
                     'estado', r.estado_pallet, 'asn_id', r.asn_id, 'bodega', r.bodega, 'fecha', r.fecha_recepcion,
                     'en_anden', exists (select 1 from wms_lpns_en_anden(r.bodega) a where a.lpn = r.lpn))
                     order by r.sku, r.lpn)
                   from registro_recepcion r where upper(r.sku) in (select sku from s)),
  'asn', (select json_agg(json_build_object('asn_id', d.asn_id, 'oc', c.numero_oc, 'estado', c.estado, 'sku', d.sku,
             'multiplo', d.multiplo_empaque, 'cajas_esp', d.cajas_esperadas, 'unid_esp', d.unidades_esperadas,
             'unid_rec', d.unidades_recibidas, 'cant_oc_ns', d.cantidad_oc_ns, 'unidad_oc_ns', d.unidad_oc_ns))
           from asn_detalle d join asn_cabecera c on c.id = d.asn_id where upper(d.sku) in (select sku from s)),
  'pedidos', (select json_agg(json_build_object('ov', o.numero_ov, 'estado', o.estado, 'sku', d.sku,
                'pedida', d.cantidad_pedida, 'comprometida', d.cantidad_comprometida, 'pickeada', d.cantidad_pickeada,
                'estado_linea', d.estado_linea))
              from netsuite_detalle_ov d join netsuite_ordenes_venta o on o.id = d.orden_id
             where upper(d.sku) in (select sku from s)),
  'kardex', (select json_agg(h order by h.fecha) from historial_movimientos h where upper(h.sku) in (select sku from s)),
  'picking_fijo', (select json_agg(p) from wms_ubicacion_picking_sku p where upper(p.sku) in (select sku from s))
) as diagnostico;
