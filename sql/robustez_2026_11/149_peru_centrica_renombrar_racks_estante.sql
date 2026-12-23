-- =====================================================================
-- LUDIPEK WMS · 149 PERÚ CÉNTRICA: RENOMBRAR RACKS B-E → A-D Y ESTANTE EA → E1  (requiere 148)
--
-- Pedido de Perú: los racks pasan a llamarse A, B, C y D (en el mismo orden) y el estante pasa a E1.
--   Rack B (12 col × 3 niv) → Rack A      B-01-01 … B-12-03  →  A-01-01 … A-12-03
--   Rack C (20 × 4)         → Rack B      C-01-01 … C-20-04  →  B-01-01 … B-20-04
--   Rack D (24 × 5)         → Rack C      D-01-01 … D-24-05  →  C-01-01 … C-24-05
--   Rack E (20 × 4)         → Rack D      E-01-01 … E-20-04  →  D-01-01 … D-20-04
--   Estante A (3 pos × 4)   → Estante E1  EA-01-01 … EA-03-04 → E1-01-01 … E1-03-04
-- Refrigeradoras (R-xx-xx) y pisos (P1 … P5) no cambian. Capacidades y tipo (picking / reserva) se mantienen.
--
-- Seguridad: solo renombra si en Céntrica NO hay stock, movimientos de Kardex ni picking fijo en los códigos
-- antiguos (el Kardex es inmutable: si ya hubiera movimientos, el script se detiene y no cambia nada).
-- También agrega E1 a las reglas de picking, al normalizador de ubicaciones (E10102 → E1-01-02) y al pasillo
-- del inventario general. Santiago y Concepción no usan estos códigos: para ellas nada cambia.
-- Se puede ejecutar más de una vez (si ya está renombrado, solo lo informa).
-- Ejecutar el archivo completo, sin seleccionar texto. NO volver a ejecutar el 148 después de este.
-- =====================================================================
begin;

-- ------------------------------------------------------------ 1) reglas de picking (se suma E1; EA queda por compatibilidad)
create or replace function public.wms_es_ubicacion_picking(p text)
returns boolean language sql immutable as $$
  select upper(btrim(coalesce(p, ''))) ~ '^[A-Z]-[0-9]{2}-01$'
      or upper(btrim(coalesce(p, ''))) in ('FARMACIA', 'ESTANTE-GIWI')
      -- Perú Céntrica (scripts 148 y 149): estante E1 (antes EA), refrigeradoras y piso P1
      or upper(btrim(coalesce(p, ''))) ~ '^E[1A]-[0-9]{2}-[0-9]{2}$'
      or upper(btrim(coalesce(p, ''))) ~ '^R-[0-9]{2}-[0-9]{2}$'
      or upper(btrim(coalesce(p, ''))) ~ '^P1-[0-9]{2}$';
$$;

-- ------------------------------------------------------------ 2) normalizador: E10102 / E1 01 02 → E1-01-02
create or replace function public.wms_normalizar_ubicacion(p text)
returns text language sql immutable as $$
  with b as (
    select regexp_replace(
             regexp_replace(
               regexp_replace(upper(btrim(coalesce(p, ''))), '^RACK\s*', ''),
               '\s+', '-', 'g'),
             '-+', '-', 'g') s
  )
  select case
           when s ~ '^[A-Z]-?[0-9]{2}-?[0-9]{2}$'
             then substr(replace(s, '-', ''), 1, 1) || '-' || substr(replace(s, '-', ''), 2, 2) || '-' || substr(replace(s, '-', ''), 4, 2)
           when s ~ '^(MK|ME|BE)-?[0-9]{2}-?[0-9]{2}$'
             then substr(replace(s, '-', ''), 1, 2) || '-' || substr(replace(s, '-', ''), 3, 2) || '-' || substr(replace(s, '-', ''), 5, 2)
           -- Estante E1 de Perú Céntrica (script 149)
           when s ~ '^E1-?[0-9]{2}-?[0-9]{2}$'
             then 'E1-' || substr(replace(s, '-', ''), 3, 2) || '-' || substr(replace(s, '-', ''), 5, 2)
           else s
         end
  from b;
$$;

-- ------------------------------------------------------------ 3) pasillo del inventario general (E1 se agrupa como "E1")
create or replace function public.wms_invgen_pasillo(p text)
returns text language sql immutable as $$
  select case
           when upper(btrim(coalesce(p, ''))) ~ '^[A-Z]{1,2}-[0-9]{2}-[0-9]{2}$' then split_part(upper(btrim(p)), '-', 1)
           when upper(btrim(coalesce(p, ''))) ~ '^[A-Z]{1,2}-[0-9]{2}$' then split_part(upper(btrim(p)), '-', 1)   -- piso A-01
           when upper(btrim(coalesce(p, ''))) ~ '^[0-9]{1,2}$' then 'PLAYON'                                     -- columnas 05..15
           when upper(btrim(coalesce(p, ''))) ~ '^P[0-9]-[0-9]{2}$' then split_part(upper(btrim(p)), '-', 1)      -- pisos de Perú P1..P5
           when upper(btrim(coalesce(p, ''))) ~ '^E1-[0-9]{2}-[0-9]{2}$' then 'E1'                                -- estante E1 de Perú
           else upper(btrim(coalesce(p, '')))
         end;
