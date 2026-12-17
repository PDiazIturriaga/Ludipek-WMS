-- =====================================================================
-- LUDIPEK WMS · 125 INVENTARIO GENERAL: PICKING SIN RECONTEO CONTRA EL WMS Y RECONTEO POR NETSUITE (16-12-2026)
-- (requiere 121)
--
-- Primer inventario con el WMS: el picking, el packing y la facturación todavía no pasan por el WMS, así que el
-- stock del WMS en las ubicaciones de PICKING no refleja lo que salió y cualquier conteo "no cuadra".
--   1) En ubicaciones de PICKING la diferencia contra el WMS ya no manda a reconteo: el conteo cierra la ubicación
--      (queda como DIFERENCIA, y al aplicar ajustes el WMS toma lo contado = carga inicial).
--      Si el supervisor manda una ubicación de picking a reconteo, el reconteo se compara con el conteo anterior:
--      si coinciden se cierra; si no, se pide un tercer conteo, que es el que vale.
--      Altura y otras zonas siguen igual (pallets con LPN: el WMS sí sabe dónde están).
--      Para volver a comparar el picking contra el WMS en un inventario futuro:
--        update wms_invgen_eventos set picking_compara_wms = true where id = <inventario>;
--   2) wms_invgen_reconteo_por_sku(evento, skus, motivo, usuario, simular): manda a reconteo (sin asignar) todas las
--      ubicaciones cerradas donde se contó o donde el WMS tenía esos SKU. Lo usa el PC (Cierre y diferencias ›
--      Por SKU) con un umbral de diferencia contra NetSuite. simular = true solo cuenta, no crea nada.
-- No toca stock ni kardex. Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

alter table public.wms_invgen_eventos add column if not exists picking_compara_wms boolean not null default false;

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
  v_picking_libre boolean;
  v_previa bigint;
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
      select c.mult_caja into v_mult from public.wms_maestra_caja(array[v_sku]) c limit 1;
      v_mult := greatest(coalesce(v_mult, 1), 1);
      v_cajas := greatest(coalesce((r->>'cajas')::int, 0), 0);
      v_sueltas := greatest(coalesce((r->>'sueltas')::int, 0), 0);
      v_unid := v_cajas * v_mult + v_sueltas;
      if v_unid <= 0 then raise exception 'WMS: la línea de % no tiene cantidad', v_sku; end if;
      v_hall := not exists (select 1 from wms_invgen_foto_wms f where f.evento_id = t.evento_id and f.ubicacion = t.ubicacion
                               and f.sku = v_sku and (v_lpn is null or upper(coalesce(f.lpn, '')) = v_lpn));
      if v_hall and coalesce(btrim(r->>'motivo'), '') = '' then
        r := r || jsonb_build_object('motivo', 'CONTEO CIEGO: no estaba en esta ubicación según el WMS');
      end if;
      insert into wms_invgen_conteos (tarea_id, evento_id, ubicacion, lpn, sku, lote, vencimiento, cajas, sueltas, unidades,
                                      hallazgo, motivo, usuario)
      values (p_tarea, t.evento_id, t.ubicacion, v_lpn, v_sku, v_lote,
              coalesce(public.wms_fecha_desde_texto(r->>'vencimiento'),
                       (select min(f.vencimiento) from wms_invgen_foto_wms f where f.evento_id = t.evento_id and f.sku = v_sku and f.lote = v_lote)),
              v_cajas, v_sueltas, v_unid, v_hall, nullif(btrim(coalesce(r->>'motivo', '')), ''), v_usr);
    end loop;
  end if;

  v_resultado := case when coalesce(p_vacia, false) then 'VACIA' else 'CON_STOCK' end;
  v_firma := public.wms_invgen_firma_tarea(p_tarea);
  v_sist := public.wms_invgen_firma_sistema(t.evento_id, t.ubicacion, t.tipo);
  v_picking_libre := t.tipo = 'PICKING'
                     and not coalesce((select e.picking_compara_wms from wms_invgen_eventos e where e.id = t.evento_id), false);

  if v_firma = v_sist then
    v_estado := 'OK';
  elsif v_picking_libre then
    -- Picking: el WMS no sabe lo que salió. El primer conteo cierra; un reconteo pedido se compara con el conteo anterior.
    select x.id into v_previa from wms_invgen_tareas x
     where x.evento_id = t.evento_id and x.ubicacion = t.ubicacion and x.ronda < t.ronda and x.contado_en is not null
     order by x.ronda desc, x.id desc limit 1;
    if t.ronda = 1 or v_previa is null or public.wms_invgen_firma_tarea(v_previa) = v_firma or t.ronda >= 3 then
      v_estado := 'CONFIRMADA';
    else
      v_estado := 'DIFERENCIA';
    end if;
  elsif exists (select 1 from wms_invgen_tareas x where x.evento_id = t.evento_id and x.ubicacion = t.ubicacion
                   and x.ronda < t.ronda and x.estado = 'DIFERENCIA' and public.wms_invgen_firma_tarea(x.id) = v_firma) then
    v_estado := 'CONFIRMADA';
  elsif t.ronda >= 3 then
    v_estado := 'CONFIRMADA';
  else
    v_estado := 'DIFERENCIA';
  end if;

  update wms_invgen_tareas set estado = v_estado, resultado = v_resultado, contado_por = v_usr, contado_en = now()
   where id = p_tarea;

  if v_estado = 'DIFERENCIA' then
    v_nuevo_asig := null;    -- reconteo SIN ASIGNAR: lo envía el supervisor desde el PC (script 121)
    insert into wms_invgen_tareas (evento_id, ubicacion, tipo, pasillo, ronda, asignado_a)
    values (t.evento_id, t.ubicacion, t.tipo, t.pasillo, t.ronda + 1, v_nuevo_asig)
    returning id into v_siguiente;
    update wms_invgen_ubicaciones set estado = 'EN_RECONTEO' where evento_id = t.evento_id and ubicacion = t.ubicacion;
  else
    update wms_invgen_ubicaciones set estado = case when v_estado = 'OK' then 'OK' else 'DIFERENCIA' end, tarea_final = p_tarea
     where evento_id = t.evento_id and ubicacion = t.ubicacion;
  end if;

  return jsonb_build_object('conteo', public.wms_invgen_cnt(p_tarea), 'ubicacion', t.ubicacion,
                            'estado', case when v_estado = 'DIFERENCIA' then 'RECONTEO' else 'REGISTRADO' end,
                            'reconteo', case when v_siguiente is null then null else public.wms_invgen_cnt(v_siguiente) end,
                            'reconteo_asignado_a', v_nuevo_asig);
