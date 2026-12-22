-- =====================================================================
-- LUDIPEK WMS · 144 FICHA COMPLETA DEL PRODUCTO AL DARLO DE ALTA (22-12-2026)  (requiere 128 y 143)
--
-- Al agregar un producto desde el celular (Productos nuevos: escaneo o lista de faltantes) se guardaba el código
-- y el nombre se copiaba solo de NetSuite, sin que nadie lo viera. Ahora el alta registra la ficha completa del
-- artículo, como en un WMS de nivel internacional:
--   · Nombre y marca: a la vista, confirmados y editables por el operador
--   · Control de vencimiento (lote + fecha)         → requiere_vencimiento (ya existía)
--   · Producto de farmacia / veterinario             → es_farmacia (nuevo): las olas lo mandan al equipo farmacia
--   · Condición de almacenamiento                    → temperatura_almacenamiento (nuevo): AMBIENTE / REFRIGERADO / CONGELADO
--   · Peso y medidas por empaque (opcional)          → peso_gr, alto_cm, ancho_cm, largo_cm (ya existían)
-- Funciones nuevas:
--   · wms_maestra_ficha(sku): la ficha actual del SKU (para mostrarla y completarla)
--   · wms_maestra_completar_ficha(...): guarda la ficha en todas las filas del SKU, deja cada cambio en
--     maestra_revision_log (accion FICHA) y actualiza la maestra del inventario Perú
-- No borra datos. Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

alter table public.maestra_sku add column if not exists es_farmacia boolean;
alter table public.maestra_sku add column if not exists temperatura_almacenamiento text;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'ck_maestra_temperatura') then
    alter table public.maestra_sku add constraint ck_maestra_temperatura
      check (temperatura_almacenamiento is null or temperatura_almacenamiento in ('AMBIENTE', 'REFRIGERADO', 'CONGELADO'));
  end if;
end $$;

-- Ficha actual de un SKU
create or replace function public.wms_maestra_ficha(p_sku text)
returns jsonb language sql stable security definer set search_path = public as $$
  with s as (select upper(btrim(coalesce(p_sku, ''))) v),
  m as (select * from maestra_sku where upper(sku) = (select v from s) and activo)
  select case when not exists (select 1 from m) then jsonb_build_object('existe', false)
  else jsonb_build_object(
    'existe', true,
    'sku', (select sku from m order by multiplo limit 1),
    'descripcion', (select descripcion from m order by (unidad_medida = 'UNIDAD') desc, multiplo limit 1),
    'marca', (select marca from m order by (unidad_medida = 'UNIDAD') desc, multiplo limit 1),
    'es_farmacia', (select bool_or(es_farmacia) from m),
    'requiere_vencimiento', (select bool_or(requiere_vencimiento) from m),
    'temperatura', (select max(temperatura_almacenamiento) from m),
    'empaques', (select jsonb_agg(jsonb_build_object('empaque', unidad_medida, 'unidades', multiplo, 'codigo', codigo_barras,
                         'peso_gr', peso_gr, 'alto_cm', alto_cm, 'ancho_cm', ancho_cm, 'largo_cm', largo_cm) order by multiplo) from m))
  end;
$$;

