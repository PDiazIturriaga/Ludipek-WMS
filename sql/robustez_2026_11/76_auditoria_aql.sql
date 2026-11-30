-- =====================================================================
-- LUDIPEK WMS · 76 AUDITORÍA DE CALIDAD AQL (MIL-STD-105E) DEL STOCK EN RACK
-- Módulo aparte (celular + PC). Basado en el programa "Recepción de Calidad" de Patricio Díaz:
-- mismas tablas de letras y planes (Crítico 0.65 · Mayor 2.5 · Menor 4.0) y nivel Personalizado.
--   · El sistema SORTEA un SKU + lote con stock en rack (más probabilidad a lo recibido en los últimos
--     60 días y a proveedores con rechazos; menos a lo auditado en los últimos 30 días), o el auditor
--     escanea un LPN / ubicación / SKU.
--   · Trae la trazabilidad: proveedor, OC, factura, contenedor, ASN, fecha y LPN de recepción.
--   · Lote AQL = unidades de ese SKU + lote en la bodega (todas las ubicaciones).
--   · RECHAZADO: solo se registra y se avisa por correo (no bloquea stock).
-- Requiere 15 y 46 (destinatarios de correo). Se puede ejecutar más de una vez.
-- =====================================================================
begin;

create table if not exists public.wms_aql_auditorias (
  id              bigserial primary key,
  bodega          text not null,
  estado          text not null default 'EN_CURSO' check (estado in ('EN_CURSO', 'APROBADO', 'RECHAZADO', 'ANULADA')),
  seleccion       text not null default 'SORTEO',        -- SORTEO | MANUAL
  motivo_seleccion text,
  sku             text not null,
  lote            text not null default 'S/L',
  descripcion     text,
  marca           text,
  vencimiento     date,
  ubicacion       text,
  lpn             text,
  lote_unidades   integer not null default 0,            -- tamaño del lote AQL
  nivel           text not null default 'II',
  letra           text,
  muestra         integer,
  ac_critico integer, re_critico integer, ac_mayor integer, re_mayor integer, ac_menor integer, re_menor integer,
  criticos        integer, mayores integer, menores integer,
  defectos        text[] not null default '{}',          -- tipos de defecto encontrados
  resultado_manual text,                                  -- Personalizado: AUTORIZADA | RECHAZADA
  observacion     text,
  trazabilidad    jsonb not null default '{}'::jsonb,
  proveedor       text,
  numero_oc       text,
  contenedor      text,
  auditor         text,
  creado_en       timestamptz not null default now(),
  cerrado_en      timestamptz,
  anulado_motivo  text,
  -- aviso por correo de rechazos (lo envía el programa del PC en segundo plano)
  aviso_estado    text check (aviso_estado in ('PENDIENTE', 'ENVIANDO', 'ENVIADO', 'ERROR')),
  aviso_intentos  integer not null default 0,
  aviso_tomado_en timestamptz,
  aviso_error     text,
  aviso_enviado_a text,
  -- seguimiento del rechazo en el PC
  revisado_por    text, revisado_en timestamptz, accion text
);
create index if not exists ix_aql_bodega_fecha on public.wms_aql_auditorias (bodega, creado_en desc);
create index if not exists ix_aql_sku on public.wms_aql_auditorias (bodega, sku, lote);
create index if not exists ix_aql_aviso on public.wms_aql_auditorias (aviso_estado) where aviso_estado is not null;
alter table public.wms_aql_auditorias enable row level security;
grant select, insert, update, delete on public.wms_aql_auditorias to service_role;
grant usage, select on sequence public.wms_aql_auditorias_id_seq to service_role;

-- ---------------------------------------------------------------- MIL-STD-105E
create or replace function public.wms_aql_lote_txt(p text)
returns text language sql stable as $$
  select public.wms_normalizar_lote(regexp_replace(coalesce(p, ''), '^[[:space:]]+|[[:space:]]+$', '', 'g'));
$$;

create or replace function public.wms_aql_codigo(p_id bigint)
returns text language sql immutable as $$ select 'AQL-' || lpad(p_id::text, 6, '0'); $$;

