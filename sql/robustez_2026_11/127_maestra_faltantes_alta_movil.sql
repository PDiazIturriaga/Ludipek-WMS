-- =====================================================================
-- LUDIPEK WMS · 127 ARTÍCULOS QUE FALTAN EN LA MAESTRA: ALTA DESDE EL CELULAR (18-12-2026)  (requiere 118)
--
-- Archivo "Data FAltante CL PE 18.12": 130 productos de Chile con stock o ventas en NetSuite que NO están en la
-- maestra del WMS. Sin maestra no se pueden contar en el inventario general (el celular no reconoce el SKU).
-- Quedan como pendientes "FALTA EN MAESTRA" en la tarjeta Pendientes de revisión de la pantalla Maestra del celular:
--   · El operador escanea el código de la unidad, del display y de la caja master (con sus unidades), o marca
--     "no trae código". Lo que ya anotó bodega en el Excel aparece como sugerencia ("Usar lo que anotó bodega").
--   · Al confirmar se crean las filas en maestra_sku (UNIDAD, DISPLAY, CAJA_MASTER) y el pendiente desaparece.
--   · "No hay en bodega" lo saca de la lista sin crear nada (por ejemplo los S/E del Excel).
-- Nada se crea en la maestra al ejecutar este script: solo se carga la lista. Cada alta queda en maestra_revision_log.
-- Se puede ejecutar más de una vez (no pisa lo ya resuelto). Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

create table if not exists public.maestra_faltantes (
  pais text not null,
  sku text not null,
  marca text, descripcion text,
  stock_ns numeric not null default 0,
  codigo_ns text,                 -- código de la unidad que hoy tiene NetSuite (si tiene)
  que_falta text,
  bodega_cod_unidad text, bodega_cod_display text, bodega_un_display text,
  bodega_cod_caja text, bodega_un_caja text, bodega_resultado text, bodega_por text, bodega_comentario text,
  estado text not null default 'PENDIENTE' check (estado in ('PENDIENTE', 'DADO_DE_ALTA', 'NO_HAY_EN_BODEGA')),
  resuelto_por text, resuelto_en timestamptz,
  cargado_en timestamptz not null default now(),
  primary key (pais, sku));
alter table public.maestra_faltantes enable row level security;

insert into public.maestra_faltantes (pais, marca, sku, descripcion, stock_ns, codigo_ns, que_falta,
  bodega_cod_unidad, bodega_cod_display, bodega_un_display, bodega_cod_caja, bodega_un_caja,
  bodega_resultado, bodega_por, bodega_comentario)
