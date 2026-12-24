-- =====================================================================
-- LUDIPEK WMS · 152 CONSOLA DE OPERACIÓN (solo lectura de datos)  (requiere 21, 29 y 99)
--
-- Crea UNA función nueva, wms_consola_operacion(bodega), que alimenta la pestaña "4. Consola de operación"
-- del tablero del PC (estilo centro de control: tiempos, entradas, salidas, recursos y áreas en vivo).
-- No crea tablas ni modifica datos ni otras funciones. Cada indicador se calcula por separado: si una
-- tabla no existe en esta base, ese indicador queda vacío y el resto sigue funcionando.
--
-- Indicadores (hora de Chile):
--   · Dock-to-stock: horas promedio entre la recepción de un pallet y su almacenamiento (últimos 7 días).
--   · Tiempo en andén: antigüedad promedio de los pallets que siguen en andén sin ubicar.
--   · Ciclo del pedido: horas promedio desde que la OV entra al WMS hasta que queda empacada (7 días).
--   · Exactitud de inventario: % de ubicaciones conformes en los conteos cíclicos de los últimos 30 días.
--   · Por área (recepción, almacenamiento, reabastecimiento, picking, conteo, packing): unidades y
--     movimientos de hoy, operadores del día, activos en la última hora, ritmo de la última hora y
--     ritmo promedio por hora de los últimos 14 días, unidades por hora de hoy (06 a 22 h).
--   · Operadores de hoy con su área principal, unidades, ritmo y último movimiento.
-- Ejecutar el archivo completo, sin seleccionar texto. Se puede ejecutar más de una vez.
-- =====================================================================
begin;

