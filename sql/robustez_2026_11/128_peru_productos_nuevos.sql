-- =====================================================================
-- LUDIPEK WMS · 128 PERÚ: AGREGAR PRODUCTOS QUE NO ESTÁN EN LA MAESTRA, ESCANEANDO (18-12-2026)  (requiere 127)
--
-- Módulo de la app "Productos nuevos" (22), visible en las bodegas de Perú (Bodega Peru, Céntrica y Trujillo):
--   · Escanear un código: si ya está en la maestra dice de qué SKU y empaque es; si no, se agrega indicando
--     si lo escaneado es la UNIDAD, un DISPLAY o una CAJA (con sus unidades) y a qué SKU corresponde.
--   · Lista de los 106 productos de Perú del archivo "Data FAltante CL PE 18.12" para darlos de alta igual que Chile.
--   · Lo agregado queda en maestra_sku y también en la maestra del inventario Perú (peru.maestra), para que el
--     conteo de Perú lo reconozca de inmediato. Cada cambio queda en maestra_revision_log.
-- Nada se crea en la maestra al ejecutar este script: solo se carga la lista de Perú y el módulo.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

insert into public.maestra_faltantes (pais, marca, sku, descripcion, stock_ns, codigo_ns, que_falta,
  bodega_cod_unidad, bodega_cod_display, bodega_un_display, bodega_cod_caja, bodega_un_caja,
  bodega_resultado, bodega_por, bodega_comentario)
