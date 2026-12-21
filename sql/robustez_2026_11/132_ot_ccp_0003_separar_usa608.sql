-- =====================================================================
-- LUDIPEK WMS · 132 CORRECCIÓN PUNTUAL: OT-CCP-0003 · LPN-101845 queda solo con USA603 (21-12-2026)
--
-- El LPN-101845 (abierto) tiene 175 cajas de USA603 y 45 cajas de USA608 (lote TGIG, 2.160 UN).
-- Este script pasa las 45 cajas de USA608 a otro pallet de la misma OT:
--   · c_destino = 'NUEVO'  → pallet nuevo con el próximo LPN de Santiago (queda CERRADO). En el celular aparece
--                            en la lista de pallets cerrados: tóquelo › Reimprimir etiqueta y péguela en ese pallet.
--   · o el LPN de un pallet de la OT, por ejemplo 'LPN-101844' (las cajas se suman a ese pallet).
-- El LPN-101845 sigue abierto con el USA603. No cambia el stock ni lo pickeado: solo en qué pallet va cada caja.
-- Queda registrado en los ajustes de la OT (MOVER_CAJAS). Si se ejecuta de nuevo, no hace nada.
-- Correr completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  c_ot      constant text := 'OT-CCP-0003';
  c_origen  constant text := 'LPN-101845';
  c_sku     constant text := 'USA608';
  c_destino constant text := 'NUEVO';      -- o 'LPN-101844' (un pallet de la misma OT)
  c_usuario constant text := 'PDIAZ';
  v_orden   bigint;
  v_bodega  text;
  v_ids     bigint[];
  v_dest    text;
  r         jsonb;
begin
  v_orden := (select id from netsuite_ordenes_venta where upper(numero_ov) = c_ot);
  if v_orden is null then raise exception 'No existe la %', c_ot; end if;
  v_bodega := (select coalesce(bodega, 'Bodega Santiago') from netsuite_ordenes_venta where id = v_orden);
  v_ids := (select array_agg(id order by id) from wms_ot_cajas
             where orden_id = v_orden and upper(lpn) = c_origen and upper(sku) = c_sku and anulado_en is null);
  if v_ids is null then
    raise notice 'El % ya no tiene cajas de %: nada que hacer.', c_origen, c_sku;
    return;
  end if;

  if upper(c_destino) = 'NUEVO' then
    r := public.wms_reservar_lpn(v_bodega, 1, c_usuario);
    v_dest := 'LPN-' || (r ->> 'desde');
    insert into wms_ot_pallets (orden_id, numero_ov, bodega, lpn, estado, usuario, cerrado_en)
    values (v_orden, c_ot, v_bodega, v_dest, 'CERRADO', c_usuario, now());
  else
    v_dest := upper(btrim(c_destino));
    if v_dest = c_origen or not exists (select 1 from wms_ot_pallets where orden_id = v_orden and upper(lpn) = v_dest
                                                                       and estado <> 'DESPACHADO') then
      raise exception 'El % no es un pallet de la % que se pueda usar', v_dest, c_ot;
    end if;
  end if;

  update wms_ot_cajas set lpn = v_dest where id = any(v_ids);
  insert into wms_ot_ajustes (orden_id, numero_ov, tipo, detalle, motivo, usuario)
  values (v_orden, c_ot, 'MOVER_CAJAS',
          jsonb_build_object('cajas', to_jsonb(v_ids), 'desde', jsonb_build_array(c_origen), 'hacia', v_dest,
                             'pallet_nuevo', upper(c_destino) = 'NUEVO', 'sku', c_sku),
          c_sku || ' separado del ' || c_origen || ': ese pallet lleva solo USA603', c_usuario);
  raise notice '% cajas de % pasaron de % a %', cardinality(v_ids), c_sku, c_origen, v_dest;
end $$;

-- Verificación (solo lectura): qué lleva cada pallet de la OT
-- select c.lpn, c.sku, count(*) cajas, sum(c.unidades) un from wms_ot_cajas c
--  join netsuite_ordenes_venta o on o.id = c.orden_id
--  where o.numero_ov = 'OT-CCP-0003' and c.anulado_en is null group by 1, 2 order by 1, 2;
-- FIN 132
