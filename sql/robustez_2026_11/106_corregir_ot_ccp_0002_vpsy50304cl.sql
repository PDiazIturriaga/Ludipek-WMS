-- =====================================================================
-- LUDIPEK WMS · 106 CORRECCIÓN PUNTUAL: OT-CCP-0002 · LPN-101532 · VPSY50304CL
-- En Concepción se registró por error 51 UN del lote 59279 (30-06-2028) como FALTANTE.
-- Llegó completo y conforme: 54 UN del lote 59208 (31-05-2028), igual a lo despachado.
-- Deja la línea CONFORME y corrige todo lo que generó esa línea:
--   1. Línea de la recepción (wms_recepcion_traslados_ccp_linea)
--   2. Cabecera del pallet (totales y detalle recibido) → el acta y el PC lo muestran bien
--   3. Stock en Concepción: andén (registro_recepcion) y ubicación si ya se almacenó (bodega_inventario_ubicacion)
--   4. Kardex (inmutable): ajustes que anulan lo recibido por error y registran lo que llegó, más una nota.
-- Revisa antes que todo esté como se espera: si algo no calza, no cambia nada (rollback).
-- =====================================================================
begin;

do $$
declare
  c_ot   constant text := 'OT-CCP-0002';
  c_lpn  constant text := 'LPN-101532';
  c_sku  constant text := 'VPSY50304CL';
  c_lote_mal  constant text := '59279';
  c_unid_mal  constant int  := 51;
  c_bod  constant text := 'Bodega Concepcion';
  cab record; lin record;
  v_dest text; v_mult int; v_lote text; v_venc date; v_unid int; v_cajas int;
  n_rr int; n_inv int;
