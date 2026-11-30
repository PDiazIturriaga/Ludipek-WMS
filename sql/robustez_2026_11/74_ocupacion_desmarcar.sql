-- =====================================================================
-- LUDIPEK WMS · 74 OCUPACIÓN: DESMARCAR Y LIMPIAR  (requiere 72a)
--   · wms_ocupacion_quitar: una ubicación de rack o una zona de piso vuelve a "sin revisar".
--   · wms_ocupacion_limpiar: borra todo lo anotado en la semana abierta (pruebas o volver a empezar).
--     Solo roles ADMIN o SUPERVISOR (desde el PC siempre, porque entra como usuario del sistema).
-- Se puede ejecutar más de una vez.
-- =====================================================================
begin;

create or replace function public.wms_ocupacion_quitar(p_medicion_id bigint, p_tipo text, p_ubicacion text,
                                                       p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_tipo text := upper(btrim(coalesce(p_tipo, '')));
  v_ubic text := upper(btrim(coalesce(p_ubicacion, '')));
  n int;
begin
  if not exists (select 1 from wms_ocupacion_mediciones where id = p_medicion_id and estado = 'ABIERTA') then
    raise exception 'WMS: la medición % no está abierta', p_medicion_id;
  end if;
  if v_tipo not in ('RACK', 'PISO') then
    raise exception 'WMS: tipo inválido (RACK o PISO)';
  end if;
  delete from wms_ocupacion_detalle where medicion_id = p_medicion_id and tipo = v_tipo and ubicacion = v_ubic;
  get diagnostics n = row_count;
  return jsonb_build_object('ubicacion', v_ubic, 'tipo', v_tipo, 'borradas', n);
end $$;

create or replace function public.wms_ocupacion_limpiar(p_medicion_id bigint, p_usuario text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_usr text := upper(btrim(coalesce(p_usuario, '')));
  v_rol text;
  n int;
begin
  if v_usr <> 'PC' and v_usr <> '' then
    select upper(coalesce(rol, '')) into v_rol from wms_usuarios where upper(usuario) = v_usr limit 1;
    if coalesce(v_rol, '') not like '%ADMIN%' and coalesce(v_rol, '') not like '%SUPERVISOR%' then
      raise exception 'WMS: solo un administrador o supervisor puede limpiar la medición';
    end if;
  end if;
  if not exists (select 1 from wms_ocupacion_mediciones where id = p_medicion_id and estado = 'ABIERTA' and origen = 'WMS') then
    raise exception 'WMS: solo se limpia una medición abierta hecha en el WMS';
  end if;
  delete from wms_ocupacion_detalle where medicion_id = p_medicion_id;
  get diagnostics n = row_count;
  return jsonb_build_object('medicion_id', p_medicion_id, 'borradas', n);
end $$;

grant execute on function public.wms_ocupacion_quitar(bigint, text, text, text), public.wms_ocupacion_limpiar(bigint, text)
  to anon, authenticated, service_role;

commit;
-- FIN 74