-- Plan de muestreo: letra, muestra y Ac/Re por tipo de defecto (tabla del programa original)
create or replace function public.wms_aql_plan(p_lote integer, p_nivel text)
returns jsonb language plpgsql immutable as $$
declare
  niveles text[] := array['S-1', 'S-2', 'S-3', 'S-4', 'I', 'II', 'III'];
  idx int := array_position(niveles, upper(btrim(coalesce(p_nivel, 'II'))));
  v_lote int := greatest(coalesce(p_lote, 0), 0);
  letras text[];
  v_letra text;
  t int[];
begin
  if upper(btrim(coalesce(p_nivel, ''))) = 'PERSONALIZADO' then
    return jsonb_build_object('nivel', 'PERSONALIZADO', 'letra', null, 'muestra', null);
  end if;
  if idx is null then raise exception 'WMS: nivel de inspección inválido (%)', p_nivel; end if;
  letras := case
    when v_lote <= 8      then array['A','A','A','A','A','A','B']
    when v_lote <= 15     then array['A','A','A','A','A','B','C']
    when v_lote <= 25     then array['A','A','B','B','B','C','D']
    when v_lote <= 50     then array['A','B','B','C','C','D','E']
    when v_lote <= 90     then array['B','B','C','C','C','E','F']
    when v_lote <= 150    then array['B','B','C','D','D','F','G']
    when v_lote <= 280    then array['B','C','D','E','E','G','H']
    when v_lote <= 500    then array['B','C','D','E','F','H','J']
    when v_lote <= 1200   then array['C','C','E','F','G','J','K']
    when v_lote <= 3200   then array['C','D','E','G','H','K','L']
    when v_lote <= 10000  then array['C','D','F','G','J','L','M']
    when v_lote <= 35000  then array['C','D','F','H','K','M','N']
    when v_lote <= 150000 then array['D','E','G','J','L','N','P']
    when v_lote <= 500000 then array['D','E','G','J','M','P','Q']
    else                       array['D','E','H','K','N','Q','R'] end;
  v_letra := letras[idx];
  -- muestra, Ac crít, Re crít, Ac mayor, Re mayor, Ac menor, Re menor
  t := case v_letra
    when 'A' then array[2,0,1,0,1,0,1]       when 'B' then array[3,0,1,0,1,0,1]
    when 'C' then array[5,0,1,0,1,0,1]       when 'D' then array[8,0,1,0,1,1,2]
    when 'E' then array[13,0,1,1,2,1,2]      when 'F' then array[20,0,1,1,2,2,3]
    when 'G' then array[32,0,1,2,3,3,4]      when 'H' then array[50,0,1,3,4,5,6]
    when 'J' then array[80,1,2,5,6,7,8]      when 'K' then array[125,2,3,7,8,10,11]
    when 'L' then array[200,3,4,10,11,14,15] when 'M' then array[315,5,6,14,15,21,22]
    when 'N' then array[500,7,8,21,22,21,22] when 'P' then array[800,10,11,21,22,21,22]
    when 'Q' then array[1250,14,15,21,22,21,22]
    else array[2000,21,22,21,22,21,22] end;
  return jsonb_build_object('nivel', niveles[idx], 'letra', v_letra, 'muestra', least(t[1], greatest(v_lote, 1)),
                            'ac_critico', t[2], 're_critico', t[3], 'ac_mayor', t[4], 're_mayor', t[5],
                            'ac_menor', t[6], 're_menor', t[7]);
end $$;

