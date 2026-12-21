-- =====================================================================
-- LUDIPEK WMS · 137 LOTE DE NETSUITE CON EL MES ADELANTE ("05/28 - TEGH") (21-12-2026)
--
-- El script 130 separa el código del lote cuando NetSuite pone la fecha al final ("TESH 27/5/2028").
-- Algunos lotes de NetSuite traen el mes/año ADELANTE: "05/28 - TEGH", "04/28 - TDKH", "11/27 - TKHG".
-- Esos quedaban como un lote distinto de "TEGH" en el informe Físico vs NetSuite (sobrante + faltante falsos).
-- Este script:
--   · enseña a wms_lote_sin_fecha a reconocer también "MM/AA - CÓDIGO" (y "MM/AAAA - CÓDIGO")
--   · corrige las fotos de NetSuite ya guardadas (Santiago, Concepción y Perú) que tienen ese formato
-- El nombre original sigue en lote_ns (es el que va en el CSV de ajuste). No toca stock, kardex ni maestra.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

create or replace function public.wms_lote_sin_fecha(p text)
returns text language plpgsql immutable as $$
declare
  v text := upper(btrim(coalesce(p, '')));
  m text[];
begin
  -- 1) fecha al final: "TESH 27/5/2028", "TGEH - 13-07-2020"
  m := regexp_match(v, '^(.*?)[[:space:]_–-]*\(?[[:space:]]*([0-9]{1,2})[/.-]([0-9]{1,2})[/.-]([0-9]{2,4})[[:space:]]*\)?[[:space:]]*$');
  if m is not null and btrim(m[1], ' _–-') <> '' and m[2]::int between 1 and 31 and m[3]::int between 1 and 12 then
    return btrim(m[1], ' _–-');
  end if;
  -- 2) mes/año adelante: "05/28 - TEGH" (debe haber un guion o guion bajo entre la fecha y el código)
  m := regexp_match(v, '^([0-9]{1,2})[/.]([0-9]{2}|[0-9]{4})[[:space:]]*[_–-][[:space:]]*([A-Z0-9][A-Z0-9 ._/-]*)$');
  if m is not null and m[1]::int between 1 and 12 and btrim(m[3], ' _–-') <> '' then
    return btrim(m[3], ' _–-');
  end if;
  return null;
end $$;

do $$
declare
  t record;
  n int;
begin
  for t in
    select c.table_schema s, c.table_name tn
      from information_schema.columns c
     where c.column_name = 'lote_ns'
       and ((c.table_schema = 'public' and c.table_name = 'wms_invgen_foto_ns')
            or (c.table_schema <> 'public' and c.table_name = 'foto_ns'))
  loop
    -- el disparador del script 130 vuelve a separar el código desde lote_ns
    execute format($f$update %I.%I set lote_ns = lote_ns
                       where upper(btrim(lote_ns)) ~ '^[0-9]{1,2}[/.]([0-9]{2}|[0-9]{4})[[:space:]]*[_–-]'$f$, t.s, t.tn);
    get diagnostics n = row_count;
    raise notice 'Foto NetSuite % . %: % fila(s) corregidas', t.s, t.tn, n;
  end loop;
end $$;

grant execute on function public.wms_lote_sin_fecha(text) to anon, authenticated, service_role;
notify pgrst, 'reload schema';
commit;

-- Verificación (solo lectura): debe mostrar lote = código (TEGH, TDKH, TKHG...)
-- select json_agg(x) from (select lote_ns, lote, vencimiento, count(*) n from wms_invgen_foto_ns
--   where evento_id = 11 and lote_ns ~ '^[0-9]{1,2}/' group by 1, 2, 3 order by 4 desc limit 30) x;
-- FIN 137
