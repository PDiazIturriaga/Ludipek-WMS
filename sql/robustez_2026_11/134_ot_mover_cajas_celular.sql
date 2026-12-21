-- =====================================================================
-- LUDIPEK WMS · 134 PICKING OT: MOVER CAJAS ENTRE PALLETS DESDE EL CELULAR (21-12-2026)
--
-- En el celular (Picking OT), al tocar un pallet (abierto o cerrado) aparece "Mover cajas a otro pallet":
-- se elige el SKU / lote, cuántas cajas y el pallet de destino (otro pallet de la OT o una etiqueta LPN nueva
-- escaneada). Reemplaza a los scripts puntuales como el 132 y el 133.
-- Reglas:
--   · Solo mientras la OT está en picking (si ya terminó, se ajusta en el PC: Cargas › Mover a otro pallet).
--   · Un pallet despachado no se toca.
--   · LPN nuevo: misma validación que al abrir un pallet (no usado en otra OT ni con stock en una ubicación);
--     queda como pallet CERRADO de la OT (si hay que seguir llenándolo, se reabre).
--   · Si un pallet cerrado queda vacío, se elimina. El pallet abierto vacío se deja (se puede seguir pickeando).
--   · No cambia el stock ni lo pickeado: solo en qué pallet va cada caja. Queda registrado en los ajustes de la OT.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

