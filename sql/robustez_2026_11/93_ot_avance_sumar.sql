-- =====================================================================
-- LUDIPEK WMS · 93 AVANCE DE LA OT A CONCEPCIÓN + SUMAR UN EXCEL A UNA OT
--
-- Solo lectura para el monitor y una función nueva para sumar cantidades. No cambia nada existente.
--   · wms_ot_avance_lista(p_bodega): OT de traslado recientes con su avance (selector del PC).
--   · wms_ot_avance(p_orden_id): avance de una OT: líneas, pallets LPN, operadores, ritmo por hora.
--     Lo pickeado sale de las cajas registradas en el celular (wms_ot_cajas), que es el avance real
--     mientras la OT está en picking.
--   · wms_ot_sumar_lineas(p_orden_id, p_lineas, p_usuario, p_archivo): suma cantidades de un Excel
--     adicional. SKU que ya está en la OT: suma a su cantidad. SKU nuevo: agrega la línea. Solo mientras
--     la OT está en picking. Queda registrado en wms_ot_ajustes (tipo SUMAR_EXCEL).
-- Las tres son solo para el PC (no se dan a anon). Se puede ejecutar más de una vez.
-- =====================================================================
begin;

-- ---------------------------------------------------------------------
-- Lista de OT para el selector
-- ---------------------------------------------------------------------
create or replace function public.wms_ot_avance_lista(p_bodega text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x.en_picking desc, x.id desc), '[]'::jsonb)
    from (
      select o.id, o.numero_ov, o.estado_ns, o.fecha_emision_ns,
             (upper(coalesce(o.estado_ns, '')) like '%PICKING%') as en_picking,
             (select coalesce(sum(d.cantidad_pedida), 0) from netsuite_detalle_ov d where d.orden_id = o.id) as pedido,
             (select coalesce(sum(c.unidades), 0) from wms_ot_cajas c where c.orden_id = o.id and c.anulado_en is null) as pickeado
        from netsuite_ordenes_venta o
       where public.wms_es_ot_traslado(o.numero_ov)
         and (p_bodega is null or coalesce(o.bodega, 'Bodega Santiago') = p_bodega)
       order by o.id desc
       limit 30
    ) x;
$$;