values
  ('CL', 'Dog''s Care', 'DCG06', 'Pañal Hembra Tamaño G 6 Unidades', 7, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Dog''s Care', 'DCPM06', 'Pañal Macho Tamaño P 6 Unidades', 5, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Dog''s Care', 'DCGM06', 'Pañal Macho Tamaño G 6 Unidades', 3, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP33010', 'Pelos Sin Manchas Perro 80 ml', 203, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP34005', 'Repelente Objetos Perro 120 ml', 115, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP33011', 'Loción Limpia Orejas 80 ml', 54, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP15008', 'Shampoo Neem AP 400 ml', 10, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP34007', 'Anti Coprofágico Perro 120 ml', 9, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP12011', 'Shampoo Pelos Oscuros 400 ml', 7, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP12019', 'Acondicionador 400 ml', 4, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP35010', 'Anti Stress Perro 120 ml', 4, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP35008', 'Anti Rascado Perros y Gatos 120 ml', 3, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP12007', 'Shampoo Citronela 400 ml', 2, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP12010', 'Shampoo Pelos Claros 400 ml', 2, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP32028', 'Baño Espuma Perro y Gato 100 ml', 2, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP12008', 'Shampoo Neutro 400 ml', 1, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Green Pet', 'GP12009', 'Shampoo Cachorro 400 ml', 1, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Inaba', 'USA603 FC', 'CHURU CAT CHICKEN 14GR/4 TUBES FC', 163200, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades). Es la versión fecha corta de USA603 (mismo producto físico).', null, null, null, null, null, null, null, null),
  ('CL', 'Inaba', 'USA601 FC', 'CHURU CAT TUNA 14GR/4 TUBES FC', 102048, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades). Es la versión fecha corta de USA601 (mismo producto físico).', null, null, null, null, null, null, null, null),
  ('CL', 'Inaba', 'USA608 FC', 'CHURU CAT CHICKEN/SHRIMP 14GR/4 TUBES', 61152, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades). Es la versión fecha corta de USA608 (mismo producto físico).', null, null, null, null, null, null, null, null),
  ('CL', 'Inaba', 'USA625', 'CHURU CAT VARIET TUN/SEAFOOD 14G/20P BX', 3258, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '850030015471', 'S/D', 'S/D', '10850030015478', '16', '-', '-', '-'),
  ('CL', 'Inaba', 'USA626', 'CHURU CAT VARIET SEAFOOD MIX 14G/20P BX', 3258, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '850030015488', 'S/D', 'S/D', '10850030015485', '16', '-', '-', '-'),
  ('CL', 'Inaba', 'USA635', 'CHURU CAT VARIET TUNA/CHICKE 14G/20P BOX', 3258, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '810100857400', 'S/D', 'S/D', '10810100857407', '16', '-', '-', '-'),
  ('CL', 'Inaba', 'USA638', 'CHURU KITTEN VARIE TUN/CHICK 14G/20P BX', 3258, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '810100857431', 'S/D', 'S/D', '10810100857438', '16', '-', '-', '-'),
  ('CL', 'Inaba', 'USA646', 'CHURU CAT VARIET TUN/SEAFOOD 14G/40P BX', 654, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '810100857455', 'S/D', 'S/D', '10810100857452', '12', '-', '-', '-'),
  ('CL', 'Inaba', 'USA647', 'CHURU CAT VARIET CHICK/SEAFO 14G/40P BX', 654, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '810100857462', 'S/D', 'S/D', '10810100857469', '12', '-', '-', '-'),
  ('CL', 'Inaba', 'USA552', 'FILETE GRILLADO POLLO 15GR', 497, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Inaba', 'USA708L', 'JUICY BITES TUNA/CHICK+SHR/SEAF 11G/40P', 320, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '18859387702347', '=/U', '40', '28859387703068', '8', '-', '-', '-'),
  ('CL', 'Inaba', 'USA501', 'FILETE GRILLADO ATUN 15GR', 171, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Inaba', 'USA706L', 'JUICY BITES FISH/CLAM+SCALL/CRAB 11G/40P', 160, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '18859387702323', '=/U', '40', '28859387703044', '8', '-', '-', '-'),
  ('CL', 'Inaba', 'USA707L', 'JUICY BITES SHR/SEAF+BROTH/CALAM 11G/40P', 160, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '18859387702330', '=/U', '40', '28859387703051', '8', '-', '-', '-'),
  ('CL', 'Inaba', 'USD722', 'CHURU BITES DOG TUNA 12GR X8 PACKS', 54, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Litter Locker', 'LLDR', 'Litter Locker Refill Bolsa', 9, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Litter Locker', 'LLDPP', 'Litter Locker Pail Design Plus', 7, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Litter Locker', 'LLBW', 'LITTER BOX BANDEJ SANITARIA/PALA WHITE', 2, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Natura Nourish', 'PT9600', 'DENTAL TREAT SPIKES REFILL CHICKN 32PZ', 21, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '846295096003', 'S/C', '12', 'S/C', '48', '-', '-', '-'),
  ('CL', 'Natura Nourish', 'PT9637', 'PET TREAT UNICORNIO 2/1 DENTAL POLLO', 15, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '846295096379', 'S/C', '6', 'S/C', '36', '-', '-', '-'),
  ('CL', 'Natura Nourish', 'PT9638', 'PET TREAT BABY T.REX 2/1 DENTAL POLLO', 12, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '846295096386', 'S/C', '6', 'S/C', '36', '-', '-', '-'),
  ('CL', 'Natura Nourish', 'PT9013', 'DENTAL CHEWS SOGA YUMMI MENTA 170GR', 10, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '846295090131', 'S/C', '12', 'S/C', '48', '-', '-', '-'),
  ('CL', 'Natura Nourish', 'PT9015', 'DENTAL CHEWS TOOTHBRUSH MENTA 170GR', 9, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '846295090155', 'S/C', '12', 'S/C', '48', '-', '-', '-'),
  ('CL', 'Natura Nourish', 'PT9605', 'PET TREAT ESTEGOSAU 2/1 DENTAL POLLO', 9, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '846295096058', 'S/C', '6', 'S/C', '24', '-', '-', '-'),
  ('CL', 'Natura Nourish', 'PT9014', 'DENTAL CHEWS TOOTHBRUSH CHICKEN 170GR', 7, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '846295090148', 'S/C', '12', 'S/C', '48', '-', '-', '-'),
  ('CL', 'Natura Nourish', 'PT9016', 'DENTAL CH TOOTHBRUSH FRUIT/VEGGIE 170G', 6, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '846295090162', 'S/C', '12', 'S/C', '48', '-', '-', '-'),
  ('CL', 'Natura Nourish', 'PT9602', 'PET TREAT ERIZO 2 EN 1 DENTAL POLLO', 3, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '846295096027', 'S/C', '6', 'S/C', '24', '-', '-', '-'),
  ('CL', 'Natura Nourish', 'PT9603', 'PET TREAT COCODRILO 2/1 DENTAL POLLO', 3, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '846295096034', 'S/C', '6', 'S/C', '24', '-', '-', '-'),
  ('CL', 'Natura Nourish', 'PT9606', 'PET TREAT PELOTA 2 EN 1 DENTAL POLLO', 1, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '846295096065', 'S/C', '6', 'S/C', '24', '-', '-', '-'),
  ('CL', 'Nup Pets', 'NUP04', 'NUP! Pets Condroprotector 120 gr', 153, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Nup Pets', 'NUP05', 'NUP! Pets Beauty & Skin 120 gr', 56, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Nup Pets', 'NUP02', 'NUP! Pets Pre & Probióticos Pollo 120 gr', 1, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Pawz', 'PZL', 'Botitas Morado Tamaño L', 11, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Pawz', 'PZBLKXL', 'Botitas Negro Tamaño XL', 10, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Pawz', 'PZS', 'Botitas Rojo Tamaño S', 10, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Pawz', 'PZBLKXS', 'Botitas Negro Tamaño XS', 9, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Pawz', 'PZBLKXX', 'Botitas Negro Tamaño XXS', 9, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Pawz', 'PZXS', 'Botitas Naranjo Tamaño XS', 8, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Pawz', 'PZBLKL', 'Botitas Negro Tamaño L', 6, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Pawz', 'PZM', 'Botitas Azul Tamaño M', 6, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Pawz', 'PZBLKM', 'Botitas Negro Tamaño M', 4, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'Pawz', 'PZBLKS', 'Botitas Negro Tamaño S', 2, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E', 'S/E'),
  ('CL', 'PremierPet', 'PR3014-242', 'AMB INT CAT STERILISED POLLO 1,5KG', 785, '7897348207658', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3015-004', 'AMB INT KITTEN POLLO 7,5KG', 151, '7897348202509', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3003-004', 'AMB INT PUPPY POLLO/SALMON 2,5KG', 117, '7897348201274', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3032-062', 'GOLDEN SEC NAT PUPPY MINI POLLO/ARZ 3KG', 98, '7897348205579', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3034-121', 'COOKIE PUPPY COCO/AVENA 250GR', 54, '7897348200246', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3014-043', 'AMB INT CAT ADULT POLLO 7,5KG', 41, '7897348202493', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3032-041', 'GOLDEN SEC NAT PUPPY 3KG', 40, '7897348205593', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3002-004', 'AMB INT DOG ADULT POLLO/SALMON 2,5KG', 39, '7897348201021', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3002-010', 'AMB INT DOG ADULT POLLO/SALMON 12KG', 35, '7897348203193', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3034-141', 'COOKIE DOG ADULT FIT POLLO/PAPA 250GR', 35, '7897348200369', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3027-021', 'NUTRI CLIN CAT URINARY ADULT 1,5KG', 31, '7897348204442', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3026-321', 'NUTRI CLIN DOG RENAL ADULT SMALL 2KG', 25, '7897348208181', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3034-081', 'COOKIE PUPPY FRUTOS ROJOS/AVENA 250GR', 22, '7897348206804', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3026-161', 'NUTRI CLIN DOG HYPOAL ADULT SMALL 2KG', 21, '7897348207306', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3015-003', 'AMB INT KITTEN POLLO 1,5KG', 19, '7897348202325', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRGF3006-022', 'GD FORM DOG ADULTO SALMÓN/ARROZ 15KG', 19, '7897348201137', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3034-061', 'COOKIE DOG ADULT SMALL F.ROJOS/AVEN 250GR', 16, '7897348206798', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3027-002', 'NUTRI CLIN CAT RENAL ADULT 1,5KG', 15, '7897348204459', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3027-041', 'NUTRI CLIN CAT OBESITY ADULT 1,5KG', 14, '7897348204466', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3002-024', 'AMB INT DOG SENIOR POLLO/SALMON 2,5KG', 13, '7897348203995', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3003-010', 'AMB INT PUPPY POLLO/SALMON 12KG', 12, '7897348203254', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3014-084', 'AMB INT CAT LONG HAIR POLLO 1,5KG', 12, '7897348205371', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3014-243', 'AMB INT CAT STERILISED POLLO 7,5KG', 12, '7897348207641', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3033-042', 'GOLDEN SEC NAT CAT STERILISED POLLO/CALAB 3KG', 12, '7897348207108', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3026-121', 'NUTRI CLIN DOG OBESITY ADULT SMALL 2KG', 11, '7897348206033', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3032-022', 'GOLDEN SEC NAT DOG ADULT MINI 3KG', 11, '7897348205623', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3032-082', 'GOLDEN SEC NAT DOG ADULT CALAB 12KG', 10, '7897348207085', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3002-025', 'AMB INT DOG SENIOR POLLO/SALMON 12KG', 9, '7897348203476', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3034-101', 'COOKIE DOG ADULT SMALL COCO/AVEN 250GR', 9, '7897348200253', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3032-081', 'GOLDEN SEC NAT DOG ADULT CALAB 3KG', 9, '7897348207078', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRGF3007-041', 'GD FORM DOG PUPPY CARNE/ARROZ 15KG', 9, '7897348202134', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRGS3016-004', 'GOLDEN S PERRO AD POLLO Y CARNE 20KG', 9, '7897348203162', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3004-282', 'RAZA FRENCH BULLDOG ADULT POLLO 2,5KG', 8, '7897348206866', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3014-042', 'AMB INT CAT ADULT POLLO 1,5KG', 8, '7897348202301', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3014-282', 'AMB INT GATO CASTRADO 7a11/POLLO 1,5K', 8, '7897348207719', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3004-166', 'RAZA YORKSHIRE ADULT POLLO 2,5KG', 7, '7897348203148', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3032-063', 'GOLDEN SEC NAT PUPPY MINI POLLO/ARZ 10,1KG', 7, '7897348205586', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3033-002', 'GOLDEN SEC NAT CAT ADULT POLLO/ARZ 3KG', 7, '7897348205524', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3033-022', 'GOLDEN SEC NAT KITTEN POLLO/ARZ 3KG', 7, '7897348205555', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3002-140', 'AMB INT DERMACARE DOG ADUL/SALMON 2,5K', 5, '7897348204923', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3014-082', 'AMB INT CAT LONG HAIR POLLO 7,5KG', 5, '7897348203599', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRF3000-004', 'PREM FORMULA PERRO ADULT MED/POLLO 20K', 4, '7897348200833', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3033-003', 'GOLDEN SEC NAT CAT ADULT POLLO/ARZ 10,1KG', 4, '7897348205531', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRGS3016-002', 'GOLDEN S PERRO AD POLLO Y CARNE 15KG', 4, '7897348202431', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3004-064', 'RAZA BULLDOG ADULT POLLO 12KG', 3, '7897348203353', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3004-164', 'RAZA YORKSHIRE ADULT POLLO 7,5KG', 3, '7897348202813', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3004-283', 'RAZA FRENCH BULLDOG ADULT POLLO 7,5KG', 3, '7897348206873', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3002-120', 'AMB INT DOG ADULT CASTRADO 2,5KG', 2, '7897348204688', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3026-162', 'NUTRI CLIN DOG HYPO ADULT SMALL 10,1KG', 2, '7897348207320', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3025-002', 'GOLDEN GATOS GATITOS SABOR POLLO 3 KG', 2, '7897348203513', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3033-023', 'GOLDEN SEC NAT KITTEN POLLO/ARZ 10,1KG', 2, '7897348205845', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRGF3006-091', 'GD FORM DOG ADULT SMALL CARNE/ARZ 15KG', 2, '7897348205319', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRF3001-041', 'PREM FORMULA PUPPY RAZA GRANDE/GI 15KG', 1, '7897348202158', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3024-008', 'GOLDEN GATOS CASTRADOS SABOR POLLO 3KG', 1, '7897348203490', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRMG30', 'Muestra Gato 30 gr', 1, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PR3002-121', 'AMB INT DOG ADULT CASTRADO 12KG', 0, '7897348204671', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3032-023', 'GOLDEN SEC NAT DOG ADULT MINI 10,1KG', 0, '7897348205630', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'PremierPet', 'PRG3033-043', 'GOLDEN SEC NAT CAT STERILISED POLLO/CALAB 10,1KG', 0, '7897348207115', 'Falta: display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'Progato', 'PGP04', 'ProGato Premium 4 kg', 373, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, 'S/D', 'S/D', 'S/C', 'S/C', '-', '-', '-'),
  ('CL', 'Progato', 'PGP010', 'ProGato Premium 10 kg', 204, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, 'S/D', 'S/D', 'S/C', 'S/C', '-', '-', '-'),
  ('CL', 'Progato', 'PGSB02', 'Progato Super Best 2,1 kg', 13, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, 'S/D', 'S/D', 'S/C', 'S/C', '-', '-', '-'),
  ('CL', 'Two Brothers', 'TBSANL01', 'TWO BROTHERS ANTIBACTERIAL WIPES X40', 4053, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '739802490718', 'S/D', 'S/D', 'S/C', 'S/C', '-', '-', '-'),
  ('CL', 'Two Brothers', 'TBHYP01', 'TWO BROTHERS HYPOALLERGENIC WIPES X40', 7, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', '739802490701', 'S/D', 'S/D', 'S/C', '30', '-', '-', '-'),
  ('CL', 'WashBar', 'WBPS', 'Shampoo Natural Cachorro Argan Lavenda 250 ml', 82, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'WashBar', 'WBREPEL', 'Repelente de Pulgas Perros 40 ml', 48, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'WashBar', 'WBISTS', 'Spray Tópico Alivia Picazón Manuka+Kakadu 125 ml', 39, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'WashBar', 'WBOSFD', 'Jabón WashBar Perros 100 gr', 30, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'WashBar', 'WBNSIS', 'Shampoo Alivia Picazón Manuka+Kakadu 250 ml', 29, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'WashBar', 'WBMB', 'Washbar Manuka Perro 80 gr', 3, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'WizSmart', 'WS14', 'WizSmart Alfombras Higiénicas Ultra 14 Unidades', 10, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null),
  ('CL', 'WizSmart', 'WSU30', 'WizSmart Alfombras Higiénicas Ultra 30 Unidades', 7, null, 'Falta: código unidad, display (código y unidades) si existe, caja master (código y unidades).', null, null, null, null, null, null, null, null)
on conflict (pais, sku) do update set
  marca = excluded.marca, descripcion = excluded.descripcion, stock_ns = excluded.stock_ns, codigo_ns = excluded.codigo_ns,
  que_falta = excluded.que_falta, bodega_cod_unidad = excluded.bodega_cod_unidad, bodega_cod_display = excluded.bodega_cod_display,
  bodega_un_display = excluded.bodega_un_display, bodega_cod_caja = excluded.bodega_cod_caja, bodega_un_caja = excluded.bodega_un_caja,
  bodega_resultado = excluded.bodega_resultado, bodega_por = excluded.bodega_por, bodega_comentario = excluded.bodega_comentario;

-- Pendientes de revisión (118) + artículos que faltan en la maestra (primero en la lista)
create or replace function public.wms_maestra_revision_pendientes(p_bodega text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  with m as (
    select * from maestra_sku where activo
  ), stock as (
    select upper(sku) as sku, sum(cantidad_unidades) as unidades
      from bodega_inventario_ubicacion
     where p_bodega is null or bodega = p_bodega
     group by upper(sku)
  ), uni as (
    select distinct on (sku) * from m where multiplo = 1
     order by sku, (unidad_medida = 'UNIDAD') desc, public.wms_gtin_valido(codigo_barras) desc
  ), t as (
    select m.sku, m.unidad_medida, m.multiplo, m.codigo_barras as codigo, 'CODIGO_IMPOSIBLE' as tipo,
           'El código ' || m.codigo_barras || ' no puede existir (dígito verificador o largo inválido): escanee el empaque' as motivo, 1 as prioridad
      from m
     where m.codigo_barras ~ '^[0-9]+$' and upper(m.codigo_barras) <> upper(m.sku) and not public.wms_gtin_valido(m.codigo_barras)
    union all
    select m.sku, m.unidad_medida, m.multiplo, m.codigo_barras, 'CODIGO_DUDOSO', c.motivo || ': escanee el empaque', 2
      from m join maestra_revision_confirmar c
        on c.sku = m.sku and c.unidad_medida = m.unidad_medida and c.multiplo = m.multiplo and c.codigo = m.codigo_barras
    union all
    select m.sku, m.unidad_medida, m.multiplo, m.codigo_barras, 'SIN_EAN',
           case when m.multiplo = 1 then 'La unidad tiene código interno (' || m.codigo_barras || '): escanee su EAN'
                else 'El ' || lower(m.unidad_medida) || ' tiene código interno (' || m.codigo_barras || '): escanee su código' end, 3
      from m
     where (m.multiplo = 1 or m.unidad_medida in ('DISPLAY', 'PACK'))
       and m.codigo_barras !~ '^[0-9]+$'
    union all
    select u.sku, u.unidad_medida, u.multiplo, u.codigo_barras, 'SIN_PESO', 'La unidad no tiene peso: pésela con su empaque', 4
      from uni u where coalesce(u.peso_gr, 0) <= 0
    union all
    select m.sku, m.unidad_medida, m.multiplo, m.codigo_barras, 'PESO_NO_CUADRA',
           initcap(replace(m.unidad_medida, '_', ' ')) || ' de ' || m.multiplo || ' u. pesa ' || round(m.peso_gr) || ' g, pero '
             || m.multiplo || ' × ' || round(u.peso_gr) || ' g = ' || round(m.multiplo * u.peso_gr) || ' g: pese la unidad y el empaque', 5
      from m join uni u on u.sku = m.sku
     where m.multiplo > 1 and m.peso_gr > 0 and u.peso_gr > 0
       and (m.peso_gr / (m.multiplo * u.peso_gr) < 0.8 or m.peso_gr / (m.multiplo * u.peso_gr) > 2)
  ), f as (
    select t.*, coalesce(s.unidades, 0) as stock,
           (select x.descripcion from m x where x.sku = t.sku order by x.multiplo limit 1) as descripcion,
           (select x.marca from m x where x.sku = t.sku order by x.multiplo limit 1) as marca,
           (select u.peso_gr from uni u where u.sku = t.sku) as peso_unidad,
           (select u.unidad_medida from uni u where u.sku = t.sku) as unidad_um,
           (select u.codigo_barras from uni u where u.sku = t.sku) as unidad_codigo,
           (select x.peso_gr from m x where x.sku = t.sku and x.unidad_medida = t.unidad_medida and x.multiplo = t.multiplo
                                       and x.codigo_barras = t.codigo) as peso_fila
      from t left join stock s on s.sku = upper(t.sku)
     where not exists (select 1 from maestra_revision_marcas k
                        where k.sku = t.sku and k.unidad_medida = t.unidad_medida and k.multiplo = t.multiplo
                          and ((t.tipo in ('CODIGO_IMPOSIBLE', 'CODIGO_DUDOSO', 'SIN_EAN')
                                and k.tipo in ('SIN_CODIGO', 'CODIGO_CONFIRMADO') and k.codigo is not distinct from t.codigo)
                            or (t.tipo in ('SIN_PESO', 'PESO_NO_CUADRA') and k.tipo = 'PESO_CONFIRMADO'
                                and t.tipo = 'PESO_NO_CUADRA')))
  ), falt as (
    select jsonb_build_object(
             'sku', a.sku, 'unidad_medida', 'UNIDAD', 'multiplo', 1, 'codigo', '', 'tipo', 'FALTA_EN_MAESTRA', 'prioridad', 0,
             'motivo', 'No está en la maestra: sin esto no se puede contar. Escanee la unidad, el display y la caja master.',
             'descripcion', a.descripcion, 'marca', a.marca,
             'stock', greatest(coalesce(s.unidades, 0), a.stock_ns), 'stock_ns', a.stock_ns, 'codigo_ns', a.codigo_ns,
             'que_falta', a.que_falta,
             'bodega', jsonb_strip_nulls(jsonb_build_object(
               'unidad', a.bodega_cod_unidad, 'display', a.bodega_cod_display, 'un_display', a.bodega_un_display,
               'caja', a.bodega_cod_caja, 'un_caja', a.bodega_un_caja, 'resultado', a.bodega_resultado,
               'por', a.bodega_por, 'comentario', a.bodega_comentario))) as j,
           a.stock_ns, a.sku
      from maestra_faltantes a
      left join stock s on s.sku = upper(a.sku)
     where a.estado = 'PENDIENTE'
       and a.pais = case when coalesce(p_bodega, '') ~* '(per[uú]|c[eé]ntrica|trujillo)' then 'PE' else 'CL' end
       and not exists (select 1 from maestra_sku x where upper(x.sku) = upper(a.sku))
  )
  select coalesce((select jsonb_agg(j order by stock_ns desc, sku) from falt), '[]'::jsonb)
      || coalesce((select jsonb_agg(to_jsonb(f) order by f.prioridad, f.stock desc, f.sku, f.multiplo) from f), '[]'::jsonb);
$$;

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
  return jsonb_build_object('ok', true, 'filas', jsonb_array_length(v_filas),
                            'mensaje', v_sku || ' dado de alta en la maestra (' || jsonb_array_length(v_filas) || ' empaque(s)). Ya se puede contar.');
end $$;

-- Sacar de la lista sin crear nada (no hay producto en bodega para revisar)
create or replace function public.wms_maestra_faltante_no_hay(p_sku text, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_usr text := upper(coalesce(nullif(btrim(p_usuario), ''), 'APP_RF')); n int;
begin
  update maestra_faltantes set estado = 'NO_HAY_EN_BODEGA', resuelto_por = v_usr, resuelto_en = now()
   where upper(sku) = upper(btrim(coalesce(p_sku, ''))) and estado = 'PENDIENTE';
  get diagnostics n = row_count;
  if n = 0 then raise exception 'WMS: % ya no está pendiente. Actualice la lista.', p_sku; end if;
  insert into maestra_revision_log (sku, accion, campo, antes, despues, usuario)
  values (upper(btrim(p_sku)), 'FALTANTE_NO_HAY', 'maestra_faltantes', 'PENDIENTE', 'NO_HAY_EN_BODEGA', v_usr);
  return jsonb_build_object('ok', true, 'mensaje', upper(btrim(p_sku)) || ' sale de la lista: no hay en bodega.');
end $$;

grant execute on function public.wms_maestra_revision_pendientes(text),
  public.wms_maestra_alta_faltante(text, text, text, integer, text, integer, text),
  public.wms_maestra_faltante_no_hay(text, text)
  to anon, authenticated, service_role;

notify pgrst, 'reload schema';
commit;

-- Verificación (solo lectura): pendientes por estado
-- select estado, count(*) from maestra_faltantes group by estado;
-- FIN 127
