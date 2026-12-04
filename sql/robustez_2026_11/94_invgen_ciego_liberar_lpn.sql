-- =====================================================================
-- LUDIPEK WMS · 94 INVENTARIO GENERAL CIEGO + LIBERAR LPN VACÍO EN LA OT
--
-- A) wms_invgen_registrar (inventario general):
--    · Conteo ciego: el celular ya no muestra qué hay en la ubicación ni pide motivo cuando aparece algo que el WMS
--      no tenía. La línea queda igual marcada como hallazgo, con motivo "CONTEO CIEGO: …".
--    · Cajas → unidades con la caja de la maestra (wms_maestra_caja: fila CAJA o la de mayor múltiplo). Antes tomaba
--      una fila cualquiera del SKU (UNIDAD, DISPLAY o CAJA) y podía multiplicar mal.
--    Todo lo demás de la función queda igual (reconteos, firmas, estados).
-- B) wms_ot_liberar_pallet: en el picking de OT, suelta el pallet ABIERTO que no tiene cajas (por ejemplo si se
--    escaneó una etiqueta y se salió del sistema). El LPN queda libre para usarse de nuevo. Queda en wms_ot_ajustes.
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

-- A) Registrar conteo del inventario general
create or replace function public.wms_invgen_registrar(p_tarea bigint, p_lineas jsonb, p_vacia boolean default false,
                                                       p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.wms_contexto(p_usuario, 'RF');
  t record;
  r jsonb;
  v_sku text; v_lote text; v_mult int; v_unid int; v_cajas int; v_sueltas int; v_lpn text;
  v_firma text; v_sist text; v_estado text; v_resultado text; v_siguiente bigint; v_nuevo_asig text;
  v_hall boolean;
begin
  select * into t from wms_invgen_tareas where id = p_tarea for update;
  if not found then raise exception 'WMS: conteo % no existe', p_tarea; end if;
  if t.estado <> 'PENDIENTE' then
    raise exception 'WMS: % (%) ya fue contado', public.wms_invgen_cnt(t.id), t.ubicacion;
  end if;
  if not exists (select 1 from wms_invgen_eventos where id = t.evento_id and estado = 'CONTEO') then
    raise exception 'WMS: el inventario general no está en conteo';
  end if;
  if upper(coalesce(t.asignado_a, '')) <> v_usr and not public.wms_es_admin(v_usr) then
    raise exception 'WMS: % está asignada a %', t.ubicacion, coalesce(t.asignado_a, 'nadie (pida que se la asignen)');
  end if;
  if t.ronda > 1 and exists (select 1 from wms_invgen_tareas x where x.evento_id = t.evento_id and x.ubicacion = t.ubicacion
                                and x.ronda < t.ronda and upper(coalesce(x.contado_por, '')) = v_usr) then
    raise exception 'WMS: el reconteo de % lo debe hacer otro usuario', t.ubicacion;
  end if;
  if not coalesce(p_vacia, false) and jsonb_array_length(coalesce(p_lineas, '[]'::jsonb)) = 0 then
    raise exception 'WMS: ingrese lo contado o marque la ubicación como VACÍA';
  end if;

  delete from wms_invgen_conteos where tarea_id = p_tarea;
  if not coalesce(p_vacia, false) then
    for r in select * from jsonb_array_elements(p_lineas) loop
      v_sku := public.wms_normalizar_sku(r->>'sku');
      if v_sku = '' then raise exception 'WMS: falta el SKU en una línea'; end if;
      v_lote := public.wms_invgen_lote(r->>'lote');
      v_lpn := case when t.tipo = 'PICKING' then null else nullif(upper(btrim(coalesce(r->>'lpn', ''))), '') end;
      -- Unidades por caja con la regla única de la maestra (fila CAJA o la de mayor múltiplo), no una fila cualquiera
      select c.mult_caja into v_mult from public.wms_maestra_caja(array[v_sku]) c limit 1;
      v_mult := greatest(coalesce(v_mult, 1), 1);
      v_cajas := greatest(coalesce((r->>'cajas')::int, 0), 0);
      v_sueltas := greatest(coalesce((r->>'sueltas')::int, 0), 0);
      v_unid := v_cajas * v_mult + v_sueltas;
      if v_unid <= 0 then raise exception 'WMS: la línea de % no tiene cantidad', v_sku; end if;
      v_hall := not exists (select 1 from wms_invgen_foto_wms f where f.evento_id = t.evento_id and f.ubicacion = t.ubicacion
                               and f.sku = v_sku and (v_lpn is null or upper(coalesce(f.lpn, '')) = v_lpn));
      -- Conteo ciego: el celular ya no sabe qué había, así que el motivo no se pide; el hallazgo queda marcado igual
      if v_hall and coalesce(btrim(r->>'motivo'), '') = '' then
        r := r || jsonb_build_object('motivo', 'CONTEO CIEGO: no estaba en esta ubicación según el WMS');
      end if;
      insert into wms_invgen_conteos (tarea_id, evento_id, ubicacion, lpn, sku, lote, vencimiento, cajas, sueltas, unidades,
                                      hallazgo, motivo, usuario)
      values (p_tarea, t.evento_id, t.ubicacion, v_lpn, v_sku, v_lote,
              coalesce(public.wms_fecha_desde_texto(r->>'vencimiento'),   -- sin fecha: la que el WMS tenía para ese SKU + lote
                       (select min(f.vencimiento) from wms_invgen_foto_wms f where f.evento_id = t.evento_id and f.sku = v_sku and f.lote = v_lote)),
              v_cajas, v_sueltas, v_unid, v_hall, nullif(btrim(coalesce(r->>'motivo', '')), ''), v_usr);
    end loop;
  end if;

  v_resultado := case when coalesce(p_vacia, false) then 'VACIA' else 'CON_STOCK' end;
  v_firma := public.wms_invgen_firma_tarea(p_tarea);
  v_sist := public.wms_invgen_firma_sistema(t.evento_id, t.ubicacion, t.tipo);

  if v_firma = v_sist then
    v_estado := 'OK';
  elsif exists (select 1 from wms_invgen_tareas x where x.evento_id = t.evento_id and x.ubicacion = t.ubicacion
                   and x.ronda < t.ronda and x.estado = 'DIFERENCIA' and public.wms_invgen_firma_tarea(x.id) = v_firma) then
    v_estado := 'CONFIRMADA';        -- dos conteos coinciden entre sí: la diferencia es real
  elsif t.ronda >= 3 then
    v_estado := 'CONFIRMADA';        -- tercer conteo (supervisor): vale este
  else
    v_estado := 'DIFERENCIA';
  end if;

  update wms_invgen_tareas set estado = v_estado, resultado = v_resultado, contado_por = v_usr, contado_en = now()
   where id = p_tarea;

  if v_estado = 'DIFERENCIA' then
    -- Reconteo automático por OTRO usuario: el del evento con menos pendientes que no haya contado esta ubicación
    select a.usuario into v_nuevo_asig
      from (select distinct usuario from wms_invgen_asignaciones where evento_id = t.evento_id) a
     where upper(a.usuario) <> v_usr
       and not exists (select 1 from wms_invgen_tareas x where x.evento_id = t.evento_id and x.ubicacion = t.ubicacion
                          and upper(coalesce(x.contado_por, '')) = upper(a.usuario))
     order by (select count(*) from wms_invgen_tareas p where p.evento_id = t.evento_id and p.estado = 'PENDIENTE'
                and upper(coalesce(p.asignado_a, '')) = upper(a.usuario)), a.usuario
     limit 1;
    insert into wms_invgen_tareas (evento_id, ubicacion, tipo, pasillo, ronda, asignado_a)
    values (t.evento_id, t.ubicacion, t.tipo, t.pasillo, t.ronda + 1, v_nuevo_asig)
    returning id into v_siguiente;
    update wms_invgen_ubicaciones set estado = 'EN_RECONTEO' where evento_id = t.evento_id and ubicacion = t.ubicacion;
  else
    update wms_invgen_ubicaciones set estado = case when v_estado = 'OK' then 'OK' else 'DIFERENCIA' end, tarea_final = p_tarea
     where evento_id = t.evento_id and ubicacion = t.ubicacion;
  end if;

  -- El celular solo sabe si quedó cerrada o si va a reconteo (sin cantidades)
  return jsonb_build_object('conteo', public.wms_invgen_cnt(p_tarea), 'ubicacion', t.ubicacion,
                            'estado', case when v_estado = 'DIFERENCIA' then 'RECONTEO' else 'REGISTRADO' end,
                            'reconteo', case when v_siguiente is null then null else public.wms_invgen_cnt(v_siguiente) end,
                            'reconteo_asignado_a', v_nuevo_asig);
end $$;

-- ---------------------------------------------------------------------
-- B) Liberar el pallet abierto sin cajas de una OT
-- ---------------------------------------------------------------------
create or replace function public.wms_ot_liberar_pallet(p_orden_id bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  o record;
  v_lpn text;
  v_cajas int;
  v_usr text;
begin
  select * into o from netsuite_ordenes_venta where id = p_orden_id for update;
  if not found then raise exception 'WMS: la orden % no existe', p_orden_id; end if;
  if not public.wms_es_ot_traslado(o.numero_ov) then
    raise exception 'WMS: % no es una OT de traslado', o.numero_ov;
  end if;
  v_lpn := public.wms_ot_pallet_actual(p_orden_id);
  if v_lpn is null then
    return jsonb_build_object('lpn', null, 'liberado', false);
  end if;
  select count(*) into v_cajas from wms_ot_cajas where lpn = v_lpn and orden_id = p_orden_id and anulado_en is null;
  if v_cajas > 0 then
    raise exception 'WMS: el pallet % ya tiene % caja(s): ciérrelo en vez de cambiarlo.', v_lpn, v_cajas;
  end if;
  begin
    v_usr := public.wms_usuario_efectivo(p_usuario);
  exception when others then
    v_usr := upper(btrim(coalesce(p_usuario, '')));
  end;
  delete from wms_ot_pallets where lpn = v_lpn and orden_id = p_orden_id and estado = 'ABIERTO';
  insert into wms_ot_ajustes (orden_id, numero_ov, tipo, detalle, motivo, usuario)
  values (p_orden_id, o.numero_ov, 'LIBERAR_LPN', jsonb_build_object('lpn', v_lpn),
          'Pallet sin cajas liberado desde el celular', nullif(v_usr, ''));
  return jsonb_build_object('lpn', v_lpn, 'liberado', true);
end $$;

grant execute on function public.wms_ot_liberar_pallet(bigint, text) to anon, authenticated, service_role;

commit;
-- FIN 94
