-- =====================================================================
-- LUDIPEK WMS · 145 LISTA «FALTAN EN LA MAESTRA»: PRODUCTOS DEL CRUCE CON NETSUITE (22-12-2026)  (requiere 127)
--
-- El cruce de la maestra con NetSuite (botón CRUCE CON NETSUITE del PC, 22-12-2026 20:04) encontró 102 productos
-- con stock en NetSuite que no están en la maestra del WMS: no se pueden recibir, contar ni pickear.
-- Este script los deja en la lista «Faltan en la maestra» del celular (Productos nuevos), con su nombre, código de barras
-- y stock de NetSuite, para que bodega los dé de alta con el producto en la mano (unidad, display, caja master y ficha).
--   · Chile (Bodega Santiago / Concepción): 101 · Perú: 1
--   · No incluye: material POP / trade marketing, los SKU «FC» (ya manejados por lote) ni ítems sin sentido de stock.
-- No crea nada en la maestra. Si un SKU ya estaba en la lista y sigue pendiente, actualiza nombre, código y stock.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
do $$
declare v_n int;
begin
  insert into public.maestra_faltantes (pais, sku, marca, descripcion, stock_ns, codigo_ns, que_falta)
  select x.pais, x.sku, x.marca, x.descripcion, x.stock_ns, x.codigo_ns, x.que_falta
    from (values
  ('CL', 'USA853', 'Inaba', 'CHURU BISQUE CHICKEN 40GR', 2832, '855958006730', 'Cruce con NetSuite 22-12-2026 (CHURU BISQUE; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'USA842', 'Inaba', 'CHURU STEW CHICKEN 40GR', 2826, '850030015808', 'Cruce con NetSuite 22-12-2026 (CHURU STEW; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'USD621', 'Inaba', 'MEGACHURU DOG CHICKEN/CHEESE 48 GR/ 3 TUBES', 960, '10850030015126', 'Cruce con NetSuite 22-12-2026 (MEGA CHURU; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3014-242', 'Premier Pet', 'AMB INT CAT STERILISED POLLO 1,5KG', 785, '7897348207658', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'USA552', 'Inaba', 'FILETE GRILLADO POLLO 15GR', 497, null, 'Cruce con NetSuite 22-12-2026 (FILLET; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PGP04', 'ProGato', 'ProGato Premium 4 kg', 373, null, 'Cruce con NetSuite 22-12-2026 (Bentonita; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PGP010', 'ProGato', 'ProGato Premium 10 kg', 204, null, 'Cruce con NetSuite 22-12-2026 (Bentonita; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP33010', null, 'Pelos Sin Manchas Perro 80 ml', 203, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'USA501', 'Inaba', 'FILETE GRILLADO ATUN 15GR', 171, null, 'Cruce con NetSuite 22-12-2026 (FILLET; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3015-004', 'Premier Pet', 'AMB INT KITTEN POLLO 7,5KG', 151, '7897348202509', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3003-004', 'Premier Pet', 'AMB INT PUPPY POLLO/SALMON 2,5KG', 117, '7897348201274', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP34005', null, 'Repelente Objetos Perro 120 ml', 115, null, 'Cruce con NetSuite 22-12-2026 (HIGIENE Y FARMACIA; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3032-062', 'Premier Pet', 'GOLDEN SEC NAT PUPPY MINI POLLO/ARZ 3KG', 98, '7897348205579', 'Cruce con NetSuite 22-12-2026 (SELECCIÓN NATURAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'WBPS', 'WashBar', 'Shampoo Natural Cachorro Argan Lavenda 250 ml', 82, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'NUP05', 'NUP! Pets', 'NUP! Pets Beauty & Skin 120 gr', 56, null, 'Cruce con NetSuite 22-12-2026 (SUPLEMENTO; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'USD722', 'Inaba', 'CHURU BITES DOG TUNA 12GR X8 PACKS', 54, null, 'Cruce con NetSuite 22-12-2026 (BITES; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP33011', null, 'Loción Limpia Orejas 80 ml', 54, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3034-121', 'Premier Pet', 'COOKIE PUPPY COCO/AVENA 250GR', 54, '7897348200246', 'Cruce con NetSuite 22-12-2026 (COOKIE; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'WBREPEL', 'WashBar', 'Repelente de Pulgas Perros 40 ml', 48, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3014-043', 'Premier Pet', 'AMB INT CAT ADULT POLLO 7,5KG', 41, '7897348202493', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3032-041', 'Premier Pet', 'GOLDEN SEC NAT PUPPY 3KG', 40, '7897348205593', 'Cruce con NetSuite 22-12-2026 (SELECCIÓN NATURAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'WBISTS', 'WashBar', 'Spray Tópico Alivia Picazón Manuka+Kakadu 125 ml', 39, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3002-004', 'Premier Pet', 'AMB INT DOG ADULT POLLO/SALMON 2,5KG', 39, '7897348201021', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3002-010', 'Premier Pet', 'AMB INT DOG ADULT POLLO/SALMON 12KG', 35, '7897348203193', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3034-141', 'Premier Pet', 'COOKIE DOG ADULT FIT POLLO/PAPA 250GR', 35, '7897348200369', 'Cruce con NetSuite 22-12-2026 (COOKIE; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3027-021', 'Premier Pet', 'NUTRI CLIN CAT URINARY ADULT 1,5KG', 31, '7897348204442', 'Cruce con NetSuite 22-12-2026 (NUTRICION CLINICA; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'WBOSFD', 'WashBar', 'Jabón WashBar Perros 100 gr', 30, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'WBNSIS', 'WashBar', 'Shampoo Alivia Picazón Manuka+Kakadu 250 ml', 29, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3026-321', 'Premier Pet', 'NUTRI CLIN DOG RENAL ADULT SMALL 2KG', 25, '7897348208181', 'Cruce con NetSuite 22-12-2026 (NUTRICION CLINICA; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3034-081', 'Premier Pet', 'COOKIE PUPPY FRUTOS ROJOS/AVENA 250GR', 22, '7897348206804', 'Cruce con NetSuite 22-12-2026 (COOKIE; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3026-161', 'Premier Pet', 'NUTRI CLIN DOG HYPOAL ADULT SMALL 2KG', 21, '7897348207306', 'Cruce con NetSuite 22-12-2026 (NUTRICION CLINICA; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PT9600', 'Treatricks', 'DENTAL TREAT SPIKES REFILL CHICKN 32PZ', 21, null, 'Cruce con NetSuite 22-12-2026 (TREATRICKS; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRGF3006-022', 'Premier Pet', 'GD FORM DOG ADULTO SALMÓN/ARROZ 15KG', 19, '7897348201137', 'Cruce con NetSuite 22-12-2026 (GOLDEN FORMULA; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3015-003', 'Premier Pet', 'AMB INT KITTEN POLLO 1,5KG', 19, '7897348202325', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3034-061', 'Premier Pet', 'COOKIE DOG ADULT SMALL F.ROJOS/AVEN 250GR', 16, '7897348206798', 'Cruce con NetSuite 22-12-2026 (COOKIE; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PT9637', 'Treatricks', 'PET TREAT UNICORNIO 2/1 DENTAL POLLO', 15, null, 'Cruce con NetSuite 22-12-2026 (TREATRICKS; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3027-002', 'Premier Pet', 'NUTRI CLIN CAT RENAL ADULT 1,5KG', 15, '7897348204459', 'Cruce con NetSuite 22-12-2026 (NUTRICION CLINICA; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3027-041', 'Premier Pet', 'NUTRI CLIN CAT OBESITY ADULT 1,5KG', 14, '7897348204466', 'Cruce con NetSuite 22-12-2026 (NUTRICION CLINICA; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3002-024', 'Premier Pet', 'AMB INT DOG SENIOR POLLO/SALMON 2,5KG', 13, '7897348203995', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PGSB02', 'ProGato', 'Progato Super Best 2,1 kg', 13, null, 'Cruce con NetSuite 22-12-2026 (Eco; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3003-010', 'Premier Pet', 'AMB INT PUPPY POLLO/SALMON 12KG', 12, '7897348203254', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PT9638', 'Treatricks', 'PET TREAT BABY T.REX 2/1 DENTAL POLLO', 12, null, 'Cruce con NetSuite 22-12-2026 (TREATRICKS; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3014-243', 'Premier Pet', 'AMB INT CAT STERILISED POLLO 7,5KG', 12, '7897348207641', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3014-084', 'Premier Pet', 'AMB INT CAT LONG HAIR POLLO 1,5KG', 12, '7897348205371', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3033-042', 'Premier Pet', 'GOLDEN SEC NAT CAT STERILISED POLLO/CALAB 3KG', 12, '7897348207108', 'Cruce con NetSuite 22-12-2026 (SELECCIÓN NATURAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3026-121', 'Premier Pet', 'NUTRI CLIN DOG OBESITY ADULT SMALL 2KG', 11, '7897348206033', 'Cruce con NetSuite 22-12-2026 (NUTRICION CLINICA; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3032-022', 'Premier Pet', 'GOLDEN SEC NAT DOG ADULT MINI 3KG', 11, '7897348205623', 'Cruce con NetSuite 22-12-2026 (SELECCIÓN NATURAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PT9013', 'Treatricks', 'DENTAL CHEWS SOGA YUMMI MENTA 170GR', 10, null, 'Cruce con NetSuite 22-12-2026 (DENTAL CHEWS; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'WS14', 'WizSmart', 'WizSmart Alfombras Higiénicas Ultra 14 Unidades', 10, null, 'Cruce con NetSuite 22-12-2026 (GATO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP15008', null, 'Shampoo Neem AP 400 ml', 10, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3032-082', 'Premier Pet', 'GOLDEN SEC NAT DOG ADULT CALAB 12KG', 10, '7897348207085', 'Cruce con NetSuite 22-12-2026 (SELECCIÓN NATURAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PT9605', 'Treatricks', 'PET TREAT ESTEGOSAU 2/1 DENTAL POLLO', 9, null, 'Cruce con NetSuite 22-12-2026 (TREATRICKS; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP34007', null, 'Anti Coprofágico Perro 120 ml', 9, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PT9015', 'Treatricks', 'DENTAL CHEWS TOOTHBRUSH MENTA 170GR', 9, null, 'Cruce con NetSuite 22-12-2026 (DENTAL CHEWS; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRGS3016-004', 'Premier Pet', 'GOLDEN S PERRO AD POLLO Y CARNE 20KG', 9, '7897348203162', 'Cruce con NetSuite 22-12-2026 (GOLDEN SPECIAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3002-025', 'Premier Pet', 'AMB INT DOG SENIOR POLLO/SALMON 12KG', 9, '7897348203476', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3034-101', 'Premier Pet', 'COOKIE DOG ADULT SMALL COCO/AVEN 250GR', 9, '7897348200253', 'Cruce con NetSuite 22-12-2026 (COOKIE; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3032-081', 'Premier Pet', 'GOLDEN SEC NAT DOG ADULT CALAB 3KG', 9, '7897348207078', 'Cruce con NetSuite 22-12-2026 (SELECCIÓN NATURAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRGF3007-041', 'Premier Pet', 'GD FORM DOG PUPPY CARNE/ARROZ 15KG', 9, '7897348202134', 'Cruce con NetSuite 22-12-2026 (GOLDEN FORMULA; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3014-282', 'Premier Pet', 'AMB INT GATO CASTRADO 7a11/POLLO 1,5K', 8, '7897348207719', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3004-282', 'Premier Pet', 'RAZA FRENCH BULLDOG ADULT POLLO 2,5KG', 8, '7897348206866', 'Cruce con NetSuite 22-12-2026 (RAZAS ESPECIFICAS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3014-042', 'Premier Pet', 'AMB INT CAT ADULT POLLO 1,5KG', 8, '7897348202301', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3032-063', 'Premier Pet', 'GOLDEN SEC NAT PUPPY MINI POLLO/ARZ 10,1KG', 7, '7897348205586', 'Cruce con NetSuite 22-12-2026 (SELECCIÓN NATURAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'TBHYP01', 'Two Brothers', 'TWO BROTHERS HYPOALLERGENIC WIPES X40', 7, null, 'Cruce con NetSuite 22-12-2026 (PET WIPES; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'WSU30', 'WizSmart', 'WizSmart Alfombras Higiénicas Ultra 30 Unidades', 7, null, 'Cruce con NetSuite 22-12-2026 (GATO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP12011', null, 'Shampoo Pelos Oscuros 400 ml', 7, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PT9014', 'Treatricks', 'DENTAL CHEWS TOOTHBRUSH CHICKEN 170GR', 7, null, 'Cruce con NetSuite 22-12-2026 (DENTAL CHEWS; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3004-166', 'Premier Pet', 'RAZA YORKSHIRE ADULT POLLO 2,5KG', 7, '7897348203148', 'Cruce con NetSuite 22-12-2026 (RAZAS ESPECIFICAS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3033-002', 'Premier Pet', 'GOLDEN SEC NAT CAT ADULT POLLO/ARZ 3KG', 7, '7897348205524', 'Cruce con NetSuite 22-12-2026 (SELECCIÓN NATURAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3033-022', 'Premier Pet', 'GOLDEN SEC NAT KITTEN POLLO/ARZ 3KG', 7, '7897348205555', 'Cruce con NetSuite 22-12-2026 (SELECCIÓN NATURAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PT9016', 'Treatricks', 'DENTAL CH TOOTHBRUSH FRUIT/VEGGIE 170G', 6, null, 'Cruce con NetSuite 22-12-2026 (DENTAL CHEWS; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3014-082', 'Premier Pet', 'AMB INT CAT LONG HAIR POLLO 7,5KG', 5, '7897348203599', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3002-140', 'Premier Pet', 'AMB INT DERMACARE DOG ADUL/SALMON 2,5K', 5, '7897348204923', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRF3000-004', 'Premier Pet', 'PREM FORMULA PERRO ADULT MED/POLLO 20K', 4, '7897348200833', 'Cruce con NetSuite 22-12-2026 (PREMIER FORMULA; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP12019', null, 'Acondicionador 400 ml', 4, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP35010', null, 'Anti Stress Perro 120 ml', 4, null, 'Cruce con NetSuite 22-12-2026 (HIGIENE Y FARMACIA; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3033-003', 'Premier Pet', 'GOLDEN SEC NAT CAT ADULT POLLO/ARZ 10,1KG', 4, '7897348205531', 'Cruce con NetSuite 22-12-2026 (SELECCIÓN NATURAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRGS3016-002', 'Premier Pet', 'GOLDEN S PERRO AD POLLO Y CARNE 15KG', 4, '7897348202431', 'Cruce con NetSuite 22-12-2026 (GOLDEN SPECIAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3004-283', 'Premier Pet', 'RAZA FRENCH BULLDOG ADULT POLLO 7,5KG', 3, '7897348206873', 'Cruce con NetSuite 22-12-2026 (RAZAS ESPECIFICAS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'WBMB', 'WashBar', 'Washbar Manuka Perro 80 gr', 3, null, 'Cruce con NetSuite 22-12-2026 (HIGIENE Y FARMACIA; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP35008', null, 'Anti Rascado Perros y Gatos 120 ml', 3, null, 'Cruce con NetSuite 22-12-2026 (HIGIENE Y FARMACIA; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'DCGM06', 'Dog''s Care', 'Pañal Macho Tamaño G 6 Unidades', 3, null, 'Cruce con NetSuite 22-12-2026 (HIGIENE Y FARMACIA; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PT9602', 'Treatricks', 'PET TREAT ERIZO 2 EN 1 DENTAL POLLO', 3, null, 'Cruce con NetSuite 22-12-2026 (TREATRICKS; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PT9603', 'Treatricks', 'PET TREAT COCODRILO 2/1 DENTAL POLLO', 3, null, 'Cruce con NetSuite 22-12-2026 (TREATRICKS; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3004-064', 'Premier Pet', 'RAZA BULLDOG ADULT POLLO 12KG', 3, '7897348203353', 'Cruce con NetSuite 22-12-2026 (RAZAS ESPECIFICAS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3004-164', 'Premier Pet', 'RAZA YORKSHIRE ADULT POLLO 7,5KG', 3, '7897348202813', 'Cruce con NetSuite 22-12-2026 (RAZAS ESPECIFICAS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRGF3006-091', 'Premier Pet', 'GD FORM DOG ADULT SMALL CARNE/ARZ 15KG', 2, '7897348205319', 'Cruce con NetSuite 22-12-2026 (GOLDEN FORMULA; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'LLBW', 'Litter Genie', 'LITTER BOX BANDEJ SANITARIA/PALA WHITE', 2, null, 'Cruce con NetSuite 22-12-2026 (LITTER BOX; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP12007', null, 'Shampoo Citronela 400 ml', 2, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP12010', null, 'Shampoo Pelos Claros 400 ml', 2, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP32028', null, 'Baño Espuma Perro y Gato 100 ml', 2, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3033-023', 'Premier Pet', 'GOLDEN SEC NAT KITTEN POLLO/ARZ 10,1KG', 2, '7897348205845', 'Cruce con NetSuite 22-12-2026 (SELECCIÓN NATURAL; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3002-120', 'Premier Pet', 'AMB INT DOG ADULT CASTRADO 2,5KG', 2, '7897348204688', 'Cruce con NetSuite 22-12-2026 (AMBIENTES INTERNOS; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PR3026-162', 'Premier Pet', 'NUTRI CLIN DOG HYPO ADULT SMALL 10,1KG', 2, '7897348207320', 'Cruce con NetSuite 22-12-2026 (NUTRICION CLINICA; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3025-002', 'Premier Pet', 'GOLDEN GATOS GATITOS SABOR POLLO 3 KG', 2, '7897348203513', 'Cruce con NetSuite 22-12-2026 (GOLDEN GATO; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP12008', null, 'Shampoo Neutro 400 ml', 1, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'NUP02', 'NUP! Pets', 'NUP! Pets Pre & Probióticos Pollo 120 gr', 1, null, 'Cruce con NetSuite 22-12-2026 (SUPLEMENTO; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'GP12009', null, 'Shampoo Cachorro 400 ml', 1, null, 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRG3024-008', 'Premier Pet', 'GOLDEN GATOS CASTRADOS SABOR POLLO 3KG', 1, '7897348203490', 'Cruce con NetSuite 22-12-2026 (GOLDEN GATO; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PT9606', 'Treatricks', 'PET TREAT PELOTA 2 EN 1 DENTAL POLLO', 1, null, 'Cruce con NetSuite 22-12-2026 (TREATRICKS; controla lote: No). Escanee unidad, display y caja master y complete la ficha.'),
  ('CL', 'PRF3001-041', 'Premier Pet', 'PREM FORMULA PUPPY RAZA GRANDE/GI 15KG', 1, '7897348202158', 'Cruce con NetSuite 22-12-2026 (PERRO; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.'),
  ('PE', 'MSNOB113449', 'MSD', 'Nobivac Canine DAPPvL2 + Cv x 25Ds', 1315, null, 'Cruce con NetSuite 22-12-2026 (sin clase; controla lote: Sí). Escanee unidad, display y caja master y complete la ficha.')
    ) x(pais, sku, marca, descripcion, stock_ns, codigo_ns, que_falta)
   where not exists (select 1 from public.maestra_sku m where upper(m.sku) = upper(x.sku))
  on conflict (pais, sku) do update set
    descripcion = excluded.descripcion, codigo_ns = coalesce(excluded.codigo_ns, maestra_faltantes.codigo_ns),
    stock_ns = excluded.stock_ns, marca = coalesce(maestra_faltantes.marca, excluded.marca), que_falta = excluded.que_falta
   where maestra_faltantes.estado = 'PENDIENTE';
  get diagnostics v_n = row_count;
  raise notice 'Lista de faltantes: % producto(s) agregados o actualizados', v_n;
end $$;

-- Verificación (solo lectura): pendientes por país
-- select json_agg(x) from (select pais, count(*) n, sum(stock_ns) stock from maestra_faltantes
--   where estado = 'PENDIENTE' group by pais) x;
-- FIN 145
