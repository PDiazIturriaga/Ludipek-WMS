-- =====================================================================
-- LUDIPEK WMS · 153 PERÚ: ALTA EN LA MAESTRA DE LOS PRODUCTOS ESCANEADOS (archivo "Data FAltante CL PE 18.12", revisado 24-12)
--   (requiere 127 y 128)
--
-- Perú escaneó los códigos de 70 productos de su lista «Faltan en la maestra». Este script los da de alta igual que el
-- módulo Productos nuevos del celular (misma función wms_maestra_alta_faltante): crea la UNIDAD con su código y, si
-- vienen, el DISPLAY y la CAJA MASTER con sus unidades; deja registro en maestra_revision_log, marca el producto como
-- dado de alta en la lista y lo copia a la maestra del inventario Perú.
--   · Caja master informada con 1 unidad = el saco o caja se vende por unidad: no se crea caja aparte.
--   · Caja master con unidades pero sin código: se crea con el SKU como código provisorio (se escanea después, igual que
--     en el celular).
--   · Si el SKU ya estaba en la maestra, solo agrega los empaques escaneados que falten (no cambia los que ya existen).
--   · Casos revisados a mano:
--       USA853 y USA842: el display venía con el mismo código que la unidad → el display queda sin código.
--       USD621: el "código unidad" es de 14 dígitos e igual al del display → es el del display; la unidad queda sin código.
-- Cada producto se procesa por separado: si uno falla (código repetido en otro SKU, etc.) los demás se cargan igual y el
-- motivo sale en los avisos (NOTICE) al final. No toca stock ni Kardex.
-- Se puede ejecutar más de una vez. Ejecutar el archivo completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  r record; e record;
  v_usr constant text := 'SCRIPT_153';
  v_altas int := 0; v_empaques int := 0; v_ya int := 0; v_err int := 0;
  v_msgs text[] := '{}';
  v_otro text;
