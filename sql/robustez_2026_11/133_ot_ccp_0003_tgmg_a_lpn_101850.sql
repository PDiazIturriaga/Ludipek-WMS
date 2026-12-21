-- =====================================================================
-- LUDIPEK WMS · 133 CORRECCIÓN PUNTUAL: OT-CCP-0003 · 5 cajas USA603 lote TGMG del LPN-101845 al LPN-101850 (21-12-2026)
--
-- En el LPN-101845 quedaron 5 cajas de USA603 lote TGMG (el resto es lote TGVG). Este script las pasa al LPN-101850.
--   · Si el LPN-101850 ya es un pallet de la OT-CCP-0003, las cajas se suman a ese pallet.
--   · Si no existe, se crea como pallet CERRADO de la OT con ese LPN (la etiqueta física LPN-101850 ya debe estar
--     pegada en el pallet). Si ese LPN se usó en otra OT o tiene stock en una ubicación, no hace nada y avisa.
-- El LPN-101845 sigue abierto. No cambia el stock ni lo pickeado: solo en qué pallet va cada caja.
-- Queda registrado en los ajustes de la OT (MOVER_CAJAS). Si se ejecuta de nuevo, no hace nada.
-- Correr completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  c_ot      constant text := 'OT-CCP-0003';
  c_origen  constant text := 'LPN-101845';
  c_destino constant text := 'LPN-101850';
  c_sku     constant text := 'USA603';
  c_lote    constant text := 'TGMG';
  c_usuario constant text := 'PDIAZ';
  v_orden   bigint;
  v_bodega  text;
  v_ids     bigint[];
  v_otra    text;
  v_nuevo   boolean := false;
begin
  v_orden := (select id from netsuite_ordenes_venta where upper(numero_ov) = c_ot);
  if v_orden is null then raise exception 'No existe la %', c_ot; end if;
  v_bodega := (select coalesce(bodega, 'Bodega Santiago') from netsuite_ordenes_venta where id = v_orden);
  v_ids := (select array_agg(id order by id) from wms_ot_cajas
             where orden_id = v_orden and upper(lpn) = c_origen and upper(sku) = c_sku
               and upper(btrim(lote)) = c_lote and anulado_en is null);
  if v_ids is null then
    raise notice 'El % ya no tiene cajas de % lote %: nada que hacer.', c_origen, c_sku, c_lote;
    return;
  end if;

  if not exists (select 1 from wms_ot_pallets where orden_id = v_orden and upper(lpn) = c_destino) then
    v_otra := (select numero_ov from wms_ot_pallets where upper(lpn) = c_destino limit 1);
    if v_otra is not null then
      raise exception 'El % ya se usó en la %: use otra etiqueta', c_destino, v_otra;
    end if;
    if exists (select 1 from bodega_inventario_ubicacion b where upper(b.lpn) = c_destino and coalesce(b.cantidad_unidades, 0) > 0) then
      raise exception 'El % tiene stock guardado en una ubicación: use otra etiqueta', c_destino;
    end if;
    insert into wms_ot_pallets (orden_id, numero_ov, bodega, lpn, estado, usuario, cerrado_en)
    values (v_orden, c_ot, v_bodega, c_destino, 'CERRADO', c_usuario, now());
    v_nuevo := true;
  elsif exists (select 1 from wms_ot_pallets where orden_id = v_orden and upper(lpn) = c_destino and estado = 'DESPACHADO') then
    raise exception 'El % ya fue despachado', c_destino;
  end if;

  update wms_ot_cajas set lpn = c_destino where id = any(v_ids);
  insert into wms_ot_ajustes (orden_id, numero_ov, tipo, detalle, motivo, usuario)
  values (v_orden, c_ot, 'MOVER_CAJAS',
          jsonb_build_object('cajas', to_jsonb(v_ids), 'desde', jsonb_build_array(c_origen), 'hacia', c_destino,
                             'pallet_nuevo', v_nuevo, 'sku', c_sku, 'lote', c_lote),
          c_sku || ' lote ' || c_lote || ' del ' || c_origen || ' pasa al ' || c_destino, c_usuario);
  raise notice '% cajas de % lote % pasaron de % a % (pallet nuevo: %)', cardinality(v_ids), c_sku, c_lote, c_origen, c_destino, v_nuevo;
end $$;

-- Verificación (solo lectura): qué lleva cada pallet de la OT
-- select c.lpn, c.sku, c.lote, count(*) cajas, sum(c.unidades) un from wms_ot_cajas c
--  join netsuite_ordenes_venta o on o.id = c.orden_id
--  where o.numero_ov = 'OT-CCP-0003' and c.anulado_en is null group by 1, 2, 3 order by 1, 2, 3;
-- FIN 133
