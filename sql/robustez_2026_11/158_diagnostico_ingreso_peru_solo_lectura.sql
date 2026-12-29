-- =====================================================================
-- LUDIPEK WMS · 158 DIAGNÓSTICO: INGRESO DE USUARIOS DE PERÚ  (SOLO LECTURA, no cambia nada)
-- Devuelve un JSON con: usuarios de Perú (sin contraseñas), sus últimas sesiones en el PC y en el celular,
-- los últimos errores registrados en bodegas de Perú y la versión mínima exigida a la app.
-- Ejecutar completo en una pestaña nueva del SQL Editor y copiar el resultado.
-- =====================================================================
with peru_usr as (
  select u.*, to_jsonb(u) j from public.wms_usuarios u
   where coalesce(u.bodega, '') ~* '(peru|perú|centrica|céntrica|trujillo)'
)
select json_build_object(
  'usuarios_peru', (select json_agg(x order by x->>'usuario') from (
      select (select jsonb_object_agg(k, v) from jsonb_each(p.j) e(k, v)
               where k !~* '(pass|clave|hash|token|pin)') x from peru_usr p) q),
  'sesiones_pc_ultimos_3_dias', (select json_agg(r order by r.creada_en desc) from (
      select s.usuario, s.bodega, s.equipo, s.creada_en, s.ultimo_uso, s.cerrada_en, s.motivo_cierre
        from public.wms_pc_recordar s
       where s.creada_en > now() - interval '3 days'
         and (upper(s.usuario) in (select upper(usuario) from peru_usr) or coalesce(s.bodega, '') ~* '(peru|centrica|trujillo)')
       order by s.creada_en desc limit 40) r),
  'sesiones_celular_ultimos_3_dias', (select json_agg(r order by r.creada_en desc) from (
      select s.usuario, s.bodega, s.dispositivo, s.creada_en, s.ultimo_uso, s.cerrada_en
        from public.wms_sesiones s
       where s.creada_en > now() - interval '3 days'
         and (upper(s.usuario) in (select upper(usuario) from peru_usr) or coalesce(s.bodega, '') ~* '(peru|centrica|trujillo)')
       order by s.creada_en desc limit 40) r),
  'errores_peru_ultimos_3_dias', (select json_agg(r) from (
      select to_jsonb(e) - 'stack' - 'traza' r from public.wms_log_errores e
       where to_jsonb(e)::text ~* '(peru|centrica|céntrica|trujillo)'
         and coalesce((to_jsonb(e)->>'creado_en')::timestamptz, (to_jsonb(e)->>'fecha')::timestamptz, now()) > now() - interval '3 days'
       order by 1 desc limit 30) r),
  'version_minima_app', (select json_agg(to_jsonb(c)) from public.wms_config c where to_jsonb(c)::text ~* 'version'),
  'bodega_valida', json_build_object('centrica', public.wms_bodega_valida('Bodega Peru Centrica'),
                                     'trujillo', public.wms_bodega_valida('Bodega Peru Trujillo'))
) diagnostico;
