-- =====================================================================
-- LUDIPEK WMS · 87 ETIQUETAS DE BULTOS DIRECTO A LA ZEBRA DESDE EL CELULAR Y EL PC
--
-- Requiere 86 (cola de impresión). Este script:
--   · wms_zpl_packing_bultos: arma en la base el ZPL 10x15 (203 dpi) de las etiquetas de bultos/pallets:
--     el celular y el PC imprimen exactamente la misma etiqueta.
--   · wms_impresion_packing: la llama el celular al cerrar el packing (y el PC con «Etiquetas de bultos»).
--     Elige la Zebra en línea (por mesa si se configuró) y encola. Si no hay ninguna en línea devuelve
--     encolado = false y la app imprime el PDF como antes. Recibe datos, NO ZPL: con la clave pública
--     nadie puede mandar comandos a la impresora.
--   · wms_impresoras.mesas: mesas de packing que atiende cada impresora (vacío = todas).
--   · wms_impresion_estacion_estado: para la página «Estación de impresión» (contadores e historial).
--   · wms_impresion_vinculo: token de la estación para el enlace que arma el PC (solo PC con sesión).
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

alter table public.wms_impresoras add column if not exists mesas text[] not null default '{}';

create or replace function public.wms_zpl_txt(p text, p_largo integer)
returns text language sql immutable as $$
  select left(btrim(regexp_replace(upper(regexp_replace(coalesce(p, ''), '[\^~\\]', ' ', 'g')), '\s+', ' ', 'g')), p_largo);
$$;

-- Mayor alto de letra (fuente 0 de Zebra) con el que el texto cabe en una línea de 'p_ancho' puntos
create or replace function public.wms_zpl_alto(p_texto text, p_ancho integer, p_alturas integer[])
returns integer language sql immutable as $$
  select coalesce((select h from unnest(p_alturas) with ordinality a(h, i)
                    where greatest(length(coalesce(p_texto, '')), 1) * h * 0.88 * 0.56 <= p_ancho order by i limit 1),
                  p_alturas[array_upper(p_alturas, 1)]);
$$;

create or replace function public.wms_zpl_packing_bultos(p_lpn text, p_ov text, p_cliente text, p_comuna text,
                                                         p_tipo text default 'BULTO', p_total integer default 1,
                                                         p_fecha text default null)
returns text language plpgsql stable set search_path = public as $$
declare
  v_lpn text := coalesce(nullif(public.wms_zpl_txt(split_part(coalesce(p_lpn, ''), ' (', 1), 40), ''), 'S/LPN');
  v_ov text := coalesce(nullif(public.wms_zpl_txt(p_ov, 30), ''), 'S/OV');
  v_cli text := coalesce(nullif(public.wms_zpl_txt(p_cliente, 70), ''), 'SIN CLIENTE');
  v_com text := coalesce(nullif(public.wms_zpl_txt(p_comuna, 32), ''), 'POR CONFIRMAR');
  v_tipo text := coalesce(nullif(public.wms_zpl_txt(p_tipo, 12), ''), 'BULTO');
  v_total int := greatest(1, least(coalesce(p_total, 1), 200));
  v_fecha text := public.wms_zpl_txt(coalesce(p_fecha, to_char(now() at time zone 'America/Santiago', 'DD-MM-YYYY HH24:MI')), 20);
  v_ovt text; v_out text := ''; n int; lpn_b text; pie text; h_lpn int; h_ov int; h_cli int; h_com int; h_pie int;
begin
  v_ovt := case when v_ov like 'OV%' or v_ov like 'OT%' then v_ov else 'OV ' || v_ov end;
  h_ov := public.wms_zpl_alto(v_ovt, 700, array[100, 88, 76, 64]);
  h_cli := case when length(v_cli) <= 24 then 52 else 42 end;
  h_com := public.wms_zpl_alto(v_com, 707, array[64, 56, 48, 40]);
  for n in 1..v_total loop
    lpn_b := case when v_total > 1 then v_lpn || '-B' || n else v_lpn end;
    pie := v_tipo || ' ' || n || ' DE ' || v_total;
    h_lpn := public.wms_zpl_alto(lpn_b, 739, array[72, 62, 54, 46, 40]);
    h_pie := public.wms_zpl_alto(pie, 690, array[112, 100, 88, 76]);
    v_out := v_out || concat_ws(E'\n',
      '^XA', '^CI28', '^PW799', '^LL1209', '^LH0,0', '^PON', '^MMT',
      '^FO10,10^GB779,1189,4^FS',
      format('^FO30,30^A0N,%s,%s^FB739,1,0,L^FD%s^FS', h_lpn, floor(h_lpn * .88)::int, lpn_b),
      format('^FO30,118^A0N,28,26^FDFECHA PACKING: %s^FS', v_fecha),
      '^FO10,160^GB779,0,3^FS',
      '^FO30,180^GB739,130,3^FS',
      format('^FO30,%s^A0N,%s,%s^FB739,1,0,C^FD%s^FS', 245 - h_ov / 2 + 6, h_ov, floor(h_ov * .88)::int, v_ovt),
      '^FO30,328^GB739,174,3^FS',
      '^FO48,342^A0N,26,24^FDCLIENTE / DESTINO:^FS',
      format('^FO48,382^A0N,%s,%s^FB703,2,4,L^FD%s^FS', h_cli, floor(h_cli * .88)::int, v_cli),
      '^FO30,520^GB739,132,3^FS',
      '^FO48,534^A0N,26,24^FDCOMUNA DE DESPACHO:^FS',
      format('^FO48,572^A0N,%s,%s^FB703,1,0,L^FD%s^FS', h_com, floor(h_com * .88)::int, v_com),
      format('^FO264,676^BQN,2,9^FDMA,%s|OV:%s|%s:%s/%s^FS', lpn_b, v_ov, v_tipo, n, v_total),
      '^FO24,975^GB751,210,210^FS',
      format('^FO24,%s^A0N,%s,%s^FB751,1,0,C^FR^FD%s^FS', 1080 - h_pie / 2 + 8, h_pie, floor(h_pie * .88)::int, pie),
      '^PQ1,0,1,Y', '^XZ') || E'\n';
  end loop;
  return v_out;