values
  ('PE', 'Acana', 'CACBF2B200633K01800', 'A201 |ACANA Bountiful Catch Cat 4LB', 245, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACSF1B200433K02000', 'A107 |ACANA Singles Lamb & Apple 4.5LB', 171, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACSF1B200433K10200', 'A108 |ACANA Singles Lamb & Apple 22.5LB', 96, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACWF2B200233K04500', 'A203 |ACANA Wild Atlantic Cat 10LB', 36, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACWF2B200234K01800', 'A202 |ACANA Wild Atlantic Cat 4LB', 30, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACFF1B200932K11400', 'A105 |ACANA Dog Free-Run Poultry Recipe 25LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACFF1B201032K11400', 'A104 |ACANA Dog Freshwater Fish Recipe 25LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACIF2B200533K01800', 'A205 |ACANA Indoor Entrée Cat 4LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACLF1B201532K02000', 'A109 |ACANA Dog Light & Fit Recipe 4.5LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACPF1B201432K11400', 'A106 |ACANA Dog Puppy Recipe 25LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACSF1B200633K10200', 'A102 |ACANA Singles Duck & Pear 22.5LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACSF1B200832K10200', 'A101 |ACANA Singles Beef & Pumpkin 22.5LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACSF2B201331K04500', 'A204 |ACANA Indoor Entrée Cat 10LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Acana', 'CACWF1B202032K10200', 'A103 |ACANA Whole Grain RedMeat+Grain22.5lb', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'GiGwi', '6201', 'PLUSH FRIENDZ CRAZY BALL 1PZ', 29, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'GiGwi', '8486', 'S-BONE CHICKEN FLAVOR MEDIUM SIZE 1PZ', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Inaba', 'USA843', 'CHURU STEW CHICKEN/SALMON 40GR', 21284, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Inaba', 'USA852', 'CHURU BISQUE TUNA/SALMON 40GR', 14793, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Inaba', 'USA844', 'CHURU STEW CHICKEN/SCALLOP 40GR', 11899, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Inaba', 'USA841', 'CHURU STEW CHICKEN/TUNA 40GR', 9283, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Inaba', 'USA825', 'CHURU BROTH CHICKEN RECIPE 40GR', 6805, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Inaba', 'USA851', 'CHURU BISQUE TUNA RECIPE 40GR', 4546, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Inaba', 'USA854', 'CHURU BISQUE CHICKEN/BEEF 40GR', 4403, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Inaba', 'USA828', 'CHURU BROTH CHICKEN/SALMON 40GR', 3838, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Inaba', 'USA826', 'CHURU BROTH CHICKEN/TUNA 40GR', 3703, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Inaba', 'USA853', 'CHURU BISQUE CHICKEN 40GR', 2832, '855958006730', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Inaba', 'USA842', 'CHURU STEW CHICKEN 40GR', 2826, '850030015808', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Inaba', 'USD621', 'MEGACHURU DOG CHICKEN/CHEESE 48 GR/ 3 TUBES', 960, '10850030015126', 'Revisar: el código de unidad cargado (10850030015126) tiene 14 dígitos, parece de display o caja. Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRA149606', 'BRAVECTO 250MG (4.5Kg - 10Kg)', 32313, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRA148452', 'BRAVECTO 500MG (10Kg - 20Kg)', 30735, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRA134931', 'BRAVECTO 1,000MG (20Kg - 40Kg)', 25470, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNOB164519', 'NOBIVAC DHPPI (CUADRUPLE) X1DOSIS X1ml', 9427, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRA140639', 'BRAVECTO 1,400MG (40Kg - 56Kg)', 9113, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNOB158214', 'NOBIVAC DAPPvL 4 (QUINTU) X1DOSIS X1ml', 6377, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNOB119382', 'NOBIVAC FELINE 1-HCP X 1 DOSIS X 1ML', 5063, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRA137064', 'BRAVECTO 112,5MG (2Kg - 4.5Kg)', 4878, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNOB16046', 'NOBIVAC DILUENT X 1 DOSIS X 1ML', 4445, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNOB355315', 'NOBIVAC L4 X 1 DOSIS X 1ML', 4052, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNOB211185', 'NOBIVAC PUPPY DP PLUS X 1 DOSIS X 1ML', 2693, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNOB163204', 'NOBIVAC RABIES X 1 DOSIS X 1ML', 2563, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRAPL188384', '*GATO* BRAVECTO PLUS 250MG (2.8Kg - 6.25Kg)', 2544, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNOB17987', 'NOBIVAC KC X 1 DOSIS X 0,4ML', 2520, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNUM216M219552', 'Numelvi 21.6mg 1x30tab 117', 1839, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNOB112939', 'NOBIVAC FELINE FeLV X 1 DOSIS X 1ML', 1446, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNOB113449', 'Nobivac Canine DAPPvL2 + Cv x 25Ds', 1325, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRA219340', 'BRA 1M TRIPLE 200MG 3X1TAB(10 a 20Kg)', 1159, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNOB191596', '*MULTIDOSIS* Nobivac RABIES  10 X 10DS 225', 969, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSEND189077', 'ENDAL PLUS / 4 TABLETAS X 660MG', 724, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNUM72M219535', 'Numelvi 7.2mg 1x30tab 117', 632, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRA219330', 'BRA 1M TRIPLE 50MG 3X1TAB(2.5 a 5Kg)', 516, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRA219346', 'BRA 1M TRIPLE 600MG 3X1TAB(40 a 60Kg)', 490, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNUM316M219569', 'Numelvi 31.6mg 1x30tab 117', 472, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNUM48M219522', 'Numelvi 4.8mg 1x30tab 117', 448, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRAPL187318', 'BRAVECTO PLUS 500MG (6.25Kg - 12.5Kg)', 447, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSPOS112569', 'POSATEX / FRASCO GOTERO 8.8ML', 399, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRA219335', 'BRA 1M TRIPLE 100MG 3X1TAB(5 a 10Kg)', 345, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRAPL190397', 'BRAVECTO PLUS 112,5MG (1.2Kg - 2.8Kg)', 281, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRA219348', 'BRA 1M TRIPLE 400MG 3X1TAB(20 a 40Kg)', 255, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MST61702027', 'T-61 / FRASCO 50ML', 197, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRA219326', 'BRA 1M TRIPLE 25MG 3X1TAB(1.7a2.5Kg)', 22, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSNOB24198', 'NOBIVAC RL X 1 DOSIS X 1ML', 18, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSMOM214166', 'Mometamax Ultra 1x20 117', 4, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'MSD', 'MSBRA213854', 'BRAVECTO 365 /  1 FRASCO X2,51 Gr.', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Matisse', 'FMACAST75SPMT075005B', 'MATISSE GATO ADT CASTRADO SALMON 7,5KG', 2085, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Matisse', 'FMAADUL75SAPMT075003B', 'MATISSE GATO ADULTO SALMON/ARROZ 7,5KG', 1679, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Matisse', 'FMACAST2SPMT020005B', 'MATISSE GATO CASTRADO SALMON 2KG', 1278, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Matisse', 'FMAKITT2PPMT020001B', 'MATISSE GATITOS POLLO 2KG', 920, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Matisse', 'FMAKITT75PPMT075001B', 'MATISSE GATITOS POLLO 7,5KG', 877, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'N&D', 'FNDPCAST75PPND075205B', 'ND PRIME GATO ADT CASTRADO POLLO 7,5KG', 4523, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'N&D', 'FNDOCAST75SPNO075306B', 'ND OCEAN GATO ADT CASTRAD SALMON 7,5KG', 2671, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'N&D', 'FNDPKITT15PPND015201B', 'ND PRIME GATITOS POLLO 1,5KG', 2369, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'N&D', 'FNDOCAST15SPNO015306B', 'ND OCEAN GATO ADT CASTRAD SALMON 1,5KG', 1135, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'N&D', 'FNDPADUL75PPND075202B', 'ND PRIME GATO ADULTO POLLO 7,5KG', 1018, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'N&D', 'FNDPCAST15PPND015205B', 'ND PRIME GATO ADT CASTRADO POLLO 1,5KG', 981, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'N&D', 'FNDPCAST04PPND004205B', 'ND PRIME GATO ADT CASTRADO POLLO 0,4KG', 696, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'COROF2B100032K05400', 'O401 |ORIJEN Original Cat 12LB', 1666, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'COROF2B100032K01800', '*O400 |ORIJEN Original Cat 4LB', 1087, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORKF2B100531K01800', 'O404 |ORIJEN Kitten 4LB', 832, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORFF2B100432K01800', '*O502 |ORIJEN Fit & Trim Cat 4LB', 696, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORFF2B100432K05400', '*O501 |ORIJEN Fit & Trim Cat 12LB', 635, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORSF2B100731K01800', '*O405 |ORIJEN Guardian Senior Cat 4LB', 602, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORGF2B100731K04500', 'O403 |ORIJEN Guardian Senior Cat 10LB', 595, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'COROF1B100133K02000', 'O303 |ORIJEN Original Dog 4.5LB', 432, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORPF1B100033K02000', 'O307 |ORIJEN Puppy 4.5LB', 333, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORSF2B100132K01800', 'ORI 6 FISH C4LB', 257, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'COROF1B100133K10700', 'O302 |ORIJEN Original Dog 23.5LB', 237, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORFF1B100733K10700', 'O308 |ORIJEN Fit & Trim Dog 23.5LB', 200, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORSF2B100132K05400', 'O402 |ORIJEN Six Fish Cat 12LB', 78, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORFF1B100733K02000', 'O309 |ORIJEN Fit & Trim Dog 4.5LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORPF1B100033K10700', 'O306 |ORIJEN Puppy 23.5LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORPF1B100333K10700', 'O304 |ORIJEN Puppy Large 23.5LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORSF1B100233K02000', 'O301 |ORIJEN Senior Dog 4.5LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Orijen', 'CORSF1B100433K02000', 'O305 |ORIJEN Six Fish Dog 4.5LB', 0, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVEFRENA2PVN020004B', 'VETLIFE FELINE RENAL 2KG', 930, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVEFGAST2PVN020002B', 'VETLIFE FELINE GASTROINTESTINAL 2KG', 740, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVECOBDI2PVN020026B', 'VETLIFE CANINE OBESITY DIABETIC 2KG', 577, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVECSTRUV2PVN020032B', 'VETLIFE CANINE URINARY STRUVITE 2KG', 577, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVEFSTRU2PVN020005B', 'VETLIFE FELINE URINARY STRUVITE 2KG', 526, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVECSTRU10PVN101032B', 'VETLIFE CANINE URINARY STRUVITE 10,1KG', 435, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVECHEPA10PVN101022B', 'VETLIFE CANINE HEPATIC 10,1KG', 434, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVECHEPA2PVN020022B', 'VETLIFE CANINE HEPATIC 2KG', 378, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVEFRENA75PVN075004B', 'Vet Life Natural Feline Renal 7.5 KG', 378, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVECGAST2PVN020018B', 'VETLIFE CANINE GASTROINTESTINAL 2KG', 177, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVECGAST10PVN101018B', 'VETLIFE CANINE GASTROINTESTINAL 10,1KG', 137, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVEFSTRU75PVF075005B', 'Vet Life Natural Feline Urinary Struvite 7.5 KG', 126, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('PE', 'Vetlife', 'FVECOBDI10PVN101026B', 'Vet Life Natural Canine Obesity Diabetic 10.1KG', 58, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null)
on conflict (pais, sku) do update set
  marca = excluded.marca, descripcion = excluded.descripcion, stock_ns = excluded.stock_ns, codigo_ns = excluded.codigo_ns,
  que_falta = excluded.que_falta;

-- Copia un SKU de maestra_sku a la maestra del inventario Perú (si existe): código de la unidad y unidades por caja.
create or replace function public.wms_maestra_sync_peru(p_sku text)
returns void language plpgsql security definer set search_path = public as $$
declare v_sku text := upper(btrim(coalesce(p_sku, ''))); r record;
begin
  if to_regclass('peru.maestra') is null then return; end if;
  select max(descripcion) descripcion, max(marca) marca,
         coalesce((select x.codigo_barras from maestra_sku x where upper(x.sku) = v_sku and x.activo and x.multiplo = 1
                    order by (x.codigo_barras ~ '^[0-9]+$') desc limit 1), v_sku) codigo,
         coalesce((select max(x.multiplo) from maestra_sku x where upper(x.sku) = v_sku and x.activo
                    and x.unidad_medida in ('CAJA', 'CAJA_MASTER')), 1) caja
    into r from maestra_sku where upper(sku) = v_sku and activo;
  if r.descripcion is null then return; end if;
  execute 'insert into peru.maestra (sku, descripcion, marca, codigo_barras, unidades_por_caja, activo)
           values ($1, $2, $3, $4, greatest($5, 1), true)
           on conflict (sku) do update set descripcion = coalesce(peru.maestra.descripcion, excluded.descripcion),
             marca = coalesce(peru.maestra.marca, excluded.marca),
             codigo_barras = case when coalesce(peru.maestra.codigo_barras, '''') !~ ''^[0-9]+$'' then excluded.codigo_barras
                                  else peru.maestra.codigo_barras end,
             unidades_por_caja = greatest(excluded.unidades_por_caja, 1), activo = true, actualizado_en = now()'
    using v_sku, r.descripcion, r.marca, r.codigo, r.caja;
end $$;

-- Alta de un artículo que falta: crea UNIDAD (+ DISPLAY y CAJA_MASTER si vienen). Sin código: se usa el SKU como código.
create or replace function public.wms_maestra_alta_faltante(
  p_sku text,
  p_cod_unidad text, p_cod_display text default null, p_un_display integer default null,
  p_cod_caja text default null, p_un_caja integer default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := upper(coalesce(nullif(btrim(p_usuario), ''), 'APP_RF'));
  v_sku text := upper(btrim(coalesce(p_sku, '')));
  a maestra_faltantes%rowtype;
  v_marca text;
  v_filas jsonb := '[]'::jsonb;
  f jsonb; v_cod text; v_um text; v_mult int; v_sin boolean; v_otro text;
begin
  perform public.wms_contexto(v_usr, 'maestra_alta');
  select * into a from maestra_faltantes where upper(sku) = v_sku and estado = 'PENDIENTE' order by pais limit 1 for update;
  if not found then raise exception 'WMS: % no está en la lista de faltantes (o ya se dio de alta). Actualice la lista.', v_sku; end if;
  if exists (select 1 from maestra_sku where upper(sku) = v_sku) then
    update maestra_faltantes set estado = 'DADO_DE_ALTA', resuelto_por = v_usr, resuelto_en = now() where pais = a.pais and sku = a.sku;
    raise exception 'WMS: % ya está en la maestra (lo creó otra persona). Actualice la lista.', v_sku;
  end if;
  if coalesce(p_un_display, 0) = 1 or coalesce(p_un_caja, 0) = 1 then
    raise exception 'WMS: un display o una caja de 1 unidad es la misma unidad: deje las unidades vacías';
  end if;
  if coalesce(p_un_display, 0) > 1 and coalesce(p_un_caja, 0) > 1 and p_un_caja <= p_un_display then
    raise exception 'WMS: la caja master (% u.) debe traer más unidades que el display (% u.)', p_un_caja, p_un_display;
  end if;
  v_marca := upper(coalesce(nullif(btrim(a.marca), ''), 'ESTANDAR'));

  -- filas a crear: código vacío = no trae código (se usa el SKU)
  v_filas := jsonb_build_array(jsonb_build_object('um', 'UNIDAD', 'mult', 1, 'cod', upper(btrim(coalesce(p_cod_unidad, '')))));
  if coalesce(p_un_display, 0) > 1 then
    v_filas := v_filas || jsonb_build_object('um', 'DISPLAY', 'mult', p_un_display, 'cod', upper(btrim(coalesce(p_cod_display, ''))));
  end if;
  if coalesce(p_un_caja, 0) > 1 then
    v_filas := v_filas || jsonb_build_object('um', 'CAJA_MASTER', 'mult', p_un_caja, 'cod', upper(btrim(coalesce(p_cod_caja, ''))));
  end if;

  -- validar todos los códigos antes de crear nada
  for f in select * from jsonb_array_elements(v_filas) loop
    v_cod := f->>'cod';
    if v_cod <> '' then
      if v_cod ~ '^[0-9]+$' and not public.wms_gtin_valido(v_cod) then
        raise exception 'WMS: el código % (%) no es válido (dígito verificador). Vuelva a escanear', v_cod, lower(f->>'um');
      end if;
      select string_agg(distinct m.sku, ', ') into v_otro from maestra_sku m where m.codigo_barras = v_cod and m.activo;
      if v_otro is not null then
        raise exception 'WMS: el código % ya es del SKU %. Revise que sea el producto correcto', v_cod, v_otro;
      end if;
    end if;
  end loop;
  if (select count(distinct x->>'cod') from jsonb_array_elements(v_filas) x where x->>'cod' <> '')
     <> (select count(*) from jsonb_array_elements(v_filas) x where x->>'cod' <> '') then
    raise exception 'WMS: escaneó el mismo código en dos empaques distintos. Revise unidad, display y caja';
  end if;

  for f in select * from jsonb_array_elements(v_filas) loop
    v_um := f->>'um'; v_mult := (f->>'mult')::int; v_cod := f->>'cod'; v_sin := v_cod = '';
    insert into maestra_sku (sku, codigo_barras, descripcion, multiplo, unidad_medida, marca, activo)
    values (v_sku, case when v_sin then v_sku else v_cod end, coalesce(a.descripcion, v_sku), v_mult, v_um, v_marca, true);
    if v_sin and v_um in ('UNIDAD', 'DISPLAY') then   -- que no vuelva a aparecer como "sin EAN"
      insert into maestra_revision_marcas (sku, unidad_medida, multiplo, tipo, codigo, usuario)
      values (v_sku, v_um, v_mult, 'SIN_CODIGO', v_sku, v_usr);
    end if;
    insert into maestra_revision_log (sku, unidad_medida, multiplo, accion, campo, antes, despues, usuario)
    values (v_sku, v_um, v_mult, 'ALTA', 'codigo_barras', null, case when v_sin then v_sku || ' (no trae código)' else v_cod end, v_usr);
  end loop;
  update maestra_faltantes set estado = 'DADO_DE_ALTA', resuelto_por = v_usr, resuelto_en = now() where pais = a.pais and sku = a.sku;
  if a.pais = 'PE' then perform public.wms_maestra_sync_peru(v_sku); end if;   -- script 128: también en la maestra del inventario Perú
  return jsonb_build_object('ok', true, 'filas', jsonb_array_length(v_filas),
                            'mensaje', v_sku || ' dado de alta en la maestra (' || jsonb_array_length(v_filas) || ' empaque(s)). Ya se puede contar.');
end $$;

-- ¿De quién es este código? (para el escaneo del módulo Productos nuevos)
create or replace function public.wms_maestra_identificar_codigo(p_codigo text)
returns jsonb language sql stable security definer set search_path = public as $$
  with q as (select upper(btrim(coalesce(p_codigo, ''))) c),
  v as (select c from q union select ltrim(c, '0') from q where c ~ '^[0-9]+$'
        union select lpad(ltrim(c, '0'), 13, '0') from q where c ~ '^[0-9]+$'
        union select lpad(ltrim(c, '0'), 14, '0') from q where c ~ '^[0-9]+$'),
  m as (select m.* from maestra_sku m where m.activo and (m.codigo_barras in (select c from v) or upper(m.sku) = (select c from q))
        order by (m.codigo_barras in (select c from v)) desc, m.multiplo limit 1)
  select case when exists (select 1 from m)
    then (select jsonb_build_object('existe', true, 'sku', m.sku, 'descripcion', m.descripcion, 'marca', m.marca,
                                    'empaque', m.unidad_medida, 'multiplo', m.multiplo, 'codigo', m.codigo_barras) from m)
    else jsonb_build_object('existe', false, 'codigo', (select c from q)) end;
$$;

-- Agregar lo escaneado: p_empaque UNIDAD / DISPLAY / CAJA (con p_unidades > 1). Si el SKU no existe se crea
-- (con su unidad: si se escaneó un display o una caja, la unidad queda con el SKU como código hasta escanearla).
create or replace function public.wms_maestra_agregar_empaque(
  p_codigo text, p_empaque text, p_unidades integer, p_sku text,
  p_descripcion text default null, p_marca text default null, p_pais text default 'PE', p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := upper(coalesce(nullif(btrim(p_usuario), ''), 'APP_RF'));
  v_cod text := upper(btrim(coalesce(p_codigo, '')));
  v_sku text := upper(btrim(coalesce(p_sku, '')));
  v_emp text := upper(btrim(coalesce(p_empaque, '')));
  v_um text; v_mult int; v_desc text; v_marca text; v_otro text; v_nuevo boolean; f record; ex record;
begin
  perform public.wms_contexto(v_usr, 'maestra_agregar');
  if v_cod = '' then raise exception 'WMS: escanee el código del empaque'; end if;
  if v_sku = '' then raise exception 'WMS: indique a qué SKU corresponde'; end if;
  if v_cod ~ '^[0-9]+$' and not public.wms_gtin_valido(v_cod) then
    raise exception 'WMS: el código % no es válido (dígito verificador). Vuelva a escanear', v_cod;
  end if;
  if v_emp = 'UNIDAD' then v_um := 'UNIDAD'; v_mult := 1;
  elsif v_emp = 'DISPLAY' then v_um := 'DISPLAY'; v_mult := coalesce(p_unidades, 0);
  elsif v_emp in ('CAJA', 'CAJA_MASTER') then v_um := 'CAJA_MASTER'; v_mult := coalesce(p_unidades, 0);
  else raise exception 'WMS: indique si lo escaneado es la unidad, un display o una caja'; end if;
  if v_um <> 'UNIDAD' and v_mult <= 1 then
    raise exception 'WMS: indique cuántas unidades trae %', case when v_um = 'DISPLAY' then 'el display' else 'la caja' end;
  end if;
  select string_agg(distinct m.sku, ', ') into v_otro from maestra_sku m where m.codigo_barras = v_cod and m.activo;
  if v_otro is not null then
    raise exception 'WMS: el código % ya está en la maestra (SKU %)', v_cod, v_otro;
  end if;

  select f2.* into f from maestra_faltantes f2 where upper(f2.sku) = v_sku order by (f2.pais = upper(coalesce(p_pais, 'PE'))) desc limit 1;
  v_nuevo := not exists (select 1 from maestra_sku where upper(sku) = v_sku);
  if v_nuevo then
    v_desc := coalesce(nullif(btrim(p_descripcion), ''), f.descripcion);
    if v_desc is null then raise exception 'WMS: % es un SKU nuevo: escriba su descripción', v_sku; end if;
    v_marca := upper(coalesce(nullif(btrim(p_marca), ''), f.marca, 'ESTANDAR'));
  else
    select m.descripcion, m.marca into v_desc, v_marca from maestra_sku m where upper(m.sku) = v_sku order by m.multiplo limit 1;
    v_sku := (select m.sku from maestra_sku m where upper(m.sku) = v_sku limit 1);
  end if;

  -- ¿Ya existe ese empaque para el SKU? Si tenía el SKU como código provisorio, se reemplaza por el escaneado.
  select * into ex from maestra_sku m where m.sku = v_sku and m.unidad_medida = v_um and m.multiplo = v_mult and m.activo limit 1;
  if found then
    if ex.codigo_barras <> upper(v_sku) then
      raise exception 'WMS: % ya tiene % de % u. con el código %', v_sku,
        case v_um when 'UNIDAD' then 'unidad' when 'DISPLAY' then 'display' else 'caja' end, v_mult, ex.codigo_barras;
    end if;
    update maestra_sku set codigo_barras = v_cod, updated_at = now()
     where sku = ex.sku and unidad_medida = ex.unidad_medida and multiplo = ex.multiplo and codigo_barras = ex.codigo_barras;
  else
    insert into maestra_sku (sku, codigo_barras, descripcion, multiplo, unidad_medida, marca, activo)
    values (v_sku, v_cod, v_desc, v_mult, v_um, v_marca, true);
  end if;
  -- SKU nuevo escaneando un display o una caja: se crea también la unidad (para poder contar unidades sueltas)
  if v_nuevo and v_um <> 'UNIDAD' then
    insert into maestra_sku (sku, codigo_barras, descripcion, multiplo, unidad_medida, marca, activo)
    values (v_sku, v_sku, v_desc, 1, 'UNIDAD', v_marca, true) on conflict do nothing;
  end if;
  insert into maestra_revision_log (sku, unidad_medida, multiplo, accion, campo, antes, despues, usuario)
  values (v_sku, v_um, v_mult, case when v_nuevo then 'ALTA_ESCANEO' else 'EMPAQUE_NUEVO' end, 'codigo_barras', null, v_cod, v_usr);
  update maestra_faltantes set estado = 'DADO_DE_ALTA', resuelto_por = v_usr, resuelto_en = now()
   where upper(sku) = upper(v_sku) and estado = 'PENDIENTE';
  if upper(coalesce(p_pais, 'PE')) = 'PE' then perform public.wms_maestra_sync_peru(v_sku); end if;
  return jsonb_build_object('ok', true, 'sku', v_sku, 'nuevo', v_nuevo,
    'mensaje', case when v_nuevo then v_sku || ' creado en la maestra con su ' else 'Agregado a ' || v_sku || ': ' end
               || case v_um when 'UNIDAD' then 'unidad' when 'DISPLAY' then 'display de ' || v_mult || ' u.' else 'caja de ' || v_mult || ' u.' end
               || ' (' || v_cod || ').');
end $$;

grant execute on function public.wms_maestra_identificar_codigo(text),
  public.wms_maestra_agregar_empaque(text, text, integer, text, text, text, text, text),
  public.wms_maestra_alta_faltante(text, text, text, integer, text, integer, text)
  to anon, authenticated, service_role;
revoke all on function public.wms_maestra_sync_peru(text) from public, anon, authenticated;

-- Módulo de la app y permiso para quien ya cuenta el inventario de Perú
do $$
declare v_tipo text;
begin
  if to_regclass('public.wms_modulos_app') is not null then
    insert into public.wms_modulos_app (codigo, plataforma, nombre, descripcion, orden, indice_app, reemplaza, activo) values
      ('APP_PRODUCTOS_NUEVOS', 'RF', 'Productos nuevos', 'Perú: agregar productos que no están en la maestra escaneando (app 2026.12.18.2)',
       192, 22, '{}', true)
    on conflict (codigo) do update set indice_app = excluded.indice_app, descripcion = excluded.descripcion, nombre = excluded.nombre;
  end if;
  if to_regclass('public.wms_perfiles_usuario') is not null then
    update public.wms_perfiles_usuario set modulos_rf = array_append(modulos_rf, 'APP_PRODUCTOS_NUEVOS')
     where 'APP_INVENTARIO_PERU' = any(modulos_rf) and not ('APP_PRODUCTOS_NUEVOS' = any(modulos_rf));
  end if;
  select data_type into v_tipo from information_schema.columns
   where table_schema = 'public' and table_name = 'wms_usuarios' and column_name = 'modulos_rf';
  if v_tipo = 'ARRAY' then
    execute $q$update public.wms_usuarios set modulos_rf = array_append(modulos_rf, 'APP_PRODUCTOS_NUEVOS')
              where 'APP_INVENTARIO_PERU' = any(modulos_rf) and not ('APP_PRODUCTOS_NUEVOS' = any(modulos_rf))$q$;
  elsif v_tipo is not null then
    execute $q$update public.wms_usuarios set modulos_rf = modulos_rf || ',APP_PRODUCTOS_NUEVOS'
              where modulos_rf ilike '%APP_INVENTARIO_PERU%' and modulos_rf not ilike '%APP_PRODUCTOS_NUEVOS%'$q$;
  end if;
end $$;

notify pgrst, 'reload schema';
commit;
-- Verificación (solo lectura): select pais, estado, count(*) from maestra_faltantes group by 1, 2;
-- FIN 128
