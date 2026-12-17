-- =====================================================================
-- LUDIPEK WMS · 121 INVENTARIO GENERAL: EL RECONTEO LO ENVÍA EL SUPERVISOR (16-12-2026)
--
-- Antes, cuando un conteo no cuadraba, el reconteo se asignaba solo al contador con menos pendientes.
-- Ahora el reconteo queda creado SIN ASIGNAR: aparece en el PC, Inventario general › Pasillos y reconteos,
-- y el supervisor lo envía a quien quiera (por ejemplo a alguien que ya está terminando su pasillo).
-- La ubicación queda EN_RECONTEO igual que antes, así no se puede cerrar el inventario con reconteos pendientes.
-- Todo lo demás de wms_invgen_registrar queda igual (script 94: conteo ciego, cajas con la caja de la maestra,
-- firmas, rondas, regla de que recuente otro usuario).
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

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
    -- Reconteo SIN ASIGNAR: el supervisor lo envía desde el PC (Pasillos y reconteos) a quien elija.
    -- Antes se asignaba solo al contador con menos pendientes.
    v_nuevo_asig := null;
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

commit;
-- FIN 121