-- Trazabilidad: de dónde vino el SKU + lote (o el LPN): proveedor, OC, factura, contenedor, ASN, fecha
create or replace function public.wms_aql_trazabilidad(p_bodega text, p_sku text, p_lote text, p_lpn text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  with rec as (
    select r.lpn, r.sku, public.wms_aql_lote_txt(r.lote) lote, coalesce(r.fecha_recepcion, r.created_at) fecha,
           r.documento_netsuite, r.operador, r.unidades_totales,
           coalesce(nullif(a.proveedor, ''), (select o.proveedor from wms_oc_netsuite o
                                                where o.numero_oc = coalesce(a.numero_oc, r.documento_netsuite) limit 1),
                    (select p.proveedor from wms_pl_contenedores p
                      where upper(p.contenedor) = upper(coalesce(r.contenedor, a.contenedor_referencia)) limit 1)) proveedor,
           coalesce(a.numero_oc, r.documento_netsuite) numero_oc, a.numero_factura factura,
           coalesce(nullif(r.contenedor, ''), a.contenedor_referencia) contenedor, a.codigo_asn,
           (select d.codigo_proveedor from asn_detalle d where d.asn_id = r.asn_id
             and public.wms_normalizar_sku(d.sku) = public.wms_normalizar_sku(r.sku) limit 1) sku_proveedor,
           (p_lpn is not null and upper(r.lpn) = upper(btrim(p_lpn))) es_lpn
      from registro_recepcion r
      left join asn_cabecera a on a.id = r.asn_id
     where (r.bodega = public.wms_bodega_valida(p_bodega) or r.bodega is null)
       and ((p_lpn is not null and upper(r.lpn) = upper(btrim(p_lpn)))
            or (public.wms_normalizar_sku(r.sku) = public.wms_normalizar_sku(p_sku)
                and public.wms_aql_lote_txt(r.lote) = public.wms_aql_lote_txt(p_lote)))
  ),
  ord as (select * from rec order by es_lpn desc, fecha desc nulls last limit 20)
  select jsonb_build_object(
    'principal', (select jsonb_build_object('proveedor', proveedor, 'numero_oc', numero_oc, 'factura', factura,
                          'contenedor', contenedor, 'asn', codigo_asn, 'fecha_recepcion', fecha, 'lpn_recepcion', lpn,
                          'recibido_por', operador, 'sku_proveedor', sku_proveedor) from ord limit 1),
    'recepciones', coalesce((select jsonb_agg(jsonb_build_object('lpn', lpn, 'fecha', fecha, 'proveedor', proveedor,
                          'numero_oc', numero_oc, 'contenedor', contenedor, 'unidades', unidades_totales)) from ord), '[]'::jsonb),
    'pallets_recibidos', (select count(*) from rec));
$$;

-- Crea la auditoría (uso interno de sortear / iniciar)
create or replace function public.wms_aql_crear(p_bodega text, p_sku text, p_lote text, p_ubicacion text, p_lpn text,
                                                p_seleccion text, p_motivo text, p_nivel text, p_usuario text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_bod text := public.wms_bodega_valida(p_bodega);
  v_sku text := public.wms_normalizar_sku(p_sku);
  v_lote text := public.wms_aql_lote_txt(p_lote);
  v_unid int; v_venc date; v_plan jsonb; v_traz jsonb; v_id bigint;
  m record;
begin
  select coalesce(sum(i.cantidad_unidades), 0),
         min(coalesce(i.fecha_vencimiento, public.wms_fecha_desde_texto(i.fecha_vencimiento_cl)))
    into v_unid, v_venc
    from bodega_inventario_ubicacion i
   where i.bodega = v_bod and public.wms_normalizar_sku(i.sku) = v_sku and public.wms_aql_lote_txt(i.lote) = v_lote
     and coalesce(i.cantidad_unidades, 0) > 0;
  if v_unid <= 0 then raise exception 'WMS: % lote % no tiene stock en %', v_sku, v_lote, v_bod; end if;
  select x.descripcion, x.marca into m from maestra_sku x where upper(x.sku) = v_sku order by x.activo desc nulls last limit 1;
  v_plan := public.wms_aql_plan(v_unid, coalesce(nullif(p_nivel, ''), 'II'));
  v_traz := public.wms_aql_trazabilidad(v_bod, v_sku, v_lote, p_lpn);
  insert into wms_aql_auditorias (bodega, seleccion, motivo_seleccion, sku, lote, descripcion, marca, vencimiento, ubicacion, lpn,
                                  lote_unidades, nivel, letra, muestra, ac_critico, re_critico, ac_mayor, re_mayor, ac_menor, re_menor,
                                  trazabilidad, proveedor, numero_oc, contenedor, auditor)
  values (v_bod, p_seleccion, p_motivo, v_sku, v_lote, m.descripcion, m.marca, v_venc, nullif(upper(btrim(coalesce(p_ubicacion, ''))), ''),
          nullif(upper(btrim(coalesce(p_lpn, ''))), ''), v_unid, v_plan->>'nivel', v_plan->>'letra', (v_plan->>'muestra')::int,
          (v_plan->>'ac_critico')::int, (v_plan->>'re_critico')::int, (v_plan->>'ac_mayor')::int, (v_plan->>'re_mayor')::int,
          (v_plan->>'ac_menor')::int, (v_plan->>'re_menor')::int,
          v_traz, v_traz->'principal'->>'proveedor', v_traz->'principal'->>'numero_oc', v_traz->'principal'->>'contenedor',
          nullif(upper(btrim(coalesce(p_usuario, ''))), ''))
  returning id into v_id;
  return public.wms_aql_detalle(v_id);
end $$;

create or replace function public.wms_aql_detalle(p_id bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select to_jsonb(a) || jsonb_build_object('codigo', public.wms_aql_codigo(a.id)) from wms_aql_auditorias a where a.id = p_id;
$$;

-- Sorteo ponderado (Efraimidis-Spirakis): más peso a lo recibido hace poco y a proveedores con rechazos,
-- menos a lo auditado en los últimos 30 días. Luego elige al azar una ubicación de rack de ese SKU + lote.
create or replace function public.wms_aql_sortear(p_bodega text, p_usuario text default null, p_nivel text default 'II')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_bod text := public.wms_bodega_valida(p_bodega);
  v_usr text := public.wms_contexto(p_usuario, 'RF');
  c record; u record;
  v_motivo text;
begin
  with stock as (
    select public.wms_normalizar_sku(i.sku) sku, public.wms_aql_lote_txt(i.lote) lote, sum(i.cantidad_unidades) un
      from bodega_inventario_ubicacion i
     where i.bodega = v_bod and coalesce(i.cantidad_unidades, 0) > 0
       and upper(btrim(i.codigo_ubicacion)) ~ '^[A-Z]-[0-9]{2}-[0-9]{2}$'
     group by 1, 2
  ),
  info as (
    select s.*,
           (select max(coalesce(r.fecha_recepcion, r.created_at)) from registro_recepcion r
             where public.wms_normalizar_sku(r.sku) = s.sku and public.wms_aql_lote_txt(r.lote) = s.lote) recibido,
           (select coalesce(nullif(a.proveedor, ''), o.proveedor)
              from registro_recepcion r left join asn_cabecera a on a.id = r.asn_id
              left join wms_oc_netsuite o on o.numero_oc = coalesce(a.numero_oc, r.documento_netsuite)
             where public.wms_normalizar_sku(r.sku) = s.sku and public.wms_aql_lote_txt(r.lote) = s.lote
             order by coalesce(r.fecha_recepcion, r.created_at) desc nulls last limit 1) proveedor,
           exists (select 1 from wms_aql_auditorias x where x.bodega = v_bod and x.sku = s.sku and x.lote = s.lote
                    and x.estado <> 'ANULADA' and x.creado_en > now() - interval '30 days') auditado
      from stock s
  ),
  pesos as (
    select i.*,
           coalesce((select count(*) from wms_aql_auditorias x where x.bodega = v_bod and x.estado = 'RECHAZADO'
                      and x.proveedor = i.proveedor and x.creado_en > now() - interval '180 days'), 0) rechazos,
           (1.0 + case when i.recibido > now() - interval '60 days' then 3 else 0 end
                + least(2 * coalesce((select count(*) from wms_aql_auditorias x where x.bodega = v_bod and x.estado = 'RECHAZADO'
                                        and x.proveedor = i.proveedor and x.creado_en > now() - interval '180 days'), 0), 6))
           * case when i.auditado then 0.15 else 1 end peso
      from info i
  )
  select * into c from pesos order by ln(random()) / peso desc limit 1;
  if not found then raise exception 'WMS: no hay stock en rack para sortear en %', v_bod; end if;

  select i.codigo_ubicacion, i.lpn into u
    from bodega_inventario_ubicacion i
   where i.bodega = v_bod and public.wms_normalizar_sku(i.sku) = c.sku and public.wms_aql_lote_txt(i.lote) = c.lote
     and coalesce(i.cantidad_unidades, 0) > 0 and upper(btrim(i.codigo_ubicacion)) ~ '^[A-Z]-[0-9]{2}-[0-9]{2}$'
   order by random() limit 1;

  v_motivo := concat_ws(' · ', 'Sorteo',
    case when c.recibido > now() - interval '60 days'
         then 'recibido hace ' || greatest(extract(day from now() - c.recibido)::int, 0) || ' días' end,
    case when c.rechazos > 0 then 'proveedor con ' || c.rechazos || ' rechazo(s) en 180 días' end,
    case when c.auditado then 'ya auditado este mes' end);
  return public.wms_aql_crear(v_bod, c.sku, c.lote, u.codigo_ubicacion, u.lpn, 'SORTEO', v_motivo, p_nivel, v_usr);
end $$;

-- Auditoría elegida por el auditor: escanea un LPN, una ubicación o un SKU (con lote opcional)
create or replace function public.wms_aql_iniciar(p_bodega text, p_codigo text, p_lote text default null,
                                                  p_usuario text default null, p_nivel text default 'II')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_bod text := public.wms_bodega_valida(p_bodega);
  v_usr text := public.wms_contexto(p_usuario, 'RF');
  v_cod text := upper(btrim(coalesce(p_codigo, '')));
  r record;
begin
  if v_cod = '' then raise exception 'WMS: escanee un LPN, una ubicación o un SKU'; end if;
  -- 1) LPN
  select i.sku, i.lote, i.codigo_ubicacion, i.lpn into r from bodega_inventario_ubicacion i
   where i.bodega = v_bod and upper(i.lpn) = v_cod and coalesce(i.cantidad_unidades, 0) > 0
   order by i.cantidad_unidades desc limit 1;
  -- 2) Ubicación
  if not found then
    select i.sku, i.lote, i.codigo_ubicacion, i.lpn into r from bodega_inventario_ubicacion i
     where i.bodega = v_bod and upper(btrim(i.codigo_ubicacion)) = v_cod and coalesce(i.cantidad_unidades, 0) > 0
     order by random() limit 1;
  end if;
  -- 3) SKU o código de barras (+ lote si viene)
  if not found then
    select i.sku, i.lote, i.codigo_ubicacion, i.lpn into r from bodega_inventario_ubicacion i
     where i.bodega = v_bod and coalesce(i.cantidad_unidades, 0) > 0
       and public.wms_normalizar_sku(i.sku) = coalesce((select upper(x.sku) from maestra_sku x
                                                         where upper(x.sku) = public.wms_normalizar_sku(v_cod)
                                                            or btrim(x.codigo_barras) = v_cod limit 1), public.wms_normalizar_sku(v_cod))
       and (coalesce(btrim(p_lote), '') = '' or public.wms_aql_lote_txt(i.lote) = public.wms_aql_lote_txt(p_lote))
     order by (upper(btrim(i.codigo_ubicacion)) ~ '^[A-Z]-[0-9]{2}-[0-9]{2}$') desc, random() limit 1;
  end if;
  if not found then raise exception 'WMS: % no tiene stock en %', v_cod, v_bod; end if;
  return public.wms_aql_crear(v_bod, r.sku, r.lote, r.codigo_ubicacion, r.lpn, 'MANUAL', 'Elegido por el auditor: ' || v_cod,
                              p_nivel, v_usr);
