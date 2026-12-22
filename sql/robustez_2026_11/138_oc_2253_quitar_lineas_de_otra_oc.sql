-- =====================================================================
-- LUDIPEK WMS · 138 OC 2253 (Inaba PO185): QUITAR LAS LÍNEAS QUE NO SON DE ESTA OC (22-12-2026)
--
-- Al cargar la OC 2253 desde NetSuite, la búsqueda también trajo las líneas de otra OC cuya nota contiene
-- "2253" (error corregido en m1_recepcion.py). Por eso la OC quedó con 37 SKU en el WMS, y en NetSuite tiene 16:
--   USA611, USA612, USA625, USA626, USA635, USA638, USA646, USA647, USA651, LAT657, USA681, USA682,
--   USA706L, USA707L, USA708L, USD622
-- Este script borra de la OC 2253 del WMS SOLO las líneas de SKU que no están en esa lista Y que no tienen
-- nada recibido (ni pallets en registro_recepcion ni packing list). Si alguna tiene algo, NO se toca y se avisa.
-- No toca stock, kardex, pallets ni las líneas de la OC de NetSuite.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  v_asn  bigint;
  v_ok   text[] := array['USA611','USA612','USA625','USA626','USA635','USA638','USA646','USA647','USA651','LAT657',
                         'USA681','USA682','USA706L','USA707L','USA708L','USD622'];
  v_borr int;
  v_con  text;
begin
  v_asn := (select id from public.asn_cabecera
             where numero_oc = '2253' and codigo_asn like 'OC-2253%' order by id limit 1);
  if v_asn is null then
    raise exception 'No se encontró la OC 2253 en el WMS';
  end if;

  -- líneas de otra OC que SÍ tienen algo recibido: no se tocan (se informan)
  v_con := (select string_agg(d.sku, ', ' order by d.sku)
    from public.asn_detalle d
   where d.asn_id = v_asn and upper(btrim(d.sku)) <> all(v_ok)
     and (exists (select 1 from public.registro_recepcion r where r.asn_id = v_asn and upper(btrim(r.sku)) = upper(btrim(d.sku)))
          or exists (select 1 from public.asn_packing_list_detalle p
                      where p.asn_detalle_id = d.id or (p.asn_id = v_asn and upper(btrim(p.sku)) = upper(btrim(d.sku))))));

  delete from public.asn_detalle d
   where d.asn_id = v_asn and upper(btrim(d.sku)) <> all(v_ok)
     and not exists (select 1 from public.registro_recepcion r where r.asn_id = v_asn and upper(btrim(r.sku)) = upper(btrim(d.sku)))
     and not exists (select 1 from public.asn_packing_list_detalle p
                      where p.asn_detalle_id = d.id or (p.asn_id = v_asn and upper(btrim(p.sku)) = upper(btrim(d.sku))));
  get diagnostics v_borr = row_count;
  raise notice 'OC 2253 (id %): % línea(s) de otra OC eliminadas. Con recepción, no tocadas: %', v_asn, v_borr, coalesce(v_con, 'ninguna');
end $$;

-- Verificación (solo lectura, en otra pestaña): deben quedar los 16 SKU de NetSuite
-- select json_agg(x) from (select d.sku, d.unidades_esperadas,
--        (select coalesce(sum(r.unidades_totales), 0) from registro_recepcion r where r.asn_id = d.asn_id and r.sku = d.sku) recibido
--   from asn_detalle d where d.asn_id = 63 order by d.sku) x;
-- FIN 138