create or replace function public.wms_ot_mover_cajas_picking(
  p_orden_id bigint, p_lpn_origen text, p_sku text, p_lote text, p_vencimiento text,
  p_cajas integer, p_lpn_destino text, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  o record;
  po record;
  v_origen text := upper(btrim(coalesce(p_lpn_origen, '')));
  v_dest text := upper(regexp_replace(coalesce(p_lpn_destino, ''), '\s+', '', 'g'));
  v_est text;
  v_ids bigint[];
  v_nuevo boolean := false;
  v_otra text;
  v_usuario text;
  v_borrado boolean := false;
begin
  select * into o from netsuite_ordenes_venta where id = p_orden_id for update;
  if not found then raise exception 'WMS: la orden % no existe', p_orden_id; end if;
  if not public.wms_es_ot_traslado(o.numero_ov) then
    raise exception 'WMS: % no es una OT de traslado', o.numero_ov;
  end if;
  v_est := upper(coalesce(o.estado_ns, o.estado, ''));
  if v_est = 'LISTA_PARA_CARGA' then
    raise exception 'WMS: la % ya terminó el picking: muévalas en el PC (Cargas › Mover a otro pallet).', o.numero_ov;
  elsif v_est not like '%PICKING%' then
    raise exception 'WMS: la % está %: ya no se pueden mover cajas.', o.numero_ov, coalesce(o.estado_ns, o.estado);
  end if;
  if coalesce(p_cajas, 0) <= 0 then raise exception 'WMS: indique cuántas cajas mover'; end if;

  select * into po from wms_ot_pallets where orden_id = p_orden_id and upper(lpn) = v_origen for update;
  if not found then raise exception 'WMS: el % no es un pallet de la %', v_origen, o.numero_ov; end if;
  if po.estado = 'DESPACHADO' then raise exception 'WMS: el % ya fue despachado', po.lpn; end if;

  -- Normalizar el LPN de destino (mismos formatos que al abrir un pallet)
  if v_dest ~ '^LPN-?CCP-?\d+$' then
    v_dest := 'LPN-CCP-' || lpad(substring(v_dest from '(\d+)$')::bigint::text, 4, '0');
  else
    if v_dest ~ '^\d+$' then v_dest := 'LPN-' || v_dest; end if;
    v_dest := regexp_replace(v_dest, '^LPN-?(\d+)$', 'LPN-\1');
  end if;
  if v_dest !~ '^LPN-\d+$' and v_dest !~ '^LPN-CCP-\d{4,}$' then
    raise exception 'WMS: % no es una etiqueta LPN', coalesce(nullif(p_lpn_destino, ''), '(vacío)');
  end if;
  if v_dest = po.lpn then raise exception 'WMS: el pallet de destino es el mismo de origen'; end if;

  -- Cajas a mover: las últimas pickeadas de ese SKU / lote / vencimiento en el pallet de origen
  v_ids := (select array_agg(id) from (
              select c.id from wms_ot_cajas c
               where c.orden_id = p_orden_id and c.lpn = po.lpn and c.anulado_en is null
                 and upper(c.sku) = upper(btrim(coalesce(p_sku, '')))
                 and coalesce(upper(btrim(c.lote)), '') = coalesce(upper(btrim(p_lote)), '')
                 and coalesce(btrim(c.fecha_vencimiento_cl), '') = coalesce(btrim(p_vencimiento), '')
               order by c.id desc limit p_cajas) x);
  if v_ids is null then raise exception 'WMS: el % no tiene cajas de % lote %', po.lpn, p_sku, coalesce(p_lote, 'S/L'); end if;
  if cardinality(v_ids) < p_cajas then
    raise exception 'WMS: el % tiene solo % caja(s) de % lote %', po.lpn, cardinality(v_ids), p_sku, coalesce(p_lote, 'S/L');
  end if;

  begin
    v_usuario := public.wms_usuario_efectivo(p_usuario);
  exception when others then
    v_usuario := upper(btrim(coalesce(p_usuario, '')));
  end;

  -- Destino: pallet de la OT o etiqueta nueva
  if exists (select 1 from wms_ot_pallets where orden_id = p_orden_id and upper(lpn) = v_dest) then
    if exists (select 1 from wms_ot_pallets where orden_id = p_orden_id and upper(lpn) = v_dest and estado = 'DESPACHADO') then
      raise exception 'WMS: el % ya fue despachado', v_dest;
    end if;
  else
    v_otra := (select numero_ov from wms_ot_pallets where upper(lpn) = v_dest limit 1);
    if v_otra is not null then
      raise exception 'WMS: el % ya se usó en la %. Use otra etiqueta.', v_dest, v_otra;
    end if;
    if exists (select 1 from bodega_inventario_ubicacion b where upper(b.lpn) = v_dest and coalesce(b.cantidad_unidades, 0) > 0) then
      raise exception 'WMS: el % tiene stock guardado en una ubicación. Use otra etiqueta.', v_dest;
    end if;
    insert into wms_ot_pallets (orden_id, numero_ov, bodega, lpn, estado, usuario, cerrado_en)
    values (p_orden_id, o.numero_ov, coalesce(o.bodega, 'Bodega Santiago'), v_dest, 'CERRADO', nullif(v_usuario, ''), now());
    v_nuevo := true;
  end if;

  update wms_ot_cajas set lpn = v_dest where id = any(v_ids);

  -- Pallet cerrado que quedó vacío: se elimina
  if po.estado = 'CERRADO' and not exists (select 1 from wms_ot_cajas where lpn = po.lpn and anulado_en is null) then
    delete from wms_ot_pallets where id = po.id;
    v_borrado := true;
  end if;

  insert into wms_ot_ajustes (orden_id, numero_ov, tipo, detalle, motivo, usuario)
  values (o.id, o.numero_ov, 'MOVER_CAJAS',
          jsonb_build_object('cajas', to_jsonb(v_ids), 'desde', jsonb_build_array(po.lpn), 'hacia', v_dest,
                             'pallet_nuevo', v_nuevo, 'sku', p_sku, 'lote', p_lote, 'origen', 'CELULAR',
                             'pallets_vacios_eliminados', case when v_borrado then jsonb_build_array(po.lpn) else '[]'::jsonb end),
          'Movidas desde el celular durante el picking', nullif(v_usuario, ''));
  return jsonb_build_object('movidas', cardinality(v_ids), 'lpn_origen', po.lpn, 'lpn_destino', v_dest,
                            'nuevo', v_nuevo, 'origen_eliminado', v_borrado);
end $$;

grant execute on function public.wms_ot_mover_cajas_picking(bigint, text, text, text, text, integer, text, text)
  to anon, authenticated, service_role;
notify pgrst, 'reload schema';
commit;
-- FIN 134
