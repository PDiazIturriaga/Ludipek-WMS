-- =====================================================================
-- LUDIPEK WMS · 115 MAESTRA: PESO NETO DESDE NETSUITE Y CORRECCIONES COMPROBADAS (16-12-2026)
--
-- Sale del archivo "Maestra_detalle_cargados_y_no_cargados_2026-12-15" cruzado con la maestra actual.
--   A) Nueva columna peso_neto_gr (no cambia nada de lo que ya existe: peso_gr sigue siendo el peso
--      con empaque, el bruto, que es el que usan despacho, ruteo y cargas).
--      Se llena con el peso de NetSuite cuando NetSuite pesa menos que la maestra (entre 50 % y 100 %
--      del bruto): 60 SKU Inaba (ej. Churu 4 tubos × 14 g = 56 g neto, 74 g bruto), 9 GiGwi y 1 Litter Genie.
--      No se usan pesos de NetSuite que se repiten en muchos GiGwi (65, 100, 99, 91, 48, 37, 213 g: genéricos).
--      Display y caja master: neto = unidades × neto de la unidad.
--   B) VetPlus: códigos de unidad y display cruzados en 5 SKU (y 2 cajas master mal digitadas).
--      Se corrige con el patrón GS1 de VetPlus, que cumplen todos sus SKU bien cargados:
--      5031812 + 5 + {0 unidad, 2 display, 1 caja master} + 3 dígitos del SKU + dígito verificador.
--      También se intercambian los pesos (la "unidad" pesaba más que el display completo).
--   C) VetPlus Promax (VPPR50522CL/50527CL/50530CL): inactiva la fila DISPLAY de 1 unidad que pesa
--      menos que la unidad (no hay display real cargado).
--   D) Códigos con dígito verificador imposible que se pueden deducir:
--      USD723 unidad 850006725565 → 850006715565 (sale del display y la caja master);
--      LLBG caja master 10666594205395 → 10666594205398.
--   E) 50907CL: intercambia los pesos de unidad (458 g) y display de 4 (101 g), que están cruzados.
--   F) FEWTD136524 / FEWTD136562 display: completa el volumen (12 × 31 × 20 = 7.440 cm³).
--   G) Marca "THAI INABA FOODS COMPANY LIMITED" → "INABA".
-- Cada cambio solo se aplica si la fila sigue con el valor de hoy (si alguien ya la cambió, no se toca).
-- Nunca borra filas. Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  n_a int; n_a2 int; n_b int; n_c int; n_d int; n_e int; n_f int; n_g int;
begin
  alter table maestra_sku add column if not exists peso_neto_gr numeric;
  comment on column maestra_sku.peso_neto_gr is
    'Peso neto (contenido, sin empaque) en gramos. peso_gr es el bruto (con empaque).';

  -- A) Neto de la unidad desde NetSuite (sku, bruto de hoy en la maestra, neto NetSuite)
  update maestra_sku m
     set peso_neto_gr = x.neto, updated_at = now()
    from (values
      ('6411',232,162),
      ('6475',219,154),
      ('7022',234,170),
      ('7380',34,24),
      ('8270',51,35),
      ('8272',120,75),
      ('8273',160,112),
      ('8335',44,30),
      ('8337',135,78),
      ('USA601',74,56),
      ('USA608',74,56),
      ('USA611',178,140),
      ('USA612',178,140),
      ('USA615',205,140),
      ('USA616',205,140),
      ('USA621',358,280),
      ('USA651',973,700),
      ('USA652',973,700),
      ('USA653',973,700),
      ('USA661',73,56),
      ('USA662',73,56),
      ('USA663',73,56),
      ('USA664',73,56),
      ('USA665',73,56),
      ('USA666',73,56),
      ('USA667',73,56),
      ('USA668',73,56),
      ('USA669',73,56),
      ('USA670',73,56),
      ('USA677',73,56),
      ('USA679',73,56),
      ('USA680',73,56),
      ('USA681',1104,840),
      ('USA682',1104,840),
      ('USA683',1104,840),
      ('USA691',73,56),
      ('USA692',73,56),
      ('USA701',55,33.9),
      ('USA704',55,33.9),
      ('USA723',43,30),
      ('USA742',78,60),
      ('USA743',78,60),
      ('USA901',73,56),
      ('USA903',73,56),
      ('USA904',73,56),
      ('USD611',74,56),
      ('USD612',74,56),
      ('USD613',74,56),
      ('USD614',74,56),
      ('USD615',74,56),
      ('USD721',135,96),
      ('USD743',168,132),
      ('USD901',73,56),
      ('USD902',73,56),
      ('USD905',73,56),
      ('USA606',74,56),
      ('USA603',74,56),
      ('USA602',74,56),
      ('USA604',74,56),
      ('USA605',74,56),
      ('USA609',74,56),
      ('USA607',74,56),
      ('USA741',78,60),
      ('USD723',135,96),
      ('LKD650',973,700),
      ('USA721',43,30),
      ('USD741',168,132),
      ('LAT657',973,700),
      ('USD742',168,132),
      ('LLBG',850,675)
    ) as x(sku, bruto, neto)
   where upper(m.sku) = upper(x.sku) and m.activo and m.multiplo = 1
     and m.peso_gr = x.bruto and x.neto < m.peso_gr and m.peso_neto_gr is null;
  get diagnostics n_a = row_count;

  -- A2) Display y caja master: unidades × neto de la unidad (solo si no supera su peso bruto)
  update maestra_sku m
     set peso_neto_gr = u.peso_neto_gr * m.multiplo, updated_at = now()
    from maestra_sku u
   where upper(u.sku) = upper(m.sku) and u.activo and u.multiplo = 1 and u.peso_neto_gr is not null
     and m.activo and m.multiplo > 1 and m.peso_neto_gr is null
     and (m.peso_gr is null or u.peso_neto_gr * m.multiplo <= m.peso_gr);
  get diagnostics n_a2 = row_count;

  -- B) VetPlus (sku, nivel, unidades, código hoy, código correcto, peso hoy, peso correcto)
  create temp table if not exists _vp (sku text, um text, mult int, actual text, nuevo text,
                                       peso_actual numeric, peso_nuevo numeric) on commit drop;
  truncate _vp;
  insert into _vp values
      ('VPCY50809CL','UNIDAD',1,'5031812528098','5031812508090',186,26),
      ('VPCY50809CL','DISPLAY',6,'5031812508090','5031812528098',26,186),
      ('VPSY50219CL','UNIDAD',1,'5031812522195','5031812502197',381,88),
      ('VPSY50219CL','DISPLAY',4,'5031812502197','5031812522195',88,381),
      ('VPSY50239CL','UNIDAD',1,'5031812522393','5031812502395',322,73),
      ('VPSY50239CL','DISPLAY',4,'5031812502395','5031812522393',73,322),
      ('VPSY50239CL','CAJA_MASTER',192,'44817502395','5031812512394',16150,16150),
      ('VPSY50249CL','UNIDAD',1,'5031812522492','5031812502494',156,46),
      ('VPSY50249CL','DISPLAY',3,'5031812512394','5031812522492',46,156),
      ('VPSY50304CL','UNIDAD',1,'5031812523048','5031812503040',169,48),
      ('VPSY50304CL','DISPLAY',3,'5031812503040','5031812523048',48,169),
      ('VPSY50304CL','CAJA_MASTER',144,'5031812503040','5031812513049',8950,8950);
  update maestra_sku m
     set codigo_barras = x.nuevo,
         peso_gr = case when m.peso_gr = x.peso_actual then x.peso_nuevo else m.peso_gr end,
         updated_at = now()
    from _vp x
   where m.sku = x.sku and m.unidad_medida = x.um and m.multiplo = x.mult
     and m.codigo_barras = x.actual and m.activo
     -- el código nuevo no puede estar en otro producto (salvo en las filas que este mismo bloque cambia)
     and not exists (select 1 from maestra_sku z
                      where z.codigo_barras = x.nuevo and z.activo
                        and not exists (select 1 from _vp y where y.sku = z.sku and y.um = z.unidad_medida
                                                              and y.actual = z.codigo_barras));
  get diagnostics n_b = row_count;

  -- C) VetPlus Promax: display de 1 unidad sin código real
  update maestra_sku m set activo = false, updated_at = now()
   where m.sku in ('VPPR50522CL','VPPR50527CL','VPPR50530CL')
     and m.unidad_medida = 'DISPLAY' and m.multiplo = 1 and m.codigo_barras = m.sku || '-DISP' and m.activo;
  get diagnostics n_c = row_count;

  -- D) Códigos deducidos
  update maestra_sku m set codigo_barras = x.nuevo, updated_at = now()
    from (values ('USD723','UNIDAD','850006725565','850006715565'),
                 ('LLBG','CAJA_MASTER','10666594205395','10666594205398')) as x(sku, um, actual, nuevo)
   where m.sku = x.sku and m.unidad_medida = x.um and m.codigo_barras = x.actual and m.activo
     and not exists (select 1 from maestra_sku z where z.codigo_barras = x.nuevo);
  get diagnostics n_d = row_count;

  -- E) 50907CL: pesos cruzados
  update maestra_sku m
     set peso_gr = case m.unidad_medida when 'UNIDAD' then 101 else 458 end, updated_at = now()
   where m.sku = '50907CL' and m.activo
     and ((m.unidad_medida = 'UNIDAD' and m.multiplo = 1 and m.peso_gr = 458)
       or (m.unidad_medida = 'DISPLAY' and m.multiplo = 4 and m.peso_gr = 101));
  get diagnostics n_e = row_count;

  -- F) Volumen faltante
  update maestra_sku m set volumen_cm3 = m.alto_cm * m.ancho_cm * m.largo_cm, updated_at = now()
   where m.sku in ('FEWTD136524','FEWTD136562') and m.activo and m.volumen_cm3 is null
     and m.alto_cm > 0 and m.ancho_cm > 0 and m.largo_cm > 0;
  get diagnostics n_f = row_count;

  -- G) Marca
  update maestra_sku m set marca = 'INABA', updated_at = now()
   where m.marca = 'THAI INABA FOODS COMPANY LIMITED';
  get diagnostics n_g = row_count;

  if n_a > 70 or n_a2 > 200 or n_b > 12 or n_c > 3 or n_d > 2 or n_e > 2 or n_f > 2 or n_g > 12 then
    raise exception 'WMS: más filas de las esperadas (A % / A2 % / B % / C % / D % / E % / F % / G %). No se cambió nada.',
      n_a, n_a2, n_b, n_c, n_d, n_e, n_f, n_g;
  end if;

  perform pg_notify('pgrst', 'reload schema');
  raise notice 'A neto unidad %, A2 neto display/caja %, B VetPlus %, C displays Promax %, D códigos %, E pesos 50907CL %, F volumen %, G marca %',
    n_a, n_a2, n_b, n_c, n_d, n_e, n_f, n_g;
end $$;
