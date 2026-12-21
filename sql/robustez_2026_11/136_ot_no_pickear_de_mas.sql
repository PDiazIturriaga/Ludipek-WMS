-- =====================================================================
-- LUDIPEK WMS · 136 PICKING OT: NO SE PUEDE REGISTRAR MÁS DE LO PEDIDO (21-12-2026)
--
-- Caso OT-CCP-0003: el USA603 se registró dos veces (175 cajas para una línea de 90). El servidor aceptaba cajas
-- aunque la línea ya estuviera completa. Desde este script, si la línea ya tiene pickeado lo pedido, la caja se
-- rechaza con el aviso "ya está completo". La última caja que completa la línea se acepta aunque pase un poco
-- (por ejemplo, pedido que no es múltiplo de la caja). Para enviar más de lo pedido: en el PC, Gestión de OT ›
-- Sumar Excel a esta OT (como siempre).
-- Es la misma función del script 90 con esa validación agregada. Se puede ejecutar más de una vez.
-- =====================================================================
begin;

create or replace function public.wms_ot_registrar_caja(
  p_orden_id bigint, p_id_detalle bigint, p_lote text, p_vencimiento text, p_unidades integer,
  p_fecha_leida text default null, p_foto_path text default null, p_ubicacion text default null,
  p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  o record;
  d record;
  v_lpn text;
  v_id bigint;
  v_usuario text;
  v_ya int;
begin
  select * into o from netsuite_ordenes_venta where id = p_orden_id;
  if not found then raise exception 'WMS: la orden % no existe', p_orden_id; end if;
  select * into d from netsuite_detalle_ov where id = p_id_detalle and orden_id = p_orden_id;
  if not found then raise exception 'WMS: la línea % no es de la orden %', p_id_detalle, o.numero_ov; end if;
  if coalesce(p_unidades, 0) <= 0 then raise exception 'WMS: unidades inválidas'; end if;
  if nullif(btrim(coalesce(p_foto_path, '')), '') is null then
    raise exception 'WMS: falta la foto de la fecha de la caja. Tome la foto y confirme de nuevo.';
  end if;
  v_lpn := public.wms_ot_pallet_actual(p_orden_id);
  if v_lpn is null then
    raise exception 'WMS: escanee primero la etiqueta LPN del pallet que va a armar.';
  end if;
  -- No pickear de más: la línea ya completa no acepta más cajas (una sola a la vez por línea)
  perform pg_advisory_xact_lock(hashtext('OTDET|' || p_id_detalle));
  v_ya := (select coalesce(sum(c.unidades), 0) from wms_ot_cajas c where c.id_detalle = d.id and c.anulado_en is null);
  if coalesce(d.cantidad_pedida, 0) > 0 and v_ya >= d.cantidad_pedida then
    raise exception 'WMS: % ya está completo en la % (% de % UN). Si hay que enviar más, súmelo en el PC: Gestión de OT › Sumar Excel.',
      upper(d.sku), o.numero_ov, v_ya, d.cantidad_pedida;
  end if;
  begin
    v_usuario := public.wms_usuario_efectivo(p_usuario);
  exception when others then
    v_usuario := upper(btrim(coalesce(p_usuario, '')));
  end;
  insert into wms_ot_cajas (orden_id, numero_ov, id_detalle, sku, lpn, lote, fecha_vencimiento_cl, fecha_leida, unidades,
                            foto_path, ubicacion, usuario, bodega)
  values (p_orden_id, o.numero_ov, p_id_detalle, upper(d.sku), v_lpn,
          coalesce(nullif(upper(btrim(p_lote)), ''), 'S/L'), nullif(btrim(coalesce(p_vencimiento, '')), ''),
          left(nullif(btrim(coalesce(p_fecha_leida, '')), ''), 40), p_unidades,
          left(nullif(btrim(coalesce(p_foto_path, '')), ''), 300), upper(nullif(btrim(coalesce(p_ubicacion, '')), '')),
          nullif(v_usuario, ''), coalesce(o.bodega, 'Bodega Santiago'))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'lpn', v_lpn);
end $$;

grant execute on function public.wms_ot_registrar_caja(bigint, bigint, text, text, integer, text, text, text, text)
  to anon, authenticated, service_role;
notify pgrst, 'reload schema';
commit;
-- FIN 136
