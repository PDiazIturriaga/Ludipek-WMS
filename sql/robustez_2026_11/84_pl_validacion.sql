-- =====================================================================
-- LUDIPEK WMS · 84 VALIDACIÓN DEL PL INFORMADO  (requiere 45, 48 y 82)
-- Al cargar un PL (Llegadas › Cargar PL):
--   · wms_oc_sugerir: propone la OC de NetSuite cuando el PL trae la referencia del proveedor
--     (ej. CL260616-LDP180) en vez del número de OC. Puntúa por referencia encontrada en la OC, proveedor,
--     OC abierta y parecido de unidades con el PL. Devuelve hasta 5 candidatas con el motivo.
--   · wms_multiplos_sku: unidades por caja de la maestra para recalcular las líneas del PL.
-- Se puede ejecutar más de una vez.
-- =====================================================================
-- ⚠ wms_multiplos_sku se corrige en el script 85 (usaba la fila más reciente y no la CAJA): si vuelve a ejecutar este script, ejecute 85 después.
begin;

create or replace function public.wms_oc_sugerir(p_texto text, p_proveedor text default null, p_unidades numeric default null)
returns jsonb language sql stable security definer set search_path = public as $$
  with tokens as (   -- palabras útiles de la referencia: CL260616-LDP180 → CL260616, LDP180, 180
    select distinct t from (
      select unnest(regexp_split_to_array(upper(coalesce(p_texto, '')), '[^A-Z0-9]+')) t
      union all
      select (regexp_match(upper(coalesce(p_texto, '')), 'LDP\s*-?\s*(\d{2,})'))[1]
    ) x where length(coalesce(t, '')) >= 3),
  prov as (   -- primera palabra significativa del proveedor (THAI INABA FOODS → INABA)
    select w from unnest(regexp_split_to_array(upper(coalesce(p_proveedor, '')), '[^A-Z0-9]+')) w
     where length(w) >= 4 and w not in ('THAI', 'FOOD', 'FOODS', 'COMPANY', 'LIMITED', 'TRADING', 'SUPPLY', 'CHAIN', 'GROUP',
                                        'INDUSTRIAL', 'INTERNATIONAL', 'CORPORATION', 'CHINA', 'SHENZHEN')
     limit 2),
  c as (
    select n.numero_oc, n.tranid, n.proveedor, n.unidades, n.estado_ns, n.fecha_oc, n.abierta,
           exists (select 1 from tokens k where upper(coalesce(n.tranid, '') || ' ' || n.numero_oc || ' ' || coalesce(n.nota, '')) like '%' || k.t || '%') ref_ok,
           exists (select 1 from prov p where upper(coalesce(n.proveedor, '')) like '%' || p.w || '%') prov_ok,
           case when coalesce(p_unidades, 0) > 0 and coalesce(n.unidades, 0) > 0
                then least(n.unidades, p_unidades) / greatest(n.unidades, p_unidades) end parecido
      from wms_oc_netsuite n
     where n.fecha_oc > (now() at time zone 'America/Santiago')::date - 400 or n.abierta),
  s as (
    select c.*, (case when ref_ok then 5 else 0 end) + (case when prov_ok then 3 else 0 end)
              + (case when abierta then 2 else 0 end) + coalesce(3 * parecido, 0) puntaje
      from c where ref_ok or prov_ok)
  select coalesce(jsonb_agg(jsonb_build_object(
           'numero_oc', numero_oc, 'tranid', tranid, 'proveedor', proveedor, 'unidades', unidades, 'estado_ns', estado_ns,
           'fecha_oc', fecha_oc, 'abierta', abierta, 'puntaje', round(puntaje, 1),
           'motivo', concat_ws(' · ', case when ref_ok then 'referencia del PL en la OC' end,
                               case when prov_ok then 'mismo proveedor' end, case when abierta then 'abierta' end,
                               case when parecido is not null then round(parecido * 100) || '% de unidades' end))
         order by puntaje desc, fecha_oc desc nulls last), '[]'::jsonb)
    from (select * from s order by puntaje desc, fecha_oc desc nulls last limit 5) z;
$$;

create or replace function public.wms_multiplos_sku(p_skus text[])
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(sku, multiplo), '{}'::jsonb) from (
    select distinct on (upper(btrim(m.sku))) upper(btrim(m.sku)) sku, m.multiplo
      from maestra_sku m
     where upper(btrim(m.sku)) = any(select upper(btrim(x)) from unnest(p_skus) x) and coalesce(m.multiplo, 0) > 1
     order by upper(btrim(m.sku)), m.updated_at desc nulls last) z;
$$;

revoke execute on function public.wms_oc_sugerir(text, text, numeric) from public, anon;
revoke execute on function public.wms_multiplos_sku(text[]) from public, anon;
grant execute on function public.wms_oc_sugerir(text, text, numeric) to authenticated, service_role;
grant execute on function public.wms_multiplos_sku(text[]) to authenticated, service_role;

commit;
-- FIN 84
