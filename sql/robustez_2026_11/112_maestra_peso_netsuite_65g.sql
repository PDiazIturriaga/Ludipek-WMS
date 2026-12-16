-- =====================================================================
-- LUDIPEK WMS · 112 MAESTRA: PESO DE NETSUITE (65 g) EN UNIDADES SIN PESO
--
-- 39 SKU GiGwi no tienen peso en la unidad (múltiplo 1) de la maestra y en NetSuite tienen 65 g.
-- Ese peso es genérico, pero sirve como referencia mientras no se pesen (peso_gr 65, peso_kg 0,065).
-- Solo completa donde el peso está vacío: no pisa ningún peso medido. Se puede ejecutar más de una vez.
-- Correr completo en una pestaña nueva del SQL editor, sin seleccionar texto.
-- =====================================================================
do $$
declare n int;
begin
  update maestra_sku m
     set peso_gr = 65, peso_kg = 0.065, updated_at = now()
    from (values ('6636'), ('6708'), ('6709'), ('6777'), ('6778'), ('6796'), ('6863'), ('6864'), ('6903'), ('6984B'), ('6985B'), ('6986'), ('6986B'), ('6989'), ('7052'), ('7055'), ('7057'), ('7456'), ('7462'), ('7529'), ('7530'), ('7531'), ('7533'), ('8458'), ('8459'), ('8460'), ('8490'), ('8493'), ('8497'), ('8513'), ('8518'), ('8539'), ('8540'), ('8541'), ('8542'), ('8549'), ('8561'), ('8562'), ('8563')) as x(sku)
   where upper(m.sku) = upper(x.sku)
     and m.multiplo = 1
     and m.activo
     and m.peso_gr is null;
  get diagnostics n = row_count;
  if n > 44 then
    raise exception 'WMS: % filas, más de las esperadas. No se cambió nada.', n;
  end if;
  raise notice 'Unidades con peso 65 g desde NetSuite: %', n;
end $$;

-- ---------------------------------------------------------------- verificación (solo lectura)
select count(*) filter (where peso_gr = 65) as con_65g,
       count(*) filter (where peso_gr is null) as aun_sin_peso
  from maestra_sku
 where multiplo = 1 and activo
   and upper(sku) in ('6636', '6708', '6709', '6777', '6778', '6796', '6863', '6864', '6903', '6984B', '6985B', '6986', '6986B', '6989', '7052', '7055', '7057', '7456', '7462', '7529', '7530', '7531', '7533', '8458', '8459', '8460', '8490', '8493', '8497', '8513', '8518', '8539', '8540', '8541', '8542', '8549', '8561', '8562', '8563');
-- FIN 112
