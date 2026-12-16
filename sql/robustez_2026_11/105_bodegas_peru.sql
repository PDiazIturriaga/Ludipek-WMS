-- =====================================================================
-- LUDIPEK WMS · 105 PERÚ COMO BODEGAS DEL WMS: CÉNTRICA Y TRUJILLO  (requiere 04 y 80)
--
-- Perú opera dentro del mismo WMS que Santiago y Concepción, con DOS bodegas, igual que en NetSuite:
--   · 'Bodega Peru Centrica'  ←→ NetSuite "Céntrica 1"
--   · 'Bodega Peru Trujillo'  ←→ NetSuite "Bodega Trujillo Norte 1"
-- A) wms_bodega_valida reconoce las dos bodegas de Perú (por "CENTRICA" o "TRUJILLO" en el nombre).
-- B) Los 5 controles de bodega (ubicaciones, stock, recepción, kardex, OV) aceptan las 4 bodegas.
-- C) Maestra: agrega SOLO los SKU de Perú que no existen en la maestra de Chile (desde peru.maestra, script 80):
--    fila UNIDAD y, si tiene caja, CAJA_MASTER. Los SKU de Chile no se tocan.
-- Todo lo de Chile sigue igual. Se puede ejecutar más de una vez.
-- Ejecutar completo, como un solo bloque, en una pestaña nueva del SQL Editor.
-- =====================================================================
do $do$
declare
  t text;
  r jsonb;
begin
  -- ------------------------------------------------------------ A) bodegas válidas
  execute $f$
  create or replace function public.wms_bodega_valida(p text)
  returns text language plpgsql immutable as $b$
  declare
    t text := upper(translate(btrim(coalesce(p, '')), 'ÓóÉéÍíÁáÚú', 'OoEeIiAaUu'));
  begin
    if t like '%CONCEPCION%' then return 'Bodega Concepcion'; end if;
    if t like '%TRUJILLO%' then return 'Bodega Peru Trujillo'; end if;
    if t like '%CENTRICA%' then return 'Bodega Peru Centrica'; end if;
    if t like '%SANTIAGO%' or t = '' then return 'Bodega Santiago'; end if;
    raise exception 'WMS: bodega desconocida "%"', p;
  end $b$
  $f$;

  -- ------------------------------------------------------------ B) controles de bodega
  foreach t in array array[
    'bodega_inventario_ubicacion:ck_inv_bodega_valida',
    'registro_recepcion:ck_rec_bodega_valida',
    'bodega_ubicaciones:ck_ubic_bodega_valida',
    'historial_movimientos:ck_kardex_bodega_valida',
    'netsuite_ordenes_venta:ck_ov_bodega_valida']
  loop
    execute format('alter table public.%I drop constraint if exists %I', split_part(t, ':', 1), split_part(t, ':', 2));
    execute format($c$alter table public.%I add constraint %I check (bodega = any (array['Bodega Santiago', 'Bodega Concepcion', 'Bodega Peru Centrica', 'Bodega Peru Trujillo']))$c$,
                   split_part(t, ':', 1), split_part(t, ':', 2));
  end loop;

  -- ------------------------------------------------------------ C) maestra con los SKU de Perú
  execute $f$
  create or replace function public.wms_maestra_importar_peru()
  returns jsonb language plpgsql security definer set search_path = public as $b$
  declare
    v_skus int := 0;
    v_filas int := 0;
  begin
    if to_regclass('peru.maestra') is null then
      return jsonb_build_object('skus_nuevos', 0, 'filas', 0, 'aviso', 'no existe la maestra de Perú (script 80)');
    end if;
    with nuevos as (
      select upper(btrim(p.sku)) sku, coalesce(nullif(btrim(p.descripcion), ''), upper(btrim(p.sku))) descripcion,
             nullif(btrim(p.marca), '') marca,
             coalesce(nullif(btrim(p.codigo_barras), ''), upper(btrim(p.sku))) codigo_barras,
             greatest(coalesce(p.unidades_por_caja, 1), 1) caja
        from peru.maestra p
       where p.activo is not false and nullif(btrim(p.sku), '') is not null
         and not exists (select 1 from maestra_sku m where upper(m.sku) = upper(btrim(p.sku)))
    ), ins as (
      insert into maestra_sku (sku, codigo_barras, descripcion, multiplo, unidad_medida, marca, activo)
      select sku, codigo_barras, descripcion, 1, 'UNIDAD', marca, true from nuevos
      union all
      select sku, codigo_barras, descripcion, caja, 'CAJA_MASTER', marca, true from nuevos where caja > 1
      on conflict do nothing
      returning sku
    )
    select count(distinct sku), count(*) into v_skus, v_filas from ins;
    return jsonb_build_object('skus_nuevos', v_skus, 'filas', v_filas);
  end $b$
  $f$;
  execute 'revoke execute on function public.wms_maestra_importar_peru() from public, anon, authenticated';
  execute 'grant execute on function public.wms_maestra_importar_peru() to service_role';

  r := public.wms_maestra_importar_peru();
  raise notice '105 OK · bodegas: % / % · maestra Perú: %',
    public.wms_bodega_valida('Céntrica 1'), public.wms_bodega_valida('Bodega Trujillo Norte 1'), r;
end $do$;
-- FIN 105
