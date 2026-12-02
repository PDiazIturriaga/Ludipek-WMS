-- =====================================================================
-- LUDIPEK WMS · 81 PERÚ: ZONA GRIS EN LA CONCILIACIÓN  (requiere 80)
--
-- ZONA GRIS: mercadería facturada pero no pickeada (o separada para despacho) que NO se cuenta físicamente
-- y se sustenta con su OV / factura. Se carga por inventario (desde NetSuite, Excel o a mano) y en la
-- conciliación suma al físico:  diferencia = físico + zona gris − NetSuite.
--   · Con lote: se aplica a ese SKU-lote.
--   · Sin lote (S/L): se reparte entre los lotes de ese SKU que quedaron faltantes (primero S/L, luego por
--     vencimiento). Lo que sobra queda como "zona gris sin aplicar" (revisar: puede estar mal cargado).
-- El archivo de ajuste para NetSuite usa la diferencia neta (lo sustentado no se ajusta).
--
-- (Los carteles INVENTARIADO son preimpresos por ubicación desde el PC: no requieren tablas.)
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

create table if not exists peru.zona_gris (
  id            bigserial primary key,
  inventario_id bigint not null references peru.inventarios(id) on delete cascade,
  sku           text not null,
  lote          text not null default 'S/L',
  cantidad      numeric not null check (cantidad > 0),
  documento     text,
  cliente       text,
  ubicacion_ns  text,
  origen        text not null default 'MANUAL' check (origen in ('NETSUITE', 'EXCEL', 'MANUAL')),
  creado_por    text,
  creado_en     timestamptz not null default now()
);
create index if not exists ix_pe_zona_gris on peru.zona_gris (inventario_id, sku);
alter table peru.zona_gris enable row level security;
revoke all on peru.zona_gris from public, anon, authenticated;
grant select, insert, update, delete on peru.zona_gris to service_role;
grant usage, select on all sequences in schema peru to service_role;


-- ---------------------------------------------------------------- zona gris
-- p_filas = [{"sku","lote","cantidad","documento","cliente","ubicacion_ns"}]. p_reemplazar borra antes lo del mismo origen.
create or replace function public.pe_inv_zona_gris_cargar(p_inv bigint, p_filas jsonb, p_origen text default 'EXCEL',
                                                          p_reemplazar boolean default true, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_origen text := upper(coalesce(p_origen, 'EXCEL')); n int;
begin
  if not exists (select 1 from peru.inventarios where id = p_inv and estado in ('PREPARACION', 'CONTEO')) then
    raise exception 'WMS: el inventario no está abierto';
  end if;
  if p_reemplazar then delete from peru.zona_gris where inventario_id = p_inv and origen = v_origen; end if;
  insert into peru.zona_gris (inventario_id, sku, lote, cantidad, documento, cliente, ubicacion_ns, origen, creado_por)
  select p_inv, public.pe_sku(r->>'sku'), public.pe_lote(r->>'lote'), (r->>'cantidad')::numeric,
         nullif(btrim(r->>'documento'), ''), nullif(btrim(r->>'cliente'), ''), nullif(btrim(r->>'ubicacion_ns'), ''),
         v_origen, nullif(upper(btrim(coalesce(p_usuario, ''))), '')
    from jsonb_array_elements(coalesce(p_filas, '[]'::jsonb)) r
   where public.pe_sku(r->>'sku') <> '' and coalesce(nullif(btrim(r->>'cantidad'), '')::numeric, 0) > 0;
  get diagnostics n = row_count;
  return jsonb_build_object('cargadas', n,
                            'total', (select count(*) from peru.zona_gris where inventario_id = p_inv),
                            'unidades', (select coalesce(sum(cantidad), 0) from peru.zona_gris where inventario_id = p_inv));
end $$;

create or replace function public.pe_inv_zona_gris_lista(p_inv bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(z) || jsonb_build_object('descripcion', m.descripcion) order by z.sku, z.lote, z.documento), '[]'::jsonb)
    from peru.zona_gris z left join peru.maestra m on m.sku = z.sku
   where z.inventario_id = p_inv;
$$;

