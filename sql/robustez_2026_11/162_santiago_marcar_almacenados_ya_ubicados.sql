-- =====================================================================
-- LUDIPEK WMS · 162 SANTIAGO: MARCAR COMO ALMACENADOS LOS PALLETS QUE YA ESTÁN UBICADOS (30-12-2026)
--
-- El chequeo 161b mostró 120 pallets de Santiago que figuran "en andén" en la recepción, pero que ya están
-- en una ubicación del WMS (rack o arena BE-01-01). La mayoría es de la carga inicial del 03-11 y de noviembre.
-- Como siguen como "en andén", se cuentan dos veces (andén + ubicación) en la consulta de stock, el cíclico,
-- el portal ("pallets en andén") y la alerta.
--
-- Este script SOLO cambia el estado de esas recepciones a ALMACENADO y anota la ubicación donde ya están.
-- No toca stock, ubicaciones, kardex, OC ni otras bodegas. Los 143 que de verdad están solo en el andén NO se tocan.
-- Cada fila queda marcada en observaciones ("162: ya ubicado en …") para poder revertirla.
-- Se detiene sin cambiar nada si encuentra más de 130 pallets (esperado: 120).
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
do $$
declare
  v_pallets int;
  v_filas   int;
begin
  create temp table t162 on commit drop as
  select r.id, upper(btrim(r.lpn)) lpn,
         (select string_agg(distinct upper(btrim(i.codigo_ubicacion)), ', ')
            from public.bodega_inventario_ubicacion i
           where i.bodega = r.bodega and upper(btrim(i.lpn)) = upper(btrim(r.lpn))) ubic
    from public.registro_recepcion r
   where r.bodega = 'Bodega Santiago'
     and coalesce(r.estado_pallet, '') not in ('ALMACENADO', 'CERRADO_SIN_UBICAR')
     and coalesce(r.unidades_totales, 0) > 0
     and coalesce(r.lpn, '') <> ''
     and exists (select 1 from public.bodega_inventario_ubicacion i
                  where i.bodega = r.bodega and upper(btrim(i.lpn)) = upper(btrim(r.lpn)));

  select count(distinct lpn), count(*) into v_pallets, v_filas from t162;
  if v_pallets > 130 then
    raise exception 'WMS 162: esperaba unos 120 pallets ya ubicados y hay %. No se cambió nada: avísame.', v_pallets;
  end if;

  update public.registro_recepcion r
     set estado_pallet = 'ALMACENADO',
         observaciones = left(btrim(coalesce(r.observaciones, '') || ' 162: ya ubicado en ' || t.ubic), 500)
    from t162 t
   where r.id = t.id;

  raise notice 'WMS 162: % pallet(s) de Santiago (% fila(s) de recepción) marcados ALMACENADO.', v_pallets, v_filas;
end $$;

-- Verificación (solo lectura): "quedan_ya_ubicados" debe ser 0 y "solo_en_anden" debe seguir en 143.
select json_build_object(
  'marcados_162', (select count(distinct lpn) from public.registro_recepcion
                    where bodega = 'Bodega Santiago' and observaciones like '%162: ya ubicado en%'),
  'quedan_ya_ubicados', (select count(distinct r.lpn) from public.registro_recepcion r
                          where r.bodega = 'Bodega Santiago'
                            and coalesce(r.estado_pallet, '') not in ('ALMACENADO', 'CERRADO_SIN_UBICAR')
                            and coalesce(r.unidades_totales, 0) > 0
                            and exists (select 1 from public.bodega_inventario_ubicacion i
                                         where i.bodega = r.bodega and upper(btrim(i.lpn)) = upper(btrim(r.lpn)))),
  'solo_en_anden', (select count(distinct upper(btrim(r.lpn))) from public.registro_recepcion r
                     where r.bodega = 'Bodega Santiago'
                       and coalesce(r.estado_pallet, '') not in ('ALMACENADO', 'CERRADO_SIN_UBICAR')
                       and coalesce(r.unidades_totales, 0) > 0 and coalesce(r.lpn, '') <> '')
) as resultado_162;

-- Para revertir (solo si se necesitara):
-- update public.registro_recepcion
--    set estado_pallet = 'RECEPCIONADO',
--        observaciones = nullif(btrim(regexp_replace(observaciones, '\s*162: ya ubicado en .*$', '')), '')
--  where bodega = 'Bodega Santiago' and observaciones like '%162: ya ubicado en%';
-- FIN 162
