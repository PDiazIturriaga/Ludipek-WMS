-- =====================================================================
-- LUDIPEK WMS · 139 LOTES DE FECHA CORTA (SKU "FC" EN NETSUITE) (22-12-2026)
--
-- Inaba envió producto de fecha corta en las OC 2250 (PO182), 2251 (PO183) y 2252 (PO184). Llegó con el código
-- normal, pero en NetSuite ese stock se maneja con el SKU + "FC" (USA601FC, USA603FC, USA608FC, LKD650FC).
-- En la bodega es el mismo producto (mismo código de barras): lo que lo distingue es el LOTE.
-- Este script crea la tabla wms_lotes_fecha_corta (SKU base + lote → SKU FC) y la llena con los lotes
-- recibidos en esas OC. La usan:
--   · el celular: un pedido de USA601FC ofrece solo estos lotes; un pedido de USA601 normal ya no los ofrece
--   · el PC: el CSV de ajuste de inventario informa estos lotes con el SKU FC
-- No toca stock, kardex, recepciones ni la maestra. Se puede ejecutar más de una vez.
-- Para agregar otra OC especial más adelante: wms_fecha_corta_desde_oc('2260')
-- Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

create table if not exists public.wms_lotes_fecha_corta (
  sku_base    text not null,
  lote        text not null,
  sku_fc      text not null,
  numero_oc   text,
  vencimiento text,
  creado_en   timestamptz not null default now(),
  primary key (sku_base, lote)
);
alter table public.wms_lotes_fecha_corta enable row level security;
drop policy if exists p_leer_lotes_fc on public.wms_lotes_fecha_corta;
create policy p_leer_lotes_fc on public.wms_lotes_fecha_corta for select using (true);
grant select on public.wms_lotes_fecha_corta to anon, authenticated, service_role;

-- Carga los lotes recibidos en una OC como fecha corta (SKU FC = SKU + 'FC')
create or replace function public.wms_fecha_corta_desde_oc(p_numero_oc text)
returns integer language plpgsql security definer set search_path = public as $$
declare v_n integer;
begin
  insert into wms_lotes_fecha_corta (sku_base, lote, sku_fc, numero_oc, vencimiento)
  select upper(btrim(r.sku)), upper(btrim(r.lote)), upper(btrim(r.sku)) || 'FC', c.numero_oc, max(r.fecha_vencimiento_cl)
    from registro_recepcion r join asn_cabecera c on c.id = r.asn_id
   where c.numero_oc = btrim(p_numero_oc)
     and coalesce(btrim(r.lote), '') not in ('', 'S/L')
   group by 1, 2, 3, 4
  on conflict (sku_base, lote) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke execute on function public.wms_fecha_corta_desde_oc(text) from public, anon;
grant execute on function public.wms_fecha_corta_desde_oc(text) to authenticated, service_role;

select public.wms_fecha_corta_desde_oc('2250');
select public.wms_fecha_corta_desde_oc('2251');
select public.wms_fecha_corta_desde_oc('2252');

notify pgrst, 'reload schema';
commit;

-- Verificación (solo lectura): deben salir 10 lotes (LKD650 TG2G/TGGG, USA601 THMG/THNG,
-- USA603 TGMG/TGNG/TGVG/TH4G, USA608 TGIG/TGLG)
-- select json_agg(x order by x.sku_base, x.lote) from wms_lotes_fecha_corta x;
-- FIN 139
