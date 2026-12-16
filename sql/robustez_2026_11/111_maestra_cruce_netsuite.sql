-- =====================================================================
-- LUDIPEK WMS · 111 MAESTRA: CORRECCIONES DESDE EL CRUCE CON NETSUITE (15-12-2026)
--
-- Aplica solo lo que se corrige en la maestra del WMS y no requiere verificación física:
--   A) Feral: crea el nivel UNIDAD (múltiplo 1) con el UPC de NetSuite en 14 SKU que solo
--      tenían DISPLAY (código 1072... = GTIN de la caja). El stock ya está en unidades; no cambia.
--   B) Crea 31 SKU que tienen stock en NetSuite y no existían en la maestra (nivel UNIDAD;
--      código = UPC de NetSuite si es GS1 válido, si no SKU-UN como el resto de la maestra).
--   C) Completa el peso de la unidad con el de NetSuite en 42 SKU que no tenían peso
--      (se omiten los pesos de 100 g y 40 g de NetSuite, que parecen genéricos: hay que pesarlos).
--   D) Homologa SKU al código de NetSuite: copia los niveles al SKU correcto e inactiva el antiguo
--      (TBSCOOP→TBSCOOP1, USA706T/707T/708T→L, Frontline 1299xx→I6189xx). Si el SKU antiguo
--      tiene stock, recepciones o una OC abierta, ese par NO se toca (queda para revisión).
--   E) Inactiva 8334 (inactivo en NetSuite), con la misma condición.
-- No toca: 50907CL→VPCO50907CL ni BFPDM-129921→BFPDM-I618954 (tienen stock: requieren ajuste
-- de inventario con su movimiento en el kardex), ni nada de "Verificar físico".
-- Nunca borra filas. Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  n_a int; n_b int; n_c int; n_d int; n_di int; n_e int;
begin
  -- A) Feral: nivel UNIDAD
  insert into maestra_sku (sku, codigo_barras, descripcion, multiplo, unidad_medida, marca,
                           requiere_vencimiento, activo, peso_gr, peso_kg, created_at, updated_at)
  select x.sku, x.upc, m.descripcion, 1, 'UNIDAD', m.marca, m.requiere_vencimiento, true,
         x.peso, x.peso / 1000.0, now(), now()
    from (values
      ('FESPC898217','726529898217',40),
      ('FESPC898231','726529898231',40),
      ('FESPC898255','726529898255',40),
      ('FEWTC136746','726529136746',200),
      ('FEWTC136784','726529136784',200),
      ('FEWTC136821','726529136821',200),
      ('FEWTC136869','726529136869',200),
      ('FEWTD136524','726529136524',800),
      ('FEWTD136548','726529136548',400),
      ('FEWTD136562','726529136562',800),
      ('FEWTD136586','726529136586',400),
      ('FEWTK136708','726529136708',200),
      ('FEWTK136722','726529136722',400),
      ('FEWTP136463','726529136463',400)
    ) as x(sku, upc, peso)
    join lateral (select * from maestra_sku m where upper(m.sku) = upper(x.sku) and m.activo
                   order by m.multiplo limit 1) m on true
   where not exists (select 1 from maestra_sku z where z.codigo_barras = x.upc)
     and not exists (select 1 from maestra_sku z where upper(z.sku) = upper(x.sku) and z.multiplo = 1 and z.activo);
  get diagnostics n_a = row_count;

  -- B) SKU nuevos desde NetSuite
  insert into maestra_sku (sku, codigo_barras, descripcion, multiplo, unidad_medida, marca,
                           requiere_vencimiento, activo, peso_gr, peso_kg, created_at, updated_at)
  select x.sku, x.cod, x.descr, 1, 'UNIDAD', x.marca, x.lote, true, x.peso, x.peso / 1000.0, now(), now()
    from (values
      ('BNCG','BNCG-UN','CASA GATO NEXGARD','BOEHRINGER',false,null),
      ('DCG06','DCG06-UN','Pañal Hembra Tamaño G 6 Unidades','DOG''S CARE',false,460),
      ('DCPM06','DCPM06-UN','Pañal Macho Tamaño P 6 Unidades','DOG''S CARE',false,460),
      ('INBA25OFF','INBA25OFF-UN','AFICHE PROMO INABA 25% DESCUENTO','INABA',false,null),
      ('INBEMD1','INBEMD1-UN','EXHIBIDOR MESON DASHI 1 NIVEL','INABA',false,null),
      ('INBEMD2','INBEMD2-UN','EXHIBIDOR MESON DASHI 2 NIVEL','INABA',false,null),
      ('INBEME','INBEME-UN','EXHIBIDOR MESON INABA ETAPAS','INABA',false,null),
      ('INBEM1','INBEM1-UN','EXHIBIDOR MESON CHURU 1 NIVEL','INABA',false,null),
      ('INBEM2','INBEM2-UN','EXHIBIDOR MESON CHURU 2 NIVELES','INABA',false,null),
      ('INBEXPMT','INBEXPMT-UN','EXHIBIDOR PISO MEAL TOPPER','INABA',false,null),
      ('INBGCT','INBGCT-UN','GANCHERA CHURU TRADICIONAL','INABA',false,null),
      ('INBSML','INBSML-UN','SOBREMESON LIVIANO CHURU','INABA',false,null),
      ('INBS25OFF','INBS25OFF-UN','STOPPER PROMO INABA 25% DESCUENTO','INABA',false,null),
      ('INBV25OFF','INBV25OFF-UN','VIBRIN PROMO INABA 25% DESCUENTO','INABA',false,null),
      ('LLDPP','LLDPP-UN','Litter Locker Pail Design Plus','LITTER LOCKER',false,1275),
      ('LLDR','LLDR-UN','Litter Locker Refill Bolsa','LITTER LOCKER',false,327),
      ('MOBILIARIO01','MOBILIARIO01-UN','Mobiliario01',null,false,null),
      ('PZBLKL','PZBLKL-UN','Botitas Negro Tamaño L','PAWZ',false,140),
      ('PZBLKM','PZBLKM-UN','Botitas Negro Tamaño M','PAWZ',false,105),
      ('PZBLKS','PZBLKS-UN','Botitas Negro Tamaño S','PAWZ',false,67),
      ('PZBLKXL','PZBLKXL-UN','Botitas Negro Tamaño XL','PAWZ',false,179),
      ('PZBLKXS','PZBLKXS-UN','Botitas Negro Tamaño XS','PAWZ',false,48),
      ('PZBLKXX','PZBLKXX-UN','Botitas Negro Tamaño XXS','PAWZ',false,37),
      ('PZL','PZL-UN','Botitas Morado Tamaño L','PAWZ',false,140),
      ('PZM','PZM-UN','Botitas Azul Tamaño M','PAWZ',false,105),
      ('PZS','PZS-UN','Botitas Rojo Tamaño S','PAWZ',false,67),
      ('PZXS','PZXS-UN','Botitas Naranjo Tamaño XS','PAWZ',false,48),
      ('TBSANL01','TBSANL01-UN','TWO BROTHERS ANTIBACTERIAL WIPES X40','TWO BROTHERS',true,460),
      ('VPTBG','VPTBG-UN','TOTE BAG VETPLUS GATO','VETPLUS',false,null),
      ('VPTBP','VPTBP-UN','TOTE BAG VETPLUS PERRO','VETPLUS',false,null),
      ('4200-1035','4200-1035-UN','EXHIBIDOR DE PISO COOKIES','PREMIERPET',false,null)
    ) as x(sku, cod, descr, marca, lote, peso)
   where not exists (select 1 from maestra_sku z where upper(z.sku) = upper(x.sku))
     and not exists (select 1 from maestra_sku z where z.codigo_barras = x.cod);
  get diagnostics n_b = row_count;

  -- C) Peso de la unidad desde NetSuite (solo donde está vacío)
  update maestra_sku m
     set peso_gr = x.peso, peso_kg = x.peso / 1000.0, updated_at = now()
    from (values
      ('6172',221),
      ('6343',755),
      ('6491',338),
      ('6629',99),
      ('6700',58),
      ('6702',57),
      ('6731',172),
      ('6736',271),
      ('7013',34),
      ('7016',34),
      ('7019',31),
      ('7020',33),
      ('7021',34),
      ('7068',45),
      ('7071',57),
      ('7074',99),
      ('7135',137),
      ('7136',138),
      ('7261',577),
      ('7262',587),
      ('7273',178),
      ('7381',24),
      ('7436',84),
      ('7461',37),
      ('7528',95),
      ('8042',262),
      ('8044',306),
      ('8091',149),
      ('8124',348),
      ('8206',202),
      ('8279',130),
      ('8338',142),
      ('8478',587),
      ('8479',587),
      ('BFPC-I618953',14),
      ('BFPDM-I618954',16),
      ('USA625',280),
      ('USA626',280),
      ('USA635',280),
      ('USA638',280),
      ('USA646',280),
      ('USA647',280)
    ) as x(sku, peso)
   where upper(m.sku) = upper(x.sku) and m.multiplo = 1 and m.activo and m.peso_gr is null;
  get diagnostics n_c = row_count;

  -- D) Homologación de SKU (solo pares cuyo SKU antiguo no tiene stock, recepciones ni OC abierta)
  create temp table if not exists _hom (viejo text, nuevo text) on commit drop;
  truncate _hom;
  insert into _hom
  select x.viejo, x.nuevo
    from (values
      ('TBSCOOP','TBSCOOP1'),
      ('USA706T','USA706L'),
      ('USA707T','USA707L'),
      ('USA708T','USA708L'),
      ('BFPC-129919','BFPC-I618953'),
      ('BFPDS-129920','BFPDS-I618951'),
      ('BFPDL-129922','BFPDL-I618955'),
      ('BFPDL-129923','BFPDX-I618956')
    ) as x(viejo, nuevo)
   where exists (select 1 from maestra_sku m where upper(m.sku) = upper(x.viejo) and m.activo)
     and not exists (select 1 from bodega_inventario_ubicacion b where upper(b.sku) = upper(x.viejo) and b.cantidad_unidades > 0)
     and not exists (select 1 from registro_recepcion r where upper(r.sku) = upper(x.viejo))
     and not exists (select 1 from asn_detalle d join asn_cabecera a on a.id = d.asn_id
                      where upper(d.sku) = upper(x.viejo) and coalesce(a.estado, '') <> 'COMPLETADO');

  insert into maestra_sku (sku, codigo_barras, descripcion, multiplo, unidad_medida, marca,
                           requiere_vencimiento, activo, alto_cm, ancho_cm, largo_cm, volumen_cm3,
                           peso_gr, peso_kg, created_at, updated_at)
  select h.nuevo,
         case when upper(m.codigo_barras) like upper(h.viejo) || '%'
              then h.nuevo || substr(m.codigo_barras, length(h.viejo) + 1)
              else m.codigo_barras end,
         m.descripcion, m.multiplo, m.unidad_medida, m.marca, m.requiere_vencimiento, true,
         m.alto_cm, m.ancho_cm, m.largo_cm, m.volumen_cm3, m.peso_gr, m.peso_kg, now(), now()
    from _hom h
    join maestra_sku m on upper(m.sku) = upper(h.viejo) and m.activo
   where not exists (select 1 from maestra_sku z
                      where upper(z.sku) = upper(h.nuevo)
                        and (z.codigo_barras = case when upper(m.codigo_barras) like upper(h.viejo) || '%'
                                                    then h.nuevo || substr(m.codigo_barras, length(h.viejo) + 1)
                                                    else m.codigo_barras end
                             or (m.codigo_barras !~ '^[0-9]+$' and z.unidad_medida = m.unidad_medida
                                 and z.multiplo = m.multiplo)));
  get diagnostics n_di = row_count;

  update maestra_sku m set activo = false, updated_at = now()
    from _hom h where upper(m.sku) = upper(h.viejo) and m.activo;
  get diagnostics n_d = row_count;

  -- E) 8334: inactivo en NetSuite
  update maestra_sku m set activo = false, updated_at = now()
   where upper(m.sku) = '8334' and m.activo
     and not exists (select 1 from bodega_inventario_ubicacion b where upper(b.sku) = '8334' and b.cantidad_unidades > 0)
     and not exists (select 1 from asn_detalle d join asn_cabecera a on a.id = d.asn_id
                      where upper(d.sku) = '8334' and coalesce(a.estado, '') <> 'COMPLETADO');
  get diagnostics n_e = row_count;

  if n_a > 14 or n_b > 31 or n_c > 42 or n_di > 20 or n_d > 20 or n_e > 2 then
    raise exception 'WMS: más filas de las esperadas (A % / B % / C % / D copiadas % / D inactivadas % / E %). No se cambió nada.',
      n_a, n_b, n_c, n_di, n_d, n_e;
  end if;
  raise notice 'A unidades Feral %, B SKU nuevos %, C pesos %, D filas copiadas %, D filas inactivadas %, E %',
    n_a, n_b, n_c, n_di, n_d, n_e;
