-- =====================================================================
-- LUDIPEK WMS · 71 MOTIVO OBLIGATORIO EN LOS HALLAZGOS  (app 2026.11.30.1)
-- La app del celular ahora exige motivo en todo hallazgo:
--   · Conteo por SKU: cada INCIDENCIA lleva motivo (y la cantidad contada si se informa).
--   · Ubicaciones vacías: "ocupada" lleva motivo y qué hay.
--   · Eliminar fila duplicada: motivo obligatorio.
--   · Reporte de almacenamiento con "Otro": detalle obligatorio.
-- Este script agrega la columna donde se guarda el motivo del conteo por SKU.
-- Se puede ejecutar más de una vez.
-- =====================================================================
alter table public.auditoria_ciclico_sku add column if not exists motivo text;

-- Revisión: incidencias con su motivo (últimos 7 días)
select fecha, sku, codigo_ubicacion, estado_auditoria, motivo, auditor
from public.auditoria_ciclico_sku
where estado_auditoria = 'INCIDENCIA' and fecha > now() - interval '7 days'
order by fecha desc limit 50;

-- FIN 71
