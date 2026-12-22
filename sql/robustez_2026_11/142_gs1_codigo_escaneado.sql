-- =====================================================================
-- LUDIPEK WMS · 142 CÓDIGOS GS1 (QR / DATAMATRIX DE FARMACIA Y VETERINARIA) EN LA MAESTRA (22-12-2026)  (requiere 128)
--
-- Los productos veterinarios (ej. Nobivac de MSD en Perú) traen un QR/DataMatrix GS1 que contiene el producto,
-- el vencimiento y el lote: "(01)08713184331908(17)281000(10)A874F01".
-- El celular ya lo interpreta (versión 2026.12.22.2). Como respaldo, el servidor también:
--   · wms_codigo_escaneado(texto): si es GS1 devuelve solo el GTIN (08713184331908 → 8713184331908); si no, el texto
--   · wms_gs1_leer(texto): {gtin, codigo, lote, vencimiento} para quien lo necesite
--   · wms_maestra_identificar_codigo y wms_maestra_agregar_empaque (Productos nuevos) usan wms_codigo_escaneado:
--     nunca se guarda en la maestra el QR completo con lote y fecha, solo el código del producto.
-- No toca datos. Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

create or replace function public.wms_gs1_leer(p text)
returns jsonb language plpgsql immutable as $$
declare
  s text := regexp_replace(btrim(coalesce(p, '')), '^\][A-Za-z][0-9]', '');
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

create or replace function public.wms_codigo_escaneado(p text)
returns text language sql immutable as $$
  select coalesce(public.wms_gs1_leer(p)->>'codigo', upper(btrim(coalesce(p, ''))));
$$;

grant execute on function public.wms_gs1_leer(text), public.wms_codigo_escaneado(text) to anon, authenticated, service_role;

-- Productos nuevos (script 128): el código escaneado pasa por wms_codigo_escaneado
do $$
declare
  f text;
  v_def text;
begin
  foreach f in array array['public.wms_maestra_identificar_codigo(text)',
                           'public.wms_maestra_agregar_empaque(text, text, integer, text, text, text, text, text)'] loop
    v_def := pg_get_functiondef(f::regprocedure);
    if position('wms_codigo_escaneado' in v_def) > 0 then
      raise notice '% ya estaba preparada', f;
    elsif position('upper(btrim(coalesce(p_codigo, '''')))' in v_def) = 0 then
      raise exception 'No encontré la lectura del código en % (¿falta el script 128?)', f;
    else
      execute replace(v_def, 'upper(btrim(coalesce(p_codigo, '''')))', 'public.wms_codigo_escaneado(p_codigo)');
    end if;
  end loop;
end $$;

notify pgrst, 'reload schema';
commit;

-- Verificación (solo lectura): debe devolver gtin 08713184331908, codigo 8713184331908, lote A874F01, vence 31-10-2028
-- select public.wms_gs1_leer('(01)08713184331908(17)281000(10)A874F01') a,
--        public.wms_gs1_leer('01087131843319081728100010A874F01') b,
--        public.wms_codigo_escaneado('7891234567895') c;
-- FIN 142
