-- =====================================================================
-- LUDIPEK WMS · 130 LOTE DE NETSUITE = CÓDIGO + VENCIMIENTO (21-12-2026)
--
-- NetSuite nombra el lote con el código y la fecha de vencimiento ("TESH 27/5/2028", "TGEH - 13-07-2020");
-- el WMS guarda solo el código ("TESH"). Al comparar el conteo contra NetSuite salían como lotes distintos:
-- un sobrante y un faltante del mismo producto (descuadre falso).
-- Desde este script, en TODAS las fotos de NetSuite de los inventarios (Santiago, Concepción y Perú):
--   · lote        = el código del lote (sin la fecha)     → es lo que se compara con el WMS y el conteo
--   · lote_ns     = el nombre original en NetSuite        → es lo que va en el CSV de ajuste a NetSuite
--   · vencimiento = si NetSuite no lo trae aparte, la fecha del nombre del lote
-- Lo hace un disparador al guardar la foto, así que las conciliaciones, informes y pantallas no cambian.
-- Las fotos ya guardadas se corrigen al ejecutar el script. No toca el stock, el kardex ni la maestra.
-- Un lote que es solo una fecha ("17/09/27") se deja tal cual.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

-- Código del lote sin la fecha del final (null si el nombre no termina en fecha o si es solo una fecha)
create or replace function public.wms_lote_sin_fecha(p text)
returns text language plpgsql immutable as $$
declare
  v text := upper(btrim(coalesce(p, '')));
  m text[];
begin
  m := regexp_match(v, '^(.*?)[[:space:]_–-]*\(?[[:space:]]*([0-9]{1,2})[/.-]([0-9]{1,2})[/.-]([0-9]{2,4})[[:space:]]*\)?[[:space:]]*$');
  if m is null or btrim(m[1], ' _–-') = '' then return null; end if;
  if m[2]::int not between 1 and 31 or m[3]::int not between 1 and 12 then return null; end if;
  return btrim(m[1], ' _–-');
end $$;

-- Fecha que trae el nombre del lote (null si no trae)
create or replace function public.wms_lote_fecha(p text)
returns date language plpgsql immutable as $$
declare
  v text := upper(btrim(coalesce(p, '')));
  m text[];
  a int;
begin
  m := regexp_match(v, '^(.*?)[[:space:]_–-]*\(?[[:space:]]*([0-9]{1,2})[/.-]([0-9]{1,2})[/.-]([0-9]{2,4})[[:space:]]*\)?[[:space:]]*$');
  if m is null or btrim(m[1], ' _–-') = '' then return null; end if;
  a := m[4]::int;
  if a < 100 then a := a + 2000; end if;
  begin
    return make_date(a, m[3]::int, m[2]::int);
  exception when others then
    return null;
  end;
end $$;

-- Disparador de las fotos de NetSuite: guarda el nombre original y deja el código como lote
create or replace function public.wms_trg_foto_ns_lote()
returns trigger language plpgsql as $$
declare b text;
begin
  if new.lote_ns is null or (tg_op = 'UPDATE' and new.lote is distinct from old.lote and new.lote_ns = old.lote_ns) then
    new.lote_ns := new.lote;
  end if;
  b := public.wms_lote_sin_fecha(new.lote_ns);
  if b is not null then
    new.lote := public.wms_normalizar_lote(b);
    if new.vencimiento is null then new.vencimiento := public.wms_lote_fecha(new.lote_ns); end if;
  end if;
  return new;
end $$;

do $$
declare
  t record;
begin
  for t in
    select c.table_schema s, c.table_name n
      from information_schema.columns c
     where c.column_name = 'lote'
       and ((c.table_schema = 'public' and c.table_name = 'wms_invgen_foto_ns')
            or (c.table_schema <> 'public' and c.table_name = 'foto_ns'))
       and exists (select 1 from information_schema.columns v where v.table_schema = c.table_schema
                     and v.table_name = c.table_name and v.column_name = 'vencimiento')
  loop
    execute format('alter table %I.%I add column if not exists lote_ns text', t.s, t.n);
    execute format('drop trigger if exists trg_foto_ns_lote on %I.%I', t.s, t.n);
    execute format('create trigger trg_foto_ns_lote before insert or update of lote, lote_ns on %I.%I
                    for each row execute function public.wms_trg_foto_ns_lote()', t.s, t.n);
    -- fotos ya guardadas: el disparador separa código y fecha
    execute format('update %I.%I set lote_ns = lote where lote_ns is null', t.s, t.n);
    raise notice 'Foto NetSuite % . % lista', t.s, t.n;
  end loop;
end $$;

grant execute on function public.wms_lote_sin_fecha(text), public.wms_lote_fecha(text) to anon, authenticated, service_role;
notify pgrst, 'reload schema';
commit;

-- Verificación (solo lectura): lotes de NetSuite separados en el último inventario de Santiago
-- select lote_ns, lote, vencimiento, count(*) from wms_invgen_foto_ns
--  where evento_id = (select max(id) from wms_invgen_eventos) and lote_ns <> lote group by 1, 2, 3 order by 4 desc limit 20;
-- FIN 130