-- ---------------------------------------------------------------------
-- Avance de una OT
-- ---------------------------------------------------------------------
create or replace function public.wms_ot_avance(p_orden_id bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  o record;
  v_lineas jsonb;
  v_pallets jsonb;
  v_operadores jsonb;
  v_horas jsonb;
  v_ritmo jsonb;
begin
  select * into o from netsuite_ordenes_venta where id = p_orden_id;
  if not found then raise exception 'WMS: la orden % no existe', p_orden_id; end if;

  -- Líneas: pedido vs pickeado (cajas registradas). Caja y descripción desde la maestra.
  with d as (
    select d.id, upper(btrim(d.sku)) sku, d.cantidad_pedida pedido
      from netsuite_detalle_ov d where d.orden_id = p_orden_id
  ), c as (
    select id_detalle, sum(unidades) un, count(*) cajas, max(creado_en) ultima
      from wms_ot_cajas where orden_id = p_orden_id and anulado_en is null group by id_detalle
  ), m as (
    select * from public.wms_maestra_caja((select array_agg(distinct sku) from d))
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', d.id, 'sku', d.sku, 'descripcion', coalesce(m.descripcion, ''), 'marca', coalesce(m.marca, ''),
           'mult', greatest(coalesce(m.mult_caja, 1), 1), 'pedido', d.pedido,
           'pickeado', coalesce(c.un, 0), 'registros', coalesce(c.cajas, 0), 'ultima', c.ultima)
         order by d.sku), '[]'::jsonb)
    into v_lineas
    from d left join c on c.id_detalle = d.id left join m on m.sku = d.sku;

  -- Pallets LPN
  select coalesce(jsonb_agg(jsonb_build_object(
           'lpn', p.lpn, 'estado', p.estado, 'usuario', p.usuario, 'creado_en', p.creado_en, 'cerrado_en', p.cerrado_en,
           'cajas', coalesce(x.cajas, 0), 'unidades', coalesce(x.un, 0), 'skus', coalesce(x.skus, 0),
           'primera', x.primera, 'ultima', x.ultima, 'operadores', x.operadores)
         order by p.id), '[]'::jsonb)
    into v_pallets
    from wms_ot_pallets p
    left join lateral (
      select count(*) cajas, sum(unidades) un, count(distinct sku) skus, min(creado_en) primera, max(creado_en) ultima,
             string_agg(distinct usuario, ', ') operadores
        from wms_ot_cajas c where c.lpn = p.lpn and c.orden_id = p_orden_id and c.anulado_en is null
    ) x on true
   where p.orden_id = p_orden_id;

  -- Operadores
  select coalesce(jsonb_agg(jsonb_build_object('usuario', u, 'cajas', cajas, 'unidades', un, 'ultima', ultima,
                                               'cajas_hora', cajas_h) order by un desc), '[]'::jsonb)
    into v_operadores
    from (select coalesce(nullif(usuario, ''), '(sin usuario)') u, count(*) cajas, sum(unidades) un, max(creado_en) ultima,
                 count(*) filter (where creado_en > now() - interval '60 minutes') cajas_h
            from wms_ot_cajas where orden_id = p_orden_id and anulado_en is null group by 1) z;

  -- Ritmo: tiempo activo = suma de pausas entre cajas de hasta 15 min (una pausa mayor es colación o turno)
  with c as (
    select creado_en, unidades,
           extract(epoch from creado_en - lag(creado_en) over (order by creado_en, id)) gap
      from wms_ot_cajas where orden_id = p_orden_id and anulado_en is null
  )
  select jsonb_build_object(
           'cajas', count(*), 'unidades', coalesce(sum(unidades), 0),
           'primera', min(creado_en), 'ultima', max(creado_en),
           'segundos_activos', coalesce(sum(gap) filter (where gap <= 900), 0),
           'segundos_activos_ultima_hora', coalesce(sum(least(gap, extract(epoch from creado_en - (now() - interval '60 minutes'))))
                                             filter (where gap <= 900 and creado_en > now() - interval '60 minutes'), 0),
           'cajas_ultima_hora', count(*) filter (where creado_en > now() - interval '60 minutes'),
           'unidades_ultima_hora', coalesce(sum(unidades) filter (where creado_en > now() - interval '60 minutes'), 0),
           'operadores_ultima_hora', (select count(distinct usuario) from wms_ot_cajas
                                       where orden_id = p_orden_id and anulado_en is null
                                         and creado_en > now() - interval '60 minutes'),
           'ahora', now())
    into v_ritmo from c;

  -- Cajas y unidades por hora (hora de Chile, últimas 24 h)
  select coalesce(jsonb_agg(jsonb_build_object('hora', h, 'cajas', cajas, 'unidades', un) order by h), '[]'::jsonb)
    into v_horas
    from (select to_char(date_trunc('hour', creado_en at time zone 'America/Santiago'), 'YYYY-MM-DD HH24:00') h,
                 count(*) cajas, sum(unidades) un
            from wms_ot_cajas
           where orden_id = p_orden_id and anulado_en is null and creado_en > now() - interval '24 hours'
           group by 1) z;

  return jsonb_build_object(
    'ot', jsonb_build_object('id', o.id, 'numero', o.numero_ov, 'estado', o.estado_ns, 'cliente', o.cliente_nombre,
                             'bodega', coalesce(o.bodega, 'Bodega Santiago'), 'creada', o.fecha_emision_ns,
                             'en_picking', upper(coalesce(o.estado_ns, '')) like '%PICKING%'),
    'lineas', v_lineas, 'pallets', v_pallets, 'operadores', v_operadores, 'ritmo', v_ritmo, 'horas', v_horas);
end $$;

