-- =====================================================================
-- 147 · LAT657 (CHURU CAT VARIETY SALMON 14GR/50 TUBES): código de barras de la unidad
-- La maestra tenía 8789387702937 (mal digitado desde AppSheet). Bodega escaneó el producto: 8859387702937.
-- Cambia solo la fila de la unidad de LAT657 en la maestra del WMS y en las copias de inventario
-- (Perú y Concepción) si la tienen con el código antiguo. La caja master (28859387702917) no se toca.
-- No toca stock, kardex, lotes ni recepciones. Queda en maestra_revision_log. Se puede ejecutar más de una vez.
-- Ejecutar el archivo completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  v_sku   text := 'LAT657';
  v_viejo text := '8789387702937';
  v_nuevo text := '8859387702937';
  v_otro  text;
  v_n int; v_pe int := 0; v_cc int := 0;
begin
  -- El código nuevo no puede estar en otro SKU
  select string_agg(distinct m.sku, ', ') into v_otro
    from public.maestra_sku m
   where btrim(m.codigo_barras) = v_nuevo and upper(m.sku) <> v_sku;
  if v_otro is not null then
    raise exception 'El código % ya está en otro SKU de la maestra: %. No se cambió nada.', v_nuevo, v_otro;
  end if;

  insert into public.maestra_revision_log (sku, unidad_medida, multiplo, accion, campo, antes, despues, usuario)
  select m.sku, m.unidad_medida, m.multiplo, 'CODIGO', 'codigo_barras', m.codigo_barras,
         v_nuevo || ' (escaneado en bodega)', 'CRUCE_NETSUITE'
    from public.maestra_sku m
   where upper(m.sku) = v_sku and btrim(m.codigo_barras) = v_viejo;

  update public.maestra_sku m set codigo_barras = v_nuevo, updated_at = now()
   where upper(m.sku) = v_sku and btrim(m.codigo_barras) = v_viejo;
  get diagnostics v_n = row_count;

  if to_regclass('peru.maestra') is not null then
    execute 'update peru.maestra set codigo_barras = $1, actualizado_en = now()
              where upper(sku) = $2 and btrim(codigo_barras) = $3' using v_nuevo, v_sku, v_viejo;
    get diagnostics v_pe = row_count;
  end if;
  if to_regclass('ccp.maestra') is not null then
    execute 'update ccp.maestra set codigo_barras = $1, actualizado_en = now()
              where upper(sku) = $2 and btrim(codigo_barras) = $3' using v_nuevo, v_sku, v_viejo;
    get diagnostics v_cc = row_count;
  end if;

  update public.maestra_revision_confirmar
     set motivo = replace(motivo, v_viejo, v_nuevo)
   where upper(sku) = v_sku and motivo like '%' || v_viejo || '%';

  raise notice 'LAT657: % fila(s) de la maestra, % en inventario Perú, % en inventario Concepción', v_n, v_pe, v_cc;
end $$;

-- Verificación (solo lectura): debe salir la UNIDAD con 8859387702937 y la CAJA_MASTER con 28859387702917
-- select json_agg(x) from (select sku, unidad_medida, multiplo, codigo_barras from public.maestra_sku
--   where upper(sku) = 'LAT657' order by multiplo) x;
