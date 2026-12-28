-- =====================================================================
-- LUDIPEK WMS · 156 ARENA POR SECTORES, SIN COLUMNAS  (requiere 04, 15, 20 y 63)
-- Para contar más fácil, Arena Marketing (MK) y Arena Bodega E (BE) dejan de tener una ubicación por columna:
-- queda UNA ubicación por sector (4 en total), con la capacidad de todas sus columnas juntas.
--     MK-01-01  Arena Marketing · Sector 1   (antes MK-01-01 … MK-01-05)  5 × 16 = 80 pallets
--     MK-02-01  Arena Marketing · Sector 2   (antes MK-02-06 … MK-02-11)  6 × 16 = 96 pallets
--     BE-01-01  Arena Bodega E  · Sector 1   (antes BE-01-01 … BE-01-10) 10 × 20 = 200 pallets
--     BE-02-01  Arena Bodega E  · Sector 2   (antes BE-02-11 … BE-02-20) 10 × 20 = 200 pallets
-- 1) Crea o ajusta esas 4 ubicaciones (MK-01-01 y BE-01-01 ya existen: se conserva su etiqueta).
-- 2) Traspasa el stock de todas las demás ubicaciones MK y BE a su sector, LPN por LPN, con kardex
--    REORDEN_ARENA (156). Las posiciones antiguas que quedaban bloqueadas también se traspasan
--    (MK fila 01-05 → sector 1, fila 06-11 → sector 2; BE posición 01-10 → sector 1, 11-20 → sector 2).
-- 3) Borra las ubicaciones MK/BE que quedan vacías (si algo las referencia, quedan Deshabilitadas).
-- Mermas arena (ME) no se tocan. Solo Bodega Santiago.
-- Inventario general abierto en Santiago: si ya tiene conteos registrados, no se ejecuta. Si todavía no se ha contado
-- nada, se ejecuta y avisa que hay que volver a sacar la «Foto WMS» del inventario (para que tome los 4 sectores).
-- Todo o nada (un solo bloque). Se puede ejecutar más de una vez. Ejecutar el archivo completo.
-- =====================================================================
do $do$
declare
  v_bod constant text := 'Bodega Santiago';
  r record;
  v_mov int := 0;
  v_un bigint := 0;
  v_borradas int := 0;
  v_deshab int := 0;
  v_antes text;
  v_despues text;
  v_doble text;
  v_mk2_listo boolean;
  v_be2_listo boolean;
  v_inv record;