$$;

-- ------------------------------------------------------------ 4) renombrar las ubicaciones de Céntrica
do $$
declare
  v_bod   constant text := 'Bodega Peru Centrica';
  v_viejo constant text := '^([B-E]|EA)-[0-9]{2}-[0-9]{2}$';
  v_antiguas int; v_nuevas int; v_stock int; v_kardex int; v_pick int;
  v_a int; v_b int; v_c int; v_d int; v_e1 int;
begin
  -- El estante sirve de marca: si ya no hay EA y sí hay E1, el renombre ya se hizo
  select count(*) filter (where upper(codigo_ubicacion) ~ '^EA-[0-9]{2}-[0-9]{2}$'),
         count(*) filter (where upper(codigo_ubicacion) ~ '^E1-[0-9]{2}-[0-9]{2}$')
    into v_antiguas, v_nuevas
    from public.bodega_ubicaciones where bodega = v_bod;
  if v_antiguas = 0 then
    raise notice '%', case when v_nuevas > 0 then 'Céntrica ya estaba renombrada (racks A-D y estante E1): no se cambió nada.'
                           else 'Céntrica no tiene el estante EA del script 148: no se cambió nada (revisar si se ejecutó el 148).' end;
    return;
  end if;

  select count(*) into v_nuevas from public.bodega_ubicaciones
   where bodega = v_bod and upper(codigo_ubicacion) ~ '^(A-[0-9]{2}-[0-9]{2}|E1-[0-9]{2}-[0-9]{2})$';
  if v_nuevas > 0 then
    raise exception 'WMS 149: Céntrica ya tiene % ubicaciones A-xx-xx / E1-xx-xx junto a las antiguas. Revisar antes de renombrar (no se cambió nada).', v_nuevas;
  end if;

  select count(*) into v_stock from public.bodega_inventario_ubicacion
   where bodega = v_bod and upper(codigo_ubicacion) ~ v_viejo;
  select count(*) into v_kardex from public.historial_movimientos
   where bodega = v_bod and (upper(coalesce(ubicacion_origen, '')) ~ v_viejo or upper(coalesce(ubicacion_destino, '')) ~ v_viejo);
  select count(*) into v_pick from public.wms_ubicacion_picking_sku
   where bodega = v_bod and upper(ubicacion) ~ v_viejo;
  if v_stock + v_kardex + v_pick > 0 then
    raise exception 'WMS 149: no se renombra porque los códigos antiguos ya se usaron en Céntrica (stock: %, Kardex: %, picking fijo: %). No se cambió nada.',
      v_stock, v_kardex, v_pick;
  end if;

  -- En orden, para que ningún código nuevo choque con uno que todavía no se renombra: B→A, C→B, D→C, E→D
  update public.bodega_ubicaciones set codigo_ubicacion = 'A' || substr(upper(codigo_ubicacion), 2), zona = 'RACK A', pasillo = 'A', rack = 'A'
   where bodega = v_bod and upper(codigo_ubicacion) ~ '^B-[0-9]{2}-[0-9]{2}$';
  get diagnostics v_a = row_count;
  update public.bodega_ubicaciones set codigo_ubicacion = 'B' || substr(upper(codigo_ubicacion), 2), zona = 'RACK B', pasillo = 'B', rack = 'B'
   where bodega = v_bod and upper(codigo_ubicacion) ~ '^C-[0-9]{2}-[0-9]{2}$';
  get diagnostics v_b = row_count;
  update public.bodega_ubicaciones set codigo_ubicacion = 'C' || substr(upper(codigo_ubicacion), 2), zona = 'RACK C', pasillo = 'C', rack = 'C'
   where bodega = v_bod and upper(codigo_ubicacion) ~ '^D-[0-9]{2}-[0-9]{2}$';
  get diagnostics v_c = row_count;
  update public.bodega_ubicaciones set codigo_ubicacion = 'D' || substr(upper(codigo_ubicacion), 2), zona = 'RACK D', pasillo = 'D', rack = 'D'
   where bodega = v_bod and upper(codigo_ubicacion) ~ '^E-[0-9]{2}-[0-9]{2}$';
  get diagnostics v_d = row_count;
  update public.bodega_ubicaciones set codigo_ubicacion = 'E1' || substr(upper(codigo_ubicacion), 3), zona = 'ESTANTE E1', pasillo = 'E1', rack = 'E1'
   where bodega = v_bod and upper(codigo_ubicacion) ~ '^EA-[0-9]{2}-[0-9]{2}$';
  get diagnostics v_e1 = row_count;

  raise notice 'Céntrica renombrada: rack A % (antes B), rack B % (antes C), rack C % (antes D), rack D % (antes E), estante E1 % (antes EA).',
    v_a, v_b, v_c, v_d, v_e1;
end $$;

commit;

-- Verificación (solo lectura): A 36 · B 80 · C 120 · D 80 · ESTANTE E1 12 (más refrigeradoras 35 y pisos 51 = 414)
-- select json_agg(x) from (
--   select zona, count(*) ubicaciones, count(*) filter (where public.wms_es_ubicacion_picking(codigo_ubicacion)) picking,
--          min(codigo_ubicacion) desde, max(codigo_ubicacion) hasta
--     from public.bodega_ubicaciones where bodega = 'Bodega Peru Centrica' group by zona order by zona) x;
