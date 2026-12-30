-- =====================================================================
-- LUDIPEK WMS · 165 MAESTRA: MARCA A LOS 68 SKU QUE NO TENÍAN (30-12-2026)
--
-- Según la revisión del 30-12 (todos con 0 unidades en el WMS):
--   · MARKETING (11): material POP y de activaciones. Con esta marca dejan de salir en las
--     sugerencias de "Movimiento a picking (FEFO)" del celular.
--       ALEXP, ALMUES, INBCOUN, INBGIRSM, LDPCCD, LDPCJG, LDPKB, LDPR, LDPTNT, LGEXH, MOBILIARIO01
--   · MSD (31): medicamentos MSD (Bravecto, Nobivac, Numelvi, Endal, Mometamax), SKU que empiezan con MS.
--   · ACANA (4) y ORIJEN (13): productos de Perú (SKU CAC… y COR…).
--   · INABA (9): Churu de Perú USA825, USA826, USA828, USA841, USA843, USA844, USA851, USA852, USA854.
-- Solo cambia la columna marca, y solo donde hoy está vacía. No toca stock, kardex ni otros datos.
-- Se detiene sin cambiar nada si algún grupo no tiene la cantidad esperada de SKU.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  v_mkt text[] := array['ALEXP', 'ALMUES', 'INBCOUN', 'INBGIRSM', 'LDPCCD', 'LDPCJG', 'LDPKB', 'LDPR', 'LDPTNT', 'LGEXH', 'MOBILIARIO01'];
  v_inaba text[] := array['USA825', 'USA826', 'USA828', 'USA841', 'USA843', 'USA844', 'USA851', 'USA852', 'USA854'];
  g record;
  n int;
  v_filas int;
  v_total int := 0;
begin
  create temp table t165 on commit drop as
  select q.sku,
         case when q.sku = any (v_mkt) then 'MARKETING'
              when q.sku = any (v_inaba) then 'INABA'
              when q.sku like 'MS%' then 'MSD'
              when q.sku like 'CAC%' then 'ACANA'
              when q.sku like 'COR%' then 'ORIJEN' end marca
    from (select distinct upper(btrim(m.sku)) sku from public.maestra_sku m
           where nullif(btrim(coalesce(m.marca, '')), '') is null) q;
  delete from t165 where marca is null;

  -- Cantidad esperada por grupo (si ya se corrió, todos quedan en 0: no hace nada)
  for g in select * from (values ('MARKETING', 11), ('MSD', 31), ('ACANA', 4), ('ORIJEN', 13), ('INABA', 9)) x(marca, esperado) loop
    select count(*) into n from t165 where marca = g.marca;
    if n not in (0, g.esperado) then
      raise exception 'WMS 165: esperaba % SKU sin marca para %, hay %. No se cambió nada: avísame.', g.esperado, g.marca, n;
    end if;
  end loop;

  update public.maestra_sku m
     set marca = t.marca
    from t165 t
   where upper(btrim(m.sku)) = t.sku
     and nullif(btrim(coalesce(m.marca, '')), '') is null;
  get diagnostics v_filas = row_count;
  select count(*) into v_total from t165;
  raise notice 'WMS 165: % SKU (% filas de la maestra) con marca nueva.', v_total, v_filas;
end $$;

-- Verificación (solo lectura): "sin_marca" debe quedar en 0
select json_build_object(
  'sin_marca', (select count(distinct sku) from public.maestra_sku where nullif(btrim(coalesce(marca, '')), '') is null),
  'por_marca', (select json_object_agg(marca, n) from (
                  select marca, count(distinct sku) n from public.maestra_sku
                   where marca in ('MARKETING', 'MSD', 'ACANA', 'ORIJEN', 'INABA') group by marca) q)
) as resultado_165;
-- FIN 165