end $$;

create or replace function public.wms_invgen_reconteo_por_sku(p_evento bigint, p_skus text[], p_motivo text default null,
                                                             p_usuario text default null, p_simular boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_skus text[];
  v_motivo text;
  u record;
  n int := 0;
  lista jsonb := '[]'::jsonb;
  ya int;
begin
  select array_agg(distinct public.wms_normalizar_sku(s)) into v_skus from unnest(coalesce(p_skus, '{}')) s where btrim(s) <> '';
  if coalesce(cardinality(v_skus), 0) = 0 then raise exception 'WMS: no hay SKU para recontar'; end if;
  if not exists (select 1 from wms_invgen_eventos where id = p_evento and estado = 'CONTEO') then
    raise exception 'WMS: el inventario no está en conteo';
  end if;
  v_motivo := coalesce(nullif(btrim(p_motivo), ''), 'Diferencia contra NetSuite');
  -- Ubicaciones cerradas donde se contó alguno de esos SKU o donde el WMS lo tenía
  for u in
    select iu.ubicacion, string_agg(distinct s.sku, ', ') as skus
      from wms_invgen_ubicaciones iu
      join (select c.ubicacion, c.sku from wms_invgen_conteos c
              join wms_invgen_ubicaciones x on x.evento_id = c.evento_id and x.ubicacion = c.ubicacion and x.tarea_final = c.tarea_id
             where c.evento_id = p_evento and c.sku = any(v_skus)
            union
            select f.ubicacion, f.sku from wms_invgen_foto_wms f where f.evento_id = p_evento and f.sku = any(v_skus)) s
        on s.ubicacion = iu.ubicacion
     where iu.evento_id = p_evento and iu.estado in ('OK', 'DIFERENCIA')
     group by iu.ubicacion order by iu.ubicacion
  loop
    n := n + 1;
    lista := lista || jsonb_build_object('ubicacion', u.ubicacion, 'skus', u.skus);
    if not coalesce(p_simular, false) then
      perform public.wms_invgen_mandar_reconteo(p_evento, u.ubicacion, null, left(v_motivo || ' (' || u.skus || ')', 300), p_usuario);
    end if;
  end loop;
  select count(*) into ya from wms_invgen_ubicaciones iu
   where iu.evento_id = p_evento and iu.estado in ('EN_RECONTEO', 'PENDIENTE')
     and exists (select 1 from wms_invgen_foto_wms f where f.evento_id = p_evento and f.ubicacion = iu.ubicacion and f.sku = any(v_skus));
  return jsonb_build_object('skus', cardinality(v_skus), 'ubicaciones', n, 'simulado', coalesce(p_simular, false),
                            'pendientes_o_en_reconteo', ya, 'lista', lista);
end $$;

revoke all on function public.wms_invgen_reconteo_por_sku(bigint, text[], text, text, boolean) from public, anon, authenticated;
grant execute on function public.wms_invgen_reconteo_por_sku(bigint, text[], text, text, boolean) to service_role;

notify pgrst, 'reload schema';
commit;
-- FIN 125
