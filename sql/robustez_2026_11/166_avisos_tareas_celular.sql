-- =====================================================================
-- LUDIPEK WMS · 166 AVISOS DE TAREAS EN EL CELULAR (30-12-2026)   (requiere 09 y 75; usa 163 si está)
--
-- El celular pregunta cada 45 segundos si el operador tiene tareas asignadas y avisa las nuevas:
--   · Tareas de conteo del PC (wms_asignaciones_pasillo): contar pasillo, cíclico por SKU y auditar vacías.
--   · Inventario general en conteo: ubicaciones pendientes del operador (propias, de su equipo del
--     script 163 y reconteos).
-- wms_mis_avisos es liviana (no calcula avances): solo lista lo pendiente y cuenta.
-- Solo crea esta función de lectura. No toca tablas ni datos. Se puede ejecutar más de una vez.
-- =====================================================================
begin;

create or replace function public.wms_mis_avisos(p_bodega text, p_usuario text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_bod text := public.wms_bodega_valida(p_bodega);
  v_usr text := upper(btrim(coalesce(public.wms_usuario_efectivo(p_usuario), '')));
  v_conteo jsonb := '[]'::jsonb;
  v_inv jsonb;
  e record;
  v_pend int := 0;
  v_rec int := 0;
  v_ult bigint := 0;
  v_eq int := 0;
begin
  if v_usr = '' then return jsonb_build_object('conteo', '[]'::jsonb, 'invgen', null); end if;

  if to_regclass('public.wms_asignaciones_pasillo') is not null then
    select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'tipo', a.tipo, 'pasillo', a.pasillo, 'sku', a.sku,
                                                 'estado', a.estado, 'creada_en', a.creada_en) order by a.creada_en desc), '[]'::jsonb)
      into v_conteo
      from wms_asignaciones_pasillo a
     where a.bodega = v_bod and upper(a.usuario) = v_usr and a.estado in ('PENDIENTE', 'EN_PROCESO');
  end if;

  select * into e from wms_invgen_eventos where bodega = v_bod and estado = 'CONTEO' order by id desc limit 1;
  if found then
    select count(*) filter (where t.ronda = 1), count(*) filter (where t.ronda > 1), coalesce(max(t.id), 0)
      into v_pend, v_rec, v_ult
      from wms_invgen_tareas t
     where t.evento_id = e.id and t.estado = 'PENDIENTE' and upper(coalesce(t.asignado_a, '')) = v_usr;
    -- Equipo por pasillo (script 163): ubicaciones de los pasillos donde está en el equipo
    if to_regclass('public.wms_invgen_equipo') is not null then
      execute 'select count(*) from wms_invgen_tareas t
                where t.evento_id = $1 and t.estado = ''PENDIENTE'' and t.ronda = 1
                  and upper(coalesce(t.asignado_a, '''')) <> $2
                  and exists (select 1 from wms_invgen_equipo q where q.evento_id = t.evento_id and q.pasillo = t.pasillo
                                 and q.tipo = t.tipo and upper(q.usuario) = $2)'
        into v_eq using e.id, v_usr;
    end if;
    if v_pend + v_rec + v_eq > 0 then
      v_inv := jsonb_build_object('evento_id', e.id, 'codigo', e.codigo, 'nombre', e.nombre,
                                  'pendientes', v_pend, 'reconteos', v_rec, 'equipo', v_eq, 'ultima_tarea', v_ult);
    end if;
  end if;

  return jsonb_build_object('conteo', v_conteo, 'invgen', v_inv);
end $$;

grant execute on function public.wms_mis_avisos(text, text) to anon, authenticated, service_role;

notify pgrst, 'reload schema';
commit;

-- Verificación (solo lectura): debe decir true
select to_regprocedure('public.wms_mis_avisos(text, text)') is not null as resultado_166;
-- FIN 166
