-- =====================================================================
-- LUDIPEK WMS · 96 INVENTARIO GENERAL: MANDAR CUALQUIER UBICACIÓN A RECONTEO (desde el PC)
--
-- Hasta ahora el reconteo solo nacía solo, cuando un conteo no cuadraba. Con esto el supervisor puede mandar
-- a reconteo una ubicación ya contada aunque haya salido OK (por ejemplo, si sospecha de ella).
--   · Crea la siguiente ronda (CNT nuevo) para esa ubicación y la deja EN_RECONTEO.
--   · Debe contarla un usuario distinto a los que ya la contaron (misma regla de siempre). Se puede dejar sin
--     asignar y elegir después en "Pasillos y reconteos".
--   · El resultado se decide igual que cualquier reconteo (coincide con el sistema → OK; si no, nueva ronda;
--     en la ronda 3 vale ese conteo). Queda el motivo en la tarea.
-- Solo PC. Se puede ejecutar más de una vez. Requiere 75.
-- =====================================================================
begin;

alter table public.wms_invgen_tareas add column if not exists motivo text;

create or replace function public.wms_invgen_mandar_reconteo(p_evento bigint, p_ubicacion text, p_asignado text default null,
                                                             p_motivo text default null, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := public.wms_contexto(p_usuario, 'PC');
  v_ubic text := upper(btrim(coalesce(p_ubicacion, '')));
  v_asig text := nullif(upper(btrim(coalesce(p_asignado, ''))), '');
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  e record; u record; t record;
  v_id bigint;
begin
  select * into e from wms_invgen_eventos where id = p_evento for update;
  if not found or e.estado <> 'CONTEO' then raise exception 'WMS: el inventario no está en conteo'; end if;
  select * into u from wms_invgen_ubicaciones where evento_id = p_evento and ubicacion = v_ubic for update;
  if not found then raise exception 'WMS: la ubicación % no está en este inventario', coalesce(nullif(v_ubic, ''), '(vacía)'); end if;
  if u.estado = 'PENDIENTE' then raise exception 'WMS: % todavía no se cuenta: no hace falta reconteo', v_ubic; end if;
  if u.estado = 'EN_RECONTEO' then raise exception 'WMS: % ya está en reconteo', v_ubic; end if;
  if v_motivo is null then raise exception 'WMS: indique el motivo del reconteo'; end if;
  if v_asig is not null and exists (select 1 from wms_invgen_tareas x where x.evento_id = p_evento and x.ubicacion = v_ubic
                                       and upper(coalesce(x.contado_por, '')) = v_asig) then
    raise exception 'WMS: % ya contó %: el reconteo debe hacerlo otro usuario', v_asig, v_ubic;
  end if;

  select * into t from wms_invgen_tareas where evento_id = p_evento and ubicacion = v_ubic order by ronda desc, id desc limit 1;
  insert into wms_invgen_tareas (evento_id, ubicacion, tipo, pasillo, ronda, asignado_a, motivo)
  values (p_evento, v_ubic, u.tipo, u.pasillo, coalesce(t.ronda, 1) + 1, v_asig,
          'Reconteo pedido por ' || coalesce(nullif(v_usr, ''), 'PC') || ': ' || v_motivo)
  returning id into v_id;
  update wms_invgen_ubicaciones set estado = 'EN_RECONTEO' where evento_id = p_evento and ubicacion = v_ubic;
  return jsonb_build_object('conteo', public.wms_invgen_cnt(v_id), 'ubicacion', v_ubic, 'ronda', coalesce(t.ronda, 1) + 1,
                            'asignado_a', v_asig);
end $$;

revoke all on function public.wms_invgen_mandar_reconteo(bigint, text, text, text, text) from public, anon;
grant execute on function public.wms_invgen_mandar_reconteo(bigint, text, text, text, text) to authenticated, service_role;

commit;
-- FIN 96