begin
  for r in select * from (values
    ('CACBF2B200633K01800', 'Acana', 'A201 |ACANA Bountiful Catch Cat 4LB', '064992612047', null, null, null, 8, null),
    ('CACSF1B200433K02000', 'Acana', 'A107 |ACANA Singles Lamb & Apple 4.5LB', '064909713911', null, null, null, 7, null),
    ('CACSF1B200433K10200', 'Acana', 'A108 |ACANA Singles Lamb & Apple 22.5LB', '064992713935', null, null, null, null, null),
    ('CACWF2B200233K04500', 'Acana', 'A203 |ACANA Wild Atlantic Cat 10LB', '064992685119', null, null, null, null, null),
    ('CACWF2B200234K01800', 'Acana', 'A202 |ACANA Wild Atlantic Cat 4LB', '064992685041', null, null, null, 8, null),
    ('CACFF1B200932K11400', 'Acana', 'A105 |ACANA Dog Free-Run Poultry Recipe 25LB', '064992501259', null, null, null, null, null),
    ('CACFF1B201032K11400', 'Acana', 'A104 |ACANA Dog Freshwater Fish Recipe 25LB', '064992502256', null, null, null, null, null),
    ('CACIF2B200533K01800', 'Acana', 'A205 |ACANA Indoor Entrée Cat 4LB', '064992613044', null, null, null, 8, null),
    ('CACLF1B201532K02000', 'Acana', 'A109 |ACANA Dog Light & Fit Recipe 4.5LB', '064992507459', null, null, null, 7, null),
    ('CACPF1B201432K11400', 'Acana', 'A106 |ACANA Dog Puppy Recipe 25LB', '064992506254', null, null, null, null, null),
    ('CACSF1B200633K10200', 'Acana', 'A102 |ACANA Singles Duck & Pear 22.5LB', '064992713973', null, null, null, null, null),
    ('CACSF1B200832K10200', 'Acana', 'A101 |ACANA Singles Beef & Pumpkin 22.5LB', '064992714055', null, null, null, null, null),
    ('CACSF2B201331K04500', 'Acana', 'A204 |ACANA Indoor Entrée Cat 10LB', '064992613105', null, null, null, null, null),
    ('CACWF1B202032K10200', 'Acana', 'A103 |ACANA Whole Grain RedMeat+Grain22.5lb', '064992508227', null, null, null, null, null),
    ('6201', 'GiGwi', 'PLUSH FRIENDZ CRAZY BALL 1PZ', '846295062015', null, null, null, null, null),
    ('USA843', 'Inaba', 'CHURU STEW CHICKEN/SALMON 40GR', '850030015839', '850030015846', 6, '10850030015843', 48, null),
    ('USA852', 'Inaba', 'CHURU BISQUE TUNA/SALMON 40GR', '850030015976', '850030015983', 6, '10850030015980', 48, null),
    ('USA844', 'Inaba', 'CHURU STEW CHICKEN/SCALLOP 40GR', '850030015853', '850030015860', 6, '10850030015867', 48, null),
    ('USA841', 'Inaba', 'CHURU STEW CHICKEN/TUNA 40GR', '850030015778', '850030015785', 6, '10850030015782', 48, null),
    ('USA825', 'Inaba', 'CHURU BROTH CHICKEN RECIPE 40GR', '850030015877', '850030015884', 6, '10850030015881', 48, null),
    ('USA851', 'Inaba', 'CHURU BISQUE TUNA RECIPE 40GR', '850030015952', '850030015969', 6, '10850030015966', 48, null),
    ('USA854', 'Inaba', 'CHURU BISQUE CHICKEN/BEEF 40GR', '810100850005', '810100850012', 6, '10810100850019', 48, null),
    ('USA828', 'Inaba', 'CHURU BROTH CHICKEN/SALMON 40GR', '850030015938', '850030015945', 6, '10850030015942', 48, null),
    ('USA826', 'Inaba', 'CHURU BROTH CHICKEN/TUNA 40GR', '850030015891', '850030015907', 6, '10850030015904', 48, null),
    ('USA853', 'Inaba', 'CHURU BISQUE CHICKEN 40GR', '855958006730', null, 6, '10855958006737', 48, 'El display trae el mismo código que la unidad (855958006730): el display queda sin código hasta escanearlo.'),
    ('USA842', 'Inaba', 'CHURU STEW CHICKEN 40GR', '850030015808', null, 6, '10850030015805', 48, 'El display trae el mismo código que la unidad (850030015808): el display queda sin código hasta escanearlo.'),
    ('USD621', 'Inaba', 'MEGACHURU DOG CHICKEN/CHEESE 48 GR/ 3 TUBES', null, '10850030015126', 6, '20850030015123', 48, 'El código de unidad (10850030015126) es de 14 dígitos y es el mismo del display: se usa para el display y la unidad queda sin código hasta escanearla.'),
    ('FMAcast75sPMT075005B', 'Matisse', 'MATISSE GATO ADT CASTRADO SALMON 7,5KG', '7898939952711', null, null, null, null, null),
    ('FMAadul75saPMT075003B', 'Matisse', 'MATISSE GATO ADULTO SALMON/ARROZ 7,5KG', '7898939952117', null, null, null, null, null),
    ('FMAcast2sPMT020005B', 'Matisse', 'MATISSE GATO CASTRADO SALMON 2KG', '7898939952704', null, null, null, 4, null),
    ('FMAkitt2pPMT020001B', 'Matisse', 'MATISSE GATITOS POLLO 2KG', '7898939952759', null, null, null, 4, null),
    ('FMAkitt75pPMT075001B', 'Matisse', 'MATISSE GATITOS POLLO 7,5KG', '7898939952797', null, null, null, null, null),
    ('FNDPcast75pPND075205B', 'N&D', 'ND PRIME GATO ADT CASTRADO POLLO 7,5KG', '7898604433279', null, null, null, null, null),
    ('FNDOcast75sPNO075306B', 'N&D', 'ND OCEAN GATO ADT CASTRAD SALMON 7,5KG', '7898604435082', null, null, null, null, null),
    ('FNDPkitt15pPND015201B', 'N&D', 'ND PRIME GATITOS POLLO 1,5KG', '7898604433293', null, null, null, 6, null),
    ('FNDOcast15sPNO015306B', 'N&D', 'ND OCEAN GATO ADT CASTRAD SALMON 1,5KG', '7898604435068', null, null, null, 6, null),
    ('FNDPadul75pPND075202B', 'N&D', 'ND PRIME GATO ADULTO POLLO 7,5KG', '7898604433248', null, null, null, null, null),
    ('FNDPcast15pPND015205B', 'N&D', 'ND PRIME GATO ADT CASTRADO POLLO 1,5KG', '7898604433262', null, null, null, 6, null),
    ('FNDPcast04pPND004205B', 'N&D', 'ND PRIME GATO ADT CASTRADO POLLO 0,4KG', '7898604433255', null, null, null, null, null),
    ('COROF2B100032K05400', 'Orijen', 'O401 |ORIJEN Original Cat 12LB', '064992201135', null, null, null, null, null),
    ('COROF2B100032K01800', 'Orijen', '*O400 |ORIJEN Original Cat 4LB', '064992201401', null, null, null, 8, null),
    ('CORKF2B100531K01800', 'Orijen', 'O404 |ORIJEN Kitten 4LB', '064992716646', null, null, null, 8, null),
    ('CORFF2B100432K01800', 'Orijen', '*O502 |ORIJEN Fit & Trim Cat 4LB', '064992204402', null, null, null, 8, null),
    ('CORFF2B100432K05400', 'Orijen', '*O501 |ORIJEN Fit & Trim Cat 12LB', '064992204136', null, null, null, null, null),
    ('CORSF2B100731K01800', 'Orijen', '*O405 |ORIJEN Guardian Senior Cat 4LB', '064992722562', null, null, null, 8, null),
    ('CORGF2B100731K04500', 'Orijen', 'O403 |ORIJEN Guardian Senior Cat 10LB', '064992722579', null, null, null, null, null),
    ('COROF1B100133K02000', 'Orijen', 'O303 |ORIJEN Original Dog 4.5LB', '064992103453', null, null, null, 7, null),
    ('CORPF1B100033K02000', 'Orijen', 'O307 |ORIJEN Puppy 4.5LB', '064992101459', null, null, null, 7, null),
    ('CORSF2B100132K01800', 'Orijen', 'ORI 6 FISH C4LB', '064992203405', null, null, null, 8, null),
    ('COROF1B100133K10700', 'Orijen', 'O302 |ORIJEN Original Dog 23.5LB', '064992103255', null, null, null, null, null),
    ('CORFF1B100733K10700', 'Orijen', 'O308 |ORIJEN Fit & Trim Dog 23.5LB', '064992107253', null, null, null, null, null),
    ('CORSF2B100132K05400', 'Orijen', 'O402 |ORIJEN Six Fish Cat 12LB', '064992203139', null, null, null, null, null),
    ('CORFF1B100733K02000', 'Orijen', 'O309 |ORIJEN Fit & Trim Dog 4.5LB', '064992107451', null, null, null, 7, null),
    ('CORPF1B100033K10700', 'Orijen', 'O306 |ORIJEN Puppy 23.5LB', '064992101251', null, null, null, null, null),
    ('CORPF1B100333K10700', 'Orijen', 'O304 |ORIJEN Puppy Large 23.5LB', '064992102258', null, null, null, null, null),
    ('CORSF1B100233K02000', 'Orijen', 'O301 |ORIJEN Senior Dog 4.5LB', '064992104450', null, null, null, 7, null),
    ('CORSF1B100433K02000', 'Orijen', 'O305 |ORIJEN Six Fish Dog 4.5LB', '064992106454', null, null, null, 7, null),
    ('FVEFrena2PVN020004B', 'Vetlife', 'VETLIFE FELINE RENAL 2KG', '7898604431190', null, null, null, 4, null),
    ('FVEFgast2PVN020002B', 'Vetlife', 'VETLIFE FELINE GASTROINTESTINAL 2KG', '7898604431152', null, null, null, 4, null),
    ('FVECobdi2PVN020026B', 'Vetlife', 'VETLIFE CANINE OBESITY DIABETIC 2KG', '7898604431015', null, null, null, 4, null),
    ('FVECstruv2PVN020032B', 'Vetlife', 'VETLIFE CANINE URINARY STRUVITE 2KG', '7898604431114', null, null, null, 4, null),
    ('FVEFstru2PVN020005B', 'Vetlife', 'VETLIFE FELINE URINARY STRUVITE 2KG', '7898604431220', null, null, null, 4, null),
    ('FVECstru10PVN101032B', 'Vetlife', 'VETLIFE CANINE URINARY STRUVITE 10,1KG', '7898604431107', null, null, null, null, null),
    ('FVEChepa10PVN101022B', 'Vetlife', 'VETLIFE CANINE HEPATIC 10,1KG', '7898604430001', null, null, null, null, null),
    ('FVEChepa2PVN020022B', 'Vetlife', 'VETLIFE CANINE HEPATIC 2KG', '7898604431251', null, null, null, 4, null),
    ('FVEFrena75PVN075004B', 'Vetlife', 'Vet Life Natural Feline Renal 7.5 KG', '7898604435914', null, null, null, null, null),
    ('FVECgast2PVN020018B', 'Vetlife', 'VETLIFE CANINE GASTROINTESTINAL 2KG', '7898604430933', null, null, null, 4, null),
    ('FVECgast10PVN101018B', 'Vetlife', 'VETLIFE CANINE GASTROINTESTINAL 10,1KG', '7898604430926', null, null, null, null, null),
    ('FVEFstru75PVF075005B', 'Vetlife', 'Vet Life Natural Feline Urinary Struvite 7.5 KG', '7898604431237', null, null, null, null, null),
    ('FVECobdi10PVN101026B', 'Vetlife', 'Vet Life Natural Canine Obesity Diabetic 10.1KG', '7898604431008', null, null, null, null, null)
  ) x(sku, marca, descr, cu, cd, ud, cc, uc, nota)
  loop
    begin
      if exists (select 1 from maestra_sku where upper(sku) = upper(r.sku)) then
        -- ya existe: solo se agregan los empaques escaneados que falten
        v_ya := v_ya + 1;
        for e in select * from (values ('UNIDAD', r.cu, null::int), ('DISPLAY', r.cd, r.ud), ('CAJA', r.cc, r.uc)) t(emp, cod, un)
                  where coalesce(t.cod, '') <> '' loop
          select string_agg(distinct m.sku, ', ') into v_otro from maestra_sku m where m.codigo_barras = e.cod and m.activo;
          if v_otro is null then
            perform public.wms_maestra_agregar_empaque(e.cod, e.emp, e.un, r.sku, r.descr, r.marca, 'PE', v_usr);
            v_empaques := v_empaques + 1;
          elsif upper(v_otro) <> upper(r.sku) then
            v_msgs := v_msgs || format('%s: el código %s (%s) ya es del SKU %s; no se agregó', r.sku, e.cod, lower(e.emp), v_otro);
          end if;
        end loop;
      else
        -- en la lista de faltantes de Perú como pendiente (con lo escaneado), y alta igual que en el celular
        insert into maestra_faltantes (pais, sku, marca, descripcion, stock_ns, que_falta)
        select 'PE', r.sku, r.marca, r.descr, 0, 'Archivo Data FAltante CL PE 18.12 revisado 24-12'
         where not exists (select 1 from maestra_faltantes f where f.pais = 'PE' and upper(f.sku) = upper(r.sku));
        update maestra_faltantes
           set estado = 'PENDIENTE', bodega_cod_unidad = r.cu, bodega_cod_display = r.cd, bodega_un_display = r.ud::text,
               bodega_cod_caja = r.cc, bodega_un_caja = r.uc::text, bodega_por = 'Archivo Perú 24-12',
               bodega_comentario = nullif(r.nota, '')
         where pais = 'PE' and upper(sku) = upper(r.sku);
        perform public.wms_maestra_alta_faltante(r.sku, r.cu, r.cd, r.ud, r.cc, r.uc, v_usr);
        v_altas := v_altas + 1;
      end if;
      begin
        perform public.wms_maestra_sync_peru((select m.sku from maestra_sku m where upper(m.sku) = upper(r.sku) limit 1));
      exception when others then null;   -- sin la maestra del inventario Perú: no impide el alta
      end;
      if coalesce(r.nota, '') <> '' then v_msgs := v_msgs || (r.sku || ': ' || r.nota); end if;
    exception when others then
      v_err := v_err + 1;
      v_msgs := v_msgs || (r.sku || ': NO SE CARGÓ · ' || replace(sqlerrm, 'WMS: ', ''));
    end;
  end loop;
  raise notice 'Maestra Perú (153): % productos nuevos dados de alta · % ya existían (% empaques agregados) · % con error.',
    v_altas, v_ya, v_empaques, v_err;
  for i in 1 .. coalesce(array_length(v_msgs, 1), 0) loop
    raise notice '%', v_msgs[i];
  end loop;
