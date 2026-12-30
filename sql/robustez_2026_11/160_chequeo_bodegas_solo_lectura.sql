-- =====================================================================
-- LUDIPEK WMS · 160 CHEQUEO DE TODAS LAS BODEGAS ANTES DE LAS PRUEBAS  (SOLO LECTURA, no cambia nada)
-- Un JSON con, por bodega: ubicaciones, stock, señales de problemas (negativos, LPN en dos lugares,
-- stock en ubicaciones que no existen), pallets en andén, correlativo de LPN y usuarios activos.
-- Además: funciones clave instaladas, versión mínima de la app, traslados en camino, cola de correos
-- y errores registrados en las últimas 24 horas.
-- Ejecutar completo en una pestaña nueva del SQL Editor y copiar el resultado.
-- =====================================================================
with b(bodega) as (
  values ('Bodega Santiago'), ('Bodega Concepcion'), ('Bodega Temuco'), ('Bodega Peru Centrica'), ('Bodega Peru Trujillo')
), ubic as (
  select bodega, upper(btrim(codigo_ubicacion)) cod
    from public.bodega_ubicaciones
   where coalesce(estado, '') !~* '^deshabilit'
), stock as (
  select bodega, upper(btrim(codigo_ubicacion)) cod, upper(btrim(coalesce(lpn, ''))) lpn,
         coalesce(cajas, 0) cajas, coalesce(cantidad_unidades, 0) unid
    from public.bodega_inventario_ubicacion
), lpn_doble as (
  select bodega, lpn from stock where lpn <> '' group by bodega, lpn having count(distinct cod) > 1
)
select json_build_object(
  'bodegas', (select json_object_agg(b.bodega, json_build_object(
      'ubicaciones',          (select count(*) from ubic u where u.bodega = b.bodega),
      'filas_stock',          (select count(*) from stock s where s.bodega = b.bodega),
      'lpn_en_stock',         (select count(distinct s.lpn) from stock s where s.bodega = b.bodega and s.lpn <> ''),
      'unidades_en_stock',    (select coalesce(sum(s.unid), 0) from stock s where s.bodega = b.bodega),
      'filas_negativas',      (select count(*) from stock s where s.bodega = b.bodega and (s.unid < 0 or s.cajas < 0)),
      'filas_en_cero',        (select count(*) from stock s where s.bodega = b.bodega and s.unid = 0 and s.cajas = 0),
      'stock_en_ubicacion_inexistente', (select coalesce(json_agg(distinct s.cod), '[]'::json) from stock s
                                          where s.bodega = b.bodega and s.cod not like 'AND%' and s.cod not like 'ZONA-%'
                                            and not exists (select 1 from ubic u where u.bodega = s.bodega and u.cod = s.cod)),
      'lpn_en_dos_ubicaciones', (select count(*) from lpn_doble d where d.bodega = b.bodega),
      'pallets_en_anden',     (select count(distinct upper(r.lpn)) from public.registro_recepcion r
                                where r.bodega = b.bodega
                                  and coalesce(r.estado_pallet, '') not in ('ALMACENADO', 'CERRADO_SIN_UBICAR')
                                  and coalesce(r.unidades_totales, 0) > 0),
      'correlativo_lpn',      (select c.ultimo from public.wms_correlativos c where c.clave = 'LPN|' || b.bodega),
      'usuarios_activos',     (select count(*) from public.wms_usuarios w where w.activo and w.bodega = b.bodega)
    ) order by b.bodega) from b),
  'usuarios_activos_otras_bodegas', (select json_object_agg(coalesce(bodega, '(sin bodega)'), n) from (
      select bodega, count(*) n from public.wms_usuarios
       where activo and coalesce(bodega, '') not in (select bodega from b) group by bodega) q),
  'funciones_faltantes', (select coalesce(json_agg(f), '[]'::json) from unnest(array[
      'public.wms_almacenar_lpn(text, text, text, text)',
      'public.wms_eliminar_pallet(text, text, text, text, text)',
      'public.wms_recibir_pallet_traslado(bigint, text, jsonb, text, text, text)',
      'public.wms_cerrar_recepcion_traslado(bigint, text, text)',
      'public.wms_traslados_destino(text, boolean)',
      'public.wms_traslados_ccp(boolean)',
      'public.wms_traslado_aviso_tomar(text)',
      'public.wms_bodega_destino_ot(text)',
      'public.wms_dev_aviso_tomar(text)',
      'public.wms_version_minima()']) f where to_regprocedure(f) is null),
  'bodega_valida_conoce', (select json_build_object('temuco', d like '%TEMUCO%', 'concepcion', d like '%CONCEPCION%',
                                                   'centrica', d like '%CENTRICA%', 'trujillo', d like '%TRUJILLO%')
                             from (select pg_get_functiondef('public.wms_bodega_valida(text)'::regprocedure) d) x),
  'version_minima_app', (select valor from public.wms_config where clave = 'version_minima_rf'),
  'traslados_en_camino', (select coalesce(json_object_agg(dest, n), '{}'::json) from (
      select public.wms_bodega_destino_ot(o.numero_ov) dest, count(*) n
        from public.netsuite_ordenes_venta o
       where upper(o.numero_ov) like 'OT-%'
         and upper(coalesce(o.estado_ns, o.estado)) in ('EN_TRANSITO_CCP', 'RECEPCION_CCP_EN_PROCESO')
       group by 1) q),
  'cola_correo_actas', (select coalesce(json_object_agg(aviso_estado, n), '{}'::json) from (
      select aviso_estado, count(*) n from public.wms_traslado_avisos group by 1) q),
  'errores_24h_por_bodega', (select coalesce(json_object_agg(bod, n), '{}'::json) from (
      select coalesce(to_jsonb(e)->>'bodega', '(sin bodega)') bod, count(*) n
        from public.wms_log_errores e
       where coalesce((to_jsonb(e)->>'creado_en')::timestamptz, (to_jsonb(e)->>'fecha')::timestamptz) > now() - interval '24 hours'
       group by 1) q),
  'errores_24h_ultimos', (select coalesce(json_agg(r), '[]'::json) from (
      select left(coalesce(to_jsonb(e)->>'mensaje', to_jsonb(e)->>'error', to_jsonb(e)::text), 220) msg,
             to_jsonb(e)->>'bodega' bodega, to_jsonb(e)->>'origen' origen,
             coalesce(to_jsonb(e)->>'creado_en', to_jsonb(e)->>'fecha') cuando
        from public.wms_log_errores e
       where coalesce((to_jsonb(e)->>'creado_en')::timestamptz, (to_jsonb(e)->>'fecha')::timestamptz) > now() - interval '24 hours'
       order by 4 desc limit 15) r)
) as chequeo_160;
-- FIN 160
