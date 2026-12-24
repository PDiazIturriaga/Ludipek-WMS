-- =====================================================================
-- LUDIPEK WMS · 151 REVISAR PALLETS DONDE KARDEX Y STOCK NO CALZAN (SOLO LECTURA)  (sale del diagnóstico 150, chequeo 818)
-- Para cada pallet muestra: dónde está el stock hoy, sus últimos movimientos del Kardex, los movimientos SIN LPN
-- que llegaron a la ubicación actual con el mismo SKU (inventario general, cíclico, etc.) y la auditoría de la tabla
-- de inventario (qué cambió la fila, cuándo y quién). Al final, el SKU 50907CL que tiene stock y no está en la maestra.
-- No modifica nada. Ejecutar completo en una pestaña nueva y copiar la celda.
-- =====================================================================
with lpns(lpn) as (values
  ('LPN-101681'), ('LPN-101868'), ('LPN-101792'), ('LPN-101695'), ('LPN-101611'),
  ('LPN-101534'), ('LPN-100769'), ('LPN-100742'), ('LPN-100741'), ('LPN-100089')),
st as (
  select l.lpn, i.bodega, upper(i.codigo_ubicacion) ubi, upper(i.sku) sku, i.lote, i.cajas, i.cantidad_unidades,
         to_jsonb(i) - 'id' - 'bodega' - 'lpn' as fila
    from lpns l join public.bodega_inventario_ubicacion i on i.lpn = l.lpn and i.cantidad_unidades > 0),
pal as (
  select l.lpn,
         (select jsonb_agg(s.fila) from st s where s.lpn = l.lpn) stock,
         (select jsonb_agg(jsonb_build_object('fecha', to_char(h.fecha, 'DD-MM-YY HH24:MI'), 'tipo', h.tipo_movimiento,
                   'de', h.ubicacion_origen, 'a', h.ubicacion_destino, 'un', h.unidades_afectadas, 'usuario', h.usuario) order by h.fecha desc)
            from (select * from public.historial_movimientos h where h.lpn = l.lpn order by h.fecha desc limit 6) h) kardex_lpn,
         (select jsonb_agg(jsonb_build_object('fecha', to_char(h.fecha, 'DD-MM-YY HH24:MI'), 'tipo', h.tipo_movimiento, 'lpn', h.lpn,
                   'de', h.ubicacion_origen, 'a', h.ubicacion_destino, 'un', h.unidades_afectadas, 'usuario', h.usuario) order by h.fecha desc)
            from (select h.* from public.historial_movimientos h
                   where exists (select 1 from st s where s.lpn = l.lpn and s.bodega = h.bodega and upper(h.sku) = s.sku
                                   and (upper(h.ubicacion_destino) = s.ubi or upper(h.ubicacion_origen) = s.ubi))
                     and h.fecha > now() - interval '75 days'
                   order by h.fecha desc limit 8) h) kardex_ubicacion_actual,
         (select jsonb_agg(jsonb_build_object('fecha', to_char(a.ocurrido_en, 'DD-MM-YY HH24:MI'), 'op', a.operacion,
                   'ubicacion', a.codigo_ubicacion, 'antes', a.unidades_antes, 'despues', a.unidades_despues,
                   'detalle', to_jsonb(a) - 'id' - 'ocurrido_en' - 'operacion' - 'bodega' - 'sku' - 'lote' - 'lpn'
                              - 'codigo_ubicacion' - 'unidades_antes' - 'unidades_despues' - 'inventario_id') order by a.ocurrido_en desc)
            from (select * from public.wms_auditoria_inventario a where a.lpn = l.lpn order by a.ocurrido_en desc limit 8) a) auditoria
    from lpns l)
select jsonb_build_object(
  'pallets', (select jsonb_agg(to_jsonb(p) order by p.lpn) from pal p),
  'sku_50907CL_stock', (select jsonb_agg(to_jsonb(i) - 'id') from public.bodega_inventario_ubicacion i
                         where upper(i.sku) like '%50907%' and i.cantidad_unidades > 0),
  'sku_50907CL_parecidos_en_maestra', (select jsonb_agg(jsonb_build_object('sku', m.sku, 'descripcion', m.descripcion, 'ean', m.codigo_barras,
                                         'unidad', m.unidad_medida, 'multiplo', m.multiplo))
                                         from public.maestra_sku m where upper(m.sku) like '%50907%' or upper(m.sku) like '%0907CL%'),
  'sku_50907CL_kardex', (select jsonb_agg(jsonb_build_object('fecha', to_char(h.fecha, 'DD-MM-YY'), 'tipo', h.tipo_movimiento, 'lpn', h.lpn,
                           'a', h.ubicacion_destino, 'un', h.unidades_afectadas, 'usuario', h.usuario) order by h.fecha desc)
                           from (select * from public.historial_movimientos h where upper(h.sku) like '%50907%' order by h.fecha desc limit 10) h)
) as resultado;
