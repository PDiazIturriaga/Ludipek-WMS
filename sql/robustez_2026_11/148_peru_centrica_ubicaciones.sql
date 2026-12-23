-- =====================================================================
-- LUDIPEK WMS · 148 PERÚ CÉNTRICA: UBICACIONES SEGÚN EL LAYOUT (layout_REVISADO_23dic)  (requiere 15, 41, 104, 105)
-- AVISO 149: los racks B-E pasaron a llamarse A-D y el estante EA pasó a E1 (script 149). NO volver a ejecutar este 148.
--
-- Crea las 414 ubicaciones de 'Bodega Peru Centrica':
--   · Racks B, C, D y E (rack-columna-nivel, igual que Santiago). Solo el nivel 01 es picking.
--       B-01-01 … B-12-03 (12 columnas × 3 niveles)     C-01-01 … C-20-04 (20 × 4)
--       D-01-01 … D-24-05 (24 × 5)                      E-01-01 … E-20-04 (20 × 4)
--   · Estante A: EA-01-01 … EA-03-04 (3 posiciones × 4 niveles). Todo es picking.
--   · Refrigeradoras (cadena de frío): R-01-01 … R-07-05 (refrigeradora 01 a 07 × 5 niveles). Todo es picking.
--       Se escribe R-06-03 (= "R06-03" del Excel): el WMS ya convierte R0603 / R06-03 a R-06-03 al escanear o digitar.
--   · Pisos (una ubicación por posición, con capacidad en pallets):
--       P1-01 … P1-21  Piso Inaba P1   (base 21 × 2, altura 3) → 6 pallets c/u · ES PICKING
--       P2-01 … P2-10  Piso Inaba P2   (base 5 × 2,  altura 4) → 4 pallets c/u
--       P3-01 … P3-10  Piso Inaba P3   (base 10 × 2, altura 3) → 6 pallets c/u
--       P4-01 … P4-05  Piso P4 rampa   (base 10 × 2, altura 2) → 8 pallets c/u
--       P5-01 … P5-05  Piso Farmina P5 (base 21 × 2, altura 1) → 8 pallets c/u
--     Al almacenar, el WMS no deja pasar de esa capacidad (igual que la arena de Santiago).
-- Reglas de picking (wms_es_ubicacion_picking): se suman EA-xx-xx, R-xx-xx y P1-xx. Santiago y Concepción no
-- usan esos códigos, así que para ellas nada cambia. (Si algún día Santiago tuviera un rack R, revisar esta regla.)
-- Inventario general: los pisos P1 … P5 se agrupan por piso para asignar el conteo (como los racks por letra).
-- No borra ni cambia ubicaciones que ya existan en Céntrica fuera de este layout: las informa al final.
-- Se puede ejecutar más de una vez. Ejecutar el archivo completo, sin seleccionar texto.
-- =====================================================================
begin;

-- ------------------------------------------------------------ 1) reglas de picking
create or replace function public.wms_es_ubicacion_picking(p text)
returns boolean language sql immutable as $$
  select upper(btrim(coalesce(p, ''))) ~ '^[A-Z]-[0-9]{2}-01$'
      or upper(btrim(coalesce(p, ''))) in ('FARMACIA', 'ESTANTE-GIWI')
      -- Perú Céntrica (script 148): estante A, refrigeradoras y piso P1
      or upper(btrim(coalesce(p, ''))) ~ '^EA-[0-9]{2}-[0-9]{2}$'
      or upper(btrim(coalesce(p, ''))) ~ '^R-[0-9]{2}-[0-9]{2}$'
      or upper(btrim(coalesce(p, ''))) ~ '^P1-[0-9]{2}$';
$$;

-- ------------------------------------------------------------ 2) pasillo del inventario general
create or replace function public.wms_invgen_pasillo(p text)
returns text language sql immutable as $$
  select case
           when upper(btrim(coalesce(p, ''))) ~ '^[A-Z]{1,2}-[0-9]{2}-[0-9]{2}$' then split_part(upper(btrim(p)), '-', 1)
           when upper(btrim(coalesce(p, ''))) ~ '^[A-Z]{1,2}-[0-9]{2}$' then split_part(upper(btrim(p)), '-', 1)   -- piso A-01
           when upper(btrim(coalesce(p, ''))) ~ '^[0-9]{1,2}$' then 'PLAYON'                                     -- columnas 05..15
           when upper(btrim(coalesce(p, ''))) ~ '^P[0-9]-[0-9]{2}$' then split_part(upper(btrim(p)), '-', 1)      -- pisos de Perú P1..P5
           else upper(btrim(coalesce(p, '')))
         end;
$$;

-- ------------------------------------------------------------ 3) ubicaciones
do $$
declare
  v_bod constant text := 'Bodega Peru Centrica';
  v_n int;
  v_total int;
  v_fuera text;
