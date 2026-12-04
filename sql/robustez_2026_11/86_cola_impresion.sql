-- =====================================================================
-- LUDIPEK WMS · 86 COLA DE IMPRESIÓN DIRECTA A ZEBRA (etiquetas de packing)
--
-- El WMS corre en la nube y no ve las impresoras de la bodega. El PC (o el celular) deja cada etiqueta en
-- wms_cola_zpl (ZPL listo; la tabla antigua wms_cola_impresion no se usa ni se toca) y el AGENTE que corre en el PC de packing la toma y la manda a la Zebra
-- (USB o red, puerto 9100). Sin PDF, sin driver y sin cuadro de impresión.
--   · wms_impresoras: una fila por estación/impresora, con su token (el agente lo usa en vez de una clave).
--   · wms_impresion_encolar / _estaciones / _historial / _reimprimir: para el PC.
--   · wms_impresion_tomar / _resultado: solo para el agente (validan estación + token).
-- Un trabajo tomado y sin respuesta en 2 minutos vuelve a la cola (máximo 3 intentos).
-- Se puede ejecutar más de una vez. Al final muestra el TOKEN de cada estación: péguelo en config.ini del agente.
-- =====================================================================
begin;

create extension if not exists pgcrypto;

create table if not exists public.wms_impresoras (
  estacion       text primary key,
  descripcion    text,
  bodega         text,
  token          uuid not null default gen_random_uuid(),
  activo         boolean not null default true,
  ultimo_latido  timestamptz,
  agente         text,          -- nombre del PC donde corre el agente
  impresora      text,          -- 'USB: ZDesigner ZT231-203dpi ZPL' o 'RED: 192.168.1.50:9100'
  creado_en      timestamptz not null default now()
);

create table if not exists public.wms_cola_zpl (
  id           bigserial primary key,
  estacion     text not null references public.wms_impresoras (estacion) on update cascade,
  tipo         text not null default 'PACKING_BULTOS',
  referencia   text,             -- OV / LPN, para buscar y reimprimir
  etiquetas    integer not null default 1,
  zpl          text not null,
  estado       text not null default 'PENDIENTE' check (estado in ('PENDIENTE', 'TOMADO', 'IMPRESO', 'ERROR', 'ANULADO')),
  intentos     integer not null default 0,
  error        text,
  creado_por   text,
  creado_en    timestamptz not null default now(),
  tomado_en    timestamptz,
  impreso_en   timestamptz
);
create index if not exists ix_cola_zpl_pend on public.wms_cola_zpl (estacion, id) where estado in ('PENDIENTE', 'TOMADO');
create index if not exists ix_cola_zpl_ref on public.wms_cola_zpl (referencia);
create index if not exists ix_cola_zpl_fecha on public.wms_cola_zpl (creado_en desc);

alter table public.wms_impresoras enable row level security;
alter table public.wms_cola_zpl enable row level security;
revoke all on public.wms_impresoras, public.wms_cola_zpl from public, anon, authenticated;
grant select, insert, update, delete on public.wms_impresoras, public.wms_cola_zpl to service_role;
grant usage, select on sequence public.wms_cola_zpl_id_seq to service_role;

-- ---------------------------------------------------------------- PC
-- Estaciones con su estado: en_linea = el agente dio señales en los últimos 90 segundos.
create or replace function public.wms_impresion_estaciones()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'estacion', i.estacion, 'descripcion', i.descripcion, 'bodega', i.bodega,
           'en_linea', coalesce(i.ultimo_latido > now() - interval '90 seconds', false),
           'ultimo_latido', i.ultimo_latido, 'agente', i.agente, 'impresora', i.impresora,
           'pendientes', (select count(*) from wms_cola_zpl c where c.estacion = i.estacion and c.estado in ('PENDIENTE', 'TOMADO')))
         order by i.estacion), '[]'::jsonb)
    from wms_impresoras i where i.activo;
$$;

create or replace function public.wms_impresion_encolar(p_estacion text, p_zpl text, p_referencia text default null,
                                                        p_etiquetas integer default 1, p_tipo text default 'PACKING_BULTOS',
                                                        p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_imp wms_impresoras;
begin
  select * into v_imp from wms_impresoras where estacion = upper(btrim(coalesce(p_estacion, ''))) and activo;
  if v_imp.estacion is null then
    raise exception 'La impresora % no existe o está inactiva', p_estacion;
  end if;
  if coalesce(btrim(p_zpl), '') = '' or position('^XA' in upper(p_zpl)) = 0 then
    raise exception 'La etiqueta no trae ZPL válido';
  end if;
  insert into wms_cola_zpl (estacion, tipo, referencia, etiquetas, zpl, creado_por)
  values (v_imp.estacion, upper(coalesce(nullif(btrim(p_tipo), ''), 'PACKING_BULTOS')), nullif(upper(btrim(coalesce(p_referencia, ''))), ''),
          greatest(coalesce(p_etiquetas, 1), 1), p_zpl, nullif(upper(btrim(coalesce(p_usuario, ''))), ''))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'estacion', v_imp.estacion,
                            'en_linea', coalesce(v_imp.ultimo_latido > now() - interval '90 seconds', false));
end $$;