end $$;

-- Encola las etiquetas de una OV en la Zebra que corresponda. Celular (anon) y PC.
create or replace function public.wms_impresion_packing(p_ov text, p_lpn text, p_cliente text, p_comuna text,
                                                        p_tipo text default 'BULTO', p_bultos integer default 1,
                                                        p_mesa text default null, p_estacion text default null,
                                                        p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_est text; v_res jsonb; v_hay boolean; v_en_linea boolean;
begin
  select exists (select 1 from wms_impresoras where activo),
         exists (select 1 from wms_impresoras where activo and ultimo_latido > now() - interval '90 seconds')
    into v_hay, v_en_linea;
  select i.estacion into v_est
    from wms_impresoras i
   where i.activo and i.ultimo_latido > now() - interval '90 seconds'
     and (p_estacion is null or i.estacion = upper(btrim(p_estacion)))
     and (cardinality(i.mesas) = 0 or upper(btrim(coalesce(p_mesa, ''))) = any(i.mesas))
   order by (upper(btrim(coalesce(p_mesa, ''))) = any(i.mesas)) desc, i.ultimo_latido desc
   limit 1;
  if v_est is null then
    return jsonb_build_object('encolado', false,
      'motivo', case when not v_hay then 'No hay impresoras configuradas'
                     when v_en_linea then 'Ninguna Zebra encendida atiende la ' || coalesce(upper(btrim(p_mesa)), 'mesa')
                     else 'La Zebra de packing no está encendida (estación de impresión apagada)' end);
  end if;
  v_res := public.wms_impresion_encolar(v_est,
             public.wms_zpl_packing_bultos(p_lpn, p_ov, p_cliente, p_comuna, p_tipo, p_bultos),
             p_ov, greatest(1, least(coalesce(p_bultos, 1), 200)), 'PACKING_BULTOS', p_usuario);
  return v_res || jsonb_build_object('encolado', true);
end $$;

-- Para la página «Estación de impresión»: contadores del día y últimos trabajos (valida token)
create or replace function public.wms_impresion_estacion_estado(p_estacion text, p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_est text := upper(btrim(coalesce(p_estacion, ''))); v_desc text;
begin
  select descripcion into v_desc from wms_impresoras
   where estacion = v_est and activo and token::text = btrim(coalesce(p_token, ''));
  if not found then raise exception 'Estación o token inválido'; end if;
  return jsonb_build_object(
    'estacion', v_est, 'descripcion', v_desc,
    'pendientes', (select count(*) from wms_cola_zpl where estacion = v_est and estado in ('PENDIENTE', 'TOMADO')),
    'hoy_trabajos', (select count(*) from wms_cola_zpl where estacion = v_est and estado = 'IMPRESO'
                       and impreso_en >= date_trunc('day', now() at time zone 'America/Santiago') at time zone 'America/Santiago'),
    'hoy_etiquetas', (select coalesce(sum(etiquetas), 0) from wms_cola_zpl where estacion = v_est and estado = 'IMPRESO'
                        and impreso_en >= date_trunc('day', now() at time zone 'America/Santiago') at time zone 'America/Santiago'),
    'ultimos', coalesce((select jsonb_agg(to_jsonb(x) order by x.id desc) from (
        select id, referencia, etiquetas, estado, error, creado_por, creado_en, impreso_en
          from wms_cola_zpl where estacion = v_est order by id desc limit 15) x), '[]'::jsonb));
end $$;

revoke execute on function public.wms_zpl_packing_bultos(text, text, text, text, text, integer, text),
  public.wms_impresion_packing(text, text, text, text, text, integer, text, text, text),
  public.wms_impresion_estacion_estado(text, text) from public;
grant execute on function public.wms_zpl_txt(text, integer), public.wms_zpl_alto(text, integer, integer[]) to anon, authenticated, service_role;
grant execute on function public.wms_zpl_packing_bultos(text, text, text, text, text, integer, text) to authenticated, service_role;
grant execute on function public.wms_impresion_packing(text, text, text, text, text, integer, text, text, text),
  public.wms_impresion_estacion_estado(text, text) to anon, authenticated, service_role;

-- Token de una estación para armar el enlace de la «Estación de impresión». Solo PC con sesión válida o llave maestra.
create or replace function public.wms_impresion_vinculo(p_estacion text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_rol text := coalesce(nullif(current_setting('request.jwt.claim.role', true), ''),
                         nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role', '');
  v_imp wms_impresoras;
begin
  if v_rol <> 'service_role' and not coalesce(public.wms_pc_autorizado(), false) then
    raise exception 'Solo se puede abrir la estación desde el PC con sesión iniciada';
  end if;
  select * into v_imp from wms_impresoras where estacion = upper(btrim(coalesce(p_estacion, ''))) and activo;
  if v_imp.estacion is null then raise exception 'La impresora % no existe o está inactiva', p_estacion; end if;
  return jsonb_build_object('estacion', v_imp.estacion, 'descripcion', v_imp.descripcion, 'token', v_imp.token);
end $$;
revoke execute on function public.wms_impresion_vinculo(text) from public, anon;
grant execute on function public.wms_impresion_vinculo(text) to authenticated, service_role;

commit;
-- FIN 87
