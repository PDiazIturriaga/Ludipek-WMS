-- =====================================================================
-- LUDIPEK WMS · 110 MAESTRA: INACTIVAR SKU QUE NO SON PRODUCTOS REALES (AMER-* y códigos de orden Feral)
--
-- Los 12 SKU AMER-* se cargaron por fuera el 27-10-2026 (carga masiva): código de barras = SKU, tipo "UN"
-- y la cantidad por pallet como múltiplo. No existen en NetSuite; el producto real son los SKU ALxx.
-- Revisado el 15-12-2026: no tienen stock, recepciones ni líneas de OC.
-- Además 1003600, 1004700, F000002 y F000003: códigos de la orden del proveedor Landguth (Feral) cargados
-- como SKU el 20-10-2026. F000002 y F000003 son líneas de COSTO (pallets y documentos de exportación), no
-- productos. Solo están en las OC GVKR-26010870 y GVKR-26010855, completadas y con 0 unidades recibidas.
-- Quedan inactivos (no se borran). Por seguridad, si alguno llegara a tener stock, recepciones, o una OC
-- que no esté completada, ese SKU no se toca. Se puede ejecutar más de una vez.
-- =====================================================================
do $$
declare n int;
begin
  update maestra_sku m
     set activo = false, updated_at = now()
   where (upper(m.sku) like 'AMER-%' or upper(m.sku) in ('1003600', '1004700', 'F000002', 'F000003'))
     and m.activo is not false
     and not exists (select 1 from bodega_inventario_ubicacion b where upper(b.sku) = upper(m.sku))
     and not exists (select 1 from registro_recepcion r where upper(r.sku) = upper(m.sku))
     and not exists (select 1 from asn_detalle d join asn_cabecera a on a.id = d.asn_id
                      where upper(d.sku) = upper(m.sku) and coalesce(a.estado, '') <> 'COMPLETADO');
  get diagnostics n = row_count;
  if n > 16 then
    raise exception 'WMS: % filas, más de las 16 esperadas. No se cambió nada.', n;
  end if;
end $$;

-- ---------------------------------------------------------------- verificación (solo lectura)
select upper(sku) as sku, descripcion, activo
  from maestra_sku
 where upper(sku) like 'AMER-%' or upper(sku) in ('1003600', '1004700', 'F000002', 'F000003')
 order by 1;
-- FIN 110
