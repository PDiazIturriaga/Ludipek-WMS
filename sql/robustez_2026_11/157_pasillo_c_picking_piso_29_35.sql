-- =====================================================================
-- LUDIPEK WMS · 157 PASILLO C: PICKING DE PISO DE LA 29 A LA 35  (requiere 04 y 15)
-- Bodega Santiago. Después de la columna 28 del pasillo C no hay rack hacia arriba: solo picking en el piso.
-- 1) Crea C-29-01 … C-35-01 como ubicaciones de picking de piso (copia zona y pasillo de C-28-01).
--    Al terminar en -01 el WMS ya las trata como picking (mover a picking, salida de picking, FEFO).
-- 2) Borra los niveles 02 en adelante de las columnas 29 a 35 (C-29-02, C-30-03, …) si existen y están vacíos.
--    Si alguno tiene stock, no cambia nada y avisa cuál es (hay que moverlo antes).
-- La columna 28 y las anteriores no se tocan. Se puede ejecutar más de una vez. Ejecutar el archivo completo.
-- =====================================================================
do $do$
declare
  v_bod constant text := 'Bodega Santiago';
  ref record;
  v_con_stock text;
  v_nuevas int := 0;
  v_borradas int := 0;
  v_deshab int := 0;
  v_mas text;
  r record;
begin
  -- Niveles altos de las columnas 29-35 con stock: no se borran, hay que moverlos antes
  select string_agg(distinct i.codigo_ubicacion, ', ' order by i.codigo_ubicacion) into v_con_stock
    from public.bodega_inventario_ubicacion i
   where i.bodega = v_bod and coalesce(i.cantidad_unidades, 0) > 0
     and upper(i.codigo_ubicacion) ~ '^C-(29|3[0-5])-[0-9]{2}$'
     and substr(upper(i.codigo_ubicacion), 6, 2) <> '01';
  if v_con_stock is not null then
    raise exception 'WMS 157: estas ubicaciones en altura tienen stock: %. Muévalo a otra ubicación y vuelva a ejecutar. No se cambió nada.', v_con_stock;
  end if;

  select * into ref from public.bodega_ubicaciones where bodega = v_bod and upper(codigo_ubicacion) = 'C-28-01';

  -- 1) Picking de piso C-29-01 … C-35-01
  insert into public.bodega_ubicaciones (codigo_ubicacion, zona, pasillo, rack, nivel, posicion, tipo_almacenamiento,
                                         tipo_ubicacion, estado, estado_ubicacion, bodega)
  select format('C-%s-01', lpad(c::text, 2, '0')),
         coalesce(ref.zona, 'RACK C'), coalesce(ref.pasillo, 'C'), coalesce(ref.rack, 'C'),
         '01', lpad(c::text, 2, '0'), 'PISO', 'PICKING', 'Habilitada', 'DISPONIBLE', v_bod
    from generate_series(29, 35) c
  on conflict (bodega, codigo_ubicacion) do update
    set nivel = '01', tipo_almacenamiento = 'PISO', tipo_ubicacion = 'PICKING',
        estado = 'Habilitada', estado_ubicacion = 'DISPONIBLE';
  get diagnostics v_nuevas = row_count;

  -- 2) Sin rack hacia arriba: niveles 02+ de las columnas 29-35
  for r in select u.id, u.codigo_ubicacion from public.bodega_ubicaciones u
            where u.bodega = v_bod and upper(u.codigo_ubicacion) ~ '^C-(29|3[0-5])-[0-9]{2}$'
              and substr(upper(u.codigo_ubicacion), 6, 2) <> '01' loop
    begin
      delete from public.bodega_inventario_ubicacion
       where bodega = v_bod and upper(codigo_ubicacion) = upper(r.codigo_ubicacion) and coalesce(cantidad_unidades, 0) <= 0;
      delete from public.bodega_ubicaciones where id = r.id;
      v_borradas := v_borradas + 1;
    exception when others then
      update public.bodega_ubicaciones set estado = 'Deshabilitada', estado_ubicacion = 'BLOQUEADA' where id = r.id;
      v_deshab := v_deshab + 1;
    end;
  end loop;

  -- Columnas más allá de la 35 (no se tocan, solo se informan)
  select string_agg(codigo_ubicacion, ', ' order by codigo_ubicacion) into v_mas
    from public.bodega_ubicaciones
   where bodega = v_bod and upper(codigo_ubicacion) ~ '^C-(3[6-9]|[4-9][0-9])-[0-9]{2}$';

  raise notice '157 OK · picking de piso C-29-01 a C-35-01: % creadas o ajustadas (zona %) · niveles altos 29-35 borrados: % · deshabilitados: %',
    v_nuevas, coalesce(ref.zona, 'RACK C'), v_borradas, v_deshab;
  raise notice 'Pasillo C después de la 35 (no se tocó): %', coalesce(v_mas, 'nada');
end $do$;

-- Verificación (opcional):
-- select json_agg(x) from (select codigo_ubicacion, nivel, tipo_almacenamiento, tipo_ubicacion, estado
--   from public.bodega_ubicaciones where bodega = 'Bodega Santiago' and codigo_ubicacion ~ '^C-(2[7-9]|3[0-9])-'
--   order by 1) x;
-- FIN 157
