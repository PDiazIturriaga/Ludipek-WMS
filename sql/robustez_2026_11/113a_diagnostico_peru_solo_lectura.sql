-- LUDIPEK WMS · 113a DIAGNÓSTICO PERÚ (SOLO LECTURA: no cambia nada)
select 'script 105 aplicado' as control,
       (select count(*) from pg_proc where proname = 'wms_maestra_importar_peru')::text as valor
union all select 'ck ubicaciones acepta Perú',
       (select count(*) from pg_constraint where conname = 'ck_ubic_bodega_valida'
          and pg_get_constraintdef(oid) like '%Peru Centrica%')::text
union all select 'correlativos LPN',
       coalesce((select string_agg(clave || '=' || ultimo, ' · ' order by clave) from wms_correlativos where clave like 'LPN|%'), '—')
union all select 'ubicaciones ' || bodega, count(*)::text from bodega_ubicaciones group by bodega
union all select 'stock (filas) ' || bodega, count(*)::text from bodega_inventario_ubicacion group by bodega
union all select 'recepciones ' || bodega, count(*)::text from registro_recepcion group by bodega
union all select 'usuarios ' || coalesce(bodega, '(sin bodega)'), count(*)::text from wms_usuarios
          where upper(coalesce(bodega, '')) like '%PERU%' group by bodega
order by 1;
