-- =====================================================================
-- LUDIPEK WMS · 131 PICKING OT: REABRIR UN PALLET CERRADO PARA AGREGAR CAJAS (21-12-2026)
--
-- En el celular (Picking OT), al tocar un pallet cerrado aparece "Reabrir para agregar cajas".
-- Reglas:
--   · Solo mientras la OT está en picking. Si ya se terminó el picking (lista para carga), primero en el PC:
--     Cargas › Reabrir a picking (como siempre) y después se reabre el pallet en el celular.
--   · Si hay otro pallet abierto con cajas, hay que cerrarlo antes (un solo pallet abierto a la vez).
--     Si el abierto está vacío, se descarta solo.
--   · Un pallet despachado no se reabre.
--   · Queda registro en los ajustes de la OT (quién y cuándo). Si el pallet tenía revisión de packing, se avisa:
--     conviene revisarlo de nuevo.
-- No cambia nada más. Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

create or replace function public.wms_ot_reabrir_pallet(p_orden_id bigint, p_lpn text, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  o record;
  p record;
  v_lpn text := upper(regexp_replace(coalesce(p_lpn, ''), '\s+', '', 'g'));
  v_est text;
  v_actual text;
  v_usuario text;
  v_rev boolean;
begin
  select * into o from netsuite_ordenes_venta where id = p_orden_id for update;
  if not found then raise exception 'WMS: la orden % no existe', p_orden_id; end if;
  if not public.wms_es_ot_traslado(o.numero_ov) then
    raise exception 'WMS: % no es una OT de traslado', o.numero_ov;
  end if;
  v_est := upper(coalesce(o.estado_ns, o.estado, ''));
  if v_est = 'LISTA_PARA_CARGA' then
    raise exception 'WMS: la % ya terminó el picking. Pida en el PC: Cargas › Reabrir a picking, y después reabra el pallet aquí.', o.numero_ov;
  elsif v_est not like '%PICKING%' then
    raise exception 'WMS: la % está %: ya no se pueden agregar cajas.', o.numero_ov, coalesce(o.estado_ns, o.estado);
  end if;

  select * into p from wms_ot_pallets where orden_id = p_orden_id and upper(lpn) = v_lpn for update;
  if not found then raise exception 'WMS: el % no es un pallet de la %', v_lpn, o.numero_ov; end if;
  if p.estado = 'ABIERTO' then
    return jsonb_build_object('lpn', p.lpn, 'reabierto', false, 'mensaje', 'El pallet ' || p.lpn || ' ya está abierto.');
  end if;
  if p.estado = 'DESPACHADO' then
    raise exception 'WMS: el % ya fue despachado: no se puede reabrir.', p.lpn;
  end if;

  -- Un solo pallet abierto a la vez
  v_actual := public.wms_ot_pallet_actual(p_orden_id);
  if v_actual is not null and v_actual <> p.lpn then
    if exists (select 1 from wms_ot_cajas c where c.lpn = v_actual and c.anulado_en is null) then
      raise exception 'WMS: el pallet % está abierto con cajas. Ciérrelo antes de reabrir el %.', v_actual, p.lpn;
    end if;
    delete from wms_ot_pallets where lpn = v_actual and orden_id = p_orden_id and estado = 'ABIERTO';
  end if;

  update wms_ot_pallets set estado = 'ABIERTO', cerrado_en = null where id = p.id;

  begin
    v_usuario := public.wms_usuario_efectivo(p_usuario);
  exception when others then
    v_usuario := upper(btrim(coalesce(p_usuario, '')));
  end;
  v_rev := exists (select 1 from wms_ot_revisiones r where r.orden_id = p_orden_id and upper(r.lpn) = p.lpn);
  insert into wms_ot_ajustes (orden_id, numero_ov, tipo, detalle, motivo, usuario)
  values (o.id, o.numero_ov, 'REABRIR_PALLET',
          jsonb_build_object('lpn', p.lpn, 'cerrado_en', p.cerrado_en, 'tenia_revision', v_rev,
                             'pallet_vacio_descartado', case when v_actual is not null and v_actual <> p.lpn then v_actual end),
          'Reabierto desde el celular para agregar cajas', nullif(v_usuario, ''));
  return jsonb_build_object('lpn', p.lpn, 'reabierto', true, 'tenia_revision', v_rev,
    'mensaje', 'Pallet ' || p.lpn || ' reabierto. Agregue las cajas y vuelva a cerrarlo'
               || case when v_rev then ' (tenía revisión de packing: revíselo de nuevo).' else '.' end);
end $$;

grant execute on function public.wms_ot_reabrir_pallet(bigint, text, text) to anon, authenticated, service_role;
notify pgrst, 'reload schema';
commit;
-- FIN 131
