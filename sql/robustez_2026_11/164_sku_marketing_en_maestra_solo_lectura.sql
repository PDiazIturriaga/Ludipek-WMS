-- =====================================================================
-- LUDIPEK WMS · 164 ¿LOS SKU DE MARKETING SALEN EN LAS SUGERENCIAS DEL CONTEO?  (SOLO LECTURA, no cambia nada)
-- Las sugerencias del inventario general buscan en maestra_sku (SKU, descripción o código de barras) y
-- omiten las filas con activo = false. Este chequeo toma los SKU que hoy están en ubicaciones de marketing
-- de Santiago (MK, MKT, MT, EM o zona con "MARKET") y dice cuáles están en la maestra, cuáles inactivos
-- y cuáles no existen (esos no salen en las sugerencias ni se pueden contar escribiendo el SKU).
-- Ejecutar completo en una pestaña nueva y copiar el resultado (o adjuntarlo).
-- =====================================================================
with ubic_mk as (
  select upper(btrim(b.codigo_ubicacion)) cod
    from public.bodega_ubicaciones b
   where b.bodega = 'Bodega Santiago'
     and (upper(b.codigo_ubicacion) ~ '^(MK|MKT|MT|EM)[-0-9]' or coalesce(b.zona, '') ~* 'MARKET|MKT')
), sku_mk as (
  select upper(btrim(i.sku)) sku, count(distinct upper(i.codigo_ubicacion)) n_ubic, sum(coalesce(i.cantidad_unidades, 0)) unid,
         string_agg(distinct upper(i.codigo_ubicacion), ', ') ubicaciones
    from public.bodega_inventario_ubicacion i
   where coalesce(i.bodega, 'Bodega Santiago') = 'Bodega Santiago'
     and (upper(btrim(i.codigo_ubicacion)) in (select cod from ubic_mk)
          or upper(i.codigo_ubicacion) ~ '^(MK|MKT|MT|EM)[-0-9]')
   group by 1
), cruce as (
  select s.*,
         exists (select 1 from public.maestra_sku m where upper(m.sku) = s.sku) en_maestra,
         exists (select 1 from public.maestra_sku m where upper(m.sku) = s.sku and coalesce(m.activo, true)) activo,
         (select m.descripcion from public.maestra_sku m where upper(m.sku) = s.sku limit 1) descripcion
    from sku_mk s
)
select json_build_object(
  'ubicaciones_marketing', (select count(*) from ubic_mk),
  'ejemplo_ubicaciones', (select json_agg(cod) from (select cod from ubic_mk order by cod limit 12) q),
  'skus_en_marketing', (select count(*) from cruce),
  'salen_en_sugerencias', (select count(*) from cruce where activo),
  'inactivos_no_salen', (select coalesce(json_agg(json_build_object('sku', sku, 'descripcion', descripcion, 'ubicaciones', ubicaciones, 'unidades', unid)), '[]'::json)
                           from cruce where en_maestra and not activo),
  'no_estan_en_maestra', (select coalesce(json_agg(json_build_object('sku', sku, 'ubicaciones', ubicaciones, 'unidades', unid)), '[]'::json)
                            from cruce where not en_maestra),
  'ejemplos_que_si_salen', (select json_agg(json_build_object('sku', sku, 'descripcion', descripcion)) from (
                              select * from cruce where activo order by unid desc limit 10) q)
) as revision_164;
-- FIN 164
