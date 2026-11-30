-- =====================================================================
-- LUDIPEK WMS · 77 INFORMACIÓN DE RECEPCIÓN DEL STOCK ACTUAL (velocidad del PC)  (requiere 21)
-- Antes, Almacenamiento e Inventario descargaban TODO el historial de registro_recepcion (de ambas bodegas,
-- todas las columnas, cortado en 4.000 filas) cada vez que se abría la pantalla, solo para completar datos de
-- los pallets en stock y saber qué hay en el andén. Esta función entrega en UNA consulta solo lo necesario:
--   · anden: LPN pendientes de ubicar (misma regla de wms_lpns_en_anden)
--   · rec:   la última fila de recepción de cada LPN que hoy está en stock o en el andén
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

create or replace function public.wms_info_recepcion_stock(p_bodega text)
returns jsonb language sql stable security definer set search_path = public as $$
  with b as (select public.wms_bodega_valida(p_bodega) bodega),
  anden as (select lpn from public.wms_lpns_en_anden(p_bodega)),
  en_stock as (
    select distinct upper(btrim(i.lpn)) lpn
      from bodega_inventario_ubicacion i, b
     where i.bodega = b.bodega and coalesce(btrim(i.lpn), '') <> ''
  ),
  objetivo as (select lpn from anden union select lpn from en_stock),
  rec as (
    select distinct on (upper(btrim(r.lpn))) r.*
      from registro_recepcion r, b
     where r.bodega = b.bodega and upper(btrim(r.lpn)) in (select lpn from objetivo)
     order by upper(btrim(r.lpn)), r.id desc
  )
  select jsonb_build_object(
    'anden', coalesce((select jsonb_agg(lpn) from anden), '[]'::jsonb),
    'rec', coalesce((select jsonb_agg(to_jsonb(rec)) from rec), '[]'::jsonb));
$$;

grant execute on function public.wms_info_recepcion_stock(text) to authenticated, service_role;

commit;
-- FIN 77