-- Guardar la ficha. p_empaques = [{"empaque":"UNIDAD|DISPLAY|CAJA_MASTER","unidades":10,"peso_gr":..,"alto_cm":..,"ancho_cm":..,"largo_cm":..}]
create or replace function public.wms_maestra_completar_ficha(
  p_sku text, p_descripcion text, p_marca text, p_es_farmacia boolean, p_requiere_vencimiento boolean,
  p_temperatura text, p_empaques jsonb default '[]'::jsonb, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := upper(coalesce(nullif(btrim(p_usuario), ''), 'APP_RF'));
  v_sku text;
  v_desc text := upper(regexp_replace(btrim(coalesce(p_descripcion, '')), '\s+', ' ', 'g'));
  v_marca text := upper(btrim(coalesce(p_marca, '')));
  v_temp text := upper(btrim(coalesce(p_temperatura, '')));
  a record;
  e jsonb;
  v_um text; v_mult int; v_peso numeric; v_alto numeric; v_ancho numeric; v_largo numeric;
  v_n int := 0;
begin
  perform public.wms_contexto(v_usr, 'maestra_ficha');
  select sku into v_sku from maestra_sku where upper(sku) = upper(btrim(coalesce(p_sku, ''))) and activo limit 1;
  if v_sku is null then raise exception 'WMS: el SKU % no está en la maestra', p_sku; end if;
  if length(v_desc) < 5 then raise exception 'WMS: escriba el nombre completo del producto'; end if;
  if v_marca = '' then raise exception 'WMS: indique la marca'; end if;
  if v_temp not in ('AMBIENTE', 'REFRIGERADO', 'CONGELADO') then
    raise exception 'WMS: indique cómo se almacena (ambiente, refrigerado o congelado)';
  end if;
  if p_es_farmacia is null or p_requiere_vencimiento is null then
    raise exception 'WMS: indique si es de farmacia y si controla vencimiento';
  end if;

  -- historial: lo que cambia del SKU
  select max(descripcion) descripcion, max(marca) marca, bool_or(es_farmacia) farm, bool_or(requiere_vencimiento) venc,
         max(temperatura_almacenamiento) temp
    into a from maestra_sku where sku = v_sku and activo;
  insert into maestra_revision_log (sku, unidad_medida, multiplo, accion, campo, antes, despues, usuario)
  select v_sku, null, null, 'FICHA', c, antes, despues, v_usr
    from (values ('descripcion', a.descripcion, v_desc), ('marca', a.marca, v_marca),
                 ('es_farmacia', a.farm::text, p_es_farmacia::text), ('requiere_vencimiento', a.venc::text, p_requiere_vencimiento::text),
                 ('temperatura_almacenamiento', a.temp, v_temp)) x(c, antes, despues)
   where antes is distinct from despues;

  update maestra_sku set descripcion = v_desc, marca = v_marca, es_farmacia = p_es_farmacia,
         requiere_vencimiento = p_requiere_vencimiento, temperatura_almacenamiento = v_temp, updated_at = now()
   where sku = v_sku and activo;

  -- peso y medidas por empaque (solo los que vienen; vacío = no se toca)
  for e in select * from jsonb_array_elements(coalesce(p_empaques, '[]'::jsonb)) loop
    v_um := upper(btrim(coalesce(e->>'empaque', '')));
    v_um := case when v_um in ('CAJA', 'CAJA_MASTER') then 'CAJA_MASTER' else v_um end;
    v_mult := coalesce(nullif(e->>'unidades', '')::int, 1);
    v_peso := nullif(e->>'peso_gr', '')::numeric; v_alto := nullif(e->>'alto_cm', '')::numeric;
    v_ancho := nullif(e->>'ancho_cm', '')::numeric; v_largo := nullif(e->>'largo_cm', '')::numeric;
    if coalesce(v_peso, 1) <= 0 or coalesce(v_alto, 1) <= 0 or coalesce(v_ancho, 1) <= 0 or coalesce(v_largo, 1) <= 0 then
      raise exception 'WMS: peso y medidas deben ser mayores que cero (%)', lower(v_um);
    end if;
    continue when v_peso is null and v_alto is null and v_ancho is null and v_largo is null;
    update maestra_sku set peso_gr = coalesce(v_peso, peso_gr), alto_cm = coalesce(v_alto, alto_cm),
           ancho_cm = coalesce(v_ancho, ancho_cm), largo_cm = coalesce(v_largo, largo_cm), updated_at = now()
     where sku = v_sku and activo and unidad_medida = v_um and multiplo = v_mult;
    if found then
      v_n := v_n + 1;
      insert into maestra_revision_log (sku, unidad_medida, multiplo, accion, campo, antes, despues, usuario)
      values (v_sku, v_um, v_mult, 'FICHA', 'peso_medidas', null,
              concat_ws(' · ', v_peso || ' g', v_alto || 'x' || v_ancho || 'x' || v_largo || ' cm'), v_usr);
      -- volumen y peso en kg, si la maestra los tiene como columnas normales
      begin
        execute 'update maestra_sku set volumen_cm3 = case when alto_cm > 0 and ancho_cm > 0 and largo_cm > 0
                   then alto_cm * ancho_cm * largo_cm else volumen_cm3 end, peso_kg = case when peso_gr > 0 then peso_gr / 1000.0 else peso_kg end
                 where sku = $1 and activo and unidad_medida = $2 and multiplo = $3' using v_sku, v_um, v_mult;
      exception when others then null;
      end;
    end if;
  end loop;

  -- maestra del inventario Perú: nombre y marca confirmados
  if to_regclass('peru.maestra') is not null then
    execute 'update peru.maestra set descripcion = $2, marca = $3, actualizado_en = now() where upper(sku) = upper($1)'
      using v_sku, v_desc, v_marca;
    perform public.wms_maestra_sync_peru(v_sku);
  end if;

  return jsonb_build_object('ok', true, 'sku', v_sku, 'empaques_con_medidas', v_n,
                            'mensaje', 'Ficha de ' || v_sku || ' completa: ' || v_desc || ' · ' || v_marca);
end $$;

grant execute on function public.wms_maestra_ficha(text) to anon, authenticated, service_role;
grant execute on function public.wms_maestra_completar_ficha(text, text, text, boolean, boolean, text, jsonb, text)
  to anon, authenticated, service_role;
notify pgrst, 'reload schema';
commit;

-- Verificación (solo lectura): columnas nuevas y funciones
-- select json_build_object(
--   'columnas', (select json_agg(column_name) from information_schema.columns where table_name = 'maestra_sku'
--                 and column_name in ('es_farmacia', 'temperatura_almacenamiento')),
--   'funciones', (select json_agg(proname) from pg_proc where proname in ('wms_maestra_ficha', 'wms_maestra_completar_ficha')));
-- FIN 144