create or replace function public.pe_inv_zona_gris_borrar(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from peru.zona_gris z using peru.inventarios e
   where z.id = p_id and e.id = z.inventario_id and e.estado in ('PREPARACION', 'CONTEO');
  if not found then raise exception 'WMS: no se puede borrar (no existe o el inventario está cerrado)'; end if;
end $$;

-- ---------------------------------------------------------------- conciliación con zona gris
create or replace function public.pe_inv_conciliacion(p_inv bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  with e as (select * from peru.inventarios where id = p_inv),
  fis as (select c.sku, c.lote, sum(c.unidades) un, min(c.vencimiento) venc,
                 string_agg(distinct c.ubicacion, ', ') ubicaciones, bool_or(c.nuevo_sku) nuevo
            from peru.inv_ubicaciones u join peru.conteos c on c.tarea_id = u.tarea_final
           where u.inventario_id = p_inv group by 1, 2),
  ns as (select n.sku, n.lote, sum(n.cantidad) un, max(n.costo_unit) costo, min(n.vencimiento) venc
           from peru.foto_ns n, e
          where n.inventario_id = p_inv and (cardinality(e.ns_ubicaciones) = 0 or n.ubicacion_ns = any(e.ns_ubicaciones))
          group by 1, 2),
  zg as (select sku, lote, sum(cantidad) un, string_agg(distinct documento, ', ') docs
           from peru.zona_gris where inventario_id = p_inv group by 1, 2),
  pool as (select sku, un, docs from zg where lote = 'S/L'),
  k as (select sku, lote from fis union select sku, lote from ns union select sku, lote from zg where lote <> 'S/L'),
  b as (select k.sku, k.lote, m.descripcion, m.marca, coalesce(fis.venc, ns.venc) venc, fis.ubicaciones,
               coalesce(fis.un, 0) fisico, ns.un ns, ns.costo, coalesce(fis.nuevo, false) nuevo,
               case when k.lote <> 'S/L' then coalesce(zl.un, 0) else 0 end zg_lote,
               case when k.lote <> 'S/L' then zl.docs end docs_lote
          from k left join fis on fis.sku = k.sku and fis.lote = k.lote
                 left join ns on ns.sku = k.sku and ns.lote = k.lote
                 left join zg zl on zl.sku = k.sku and zl.lote = k.lote
                 left join peru.maestra m on m.sku = k.sku),
  b2 as (select b.*, greatest(coalesce(b.ns, 0) - b.fisico - b.zg_lote, 0) falt from b),
  b3 as (select b2.*, coalesce(p.un, 0) pool_un, p.docs pool_docs,
                sum(b2.falt) over (partition by b2.sku order by (b2.lote <> 'S/L'), b2.venc nulls last, b2.lote
                                   rows between unbounded preceding and current row) - b2.falt cum_prev
           from b2 left join pool p on p.sku = b2.sku),
  filas as (select b3.*, b3.zg_lote + least(b3.falt, greatest(b3.pool_un - b3.cum_prev, 0)) sustento,
                   b3.fisico - coalesce(b3.ns, 0) dif_bruta
              from b3),
  f2 as (select f.*, f.fisico + f.sustento - coalesce(f.ns, 0) dif,
                nullif(concat_ws(', ', f.docs_lote,
                                 case when f.sustento > f.zg_lote then f.pool_docs end), '') docs
           from filas f),
  sin_aplicar as (select p.sku, p.un - coalesce((select sum(b2.falt) from b2 where b2.sku = p.sku), 0) resto, p.docs
                    from pool p)
  select jsonb_build_object(
    'filas', coalesce((select jsonb_agg(jsonb_build_object('sku', sku, 'lote', lote, 'descripcion', descripcion, 'marca', marca,
               'vencimiento', venc, 'ubicaciones', ubicaciones, 'fisico', fisico, 'ns', ns, 'costo_unit', costo,
               'zona_gris', sustento, 'documentos', docs, 'dif_bruta', dif_bruta, 'dif', dif,
               'valor_dif', case when costo is not null then round(dif * costo) end, 'sku_nuevo', nuevo,
               'clasificacion', case when dif = 0 and sustento > 0 then 'OK CON ZONA GRIS' when dif = 0 then 'OK'
                                     when fisico = 0 and sustento = 0 then 'NO ENCONTRADO'
                                     when ns is null then 'NO ESTÁ EN NETSUITE' when dif > 0 then 'SOBRANTE' else 'FALTANTE' end)
               order by abs(dif) desc, sku, lote) from f2), '[]'::jsonb),
    'zona_gris_sin_aplicar', coalesce((select jsonb_agg(jsonb_build_object('sku', sku, 'cantidad', resto, 'documentos', docs) order by sku)
                                         from sin_aplicar where resto > 0), '[]'::jsonb),
    'kpi', (select jsonb_build_object('skus_lote', count(*), 'ok', count(*) filter (where dif = 0),
               'ok_con_zona_gris', count(*) filter (where dif = 0 and sustento > 0),
               'exactitud', case when count(*) > 0 then round(count(*) filter (where dif = 0)::numeric / count(*), 4) end,
               'unidades_fisico', sum(fisico), 'unidades_ns', sum(ns), 'unidades_zona_gris', sum(sustento),
               'zona_gris_cargada', (select coalesce(sum(un), 0) from zg),
               'zona_gris_sin_aplicar', (select coalesce(sum(resto), 0) from sin_aplicar where resto > 0),
               'dif_neta', sum(dif), 'dif_abs', sum(abs(dif)),
               'valor_neto', sum(dif * costo), 'valor_abs', sum(abs(dif) * costo)) from f2),
    'avance', (select jsonb_build_object('ubicaciones', count(*), 'contadas', count(*) filter (where estado = 'CONTADA'),
               'pendientes', count(*) filter (where estado <> 'CONTADA')) from peru.inv_ubicaciones where inventario_id = p_inv));
$$;

-- Excel: incluye la zona gris
create or replace function public.pe_inv_exportar(p_inv bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'tareas', coalesce((select jsonb_agg(to_jsonb(t) || jsonb_build_object('conteo', public.pe_cnt(t.id)) order by t.ubicacion, t.ronda)
                          from peru.tareas t where t.inventario_id = p_inv), '[]'::jsonb),
    'conteos', coalesce((select jsonb_agg(to_jsonb(c) || jsonb_build_object('conteo', public.pe_cnt(c.tarea_id)) order by c.ubicacion, c.sku)
                           from peru.conteos c where c.inventario_id = p_inv), '[]'::jsonb),
    'foto_ns', coalesce((select jsonb_agg(to_jsonb(f) order by f.sku, f.lote) from peru.foto_ns f where f.inventario_id = p_inv), '[]'::jsonb),
    'ubicaciones', coalesce((select jsonb_agg(to_jsonb(u) order by u.orden) from peru.inv_ubicaciones u where u.inventario_id = p_inv), '[]'::jsonb),
    'zona_gris', public.pe_inv_zona_gris_lista(p_inv));
$$;

do $$
declare f text;
begin
  foreach f in array array['pe_inv_zona_gris_cargar(bigint, jsonb, text, boolean, text)', 'pe_inv_zona_gris_lista(bigint)',
                           'pe_inv_zona_gris_borrar(bigint)', 'pe_inv_conciliacion(bigint)',
                           'pe_inv_exportar(bigint)'] loop
    execute format('revoke execute on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;

commit;
-- FIN 81
