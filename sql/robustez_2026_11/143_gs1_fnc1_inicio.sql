-- =====================================================================
-- LUDIPEK WMS · 143 GS1: ACEPTAR EL CARÁCTER INVISIBLE (FNC1) AL INICIO DEL CÓDIGO (22-12-2026)  (requiere 142)
--
-- El lector del celular antepone al QR/DataMatrix GS1 un carácter de control (FNC1 / GS, se ve como "▯").
-- Con él, "▯01087131843319081728100010A874F01" no se reconocía como GS1. wms_gs1_leer ahora lo quita.
-- (wms_codigo_escaneado, Productos nuevos e identificar código usan esta función: no cambian.)
-- No toca datos. Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

create or replace function public.wms_gs1_leer(p text)
returns jsonb language plpgsql immutable as $$
declare
  -- el lector puede anteponer el FNC1 / GS (carácter invisible) u otro control: se quita lo que no sea letra, número, ( o ]
  s text := regexp_replace(regexp_replace(regexp_replace(coalesce(p, ''), '^[^0-9A-Za-z(\]]+', ''), '^\][A-Za-z][0-9]', ''),
                           '^[^0-9A-Za-z(]+', '');
  g text; l text; v text; m text[]; d int; mm int; a int;
begin
  if s ~ '\(01\)' then
    g := substring(s from '\(01\)([0-9]{14})');
    l := substring(s from '\(10\)([^(]+)');
    v := substring(s from '\(17\)([0-9]{6})');
  elsif s ~ '^0[12][0-9]{14}.' then
    g := substring(s from 3 for 14);
    s := substring(s from 17);
    -- AI fijos 11/13/15/17 (6 dígitos) y variables 10/21 (hasta el separador GS)
    while length(s) >= 3 loop
      s := ltrim(s, chr(29) || ' ');
      if s ~ '^1[1357][0-9]{6}' then
        if left(s, 2) in ('17', '15') and v is null then v := substring(s from 3 for 6); end if;
        s := substring(s from 9);
      elsif s ~ '^(10|21)' then
        m := regexp_match(substring(s from 3), '^([^' || chr(29) || ']*)' || chr(29) || '?(.*)$');
        if left(s, 2) = '10' then l := m[1]; end if;
        s := m[2];
      else
        exit;
      end if;
    end loop;
  end if;
  if g is null then return null; end if;
  if v is not null then
    a := 2000 + left(v, 2)::int; mm := substring(v from 3 for 2)::int; d := right(v, 2)::int;
    if mm between 1 and 12 then
      if d = 0 then d := extract(day from (make_date(a, mm, 1) + interval '1 month - 1 day'))::int; end if;
      begin v := to_char(make_date(a, mm, d), 'DD-MM-YYYY'); exception when others then v := null; end;
    else
      v := null;
    end if;
  end if;
  return jsonb_build_object('gtin', g, 'codigo', case when left(g, 1) = '0' then substring(g from 2) else g end,
                            'lote', nullif(upper(btrim(l)), ''), 'vencimiento', v);
end $$;

grant execute on function public.wms_gs1_leer(text) to anon, authenticated, service_role;
notify pgrst, 'reload schema';
commit;

-- Verificación (solo lectura): debe salir codigo 8713184331908, lote A874F01, vencimiento 31-10-2028
-- select public.wms_gs1_leer(chr(29) || '01087131843319081728100010A874F01');
-- FIN 143
