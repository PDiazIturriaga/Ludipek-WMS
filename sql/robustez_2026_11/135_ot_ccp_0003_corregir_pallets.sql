-- =====================================================================
-- LUDIPEK WMS · 135 CORRECCIÓN PUNTUAL: OT-CCP-0003 · duplicado del USA603 y unir LPN-100850 con LPN-101850 (21-12-2026)
--
-- 1) USA603 lote TGVG quedó registrado DOS veces en el LPN-101845: 85 cajas a las 12:58 y otras 85 cajas a las 12:59
--    (con otra foto). La línea pide 4.320 UN = 90 cajas (85 TGVG + 5 TGMG), pero había 175 cajas (8.400 UN).
--    Se anulan las 85 cajas del segundo registro (12:59). El LPN-101845 queda con 85 cajas = 4.080 UN.
--    (Anular no borra: la caja queda con fecha y motivo de anulación.)
-- 2) El LPN-100850 lo creó el script 132 con un número automático, pero físicamente esas cajas (45 USA608 + 7 USA708L)
--    están en el pallet con la etiqueta LPN-101850. Se pasan al LPN-101850 y el LPN-100850 se elimina (queda vacío).
--    El LPN-101850 queda con 57 cajas: 45 USA608 + 7 USA708L + 5 USA603 TGMG.
-- No cambia el stock (el picking de la OT todavía no se cierra). Queda registrado en los ajustes de la OT.
-- Si se ejecuta de nuevo, no hace nada. Correr completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  c_ot      constant text := 'OT-CCP-0003';
  c_usuario constant text := 'PDIAZ';
  v_orden   bigint;
  v_foto    text;
  v_ids     bigint[];
  v_mover   bigint[];
begin
  v_orden := (select id from netsuite_ordenes_venta where upper(numero_ov) = c_ot);
  if v_orden is null then raise exception 'No existe la %', c_ot; end if;

  -- 1) Duplicado: el segundo registro (la foto más nueva) de USA603 TGVG en el LPN-101845
  if (select count(*) from wms_ot_cajas where orden_id = v_orden and lpn = 'LPN-101845' and sku = 'USA603'
         and lote = 'TGVG' and anulado_en is null) > 85 then
    v_foto := (select foto_path from wms_ot_cajas where orden_id = v_orden and lpn = 'LPN-101845' and sku = 'USA603'
                and lote = 'TGVG' and anulado_en is null order by creado_en desc, id desc limit 1);
    v_ids := (select array_agg(id order by id) from wms_ot_cajas
               where orden_id = v_orden and lpn = 'LPN-101845' and sku = 'USA603' and lote = 'TGVG'
                 and anulado_en is null and foto_path is not distinct from v_foto);
    if cardinality(v_ids) <> 85 then
      raise exception 'Se esperaban 85 cajas en el segundo registro y hay %: no se cambió nada', cardinality(v_ids);
    end if;
    update wms_ot_cajas set anulado_en = now(),
           anulado_motivo = 'Duplicado: USA603 TGVG registrado dos veces en el LPN-101845 (12:58 y 12:59)'
     where id = any(v_ids);
    insert into wms_ot_ajustes (orden_id, numero_ov, tipo, detalle, motivo, usuario)
    values (v_orden, c_ot, 'ANULAR_CAJAS', jsonb_build_object('cajas', to_jsonb(v_ids), 'lpn', 'LPN-101845', 'sku', 'USA603', 'lote', 'TGVG'),
            'USA603 TGVG registrado dos veces: se anula el segundo registro (85 cajas)', c_usuario);
    raise notice 'Anuladas % cajas duplicadas de USA603 TGVG en LPN-101845', cardinality(v_ids);
  else
    raise notice 'LPN-101845 ya no tiene el duplicado de USA603 TGVG';
  end if;

  -- 2) LPN-100850 → LPN-101850
  v_mover := (select array_agg(id order by id) from wms_ot_cajas
               where orden_id = v_orden and lpn = 'LPN-100850' and anulado_en is null);
  if v_mover is not null then
    if not exists (select 1 from wms_ot_pallets where orden_id = v_orden and lpn = 'LPN-101850') then
      raise exception 'El LPN-101850 no es un pallet de la %: no se cambió nada', c_ot;
    end if;
    update wms_ot_cajas set lpn = 'LPN-101850' where id = any(v_mover);
    insert into wms_ot_ajustes (orden_id, numero_ov, tipo, detalle, motivo, usuario)
    values (v_orden, c_ot, 'MOVER_CAJAS',
            jsonb_build_object('cajas', to_jsonb(v_mover), 'desde', jsonb_build_array('LPN-100850'), 'hacia', 'LPN-101850',
                               'pallets_vacios_eliminados', jsonb_build_array('LPN-100850')),
            'LPN-100850 era el número automático del script 132: las cajas están en el pallet LPN-101850', c_usuario);
    raise notice '% cajas pasaron de LPN-100850 a LPN-101850', cardinality(v_mover);
  end if;
  if not exists (select 1 from wms_ot_cajas where lpn = 'LPN-100850' and anulado_en is null) then
    delete from wms_ot_pallets where orden_id = v_orden and lpn = 'LPN-100850' and estado <> 'DESPACHADO';
  end if;
end $$;

-- Verificación (solo lectura): debe quedar LPN-101845 = 85 cajas / 4.080 UN y LPN-101850 = 57 cajas / 2.456 UN
-- select c.lpn, c.sku, c.lote, count(*) cajas, sum(c.unidades) un from wms_ot_cajas c
--  join netsuite_ordenes_venta o on o.id = c.orden_id
--  where o.numero_ov = 'OT-CCP-0003' and c.anulado_en is null group by 1, 2, 3 order by 1, 2, 3;
-- FIN 135
