-- =====================================================================
-- LUDIPEK WMS · 79 REGULARIZAR UNA OC CARGADA CON OTRO NÚMERO  (requiere 45 y 48)
-- Caso: antes de tener acceso a las OC de NetSuite, la recepción se cargó en el WMS con un número propio
-- (ej. OCCL260429-LDP171 = PO171 de Inaba). Hoy esa OC existe en NetSuite (ej. 1967) y en Seguimiento de OC
-- aparecen dos filas: la del WMS "Recibida / solo en el WMS" y la de NetSuite "No ha llegado".
--
-- wms_regularizar_oc(oc_del_wms, oc_netsuite, bodega, aplicar):
--   · aplicar = false (por defecto): SOLO MUESTRA lo que haría. No cambia nada.
--   · aplicar = true: deja todo bajo la OC de NetSuite:
--       - si la OC de NetSuite ya está cargada en el WMS: los pallets, packing list, conciliaciones, reportes y
--         líneas que no existan en la OC de NetSuite pasan a esa OC; las líneas repetidas de la carga manual se
--         eliminan (manda la OC de NetSuite) y se borra la cabecera manual. Si la manual estaba cerrada, la de
--         NetSuite queda cerrada con la misma hora.
--       - si no está cargada: solo se cambia el número de la OC manual.
--       - en ambos casos: documento de los pallets, agenda, packing list por contenedor y auditorías AQL.
--   El número anterior queda como nota en el código de la OC (ej. "OC-1967 | OCCL260429-LDP171").
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

