-- =====================================================================
-- LUDIPEK WMS · 90 OT A CONCEPCIÓN: EL PALLET SE ABRE ESCANEANDO SU LPN Y LA FOTO ES OBLIGATORIA
--
-- Antes (script 38) el WMS generaba solo un LPN nuevo cada vez que se abría la OT o se cerraba un pallet.
-- Ahora:
--   · El operador ESCANEA la etiqueta LPN (pre-impresa desde el WMS) que va a usar. Nada se genera solo.
--   · El LPN debe tener formato LPN-<número> y no estar en uso (ni en otra OT ni con stock en una ubicación).
--   · Si la OT ya tiene un pallet abierto VACÍO, el LPN escaneado lo reemplaza; si tiene cajas, hay que cerrarlo antes.
--   · Toda caja registrada exige la foto de la fecha.
-- Cambia solo: wms_ot_estado, wms_ot_registrar_caja, wms_ot_cerrar_pallet (+ nuevas wms_ot_pallet_actual y
-- wms_ot_abrir_pallet). wms_cerrar_picking_ot, cargas y recepción en Concepción no cambian.
-- IMPORTANTE: ejecutar DESPUÉS de publicar la app 2026.12.04.1 y luego subir version_minima_rf a esa versión
-- (las apps anteriores no tienen el escaneo del LPN).
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

-- Pallet abierto de la OT, sin crear ninguno (null si no hay)
create or replace function public.wms_ot_pallet_actual(p_orden_id bigint)
returns text language sql stable security definer set search_path = public as $$
  select lpn from wms_ot_pallets where orden_id = p_orden_id and estado = 'ABIERTO' order by id desc limit 1;
$$;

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

-- Estado de la OT para el celular: ya NO abre un pallet solo (lpn_abierto = null hasta que se escanee)
create or replace function public.wms_ot_estado(p_orden_id bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_lpn text := public.wms_ot_pallet_actual(p_orden_id);
begin
  return jsonb_build_object(
    'lpn_abierto', v_lpn,
    'pallets', coalesce((
      select jsonb_agg(jsonb_build_object(
               'lpn', p.lpn, 'estado', p.estado,
               'cajas', (select count(*) from wms_ot_cajas c where c.lpn = p.lpn and c.anulado_en is null),
               'unidades', (select coalesce(sum(c.unidades), 0) from wms_ot_cajas c where c.lpn = p.lpn and c.anulado_en is null),
               'lineas', coalesce((select jsonb_agg(jsonb_build_object('sku', z.sku, 'lote', z.lote,
                                                     'fecha_vencimiento_cl', z.venc, 'unidades_totales', z.un, 'cajas', z.n) order by z.sku)
                                    from (select c.sku, c.lote, c.fecha_vencimiento_cl venc, sum(c.unidades) un, count(*) n
                                            from wms_ot_cajas c where c.lpn = p.lpn and c.anulado_en is null
                                           group by 1, 2, 3) z), '[]'::jsonb))
             order by p.id)
        from wms_ot_pallets p where p.orden_id = p_orden_id), '[]'::jsonb));
end $$;

-- Caja pickeada al pallet abierto: exige pallet escaneado y foto de la fecha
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

-- Cerrar el pallet abierto (ya no abre otro: el siguiente se abre escaneando su LPN)
create or replace function public.wms_ot_cerrar_pallet(p_orden_id bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_lpn text;
  v_est jsonb;
begin
  select lpn into v_lpn from wms_ot_pallets where orden_id = p_orden_id and estado = 'ABIERTO' order by id desc limit 1;
  if v_lpn is null or not exists (select 1 from wms_ot_cajas where lpn = v_lpn and anulado_en is null) then
    raise exception 'WMS: el pallet actual está vacío; pickee al menos una caja antes de cerrarlo.';
  end if;
  update wms_ot_pallets set estado = 'CERRADO', cerrado_en = now() where lpn = v_lpn;
  v_est := public.wms_ot_estado(p_orden_id, p_usuario);
  return jsonb_build_object('lpn_cerrado', v_lpn, 'lpn_nuevo', null,
                            'pallet', (select x from jsonb_array_elements(v_est -> 'pallets') x where x ->> 'lpn' = v_lpn));
end $$;

revoke execute on function public.wms_ot_pallet_actual(bigint), public.wms_ot_abrir_pallet(bigint, text, text) from public;
grant execute on function public.wms_ot_pallet_actual(bigint), public.wms_ot_abrir_pallet(bigint, text, text),
  public.wms_ot_estado(bigint, text), public.wms_ot_registrar_caja(bigint, bigint, text, text, integer, text, text, text, text),
  public.wms_ot_cerrar_pallet(bigint, text)
  to anon, authenticated, service_role;

commit;
-- FIN 90
