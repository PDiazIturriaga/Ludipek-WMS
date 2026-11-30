-- =====================================================================
-- LUDIPEK WMS · 73 OCUPACIÓN: % DE USO EN EL PISO DE REBALSE  (requiere 72a)
-- Cada marca anotada en una zona de piso (PIA0..PIA E, CD2, MKT, PASILLO) lleva su % de uso, igual que los racks.
-- Pallets del piso = suma de pallets × % (ej. 10 pallets al 50% = 5 pallets ocupados), redondeado.
-- Líneas anteriores sin % cuentan al 100%. Se puede ejecutar más de una vez.
-- =====================================================================
begin;

-- Piso: reemplaza las líneas de la zona. p_lineas = [{"familia":"Inaba","pallets":12,"pct":0.5}, ...]
create or replace function public.wms_ocupacion_registrar_piso(p_medicion_id bigint, p_zona text, p_lineas jsonb,
                                                               p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_zona text := upper(btrim(coalesce(p_zona, '')));
  v_usr text := nullif(upper(btrim(coalesce(p_usuario, ''))), '');
  v_tot int := 0;
  v_pal int; v_pct numeric; v_fam text;
  r jsonb;
begin
  if not exists (select 1 from wms_ocupacion_mediciones where id = p_medicion_id and estado = 'ABIERTA') then
    raise exception 'WMS: la medición % no está abierta', p_medicion_id;
  end if;
  delete from wms_ocupacion_detalle where medicion_id = p_medicion_id and tipo = 'PISO' and ubicacion = v_zona;
  for r in select * from jsonb_array_elements(coalesce(p_lineas, '[]'::jsonb)) loop
    v_pal := coalesce((r->>'pallets')::int, 0);
    if v_pal > 0 then
      v_pct := round(least(greatest(coalesce((r->>'pct')::numeric, 1), 0.01), 1), 2);
      v_fam := coalesce(public.wms_ocupacion_marca(r->>'familia'), 'Otro');
      insert into wms_ocupacion_detalle (medicion_id, tipo, ubicacion, familia, pallets, pct, usuario)
      values (p_medicion_id, 'PISO', v_zona, v_fam, v_pal, v_pct, v_usr)
      on conflict (medicion_id, tipo, ubicacion, familia) do update   -- misma marca dos veces: % ponderado
        set pct = round((wms_ocupacion_detalle.pallets * coalesce(wms_ocupacion_detalle.pct, 1) + excluded.pallets * excluded.pct)
                        / (wms_ocupacion_detalle.pallets + excluded.pallets), 2),
            pallets = wms_ocupacion_detalle.pallets + excluded.pallets;
      v_tot := v_tot + v_pal;
    end if;
  end loop;
  if v_tot = 0 then   -- zona revisada y vacía: queda registrada con 0
    insert into wms_ocupacion_detalle (medicion_id, tipo, ubicacion, familia, pallets, usuario)
    values (p_medicion_id, 'PISO', v_zona, '', 0, v_usr);
  end if;
  return jsonb_build_object('zona', v_zona, 'pallets', v_tot);
end $$;

-- Lista: las líneas de piso traen su %
create or replace function public.wms_ocupacion_lista(p_medicion_id bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  with m as (select * from wms_ocupacion_mediciones where id = p_medicion_id),
  racks as (
    select upper(u.codigo_ubicacion) ubic
      from bodega_ubicaciones u, m
     where u.bodega = m.bodega and public.wms_ocupacion_es_rack(u.codigo_ubicacion)
       and coalesce(u.estado, '') not ilike 'bloque%' and coalesce(u.estado_ubicacion, '') not ilike 'bloque%'
  ),
  marca_wms as (
    select upper(i.codigo_ubicacion) ubic,
           (array_agg(public.wms_ocupacion_marca(ms.marca) order by i.cantidad_unidades desc))[1] marca
      from bodega_inventario_ubicacion i
      join m on m.bodega = i.bodega
      left join maestra_sku ms on upper(ms.sku) = upper(i.sku)
     where i.cantidad_unidades > 0
     group by 1
  )
  select jsonb_build_object(
    'racks', coalesce((select jsonb_agg(jsonb_build_object(
                 'ubicacion', r.ubic, 'pasillo', split_part(r.ubic, '-', 1),
                 'pct', d.pct, 'familia', nullif(d.familia, ''), 'usuario', d.usuario,
                 'marca_wms', w.marca, 'con_stock', w.ubic is not null)
               order by r.ubic)
             from racks r
             left join wms_ocupacion_detalle d on d.medicion_id = p_medicion_id and d.tipo = 'RACK' and d.ubicacion = r.ubic
             left join marca_wms w on w.ubic = r.ubic), '[]'::jsonb),
    'zonas', coalesce((select jsonb_agg(jsonb_build_object(
                 'zona', z.codigo, 'nombre', z.nombre, 'tipo', z.tipo, 'capacidad', z.capacidad,
                 'lineas', coalesce((select jsonb_agg(jsonb_build_object('familia', d.familia, 'pallets', d.pallets,
                                                                         'pct', coalesce(d.pct, 1)) order by d.familia)
                                       from wms_ocupacion_detalle d
                                      where d.medicion_id = p_medicion_id and d.tipo = 'PISO' and d.ubicacion = z.codigo
                                        and coalesce(d.pallets, 0) > 0), '[]'::jsonb),
                 'revisada', exists (select 1 from wms_ocupacion_detalle d
                                      where d.medicion_id = p_medicion_id and d.tipo = 'PISO' and d.ubicacion = z.codigo))
               order by z.orden, z.codigo)
             from wms_ocupacion_zonas z, m where z.bodega = m.bodega and z.activo), '[]'::jsonb));
$$;

-- Resumen: pallets de piso = pallets × % (redondeado)
create or replace function public.wms_ocupacion_resumen(p_medicion_id bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  with m as (select * from wms_ocupacion_mediciones where id = p_medicion_id),
  piso as (
    select d.familia, z.tipo, coalesce(d.pallets, 0) * coalesce(d.pct, 1) eq
      from wms_ocupacion_detalle d
      join m on true
      join wms_ocupacion_zonas z on z.bodega = m.bodega and z.codigo = d.ubicacion
     where d.medicion_id = p_medicion_id and d.tipo = 'PISO'
  ),
  vivo as (
    select
      (select count(*) from bodega_ubicaciones u, m where u.bodega = m.bodega and public.wms_ocupacion_es_rack(u.codigo_ubicacion)
          and coalesce(u.estado, '') not ilike 'bloque%' and coalesce(u.estado_ubicacion, '') not ilike 'bloque%')::int total_racks,
      (select count(*) from wms_ocupacion_detalle d where d.medicion_id = p_medicion_id and d.tipo = 'RACK' and d.pct > 0)::int pallets_racks,
      (select coalesce(sum(z.capacidad), 0) from wms_ocupacion_zonas z, m where z.bodega = m.bodega and z.activo and z.tipo = 'PISO')::int total_piso,
      (select round(coalesce(sum(eq), 0)) from piso where tipo = 'PISO')::int pallets_piso,
      (select round(coalesce(sum(eq), 0)) from piso where tipo = 'PASILLO')::int pallets_pasillo,
      (select coalesce(jsonb_object_agg(fam, jsonb_build_object('rack', rk, 'piso', ps)), '{}'::jsonb) from (
          select f.fam, sum(f.rk)::int rk, round(sum(f.ps))::int ps from (
            select d.familia fam, 1 rk, 0::numeric ps
              from wms_ocupacion_detalle d where d.medicion_id = p_medicion_id and d.tipo = 'RACK' and d.pct > 0 and d.familia <> ''
            union all
            select p.familia, 0, p.eq from piso p where p.tipo = 'PISO' and p.familia <> ''
          ) f group by f.fam) x) marcas,
      (select count(*) from wms_ocupacion_detalle d where d.medicion_id = p_medicion_id and d.tipo = 'RACK')::int racks_revisados
  ),
  base as (
    select m.*, case when m.estado = 'ABIERTA' then v.total_racks else coalesce(m.total_racks, v.total_racks) end tr,
           case when m.estado = 'ABIERTA' then v.pallets_racks else coalesce(m.pallets_racks, 0) end pr,
           case when m.estado = 'ABIERTA' then v.total_piso else coalesce(m.total_piso, v.total_piso) end tp,
           case when m.estado = 'ABIERTA' then v.pallets_piso else coalesce(m.pallets_piso, 0) end pp,
           case when m.estado = 'ABIERTA' then v.pallets_pasillo else coalesce(m.pallets_pasillo, 0) end pa,
           case when m.estado = 'ABIERTA' then v.marcas else m.marcas end mk,
           v.racks_revisados rr, v.total_racks tr_vivo
      from m, vivo v
  )
  select jsonb_build_object(
    'id', id, 'bodega', bodega, 'fecha', fecha, 'anio', anio, 'semana', semana, 'mes', mes, 'estado', estado, 'origen', origen,
    'total_racks', tr, 'pallets_racks', pr, 'total_piso', tp, 'pallets_piso', pp, 'pallets_pasillo', pa,
    'total_cd', tr + tp, 'pallets_cd', pr + pp,
    'pct_uso_cd', case when tr + tp > 0 then round((pr + pp)::numeric / (tr + tp), 4) end,
    'pct_uso_racks', case when tr > 0 then round(pr::numeric / tr, 4) end,
    'pct_uso_piso', case when tp > 0 then round(pp::numeric / tp, 4) end,
    'marcas', mk, 'racks_revisados', case when origen = 'WMS' then rr end, 'racks_total_wms', tr_vivo)
  from base;
$$;

grant execute on function public.wms_ocupacion_registrar_piso(bigint, text, jsonb, text), public.wms_ocupacion_lista(bigint),
  public.wms_ocupacion_resumen(bigint) to anon, authenticated, service_role;

commit;
-- FIN 73