end $$;

-- Verificación (solo lectura): empaques de estos productos en la maestra
-- select json_agg(x order by x.sku, x.multiplo) from (
--   select sku, unidad_medida, multiplo, codigo_barras, marca from public.maestra_sku
--    where upper(sku) in ('CACBF2B200633K01800', 'CACSF1B200433K02000', 'CACSF1B200433K10200', 'CACWF2B200233K04500', 'CACWF2B200234K01800', 'CACFF1B200932K11400', 'CACFF1B201032K11400', 'CACIF2B200533K01800', 'CACLF1B201532K02000', 'CACPF1B201432K11400', 'CACSF1B200633K10200', 'CACSF1B200832K10200', 'CACSF2B201331K04500', 'CACWF1B202032K10200', '6201', 'USA843', 'USA852', 'USA844', 'USA841', 'USA825', 'USA851', 'USA854', 'USA828', 'USA826', 'USA853', 'USA842', 'USD621', 'FMACAST75SPMT075005B', 'FMAADUL75SAPMT075003B', 'FMACAST2SPMT020005B', 'FMAKITT2PPMT020001B', 'FMAKITT75PPMT075001B', 'FNDPCAST75PPND075205B', 'FNDOCAST75SPNO075306B', 'FNDPKITT15PPND015201B', 'FNDOCAST15SPNO015306B', 'FNDPADUL75PPND075202B', 'FNDPCAST15PPND015205B', 'FNDPCAST04PPND004205B', 'COROF2B100032K05400', 'COROF2B100032K01800', 'CORKF2B100531K01800', 'CORFF2B100432K01800', 'CORFF2B100432K05400', 'CORSF2B100731K01800', 'CORGF2B100731K04500', 'COROF1B100133K02000', 'CORPF1B100033K02000', 'CORSF2B100132K01800', 'COROF1B100133K10700', 'CORFF1B100733K10700', 'CORSF2B100132K05400', 'CORFF1B100733K02000', 'CORPF1B100033K10700', 'CORPF1B100333K10700', 'CORSF1B100233K02000', 'CORSF1B100433K02000', 'FVEFRENA2PVN020004B', 'FVEFGAST2PVN020002B', 'FVECOBDI2PVN020026B', 'FVECSTRUV2PVN020032B', 'FVEFSTRU2PVN020005B', 'FVECSTRU10PVN101032B', 'FVECHEPA10PVN101022B', 'FVECHEPA2PVN020022B', 'FVEFRENA75PVN075004B', 'FVECGAST2PVN020018B', 'FVECGAST10PVN101018B', 'FVEFSTRU75PVF075005B', 'FVECOBDI10PVN101026B')) x;
