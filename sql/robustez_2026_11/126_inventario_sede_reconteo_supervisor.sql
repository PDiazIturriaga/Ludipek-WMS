-- =====================================================================
-- LUDIPEK WMS · 126 INVENTARIO PERÚ Y CONCEPCIÓN: RECONTEO IGUAL QUE SANTIAGO (17-12-2026)  (requiere 83)
--
-- Los tres inventarios (Santiago, Concepción y Perú) mandan a reconteo de la misma forma:
--   · {P}_inv_mandar_reconteo(inventario, ubicaciones[], asignado, motivo, usuario): el supervisor marca en el PC
--     las ubicaciones ya contadas que vuelven a contarse (a ciegas, por otro usuario). Asignar es opcional.
--   · {P}_inv_ubicaciones_estado(inventario): ubicaciones con su estado, para marcarlas en el PC.
--   · {P}_inv_reconteo_por_sku(inventario, skus[], motivo, usuario, simular): todas las ubicaciones contadas donde
--     está alguno de esos SKU (el PC lo usa con un umbral de diferencia contra NetSuite). simular = true solo cuenta.
--   Los reconteos quedan SIN ASIGNAR (antes se asignaban solos al contador con menos pendientes): el supervisor
--   los envía a quien quiera desde Avance › Reconteos pendientes.
-- Funciones pe_* (esquema peru) y cc_* (esquema ccp). No toca stock ni conteos. Se puede ejecutar más de una vez.
-- =====================================================================
begin;

do $do$
declare
  s record;
  v_tpl text := $TPL$