begin
  create temporary table t_ub (codigo text primary key, zona text, pasillo text, rack text, nivel text, posicion text,
                               almac text, tipo text, cap int) on commit drop;

  -- Racks B-E: letra, columnas, niveles
  insert into t_ub
  select format('%s-%s-%s', r.l, lpad(c::text, 2, '0'), lpad(n::text, 2, '0')), 'RACK ' || r.l, r.l, r.l,
         lpad(n::text, 2, '0'), lpad(c::text, 2, '0'), 'RACK', case when n = 1 then 'PICKING' else 'RESERVA' end, null
    from (values ('B', 12, 3), ('C', 20, 4), ('D', 24, 5), ('E', 20, 4)) r(l, cols, nivs),
         generate_series(1, r.cols) c, generate_series(1, r.nivs) n;

  -- Estante A (picking)
  insert into t_ub
  select format('EA-%s-%s', lpad(c::text, 2, '0'), lpad(n::text, 2, '0')), 'ESTANTE A', 'EA', 'EA',
         lpad(n::text, 2, '0'), lpad(c::text, 2, '0'), 'ESTANTERIA', 'PICKING', null
    from generate_series(1, 3) c, generate_series(1, 4) n;

  -- Refrigeradoras R01-R07 (cadena de frío, picking)
  insert into t_ub
  select format('R-%s-%s', lpad(c::text, 2, '0'), lpad(n::text, 2, '0')), 'CADENA DE FRIO', 'R', 'R' || lpad(c::text, 2, '0'),
         lpad(n::text, 2, '0'), lpad(c::text, 2, '0'), 'REFRIGERADO', 'PICKING', null
    from generate_series(1, 7) c, generate_series(1, 5) n;

  -- Pisos P1-P5 (capacidad en pallets por posición)
  insert into t_ub
  select format('%s-%s', z.p, lpad(k::text, 2, '0')), z.nom, z.p, z.p, 'PISO', lpad(k::text, 2, '0'), 'PISO',
         case when z.p = 'P1' then 'PICKING' else 'PISO' end, z.cap
    from (values ('P1', 'PISO INABA P1', 21, 6), ('P2', 'PISO INABA P2', 10, 4), ('P3', 'PISO INABA P3', 10, 6),
                 ('P4', 'PISO P4 RAMPA', 5, 8), ('P5', 'PISO FARMINA P5', 5, 8)) z(p, nom, n, cap),
         generate_series(1, z.n) k;

  select count(*) into v_total from t_ub;

  insert into public.bodega_ubicaciones (codigo_ubicacion, zona, pasillo, rack, nivel, posicion, tipo_almacenamiento,
                                         tipo_ubicacion, estado, estado_ubicacion, bodega, capacidad_pallets)
  select codigo, zona, pasillo, rack, nivel, posicion, almac, tipo, 'Habilitada', 'DISPONIBLE', v_bod, cap from t_ub
  on conflict (bodega, codigo_ubicacion) do update
    set zona = excluded.zona, pasillo = excluded.pasillo, rack = excluded.rack, nivel = excluded.nivel,
        posicion = excluded.posicion, tipo_almacenamiento = excluded.tipo_almacenamiento,
        tipo_ubicacion = excluded.tipo_ubicacion, capacidad_pallets = excluded.capacidad_pallets;
  get diagnostics v_n = row_count;

  -- Ubicaciones de Céntrica que no están en el layout (no se tocan): se informan, con su stock
  select string_agg(u.codigo_ubicacion || coalesce(' (' || s.lpns || ' LPN)', ''), ', ' order by u.codigo_ubicacion) into v_fuera
    from public.bodega_ubicaciones u
    left join (select codigo_ubicacion, count(distinct coalesce(nullif(lpn, ''), id::text)) lpns
                 from public.bodega_inventario_ubicacion
                where bodega = v_bod and coalesce(cantidad_unidades, 0) > 0 group by codigo_ubicacion) s
      on s.codigo_ubicacion = u.codigo_ubicacion
   where u.bodega = v_bod and not exists (select 1 from t_ub t where t.codigo = upper(u.codigo_ubicacion));

  raise notice 'Céntrica: % ubicaciones del layout creadas o actualizadas (de %).', v_n, v_total;
  raise notice 'Ubicaciones de Céntrica fuera del layout (quedan como están): %', coalesce(v_fuera, 'ninguna');
end $$;

commit;

-- Verificación (solo lectura): 414 = 36 + 80 + 120 + 80 (racks) + 12 (estante) + 35 (refrigeradoras) + 51 (pisos)
-- select json_agg(x) from (
--   select zona, count(*) ubicaciones, count(*) filter (where public.wms_es_ubicacion_picking(codigo_ubicacion)) picking,
--          sum(capacidad_pallets) capacidad_pallets, min(codigo_ubicacion) desde, max(codigo_ubicacion) hasta
--     from public.bodega_ubicaciones where bodega = 'Bodega Peru Centrica' group by zona order by zona) x;
