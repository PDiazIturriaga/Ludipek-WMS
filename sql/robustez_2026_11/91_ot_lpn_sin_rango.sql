-- =====================================================================
-- LUDIPEK WMS · 91 CORRIGE 90: ACEPTA LAS ETIQUETAS LPN YA IMPRESAS
--
-- El script 90 exigía que el LPN escaneado estuviera en wms_lpn_lotes (rangos impresos desde el WMS). Las
-- etiquetas en uso (LPN-100000 a LPN-101471) se imprimieron antes de ese registro, así que TODAS se rechazaban.
-- Se quita solo esa validación. Se mantiene: formato LPN-<número>, no usado en otra OT ni en un pallet cerrado,
-- y sin stock guardado en una ubicación.
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

-- Abrir el pallet con el LPN escaneado
create or replace function public.wms_ot_abrir_pallet(p_orden_id bigint, p_lpn text, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  o record;
  v_lpn text := upper(regexp_replace(coalesce(p_lpn, ''), '\s+', '', 'g'));
  v_num bigint;
  v_actual text;
  v_usuario text;
  v_bodega text;
  r record;
begin
  select * into o from netsuite_ordenes_venta where id = p_orden_id for update;
  if not found then raise exception 'WMS: la orden % no existe', p_orden_id; end if;
  if not public.wms_es_ot_traslado(o.numero_ov) then
    raise exception 'WMS: % no es una OT de traslado', o.numero_ov;
  end if;
  v_bodega := coalesce(o.bodega, 'Bodega Santiago');

  -- Formato: LPN-100805 (también se acepta 100805 o LPN100805)
  if v_lpn ~ '^\d+$' then v_lpn := 'LPN-' || v_lpn; end if;
  v_lpn := regexp_replace(v_lpn, '^LPN-?(\d+)$', 'LPN-\1');
  if v_lpn !~ '^LPN-\d+$' then
    raise exception 'WMS: % no es una etiqueta LPN. Escanee la etiqueta LPN del pallet.', coalesce(nullif(p_lpn, ''), '(vacío)');
  end if;
  v_num := substring(v_lpn from 5)::bigint;

  -- Ya es el pallet abierto de esta OT: nada que hacer
  v_actual := public.wms_ot_pallet_actual(p_orden_id);
  if v_actual = v_lpn then
    return jsonb_build_object('lpn', v_lpn, 'nuevo', false);
  end if;

  -- No puede estar usado en otra OT ni en un pallet cerrado de esta
  select p.numero_ov, p.estado into r from wms_ot_pallets p where p.lpn = v_lpn;
  if found then
    raise exception 'WMS: el % ya se usó en la % (pallet %). Use otra etiqueta.', v_lpn, r.numero_ov, lower(r.estado);
  end if;
  -- Ni con stock guardado en una ubicación
  if exists (select 1 from bodega_inventario_ubicacion b
              where upper(b.lpn) = v_lpn and coalesce(b.cantidad_unidades, 0) > 0) then
    raise exception 'WMS: el % tiene stock guardado en una ubicación. Use otra etiqueta.', v_lpn;
  end if;

  -- Pallet abierto con cajas: hay que cerrarlo antes. Vacío: se reemplaza.
  if v_actual is not null then
    if exists (select 1 from wms_ot_cajas c where c.lpn = v_actual and c.anulado_en is null) then
      raise exception 'WMS: el pallet % tiene cajas. Ciérrelo antes de escanear otro LPN.', v_actual;
    end if;
    delete from wms_ot_pallets where lpn = v_actual and orden_id = p_orden_id and estado = 'ABIERTO';
  end if;

  begin
    v_usuario := public.wms_usuario_efectivo(p_usuario);
  exception when others then
    v_usuario := upper(btrim(coalesce(p_usuario, '')));
  end;
  insert into wms_ot_pallets (orden_id, numero_ov, bodega, lpn, usuario)
  values (p_orden_id, o.numero_ov, v_bodega, v_lpn, nullif(v_usuario, ''));
  return jsonb_build_object('lpn', v_lpn, 'nuevo', true, 'reemplazo', v_actual);
end $$;

grant execute on function public.wms_ot_abrir_pallet(bigint, text, text) to anon, authenticated, service_role;

commit;
-- FIN 91
