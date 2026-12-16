-- =====================================================================
-- LUDIPEK WMS · 114 INVENTARIO GENERAL: PALLETS DEL ANDÉN A ZONA-ANDEN (antes de la foto)
--
-- Primer inventario con el sistema: hay pallets recibidos que nunca se almacenaron en el WMS ("en andén").
-- Así como están NO entran en la foto del inventario. Este script los almacena todos en una ubicación
-- especial ZONA-ANDEN (con su movimiento ALMACENAMIENTO en el kardex, igual que desde el celular).
-- Con eso entran en la foto. En el conteo, lo que esté de verdad en otra ubicación aparece allí como
-- hallazgo y el ajuste del inventario lo deja en su ubicación real; lo que no exista queda como faltante.
--
-- Cuándo correrlo: el día del inventario, después de procesar lo pendiente y ANTES de "Fotografiar WMS".
-- Bodega: la que dice v_bodega (Bodega Santiago). No borra nada. Se puede ejecutar más de una vez:
-- la segunda vez no encuentra pallets en andén y no hace nada.
-- Si un LPN no se puede almacenar, se salta (los demás siguen) y queda en el aviso del final.
-- Correr completo en una pestaña nueva del SQL editor, sin seleccionar texto.
-- =====================================================================
do $$
declare
  v_bodega text := 'Bodega Santiago';
  v_total int;
  n_ok int := 0;
  n_err int := 0;
  v_errores text := '';
  l record;
begin
  v_bodega := public.wms_bodega_valida(v_bodega);
  v_total := (select count(*) from public.wms_lpns_en_anden(v_bodega));
  if v_total > 1500 then
    raise exception 'WMS: % pallets en andén, más de los 1.500 esperados. No se cambió nada.', v_total;
  end if;

  -- Ubicación especial ZONA-ANDEN (como ZONA-MERMA): se crea si no existe
  insert into public.bodega_ubicaciones (codigo_ubicacion, zona, bodega, tipo_ubicacion, estado)
  values ('ZONA-ANDEN', 'ANDEN', v_bodega, 'ZONA_ESPECIAL', 'Habilitada')
  on conflict (bodega, codigo_ubicacion) do nothing;

  for l in select lpn from public.wms_lpns_en_anden(v_bodega) order by lpn loop
    begin
      perform public.wms_almacenar_lpn(v_bodega, l.lpn, 'ZONA-ANDEN', 'INVENTARIO-114');
      n_ok := n_ok + 1;
    exception when others then
      n_err := n_err + 1;
      if n_err <= 20 then
        v_errores := v_errores || chr(10) || l.lpn || ': ' || sqlerrm;
      end if;
    end;
  end loop;

  raise notice 'Pallets en andén: % · almacenados en ZONA-ANDEN: % · no se pudieron: % %', v_total, n_ok, n_err,
    case when n_err > 0 then chr(10) || 'Primeros errores:' || v_errores else '' end;
end $$;

-- ---------------------------------------------------------------- verificación (solo lectura)
select 'Pallets que siguen en andén' as control, count(*)::text as valor
  from public.wms_lpns_en_anden('Bodega Santiago')
union all
select 'Pallets en ZONA-ANDEN', count(distinct lpn)::text
  from public.bodega_inventario_ubicacion
 where bodega = 'Bodega Santiago' and codigo_ubicacion = 'ZONA-ANDEN' and cantidad_unidades > 0
union all
select 'Unidades en ZONA-ANDEN', coalesce(sum(cantidad_unidades), 0)::text
  from public.bodega_inventario_ubicacion
 where bodega = 'Bodega Santiago' and codigo_ubicacion = 'ZONA-ANDEN';
-- FIN 114
