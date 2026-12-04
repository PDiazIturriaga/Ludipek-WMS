-- =====================================================================
-- LUDIPEK WMS · 88 ETIQUETA DE CONTENIDO DE PALLET DIRECTO A LA ZEBRA AL CERRARLO
--
-- Requiere 86 y 87. Al cerrar cada pallet de una OT (picking de OT con pallets o packing de traslados) el
-- celular llama a wms_impresion_pallet y sale en la Zebra una etiqueta 10x15 con:
--   LPN real del pallet (texto + QR), OT, destino, N° de pallet, totales y la lista de SKU con lote,
--   vencimiento, cajas y unidades. Si no caben, sigue en una segunda etiqueta (HOJA 2 DE 2...).
-- Recibe datos (no ZPL): la base arma la etiqueta. Si no hay Zebra encendida devuelve encolado = false y la
-- app imprime el PDF de siempre.
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

-- Estación que atiende la mesa (o la indicada) y que está encendida
create or replace function public.wms_impresion_elegir(p_mesa text default null, p_estacion text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  with e as (
    select i.estacion from wms_impresoras i
     where i.activo and i.ultimo_latido > now() - interval '90 seconds'
       and (p_estacion is null or i.estacion = upper(btrim(p_estacion)))
       and (cardinality(i.mesas) = 0 or upper(btrim(coalesce(p_mesa, ''))) = any(i.mesas))
     order by (upper(btrim(coalesce(p_mesa, ''))) = any(i.mesas)) desc, i.ultimo_latido desc limit 1)
  select case
    when exists (select 1 from e) then jsonb_build_object('estacion', (select estacion from e))
    when not exists (select 1 from wms_impresoras where activo) then jsonb_build_object('motivo', 'No hay impresoras configuradas')
    when exists (select 1 from wms_impresoras where activo and ultimo_latido > now() - interval '90 seconds')
      then jsonb_build_object('motivo', 'Ninguna Zebra encendida atiende la ' || coalesce(upper(btrim(p_mesa)), 'mesa'))
    else jsonb_build_object('motivo', 'La Zebra de packing no está encendida (estación de impresión apagada)') end;
$$;

-- p_lineas = [{"sku","descripcion","lote","fecha_vencimiento_cl","cajas","unidades_totales"}]
create or replace function public.wms_zpl_pallet_contenido(p_lpn text, p_ot text, p_destino text, p_numero integer,
                                                           p_lineas jsonb, p_fecha text default null)
returns text language plpgsql stable set search_path = public as $$
declare
  c_filas constant int := 11;                       -- líneas de SKU por etiqueta
  v_lpn text := coalesce(nullif(public.wms_zpl_txt(p_lpn, 30), ''), 'S/LPN');
  v_ot text := coalesce(nullif(public.wms_zpl_txt(p_ot, 24), ''), 'S/OT');
  v_dest text := coalesce(nullif(public.wms_zpl_txt(p_destino, 34), ''), 'BODEGA CONCEPCIÓN');
  v_fecha text := public.wms_zpl_txt(coalesce(p_fecha, to_char(now() at time zone 'America/Santiago', 'DD-MM-YYYY HH24:MI')), 20);
  v_lin jsonb := case when jsonb_typeof(p_lineas) = 'array' then p_lineas else '[]'::jsonb end;
  v_n int; v_hojas int; v_cj int; v_un int; v_out text := ''; h int; i int; y int; r jsonb; v_tot text; h_lpn int;
begin
  v_n := least(jsonb_array_length(v_lin), 200);
  v_hojas := greatest(1, ceil(v_n::numeric / c_filas)::int);
  select coalesce(sum(coalesce((x ->> 'cajas')::numeric, 0)), 0)::int,
         coalesce(sum(coalesce((x ->> 'unidades_totales')::numeric, (x ->> 'unidades')::numeric, 0)), 0)::int
    into v_cj, v_un from jsonb_array_elements(v_lin) x;
  v_tot := concat_ws(' · ', case when p_numero > 0 then 'PALLET ' || p_numero end,
                     v_n || ' SKU', v_cj || ' CAJAS', replace(to_char(v_un, 'FM999,999,990'), ',', '.') || ' UN');
  h_lpn := public.wms_zpl_alto(v_lpn, 520, array[72, 62, 54, 46, 40]);
  for h in 1..v_hojas loop
    v_out := v_out || concat_ws(E'\n',
      '^XA', '^CI28', '^PW799', '^LL1209', '^LH0,0', '^PON', '^MMT',
      '^FO10,10^GB779,1189,4^FS',
      -- Cabecera: LPN real + QR del LPN (el mismo que escanea Concepción al recibir)
      format('^FO30,30^A0N,%s,%s^FB560,1,0,L^FD%s^FS', h_lpn, floor(h_lpn * .88)::int, v_lpn),
      format('^FO30,112^A0N,40,36^FB560,1,0,L^FDOT %s^FS', regexp_replace(v_ot, '^OT[[:space:]-]*', '')),
      format('^FO30,162^A0N,30,27^FB560,1,0,L^FDDESTINO: %s^FS', v_dest),
      format('^FO612,22^BQN,2,6^FDMA,%s^FS', v_lpn),
      '^FO10,212^GB779,0,3^FS',
      -- Totales (blanco sobre negro)
      '^FO10,215^GB779,62,62^FS',
      format('^FO10,230^A0N,36,32^FB779,1,0,C^FR^FD%s^FS', v_tot),
      -- Encabezado de la tabla
      '^FO30,292^A0N,24,22^FDSKU^FS', '^FO205,292^A0N,24,22^FDLOTE^FS', '^FO410,292^A0N,24,22^FDVENCE^FS',
      '^FO570,292^A0N,24,22^FB80,1,0,R^FDCJ^FS', '^FO650,292^A0N,24,22^FB120,1,0,R^FDUN^FS',
      '^FO30,322^GB739,0,2^FS');
    y := 334;
    for i in ((h - 1) * c_filas)..least(h * c_filas, v_n) - 1 loop
      r := v_lin -> i;
      v_out := v_out || E'\n' || concat_ws(E'\n',
        format('^FO30,%s^A0N,32,28^FB170,1,0,L^FD%s^FS', y, public.wms_zpl_txt(r ->> 'sku', 14)),
        format('^FO205,%s^A0N,%s^FB200,1,0,L^FD%s^FS', y + 2,
               case when length(coalesce(r ->> 'lote', '')) > 11 then '24,19' else '28,24' end,
               coalesce(nullif(public.wms_zpl_txt(r ->> 'lote', 16), ''), 'S/L')),
        format('^FO410,%s^A0N,28,22^FB155,1,0,L^FD%s^FS', y + 2,
               coalesce(nullif(public.wms_zpl_txt(coalesce(r ->> 'fecha_vencimiento_cl', r ->> 'vencimiento'), 10), ''), 'S/F')),
        format('^FO570,%s^A0N,32,28^FB80,1,0,R^FD%s^FS', y, coalesce((r ->> 'cajas')::numeric, 0)::int),
        format('^FO650,%s^A0N,32,26^FB120,1,0,R^FD%s^FS', y,
               replace(to_char(coalesce((r ->> 'unidades_totales')::numeric, (r ->> 'unidades')::numeric, 0), 'FM999,999,990'), ',', '.')),
        format('^FO30,%s^A0N,22,20^FB739,1,0,L^FD%s^FS', y + 36, public.wms_zpl_txt(r ->> 'descripcion', 62)),
        format('^FO30,%s^GB739,0,1^FS', y + 64));
      y := y + 70;
    end loop;
    v_out := v_out || E'\n' || concat_ws(E'\n',
      '^FO10,1120^GB779,0,3^FS',
      format('^FO30,1140^A0N,26,24^FDLUDIPEK WMS · %s^FS', v_fecha),
      format('^FO480,1140^A0N,26,24^FB290,1,0,R^FDHOJA %s DE %s^FS', h, v_hojas),
      '^PQ1,0,1,Y', '^XZ') || E'\n';
  end loop;
  return v_out;
end $$;

create or replace function public.wms_impresion_pallet(p_ot text, p_lpn text, p_lineas jsonb, p_numero integer default null,
                                                       p_destino text default null, p_mesa text default null,
                                                       p_estacion text default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_sel jsonb; v_zpl text; v_res jsonb;
begin
  if coalesce(btrim(p_lpn), '') = '' then raise exception 'Falta el LPN del pallet'; end if;
  if jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then
    raise exception 'El pallet % no trae SKU', p_lpn;
  end if;
  v_sel := public.wms_impresion_elegir(p_mesa, p_estacion);
  if v_sel ? 'motivo' then return v_sel || jsonb_build_object('encolado', false); end if;
  v_zpl := public.wms_zpl_pallet_contenido(p_lpn, p_ot, p_destino, p_numero, p_lineas);
  v_res := public.wms_impresion_encolar(v_sel ->> 'estacion', v_zpl, upper(btrim(p_lpn)),
                                        (length(v_zpl) - length(replace(v_zpl, '^XA', ''))) / 3, 'PALLET_CONTENIDO', p_usuario);
  return v_res || jsonb_build_object('encolado', true);
end $$;

revoke execute on function public.wms_impresion_elegir(text, text),
  public.wms_zpl_pallet_contenido(text, text, text, integer, jsonb, text),
  public.wms_impresion_pallet(text, text, jsonb, integer, text, text, text, text) from public;
grant execute on function public.wms_impresion_elegir(text, text), public.wms_zpl_pallet_contenido(text, text, text, integer, jsonb, text)
  to authenticated, service_role;
grant execute on function public.wms_impresion_pallet(text, text, jsonb, integer, text, text, text, text) to anon, authenticated, service_role;

commit;
-- FIN 88
