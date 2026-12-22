-- =====================================================================
-- LUDIPEK WMS · 141 RECEPCIÓN OT EN CONCEPCIÓN: CORREGIR UN PALLET DESDE EL PC (22-12-2026)  (requiere 102)
--
-- Si el operador se equivocó al recibir un pallet de una OT en Concepción (unidades, lote, vencimiento, o lo
-- marcó como "no llegó"), en el PC (Recepción CCP › detalle de la OT) cada pallet recibido tiene "Corregir".
-- wms_corregir_recepcion_pallet_traslado(orden, lpn, lineas, motivo, observación, usuario), todo en una transacción:
--   1. Solo si el pallet sigue en el andén de Concepción (si ya se almacenó en un rack, se corrige con un ajuste)
--   2. Guarda una copia completa de lo anterior en wms_ot_ajustes (tipo CORREGIR_RECEPCION_CCP, con el motivo)
--   3. Revierte la recepción: kardex ANULA_RECEPCION_TRASLADO en negativo (el kardex no se borra), quita el
--      stock del andén y el detalle de la recepción de ese pallet
--   4. Si la OT ya estaba cerrada, vuelve a "Recibiendo" y la recepción se graba de nuevo con los datos corregidos
--      usando la MISMA función del celular (mismo LPN de Concepción): estado del pallet, diferencias, andén,
--      kardex y cierre automático de la OT quedan igual que una recepción normal.
-- Además, wms_recibir_pallet_traslado acepta reutilizar el LPN de Concepción SOLO durante una corrección
-- (el kardex del LPN anulado ya no lo bloquea). El celular no cambia.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

