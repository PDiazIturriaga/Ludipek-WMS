-- =====================================================================
-- LUDIPEK WMS · 116 MAESTRA: CORRECCIONES QUE QUEDARON DESPUÉS DEL 115 (16-12-2026)
--
-- Sale del cruce de la maestra de hoy (después de los scripts 111 y 115):
--   A) VPCO50907CL (antes 50907CL): intercambia los pesos de unidad (458 g) y display de 4 (101 g).
--      El 115 no lo tomó porque el SKU ya se había homologado. La caja de 48 pesa 6.000 g = 125 g/u,
--      así que la unidad es la de 101 g.
--   B) USA741 display: 850030015065 (dígito verificador imposible) → 10850030015065.
--      Es el GTIN-14 de la misma base que su caja master 20850030015062 (display = 1…, caja = 2…).
--   C) BFPC-I618953 y BFPDM-I618954 tienen dos filas UNIDAD: una con el EAN y otra con el código de
--      artículo de NetSuite (I618953 / I618954, que no es código de barras y tiene otro peso).
--      Inactiva la fila del código de artículo, solo si queda activa la fila con EAN.
-- Cada cambio solo se aplica si la fila sigue con el valor de hoy. Nunca borra filas.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  n_a int; n_b int; n_c int;
begin
  -- A) Pesos cruzados
  update maestra_sku m
     set peso_gr = case m.unidad_medida when 'UNIDAD' then 101 else 458 end, updated_at = now()
   where m.sku = 'VPCO50907CL' and m.activo
     and ((m.unidad_medida = 'UNIDAD' and m.multiplo = 1 and m.peso_gr = 458)
       or (m.unidad_medida = 'DISPLAY' and m.multiplo = 4 and m.peso_gr = 101));
  get diagnostics n_a = row_count;

  -- B) Código de display deducido
  update maestra_sku m set codigo_barras = '10850030015065', updated_at = now()
   where m.sku = 'USA741' and m.unidad_medida = 'DISPLAY' and m.codigo_barras = '850030015065' and m.activo
     and not exists (select 1 from maestra_sku z where z.codigo_barras = '10850030015065');
  get diagnostics n_b = row_count;

  -- C) Fila UNIDAD con código de artículo NetSuite, cuando existe la fila con EAN
  update maestra_sku m set activo = false, updated_at = now()
   where m.sku in ('BFPC-I618953','BFPDM-I618954') and m.activo
     and m.unidad_medida = 'UNIDAD' and m.multiplo = 1 and m.codigo_barras = substr(m.sku, strpos(m.sku, '-') + 1)
     and exists (select 1 from maestra_sku e
                  where e.sku = m.sku and e.activo and e.unidad_medida = 'UNIDAD' and e.multiplo = 1
                    and e.codigo_barras ~ '^[0-9]{13}$');
  get diagnostics n_c = row_count;

  if n_a > 2 or n_b > 1 or n_c > 2 then
    raise exception 'WMS: más filas de las esperadas (A % / B % / C %). No se cambió nada.', n_a, n_b, n_c;
  end if;
  raise notice 'A pesos VPCO50907CL %, B display USA741 %, C filas I6189xx inactivadas %', n_a, n_b, n_c;
end $$;
