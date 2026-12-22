-- =====================================================================
-- LUDIPEK WMS · 140 CONCEPCIÓN: CERRAR LOS PALLETS DE PRUEBA QUE QUEDARON EN EL ANDÉN (22-12-2026)
--
-- En Bodega Concepción hay pallets recibidos en las pruebas que nadie almacenó, y el portal muestra
-- "Pallets en andén hace más de 24 h". Este script cierra esas recepciones como CERRADO_SIN_UBICAR
-- (el mismo estado que usa "Dar de baja pallet" en el andén): dejan de aparecer como pendientes.
-- Solo toca recepciones de Bodega Concepción con más de 24 h, sin stock en racks y nunca almacenadas
-- (las mismas que cuenta la alerta). No borra nada, no toca stock, kardex, OC ni Santiago.
-- Cada una queda marcada en observaciones ("Prueba CCP cerrada sin ubicar 22-12-2026") para poder revertirla.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  v_n    int;
  v_lpns text;
begin
  v_lpns := (select string_agg(distinct r.lpn, ', ')
               from public.registro_recepcion r
              where r.bodega = 'Bodega Concepcion'
                and coalesce(r.estado_pallet, '') not in ('ALMACENADO', 'CERRADO_SIN_UBICAR')
                and r.fecha_recepcion < now() - interval '24 hours'
                and not exists (select 1 from public.bodega_inventario_ubicacion i where i.bodega = r.bodega and i.lpn = r.lpn)
                and not exists (select 1 from public.historial_movimientos h where h.bodega = r.bodega and h.lpn = r.lpn
                                  and h.tipo_movimiento in ('ALMACENAMIENTO', 'ENVIO_MERMA')));

  update public.registro_recepcion r
     set estado_pallet = 'CERRADO_SIN_UBICAR',
         observaciones = btrim(coalesce(r.observaciones, '') || ' Prueba CCP cerrada sin ubicar ' || to_char(now(), 'DD-MM-YYYY'))
   where r.bodega = 'Bodega Concepcion'
     and coalesce(r.estado_pallet, '') not in ('ALMACENADO', 'CERRADO_SIN_UBICAR')
     and r.fecha_recepcion < now() - interval '24 hours'
     and not exists (select 1 from public.bodega_inventario_ubicacion i where i.bodega = r.bodega and i.lpn = r.lpn)
     and not exists (select 1 from public.historial_movimientos h where h.bodega = r.bodega and h.lpn = r.lpn
                       and h.tipo_movimiento in ('ALMACENAMIENTO', 'ENVIO_MERMA'));
  get diagnostics v_n = row_count;
  raise notice 'Concepción: % fila(s) de recepción cerradas sin ubicar. LPN: %', v_n, coalesce(v_lpns, 'ninguno');
end $$;

-- Verificación (solo lectura, en otra pestaña): deben salir los LPN cerrados y la alerta ya no debe mostrar Concepción
-- select json_agg(x) from (select lpn, sku, unidades_totales, fecha_recepcion, estado_pallet, observaciones
--   from registro_recepcion where bodega = 'Bodega Concepcion' and observaciones like '%Prueba CCP cerrada sin ubicar%') x;
--
-- Para revertir (solo si se necesitara), devolverlos al andén:
-- update registro_recepcion set estado_pallet = null,
--        observaciones = btrim(replace(observaciones, 'Prueba CCP cerrada sin ubicar 22-12-2026', ''))
--  where bodega = 'Bodega Concepcion' and observaciones like '%Prueba CCP cerrada sin ubicar 22-12-2026%';
-- FIN 140
