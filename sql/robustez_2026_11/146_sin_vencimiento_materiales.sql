-- =====================================================================
-- LUDIPEK WMS · 146 QUITAR «CONTROLA VENCIMIENTO» A 11 ARTÍCULOS QUE NETSUITE NO CONTROLA POR LOTE (23-12-2026)
--
-- El cruce de la maestra con NetSuite (22-12-2026) encontró 11 artículos en los que el WMS pide lote y vencimiento,
-- pero NetSuite no los controla por lote: exhibidores, cajas de kit, bolsas, muestras, la ruleta y la pala Two Brothers.
-- Al recibirlos o contarlos el WMS exigía un lote que NetSuite no puede recibir.
-- Este script deja requiere_vencimiento = false en esos 11 SKU (todos sus empaques) y anota cada cambio en
-- maestra_revision_log (accion FICHA, usuario CRUCE_NETSUITE). No toca stock, kardex ni lotes ya registrados.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  v_skus text[] := array['TBSCOOP1', 'LDPKB', 'LDPTNT', 'LDPCCD', 'ALMUES', 'INBCOUN', 'INBGIRSM', 'LDPCJG', 'ALEXP', 'LGEXH', 'LDPR'];
  v_n int;
begin
  insert into public.maestra_revision_log (sku, unidad_medida, multiplo, accion, campo, antes, despues, usuario)
  select m.sku, m.unidad_medida, m.multiplo, 'FICHA', 'requiere_vencimiento', coalesce(m.requiere_vencimiento::text, 'null'),
         'false (cruce NetSuite: no controla lote)', 'CRUCE_NETSUITE'
    from public.maestra_sku m
   where upper(m.sku) = any(v_skus) and m.requiere_vencimiento is distinct from false;

  update public.maestra_sku m set requiere_vencimiento = false, updated_at = now()
   where upper(m.sku) = any(v_skus) and m.requiere_vencimiento is distinct from false;
  get diagnostics v_n = row_count;
  raise notice 'Sin control de vencimiento: % fila(s) de maestra', v_n;
end $$;

-- Verificación (solo lectura): los 11 deben salir con requiere_vencimiento = false
-- select json_agg(x) from (select sku, unidad_medida, multiplo, requiere_vencimiento from maestra_sku
--   where upper(sku) in ('TBSCOOP1','LDPKB','LDPTNT','LDPCCD','ALMUES','INBCOUN','INBGIRSM','LDPCJG','ALEXP','LGEXH','LDPR')
--   order by sku, multiplo) x;
-- FIN 146
