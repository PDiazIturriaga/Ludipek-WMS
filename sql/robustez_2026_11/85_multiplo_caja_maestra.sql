-- =====================================================================
-- LUDIPEK WMS · 85 UNIDADES POR CAJA CORRECTAS (fila CAJA de la maestra)
--
-- Problema: la maestra tiene varias filas por SKU (UNIDAD x1, DISPLAY x6, CAJA x48, cada una con su EAN/DUN14).
-- Dos funciones nuevas tomaban "la fila más reciente" del SKU en vez de la fila CAJA:
--   · wms_multiplos_sku (script 84, Cargar PL): corregía USA603 de 48 a 6 UN/caja y el PL de la OC 2132
--     bajaba de 38.240 UN (lo correcto, igual a NetSuite) a 24.716 UN.
--   · cc_/pe_maestra_desde_wms (script 83, Inventario Concepción): copiaba un múltiplo y un EAN al azar.
-- Este script:
--   1. Crea wms_maestra_caja(): por SKU, unidades por caja (fila CAJA; si no hay, el mayor múltiplo) y el EAN
--      de la unidad (la fila de menor múltiplo).
--   2. Rehace wms_multiplos_sku y {pe,cc}_maestra_desde_wms con esa regla (misma regla que Recepción, script 52).
--   3. {pe,cc}_buscar_sku reconoce cualquier código de la maestra del WMS (EAN unidad, display o DUN14 de la caja).
--   4. Corrige la maestra ya copiada a Concepción/Perú (unidades por caja y EAN tomados de una fila DISPLAY/CAJA).
-- Se puede ejecutar más de una vez. Si los scripts 83/84 no se han ejecutado, solo crea lo que corresponde.
-- =====================================================================
begin;

-- 1 · Regla única: unidades por caja y EAN de la unidad por SKU
create or replace function public.wms_maestra_caja(p_skus text[] default null)
returns table (sku text, mult_caja integer, ean_unidad text, descripcion text, marca text)
language sql stable security definer set search_path = public as $$
  with m as (
    select upper(regexp_replace(coalesce(x.sku, ''), '[[:space:]]+', '', 'g')) sku,
           greatest(coalesce(x.multiplo, 1), 1)::int mult,
           upper(replace(btrim(coalesce(x.unidad_medida, '')), ' ', '_')) um,
           nullif(btrim(x.codigo_barras), '') ean, nullif(btrim(x.descripcion), '') descripcion,
           nullif(btrim(x.marca), '') marca, x.updated_at
      from maestra_sku x
     where coalesce(x.activo, true)
       and (p_skus is null or upper(regexp_replace(coalesce(x.sku, ''), '[[:space:]]+', '', 'g'))
                              = any(select upper(regexp_replace(coalesce(s, ''), '[[:space:]]+', '', 'g')) from unnest(p_skus) s))
  )
  select m.sku,
         coalesce(max(m.mult) filter (where m.um in ('CAJA', 'CAJA_MASTER', 'MASTER', 'CJ')), max(m.mult))::int,
         (array_agg(m.ean order by m.mult, m.updated_at desc nulls last) filter (where m.ean is not null))[1],
         (array_agg(m.descripcion order by m.mult, m.updated_at desc nulls last) filter (where m.descripcion is not null))[1],
         (array_agg(m.marca order by m.updated_at desc nulls last) filter (where m.marca is not null))[1]
    from m where m.sku <> '' group by m.sku;
$$;

-- 2a · Cargar PL: unidades por caja de la maestra (solo SKU con caja > 1)
create or replace function public.wms_multiplos_sku(p_skus text[])
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_object_agg(c.sku, c.mult_caja), '{}'::jsonb)
    from public.wms_maestra_caja(p_skus) c where c.mult_caja > 1;
$$;

revoke execute on function public.wms_maestra_caja(text[]) from public, anon;
revoke execute on function public.wms_multiplos_sku(text[]) from public, anon;
grant execute on function public.wms_maestra_caja(text[]) to authenticated, service_role;
grant execute on function public.wms_multiplos_sku(text[]) to authenticated, service_role;

-- 2b / 3 / 4 · Inventario por sede (solo si el script 83 ya creó el esquema)
do $do$
declare
  s record;
  v_tpl text := $TPL$