-- Últimos trabajos (para ver qué salió y reimprimir)
create or replace function public.wms_impresion_historial(p_estacion text default null, p_referencia text default null,
                                                          p_limite integer default 50)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.id desc), '[]'::jsonb) from (
    select c.id, c.estacion, c.tipo, c.referencia, c.etiquetas, c.estado, c.intentos, c.error, c.creado_por,
           c.creado_en, c.impreso_en
      from wms_cola_zpl c
     where (p_estacion is null or c.estacion = upper(btrim(p_estacion)))
       and (p_referencia is null or c.referencia ilike '%' || btrim(p_referencia) || '%')
     order by c.id desc limit greatest(least(coalesce(p_limite, 50), 500), 1)) x;
$$;

create or replace function public.wms_impresion_reimprimir(p_id bigint, p_usuario text default null, p_estacion text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare c wms_cola_zpl;
begin
  select * into c from wms_cola_zpl where id = p_id;
  if c.id is null then raise exception 'Trabajo % no existe', p_id; end if;
  return public.wms_impresion_encolar(coalesce(nullif(btrim(p_estacion), ''), c.estacion), c.zpl, c.referencia, c.etiquetas,
                                      c.tipo, p_usuario);
end $$;

-- ---------------------------------------------------------------- AGENTE (PC de packing)
-- Latido + toma hasta 10 trabajos pendientes. Valida estación y token.
create or replace function public.wms_impresion_tomar(p_estacion text, p_token text, p_agente text default null,
                                                      p_impresora text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_est text := upper(btrim(coalesce(p_estacion, ''))); v_out jsonb;
begin
  update wms_impresoras set ultimo_latido = now(),
         agente = coalesce(nullif(btrim(p_agente), ''), agente), impresora = coalesce(nullif(btrim(p_impresora), ''), impresora)
   where estacion = v_est and activo and token::text = btrim(coalesce(p_token, ''));
  if not found then raise exception 'Estación o token inválido'; end if;

  -- tomado y sin respuesta hace más de 2 minutos: vuelve a la cola (o queda en ERROR al 3er intento)
  update wms_cola_zpl
     set estado = case when intentos >= 3 then 'ERROR' else 'PENDIENTE' end,
         error = case when intentos >= 3 then 'El agente no confirmó la impresión (3 intentos)' else error end
   where estacion = v_est and estado = 'TOMADO' and tomado_en < now() - interval '2 minutes';

  with t as (
    select id from wms_cola_zpl
     where estacion = v_est and estado = 'PENDIENTE' and creado_en > now() - interval '12 hours'
     order by id limit 10 for update skip locked),
  u as (
    update wms_cola_zpl c set estado = 'TOMADO', tomado_en = now(), intentos = c.intentos + 1
      from t where c.id = t.id
    returning c.id, c.zpl, c.referencia, c.etiquetas)
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'zpl', zpl, 'referencia', referencia, 'etiquetas', etiquetas) order by id), '[]'::jsonb)
    into v_out from u;
  -- lo pendiente con más de 12 horas no se imprime solo (evita sorpresas al encender el PC al otro día)
  update wms_cola_zpl set estado = 'ANULADO', error = 'Vencido: más de 12 horas sin imprimir'
   where estacion = v_est and estado = 'PENDIENTE' and creado_en <= now() - interval '12 hours';
  return v_out;
end $$;

create or replace function public.wms_impresion_resultado(p_estacion text, p_token text, p_id bigint, p_ok boolean,
                                                          p_error text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_est text := upper(btrim(coalesce(p_estacion, '')));
begin
  if not exists (select 1 from wms_impresoras where estacion = v_est and activo and token::text = btrim(coalesce(p_token, ''))) then
    raise exception 'Estación o token inválido';
  end if;
  update wms_cola_zpl
     set estado = case when p_ok then 'IMPRESO' when intentos >= 3 then 'ERROR' else 'PENDIENTE' end,
         impreso_en = case when p_ok then now() end,
         error = case when p_ok then null else left(coalesce(p_error, 'Error de impresión'), 300) end
   where id = p_id and estacion = v_est and estado = 'TOMADO';
  return jsonb_build_object('ok', found);
end $$;

revoke execute on function public.wms_impresion_estaciones(), public.wms_impresion_encolar(text, text, text, integer, text, text),
  public.wms_impresion_historial(text, text, integer), public.wms_impresion_reimprimir(bigint, text, text),
  public.wms_impresion_tomar(text, text, text, text), public.wms_impresion_resultado(text, text, bigint, boolean, text)
  from public;
grant execute on function public.wms_impresion_estaciones(), public.wms_impresion_encolar(text, text, text, integer, text, text),
  public.wms_impresion_historial(text, text, integer), public.wms_impresion_reimprimir(bigint, text, text)
  to authenticated, service_role;
-- El agente usa la clave pública (anon) + el token de su estación: solo puede tomar y confirmar SUS trabajos.
grant execute on function public.wms_impresion_tomar(text, text, text, text), public.wms_impresion_resultado(text, text, bigint, boolean, text)
  to anon, authenticated, service_role;

-- Primera impresora: la Zebra ZT231 de packing en Santiago (agregue más filas para otras mesas o bodegas)
insert into public.wms_impresoras (estacion, descripcion, bodega)
values ('PACKING-1', 'Zebra ZT231 · Packing', 'Bodega Santiago')
on conflict (estacion) do nothing;

commit;

-- TOKEN de cada estación: cópielo en config.ini del agente (estacion + token). No es la clave de Supabase.
select estacion, descripcion, token from public.wms_impresoras order by estacion;
-- FIN 86
