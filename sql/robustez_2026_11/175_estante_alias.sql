-- =====================================================================
-- LUDIPEK WMS · 175 «ESTANTE» = ESTANTE-GIWI   (requiere 149)  · v2
-- ---------------------------------------------------------------------
-- La etiqueta nueva de la estantería dice solo ESTANTE (y su QR también). Para no cambiar el código interno
-- (ESTANTE-GIWI está en el stock, el picking fijo, el kardex y varias funciones), el WMS entiende ESTANTE,
-- ESTANTERIA o ESTANTERÍA como ESTANTE-GIWI al escanear o escribir.
-- Cambia solo wms_normalizar_ubicacion: mismo resultado de antes + esa equivalencia.
-- Ya existía una ubicación ESTANTE en Santiago (creada el 30-12 desde «Ubicación que no está en la lista» del inventario
-- de prueba INV-2026-13): se elimina si sigue sin stock ni picking fijo. En el inventario en curso su conteo
-- (CNT-008785, 1 línea) queda ANULADO y la ubicación sale de la lista: no entra al análisis ni a los ajustes.
-- La línea contada no se borra (queda como registro). La estantería se cuenta en ESTANTE-GIWI (CNT-008614).
-- Se detiene si encuentra stock o picking fijo en ESTANTE, o una ubicación ESTANTE en otra bodega.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

do $$
declare v_stock int; v_pick int; v_cont int; v_tareas int := 0; v_borradas int := 0;
begin
  select count(*) into v_stock from public.bodega_inventario_ubicacion
   where upper(btrim(codigo_ubicacion)) in ('ESTANTE', 'ESTANTERIA', 'ESTANTERÍA');
  select count(*) into v_pick from public.wms_ubicacion_picking_sku
   where upper(btrim(ubicacion)) in ('ESTANTE', 'ESTANTERIA', 'ESTANTERÍA');
  if v_stock > 0 or v_pick > 0 then
    raise exception '175: la ubicación ESTANTE tiene % fila(s) de stock y % SKU con picking fijo: no se elimina', v_stock, v_pick;
  end if;
  if exists (select 1 from public.bodega_ubicaciones
              where upper(btrim(codigo_ubicacion)) in ('ESTANTE', 'ESTANTERIA', 'ESTANTERÍA') and bodega <> 'Bodega Santiago') then
    raise exception '175: otra bodega tiene una ubicación ESTANTE o ESTANTERIA: revise antes de crear la equivalencia';
  end if;
  -- inventario general en curso: el conteo de ESTANTE queda anulado (sus líneas se conservan) y sale de la lista
  select count(*) into v_cont from public.wms_invgen_conteos c join public.wms_invgen_eventos e on e.id = c.evento_id
   where e.estado in ('PREPARACION', 'CONTEO') and upper(btrim(c.ubicacion)) in ('ESTANTE', 'ESTANTERIA', 'ESTANTERÍA');
  update public.wms_invgen_tareas t set estado = 'ANULADA'
    from public.wms_invgen_eventos e
   where e.id = t.evento_id and e.estado in ('PREPARACION', 'CONTEO') and t.estado <> 'ANULADA'
     and upper(btrim(t.ubicacion)) in ('ESTANTE', 'ESTANTERIA', 'ESTANTERÍA');
  get diagnostics v_tareas = row_count;
  delete from public.wms_invgen_ubicaciones u using public.wms_invgen_eventos e
   where e.id = u.evento_id and e.estado in ('PREPARACION', 'CONTEO')
     and upper(btrim(u.ubicacion)) in ('ESTANTE', 'ESTANTERIA', 'ESTANTERÍA');
  delete from public.bodega_ubicaciones
   where bodega = 'Bodega Santiago' and upper(btrim(codigo_ubicacion)) in ('ESTANTE', 'ESTANTERIA', 'ESTANTERÍA');
  get diagnostics v_borradas = row_count;
  raise notice '175: ubicaciones ESTANTE eliminadas: %, conteos del inventario anulados: % (líneas conservadas: %)',
    v_borradas, v_tareas, v_cont;
end $$;

create or replace function public.wms_normalizar_ubicacion(p text)
returns text language sql immutable as $$
  with b as (
    select regexp_replace(
             regexp_replace(
               regexp_replace(upper(btrim(coalesce(p, ''))), '^RACK\s*', ''),
               '\s+', '-', 'g'),
             '-+', '-', 'g') s
  )
  select case
           when s ~ '^[A-Z]-?[0-9]{2}-?[0-9]{2}$'
             then substr(replace(s, '-', ''), 1, 1) || '-' || substr(replace(s, '-', ''), 2, 2) || '-' || substr(replace(s, '-', ''), 4, 2)
           when s ~ '^(MK|ME|BE)-?[0-9]{2}-?[0-9]{2}$'
             then substr(replace(s, '-', ''), 1, 2) || '-' || substr(replace(s, '-', ''), 3, 2) || '-' || substr(replace(s, '-', ''), 5, 2)
           -- Estante E1 de Perú Céntrica (script 149)
           when s ~ '^E1-?[0-9]{2}-?[0-9]{2}$'
             then 'E1-' || substr(replace(s, '-', ''), 3, 2) || '-' || substr(replace(s, '-', ''), 5, 2)
           -- Estantería de Santiago (script 175): la etiqueta dice ESTANTE
           when s in ('ESTANTE', 'ESTANTERIA', 'ESTANTERÍA', 'ESTANTE-GIWI', 'ESTANTEGIWI')
             then 'ESTANTE-GIWI'
           else s
         end
  from b;
$$;

notify pgrst, 'reload schema';
commit;

select json_build_object(
  'ubicacion_ESTANTE_quedan', (select count(*) from public.bodega_ubicaciones where upper(btrim(codigo_ubicacion)) = 'ESTANTE'),
  'conteos_ESTANTE', (select json_agg(json_build_object('conteo', 'CNT-' || lpad(t.id::text, 6, '0'), 'ubicacion', t.ubicacion,
                        'estado', t.estado) order by t.id)
                        from public.wms_invgen_tareas t join public.wms_invgen_eventos e on e.id = t.evento_id
                       where e.estado in ('PREPARACION', 'CONTEO') and upper(btrim(t.ubicacion)) in ('ESTANTE', 'ESTANTE-GIWI')),
  'ESTANTE', public.wms_normalizar_ubicacion('estante'),
  'Estantería', public.wms_normalizar_ubicacion('Estantería'),
  'ESTANTE GIWI', public.wms_normalizar_ubicacion('ESTANTE GIWI'),
  'A0102', public.wms_normalizar_ubicacion('A0102'),
  'MK0101', public.wms_normalizar_ubicacion('MK0101'),
  'E10102', public.wms_normalizar_ubicacion('E10102')
) as resultado_175;
-- FIN 175
