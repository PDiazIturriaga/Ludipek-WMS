-- =====================================================================
-- LUDIPEK WMS · 129 OT A TEMUCO (OT-ZCO) QUE PASAN POR CONCEPCIÓN SIN ENTRAR A SU STOCK (18-12-2026)
--
-- Desde el PC (Gestión de OT) el Excel de abastecimiento crea dos OT: OT-CCP-… (Concepción) y OT-ZCO-… (Temuco).
-- Las dos se pickean, empacan y cargan en Santiago igual que siempre. La OT-ZCO viaja en el mismo camión,
-- en Concepción se cambia al camión de Temuco y Temuco recibe fuera del WMS.
-- Este script solo evita que Concepción la reciba como stock propio:
--   · wms_traslados_ccp: la lista de "Recibir traslados" (celular y PC) ya no muestra las OT-ZCO.
--   · wms_recibir_pallet_traslado: si igual se intenta recibir un pallet de una OT-ZCO, lo rechaza.
-- Se modifica la versión que está en la base (no se reescriben las funciones): solo se agrega esa condición.
-- Se puede ejecutar más de una vez. Correr completo, sin seleccionar texto.
-- =====================================================================
begin;

do $$
declare
  v_def text;
  v_old text;
  v_new text;
begin
  -- 1) Lista de traslados por recibir en Concepción: sin OT-ZCO
  v_def := pg_get_functiondef('public.wms_traslados_ccp(boolean)'::regprocedure);
  if position('OT-ZCO-%' in v_def) = 0 then
    v_old := 'where upper(o.numero_ov) like ''OT-%''';
    if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
      raise exception 'WMS 129: no encontré una sola vez el filtro OT-%% en wms_traslados_ccp. No se cambió nada.';
    end if;
    v_new := v_old || ' and upper(o.numero_ov) not like ''OT-ZCO-%''';
    execute replace(v_def, v_old, v_new);
  end if;

  -- 2) Recepción de un pallet: rechazar las OT-ZCO
  v_def := pg_get_functiondef('public.wms_recibir_pallet_traslado(bigint, text, jsonb, text, text, text)'::regprocedure);
  if position('OT-ZCO-%' in v_def) = 0 then
    v_old := 'if upper(o.numero_ov) not like ''OT-%'' then';
    if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
      raise exception 'WMS 129: no encontré una sola vez la validación OT-%% en wms_recibir_pallet_traslado. No se cambió nada.';
    end if;
    v_new := 'if upper(o.numero_ov) like ''OT-ZCO-%'' then raise exception ''WMS: % va a Temuco: pasa por Concepción sin recibirse (cámbielo al camión de Temuco)'', o.numero_ov; end if;' || chr(10) || '  ' || v_old;
    execute replace(v_def, v_old, v_new);
  end if;
end $$;

notify pgrst, 'reload schema';
commit;

-- Verificación (solo lectura): las dos deben decir true
-- select position('OT-ZCO-%' in pg_get_functiondef('public.wms_traslados_ccp(boolean)'::regprocedure)) > 0 lista,
--        position('OT-ZCO-%' in pg_get_functiondef('public.wms_recibir_pallet_traslado(bigint, text, jsonb, text, text, text)'::regprocedure)) > 0 recepcion;
-- FIN 129
