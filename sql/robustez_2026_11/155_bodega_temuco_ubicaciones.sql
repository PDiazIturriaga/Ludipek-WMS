-- =====================================================================
-- LUDIPEK WMS · 155 BODEGA TEMUCO (CD Temuco) Y SUS UBICACIONES SEGÚN EL LAYOUT  (requiere 04, 15, 27, 105 y 149)
--
-- A) 'Bodega Temuco' pasa a ser una bodega del WMS (como Concepción): wms_bodega_valida la reconoce por "TEMUCO"
--    y los 5 controles de bodega (ubicaciones, stock, recepción, kardex, OV) aceptan las 5 bodegas.
-- B) LPN propios de Temuco: LPN-800001 … LPN-899999 (Santiago 1xxxxx, Concepción 5xxxxx, Perú 9xxxxx).
-- C) Reglas de picking (wms_es_ubicacion_picking): se suman los estantes de Temuco (EI, ET, EM, EF, EV, EB)
--    y la zona de picking ZP. Santiago, Concepción y Perú no usan esos códigos: para ellas nada cambia.
-- D) 202 ubicaciones de Temuco (layout "Layout_CD_Temuco"), una por celda y 1 pallet por posición de piso:
--    Piso 1  · America Litter AL-01-01 … AL-05-14 (5 filas, 68 posiciones)
--            · Gigwi GW-01-01 … GW-02-10 (20) · Inaba IN-01-01 … IN-02-16 (26)
--            · Mermas ME-01-01 … ME-04-05 (20, merma: no se pickea) · Marketing MT-01-01 · Fecha corta FC-01-01
--            · Zona de picking ZP-01-01 … ZP-02-03 (6)
--            · Estantes (columna-nivel): Inaba EI (2×4), Trixie ET (2×5), Marketing EM (2×5), Feral EF (1×4), Vetplus EV (1×4)
--    Piso 2  · Gigwi camas GC-01-01 … GC-01-14 · Estante Boehringer EB (2×5)
--    En los pisos la posición 01 es la más cercana al frente (abajo en el plano).
--    Además ZONA-DEV y ZONA-REACOND (devoluciones, script 154). ZONA-MERMA se crea sola.
-- No borra ni cambia ubicaciones que ya existan en Temuco fuera del layout: las informa al final.
-- Se puede ejecutar más de una vez. Ejecutar el archivo completo, sin seleccionar texto.
-- =====================================================================
do $do$
declare
  t text;
  v_n int;
  v_fuera text;
  v_ccp bigint;