create or replace function public.{P}_maestra_desde_wms()
returns jsonb language plpgsql security definer set search_path = public as $$
declare n int;
begin
  insert into {S}.maestra (sku, descripcion, marca, codigo_barras, unidades_por_caja)
  select c.sku, c.descripcion, c.marca, c.ean_unidad, c.mult_caja from public.wms_maestra_caja() c
  on conflict (sku) do update
    set descripcion = coalesce(excluded.descripcion, {S}.maestra.descripcion), marca = coalesce(excluded.marca, {S}.maestra.marca),
        codigo_barras = coalesce({S}.maestra.codigo_barras, excluded.codigo_barras),
        unidades_por_caja = excluded.unidades_por_caja, actualizado_en = now();
  get diagnostics n = row_count;
  return jsonb_build_object('cargados', n, 'total', (select count(*) from {S}.maestra where activo));
end $$;

-- Producto por etiqueta (SKU), cualquier código de barras de la maestra del WMS (unidad, display o caja) o texto.
create or replace function public.{P}_buscar_sku(p_texto text)
returns jsonb language sql stable security definer set search_path = public as $$
  with q as (select btrim(coalesce(p_texto, '')) t),
  inv as (select id from {S}.inventarios where estado = 'CONTEO' order by id desc limit 1),
  cod as (select distinct public.{P}_sku(ms.sku) sku from public.maestra_sku ms, q
           where length(q.t) >= 8 and btrim(ms.codigo_barras) = q.t),
  m as (
    select x.*, case when x.sku = public.{P}_sku(q.t) or x.codigo_barras = q.t or x.sku in (select sku from cod)
                     then 0 else 1 end prioridad
      from {S}.maestra x, q
     where q.t <> '' and x.activo
       and (x.sku = public.{P}_sku(q.t) or x.codigo_barras = q.t or x.sku in (select sku from cod)
            or (length(q.t) >= 3 and (x.sku ilike '%' || q.t || '%' or x.descripcion ilike '%' || q.t || '%')))
     order by prioridad, x.sku limit 25
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'sku', m.sku, 'descripcion', m.descripcion, 'marca', m.marca, 'multiplo', m.unidades_por_caja,
           'exacto', m.prioridad = 0,
           'lotes', coalesce((select jsonb_agg(distinct jsonb_build_object('lote', f.lote, 'vencimiento', f.vencimiento))
                                from {S}.foto_ns f, inv where f.inventario_id = inv.id and f.sku = m.sku), '[]'::jsonb))
         order by m.prioridad, m.sku), '[]'::jsonb)
    from m;
$$;

-- Corrige lo ya copiado: unidades por caja = fila CAJA; EAN que era de un display/caja → EAN de la unidad.
update {S}.maestra x set unidades_por_caja = c.mult_caja, actualizado_en = now()
  from public.wms_maestra_caja() c
 where c.sku = x.sku and c.mult_caja > 1 and coalesce(x.unidades_por_caja, 1) < c.mult_caja;
update {S}.maestra x set codigo_barras = c.ean_unidad, actualizado_en = now()
  from public.wms_maestra_caja() c
 where c.sku = x.sku and c.ean_unidad is not null and x.codigo_barras is distinct from c.ean_unidad
   and exists (select 1 from public.maestra_sku ms
                where public.{P}_sku(ms.sku) = x.sku and btrim(ms.codigo_barras) = x.codigo_barras and coalesce(ms.multiplo, 1) > 1);

revoke execute on function public.{P}_maestra_desde_wms() from public, anon, authenticated;
grant execute on function public.{P}_maestra_desde_wms() to service_role;
grant execute on function public.{P}_buscar_sku(text) to anon, authenticated, service_role;   -- igual que el script 83 (app RF)
$TPL$;
begin
  for s in select * from (values ('peru', 'pe'), ('ccp', 'cc')) v(esq, pre) loop
    if to_regclass(s.esq || '.maestra') is null then
      raise notice 'Esquema % sin maestra (script 83 no ejecutado): se omite.', s.esq;
      continue;
    end if;
    execute replace(replace(v_tpl, '{S}', s.esq), '{P}', s.pre);
  end loop;
end $do$;

commit;

-- Revisión (solo lectura): los SKU de la OC 2132 deben dar USA603/606/623/721 = 48, USA621 = 16, el resto = 8
select sku, mult_caja, ean_unidad from public.wms_maestra_caja(
  array['USA603','USA606','USA621','USA651','USA652','USA653','USA681','USA682','USD623','USD721']) order by sku;
-- FIN 85