end $$;

-- Cambiar el nivel de inspección (recalcula la muestra). Personalizado: muestra manual.
create or replace function public.wms_aql_cambiar_nivel(p_id bigint, p_nivel text, p_muestra integer default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a record; v_plan jsonb;
begin
  select * into a from wms_aql_auditorias where id = p_id and estado = 'EN_CURSO' for update;
  if not found then raise exception 'WMS: la auditoría no está en curso'; end if;
  v_plan := public.wms_aql_plan(a.lote_unidades, p_nivel);
  update wms_aql_auditorias
     set nivel = v_plan->>'nivel', letra = v_plan->>'letra',
         muestra = case when v_plan->>'nivel' = 'PERSONALIZADO' then nullif(greatest(coalesce(p_muestra, 0), 0), 0)
                        else (v_plan->>'muestra')::int end,
         ac_critico = (v_plan->>'ac_critico')::int, re_critico = (v_plan->>'re_critico')::int,
         ac_mayor = (v_plan->>'ac_mayor')::int, re_mayor = (v_plan->>'re_mayor')::int,
         ac_menor = (v_plan->>'ac_menor')::int, re_menor = (v_plan->>'re_menor')::int
   where id = p_id;
  return public.wms_aql_detalle(p_id);
end $$;

-- Registrar el resultado. APROBADO / RECHAZADO según Ac/Re (o el resultado manual en Personalizado).
create or replace function public.wms_aql_registrar(p_id bigint, p_criticos integer, p_mayores integer, p_menores integer,
                                                    p_defectos text[] default '{}', p_observacion text default null,
                                                    p_resultado_manual text default null, p_muestra integer default null,
                                                    p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.wms_contexto(p_usuario, 'RF');
  a record;
  v_c int := greatest(coalesce(p_criticos, 0), 0);
  v_ma int := greatest(coalesce(p_mayores, 0), 0);
  v_me int := greatest(coalesce(p_menores, 0), 0);
  v_estado text; v_man text := upper(btrim(coalesce(p_resultado_manual, '')));
  v_muestra int;
begin
  select * into a from wms_aql_auditorias where id = p_id for update;
  if not found or a.estado <> 'EN_CURSO' then raise exception 'WMS: la auditoría no está en curso'; end if;
  v_muestra := case when a.nivel = 'PERSONALIZADO' then coalesce(nullif(p_muestra, 0), a.muestra) else a.muestra end;
  if coalesce(v_muestra, 0) <= 0 then raise exception 'WMS: indique la muestra revisada'; end if;
  if v_c + v_ma + v_me > 0 and coalesce(array_length(p_defectos, 1), 0) = 0 and coalesce(btrim(p_observacion), '') = '' then
    raise exception 'WMS: indique qué defectos encontró (tipo u observación)';
  end if;
  if a.nivel = 'PERSONALIZADO' then
    if v_man not in ('AUTORIZADA', 'RECHAZADA') then raise exception 'WMS: indique si la muestra quedó Autorizada o Rechazada'; end if;
    v_estado := case when v_man = 'RECHAZADA' then 'RECHAZADO' else 'APROBADO' end;
  else
    v_estado := case when v_c >= a.re_critico or v_ma >= a.re_mayor or v_me >= a.re_menor then 'RECHAZADO' else 'APROBADO' end;
  end if;
  update wms_aql_auditorias
     set estado = v_estado, criticos = v_c, mayores = v_ma, menores = v_me, muestra = v_muestra,
         defectos = coalesce(p_defectos, '{}'), observacion = nullif(btrim(coalesce(p_observacion, '')), ''),
         resultado_manual = nullif(v_man, ''), auditor = coalesce(v_usr, auditor), cerrado_en = now(),
         aviso_estado = case when v_estado = 'RECHAZADO' then 'PENDIENTE' end
   where id = p_id;
  return public.wms_aql_detalle(p_id);
end $$;

create or replace function public.wms_aql_anular(p_id bigint, p_motivo text, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_usr text := public.wms_contexto(p_usuario, 'RF');
begin
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'WMS: indique el motivo de la anulación'; end if;
  update wms_aql_auditorias set estado = 'ANULADA', anulado_motivo = btrim(p_motivo) || ' (' || coalesce(v_usr, '') || ')',
         cerrado_en = now()
   where id = p_id and estado = 'EN_CURSO';
  if not found then raise exception 'WMS: solo se anula una auditoría en curso'; end if;
  return public.wms_aql_detalle(p_id);
end $$;

-- Celular: auditorías en curso del usuario + las cerradas de hoy
create or replace function public.wms_aql_mis_auditorias(p_bodega text, p_usuario text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(public.wms_aql_detalle(a.id) order by (a.estado = 'EN_CURSO') desc, a.id desc), '[]'::jsonb)
    from wms_aql_auditorias a
   where a.bodega = public.wms_bodega_valida(p_bodega)
     and upper(coalesce(a.auditor, '')) = upper(coalesce(public.wms_usuario_efectivo(p_usuario), ''))
     and (a.estado = 'EN_CURSO' or (a.creado_en at time zone 'America/Santiago')::date = (now() at time zone 'America/Santiago')::date);
$$;

-- ---------------------------------------------------------------- PC
create or replace function public.wms_aql_lista(p_bodega text, p_desde date, p_hasta date)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(a) || jsonb_build_object('codigo', public.wms_aql_codigo(a.id)) order by a.id desc), '[]'::jsonb)
    from wms_aql_auditorias a
   where a.bodega = public.wms_bodega_valida(p_bodega)
     and (a.creado_en at time zone 'America/Santiago')::date between p_desde and p_hasta;
$$;

create or replace function public.wms_aql_resumen(p_bodega text, p_desde date, p_hasta date)
returns jsonb language sql stable security definer set search_path = public as $$
  with a as (select * from wms_aql_auditorias
              where bodega = public.wms_bodega_valida(p_bodega) and estado in ('APROBADO', 'RECHAZADO')
                and (creado_en at time zone 'America/Santiago')::date between p_desde and p_hasta)
  select jsonb_build_object(
    'total', (select count(*) from a),
    'aprobadas', (select count(*) from a where estado = 'APROBADO'),
    'rechazadas', (select count(*) from a where estado = 'RECHAZADO'),
    'unidades_revisadas', (select coalesce(sum(muestra), 0) from a),
    'defectos', (select jsonb_build_object('criticos', coalesce(sum(criticos), 0), 'mayores', coalesce(sum(mayores), 0),
                                           'menores', coalesce(sum(menores), 0)) from a),
    'rechazos_sin_revisar', (select count(*) from a where estado = 'RECHAZADO' and revisado_en is null),
    'proveedores', coalesce((select jsonb_agg(x order by (x->>'rechazadas')::int desc, (x->>'auditorias')::int desc) from (
        select jsonb_build_object('proveedor', coalesce(proveedor, 'SIN TRAZABILIDAD'), 'auditorias', count(*),
               'rechazadas', count(*) filter (where estado = 'RECHAZADO'),
               'pct_rechazo', round(count(*) filter (where estado = 'RECHAZADO')::numeric / count(*), 4),
               'criticos', sum(criticos), 'mayores', sum(mayores), 'menores', sum(menores),
               'unidades_revisadas', sum(muestra)) x
          from a group by coalesce(proveedor, 'SIN TRAZABILIDAD')) q), '[]'::jsonb),
    'tipos_defecto', coalesce((select jsonb_agg(jsonb_build_object('tipo', t, 'veces', n) order by n desc) from (
        select unnest(defectos) t, count(*) n from a group by 1) d), '[]'::jsonb));
$$;

create or replace function public.wms_aql_marcar_revisado(p_id bigint, p_accion text, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_usr text := public.wms_contexto(p_usuario, 'PC');
begin
  if coalesce(btrim(p_accion), '') = '' then raise exception 'WMS: indique la acción tomada con el rechazo'; end if;
  update wms_aql_auditorias set revisado_por = v_usr, revisado_en = now(), accion = btrim(p_accion)
   where id = p_id and estado = 'RECHAZADO';
  if not found then raise exception 'WMS: solo se revisan auditorías rechazadas'; end if;
  return public.wms_aql_detalle(p_id);
end $$;

-- Cola de avisos por correo (la toma el programa del PC cada minuto, igual que los reportes de recepción)
create or replace function public.wms_aql_aviso_tomar(p_equipo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a record;
begin
  update wms_aql_auditorias set aviso_estado = 'PENDIENTE'
   where aviso_estado = 'ENVIANDO' and aviso_tomado_en < now() - interval '15 minutes';
  if not exists (select 1 from wms_destinatarios_reportes where tipo = 'CALIDAD_AQL' and activo) then return null; end if;
  select * into a from wms_aql_auditorias
   where aviso_estado = 'PENDIENTE' or (aviso_estado = 'ERROR' and aviso_intentos < 5 and aviso_tomado_en < now() - interval '10 minutes')
   order by id limit 1 for update skip locked;
  if not found then return null; end if;
  update wms_aql_auditorias set aviso_estado = 'ENVIANDO', aviso_tomado_en = now(), aviso_intentos = aviso_intentos + 1
   where id = a.id;
  return public.wms_aql_detalle(a.id) || jsonb_build_object('destinatarios',
           (select coalesce(jsonb_agg(correo), '[]'::jsonb) from wms_destinatarios_reportes where tipo = 'CALIDAD_AQL' and activo));
end $$;

create or replace function public.wms_aql_aviso_marcar(p_id bigint, p_ok boolean, p_error text default null, p_enviado_a text default null)
returns void language sql security definer set search_path = public as $$
  update wms_aql_auditorias
     set aviso_estado = case when p_ok then 'ENVIADO' else 'ERROR' end,
         aviso_error = case when p_ok then null else left(p_error, 400) end,
         aviso_enviado_a = case when p_ok then p_enviado_a else aviso_enviado_a end
   where id = p_id;
$$;

-- ---------------------------------------------------------------- permisos
grant execute on function
  public.wms_aql_lote_txt(text), public.wms_aql_codigo(bigint), public.wms_aql_plan(integer, text),
  public.wms_aql_detalle(bigint), public.wms_aql_sortear(text, text, text), public.wms_aql_iniciar(text, text, text, text, text),
  public.wms_aql_cambiar_nivel(bigint, text, integer),
  public.wms_aql_registrar(bigint, integer, integer, integer, text[], text, text, integer, text),
  public.wms_aql_anular(bigint, text, text), public.wms_aql_mis_auditorias(text, text)
  to anon, authenticated, service_role;
revoke execute on function
  public.wms_aql_crear(text, text, text, text, text, text, text, text, text),
  public.wms_aql_trazabilidad(text, text, text, text), public.wms_aql_lista(text, date, date), public.wms_aql_resumen(text, date, date),
  public.wms_aql_marcar_revisado(bigint, text, text), public.wms_aql_aviso_tomar(text), public.wms_aql_aviso_marcar(bigint, boolean, text, text)
  from public, anon, authenticated;
grant execute on function
  public.wms_aql_crear(text, text, text, text, text, text, text, text, text),
  public.wms_aql_trazabilidad(text, text, text, text), public.wms_aql_lista(text, date, date), public.wms_aql_resumen(text, date, date),
  public.wms_aql_marcar_revisado(bigint, text, text), public.wms_aql_aviso_tomar(text), public.wms_aql_aviso_marcar(bigint, boolean, text, text)
  to service_role;

do $$
begin
  if to_regclass('public.wms_modulos_app') is not null then
    insert into public.wms_modulos_app (codigo, plataforma, nombre, descripcion, orden, indice_app, reemplaza, activo) values
      ('APP_CALIDAD_AQL', 'RF', 'Auditoría de calidad AQL', 'MIL-STD-105E sobre stock en rack (app 2026.11.30.6)', 180, 17, '{}', true),
      ('PC_CALIDAD_AQL', 'PC', 'Calidad AQL', 'Historial, PDF, indicadores por proveedor y avisos de rechazo', 57, null, '{}', true)
    on conflict (codigo) do update set indice_app = excluded.indice_app, descripcion = excluded.descripcion, nombre = excluded.nombre;
  end if;
  if to_regclass('public.wms_perfiles_usuario') is not null then
    update public.wms_perfiles_usuario set modulos_rf = array_append(modulos_rf, 'APP_CALIDAD_AQL')
     where codigo in ('ADMINISTRADOR', 'JEFE_OPERACIONES', 'SUPERVISOR', 'INVENTARIO', 'CALIDAD')
       and not ('APP_CALIDAD_AQL' = any(modulos_rf));
    update public.wms_perfiles_usuario set modulos_pc = array_append(modulos_pc, 'PC_CALIDAD_AQL')
     where codigo in ('ADMINISTRADOR', 'JEFE_OPERACIONES', 'SUPERVISOR', 'CALIDAD')
       and not ('PC_CALIDAD_AQL' = any(modulos_pc));
  end if;
end $$;

commit;
-- FIN 76