begin
  -- ------------------------------------------------------------ A) bodegas válidas
  execute $f$
  create or replace function public.wms_bodega_valida(p text)
  returns text language plpgsql immutable as $b$
  declare
    t text := upper(translate(btrim(coalesce(p, '')), 'ÓóÉéÍíÁáÚú', 'OoEeIiAaUu'));
  begin
    if t like '%CONCEPCION%' then return 'Bodega Concepcion'; end if;
    if t like '%TEMUCO%' then return 'Bodega Temuco'; end if;
    if t like '%TRUJILLO%' then return 'Bodega Peru Trujillo'; end if;
    if t like '%CENTRICA%' then return 'Bodega Peru Centrica'; end if;
    if t like '%SANTIAGO%' or t = '' then return 'Bodega Santiago'; end if;
    raise exception 'WMS: bodega desconocida "%"', p;
  end $b$
  $f$;

  foreach t in array array[
    'bodega_inventario_ubicacion:ck_inv_bodega_valida',
    'registro_recepcion:ck_rec_bodega_valida',
    'bodega_ubicaciones:ck_ubic_bodega_valida',
    'historial_movimientos:ck_kardex_bodega_valida',
    'netsuite_ordenes_venta:ck_ov_bodega_valida']
  loop
    execute format('alter table public.%I drop constraint if exists %I', split_part(t, ':', 1), split_part(t, ':', 2));
    execute format($c$alter table public.%I add constraint %I check (bodega = any (array['Bodega Santiago', 'Bodega Concepcion', 'Bodega Peru Centrica', 'Bodega Peru Trujillo', 'Bodega Temuco']))$c$,
                   split_part(t, ':', 1), split_part(t, ':', 2));
  end loop;

  -- ------------------------------------------------------------ B) correlativo de LPN
  if to_regclass('public.wms_correlativos') is not null then
    select ultimo into v_ccp from public.wms_correlativos where clave = 'LPN|Bodega Concepcion';
    if coalesce(v_ccp, 0) >= 790000 then
      raise exception 'WMS 155: el correlativo de Concepción va en % y se acerca al rango de Temuco (800001). Revisar antes de seguir.', v_ccp;
    end if;
    insert into public.wms_correlativos (clave, ultimo, descripcion, actualizado_por) values
      ('LPN|Bodega Temuco',
       greatest(800000, coalesce(public.wms_max_lpn_rango('Bodega Temuco', 800000, 899999), 0)),
       'Último LPN impreso en Bodega Temuco (LPN-8xxxxx)', 'SCRIPT 155')
    on conflict (clave) do nothing;
  end if;

  -- ------------------------------------------------------------ C) reglas de picking
  execute $f$
  create or replace function public.wms_es_ubicacion_picking(p text)
  returns boolean language sql immutable as $b$
    select upper(btrim(coalesce(p, ''))) ~ '^[A-Z]-[0-9]{2}-01$'
        or upper(btrim(coalesce(p, ''))) in ('FARMACIA', 'ESTANTE-GIWI')
        -- Perú Céntrica (scripts 148 y 149): estante E1 (antes EA), refrigeradoras y piso P1
        or upper(btrim(coalesce(p, ''))) ~ '^E[1A]-[0-9]{2}-[0-9]{2}$'
        or upper(btrim(coalesce(p, ''))) ~ '^R-[0-9]{2}-[0-9]{2}$'
        or upper(btrim(coalesce(p, ''))) ~ '^P1-[0-9]{2}$'
        -- Temuco (script 155): estantes Inaba, Trixie, Marketing, Feral, Vetplus, Boehringer y zona de picking
        or upper(btrim(coalesce(p, ''))) ~ '^(EI|ET|EM|EF|EV|EB|ZP)-[0-9]{2}-[0-9]{2}$';
  $b$
  $f$;

  -- ------------------------------------------------------------ D) ubicaciones
  create temporary table t_ub (codigo text primary key, zona text, pasillo text, rack text, nivel text, posicion text,
                               almac text, tipo text, cap int) on commit drop;
  insert into t_ub values
    ('AL-01-01', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '01', 'PISO', 'RESERVA', '1'),
    ('AL-01-02', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '02', 'PISO', 'RESERVA', '1'),
    ('AL-01-03', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '03', 'PISO', 'RESERVA', '1'),
    ('AL-01-04', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '04', 'PISO', 'RESERVA', '1'),
    ('AL-01-05', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '05', 'PISO', 'RESERVA', '1'),
    ('AL-01-06', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '06', 'PISO', 'RESERVA', '1'),
    ('AL-01-07', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '07', 'PISO', 'RESERVA', '1'),
    ('AL-01-08', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '08', 'PISO', 'RESERVA', '1'),
    ('AL-01-09', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '09', 'PISO', 'RESERVA', '1'),
    ('AL-01-10', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '10', 'PISO', 'RESERVA', '1'),
    ('AL-01-11', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '11', 'PISO', 'RESERVA', '1'),
    ('AL-01-12', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '12', 'PISO', 'RESERVA', '1'),
    ('AL-01-13', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '13', 'PISO', 'RESERVA', '1'),
    ('AL-01-14', 'AMERICA LITTER', 'AL', 'AL-01', 'PISO', '14', 'PISO', 'RESERVA', '1'),
    ('AL-02-01', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '01', 'PISO', 'RESERVA', '1'),
    ('AL-02-02', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '02', 'PISO', 'RESERVA', '1'),
    ('AL-02-03', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '03', 'PISO', 'RESERVA', '1'),
    ('AL-02-04', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '04', 'PISO', 'RESERVA', '1'),
    ('AL-02-05', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '05', 'PISO', 'RESERVA', '1'),
    ('AL-02-06', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '06', 'PISO', 'RESERVA', '1'),
    ('AL-02-07', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '07', 'PISO', 'RESERVA', '1'),
    ('AL-02-08', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '08', 'PISO', 'RESERVA', '1'),
    ('AL-02-09', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '09', 'PISO', 'RESERVA', '1'),
    ('AL-02-10', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '10', 'PISO', 'RESERVA', '1'),
    ('AL-02-11', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '11', 'PISO', 'RESERVA', '1'),
    ('AL-02-12', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '12', 'PISO', 'RESERVA', '1'),
    ('AL-02-13', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '13', 'PISO', 'RESERVA', '1'),
    ('AL-02-14', 'AMERICA LITTER', 'AL', 'AL-02', 'PISO', '14', 'PISO', 'RESERVA', '1'),
    ('AL-03-01', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '01', 'PISO', 'RESERVA', '1'),
    ('AL-03-02', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '02', 'PISO', 'RESERVA', '1'),
    ('AL-03-03', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '03', 'PISO', 'RESERVA', '1'),
    ('AL-03-04', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '04', 'PISO', 'RESERVA', '1'),
    ('AL-03-05', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '05', 'PISO', 'RESERVA', '1'),
    ('AL-03-06', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '06', 'PISO', 'RESERVA', '1'),
    ('AL-03-07', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '07', 'PISO', 'RESERVA', '1'),
    ('AL-03-08', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '08', 'PISO', 'RESERVA', '1'),
    ('AL-03-09', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '09', 'PISO', 'RESERVA', '1'),
    ('AL-03-10', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '10', 'PISO', 'RESERVA', '1'),
    ('AL-03-11', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '11', 'PISO', 'RESERVA', '1'),
    ('AL-03-12', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '12', 'PISO', 'RESERVA', '1'),
    ('AL-03-13', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '13', 'PISO', 'RESERVA', '1'),
    ('AL-03-14', 'AMERICA LITTER', 'AL', 'AL-03', 'PISO', '14', 'PISO', 'RESERVA', '1'),
    ('AL-04-01', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '01', 'PISO', 'RESERVA', '1'),
    ('AL-04-02', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '02', 'PISO', 'RESERVA', '1'),
    ('AL-04-03', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '03', 'PISO', 'RESERVA', '1'),
    ('AL-04-04', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '04', 'PISO', 'RESERVA', '1'),
    ('AL-04-05', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '05', 'PISO', 'RESERVA', '1'),
    ('AL-04-06', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '06', 'PISO', 'RESERVA', '1'),
    ('AL-04-07', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '07', 'PISO', 'RESERVA', '1'),
    ('AL-04-08', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '08', 'PISO', 'RESERVA', '1'),
    ('AL-04-09', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '09', 'PISO', 'RESERVA', '1'),
    ('AL-04-10', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '10', 'PISO', 'RESERVA', '1'),
    ('AL-04-11', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '11', 'PISO', 'RESERVA', '1'),
    ('AL-04-12', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '12', 'PISO', 'RESERVA', '1'),
    ('AL-04-13', 'AMERICA LITTER', 'AL', 'AL-04', 'PISO', '13', 'PISO', 'RESERVA', '1'),
    ('AL-05-01', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '01', 'PISO', 'RESERVA', '1'),
    ('AL-05-02', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '02', 'PISO', 'RESERVA', '1'),
    ('AL-05-03', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '03', 'PISO', 'RESERVA', '1'),
    ('AL-05-04', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '04', 'PISO', 'RESERVA', '1'),
    ('AL-05-05', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '05', 'PISO', 'RESERVA', '1'),
    ('AL-05-06', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '06', 'PISO', 'RESERVA', '1'),
    ('AL-05-07', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '07', 'PISO', 'RESERVA', '1'),
    ('AL-05-08', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '08', 'PISO', 'RESERVA', '1'),
    ('AL-05-09', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '09', 'PISO', 'RESERVA', '1'),
    ('AL-05-10', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '10', 'PISO', 'RESERVA', '1'),
    ('AL-05-11', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '11', 'PISO', 'RESERVA', '1'),
    ('AL-05-12', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '12', 'PISO', 'RESERVA', '1'),
    ('AL-05-13', 'AMERICA LITTER', 'AL', 'AL-05', 'PISO', '13', 'PISO', 'RESERVA', '1'),
    ('GW-01-01', 'PISO GIGWI', 'GW', 'GW-01', 'PISO', '01', 'PISO', 'RESERVA', '1'),
    ('GW-01-02', 'PISO GIGWI', 'GW', 'GW-01', 'PISO', '02', 'PISO', 'RESERVA', '1'),
    ('GW-01-03', 'PISO GIGWI', 'GW', 'GW-01', 'PISO', '03', 'PISO', 'RESERVA', '1'),
    ('GW-01-04', 'PISO GIGWI', 'GW', 'GW-01', 'PISO', '04', 'PISO', 'RESERVA', '1'),
    ('GW-01-05', 'PISO GIGWI', 'GW', 'GW-01', 'PISO', '05', 'PISO', 'RESERVA', '1'),
    ('GW-01-06', 'PISO GIGWI', 'GW', 'GW-01', 'PISO', '06', 'PISO', 'RESERVA', '1'),
    ('GW-01-07', 'PISO GIGWI', 'GW', 'GW-01', 'PISO', '07', 'PISO', 'RESERVA', '1'),
    ('GW-01-08', 'PISO GIGWI', 'GW', 'GW-01', 'PISO', '08', 'PISO', 'RESERVA', '1'),
    ('GW-01-09', 'PISO GIGWI', 'GW', 'GW-01', 'PISO', '09', 'PISO', 'RESERVA', '1'),
    ('GW-01-10', 'PISO GIGWI', 'GW', 'GW-01', 'PISO', '10', 'PISO', 'RESERVA', '1'),
    ('GW-02-01', 'PISO GIGWI', 'GW', 'GW-02', 'PISO', '01', 'PISO', 'RESERVA', '1'),
    ('GW-02-02', 'PISO GIGWI', 'GW', 'GW-02', 'PISO', '02', 'PISO', 'RESERVA', '1'),
    ('GW-02-03', 'PISO GIGWI', 'GW', 'GW-02', 'PISO', '03', 'PISO', 'RESERVA', '1'),
    ('GW-02-04', 'PISO GIGWI', 'GW', 'GW-02', 'PISO', '04', 'PISO', 'RESERVA', '1'),
    ('GW-02-05', 'PISO GIGWI', 'GW', 'GW-02', 'PISO', '05', 'PISO', 'RESERVA', '1'),
    ('GW-02-06', 'PISO GIGWI', 'GW', 'GW-02', 'PISO', '06', 'PISO', 'RESERVA', '1'),
    ('GW-02-07', 'PISO GIGWI', 'GW', 'GW-02', 'PISO', '07', 'PISO', 'RESERVA', '1'),
    ('GW-02-08', 'PISO GIGWI', 'GW', 'GW-02', 'PISO', '08', 'PISO', 'RESERVA', '1'),
    ('GW-02-09', 'PISO GIGWI', 'GW', 'GW-02', 'PISO', '09', 'PISO', 'RESERVA', '1'),
    ('GW-02-10', 'PISO GIGWI', 'GW', 'GW-02', 'PISO', '10', 'PISO', 'RESERVA', '1'),
    ('IN-01-01', 'PISO INABA', 'IN', 'IN-01', 'PISO', '01', 'PISO', 'RESERVA', '1'),
    ('IN-01-02', 'PISO INABA', 'IN', 'IN-01', 'PISO', '02', 'PISO', 'RESERVA', '1'),
    ('IN-01-03', 'PISO INABA', 'IN', 'IN-01', 'PISO', '03', 'PISO', 'RESERVA', '1'),
    ('IN-01-04', 'PISO INABA', 'IN', 'IN-01', 'PISO', '04', 'PISO', 'RESERVA', '1'),
    ('IN-01-05', 'PISO INABA', 'IN', 'IN-01', 'PISO', '05', 'PISO', 'RESERVA', '1'),
    ('IN-01-06', 'PISO INABA', 'IN', 'IN-01', 'PISO', '06', 'PISO', 'RESERVA', '1'),
    ('IN-01-07', 'PISO INABA', 'IN', 'IN-01', 'PISO', '07', 'PISO', 'RESERVA', '1'),
    ('IN-01-08', 'PISO INABA', 'IN', 'IN-01', 'PISO', '08', 'PISO', 'RESERVA', '1'),
    ('IN-01-09', 'PISO INABA', 'IN', 'IN-01', 'PISO', '09', 'PISO', 'RESERVA', '1'),
    ('IN-01-10', 'PISO INABA', 'IN', 'IN-01', 'PISO', '10', 'PISO', 'RESERVA', '1'),
    ('IN-02-01', 'PISO INABA', 'IN', 'IN-02', 'PISO', '01', 'PISO', 'RESERVA', '1'),
    ('IN-02-02', 'PISO INABA', 'IN', 'IN-02', 'PISO', '02', 'PISO', 'RESERVA', '1'),
    ('IN-02-03', 'PISO INABA', 'IN', 'IN-02', 'PISO', '03', 'PISO', 'RESERVA', '1'),
    ('IN-02-04', 'PISO INABA', 'IN', 'IN-02', 'PISO', '04', 'PISO', 'RESERVA', '1'),
    ('IN-02-05', 'PISO INABA', 'IN', 'IN-02', 'PISO', '05', 'PISO', 'RESERVA', '1'),
    ('IN-02-06', 'PISO INABA', 'IN', 'IN-02', 'PISO', '06', 'PISO', 'RESERVA', '1'),
    ('IN-02-07', 'PISO INABA', 'IN', 'IN-02', 'PISO', '07', 'PISO', 'RESERVA', '1'),
    ('IN-02-08', 'PISO INABA', 'IN', 'IN-02', 'PISO', '08', 'PISO', 'RESERVA', '1'),
    ('IN-02-09', 'PISO INABA', 'IN', 'IN-02', 'PISO', '09', 'PISO', 'RESERVA', '1'),
    ('IN-02-10', 'PISO INABA', 'IN', 'IN-02', 'PISO', '10', 'PISO', 'RESERVA', '1'),
    ('IN-02-11', 'PISO INABA', 'IN', 'IN-02', 'PISO', '11', 'PISO', 'RESERVA', '1'),
    ('IN-02-12', 'PISO INABA', 'IN', 'IN-02', 'PISO', '12', 'PISO', 'RESERVA', '1'),
    ('IN-02-13', 'PISO INABA', 'IN', 'IN-02', 'PISO', '13', 'PISO', 'RESERVA', '1'),
    ('IN-02-14', 'PISO INABA', 'IN', 'IN-02', 'PISO', '14', 'PISO', 'RESERVA', '1'),
    ('IN-02-15', 'PISO INABA', 'IN', 'IN-02', 'PISO', '15', 'PISO', 'RESERVA', '1'),
    ('IN-02-16', 'PISO INABA', 'IN', 'IN-02', 'PISO', '16', 'PISO', 'RESERVA', '1'),
    ('ME-01-01', 'MERMAS', 'ME', 'ME-01', 'PISO', '01', 'PISO', 'MERMA', '1'),
    ('ME-01-02', 'MERMAS', 'ME', 'ME-01', 'PISO', '02', 'PISO', 'MERMA', '1'),
    ('ME-01-03', 'MERMAS', 'ME', 'ME-01', 'PISO', '03', 'PISO', 'MERMA', '1'),
    ('ME-01-04', 'MERMAS', 'ME', 'ME-01', 'PISO', '04', 'PISO', 'MERMA', '1'),
    ('ME-01-05', 'MERMAS', 'ME', 'ME-01', 'PISO', '05', 'PISO', 'MERMA', '1'),
    ('ME-02-01', 'MERMAS', 'ME', 'ME-02', 'PISO', '01', 'PISO', 'MERMA', '1'),
    ('ME-02-02', 'MERMAS', 'ME', 'ME-02', 'PISO', '02', 'PISO', 'MERMA', '1'),
    ('ME-02-03', 'MERMAS', 'ME', 'ME-02', 'PISO', '03', 'PISO', 'MERMA', '1'),
    ('ME-02-04', 'MERMAS', 'ME', 'ME-02', 'PISO', '04', 'PISO', 'MERMA', '1'),
    ('ME-02-05', 'MERMAS', 'ME', 'ME-02', 'PISO', '05', 'PISO', 'MERMA', '1'),
    ('ME-03-01', 'MERMAS', 'ME', 'ME-03', 'PISO', '01', 'PISO', 'MERMA', '1'),
    ('ME-03-02', 'MERMAS', 'ME', 'ME-03', 'PISO', '02', 'PISO', 'MERMA', '1'),
    ('ME-03-03', 'MERMAS', 'ME', 'ME-03', 'PISO', '03', 'PISO', 'MERMA', '1'),
    ('ME-03-04', 'MERMAS', 'ME', 'ME-03', 'PISO', '04', 'PISO', 'MERMA', '1'),
    ('ME-03-05', 'MERMAS', 'ME', 'ME-03', 'PISO', '05', 'PISO', 'MERMA', '1'),
    ('ME-04-01', 'MERMAS', 'ME', 'ME-04', 'PISO', '01', 'PISO', 'MERMA', '1'),
    ('ME-04-02', 'MERMAS', 'ME', 'ME-04', 'PISO', '02', 'PISO', 'MERMA', '1'),
    ('ME-04-03', 'MERMAS', 'ME', 'ME-04', 'PISO', '03', 'PISO', 'MERMA', '1'),
    ('ME-04-04', 'MERMAS', 'ME', 'ME-04', 'PISO', '04', 'PISO', 'MERMA', '1'),
    ('ME-04-05', 'MERMAS', 'ME', 'ME-04', 'PISO', '05', 'PISO', 'MERMA', '1'),
    ('MT-01-01', 'MARKETING', 'MT', 'MT-01', 'PISO', '01', 'PISO', 'RESERVA', '1'),
    ('FC-01-01', 'FECHA CORTA', 'FC', 'FC-01', 'PISO', '01', 'PISO', 'RESERVA', '1'),
    ('ZP-01-01', 'ZONA PICKING', 'ZP', 'ZP-01', 'PISO', '01', 'PISO', 'PICKING', null),
    ('ZP-01-02', 'ZONA PICKING', 'ZP', 'ZP-01', 'PISO', '02', 'PISO', 'PICKING', null),
    ('ZP-01-03', 'ZONA PICKING', 'ZP', 'ZP-01', 'PISO', '03', 'PISO', 'PICKING', null),
    ('ZP-02-01', 'ZONA PICKING', 'ZP', 'ZP-02', 'PISO', '01', 'PISO', 'PICKING', null),
    ('ZP-02-02', 'ZONA PICKING', 'ZP', 'ZP-02', 'PISO', '02', 'PISO', 'PICKING', null),
    ('ZP-02-03', 'ZONA PICKING', 'ZP', 'ZP-02', 'PISO', '03', 'PISO', 'PICKING', null),
    ('GC-01-01', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '01', 'PISO', 'RESERVA', '1'),
    ('GC-01-02', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '02', 'PISO', 'RESERVA', '1'),
    ('GC-01-03', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '03', 'PISO', 'RESERVA', '1'),
    ('GC-01-04', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '04', 'PISO', 'RESERVA', '1'),
    ('GC-01-05', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '05', 'PISO', 'RESERVA', '1'),
    ('GC-01-06', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '06', 'PISO', 'RESERVA', '1'),
    ('GC-01-07', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '07', 'PISO', 'RESERVA', '1'),
    ('GC-01-08', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '08', 'PISO', 'RESERVA', '1'),
    ('GC-01-09', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '09', 'PISO', 'RESERVA', '1'),
    ('GC-01-10', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '10', 'PISO', 'RESERVA', '1'),
    ('GC-01-11', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '11', 'PISO', 'RESERVA', '1'),
    ('GC-01-12', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '12', 'PISO', 'RESERVA', '1'),
    ('GC-01-13', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '13', 'PISO', 'RESERVA', '1'),
    ('GC-01-14', 'GIGWI CAMAS', 'GC', 'GC-01', 'PISO', '14', 'PISO', 'RESERVA', '1'),
    ('EI-01-01', 'ESTANTE INABA', 'EI', 'EI-01', '01', '01', 'ESTANTERIA', 'PICKING', null),
    ('EI-01-02', 'ESTANTE INABA', 'EI', 'EI-01', '02', '01', 'ESTANTERIA', 'PICKING', null),
    ('EI-01-03', 'ESTANTE INABA', 'EI', 'EI-01', '03', '01', 'ESTANTERIA', 'PICKING', null),
    ('EI-01-04', 'ESTANTE INABA', 'EI', 'EI-01', '04', '01', 'ESTANTERIA', 'PICKING', null),
    ('EI-02-01', 'ESTANTE INABA', 'EI', 'EI-02', '01', '02', 'ESTANTERIA', 'PICKING', null),
    ('EI-02-02', 'ESTANTE INABA', 'EI', 'EI-02', '02', '02', 'ESTANTERIA', 'PICKING', null),
    ('EI-02-03', 'ESTANTE INABA', 'EI', 'EI-02', '03', '02', 'ESTANTERIA', 'PICKING', null),
    ('EI-02-04', 'ESTANTE INABA', 'EI', 'EI-02', '04', '02', 'ESTANTERIA', 'PICKING', null),
    ('ET-01-01', 'ESTANTE TRIXIE', 'ET', 'ET-01', '01', '01', 'ESTANTERIA', 'PICKING', null),
    ('ET-01-02', 'ESTANTE TRIXIE', 'ET', 'ET-01', '02', '01', 'ESTANTERIA', 'PICKING', null),
    ('ET-01-03', 'ESTANTE TRIXIE', 'ET', 'ET-01', '03', '01', 'ESTANTERIA', 'PICKING', null),
    ('ET-01-04', 'ESTANTE TRIXIE', 'ET', 'ET-01', '04', '01', 'ESTANTERIA', 'PICKING', null),
    ('ET-01-05', 'ESTANTE TRIXIE', 'ET', 'ET-01', '05', '01', 'ESTANTERIA', 'PICKING', null),
    ('ET-02-01', 'ESTANTE TRIXIE', 'ET', 'ET-02', '01', '02', 'ESTANTERIA', 'PICKING', null),
    ('ET-02-02', 'ESTANTE TRIXIE', 'ET', 'ET-02', '02', '02', 'ESTANTERIA', 'PICKING', null),
    ('ET-02-03', 'ESTANTE TRIXIE', 'ET', 'ET-02', '03', '02', 'ESTANTERIA', 'PICKING', null),
    ('ET-02-04', 'ESTANTE TRIXIE', 'ET', 'ET-02', '04', '02', 'ESTANTERIA', 'PICKING', null),
    ('ET-02-05', 'ESTANTE TRIXIE', 'ET', 'ET-02', '05', '02', 'ESTANTERIA', 'PICKING', null),
    ('EM-01-01', 'EST. MARKETING', 'EM', 'EM-01', '01', '01', 'ESTANTERIA', 'PICKING', null),
    ('EM-01-02', 'EST. MARKETING', 'EM', 'EM-01', '02', '01', 'ESTANTERIA', 'PICKING', null),
    ('EM-01-03', 'EST. MARKETING', 'EM', 'EM-01', '03', '01', 'ESTANTERIA', 'PICKING', null),
    ('EM-01-04', 'EST. MARKETING', 'EM', 'EM-01', '04', '01', 'ESTANTERIA', 'PICKING', null),
    ('EM-01-05', 'EST. MARKETING', 'EM', 'EM-01', '05', '01', 'ESTANTERIA', 'PICKING', null),
    ('EM-02-01', 'EST. MARKETING', 'EM', 'EM-02', '01', '02', 'ESTANTERIA', 'PICKING', null),
    ('EM-02-02', 'EST. MARKETING', 'EM', 'EM-02', '02', '02', 'ESTANTERIA', 'PICKING', null),
    ('EM-02-03', 'EST. MARKETING', 'EM', 'EM-02', '03', '02', 'ESTANTERIA', 'PICKING', null),
    ('EM-02-04', 'EST. MARKETING', 'EM', 'EM-02', '04', '02', 'ESTANTERIA', 'PICKING', null),
    ('EM-02-05', 'EST. MARKETING', 'EM', 'EM-02', '05', '02', 'ESTANTERIA', 'PICKING', null),
    ('EF-01-01', 'ESTANTE FERAL', 'EF', 'EF-01', '01', '01', 'ESTANTERIA', 'PICKING', null),
    ('EF-01-02', 'ESTANTE FERAL', 'EF', 'EF-01', '02', '01', 'ESTANTERIA', 'PICKING', null),
    ('EF-01-03', 'ESTANTE FERAL', 'EF', 'EF-01', '03', '01', 'ESTANTERIA', 'PICKING', null),
    ('EF-01-04', 'ESTANTE FERAL', 'EF', 'EF-01', '04', '01', 'ESTANTERIA', 'PICKING', null),
    ('EV-01-01', 'EST. VETPLUS', 'EV', 'EV-01', '01', '01', 'ESTANTERIA', 'PICKING', null),
    ('EV-01-02', 'EST. VETPLUS', 'EV', 'EV-01', '02', '01', 'ESTANTERIA', 'PICKING', null),
    ('EV-01-03', 'EST. VETPLUS', 'EV', 'EV-01', '03', '01', 'ESTANTERIA', 'PICKING', null),
    ('EV-01-04', 'EST. VETPLUS', 'EV', 'EV-01', '04', '01', 'ESTANTERIA', 'PICKING', null),
    ('EB-01-01', 'EST. BOEHRINGER', 'EB', 'EB-01', '01', '01', 'ESTANTERIA', 'PICKING', null),
    ('EB-01-02', 'EST. BOEHRINGER', 'EB', 'EB-01', '02', '01', 'ESTANTERIA', 'PICKING', null),
    ('EB-01-03', 'EST. BOEHRINGER', 'EB', 'EB-01', '03', '01', 'ESTANTERIA', 'PICKING', null),
    ('EB-01-04', 'EST. BOEHRINGER', 'EB', 'EB-01', '04', '01', 'ESTANTERIA', 'PICKING', null),
    ('EB-01-05', 'EST. BOEHRINGER', 'EB', 'EB-01', '05', '01', 'ESTANTERIA', 'PICKING', null),
    ('EB-02-01', 'EST. BOEHRINGER', 'EB', 'EB-02', '01', '02', 'ESTANTERIA', 'PICKING', null),
    ('EB-02-02', 'EST. BOEHRINGER', 'EB', 'EB-02', '02', '02', 'ESTANTERIA', 'PICKING', null),
    ('EB-02-03', 'EST. BOEHRINGER', 'EB', 'EB-02', '03', '02', 'ESTANTERIA', 'PICKING', null),
    ('EB-02-04', 'EST. BOEHRINGER', 'EB', 'EB-02', '04', '02', 'ESTANTERIA', 'PICKING', null),
    ('EB-02-05', 'EST. BOEHRINGER', 'EB', 'EB-02', '05', '02', 'ESTANTERIA', 'PICKING', null),
    ('ZONA-DEV', 'DEVOLUCION', 'ZONA', 'ZONA', null, null, 'ZONA_ESPECIAL', 'ZONA_ESPECIAL', null),
    ('ZONA-REACOND', 'REACOND', 'ZONA', 'ZONA', null, null, 'ZONA_ESPECIAL', 'ZONA_ESPECIAL', null);

  insert into public.bodega_ubicaciones (codigo_ubicacion, zona, pasillo, rack, nivel, posicion, tipo_almacenamiento,
                                         tipo_ubicacion, estado, estado_ubicacion, bodega, capacidad_pallets)
  select codigo, zona, pasillo, rack, nivel, posicion, almac, tipo, 'Habilitada', 'DISPONIBLE', 'Bodega Temuco', cap from t_ub
  on conflict (bodega, codigo_ubicacion) do update
    set zona = excluded.zona, pasillo = excluded.pasillo, rack = excluded.rack, nivel = excluded.nivel,
        posicion = excluded.posicion, tipo_almacenamiento = excluded.tipo_almacenamiento,
        tipo_ubicacion = excluded.tipo_ubicacion, capacidad_pallets = excluded.capacidad_pallets;
  get diagnostics v_n = row_count;

  select string_agg(u.codigo_ubicacion, ', ' order by u.codigo_ubicacion) into v_fuera
    from public.bodega_ubicaciones u
   where u.bodega = 'Bodega Temuco' and upper(u.codigo_ubicacion) not in (select codigo from t_ub)
     and upper(u.codigo_ubicacion) not like 'ZONA-%';

  raise notice '155 OK · bodega: % · ubicaciones de Temuco creadas o actualizadas: % · picking EI-01-01: % · GW-01-01: %',
    public.wms_bodega_valida('CD Temuco'), v_n, public.wms_es_ubicacion_picking('EI-01-01'), public.wms_es_ubicacion_picking('GW-01-01');
  raise notice 'Ubicaciones de Temuco fuera del layout (quedan como están): %', coalesce(v_fuera, 'ninguna');
end $do$;

-- Verificación (opcional):
-- select json_agg(x) from (select pasillo, count(*) n, min(codigo_ubicacion) desde, max(codigo_ubicacion) hasta
--   from public.bodega_ubicaciones where bodega = 'Bodega Temuco' group by pasillo order by pasillo) x;
-- FIN 155