begin
  perform set_config('wms.usuario', 'CORRECCION_PDIAZ', true);

  select * into cab from wms_recepcion_traslados_ccp where numero_ot = c_ot and upper(lpn) = c_lpn for update;
  if not found then raise exception 'No encuentro la recepción de % en %', c_lpn, c_ot; end if;
  v_dest := upper(coalesce(cab.lpn_destino, cab.lpn));

  select * into lin from wms_recepcion_traslados_ccp_linea
   where recepcion_lpn_id = cab.id and upper(sku) = c_sku and detalle_orden_id is not null for update;
  if not found then raise exception 'No encuentro la línea % en el pallet %', c_sku, c_lpn; end if;
  if lin.unidades_recibidas <> c_unid_mal or lin.lote_recibido <> c_lote_mal or lin.resultado <> 'FALTANTE' then
    raise exception 'La línea no está como se esperaba (recibido %, lote %, resultado %). No se cambió nada.',
      lin.unidades_recibidas, lin.lote_recibido, lin.resultado;
  end if;

  -- Lo correcto = lo despachado
  v_lote := lin.lote_despachado;
  v_venc := lin.vencimiento_despachado;
  v_unid := lin.unidades_despachadas;
  select greatest(coalesce(max(multiplo_aplicado), 1), 1) into v_mult
    from registro_recepcion where bodega = c_bod and upper(lpn) = v_dest and upper(sku) = c_sku;
  v_cajas := v_unid / v_mult;

  -- 1. Línea
  update wms_recepcion_traslados_ccp_linea
     set lote_recibido = v_lote, vencimiento_recibido = v_venc, unidades_recibidas = v_unid,
         cajas_recibidas = v_cajas, resultado = 'CONFORME', observacion = null, partes_recibidas = null, updated_at = now()
   where id = lin.id;

  -- 2. Cabecera: totales, detalle recibido y estado (sigue con diferencias si quedan otras líneas)
  update wms_recepcion_traslados_ccp t
     set total_unidades_recibidas = t.total_unidades_recibidas + (v_unid - c_unid_mal),
         unidades_diferencia = greatest(t.unidades_diferencia - abs(v_unid - c_unid_mal), 0),
         detalle_recibido = (select jsonb_agg(case when upper(e->>'sku') = c_sku and e->>'lote' = c_lote_mal
                                                   then e || jsonb_build_object('lote', v_lote,
                                                          'fecha_vencimiento_cl', public.wms_fecha_cl(v_venc),
                                                          'unidades_totales', v_unid, 'resultado', 'CONFORME')
                                                   else e end)
                               from jsonb_array_elements(t.detalle_recibido) e),
         estado = case when exists (select 1 from wms_recepcion_traslados_ccp_linea l
                                     where l.recepcion_lpn_id = t.id and l.resultado <> 'CONFORME')
                       then 'RECIBIDO_CON_DIFERENCIAS' else 'RECIBIDO_CCP' end,
         updated_at = now()
   where t.id = cab.id;

  -- 3a. Stock en el andén (registro de la recepción)
  update registro_recepcion
     set lote = v_lote, fecha_vencimiento_cl = public.wms_fecha_cl(v_venc), fecha_vencimiento = v_venc,
         unidades_totales = v_unid, cajas = v_unid / v_mult, unidades_sueltas = v_unid % v_mult
   where bodega = c_bod and upper(lpn) = v_dest and upper(sku) = c_sku and lote = c_lote_mal and unidades_totales = c_unid_mal;
  get diagnostics n_rr = row_count;
  if n_rr <> 1 then raise exception 'Esperaba 1 registro de recepción a corregir y hay %. No se cambió nada.', n_rr; end if;

  -- 3b. Stock ya almacenado en una ubicación (si el pallet ya se guardó)
  update bodega_inventario_ubicacion
     set lote = v_lote, fecha_vencimiento_cl = public.wms_fecha_cl(v_venc), fecha_vencimiento = v_venc,
         cantidad_unidades = cantidad_unidades + (v_unid - c_unid_mal),
         cajas = (cantidad_unidades + (v_unid - c_unid_mal)) / v_mult, updated_at = now()
   where bodega = c_bod and upper(coalesce(lpn, lpn_origen)) = v_dest and upper(sku) = c_sku and lote = c_lote_mal;
  get diagnostics n_inv = row_count;
  if n_inv > 1 then raise exception 'El lote % de % está en % ubicaciones: revisar a mano. No se cambió nada.', c_lote_mal, c_sku, n_inv; end if;

  -- 4. Kardex: no se modifica (es inmutable). Se registran ajustes que dejan constancia de la corrección:
  --    sale lo que se recibió por error (lote 59279, 51 UN) y entra lo que realmente llegó (lote 59208, 54 UN).
  perform public.wms_kardex(c_bod, 'AJUSTE_CORRECCION_TRASLADO_NEGATIVO (' || c_ot || ')', v_dest, c_sku, c_lote_mal,
          'RECIBIDO POR ERROR ' || c_unid_mal || ' UN LOTE ' || c_lote_mal, 'ANULADO', c_unid_mal / v_mult, c_unid_mal);
  perform public.wms_kardex(c_bod, 'AJUSTE_CORRECCION_TRASLADO_POSITIVO (' || c_ot || ')', v_dest, c_sku, v_lote,
          'CORRECCION RECEPCION', 'LLEGÓ CONFORME ' || v_unid || ' UN LOTE ' || v_lote, v_unid / v_mult, v_unid);
  perform public.wms_kardex(c_bod, 'CORRECCION_RECEPCION_TRASLADO (' || c_ot || ')', v_dest, c_sku, v_lote,
          'ERA FALTANTE ' || (v_unid - c_unid_mal) || ' UN (LOTE ' || c_lote_mal || ')',
          'QUEDA CONFORME: SE ANULA LA DIFERENCIA DE TRASLADO', 0, 0);

  raise notice 'Listo: línea CONFORME (% UN, lote %, vence %). Andén: % registro, ubicación: % registro, kardex: 3 ajustes',
    v_unid, v_lote, public.wms_fecha_cl(v_venc), n_rr, n_inv;
end $$;

-- Cómo queda
select l.sku, l.lote_despachado, l.unidades_despachadas, l.lote_recibido, l.vencimiento_recibido, l.unidades_recibidas, l.resultado,
       t.estado as estado_pallet, t.total_unidades_despachadas, t.total_unidades_recibidas, t.unidades_diferencia
  from wms_recepcion_traslados_ccp t
  join wms_recepcion_traslados_ccp_linea l on l.recepcion_lpn_id = t.id
 where t.numero_ot = 'OT-CCP-0002' and upper(t.lpn) = 'LPN-101532' and upper(l.sku) = 'VPSY50304CL';

commit;