end $$;

-- ---------------------------------------------------------------- verificación (solo lectura)
select 'A Feral con nivel UNIDAD' as control, count(distinct sku) as valor
  from maestra_sku where upper(sku) like 'FE%' and multiplo = 1 and activo
union all
select 'B SKU nuevos creados', count(*) from maestra_sku
 where upper(sku) in ('BNCG','DCG06','DCPM06','INBA25OFF','INBEMD1','INBEMD2','INBEME','INBEM1','INBEM2','INBEXPMT','INBGCT','INBSML','INBS25OFF','INBV25OFF','LLDPP','LLDR','MOBILIARIO01','PZBLKL','PZBLKM','PZBLKS','PZBLKXL','PZBLKXS','PZBLKXX','PZL','PZM','PZS','PZXS','TBSANL01','VPTBG','VPTBP','4200-1035')
union all
select 'C unidades activas sin peso', count(*) from maestra_sku where multiplo = 1 and activo and peso_gr is null
union all
select 'D SKU antiguos aún activos (revisar)', count(distinct sku) from maestra_sku
 where activo and upper(sku) in ('TBSCOOP','USA706T','USA707T','USA708T','BFPC-129919','BFPDS-129920','BFPDL-129922','BFPDL-129923')
union all
select 'E 8334 activo', count(*) from maestra_sku where upper(sku) = '8334' and activo;
-- FIN 111