create or replace function public.{P}_inv_mandar_reconteo(p_inv bigint, p_ubicaciones text[], p_asignado text default null,
                                                         p_motivo text default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := upper(coalesce(nullif(btrim(p_usuario), ''), 'PC'));
  v_asig text := nullif(upper(btrim(coalesce(p_asignado, ''))), '');
  v_motivo text := coalesce(nullif(btrim(p_motivo), ''), 'Pedido del supervisor');
  u record; v_n int := 0; v_omitidas jsonb := '[]'::jsonb; v_ronda int;
begin
  if not exists (select 1 from {S}.inventarios where id = p_inv and estado = 'CONTEO') then
    raise exception 'WMS: el inventario no está en conteo';
  end if;
  for u in select iu.* from {S}.inv_ubicaciones iu
            where iu.inventario_id = p_inv and iu.ubicacion = any(array(select upper(btrim(x)) from unnest(coalesce(p_ubicaciones, '{}')) x))
            for update
  loop
    if u.estado <> 'CONTADA' then
      v_omitidas := v_omitidas || jsonb_build_object('ubicacion', u.ubicacion,
                      'motivo', case when u.estado = 'EN_RECONTEO' then 'ya está en reconteo' else 'todavía no se cuenta' end);
      continue;
    end if;
    if v_asig is not null and exists (select 1 from {S}.tareas x where x.inventario_id = p_inv and x.ubicacion = u.ubicacion
                                         and upper(coalesce(x.contado_por, '')) = v_asig) then
      v_omitidas := v_omitidas || jsonb_build_object('ubicacion', u.ubicacion, 'motivo', v_asig || ' ya la contó: debe ser otro usuario');
      continue;
    end if;
    select coalesce(max(ronda), 1) + 1 into v_ronda from {S}.tareas where inventario_id = p_inv and ubicacion = u.ubicacion;
    insert into {S}.tareas (inventario_id, ubicacion, tipo, pasillo, ronda, motivo, asignado_a)
    values (p_inv, u.ubicacion, u.tipo, u.pasillo, v_ronda, left('Reconteo pedido por ' || v_usr || ': ' || v_motivo, 200), v_asig);
    update {S}.inv_ubicaciones set estado = 'EN_RECONTEO' where inventario_id = p_inv and ubicacion = u.ubicacion;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('reconteos', v_n, 'omitidas', v_omitidas);
end $$;

create or replace function public.{P}_inv_reconteo_por_sku(p_inv bigint, p_skus text[], p_motivo text default null,
                                                          p_usuario text default null, p_simular boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_skus text[] := array(select distinct public.{P}_sku(x) from unnest(coalesce(p_skus, '{}')) x where btrim(x) <> '');
  v_ubics text[];
  v_lista jsonb;
  v_pend int;
  r jsonb;
begin
  if coalesce(cardinality(v_skus), 0) = 0 then raise exception 'WMS: no hay SKU para recontar'; end if;
  if not exists (select 1 from {S}.inventarios where id = p_inv and estado = 'CONTEO') then
    raise exception 'WMS: el inventario no está en conteo';
  end if;
  select array_agg(ubicacion order by ubicacion), jsonb_agg(jsonb_build_object('ubicacion', ubicacion, 'skus', skus) order by ubicacion)
    into v_ubics, v_lista
    from (select iu.ubicacion, string_agg(distinct c.sku, ', ') skus
            from {S}.inv_ubicaciones iu
            join {S}.conteos c on c.tarea_id = iu.tarea_final and c.sku = any(v_skus)
           where iu.inventario_id = p_inv and iu.estado = 'CONTADA'
           group by iu.ubicacion) z;
  select count(distinct t.ubicacion) into v_pend
    from {S}.tareas t join {S}.conteos c on c.tarea_id = t.id
   where t.inventario_id = p_inv and c.sku = any(v_skus)
     and exists (select 1 from {S}.inv_ubicaciones iu where iu.inventario_id = p_inv and iu.ubicacion = t.ubicacion
                    and iu.estado = 'EN_RECONTEO');
  if coalesce(p_simular, false) or coalesce(cardinality(v_ubics), 0) = 0 then
    return jsonb_build_object('skus', cardinality(v_skus), 'ubicaciones', coalesce(cardinality(v_ubics), 0),
                              'en_reconteo', v_pend, 'simulado', true, 'lista', coalesce(v_lista, '[]'::jsonb));
  end if;
  r := public.{P}_inv_mandar_reconteo(p_inv, v_ubics, null,
         left(coalesce(nullif(btrim(p_motivo), ''), 'Diferencia contra NetSuite') || ' (' || array_to_string(v_skus, ', ') || ')', 150),
         p_usuario);
  return jsonb_build_object('skus', cardinality(v_skus), 'ubicaciones', (r->>'reconteos')::int, 'omitidas', r->'omitidas',
                            'en_reconteo', v_pend, 'simulado', false);
end $$;

-- Ubicaciones del inventario con su estado y último conteo (para marcarlas en el PC)
create or replace function public.{P}_inv_ubicaciones_estado(p_inv bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'ubicacion', iu.ubicacion, 'tipo', iu.tipo, 'pasillo', iu.pasillo, 'estado', iu.estado,
           'contado_por', t.contado_por, 'contado_en', t.contado_en, 'resultado', t.resultado,
           'unidades', (select coalesce(sum(c.unidades), 0) from {S}.conteos c where c.tarea_id = iu.tarea_final))
         order by iu.ubicacion), '[]'::jsonb)
    from {S}.inv_ubicaciones iu left join {S}.tareas t on t.id = iu.tarea_final
   where iu.inventario_id = p_inv;
$$;

revoke execute on function public.{P}_inv_mandar_reconteo(bigint, text[], text, text, text),
  public.{P}_inv_reconteo_por_sku(bigint, text[], text, text, boolean), public.{P}_inv_ubicaciones_estado(bigint)
  from public, anon, authenticated;
grant execute on function public.{P}_inv_mandar_reconteo(bigint, text[], text, text, text),
  public.{P}_inv_reconteo_por_sku(bigint, text[], text, text, boolean), public.{P}_inv_ubicaciones_estado(bigint)
  to service_role;
$TPL$;
begin
  for s in select * from (values ('peru', 'pe'), ('ccp', 'cc')) v(esq, pre) loop
    if to_regclass(s.esq || '.tareas') is not null then
      execute replace(replace(v_tpl, '{S}', s.esq), '{P}', s.pre);
    end if;
  end loop;
end $do$;

notify pgrst, 'reload schema';
commit;
-- FIN 126
