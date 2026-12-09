-- =====================================================================
-- LUDIPEK WMS · 100  El PC cierra la sesión a los 30 minutos sin uso (antes 15)
-- El servidor también lo revisa al retomar la sesión (script 89), por eso va aquí además de en el PC.
-- Se puede ejecutar más de una vez.
-- =====================================================================
do $$
begin
  if to_regclass('public.wms_config') is not null then
    insert into public.wms_config (clave, valor, descripcion)
    values ('pc_minutos_inactividad', '30', 'Minutos sin uso tras los que el PC cierra la sesión (y deja de poder retomarla).')
    on conflict (clave) do update set valor = '30';
  end if;
end $$;

select clave, valor from public.wms_config where clave = 'pc_minutos_inactividad';