-- ---------------------------------------------------------------------
-- Sumar cantidades de un Excel adicional a una OT en picking
-- p_lineas: [{"sku": "ABC", "cantidad": 120, "descripcion": "..."}, ...]  (cantidades en unidades)
-- ---------------------------------------------------------------------
create or replace function public.wms_ot_sumar_lineas(p_orden_id bigint, p_lineas jsonb, p_usuario text default null,
                                                      p_archivo text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  o record;
  r record;
  d record;
  v_linea int;
  v_sumadas int := 0;
  v_nuevas int := 0;
  v_unidades bigint := 0;
  v_detalle jsonb := '[]'::jsonb;
  v_usr text := coalesce(nullif(upper(btrim(p_usuario)), ''), 'PC');
begin
  select * into o from netsuite_ordenes_venta where id = p_orden_id for update;
  if not found then raise exception 'WMS: la orden % no existe', p_orden_id; end if;
  if not public.wms_es_ot_traslado(o.numero_ov) then
    raise exception 'WMS: % no es una OT de traslado', o.numero_ov;
  end if;
  if upper(coalesce(o.estado_ns, '')) not like '%PICKING%' then
    raise exception 'WMS: la % está en %: solo se puede sumar mientras está en picking. Cree una OT nueva con el Excel.',
      o.numero_ov, coalesce(o.estado_ns, 'sin estado');
  end if;
  if p_lineas is null or jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'WMS: el Excel no trae líneas para sumar';
  end if;

  -- SKU repetidos en el Excel se suman antes
  for r in
    select upper(btrim(x ->> 'sku')) sku, sum((x ->> 'cantidad')::numeric)::int cant
      from jsonb_array_elements(p_lineas) x
     where nullif(btrim(x ->> 'sku'), '') is not null
     group by 1
  loop
    if r.cant is null or r.cant <= 0 then
      raise exception 'WMS: el SKU % trae cantidad % (debe ser mayor que cero)', r.sku, coalesce(r.cant::text, 'vacía');
    end if;
    select * into d from netsuite_detalle_ov
     where orden_id = p_orden_id and upper(btrim(sku)) = r.sku order by id limit 1 for update;
    if found then
      update netsuite_detalle_ov
         set cantidad_pedida = cantidad_pedida + r.cant,
             cantidad_comprometida = coalesce(cantidad_comprometida, 0) + r.cant,
             estado_linea = case when upper(coalesce(estado_linea, '')) in ('PICKEADO', 'COMPLETO', 'COMPLETA')
                                 then 'PENDIENTE' else estado_linea end
       where id = d.id;
      v_sumadas := v_sumadas + 1;
      v_detalle := v_detalle || jsonb_build_object('sku', r.sku, 'antes', d.cantidad_pedida, 'suma', r.cant,
                                                   'nuevo', d.cantidad_pedida + r.cant);
    else
      select coalesce(max(linea_ns), 0) + 1 into v_linea from netsuite_detalle_ov where orden_id = p_orden_id;
      insert into netsuite_detalle_ov (orden_id, linea_ns, sku, cantidad_pedida, cantidad_comprometida, cantidad_pickeada,
                                       lote_asignado, estado_linea, lotes_pickeados)
      values (p_orden_id, v_linea, r.sku, r.cant, r.cant, 0, '', 'PENDIENTE', '');
      v_nuevas := v_nuevas + 1;
      v_detalle := v_detalle || jsonb_build_object('sku', r.sku, 'antes', 0, 'suma', r.cant, 'nuevo', r.cant);
    end if;
    v_unidades := v_unidades + r.cant;
  end loop;

  if v_sumadas + v_nuevas = 0 then
    raise exception 'WMS: el Excel no trae SKU con cantidad';
  end if;

  insert into wms_ot_ajustes (orden_id, numero_ov, tipo, detalle, motivo, usuario)
  values (p_orden_id, o.numero_ov, 'SUMAR_EXCEL',
          jsonb_build_object('archivo', p_archivo, 'lineas', v_detalle, 'unidades', v_unidades),
          'Cajas adicionales desde Excel' || coalesce(' (' || p_archivo || ')', ''), v_usr);

  return jsonb_build_object('numero', o.numero_ov, 'sumadas', v_sumadas, 'nuevas', v_nuevas, 'unidades', v_unidades);
end $$;

revoke all on function public.wms_ot_avance_lista(text) from public, anon;
revoke all on function public.wms_ot_avance(bigint) from public, anon;
revoke all on function public.wms_ot_sumar_lineas(bigint, jsonb, text, text) from public, anon;
grant execute on function public.wms_ot_avance_lista(text) to authenticated, service_role;
grant execute on function public.wms_ot_avance(bigint) to authenticated, service_role;
grant execute on function public.wms_ot_sumar_lineas(bigint, jsonb, text, text) to authenticated, service_role;

commit;
-- FIN 93