begin
  perform public.wms_contexto('SCRIPT 156', 'arena_por_sectores');

  if to_regclass('public.wms_invgen_eventos') is not null then
    select e.id, e.codigo, e.estado, e.foto_wms_en,
           (select count(*) from public.wms_invgen_tareas t where t.evento_id = e.id and t.contado_en is not null) contados
      into v_inv
      from public.wms_invgen_eventos e
     where e.bodega = v_bod and e.estado in ('PREPARACION', 'CONTEO')
     order by e.id desc limit 1;
    if v_inv.id is not null and v_inv.contados > 0 then
      raise exception 'WMS 156: el inventario general % ya tiene % conteo(s) registrados. Reordene la arena al terminar ese inventario. No se cambió nada.',
        v_inv.codigo, v_inv.contados;
    end if;
  end if;

  -- Stock en arena antes (para comparar al final)
  select string_agg(z || ': ' || n || ' LPN / ' || u || ' UN', ' · ' order by z) into v_antes
    from (select left(upper(codigo_ubicacion), 2) z, count(distinct nullif(lpn, '')) n, sum(cantidad_unidades) u
            from public.bodega_inventario_ubicacion
           where bodega = v_bod and upper(codigo_ubicacion) ~ '^(MK|BE)-[0-9]{2}-[0-9]{2}$' and cantidad_unidades > 0
           group by 1) x;

  -- ¿Ya se ejecutó el 156? (entonces MK-02-01 / BE-02-01 ya son el sector 2; si no, lo que tengan es stock antiguo de la zona 1)
  select exists (select 1 from public.bodega_ubicaciones where bodega = v_bod and codigo_ubicacion = 'MK-02-01'
                  and rack = 'SECTOR 2' and capacidad_pallets = 96) into v_mk2_listo;
  select exists (select 1 from public.bodega_ubicaciones where bodega = v_bod and codigo_ubicacion = 'BE-02-01'
                  and rack = 'SECTOR 2' and capacidad_pallets = 200) into v_be2_listo;

  -- 1) Las 4 ubicaciones por sector
  insert into public.bodega_ubicaciones (codigo_ubicacion, zona, pasillo, rack, nivel, posicion, tipo_almacenamiento,
                                         tipo_ubicacion, estado, estado_ubicacion, bodega, capacidad_pallets)
  values ('MK-01-01', 'ARENA-MK', 'MK-01', 'SECTOR 1', 'PISO', '01', 'PISO', 'ARENA', 'Habilitada', 'DISPONIBLE', v_bod, 80),
         ('MK-02-01', 'ARENA-MK', 'MK-02', 'SECTOR 2', 'PISO', '01', 'PISO', 'ARENA', 'Habilitada', 'DISPONIBLE', v_bod, 96),
         ('BE-01-01', 'ARENA-BE', 'BE-01', 'SECTOR 1', 'PISO', '01', 'PISO', 'ARENA', 'Habilitada', 'DISPONIBLE', v_bod, 200),
         ('BE-02-01', 'ARENA-BE', 'BE-02', 'SECTOR 2', 'PISO', '01', 'PISO', 'ARENA', 'Habilitada', 'DISPONIBLE', v_bod, 200)
  on conflict (bodega, codigo_ubicacion) do update
    set zona = excluded.zona, pasillo = excluded.pasillo, rack = excluded.rack, nivel = excluded.nivel,
        posicion = excluded.posicion, tipo_almacenamiento = excluded.tipo_almacenamiento,
        tipo_ubicacion = excluded.tipo_ubicacion, capacidad_pallets = excluded.capacidad_pallets,
        estado = 'Habilitada', estado_ubicacion = 'DISPONIBLE';

  -- 2) Traspaso del stock de las demás ubicaciones MK / BE a su sector
  create temporary table t_mov on commit drop as
  select i.id, i.codigo_ubicacion origen, i.sku, i.lote, i.lpn, i.fecha_vencimiento_cl, i.cajas, i.cantidad_unidades,
         case
           when upper(i.codigo_ubicacion) = 'MK-02-01' and v_mk2_listo then 'MK-02-01'
           when upper(i.codigo_ubicacion) = 'BE-02-01' and v_be2_listo then 'BE-02-01'
           when m.z = 'MK' and m.a = 1 then 'MK-01-01'
           when m.z = 'MK' and m.a = 2 and m.b between 6 and 11 then 'MK-02-01'     -- columnas del sector 2 (script 20)
           when m.z = 'MK' and m.a <= 5 then 'MK-01-01'                             -- filas antiguas 01-05 = zona 1
           when m.z = 'MK' then 'MK-02-01'                                          -- filas antiguas 06-11 = zonas 2 y 3
           when m.z = 'BE' and m.b <= 10 then 'BE-01-01'                            -- posiciones 01-10 = sector 1
           else 'BE-02-01'
         end destino
    from public.bodega_inventario_ubicacion i
    cross join lateral (select left(upper(i.codigo_ubicacion), 2) z,
                               substr(upper(i.codigo_ubicacion), 4, 2)::int a,
                               substr(upper(i.codigo_ubicacion), 7, 2)::int b) m
   where i.bodega = v_bod and upper(i.codigo_ubicacion) ~ '^(MK|BE)-[0-9]{2}-[0-9]{2}$';
  delete from t_mov where upper(origen) = destino;

  for r in select * from t_mov order by id loop
    delete from public.bodega_inventario_ubicacion where id = r.id;
    if coalesce(r.cantidad_unidades, 0) > 0 then
      perform public.wms_sumar_en_ubicacion(v_bod, r.destino, r.sku, r.lote, r.lpn, r.fecha_vencimiento_cl,
                                            coalesce(r.cajas, 0), r.cantidad_unidades);
      perform public.wms_kardex(v_bod, 'REORDEN_ARENA (156)', r.lpn, r.sku, r.lote, upper(r.origen), r.destino,
                                coalesce(r.cajas, 0), r.cantidad_unidades);
      v_mov := v_mov + 1;
      v_un := v_un + r.cantidad_unidades;
    end if;
  end loop;

  -- 3) Ubicaciones MK / BE que ya no se usan: borrar (o deshabilitar si algo las referencia)
  for r in select u.id, u.codigo_ubicacion from public.bodega_ubicaciones u
            where u.bodega = v_bod and upper(u.codigo_ubicacion) ~ '^(MK|BE)-[0-9]{2}-[0-9]{2}$'
              and upper(u.codigo_ubicacion) not in ('MK-01-01', 'MK-02-01', 'BE-01-01', 'BE-02-01') loop
    if exists (select 1 from public.bodega_inventario_ubicacion i
                where i.bodega = v_bod and upper(i.codigo_ubicacion) = upper(r.codigo_ubicacion)) then
      raise exception 'WMS 156: % todavía tiene stock después del traspaso. No se cambió nada.', r.codigo_ubicacion;
    end if;
    begin
      delete from public.bodega_ubicaciones where id = r.id;
      v_borradas := v_borradas + 1;
    exception when others then
      update public.bodega_ubicaciones set estado = 'Deshabilitada', estado_ubicacion = 'BLOQUEADA'
       where id = r.id;
      v_deshab := v_deshab + 1;
    end;
  end loop;

  -- Control: el total de la arena no cambia, y la capacidad de cada sector alcanza
  select string_agg(z || ': ' || n || ' LPN / ' || u || ' UN', ' · ' order by z) into v_despues
    from (select left(upper(codigo_ubicacion), 2) z, count(distinct nullif(lpn, '')) n, sum(cantidad_unidades) u
            from public.bodega_inventario_ubicacion
           where bodega = v_bod and upper(codigo_ubicacion) ~ '^(MK|BE)-[0-9]{2}-[0-9]{2}$' and cantidad_unidades > 0
           group by 1) x;
  if coalesce(v_antes, '') <> coalesce(v_despues, '') then
    raise exception 'WMS 156: el total de la arena cambió (antes %, después %). No se cambió nada.', v_antes, v_despues;
  end if;

  select string_agg(x.codigo_ubicacion || ' ' || x.n || ' de ' || x.capacidad_pallets, ', ') into v_doble
    from (select u.codigo_ubicacion, u.capacidad_pallets, count(distinct coalesce(nullif(i.lpn, ''), i.id::text)) n
            from public.bodega_ubicaciones u
            join public.bodega_inventario_ubicacion i on i.bodega = u.bodega and i.codigo_ubicacion = u.codigo_ubicacion
                                                      and i.cantidad_unidades > 0
           where u.bodega = v_bod and u.codigo_ubicacion in ('MK-01-01', 'MK-02-01', 'BE-01-01', 'BE-02-01')
           group by 1, 2 having count(distinct coalesce(nullif(i.lpn, ''), i.id::text)) > u.capacidad_pallets) x;

  raise notice '156 OK · % filas de stock traspasadas (% UN) · % ubicaciones antiguas borradas · % deshabilitadas',
    v_mov, v_un, v_borradas, v_deshab;
  raise notice 'Arena (igual antes y después): %', coalesce(v_despues, 'sin stock');
  raise notice 'Sectores sobre su capacidad (revisar con conteo): %', coalesce(v_doble, 'ninguno');
  if v_inv.id is not null and v_inv.foto_wms_en is not null then
    raise notice 'IMPORTANTE: el inventario % ya tenía la Foto WMS. Vuelva a sacarla en PC › Inventario general › Preparación (Fotografiar WMS) antes de contar.', v_inv.codigo;
  elsif v_inv.id is not null then
    raise notice 'Inventario % abierto sin Foto WMS: al sacarla ya tomará los 4 sectores de arena.', v_inv.codigo;
  end if;
end $do$;

-- Verificación (opcional):
-- select json_agg(x) from (select u.codigo_ubicacion, u.rack, u.capacidad_pallets,
--        (select count(distinct i.lpn) from public.bodega_inventario_ubicacion i where i.bodega = u.bodega
--          and i.codigo_ubicacion = u.codigo_ubicacion and i.cantidad_unidades > 0) pallets
--   from public.bodega_ubicaciones u where u.bodega = 'Bodega Santiago' and u.codigo_ubicacion ~ '^(MK|BE)-'
--   order by 1) x;
-- FIN 156
