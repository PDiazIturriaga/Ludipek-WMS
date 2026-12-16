-- =====================================================================
-- LUDIPEK WMS · 107 MAESTRA: TIPO "CAJA-MASTER" Y MEDIDAS COPIADAS
--
-- A) 41 filas tienen unidad_medida 'CAJA-MASTER' (con guion). El WMS solo reconoce 'CAJA_MASTER':
--    recepción, inventario general y exportación no veían el múltiplo de la caja. Se corrige el texto.
--    Si un SKU ya tuviera la misma fila como CAJA_MASTER, esa fila no se toca y se informa.
-- B) Medidas y peso (kg) copiados de la caja: en la carga inicial (Excel del 20-10-2026) alto, ancho, largo
--    y peso_kg de la caja master se copiaron a las filas UNIDAD y DISPLAY (~268 SKU). Volumen y peso_gr SÍ son
--    propios de cada presentación y NO se tocan. En las filas más chicas del mismo SKU:
--      · alto/ancho/largo idénticos a los de la caja → quedan vacíos ("sin medida").
--      · peso_kg idéntico al de la caja → pasa a peso_gr / 1000 (su propio peso); si no tiene peso_gr ≥ 1 g,
--        queda vacío.
-- C) Los códigos "SKU-MASTER" NO se cambian: son marcadores de la carga inicial (el código no puede
--    quedar vacío y no debe ser el EAN de la unidad). Al final se listan para reemplazarlos por el código
--    real de la caja (DUN-14) desde el celular (Maestra → escanear la caja).
-- No borra filas. Se puede ejecutar más de una vez.
-- Todo va en UN solo bloque (do $$): se aplica completo o nada, aunque el editor no respete begin/commit.
-- =====================================================================
do $$
declare
  n_a int; n_total int;
begin
  -- A) CAJA-MASTER → CAJA_MASTER (si no choca con una fila igual ya existente)
  update maestra_sku m
     set unidad_medida = 'CAJA_MASTER', updated_at = now()
   where m.unidad_medida = 'CAJA-MASTER'
     and not exists (select 1 from maestra_sku x
                      where x.sku = m.sku and x.codigo_barras = m.codigo_barras and x.unidad_medida = 'CAJA_MASTER');
  get diagnostics n_a = row_count;

  -- B) filas más chicas con medidas y/o peso_kg idénticos a los de su caja master
  n_total := (
    select count(*)
      from maestra_sku m
      join maestra_sku c on c.sku = m.sku and c.unidad_medida = 'CAJA_MASTER'
     where m.unidad_medida <> 'CAJA_MASTER'
       and coalesce(m.multiplo, 1) < coalesce(c.multiplo, 1)
       and ((m.alto_cm is not null and m.ancho_cm is not null and m.largo_cm is not null
             and m.alto_cm = c.alto_cm and m.ancho_cm = c.ancho_cm and m.largo_cm = c.largo_cm)
            or (m.peso_kg is not null and m.peso_kg = c.peso_kg)));

  if n_total > 700 then
    raise exception 'WMS: % filas con medidas/peso copiados, más de lo esperado (~370). No se cambió nada.', n_total;
  end if;

  update maestra_sku m
     set alto_cm  = case when x.dim_copiada then null else m.alto_cm end,
         ancho_cm = case when x.dim_copiada then null else m.ancho_cm end,
         largo_cm = case when x.dim_copiada then null else m.largo_cm end,
         peso_kg  = case when x.peso_copiado then (case when m.peso_gr >= 1 then round(m.peso_gr / 1000.0, 4) end)
                         else m.peso_kg end,
         updated_at = now()
    from (
      select m2.sku, m2.codigo_barras, m2.unidad_medida,
             bool_or(m2.alto_cm is not null and m2.ancho_cm is not null and m2.largo_cm is not null
                     and m2.alto_cm = c.alto_cm and m2.ancho_cm = c.ancho_cm and m2.largo_cm = c.largo_cm) as dim_copiada,
             bool_or(m2.peso_kg is not null and m2.peso_kg = c.peso_kg) as peso_copiado
        from maestra_sku m2
        join maestra_sku c on c.sku = m2.sku and c.unidad_medida = 'CAJA_MASTER'
       where m2.unidad_medida <> 'CAJA_MASTER'
         and coalesce(m2.multiplo, 1) < coalesce(c.multiplo, 1)
       group by 1, 2, 3
    ) x
   where m.sku = x.sku and m.codigo_barras = x.codigo_barras and m.unidad_medida = x.unidad_medida
     and (x.dim_copiada or x.peso_copiado);
end $$;

-- ---------------------------------------------------------------- verificación (solo lectura)
select 'A) filas que siguen con CAJA-MASTER (deben ser 0, o las que chocaban)' as revision, count(*)::text as cantidad
  from maestra_sku where unidad_medida = 'CAJA-MASTER'
union all
select 'B) filas que aún tienen medidas copiadas de la caja (debe ser 0)', count(*)::text
  from maestra_sku m join maestra_sku c on c.sku = m.sku and c.unidad_medida = 'CAJA_MASTER'
 where m.unidad_medida <> 'CAJA_MASTER' and coalesce(m.multiplo, 1) < coalesce(c.multiplo, 1)
   and m.alto_cm = c.alto_cm and m.ancho_cm = c.ancho_cm and m.largo_cm = c.largo_cm
union all
select 'B) filas que aún tienen el peso_kg de la caja (0 o pocas: las corrige el script 109)', count(*)::text
  from maestra_sku m join maestra_sku c on c.sku = m.sku and c.unidad_medida = 'CAJA_MASTER'
 where m.unidad_medida <> 'CAJA_MASTER' and coalesce(m.multiplo, 1) < coalesce(c.multiplo, 1)
   and m.peso_kg = c.peso_kg
union all
select 'Filas modificadas en los últimos 15 minutos', count(*)::text
  from maestra_sku where updated_at >= now() - interval '15 minutes'
union all
select 'C) cajas master con código marcador (falta el DUN real)', count(*)::text
  from maestra_sku where unidad_medida = 'CAJA_MASTER' and codigo_barras ilike '%-MASTER';

-- ---------------------------------------------------------------- lista para completar (solo lectura)
-- select sku, descripcion, multiplo, codigo_barras as codigo_marcador
--   from maestra_sku where unidad_medida = 'CAJA_MASTER' and codigo_barras ilike '%-MASTER' order by sku;
-- FIN 107