create or replace function public.wms_consola_operacion(p_bodega text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_bodega text := public.wms_bodega_valida(p_bodega);
  v_tz constant text := 'America/Santiago';
  v_hoy date := (now() at time zone 'America/Santiago')::date;
  v_ini_hoy timestamptz := (v_hoy::timestamp at time zone 'America/Santiago');
  v_tiempos jsonb := '{}'::jsonb;
  v_entradas jsonb := '{}'::jsonb;
  v_salidas jsonb := '{}'::jsonb;
  v_areas jsonb := '[]'::jsonb;
  v_ops jsonb := '[]'::jsonb;
  v_n numeric; v_m numeric; v_k bigint;
begin
  -- ------------------------------------------------------------ tiempos
  begin   -- dock-to-stock (7 días): primera recepción del LPN → primer almacenamiento
    select round(avg(extract(epoch from (a.t - r.t)) / 3600)::numeric, 2), count(*)
      into v_n, v_k
      from (select lpn, min(fecha) t from historial_movimientos
             where bodega = v_bodega and tipo_movimiento = 'ALMACENAMIENTO' and coalesce(lpn, '') <> ''
               and fecha >= now() - interval '7 days' group by lpn) a
      join (select lpn, min(fecha) t from historial_movimientos
             where bodega = v_bodega and tipo_movimiento like 'RECEPCION%' and coalesce(lpn, '') <> ''
               and fecha >= now() - interval '40 days' group by lpn) r on r.lpn = a.lpn and r.t < a.t;
    v_tiempos := v_tiempos || jsonb_build_object('dock_to_stock_h', v_n, 'dock_to_stock_lpn', v_k);
  exception when others then null; end;

  begin   -- pallets en andén y su antigüedad
    select count(*), round(avg(extract(epoch from (now() - r.t)) / 3600)::numeric, 1),
           count(*) filter (where r.t < now() - interval '24 hours')
      into v_k, v_n, v_m
      from (select a.lpn, (select min(x.created_at) from registro_recepcion x
                            where x.bodega = v_bodega and upper(btrim(x.lpn)) = a.lpn) t
              from public.wms_lpns_en_anden(v_bodega) a) r;
    v_tiempos := v_tiempos || jsonb_build_object('anden_lpn', v_k, 'anden_edad_h', v_n, 'anden_24h', v_m);
  exception when others then null; end;

  begin   -- ciclo del pedido (7 días): entrada de la OV al WMS → empacada (pendiente de facturación)
    select round(avg(extract(epoch from (e.t - o.created_at)) / 3600)::numeric, 2), count(*)
      into v_n, v_k
      from (select entidad_id, min(created_at) t from wms_historial_estados
             where entidad_tipo = 'ORDEN_VENTA' and estado_nuevo = 'PENDIENTE_FACTURACION'
               and coalesce(bodega, v_bodega) = v_bodega and created_at >= now() - interval '7 days'
             group by entidad_id) e
      join netsuite_ordenes_venta o on o.id = e.entidad_id and o.created_at < e.t;
    v_tiempos := v_tiempos || jsonb_build_object('ciclo_pedido_h', v_n, 'ciclo_pedido_ov', v_k);
  exception when others then null; end;

  begin   -- exactitud de inventario (30 días): ubicaciones conformes / revisadas en el cíclico por SKU
    select count(*) filter (where upper(estado_auditoria) = 'CONFORME'), count(*)
      into v_m, v_k
      from auditoria_ciclico_sku
     where bodega = v_bodega and fecha::text::timestamptz >= now() - interval '30 days';
    v_tiempos := v_tiempos || jsonb_build_object('exactitud_pct', case when v_k > 0 then round(v_m * 100.0 / v_k, 1) end,
                                                 'exactitud_revisadas', v_k);
  exception when others then null; end;

  -- ------------------------------------------------------------ entradas
  begin
    select count(*), coalesce(sum(cardinality(contenedores)), 0) into v_k, v_n
      from wms_arribos_programados
     where bodega = v_bodega and not anulado and eta between v_hoy and v_hoy + 14;
    v_entradas := v_entradas || jsonb_build_object('llegadas_14d', v_k, 'contenedores_14d', v_n);
  exception when others then null; end;
  begin
    select count(*) into v_k from asn_cabecera a
     where coalesce(a.bodega, 'Bodega Santiago') = v_bodega
       and upper(coalesce(a.estado, '')) not like 'COMPLET%' and upper(coalesce(a.estado, '')) not like 'CERRAD%'
       and exists (select 1 from registro_recepcion r where r.asn_id = a.id);
    v_entradas := v_entradas || jsonb_build_object('oc_en_recepcion', v_k);
  exception when others then null; end;
  begin
    select count(distinct lpn), coalesce(sum(abs(coalesce(unidades_afectadas, 0))), 0) into v_k, v_n
      from historial_movimientos where bodega = v_bodega and tipo_movimiento like 'RECEPCION%' and fecha >= v_ini_hoy;
    select count(distinct lpn) into v_m
      from historial_movimientos where bodega = v_bodega and tipo_movimiento = 'ALMACENAMIENTO' and fecha >= v_ini_hoy;
    v_entradas := v_entradas || jsonb_build_object('recibido_hoy_lpn', v_k, 'recibido_hoy_un', v_n, 'almacenado_hoy_lpn', v_m);
  exception when others then null; end;

  -- ------------------------------------------------------------ salidas
  begin
    with ov as (
      select upper(coalesce(nullif(btrim(o.estado_ns), ''), nullif(btrim(o.estado), ''), 'PENDIENTE')) est,
             coalesce(nullif(upper(btrim(o.operador_asignado)), ''), 'SIN ASIGNAR') op
        from netsuite_ordenes_venta o where coalesce(o.bodega, 'Bodega Santiago') = v_bodega)
    select jsonb_build_object(
             'sin_asignar', count(*) filter (where est in ('PENDIENTE_PICKING', 'PENDIENTE') and op = 'SIN ASIGNAR'),
             'asignadas', count(*) filter (where est in ('PENDIENTE_PICKING', 'PENDIENTE') and op <> 'SIN ASIGNAR'),
             'en_picking', count(*) filter (where est = 'PICKING_EN_PROCESO'),
             'en_packing', count(*) filter (where est = 'PENDIENTE_PACKING'),
             'por_facturar', count(*) filter (where est = 'PENDIENTE_FACTURACION'),
             'en_transito', count(*) filter (where est = 'EN_TRANSITO_CCP'))
      into v_salidas from ov;
  exception when others then null; end;
  begin
    select count(distinct entidad_id) into v_k from wms_historial_estados
     where entidad_tipo = 'ORDEN_VENTA' and coalesce(bodega, v_bodega) = v_bodega and created_at >= v_ini_hoy
       and estado_nuevo in ('PENDIENTE_FACTURACION', 'EN_TRANSITO_CCP', 'DESPACHADO');
    v_salidas := v_salidas || jsonb_build_object('cerradas_hoy', v_k);
  exception when others then null; end;

  -- ------------------------------------------------------------ áreas y operadores
  begin
    with mov as (
      select h.fecha, upper(coalesce(h.usuario, '')) usuario, abs(coalesce(h.unidades_afectadas, 0)) un,
             case when h.tipo_movimiento like 'RECEPCION%' then 'RECEPCION'
                  when h.tipo_movimiento = 'ALMACENAMIENTO' then 'ALMACENAMIENTO'
                  when h.tipo_movimiento like 'MOVIMIENTO_PICKING%' then 'REABASTECIMIENTO'
                  when h.tipo_movimiento like 'SALIDA_PICKING%' then 'PICKING'
                  when h.tipo_movimiento like 'AJUSTE_CICLICO%' or h.tipo_movimiento like 'AJUSTE_INV%' then 'CONTEO'
             end area
        from historial_movimientos h
       where h.bodega = v_bodega and h.fecha >= v_ini_hoy - interval '14 days'),
    pk as (   -- packing: OV que quedan empacadas (cada cierre de packing es un "movimiento")
      select e.created_at fecha, upper(coalesce(e.usuario, '')) usuario, 1 un, 'PACKING' area
        from wms_historial_estados e
       where e.entidad_tipo = 'ORDEN_VENTA' and coalesce(e.bodega, v_bodega) = v_bodega
         and e.estado_nuevo = 'PENDIENTE_FACTURACION' and e.created_at >= v_ini_hoy - interval '14 days'),
    todo as (select * from mov where area is not null union all select * from pk),
    hoy as (select * from todo where fecha >= v_ini_hoy and usuario not in ('', 'APP', 'SISTEMA', 'APP_RF')),
    hist as (select area, sum(un) un, count(distinct date_trunc('hour', fecha)) horas
               from todo where fecha < v_ini_hoy group by area),
    a as (select x.area, x.orden from (values ('RECEPCION', 1), ('ALMACENAMIENTO', 2), ('REABASTECIMIENTO', 3),
                                              ('PICKING', 4), ('PACKING', 5), ('CONTEO', 6)) x(area, orden))
    select coalesce(jsonb_agg(jsonb_build_object(
             'area', a.area,
             'unidades_hoy', coalesce((select sum(un) from hoy where hoy.area = a.area), 0),
             'movimientos_hoy', (select count(*) from hoy where hoy.area = a.area),
             'operadores_hoy', (select count(distinct usuario) from hoy where hoy.area = a.area),
             'activos_60m', (select count(distinct usuario) from hoy where hoy.area = a.area and fecha >= now() - interval '60 minutes'),
             'unidades_60m', coalesce((select sum(un) from hoy where hoy.area = a.area and fecha >= now() - interval '60 minutes'), 0),
             'ritmo_hora_14d', (select round(un / nullif(horas, 0), 1) from hist where hist.area = a.area),
             'por_hora', (select jsonb_agg(coalesce((select sum(un) from hoy
                                                       where hoy.area = a.area and extract(hour from hoy.fecha at time zone v_tz) = hh), 0)
                                          order by hh)
                            from generate_series(6, 22) hh)
           ) order by a.orden), '[]'::jsonb)
      into v_areas from a;
  exception when others then null; end;

  begin   -- operadores de hoy
    with mov as (
      select h.fecha, upper(coalesce(h.usuario, '')) usuario, abs(coalesce(h.unidades_afectadas, 0)) un,
             case when h.tipo_movimiento like 'RECEPCION%' then 'RECEPCION'
                  when h.tipo_movimiento = 'ALMACENAMIENTO' then 'ALMACENAMIENTO'
                  when h.tipo_movimiento like 'MOVIMIENTO_PICKING%' then 'REABASTECIMIENTO'
                  when h.tipo_movimiento like 'SALIDA_PICKING%' then 'PICKING'
                  when h.tipo_movimiento like 'AJUSTE_CICLICO%' or h.tipo_movimiento like 'AJUSTE_INV%' then 'CONTEO'
             end area
        from historial_movimientos h
       where h.bodega = v_bodega and h.fecha >= v_ini_hoy),
    pk as (
      select e.created_at fecha, upper(coalesce(e.usuario, '')) usuario, 1 un, 'PACKING' area
        from wms_historial_estados e
       where e.entidad_tipo = 'ORDEN_VENTA' and coalesce(e.bodega, v_bodega) = v_bodega
         and e.estado_nuevo = 'PENDIENTE_FACTURACION' and e.created_at >= v_ini_hoy),
    hoy as (select * from (select * from mov where area is not null union all select * from pk) t
             where usuario not in ('', 'APP', 'SISTEMA', 'APP_RF'))
    select coalesce(jsonb_agg(z order by z.unidades desc), '[]'::jsonb) into v_ops
      from (select o.usuario,
                   coalesce((select u.nombre_completo from wms_usuarios u where upper(btrim(u.usuario)) = o.usuario limit 1), o.usuario) nombre,
                   (select h2.area from hoy h2 where h2.usuario = o.usuario group by h2.area order by sum(h2.un) desc, count(*) desc limit 1) area,
                   sum(o.un) unidades, count(*) movimientos,
                   to_char(min(o.fecha) at time zone v_tz, 'HH24:MI') primero,
                   to_char(max(o.fecha) at time zone v_tz, 'HH24:MI') ultimo,
                   round(extract(epoch from (now() - max(o.fecha))) / 60) min_sin_mov,
                   round(sum(o.un) / greatest(extract(epoch from (max(o.fecha) - min(o.fecha))) / 3600, 1)::numeric, 1) ritmo_hora
              from hoy o group by o.usuario) z;
  exception when others then null; end;

  return jsonb_build_object(
    'bodega', v_bodega,
    'generado', to_char(now() at time zone v_tz, 'DD-MM-YYYY HH24:MI'),
    'hora', to_char(now() at time zone v_tz, 'HH24:MI'),
    'tiempos', v_tiempos, 'entradas', v_entradas, 'salidas', v_salidas,
    'areas', v_areas, 'operadores', v_ops);
end $$;

-- Igual que el tablero (script 29): solo el PC
revoke all on function public.wms_consola_operacion(text) from public, anon, authenticated;
grant execute on function public.wms_consola_operacion(text) to service_role;

commit;

-- Prueba (solo lectura):  select jsonb_pretty(public.wms_consola_operacion('Bodega Santiago'));