create or replace function public.wms_regularizar_oc(p_oc_wms text, p_oc_ns text, p_bodega text default 'Bodega Santiago',
                                                     p_aplicar boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_bod text := public.wms_bodega_valida(p_bodega);
  v_vieja text := public.wms_numero_oc(p_oc_wms);
  v_nueva text := public.wms_numero_oc(p_oc_ns);
  v_src bigint[];
  v_tgt bigint;
  v_tgt_lineas int; v_src_lineas int; v_mover int; v_repetidas int;
  v_pallets int; v_un int; v_un_src int; v_un_tgt int;
  v_src_cerrada boolean; v_src_cerrada_en timestamptz;
  r jsonb := '{}'::jsonb;
  n int;
begin
  if v_vieja is null or v_nueva is null or v_vieja = v_nueva then
    raise exception 'WMS: indique la OC del WMS y la OC de NetSuite (distintas)';
  end if;
  select array_agg(id order by id) into v_src from asn_cabecera
   where bodega = v_bod and public.wms_numero_oc(numero_oc) = v_vieja;
  if v_src is null then raise exception 'WMS: no hay una OC % en % (revise el número)', p_oc_wms, v_bod; end if;
  select min(id) into v_tgt from asn_cabecera where bodega = v_bod and public.wms_numero_oc(numero_oc) = v_nueva;

  select count(*), coalesce(sum(unidades_totales), 0) into v_pallets, v_un from registro_recepcion where asn_id = any(v_src);
  select count(*), coalesce(sum(unidades_esperadas), 0) into v_src_lineas, v_un_src from asn_detalle where asn_id = any(v_src);
  select bool_and(upper(coalesce(estado, '')) in ('COMPLETADO', 'CERRADO', 'CERRADA')), max(cerrada_en)
    into v_src_cerrada, v_src_cerrada_en from asn_cabecera where id = any(v_src);
  if v_tgt is not null then
    select count(*), coalesce(sum(unidades_esperadas), 0) into v_tgt_lineas, v_un_tgt from asn_detalle where asn_id = v_tgt;
    select count(*) into v_repetidas from asn_detalle s
     where s.asn_id = any(v_src) and exists (select 1 from asn_detalle t where t.asn_id = v_tgt
                                              and public.wms_normalizar_sku(t.sku) = public.wms_normalizar_sku(s.sku));
    v_mover := v_src_lineas - v_repetidas;
  end if;

  r := jsonb_build_object(
    'modo', case when p_aplicar then 'APLICADO' else 'SOLO REVISIÓN (no cambió nada)' end,
    'oc_wms', p_oc_wms, 'cabeceras_wms', to_jsonb(v_src), 'oc_netsuite', p_oc_ns,
    'oc_netsuite_ya_en_wms', v_tgt is not null, 'cabecera_netsuite', v_tgt,
    'pallets_recibidos', v_pallets, 'unidades_recibidas', v_un,
    'lineas_carga_manual', v_src_lineas, 'unidades_carga_manual', v_un_src,
    'lineas_oc_netsuite', v_tgt_lineas, 'unidades_oc_netsuite', v_un_tgt,
    'lineas_repetidas_se_eliminan', v_repetidas, 'lineas_solo_en_manual_se_mueven', v_mover,
    'oc_manual_cerrada', v_src_cerrada,
    'skus_solo_en_manual', (select coalesce(jsonb_agg(distinct s.sku), '[]'::jsonb) from asn_detalle s
                             where v_tgt is not null and s.asn_id = any(v_src)
                               and not exists (select 1 from asn_detalle t where t.asn_id = v_tgt
                                                and public.wms_normalizar_sku(t.sku) = public.wms_normalizar_sku(s.sku))),
    'skus_recibidos_fuera_de_oc_netsuite', (select coalesce(jsonb_agg(distinct upper(x.sku)), '[]'::jsonb) from registro_recepcion x
                             where v_tgt is not null and x.asn_id = any(v_src)
                               and not exists (select 1 from asn_detalle t where t.asn_id = v_tgt
                                                and public.wms_normalizar_sku(t.sku) = public.wms_normalizar_sku(x.sku))));
  if not p_aplicar then
    return r;
  end if;

  if v_tgt is null then
    update asn_cabecera
       set numero_oc = p_oc_ns,
           codigo_asn = 'OC-' || p_oc_ns || ' | ' || coalesce(nullif(codigo_asn, ''), p_oc_wms)
     where id = any(v_src);
  else
    update registro_recepcion set asn_id = v_tgt where asn_id = any(v_src);
    if to_regclass('public.asn_packing_list_detalle') is not null then
      execute 'update public.asn_packing_list_detalle set asn_id = $1 where asn_id = any($2)' using v_tgt, v_src;
    end if;
    if to_regclass('public.wms_conciliaciones_recepcion') is not null then
      execute 'update public.wms_conciliaciones_recepcion set asn_id = $1 where asn_id = any($2)' using v_tgt, v_src;
    end if;
    if to_regclass('public.wms_pl_contenedores') is not null then
      execute 'update public.wms_pl_contenedores set asn_id = $1 where asn_id = any($2)' using v_tgt, v_src;
    end if;
    if to_regclass('public.wms_reportes_recepcion') is not null then
      execute 'update public.wms_reportes_recepcion set asn_id = $1 where asn_id = any($2)' using v_tgt, v_src;
    end if;
    -- líneas: manda la OC de NetSuite; las que solo existían en la carga manual se conservan
    delete from asn_detalle s
     where s.asn_id = any(v_src)
       and exists (select 1 from asn_detalle t where t.asn_id = v_tgt
                    and public.wms_normalizar_sku(t.sku) = public.wms_normalizar_sku(s.sku));
    update asn_detalle set asn_id = v_tgt where asn_id = any(v_src);
    update asn_cabecera
       set codigo_asn = 'OC-' || p_oc_ns || ' | ' || p_oc_wms,
           estado = case when v_src_cerrada then 'COMPLETADO' else estado end,
           cerrada_en = case when v_src_cerrada then coalesce(cerrada_en, v_src_cerrada_en, now()) else cerrada_en end,
           contenedor_referencia = coalesce(nullif(contenedor_referencia, ''),
                                            (select max(contenedor_referencia) from asn_cabecera where id = any(v_src)))
     where id = v_tgt;
    delete from asn_cabecera where id = any(v_src);
  end if;

  update registro_recepcion set documento_netsuite = p_oc_ns
   where bodega = v_bod and public.wms_numero_oc(documento_netsuite) = v_vieja;
  get diagnostics n = row_count;
  r := r || jsonb_build_object('pallets_con_documento_actualizado', n);
  if to_regclass('public.wms_agenda_contenedores') is not null then
    execute 'update public.wms_agenda_contenedores set numero_oc = $1 where public.wms_numero_oc(numero_oc) = $2' using p_oc_ns, v_vieja;
  end if;
  if to_regclass('public.wms_pl_contenedores') is not null then
    execute 'update public.wms_pl_contenedores set numero_oc = $1 where public.wms_numero_oc(numero_oc) = $2' using p_oc_ns, v_vieja;
  end if;
  if to_regclass('public.wms_aql_auditorias') is not null then
    execute 'update public.wms_aql_auditorias set numero_oc = $1 where public.wms_numero_oc(numero_oc) = $2' using p_oc_ns, v_vieja;
  end if;
  return r;
end $$;

revoke execute on function public.wms_regularizar_oc(text, text, text, boolean) from public, anon, authenticated;
grant execute on function public.wms_regularizar_oc(text, text, text, boolean) to service_role;

commit;

-- 1) REVISAR (no cambia nada): lea el resultado antes de aplicar
select jsonb_pretty(public.wms_regularizar_oc('OCCL260429-LDP171', '1967', 'Bodega Santiago', false));

-- 2) APLICAR: quite los dos guiones de la línea siguiente y ejecútela
-- select jsonb_pretty(public.wms_regularizar_oc('OCCL260429-LDP171', '1967', 'Bodega Santiago', true));

-- FIN 79
