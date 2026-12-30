-- =====================================================================
-- 172 · UNIDADES POR PALLET (para el gemelo digital)  · v2
-- ---------------------------------------------------------------------
-- El gemelo dibujaba un pallet por LPN. El stock cargado sin LPN (Perú
-- Céntrica, script 171) quedaba como UN pallet aunque fueran 6 u 8.
-- Esta función dice cuántas unidades trae un pallet completo de cada SKU,
-- con el mismo orden que usa el Inventario general:
--   1. ficha logística   (wms_sku_logistica.pallet_unidades)
--   2. maestra           (maestra_sku.cajas_por_pallet × unidades por caja)
--   3. recepciones       (mediana de unidades por LPN de un solo SKU, 18 meses)
-- No cambia ningún dato. Se puede ejecutar más de una vez.
-- Ejecutar completo, sin seleccionar texto.
-- =====================================================================
begin;

do $do$
declare
  v_ficha   boolean := to_regclass('public.wms_sku_logistica') is not null;
  v_maestra boolean := exists (select 1 from information_schema.columns
                                where table_schema = 'public' and table_name = 'maestra_sku' and column_name = 'cajas_por_pallet');
  v_sql text;
begin
  v_sql := $q$
    create or replace function public.wms_unidades_por_pallet(p_skus text[])
    returns jsonb language sql stable security definer set search_path = public as $$
      with s as (select distinct upper(btrim(x)) sku from unnest(coalesce(p_skus, '{}')) x where btrim(coalesce(x, '')) <> ''),
      ficha as ($q$ ||
      case when v_ficha then $q$
        select upper(l.sku) sku, max(l.pallet_unidades)::int pu
          from wms_sku_logistica l where upper(l.sku) in (select sku from s) and l.pallet_unidades > 0 group by 1$q$
      else $q$ select null::text sku, null::int pu where false$q$ end || $q$),
      maestra as ($q$ ||
      case when v_maestra then $q$
        select upper(m.sku) sku,
               (max(m.cajas_por_pallet) filter (where m.cajas_por_pallet > 0)
                * greatest(coalesce(max(m.multiplo) filter (where upper(coalesce(m.unidad_medida, '')) in ('CAJA', 'CAJA_MASTER')), 1), 1))::int pu
          from maestra_sku m where upper(m.sku) in (select sku from s) group by 1$q$
      else $q$ select null::text sku, null::int pu where false$q$ end || $q$),
      lpn_mono as (
        select r.lpn from registro_recepcion r
         where r.fecha_recepcion > now() - interval '18 months' and coalesce(r.lpn, '') <> ''
           and r.lpn in (select x.lpn from registro_recepcion x where upper(x.sku) in (select sku from s))
         group by r.lpn having count(distinct upper(r.sku)) = 1),
      rec as (
        select sku, (percentile_cont(0.5) within group (order by un))::int pu, count(*) n
          from (select upper(r.sku) sku, r.lpn, sum(r.unidades_totales) un
                  from registro_recepcion r join lpn_mono m on m.lpn = r.lpn
                 where upper(r.sku) in (select sku from s)
                 group by 1, 2) q
         where un > 0 group by sku)
      select coalesce(jsonb_object_agg(s.sku, jsonb_build_object(
               'pu', coalesce(ficha.pu, nullif(maestra.pu, 0), rec.pu),
               'fuente', case when ficha.pu is not null then 'FICHA LOGISTICA'
                              when coalesce(maestra.pu, 0) > 0 then 'MAESTRA (cajas por pallet)'
                              else 'RECEPCIONES (' || rec.n || ' pallets)' end))
             filter (where coalesce(ficha.pu, nullif(maestra.pu, 0), rec.pu) > 0), '{}'::jsonb)
        from s left join ficha using (sku) left join maestra using (sku) left join rec using (sku);
    $$;$q$;
  execute v_sql;
end $do$;

grant execute on function public.wms_unidades_por_pallet(text[]) to authenticated, service_role;
notify pgrst, 'reload schema';
commit;

-- verificación: SKU de Céntrica con y sin unidades por pallet
with sk as (select array_agg(distinct upper(sku)) a from public.bodega_inventario_ubicacion where bodega = 'Bodega Peru Centrica'),
     pu as (select public.wms_unidades_por_pallet((select a from sk)) j)
select json_build_object(
  'skus_centrica', (select cardinality(a) from sk),
  'con_unidades_por_pallet', (select count(*) from pu, jsonb_object_keys(pu.j)),
  'por_fuente', (select json_object_agg(f, n) from (select v->>'fuente' f, count(*) n from pu, jsonb_each(pu.j) e(k, v) group by 1) z),
  'sin_dato_cargar_cajas_por_pallet_en_maestra', (select json_agg(x order by x) from sk, unnest(sk.a) x, pu where not pu.j ? x),
  'ejemplos', (select json_object_agg(k, v) from (select k, v from pu, jsonb_each(pu.j) e(k, v) order by k limit 5) e)
) as resultado_172;
-- FIN 172
