-- =====================================================================
-- 172 · UNIDADES POR PALLET (para el gemelo digital)
-- ---------------------------------------------------------------------
-- El gemelo dibujaba un pallet por LPN. El stock cargado sin LPN (Perú
-- Céntrica, script 171) quedaba como UN pallet aunque fueran 6 u 8.
-- Esta función estima cuántas unidades trae un pallet completo de cada SKU:
--   1. ficha logística (wms_sku_logistica.pallet_unidades), si existe
--   2. si no, la mediana de unidades por LPN de las recepciones de los
--      últimos 18 meses (solo pallets de un SKU), en cualquier bodega
-- Solo lectura: no cambia ningún dato. Ejecutar completo, sin seleccionar texto.
-- =====================================================================
begin;

do $do$
begin
  if to_regclass('public.wms_sku_logistica') is not null then
    execute $f$
      create or replace function public.wms_unidades_por_pallet(p_skus text[])
      returns jsonb language sql stable security definer set search_path = public as $$
        with s as (select distinct upper(btrim(x)) sku from unnest(coalesce(p_skus, '{}')) x where btrim(coalesce(x, '')) <> ''),
        ficha as (
          select upper(l.sku) sku, max(l.pallet_unidades) pu
            from wms_sku_logistica l join s on s.sku = upper(l.sku)
           where l.pallet_unidades > 0 group by 1),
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
                 'pu', coalesce(ficha.pu, rec.pu),
                 'fuente', case when ficha.pu is not null then 'FICHA' else 'RECEPCIONES (' || rec.n || ' pallets)' end))
               filter (where coalesce(ficha.pu, rec.pu) > 0), '{}'::jsonb)
          from s left join ficha using (sku) left join rec using (sku);
      $$;$f$;
  else
    execute $f$
      create or replace function public.wms_unidades_por_pallet(p_skus text[])
      returns jsonb language sql stable security definer set search_path = public as $$
        with s as (select distinct upper(btrim(x)) sku from unnest(coalesce(p_skus, '{}')) x where btrim(coalesce(x, '')) <> ''),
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
        select coalesce(jsonb_object_agg(sku, jsonb_build_object('pu', pu, 'fuente', 'RECEPCIONES (' || n || ' pallets)'))
               filter (where pu > 0), '{}'::jsonb) from rec;
      $$;$f$;
  end if;
end $do$;

grant execute on function public.wms_unidades_por_pallet(text[]) to authenticated, service_role;
notify pgrst, 'reload schema';
commit;

-- verificación: cuántos SKU de Céntrica tienen unidades por pallet (y de dónde sale)
select json_build_object(
  'skus_centrica', (select count(distinct sku) from public.bodega_inventario_ubicacion where bodega = 'Bodega Peru Centrica'),
  'con_unidades_por_pallet', (select count(*) from jsonb_object_keys(public.wms_unidades_por_pallet(
      (select array_agg(distinct sku) from public.bodega_inventario_ubicacion where bodega = 'Bodega Peru Centrica')))),
  'ejemplos', (select jsonb_object_agg(k, v) from (select * from jsonb_each(public.wms_unidades_por_pallet(array['ALCP07', 'USA603', 'USA601'])) limit 3) e(k, v))
) as resultado_172;
-- FIN 172