-- 1) wms_recibir_pallet_traslado: durante una corrección, el kardex anterior del mismo LPN no lo bloquea
do $$
declare
  v_def text;
  v_old text := 'or exists (select 1 from historial_movimientos where bodega = v_bodega and upper(lpn) = v_dest)';
  v_new text := 'or (exists (select 1 from historial_movimientos where bodega = v_bodega and upper(lpn) = v_dest) and v_dest is distinct from nullif(current_setting(''wms.lpn_correccion_ccp'', true), ''''))';
begin
  v_def := pg_get_functiondef('public.wms_recibir_pallet_traslado(bigint, text, jsonb, text, text, text)'::regprocedure);
  if position('wms.lpn_correccion_ccp' in v_def) > 0 then
    raise notice 'wms_recibir_pallet_traslado ya estaba preparada';
  elsif position(v_old in v_def) = 0 then
    raise exception 'No encontré el control del LPN en wms_recibir_pallet_traslado (¿falta el script 102?)';
  else
    execute replace(v_def, v_old, v_new);
  end if;
end $$;

-- 2) Corregir la recepción de un pallet
create or replace function public.wms_corregir_recepcion_pallet_traslado(
  p_orden_id bigint, p_lpn text, p_lineas jsonb, p_motivo text,
  p_observacion text default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  o record;
  t record;
  rr record;
  v_bodega constant text := 'Bodega Concepcion';
  v_usuario text := public.wms_contexto(p_usuario, 'wms_corregir_recepcion_pallet_traslado');
  v_lpn text := upper(btrim(coalesce(p_lpn, '')));
  v_dest text;
  v_estado text;
  v_copia jsonb;
  v_res jsonb;
  v_obs text;
begin
  if length(btrim(coalesce(p_motivo, ''))) < 4 then raise exception 'WMS: escriba el motivo de la corrección'; end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' then raise exception 'WMS: faltan las líneas corregidas'; end if;
  select * into o from netsuite_ordenes_venta where id = p_orden_id for update;
  if not found then raise exception 'WMS: la orden % no existe', p_orden_id; end if;
  if upper(o.numero_ov) not like 'OT-%' then raise exception 'WMS: % no es un traslado (OT)', o.numero_ov; end if;
  v_estado := upper(coalesce(o.estado_ns, o.estado));
  if v_estado not in ('RECEPCION_CCP_EN_PROCESO', 'RECIBIDO_CCP', 'RECIBIDO_CCP_CON_DIFERENCIAS') then
    raise exception 'WMS: la OT % está % y su recepción no se puede corregir', o.numero_ov, v_estado;
  end if;

  select * into t from wms_recepcion_traslados_ccp where orden_id = o.id and upper(lpn) = v_lpn for update;
  if not found or t.estado not in ('RECIBIDO_CCP', 'RECIBIDO_CON_DIFERENCIAS', 'NO_LLEGO') then
    raise exception 'WMS: el pallet % de la % no está recibido: recíbalo en el celular', v_lpn, o.numero_ov;
  end if;
  v_dest := upper(coalesce(nullif(btrim(t.lpn_destino), ''), t.lpn));

  -- Solo mientras siga en el andén
  if exists (select 1 from bodega_inventario_ubicacion where bodega = v_bodega and upper(lpn) = v_dest)
     or exists (select 1 from historial_movimientos where bodega = v_bodega and upper(lpn) = v_dest
                  and tipo_movimiento in ('ALMACENAMIENTO', 'ENVIO_MERMA'))
     or exists (select 1 from registro_recepcion where bodega = v_bodega and upper(lpn) = v_dest
                  and coalesce(estado_pallet, '') in ('ALMACENADO', 'CERRADO_SIN_UBICAR')) then
    raise exception 'WMS: el pallet % ya se almacenó en Concepción. Corrija el stock con un conteo o ajuste de esa ubicación.', v_dest;
  end if;

  -- Copia de lo anterior (para el historial de la OT)
  v_copia := jsonb_build_object(
    'pallet', to_jsonb(t),
    'lineas', (select coalesce(jsonb_agg(to_jsonb(l)), '[]'::jsonb) from wms_recepcion_traslados_ccp_linea l where l.recepcion_lpn_id = t.id),
    'anden', (select coalesce(jsonb_agg(to_jsonb(r)), '[]'::jsonb) from registro_recepcion r
               where r.bodega = v_bodega and upper(r.lpn) = v_dest and r.documento_netsuite = o.numero_ov));

  -- Revertir: kardex en negativo + quitar el stock del andén y la recepción del pallet
  for rr in select * from registro_recepcion r
             where r.bodega = v_bodega and upper(r.lpn) = v_dest and r.documento_netsuite = o.numero_ov loop
    perform public.wms_kardex(v_bodega, 'ANULA_RECEPCION_TRASLADO (' || o.numero_ov || ')', v_dest, rr.sku, rr.lote,
            'ANDEN_TRANSITO', 'CORRECCION RECEPCION', -coalesce(rr.cajas, 0), -coalesce(rr.unidades_totales, 0));
  end loop;
  delete from registro_recepcion r where r.bodega = v_bodega and upper(r.lpn) = v_dest and r.documento_netsuite = o.numero_ov;
  delete from wms_recepcion_traslados_ccp_linea where recepcion_lpn_id = t.id;
  delete from wms_recepcion_traslados_ccp where id = t.id;

  if v_estado <> 'RECEPCION_CCP_EN_PROCESO' then
    perform public.wms_cambiar_estado_ov(o.id, 'RECEPCION_CCP_EN_PROCESO', v_usuario,
              left('Corrección de la recepción del pallet ' || v_lpn || ': ' || btrim(p_motivo), 500), true);
  end if;

  -- Grabar de nuevo con la misma función del celular (mismo LPN en Concepción)
  v_obs := coalesce(nullif(btrim(coalesce(p_observacion, '')), ''), 'Corregido en PC: ' || btrim(p_motivo));
  perform set_config('wms.lpn_correccion_ccp', v_dest, true);
  v_res := public.wms_recibir_pallet_traslado(o.id, v_lpn, p_lineas, v_usuario, v_obs, v_dest);
  perform set_config('wms.lpn_correccion_ccp', '', true);

  insert into wms_ot_ajustes (orden_id, numero_ov, tipo, detalle, motivo, usuario)
  values (o.id, o.numero_ov, 'CORREGIR_RECEPCION_CCP',
          jsonb_build_object('lpn', v_lpn, 'lpn_destino', v_dest, 'antes', v_copia, 'despues', v_res),
          btrim(p_motivo), v_usuario);
  return v_res || jsonb_build_object('corregido', true);
end $$;

revoke execute on function public.wms_corregir_recepcion_pallet_traslado(bigint, text, jsonb, text, text, text) from public, anon;
grant execute on function public.wms_corregir_recepcion_pallet_traslado(bigint, text, jsonb, text, text, text) to authenticated, service_role;
notify pgrst, 'reload schema';
commit;

-- Verificación (solo lectura): debe existir la función y el control del LPN preparado
-- select json_build_object(
--   'funcion', (select count(*) from pg_proc where proname = 'wms_corregir_recepcion_pallet_traslado'),
--   'recibir_preparada', position('wms.lpn_correccion_ccp' in pg_get_functiondef('public.wms_recibir_pallet_traslado(bigint, text, jsonb, text, text, text)'::regprocedure)) > 0);
-- FIN 141
