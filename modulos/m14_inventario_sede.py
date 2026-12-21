"""
LUDIPEK WMS · INVENTARIO POR SEDE (scripts 80, 81 y 83).
Un solo módulo para Perú y Concepción, cada uno con sus propias tablas (esquemas "peru" y "ccp"):
  · Perú: productos desde NetSuite, se compara contra NetSuite. Portal propio para usuarios 'Bodega Peru'.
  · Concepción: productos y ubicaciones desde el WMS, se compara contra la foto del WMS y contra NetSuite.
    Es un módulo más del PC de Chile (permiso PC_INVENTARIO_CCP).
Tres pantallas, cada dato en un solo lugar:
  1. Preparación: los pasos en orden (productos, ubicaciones, inventario, tareas, foto, asignación) y la
     asignación por pasillo. Las listas largas se abren en una ventana cuando se necesitan.
  2. Avance: el % en vivo, una tabla por pasillo con su contador y los reconteos.
  3. Conciliación y cierre: diferencias por SKU-lote, zona gris, reconteos, archivos y cierre.
"""
import asyncio
import csv
import inspect
import os
import threading
import time
from datetime import datetime

import flet as ft
import pandas as pd
from dependencias import *
from servicios.etiquetas_peru import pdf_carteles_preimpresos, pdf_etiquetas_productos, pdf_etiquetas_ubicaciones

try:
    from conexion_erp import consultar_netsuite, obtener_ultimo_error_netsuite
except Exception:  # pragma: no cover
    consultar_netsuite = None

    def obtener_ultimo_error_netsuite():
        return "conexión ERP no disponible"

def _suiteql_ordenada(q: str) -> str:
    """Misma consulta con ORDER BY por las columnas del GROUP BY. NetSuite entrega de a 1.000 filas y, sin un
    orden fijo, entre páginas repite filas y se salta otras: así faltaban bodegas en la foto de NetSuite."""
    i = q.upper().rfind("GROUP BY")
    return q if i < 0 else q + "\n        ORDER BY " + q[i + len("GROUP BY"):].strip()


BODEGA_PERU = "Bodega Peru"
SEDES = {
    "PERU": {"pre": "pe", "nombre": "Perú", "corto": "PERÚ", "bodega": BODEGA_PERU, "wms": False, "maestra": "NETSUITE",
             "permiso": "PC_INVENTARIO_PERU", "palabras_ns": ("PERU", "PERÚ", "LIMA", "CALLAO")},
    "CCP": {"pre": "cc", "nombre": "Concepción", "corto": "CONCEPCIÓN", "bodega": "Bodega Concepcion", "wms": True,
            "maestra": "WMS", "permiso": "PC_INVENTARIO_CCP", "palabras_ns": ("CONCEP", "CCP")},
}
TIPOS = [("ALTURA", "Altura"), ("PICKING", "Picking"), ("PISO", "Piso")]
COLOR_CLASIF = {"OK": "#10B981", "OK CON ZONA GRIS": "#10B981", "CUADRA, CAMBIA EL LOTE": "#38BDF8", "FALTANTE": "#DC2626", "SOBRANTE": "#F59E0B",
                "NO ENCONTRADO": "#DC2626", "NO ESTÁ EN NETSUITE": "#A78BFA", "NO ESTÁ EN EL WMS": "#A78BFA"}

Q_MAESTRA_NS = [
    """SELECT BUILTIN.DF(ib.location) AS ubicacion_ns, i.id AS ns_id, UPPER(TRIM(i.itemid)) AS sku, i.displayname AS descripcion,
              i.upccode AS codigo_barras, SUM(NVL(ib.quantityonhand, 0)) AS cantidad
         FROM inventorybalance ib INNER JOIN item i ON i.id = ib.item
        WHERE NVL(ib.quantityonhand, 0) <> 0
        GROUP BY BUILTIN.DF(ib.location), i.id, UPPER(TRIM(i.itemid)), i.displayname, i.upccode""",
    """SELECT BUILTIN.DF(ib.location) AS ubicacion_ns, i.id AS ns_id, UPPER(TRIM(i.itemid)) AS sku, SUM(NVL(ib.quantityonhand, 0)) AS cantidad
         FROM inventorybalance ib INNER JOIN item i ON i.id = ib.item
        WHERE NVL(ib.quantityonhand, 0) <> 0
        GROUP BY BUILTIN.DF(ib.location), i.id, UPPER(TRIM(i.itemid))""",
]
Q_FOTO_NS = [
    """SELECT BUILTIN.DF(ib.location) AS ubicacion_ns, UPPER(TRIM(i.itemid)) AS sku, inum.inventorynumber AS lote,
              inum.expirationdate AS vencimiento, SUM(NVL(ib.quantityonhand, 0)) AS cantidad, MAX(i.averagecost) AS costo_unit
         FROM inventorybalance ib INNER JOIN item i ON i.id = ib.item
         LEFT JOIN inventorynumber inum ON inum.id = ib.inventorynumber
        WHERE NVL(ib.quantityonhand, 0) <> 0
        GROUP BY BUILTIN.DF(ib.location), UPPER(TRIM(i.itemid)), inum.inventorynumber, inum.expirationdate""",
    """SELECT BUILTIN.DF(ib.location) AS ubicacion_ns, UPPER(TRIM(i.itemid)) AS sku, inum.inventorynumber AS lote,
              inum.expirationdate AS vencimiento, SUM(NVL(ib.quantityonhand, 0)) AS cantidad
         FROM inventorybalance ib INNER JOIN item i ON i.id = ib.item
         LEFT JOIN inventorynumber inum ON inum.id = ib.inventorynumber
        WHERE NVL(ib.quantityonhand, 0) <> 0
        GROUP BY BUILTIN.DF(ib.location), UPPER(TRIM(i.itemid)), inum.inventorynumber, inum.expirationdate""",
    """SELECT BUILTIN.DF(ib.location) AS ubicacion_ns, UPPER(TRIM(i.itemid)) AS sku, SUM(NVL(ib.quantityonhand, 0)) AS cantidad
         FROM inventorybalance ib INNER JOIN item i ON i.id = ib.item
        WHERE NVL(ib.quantityonhand, 0) <> 0
        GROUP BY BUILTIN.DF(ib.location), UPPER(TRIM(i.itemid))""",
]
Q_ZONA_GRIS_NS = [
    """SELECT t.tranid AS documento, BUILTIN.DF(t.entity) AS cliente, BUILTIN.DF(tl.location) AS ubicacion_ns,
              UPPER(TRIM(i.itemid)) AS sku, SUM(ABS(NVL(tl.quantitybilled, 0)) - ABS(NVL(tl.quantityshiprecv, 0))) AS cantidad
         FROM transaction t INNER JOIN transactionline tl ON tl.transaction = t.id INNER JOIN item i ON i.id = tl.item
        WHERE t.type = 'SalesOrd' AND tl.mainline = 'F' AND NVL(tl.isclosed, 'F') = 'F'
          AND ABS(NVL(tl.quantitybilled, 0)) > ABS(NVL(tl.quantityshiprecv, 0))
        GROUP BY t.tranid, BUILTIN.DF(t.entity), BUILTIN.DF(tl.location), UPPER(TRIM(i.itemid))""",
    """SELECT t.tranid AS documento, BUILTIN.DF(tl.location) AS ubicacion_ns, UPPER(TRIM(i.itemid)) AS sku,
              SUM(ABS(NVL(tl.quantitybilled, 0)) - ABS(NVL(tl.quantityshiprecv, 0))) AS cantidad
         FROM transaction t INNER JOIN transactionline tl ON tl.transaction = t.id INNER JOIN item i ON i.id = tl.item
        WHERE t.type = 'SalesOrd' AND tl.mainline = 'F' AND ABS(NVL(tl.quantitybilled, 0)) > ABS(NVL(tl.quantityshiprecv, 0))
        GROUP BY t.tranid, BUILTIN.DF(tl.location), UPPER(TRIM(i.itemid))""",
]


# ====================================================================== utilidades
def _ic(*nombres):
    for n in nombres:
        v = getattr(ft.Icons, n, None)
        if v is not None:
            return v
    return ft.Icons.CIRCLE_OUTLINED


def _error(ex) -> str:
    t = str(getattr(ex, "message", None) or ex)
    if "PGRST202" in t or "Could not find the function" in t:
        return "falta ejecutar 83_inventario_por_sede.sql en Supabase"
    return t.split("WMS:", 1)[1].split("\n")[0].strip() if "WMS:" in t else t


def _n(v) -> str:
    try:
        return f"{int(round(float(v or 0))):,}".replace(",", ".")
    except (TypeError, ValueError):
        return "—"


def _s(v) -> str:
    try:
        x = int(round(float(v)))
    except (TypeError, ValueError):
        return "—"
    return ("+" if x > 0 else "") + f"{x:,}".replace(",", ".")


def _pct(v) -> str:
    return "—" if v is None else f"{float(v) * 100:.1f}%"


def _local(v):
    """Fecha/hora de Supabase (viene en UTC) en hora de Chile. None si no es una fecha."""
    t = str(v or "").strip()
    if not t or t in ("None", "null"):
        return None
    import re as _re
    from datetime import timezone, timedelta
    t = t.replace("Z", "+00:00").replace(" ", "T", 1)
    t = _re.sub(r"\.(\d+)", lambda m: "." + (m.group(1) + "000000")[:6], t)   # Python < 3.11: fracción de 6 dígitos
    t = _re.sub(r"([+-]\d{2})$", r"\1:00", t)
    try:
        dt = datetime.fromisoformat(t)
    except ValueError:
        return None
    if dt.tzinfo is None:
        return dt          # ya viene en hora local
    try:
        from zoneinfo import ZoneInfo
        tz = ZoneInfo("America/Santiago")
    except Exception:
        tz = timezone(timedelta(hours=-3))
    return dt.astimezone(tz)


def _hora(v) -> str:
    d = _local(v)
    if d is not None:
        return d.strftime("%H:%M")
    t = str(v or "")
    return t[11:16] if len(t) >= 16 else t


def _fh(v) -> str:
    """dd-mm-aaaa HH:MM en hora de Chile ('' si no hay fecha)."""
    d = _local(v)
    return d.strftime("%d-%m-%Y %H:%M") if d is not None else str(v or "")[:16].replace("T", " ")


def _t(txt, size=12, color=None, peso=None):
    return ft.Text(str(txt if txt is not None else ""), size=size, color=color or UI["texto"], weight=peso)


def _limpio(v) -> str:
    """Texto sin los NaN de pandas (un lote vacío de NetSuite llegaba como 'nan')."""
    if v is None:
        return ""
    try:
        if pd.isna(v):
            return ""
    except (TypeError, ValueError):
        pass
    t = str(v).strip()
    return "" if t.lower() in ("nan", "none", "null", "nat") else t


def _chip(texto, color):
    return ft.Container(padding=ft.Padding.symmetric(horizontal=8, vertical=3), border_radius=4,
                        bgcolor=ft.Colors.with_opacity(0.16, color), border=ft.Border.all(1, ft.Colors.with_opacity(0.5, color)),
                        content=ft.Text(texto, size=11, weight=ft.FontWeight.W_600, color=UI["texto"]))


def es_bodega_peru(bodega: str) -> bool:
    """Bodega del inventario Perú en su esquema propio (scripts 80/83): SOLO la antigua 'Bodega Peru'.
    Las bodegas Perú del WMS ('Bodega Peru Centrica' / 'Bodega Peru Trujillo', script 105) entran a la torre normal."""
    return str(bodega or "").strip().upper().replace("Ú", "U") == "BODEGA PERU"


# ====================================================================== módulo
class InventarioSede:
    def __init__(self, page: ft.Page, sede: str = "PERU"):
        self.page = page
        self.cfg = SEDES[sede]
        self.pre = self.cfg["pre"]
        self.eventos, self.evento = [], None
        self.tablero, self.conciliacion, self.zona_gris = {}, {}, []
        self.maestra, self.ubicaciones, self.usuarios = [], [], []
        self._sub, self._vivo, self._hilo = 0, False, None
        self._filtro = "DIF"
        self._modo_conc = "SKU"   # SKU = solo cantidades (lotes sumados) · LOTE = por SKU y lote
        self._picker, self._al_archivo, self._nombre_subida = None, None, ""

        # ---------- barra del inventario (una sola, arriba de las tres pantallas)
        self.dd_evento = ft.Dropdown(dense=True, width=330, bgcolor=UI["input"], border_color=UI["borde"],
                                     focused_border_color=UI["acento"], text_style=ft.TextStyle(size=12.5, color=UI["texto"]),
                                     border_radius=6, hint_text="Sin inventarios")
        self.dd_evento.on_change = self._cambiar_evento
        self.dd_evento.on_select = self._cambiar_evento
        self.chip_estado = ft.Container()
        self.lbl_fotos = _t("", 11.5, UI["texto_2"])
        self.barra = ft.Container(
            padding=ft.Padding.symmetric(horizontal=14, vertical=10), border_radius=10, bgcolor=UI["card"],
            border=ft.Border.all(1, UI["borde"]),
            content=ft.Row([
                ft.Row([ft.Icon(_ic("INVENTORY_ROUNDED", "INVENTORY_2_OUTLINED"), size=20, color=UI["acento"]),
                        self.dd_evento, self.chip_estado, self.lbl_fotos], spacing=10, wrap=True,
                       vertical_alignment=ft.CrossAxisAlignment.CENTER),
                ft.Row([ui_boton("Nuevo inventario", ft.Icons.ADD_ROUNDED, self._nuevo, "secundario"),
                        ft.IconButton(ft.Icons.SYNC_ROUNDED, icon_color=UI["acento"], tooltip="Actualizar", on_click=lambda e: self.refrescar())],
                       spacing=4),
            ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER))

        # ---------- 1. preparación
        self.col_pasos = ft.Column(spacing=0)
        self.t_asig = self._tabla(["Pasillo / zona", "Tipo", "Ubicaciones", "Contador"], (2,))
        self.dd_asig_usuario = self._dd("Contador", 230)
        self.dd_asig_tipo = self._dd("Tipo", 170)
        self.dd_asig_tipo.options = [ft.DropdownOption(key="TODOS", text="Todos los tipos")] + \
            [ft.DropdownOption(key=k, text=t) for k, t in TIPOS]
        self.dd_asig_tipo.value = "TODOS"
        self.txt_asig_pasillos = self._campo("Pasillos o zonas (A, B, PISO)", "", 230)
        # Un sub-módulo por cosa (8 pantallas): preparación · asignación · avance · por pasillo · reconteos ·
        # conteos en vivo · conciliación · cierre
        self.vista_prep = ft.Column([
            ui_tarjeta(self.col_pasos, titulo="Preparación", icono=_ic("CHECKLIST_ROUNDED", "LIST_ALT_ROUNDED"),
                       subtitulo="En orden. Cada paso muestra lo que falta."),
        ], spacing=12)
        self.vista_asig = ft.Column([
            ui_tarjeta(ft.Column([
                ft.Row([self.txt_asig_pasillos, self.dd_asig_tipo, self.dd_asig_usuario,
                        ui_boton("Asignar", ft.Icons.PERSON_ADD_ALT_1_ROUNDED, self._asignar_masivo, "secundario")],
                       spacing=8, wrap=True),
                ui_tabla(self.t_asig, 520, encabezado_fijo=True)], spacing=12),
                titulo="Asignación", icono=_ic("ASSIGNMENT_IND_ROUNDED", "PERSON_ROUNDED"),
                subtitulo="Un contador por pasillo o zona: nadie se cruza. Se puede cambiar durante el conteo."),
        ], spacing=12)

        # ---------- 2. avance
        self.lbl_pct = _t("—", 34, UI["texto"], ft.FontWeight.W_800)
        self.lbl_av = _t("", 13, UI["texto_2"])
        self.barra_av = ft.ProgressBar(value=0, color=UI["acento"], bgcolor=UI["card_alt"], height=10, border_radius=5)
        self.sw_vivo = ft.Switch(value=True, active_color=UI["acento"])
        self.sw_vivo.on_change = lambda e: self._set_vivo(bool(self.sw_vivo.value))
        self.lbl_hora = _t("", 11, UI["texto_3"])
        self.t_pas = self._tabla(["Pasillo / zona", "Contador", "Contadas", "Avance", "Reconteos", "Ritmo (ubic/h)", "Último"], (2, 4, 5))
        self.t_rec = self._tabla(["ID conteo", "Ubicación", "Ronda", "Motivo", "Ya contaron", "Recuenta"])
        # Sin alto fijo: crece con los reconteos pendientes (normalmente pocos) y no deja espacio vacío
        self.card_rec = ui_tarjeta(ft.Column([
            ft.Row([ui_boton("Elegir ubicaciones para reconteo", _ic("CHECKLIST_ROUNDED", "PLAYLIST_ADD_CHECK_ROUNDED"),
                             lambda e: self._dialogo_elegir_reconteo(), "primario")], wrap=True),
            ft.Container(content=ft.Row([self.t_rec], scroll=ft.ScrollMode.AUTO),
                         border=ft.Border.all(1, UI["borde"]), border_radius=8, clip_behavior=ft.ClipBehavior.HARD_EDGE),
        ], spacing=10), titulo="Reconteos", icono=_ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"),
            subtitulo="Elija quién recuenta (otro contador, ojalá uno que esté terminando). Para mandar ubicaciones ya contadas, "
                      "márquelas en «Elegir ubicaciones» o use el botón de reconteo de «Conteos en vivo».")
        self.t_ult = self._tabla(["Hora", "ID conteo", "Ubicación", "Contador", "SKU", "Unidades", "", ""], (4, 5))
        self.t_usr = self._tabla(["Contador", "Pasillos", "Asignadas", "Contadas", "Faltan", "Avance", "Reconteos", "Vacías",
                                  "Ritmo (ubic/h)", "Último conteo"], (2, 3, 4, 6, 7, 8))
        self.k_av_cont, self.k_av_rec, self.k_av_vac, self.k_av_sin = (ft.Text("—") for _ in range(4))
        self.d_av_cont, self.d_av_rec, self.d_av_vac, self.d_av_sin = (_t("", 11, UI["texto_3"]) for _ in range(4))
        self.vista_av = ft.Column([
            ft.Row([self.lbl_hora, self.sw_vivo, _t("En vivo (cada 10 s)", 12, UI["texto"])], spacing=8, alignment=ft.MainAxisAlignment.END,
                   vertical_alignment=ft.CrossAxisAlignment.CENTER),
            ft.ResponsiveRow([
                ui_kpi(self.k_av_cont, "Ubicaciones contadas", _ic("DONUT_LARGE_ROUNDED", "PIE_CHART_OUTLINE"), UI["acento"], self.d_av_cont),
                ui_kpi(self.k_av_rec, "En reconteo", _ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), UI["alerta"], self.d_av_rec),
                ui_kpi(self.k_av_vac, "Vacías confirmadas", _ic("CHECK_BOX_OUTLINE_BLANK_ROUNDED", "CROP_SQUARE_ROUNDED"), UI["texto_2"], self.d_av_vac),
                ui_kpi(self.k_av_sin, "Sin contador asignado", _ic("PERSON_OFF_ROUNDED", "PERSON_OUTLINE_ROUNDED"), UI["peligro"], self.d_av_sin),
            ], spacing=12, run_spacing=12),
            ui_tarjeta(ft.Column([
                ft.Row([self.lbl_pct, self.lbl_av], spacing=14, vertical_alignment=ft.CrossAxisAlignment.END, wrap=True),
                self.barra_av], spacing=10), titulo="Avance del inventario", icono=_ic("MONITOR_HEART_OUTLINED", "TIMELINE_ROUNDED")),
        ], spacing=12)
        # Ubicación que no estaba registrada (script 103): se agrega al inventario y se cuenta
        self.txt_nueva_ubic = self._campo("Ubicación nueva", "", 200)
        self.txt_nueva_ubic.on_submit = lambda e: self._agregar_ubicacion()
        self.dd_nueva_tipo = self._dd("Tipo", 170)
        self.dd_nueva_tipo.options = [ft.DropdownOption(key="", text="Según el código")] + [
            ft.DropdownOption(key=k, text=t) for k, t in (("PISO", "Piso / zona"), ("PICKING", "Picking"), ("ALTURA", "Altura"))]
        self.dd_nueva_tipo.value = ""
        self.dd_nueva_usr = self._dd("Asignar a", 220)
        self.t_agregadas = self._tabla(["Ubicación", "Tipo", "Agregada por", "Hora", "Contador", "Estado", "Físico UN"], (6,))
        self.vista_pas = ft.Column([
            ui_tarjeta(ui_tabla(self.t_pas, 520, encabezado_fijo=True), titulo="Avance por pasillo o zona",
                       icono=_ic("VIEW_COLUMN_OUTLINED", "GRID_VIEW_ROUNDED")),
            ui_tarjeta(ft.Column([
                ft.Row([self.txt_nueva_ubic, self.dd_nueva_tipo, self.dd_nueva_usr,
                        ui_boton("Agregar al inventario", ft.Icons.ADD_LOCATION_ALT_OUTLINED, lambda e: self._agregar_ubicacion(),
                                 "secundario")], spacing=10, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
                ui_tabla(self.t_agregadas, 240, encabezado_fijo=True),
            ], spacing=10), titulo="Ubicaciones que no estaban registradas",
                subtitulo="Las agregan los contadores desde el celular o usted desde aquí, y se cuentan como cualquier otra.",
                icono=_ic("ADD_LOCATION_ALT_OUTLINED", "ADD_LOCATION_ROUNDED", "PLACE_ROUNDED")),
        ], spacing=12)
        self.vista_rec = ft.Column([self.card_rec], spacing=12)
        self.vista_ult = ft.Column([
            ui_tarjeta(ui_tabla(self.t_ult, 520, encabezado_fijo=True), titulo="Conteos en vivo",
                       subtitulo="Clic en una fila para ver lo contado en esa ubicación.", icono=_ic("BOLT_ROUNDED", "TABLE_ROWS_ROUNDED")),
        ], spacing=12)

        # ---------- 3. conciliación
        self.fila_stats = ft.ResponsiveRow(spacing=12, run_spacing=12)
        self.fila_filtros = ft.Row(spacing=6, wrap=True)
        self.txt_buscar = self._campo("Buscar SKU o descripción", "", 230)
        self.txt_buscar.prefix_icon = ft.Icons.SEARCH_ROUNDED
        self.txt_buscar.on_change = lambda e: self._pintar_conciliacion()
        self.btn_zg = ui_boton("Zona gris", _ic("RECEIPT_LONG_ROUNDED", "DESCRIPTION_OUTLINED"), self._dialogo_zona_gris, "secundario")
        self.t_conc = ft.DataTable(columns=[ft.DataColumn(ft.Text(""))], rows=[])
        self.cont_conc = ft.Container()
        self.lbl_conc = _t("", 11.5, UI["texto_3"])
        self.fila_modo = ft.Row(spacing=8, wrap=True, run_spacing=8)
        self.lbl_modo = _t("", 11, UI["texto_2"])
        self.card_conc = ui_tarjeta(ft.Column([
            self.fila_modo, self.lbl_modo,
            ft.Row([self.fila_filtros, self.txt_buscar], spacing=10, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
            self.cont_conc, self.lbl_conc], spacing=10),
            titulo="Diferencias", icono=_ic("COMPARE_ARROWS_ROUNDED", "COMPARE_ROUNDED"))
        self.vista_conc = ft.Column([self.fila_stats, self.card_conc], spacing=12)
        self.vista_cierre = ft.Column([
            ui_tarjeta(ft.Column([
                self._paso_cierre(1, "Revisar la zona gris", "Lo facturado que sigue en bodega: se descuenta del físico antes de comparar.",
                                  [self.btn_zg]),
                self._paso_cierre(2, "Mandar a reconteo lo que no cuadra",
                                  "Los SKU con diferencia contra NetSuite sobre el umbral vuelven a contarse en todas sus ubicaciones, "
                                  "por otro contador. Lo que cuadra en cantidad (aunque cambie el lote) no se recuenta.",
                                  [ui_boton("Reconteo por diferencia vs NetSuite", ft.Icons.REPLAY_ROUNDED,
                                            lambda e: self._dialogo_reconteo_ns(), "secundario")]),
                self._paso_cierre(3, "Descargar los resultados", "Excel completo para revisar y CSV de ajuste para cargar en NetSuite.",
                                  [ui_boton("Excel completo", ft.Icons.DOWNLOAD_ROUNDED, lambda e: self._excel(), "secundario"),
                                   ui_boton("CSV de ajuste NetSuite", _ic("UPLOAD_FILE_ROUNDED", "FILE_UPLOAD_ROUNDED"),
                                            lambda e: self._csv_ns(), "secundario")]),
                self._paso_cierre(4, "Cerrar el inventario", "Exige todas las ubicaciones contadas. Después queda solo para consulta.",
                                  [ui_boton("Cerrar inventario", ft.Icons.LOCK_OUTLINE_ROUNDED, self._cerrar, "peligro")]),
            ], spacing=0), titulo="Cierre del inventario", icono=_ic("TASK_ALT_ROUNDED", "DONE_ALL_ROUNDED"),
                subtitulo="En orden, después de revisar la conciliación."),
        ], spacing=12)

        # ---------- 3 pantallas (antes 8): Preparación · Avance · Conciliación y cierre.
        # Dentro de Avance, el detalle va en pestañas (una tabla a la vez); los reconteos quedan siempre a la vista.
        def juntar(*cols):
            ctrls = []
            for c in cols:
                ctrls += list(c.controls)
                c.controls = []
            return ctrls
        self.vista_prep = ft.Column(juntar(self.vista_prep, self.vista_asig), spacing=12)
        tarjetas_pas = juntar(self.vista_pas)          # [avance por pasillo, ubicaciones nuevas]
        tarjeta_ult = juntar(self.vista_ult)[0]
        juntar(self.vista_rec)
        self._det_av = {
            "USR": ("Por contador", _ic("GROUPS_ROUNDED", "PEOPLE_ROUNDED"),
                    ui_tarjeta(ui_tabla(self.t_usr, 420, encabezado_fijo=True), titulo="Avance por contador",
                               icono=_ic("GROUPS_ROUNDED", "PEOPLE_ROUNDED"))),
            "PAS": ("Por pasillo o zona", _ic("VIEW_COLUMN_OUTLINED", "GRID_VIEW_ROUNDED"), tarjetas_pas[0]),
            "ULT": ("Conteos en vivo", _ic("BOLT_ROUNDED", "TABLE_ROWS_ROUNDED"), tarjeta_ult),
            "AGR": ("Ubicaciones nuevas", _ic("ADD_LOCATION_ALT_OUTLINED", "PLACE_ROUNDED"), tarjetas_pas[1]),
        }
        self.fila_det_av = ft.Row(spacing=8, wrap=True, run_spacing=8)
        self.panel_det_av = ft.Container()
        self.vista_av = ft.Column(juntar(self.vista_av) + [self.card_rec, self.fila_det_av, self.panel_det_av], spacing=12)
        self.vista_conc = ft.Column([self.fila_stats, self.card_conc] + juntar(self.vista_cierre), spacing=12)   # revisar, luego cerrar
        self._ver_det_av("USR", actualizar=False)
        self._ver_modo("SKU", actualizar=False)
        self.vistas = [self.vista_prep, self.vista_av, self.vista_conc]
        self.contenedor = ft.Container(content=self.vista_prep)
        self.vista = ft.Container(padding=ft.Padding.only(left=16, top=14, right=16, bottom=16), bgcolor=UI["bg"], expand=True,
                                  content=ft.Column([self.barra, self.contenedor], spacing=12, scroll=ft.ScrollMode.AUTO, expand=True))

    # ================================================================== piezas de UI
    def _tabla(self, cols, numericas=()):
        return ft.DataTable(columns=[ft.DataColumn(ft.Text(c, size=12, weight=ft.FontWeight.W_600, color=UI["texto"]),
                                                   numeric=i in numericas) for i, c in enumerate(cols)], rows=[])

    def _campo(self, label, valor="", ancho=150):
        return ft.TextField(label=label, value=valor, dense=True, width=ancho, bgcolor=UI["input"], border_color=UI["borde"],
                            focused_border_color=UI["acento"], text_style=ft.TextStyle(size=12, color=UI["texto"]))

    def _dd(self, label, ancho=240):
        return ft.Dropdown(label=label, dense=True, width=ancho, bgcolor=UI["input"], border_color=UI["borde"],
                           focused_border_color=UI["acento"], text_style=ft.TextStyle(size=12, color=UI["texto"]), border_radius=6)

    def _fila_vacia(self, texto, n):
        return [ft.DataRow(cells=[ft.DataCell(_t(texto, 12, UI["texto_2"]))] + [ft.DataCell(_t("")) for _ in range(n - 1)])]

    def _stat(self, valor, etiqueta, detalle="", color=None):
        icono = {"Exactitud": "VERIFIED_ROUNDED", "Unidades": "INVENTORY_2_OUTLINED", "Diferencia": "COMPARE_ARROWS_ROUNDED",
                 "Ubicaciones": "PENDING_ACTIONS_ROUNDED"}.get(str(etiqueta).split(" ")[0], "INSIGHTS_ROUNDED")
        return ui_kpi(ft.Text(str(valor)), etiqueta, _ic(icono, "INSIGHTS_ROUNDED"), color or UI["acento"],
                      _t(detalle, 11, UI["texto_3"]) if detalle else None)

    def _paso(self, ok, n, titulo, detalle, acciones=None, aviso=False):
        color = UI["exito"] if ok else (UI["alerta"] if aviso else UI["texto_3"])
        return ft.Container(
            padding=ft.Padding.symmetric(vertical=10), border=ft.Border(bottom=ft.BorderSide(1, UI["borde"])),
            content=ft.Row([
                ft.Row([
                    ft.Container(width=26, height=26, border_radius=13, alignment=ft.Alignment.CENTER,
                                 bgcolor=ft.Colors.with_opacity(0.18, color), border=ft.Border.all(1.5, color),
                                 content=ft.Icon(ft.Icons.CHECK_ROUNDED, size=15, color=color) if ok
                                 else _t(str(n), 12, color, ft.FontWeight.W_700)),
                    ft.Column([_t(titulo, 13, peso=ft.FontWeight.W_600), _t(detalle, 11.5, UI["alerta"] if aviso else UI["texto_2"])],
                              spacing=1, tight=True)], spacing=12),
                ft.Row(acciones or [], spacing=6, wrap=True),
            ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN, wrap=True, run_spacing=6,
               vertical_alignment=ft.CrossAxisAlignment.CENTER))

    def _paso_cierre(self, n, titulo, detalle, acciones):
        return self._paso(False, n, titulo, detalle, acciones)

    # ================================================================== utilidades
    def _f(self, nombre):
        return f"{self.pre}_{nombre}"

    def _rpc(self, nombre, params=None):
        return supabase.rpc(self._f(nombre), params or {}).execute().data

    def _usuario(self):
        return str(getattr(self.page, "usuario_login", None) or getattr(self.page, "usuario_actual", None) or "PC").upper()

    def _notificar(self, texto, color="#0284C7"):
        notificar_global(self.page, texto, color)

    def _update(self):
        try:
            self.page.update()
        except Exception:
            pass

    def _cerrar_dialogo(self, e=None):
        try:
            self.page.pop_dialog()
        except Exception:
            pass

    def _dialogo(self, titulo, contenido, acciones, ancho=560, alto=None):
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=_t(titulo, 18, peso=ft.FontWeight.W_700),
            content_text_style=ft.TextStyle(color=UI["texto"], size=13),
            content=ft.Container(width=ancho, height=alto, content=contenido), actions=acciones,
            actions_alignment=ft.MainAxisAlignment.END))

    def _confirmar(self, titulo, texto, al_aceptar, etiqueta="Aceptar", tipo="primario"):
        def ok(e):
            self._cerrar_dialogo()
            al_aceptar()
        self._dialogo(titulo, _t(texto, 13, UI["texto_2"]),
                      [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton(etiqueta, None, ok, tipo)], 480)

    @property
    def _inv(self):
        return (self.evento or {}).get("id")

    @property
    def _abierto(self):
        return (self.evento or {}).get("estado") in ("PREPARACION", "CONTEO")

    def _ruta(self, prefijo, ext):
        os.makedirs("reportes_recepcion", exist_ok=True)
        return os.path.join("reportes_recepcion", f"{prefijo}_{self.cfg['nombre'].replace('ó', 'o').replace('ú', 'u')}_"
                                                  f"{datetime.now():%Y%m%d_%H%M%S}.{ext}")

    # ================================================================== navegación
    # sub-módulo → grupo de datos: 0 preparación · 1 avance · 2 conciliación y cierre
    GRUPO_SUB = (0, 1, 2)

    def _pestanas(self, fila, opciones, actual, al_elegir):
        fila.controls = [ui_boton(texto, icono, lambda e, k=k: al_elegir(k), "primario" if k == actual else "secundario")
                         for k, (texto, icono, _) in opciones.items()]

    def _ver_det_av(self, clave, actualizar=True):
        self._pestanas(self.fila_det_av, self._det_av, clave, self._ver_det_av)
        self.panel_det_av.content = self._det_av[clave][2]
        if actualizar:
            self._update()

    def _ver_modo(self, modo, actualizar=True):
        self._modo_conc = modo
        opciones = {"SKU": ("Por SKU (cantidades)", _ic("NUMBERS_ROUNDED", "FUNCTIONS_ROUNDED"), None),
                    "LOTE": ("Por SKU y lote", _ic("COMPARE_ARROWS_ROUNDED", "COMPARE_ROUNDED"), None)}
        self._pestanas(self.fila_modo, opciones, modo, self._ver_modo)
        self.lbl_modo.value = ("Total por SKU, todos los lotes sumados: muestra si falta o sobra producto de verdad. "
                               "«Cuadra, cambia el lote» = la cantidad está bien y solo hay que corregir el lote."
                               if modo == "SKU" else "Detalle por lote: es lo que se ajusta en NetSuite (CSV de ajuste).")
        if actualizar:
            self._pintar_conciliacion()

    @property
    def _grupo(self) -> int:
        return self.GRUPO_SUB[self._sub] if 0 <= self._sub < len(self.GRUPO_SUB) else 0

    def sel_sub(self, idx: int):
        self._sub = idx if 0 <= idx < len(self.GRUPO_SUB) else 0
        self.contenedor.content = self.vistas[self._sub]
        self.refrescar()
        self._set_vivo(self._grupo == 1 and bool(self.sw_vivo.value))

    def refrescar(self, e=None):
        self._cargar_eventos()
        if self._grupo == 0:
            self._cargar_preparacion()
        elif self._grupo == 1:
            self._cargar_avance()
        else:
            self._cargar_conciliacion()
        self._update()

    def _set_vivo(self, activo):
        self._vivo = activo
        if activo and (self._hilo is None or not self._hilo.is_alive()):
            def bucle():
                while self._vivo:
                    time.sleep(10)
                    if self._vivo and self._grupo == 1:
                        try:
                            self._cargar_avance()
                            self._update()
                        except Exception:
                            pass
            self._hilo = threading.Thread(target=bucle, daemon=True)
            self._hilo.start()

    # ================================================================== inventario (barra)
    def _cargar_eventos(self):
        try:
            self.eventos = list(self._rpc("inv_lista") or [])
        except Exception as ex:
            self._notificar(f"No se pudo leer los inventarios de {self.cfg['nombre']}: {_error(ex)}", "#B91C1C")
            self.eventos = []
        ids = [x["id"] for x in self.eventos]
        actual = self._inv if self._inv in ids else next((x["id"] for x in self.eventos if x.get("estado") in ("PREPARACION", "CONTEO")),
                                                         ids[0] if ids else None)
        self.evento = next((x for x in self.eventos if x["id"] == actual), None)
        self.dd_evento.options = [ft.DropdownOption(key=str(x["id"]), text=f"{x['codigo']} · {x.get('nombre') or ''}") for x in self.eventos]
        self.dd_evento.value = str(actual) if actual else None
        ev = self.evento or {}
        colores = {"PREPARACION": (UI["alerta"], "En preparación"), "CONTEO": (UI["acento"], "Contando"),
                   "CERRADO": (UI["exito"], "Cerrado"), "ANULADO": (UI["texto_3"], "Anulado")}
        c, txt = colores.get(ev.get("estado"), (UI["texto_3"], "Sin inventario"))
        self.chip_estado.content = _chip(txt, c)
        fotos = []
        if ev.get("foto_ns_en"):
            fotos.append(f"NetSuite {_fh(ev['foto_ns_en'])[:5]} {_hora(ev['foto_ns_en'])}")
        if self.cfg["wms"] and ev.get("foto_wms_en"):
            fotos.append(f"WMS {_fh(ev['foto_wms_en'])[:5]} {_hora(ev['foto_wms_en'])}")
        self.lbl_fotos.value = ("Fotos: " + " · ".join(fotos)) if fotos else ""

    def _cambiar_evento(self, e=None):
        try:
            i = int(self.dd_evento.value)
        except (TypeError, ValueError):
            return
        self.evento = next((x for x in self.eventos if x["id"] == i), None)
        self.refrescar()

    def _nuevo(self, e=None):
        hoy = datetime.now()
        meses = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"]
        txt = self._campo("Nombre", f"Inventario {self.cfg['nombre']} {meses[hoy.month - 1]} {hoy.year}", 420)
        practica = ft.Checkbox(label="Es de práctica (capacitación): después se anula", value=False,
                               label_style=ft.TextStyle(size=12, color=UI["texto_2"]))

        def crear(ev):
            nombre = (txt.value or "").strip() + (" · PRÁCTICA" if practica.value else "")
            try:
                r = self._rpc("inv_crear", {"p_nombre": nombre, "p_usuario": self._usuario()})
                self._cerrar_dialogo()
                self.evento = r
                self._notificar(f"Inventario {r.get('codigo')} creado.", "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se pudo crear: {_error(ex)}", "#B91C1C")
        self._dialogo(f"Nuevo inventario de {self.cfg['nombre']}", ft.Column([txt, practica], tight=True, spacing=10),
                      [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton("Crear", ft.Icons.ADD_ROUNDED, crear)], 460)

    def _anular(self, e=None):
        def hacer():
            try:
                self._rpc("inv_anular", {"p_inv": self._inv, "p_usuario": self._usuario()})
                self._notificar("Inventario anulado.", "#047857")
            except Exception as ex:
                self._notificar(f"No se pudo anular: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._confirmar("Anular inventario", f"Se descarta {(self.evento or {}).get('codigo')} con sus tareas y conteos.",
                        hacer, "Anular", "peligro")

    # ================================================================== 1. preparación
    def _cargar_preparacion(self):
        try:
            self.maestra = list(self._rpc("maestra_lista") or [])
            self.ubicaciones = list(self._rpc("ubicaciones_lista") or [])
        except Exception as ex:
            self._notificar(f"No se pudo leer {self.cfg['nombre']}: {_error(ex)}", "#B91C1C")
        self.tablero = {}
        if self._inv:
            try:
                self.tablero = dict(self._rpc("inv_tablero", {"p_inv": self._inv}) or {})
            except Exception as ex:
                self._notificar(f"No se pudo leer el inventario: {_error(ex)}", "#B91C1C")
        self._cargar_usuarios()
        ev, res = self.evento or {}, self.tablero.get("resumen") or {}
        activas = [u for u in self.ubicaciones if u.get("activo")]
        zonas = len({u.get("pasillo") for u in activas})
        sin_caja = sum(1 for m in self.maestra if int(m.get("unidades_por_caja") or 1) == 1)
        conteo = ev.get("estado") == "CONTEO"
        hay_conteos = any(u.get("contadas") for u in self.tablero.get("usuarios") or [])
        sin_asig = int(res.get("sin_asignar") or 0)
        boton = lambda txt, ico, fn, tipo="secundario", dis=False: ui_boton(txt, ico, fn, tipo, disabled=dis)
        desde = "Traer del WMS" if self.cfg["maestra"] == "WMS" else "Traer de NetSuite"
        fn_maestra = self._maestra_wms if self.cfg["maestra"] == "WMS" else self._maestra_netsuite
        pasos = [
            self._paso(bool(self.maestra), 1, "Productos",
                       f"{_n(len(self.maestra))} productos" + (f" · {_n(sin_caja)} con caja = 1 (revisar)" if sin_caja else ""),
                       [boton(desde, _ic("CLOUD_DOWNLOAD_ROUNDED", "CLOUD_ROUNDED"), fn_maestra),
                        boton("Ver y editar", ft.Icons.EDIT_NOTE_ROUNDED, self._dialogo_productos, "texto"),
                        boton("Excel", ft.Icons.UPLOAD_FILE_ROUNDED, lambda e: self._importar("MAESTRA"), "texto")],
                       aviso=bool(sin_caja)),
            self._paso(bool(activas), 2, "Ubicaciones y etiquetas",
                       f"{_n(len(activas))} ubicaciones en {_n(zonas)} pasillos o zonas" if activas else "Créelas antes de iniciar",
                       ([boton("Traer del WMS", _ic("CLOUD_DOWNLOAD_ROUNDED", "CLOUD_ROUNDED"), self._ubicaciones_wms)]
                        if self.cfg["wms"] else []) +
                       [boton("Crear", ft.Icons.ADD_LOCATION_ALT_ROUNDED, self._dialogo_generar),
                        boton("Ver e imprimir", _ic("QR_CODE_2_ROUNDED", "QR_CODE_ROUNDED"), self._dialogo_ubicaciones, "texto"),
                        boton("Excel", ft.Icons.UPLOAD_FILE_ROUNDED, lambda e: self._importar("UBICACIONES"), "texto")]),
            self._paso(self._abierto or ev.get("estado") == "CERRADO", 3, "Inventario",
                       f"{ev.get('codigo')} · {ev.get('nombre') or ''}" if ev else "Créelo con «Nuevo inventario»",
                       [boton("Anular", ft.Icons.BLOCK_ROUNDED, self._anular, "texto")] if self._abierto else []),
            self._paso(conteo, 4, "Tareas de conteo (un ID por ubicación)",
                       f"{_n(res.get('ubicaciones'))} ubicaciones listas para contar" if conteo
                       else "Se generan desde las ubicaciones activas",
                       [boton("Generar" if not conteo else "Regenerar", ft.Icons.PLAYLIST_ADD_CHECK_ROUNDED, self._iniciar,
                              "primario" if not conteo else "texto", dis=not self._abierto or hay_conteos or not activas)]),
        ]
        foto_ok = bool(ev.get("foto_ns_en")) and (not self.cfg["wms"] or bool(ev.get("foto_wms_en")))
        acciones_foto = [boton("NetSuite", _ic("CLOUD_DOWNLOAD_ROUNDED", "CLOUD_ROUNDED"), self._foto_ns, dis=not self._abierto)]
        if self.cfg["wms"]:
            acciones_foto.insert(0, boton("WMS", _ic("WAREHOUSE_OUTLINED", "INVENTORY_2_OUTLINED"), self._foto_wms,
                                          dis=not self._abierto or hay_conteos))
        det_foto = []
        if self.cfg["wms"]:
            det_foto.append("WMS " + ("tomada" if ev.get("foto_wms_en") else "pendiente (antes de contar)"))
        det_foto.append("NetSuite " + ("tomada" if ev.get("foto_ns_en") else "pendiente"))
        pasos.append(self._paso(foto_ok, 5, "Foto del stock del sistema", " · ".join(det_foto), acciones_foto))
        pasos.append(self._paso(conteo and not sin_asig, 6, "Asignar contadores",
                                (f"Faltan {_n(sin_asig)} ubicaciones sin contador" if sin_asig else "Todo asignado") if conteo
                                else "Después de generar las tareas", aviso=bool(conteo and sin_asig)))
        self.col_pasos.controls = pasos
        self._pintar_asignacion()

    def _cargar_usuarios(self):
        if self.usuarios:
            return
        try:
            todos = [u for u in (supabase.table("wms_usuarios").select("usuario,nombre_completo,bodega,activo").execute().data or [])
                     if u.get("activo") is not False]
        except Exception:
            todos = []
        propios = [u for u in todos if str(u.get("bodega") or "").upper().replace("Ó", "O").startswith(self.cfg["bodega"].upper())
                   or (self.pre == "pe" and es_bodega_peru(u.get("bodega")))]
        self.usuarios = sorted(propios or todos, key=lambda x: str(x.get("usuario") or ""))
        self.dd_asig_usuario.options = [ft.DropdownOption(key="", text="— Sin contador —")] + [
            ft.DropdownOption(key=str(u["usuario"]).upper(), text=f"{u['usuario']} · {u.get('nombre_completo') or ''}") for u in self.usuarios]

    def _pintar_asignacion(self):
        self.t_asig.rows = []
        for p in self.tablero.get("pasillos") or []:
            pas, tipo = p.get("pasillo"), p.get("tipo")
            d = ft.Dropdown(dense=True, width=240, value=str(p.get("asignado") or ""), options=self.dd_asig_usuario.options,
                            bgcolor=UI["input"], border_color=UI["borde"] if p.get("asignado") else UI["alerta"],
                            text_style=ft.TextStyle(size=12, color=UI["texto"]), disabled=not self._abierto)

            def cambio(e, pas=pas, tipo=tipo, d=d):
                self._asignar(pas, tipo, d.value or None)
            d.on_change = cambio
            d.on_select = cambio
            self.t_asig.rows.append(ft.DataRow(cells=[
                ft.DataCell(_t(pas, 12.5, peso=ft.FontWeight.W_600)), ft.DataCell(_t(str(tipo).title(), 12, UI["texto_2"])),
                ft.DataCell(_t(_n(p.get("total")), 12)), ft.DataCell(d)]))
        if not self.t_asig.rows:
            self.t_asig.rows = self._fila_vacia("Aparece al generar las tareas de conteo.", 4)

    def _asignar(self, pasillo, tipo, usuario):
        try:
            self._rpc("inv_asignar", {"p_inv": self._inv, "p_pasillo": pasillo, "p_tipo": tipo, "p_asignado": usuario,
                                      "p_usuario": self._usuario()})
            self._notificar(f"{pasillo} {str(tipo).title()} → {usuario or 'sin contador'}", "#047857")
        except Exception as ex:
            self._notificar(f"No se pudo asignar: {_error(ex)}", "#B91C1C")
        self._cargar_preparacion()
        self._update()

    def _asignar_masivo(self, e=None):
        pasillos = [p.strip().upper() for p in str(self.txt_asig_pasillos.value or "").replace(";", ",").split(",") if p.strip()]
        if not pasillos or not self._inv:
            self._notificar("Escriba los pasillos o zonas separados por coma.", "#D97706")
            return
        tipos = [k for k, _ in TIPOS] if self.dd_asig_tipo.value == "TODOS" else [self.dd_asig_tipo.value]
        existentes = {(p.get("pasillo"), p.get("tipo")) for p in self.tablero.get("pasillos") or []}
        n = 0
        for pas in pasillos:
            for t in tipos:
                if (pas, t) not in existentes:
                    continue
                try:
                    self._rpc("inv_asignar", {"p_inv": self._inv, "p_pasillo": pas, "p_tipo": t,
                                              "p_asignado": self.dd_asig_usuario.value or None, "p_usuario": self._usuario()})
                    n += 1
                except Exception as ex:
                    self._notificar(f"No se pudo asignar {pas}: {_error(ex)}", "#B91C1C")
        self._notificar(f"{n} pasillo(s) asignado(s)." if n else "Esos pasillos no tienen tareas de ese tipo.", "#047857" if n else "#D97706")
        self._cargar_preparacion()
        self._update()

    def _iniciar(self, e=None):
        def hacer():
            try:
                r = self._rpc("inv_iniciar", {"p_inv": self._inv, "p_usuario": self._usuario()})
                self._notificar(f"Tareas creadas: {_n(r.get('ubicaciones'))} ubicaciones.", "#047857")
            except Exception as ex:
                self._notificar(f"No se crearon las tareas: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._confirmar("Generar tareas de conteo", "Un ID de conteo por cada ubicación activa. Se puede repetir mientras nadie "
                        "haya contado (por ejemplo si agregó ubicaciones).", hacer, "Generar")

    # ---------- productos
    def _dialogo_productos(self, e=None):
        buscar = self._campo("Buscar SKU, descripción o código", "", 300)
        t = self._tabla(["SKU", "Descripción", "Código de barras", "Caja (UN)", ""], (3,))

        def pintar(e=None):
            q = str(buscar.value or "").strip().upper()
            filas = [m for m in self.maestra if not q or q in f"{m.get('sku')} {m.get('descripcion') or ''} {m.get('codigo_barras') or ''}".upper()]
            t.rows = [ft.DataRow(cells=[
                ft.DataCell(_t(m.get("sku"), 12, peso=ft.FontWeight.W_600)),
                ft.DataCell(_t((m.get("descripcion") or "")[:48], 12, UI["texto_2"])),
                ft.DataCell(_t(m.get("codigo_barras") or "—", 12, UI["texto_2"])),
                ft.DataCell(_t(_n(m.get("unidades_por_caja")), 12, UI["alerta"] if int(m.get("unidades_por_caja") or 1) == 1 else UI["texto"])),
                ft.DataCell(ft.IconButton(ft.Icons.EDIT_OUTLINED, icon_size=16, icon_color=UI["acento"], tooltip="Editar",
                                          on_click=lambda e, x=m: self._editar_producto(x))),
            ]) for m in filas[:300]] or self._fila_vacia("Sin productos.", 5)
            self._update()
        buscar.on_change = pintar
        pintar()
        self._dialogo(f"Productos de {self.cfg['nombre']} ({_n(len(self.maestra))})", ft.Column([
            ft.Row([buscar, ui_boton("Etiquetas de estos productos", _ic("QR_CODE_2_ROUNDED", "QR_CODE_ROUNDED"),
                                     lambda e: self._etiquetas_productos(buscar.value), "texto")], spacing=8, wrap=True),
            ui_tabla(t, 420, encabezado_fijo=True)], spacing=10),
            [ui_boton("Cerrar", None, self._cerrar_dialogo, "texto")], 820, 520)

    def _editar_producto(self, m):
        txt_caja = self._campo("Unidades por caja", str(m.get("unidades_por_caja") or 1), 160)
        txt_ean = self._campo("Código de barras", m.get("codigo_barras") or "", 220)

        def guardar(e):
            try:
                self._rpc("maestra_editar", {"p_sku": m.get("sku"), "p_unidades_por_caja": int(str(txt_caja.value or "1").strip() or 1),
                                             "p_codigo_barras": txt_ean.value})
                m["unidades_por_caja"] = int(str(txt_caja.value or "1").strip() or 1)
                m["codigo_barras"] = txt_ean.value or m.get("codigo_barras")
                self._cerrar_dialogo()
                self._notificar(f"{m.get('sku')} guardado.", "#047857")
                self._cargar_preparacion()
                self._update()
            except ValueError:
                self._notificar("Las unidades por caja deben ser un número entero.", "#D97706")
            except Exception as ex:
                self._notificar(f"No se guardó: {_error(ex)}", "#B91C1C")
        self._dialogo(f"{m.get('sku')}", ft.Column([_t(m.get("descripcion") or "", 12, UI["texto_2"]),
                                                     ft.Row([txt_caja, txt_ean], spacing=10)], tight=True, spacing=10),
                      [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton("Guardar", ft.Icons.SAVE_ROUNDED, guardar)], 460)

    def _maestra_wms(self, e=None):
        try:
            r = self._rpc("maestra_desde_wms")
            self._notificar(f"Productos traídos de la maestra del WMS: {_n(r.get('cargados'))} ({_n(r.get('total'))} en total).", "#047857")
        except Exception as ex:
            self._notificar(f"No se pudieron traer: {_error(ex)}", "#B91C1C")
        self.refrescar()

    def _ns_leer(self, q):
        """(df, cortada). Consulta ordenada y, si NetSuite no la acepta, la original."""
        for qq in (_suiteql_ordenada(q), q):
            try:
                df = consultar_netsuite(qq, max_registros=100000)
            except TypeError:
                df = consultar_netsuite(qq)
            except Exception:
                df = None
            if df is not None and not df.empty and obtener_ultimo_error_netsuite():
                return None, True
            if df is not None and not df.empty:
                return df, False
        return None, False

    def _consultar_ns(self, consultas):
        """NetSuite entrega como máximo 5.000 filas por consulta (las fotos anteriores quedaron cortadas justo en
        5.000). Las consultas de stock (inventorybalance) se leen una ubicación de NetSuite a la vez."""
        if consultar_netsuite is None:
            return None, -1
        if consultas and all("FROM inventorybalance ib" in q and "WHERE NVL(ib.quantityonhand, 0) <> 0" in q for q in consultas):
            locs, _c = self._ns_leer("""SELECT ib.location AS loc_id FROM inventorybalance ib
                                         WHERE NVL(ib.quantityonhand, 0) <> 0 GROUP BY ib.location""")
            if locs is not None and not locs.empty:
                locs.columns = [str(c).lower() for c in locs.columns]
                ids = [int(float(x)) for x in locs["loc_id"].dropna().tolist()]
                partes, var = [], None
                for loc in ids:
                    d_loc = None
                    for i in (range(len(consultas)) if var is None else [var]):
                        d_loc, cortada = self._ns_leer(consultas[i].replace(
                            "WHERE NVL(ib.quantityonhand, 0) <> 0", f"WHERE NVL(ib.quantityonhand, 0) <> 0 AND ib.location = {loc}"))
                        if cortada:
                            return None, -1
                        if d_loc is not None:
                            var = i
                            break
                    if d_loc is None or len(d_loc) >= 5000:
                        return None, -1      # una ubicación sin leer o en el tope: foto incompleta, no se usa
                    partes.append(d_loc.rename(columns=lambda c: str(c).lower()))
                if partes:
                    df = pd.concat(partes, ignore_index=True)
                    for col in ("cantidad", "costo_unit"):
                        if col in df.columns:
                            df[col] = pd.to_numeric(df[col], errors="coerce")
                    if "cantidad" in df.columns:
                        df["cantidad"] = df["cantidad"].fillna(0)
                    if "ubicacion_ns" in df.columns:
                        df["ubicacion_ns"] = df["ubicacion_ns"].fillna("").astype(str).str.strip()
                    return df, var
        for i, qq in enumerate(consultas):
            for q in (_suiteql_ordenada(qq), qq):
                try:
                    df = consultar_netsuite(q, max_registros=100000)
                except TypeError:
                    df = consultar_netsuite(q)
                except Exception:
                    df = None
                if df is not None and not df.empty and obtener_ultimo_error_netsuite():
                    # NetSuite cortó a mitad de la lectura: incompleto no sirve (faltarían bodegas). El error queda
                    # en obtener_ultimo_error_netsuite() y el que llama lo muestra.
                    return None, -1
                if df is not None and not df.empty:
                    break
            if df is not None and not df.empty:
                df.columns = [str(c).lower() for c in df.columns]
                for col in ("cantidad", "costo_unit"):
                    if col in df.columns:
                        df[col] = pd.to_numeric(df[col], errors="coerce")
                if "cantidad" in df.columns:
                    df["cantidad"] = df["cantidad"].fillna(0)
                if "ubicacion_ns" in df.columns:
                    df["ubicacion_ns"] = df["ubicacion_ns"].fillna("").astype(str).str.strip()
                return df, i
        return None, -1

    def _elegir_ubicaciones_ns(self, totales: dict, titulo: str, al_elegir, preseleccion=None):
        totales = {str(u or ""): float(t or 0) for u, t in totales.items()}
        sugeridas = [u for u in totales if any(k in u.upper() for k in self.cfg["palabras_ns"])]
        if preseleccion:
            sugeridas = [u for u in totales if u in set(preseleccion)] or sugeridas
        checks, filas = {}, []
        for u, t in sorted(totales.items(), key=lambda kv: -kv[1]):
            chk = ft.Checkbox(value=u in sugeridas, active_color=UI["acento"], check_color="#FFFFFF")
            checks[u] = chk

            def alternar(e, chk=chk):
                chk.value = not chk.value
                self._update()
            filas.append(ft.Container(padding=ft.Padding.symmetric(horizontal=8, vertical=2), border_radius=6, ink=True,
                                      on_click=alternar, bgcolor=UI["card_alt"],
                                      content=ft.Row([chk, _t(u or "(sin ubicación)", 13, peso=ft.FontWeight.W_600),
                                                      ft.Container(expand=True), _t(f"{_n(t)} UN", 12.5, UI["texto_2"])], spacing=10)))

        def ok(e):
            elegidas = [u for u, c in checks.items() if c.value]
            if not elegidas:
                self._notificar("Marque al menos una ubicación de NetSuite.", "#D97706")
                return
            self._cerrar_dialogo()
            al_elegir(elegidas)
        self._dialogo(titulo, ft.Column([_t(f"Marque las ubicaciones de NetSuite que son de {self.cfg['nombre']}.", 12, UI["texto_2"])]
                                        + filas, spacing=6, scroll=ft.ScrollMode.AUTO),
                      [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton("Continuar", None, ok)], 560, 380)

    def _maestra_netsuite(self, e=None):
        self._notificar("Leyendo productos de NetSuite (puede tardar un minuto)...")
        df, _ = self._consultar_ns(Q_MAESTRA_NS)
        if df is None:
            self._notificar(f"NetSuite no devolvió productos: {obtener_ultimo_error_netsuite() or 'sin datos'}", "#B91C1C")
            return

        def cargar(elegidas):
            sub = df[df["ubicacion_ns"].isin(elegidas)].drop_duplicates("sku")
            filas = [{k: (None if str(v) in ("", "None", "nan") else str(v)) for k, v in {
                "sku": r.get("sku"), "descripcion": r.get("descripcion") if "descripcion" in sub.columns else "",
                "codigo_barras": r.get("codigo_barras") if "codigo_barras" in sub.columns else "", "ns_id": r.get("ns_id")}.items()}
                for _, r in sub.iterrows()]
            try:
                r = self._rpc("maestra_cargar", {"p_filas": filas})
                self._notificar(f"Productos actualizados: {_n(r.get('cargados'))} desde NetSuite ({_n(r.get('total'))} en total).", "#047857")
            except Exception as ex:
                self._notificar(f"No se guardaron los productos: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._elegir_ubicaciones_ns(df.groupby("ubicacion_ns")["cantidad"].sum().to_dict(), f"Productos de {self.cfg['nombre']} desde NetSuite", cargar)

    def _etiquetas_productos(self, filtro=""):
        q = str(filtro or "").strip().upper()
        lista = [m for m in self.maestra if m.get("activo") and (not q or q in f"{m.get('sku')} {m.get('descripcion') or ''}".upper())]
        if not lista:
            self._notificar("No hay productos para imprimir.", "#D97706")
            return
        ruta = self._ruta("Etiquetas_Productos", "pdf")
        try:
            pdf_etiquetas_productos(lista, ruta, sede=self.cfg["corto"])
            self._notificar(f"{len(lista)} etiquetas de productos.", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"No se generaron las etiquetas: {_error(ex)}", "#B91C1C")

    # ---------- ubicaciones
    def _ubicaciones_wms(self, e=None):
        try:
            r = self._rpc("ubicaciones_desde_wms", {"p_bodega": self.cfg["bodega"], "p_usuario": self._usuario()})
            self._notificar(f"Ubicaciones del WMS de {self.cfg['nombre']}: {_n(r.get('total'))} activas.", "#047857")
        except Exception as ex:
            self._notificar(f"No se pudieron traer: {_error(ex)}", "#B91C1C")
        self.refrescar()

    def _dialogo_generar(self, e=None):
        t_pas, t_col = self._campo("Pasillos o zonas (A, B, PISO)", "", 230), self._campo("Columnas", "10", 100)
        t_niv, t_pick = self._campo("Niveles", "4", 90), self._campo("Nivel de picking", "1", 130)

        def crear(ev):
            try:
                pasillos = [p.strip().upper() for p in str(t_pas.value or "").replace(";", ",").split(",") if p.strip()]
                cols, niv, pick = int(t_col.value), int(t_niv.value), int(t_pick.value or 1)
            except ValueError:
                self._notificar("Columnas, niveles y nivel de picking deben ser números.", "#D97706")
                return
            if not pasillos:
                self._notificar("Escriba los pasillos o zonas.", "#D97706")
                return
            try:
                r = self._rpc("ubicaciones_generar", {"p_pasillos": pasillos, "p_columnas": cols, "p_niveles": niv,
                                                      "p_nivel_picking": pick, "p_usuario": self._usuario()})
                self._cerrar_dialogo()
                self._notificar(f"{_n(r.get('creadas'))} ubicaciones nuevas ({_n(r.get('total'))} activas).", "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se crearon: {_error(ex)}", "#B91C1C")
        self._dialogo("Crear ubicaciones", ft.Column([
            _t("Formato PASILLO-COLUMNA-NIVEL (A-01-01). El nivel de picking queda como Picking y el resto como Altura. "
               "Para zonas de piso (Concepción) use Columnas = número de zonas y Niveles = 1, o cárguelas por Excel "
               "(columnas codigo, tipo, pasillo).", 12, UI["texto_2"]),
            ft.Row([t_pas, t_col, t_niv, t_pick], spacing=8, wrap=True)], tight=True, spacing=10),
            [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton("Crear", ft.Icons.ADD_LOCATION_ALT_ROUNDED, crear)], 620)

    def _dialogo_ubicaciones(self, e=None):
        por = {}
        for u in self.ubicaciones:
            if u.get("activo"):
                d = por.setdefault(u.get("pasillo"), {"ALTURA": 0, "PICKING": 0, "PISO": 0})
                d[u.get("tipo")] = d.get(u.get("tipo"), 0) + 1
        t = self._tabla(["Pasillo / zona", "Altura", "Picking", "Piso", "Total", "Imprimir"], (1, 2, 3, 4))
        t.rows = [ft.DataRow(cells=[
            ft.DataCell(_t(p, 12.5, peso=ft.FontWeight.W_600)), ft.DataCell(_t(_n(d["ALTURA"]), 12)),
            ft.DataCell(_t(_n(d["PICKING"]), 12)), ft.DataCell(_t(_n(d["PISO"]), 12)), ft.DataCell(_t(_n(sum(d.values())), 12)),
            ft.DataCell(ft.Row([
                ft.TextButton("Etiquetas", on_click=lambda e, x=p: self._imprimir_ubicaciones(x, False)),
                ft.TextButton("Carteles", on_click=lambda e, x=p: self._imprimir_ubicaciones(x, True))], spacing=0, tight=True)),
        ]) for p, d in sorted(por.items())] or self._fila_vacia("Sin ubicaciones.", 6)
        self._dialogo(f"Ubicaciones de {self.cfg['nombre']}", ft.Column([
            _t("Etiquetas: código de barras + QR para pegar en cada ubicación. Carteles INVENTARIADO: se pegan al guardar "
               "cada conteo (se imprimen antes, por pasillo, en orden de recorrido).", 12, UI["texto_2"]),
            ft.Row([ui_boton("Etiquetas de todas", _ic("QR_CODE_2_ROUNDED", "QR_CODE_ROUNDED"),
                             lambda e: self._imprimir_ubicaciones(None, False), "secundario"),
                    ui_boton("Carteles de todas", _ic("VERIFIED_ROUNDED", "TASK_ALT_ROUNDED"),
                             lambda e: self._imprimir_ubicaciones(None, True), "secundario")], spacing=8),
            ui_tabla(t, 360, encabezado_fijo=True)], spacing=10),
            [ui_boton("Cerrar", None, self._cerrar_dialogo, "texto")], 720, 520)

    def _imprimir_ubicaciones(self, pasillo, carteles):
        lista = sorted([u for u in self.ubicaciones if u.get("activo") and (pasillo is None or u.get("pasillo") == pasillo)],
                       key=lambda u: (u.get("pasillo") or "", u.get("orden") or 0, u.get("codigo")))
        if not lista:
            self._notificar("No hay ubicaciones para imprimir.", "#D97706")
            return
        ruta = self._ruta(("Carteles_INVENTARIADO" if carteles else "Etiquetas_Ubicaciones") + f"_{pasillo or 'todas'}", "pdf")
        try:
            if carteles:
                pdf_carteles_preimpresos(lista, ruta, (self.evento or {}).get("codigo") or "", sede=self.cfg["corto"])
            else:
                pdf_etiquetas_ubicaciones(lista, ruta, sede=self.cfg["corto"])
            self._notificar(f"{len(lista)} {'carteles generados' if carteles else 'etiquetas generadas'}.", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"No se generó el PDF: {_error(ex)}", "#B91C1C")

    # ---------- fotos del sistema
    def _foto_wms(self, e=None):
        def hacer():
            try:
                r = self._rpc("inv_foto_wms", {"p_inv": self._inv, "p_bodega": self.cfg["bodega"], "p_usuario": self._usuario()})
                self._notificar(f"Foto del WMS: {_n(r.get('filas'))} registros, {_n(r.get('unidades'))} UN.", "#047857")
            except Exception as ex:
                self._notificar(f"No se tomó la foto: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._confirmar("Fotografiar el WMS", f"Copia el stock actual del WMS de {self.cfg['nombre']} a este inventario. "
                        "Tómela con la bodega detenida, justo antes de contar.", hacer, "Fotografiar")

    def _foto_ns(self, e=None):
        self._notificar("Leyendo el stock de NetSuite (puede tardar un minuto)...")
        df, i = self._consultar_ns(Q_FOTO_NS)
        if df is None:
            self._notificar(f"NetSuite no devolvió stock: {obtener_ultimo_error_netsuite() or 'sin datos'}", "#B91C1C")
            return
        sin_lote = i == 2
        filas = [{"ubicacion_ns": _limpio(r.get("ubicacion_ns")), "sku": _limpio(r.get("sku")).upper(),
                  "lote": "" if sin_lote else _limpio(r.get("lote")),
                  "vencimiento": "" if sin_lote else _limpio(r.get("vencimiento")),
                  "cantidad": float(_limpio(r.get("cantidad")) or 0),
                  "costo_unit": float(r["costo_unit"]) if "costo_unit" in df.columns and pd.notna(r.get("costo_unit")) else None}
                 for _, r in df.iterrows()]

        def guardar(elegidas):
            try:
                r = self._rpc("inv_cargar_foto_ns", {"p_inv": self._inv, "p_filas": [f for f in filas if f["ubicacion_ns"] in elegidas],
                                                     "p_ubicaciones_ns": elegidas, "p_usuario": self._usuario()})
                self._notificar(f"Foto de NetSuite: {_n(r.get('filas'))} filas" + (" (sin lotes)." if sin_lote else "."), "#047857")
            except Exception as ex:
                self._notificar(f"No se guardó la foto: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._elegir_ubicaciones_ns(df.groupby("ubicacion_ns")["cantidad"].sum().to_dict(), f"Foto de NetSuite · {self.cfg['nombre']}", guardar)

    # ================================================================== 2. avance
    def _cargar_avance(self):
        if not self._inv:
            self.lbl_pct.value, self.lbl_av.value, self.barra_av.value = "—", "Sin inventario.", 0
            for k_, d_ in ((self.k_av_cont, self.d_av_cont), (self.k_av_rec, self.d_av_rec), (self.k_av_vac, self.d_av_vac),
                           (self.k_av_sin, self.d_av_sin)):
                k_.value, d_.value = "—", ""
            self.t_pas.rows, self.t_ult.rows = self._fila_vacia("Sin inventario.", 7), self._fila_vacia("", 8)
            self.t_usr.rows = self._fila_vacia("Sin inventario.", 10)
            self.t_rec.rows = self._fila_vacia("Sin inventario.", 6)
            return
        try:
            self.tablero = dict(self._rpc("inv_tablero", {"p_inv": self._inv}) or {})
        except Exception as ex:
            self._notificar(f"No se pudo leer el avance: {_error(ex)}", "#B91C1C")
            return
        tb, res = self.tablero, self.tablero.get("resumen") or {}
        tot, cont = int(res.get("ubicaciones") or 0), int(res.get("contadas") or 0)
        self.lbl_pct.value = _pct(cont / tot if tot else None)
        partes = [f"{_n(cont)} de {_n(tot)} ubicaciones"]
        if res.get("en_reconteo"):
            partes.append(f"{_n(res.get('en_reconteo'))} en reconteo")
        if res.get("vacias"):
            partes.append(f"{_n(res.get('vacias'))} vacías")
        if res.get("sin_asignar"):
            partes.append(f"{_n(res.get('sin_asignar'))} sin contador")
        if res.get("skus_nuevos"):
            partes.append(f"{_n(res.get('skus_nuevos'))} SKU fuera de la maestra")
        self.lbl_av.value = " · ".join(partes)
        self.k_av_cont.value = _pct(cont / tot if tot else None)
        self.d_av_cont.value = f"{_n(cont)} de {_n(tot)} ubicaciones"
        self.k_av_rec.value = _n(res.get("en_reconteo") or 0)
        self.d_av_rec.value = "las cuenta otro contador"
        self.k_av_vac.value = _n(res.get("vacias") or 0)
        self.d_av_vac.value = "ubicaciones sin stock"
        self.k_av_sin.value = _n(res.get("sin_asignar") or 0)
        self.d_av_sin.value = "asígnelas en Preparación" if res.get("sin_asignar") else "todo asignado"
        self.barra_av.value = cont / tot if tot else 0
        self.lbl_hora.value = f"Actualizado {datetime.now():%H:%M:%S}"
        ritmo = {u.get("usuario"): u for u in tb.get("usuarios") or []}
        self.t_usr.rows = []
        for u in tb.get("usuarios") or []:
            tot_u, cont_u = int(u.get("total") or 0), int(u.get("contadas") or 0)
            sin = u.get("usuario") == "SIN ASIGNAR"
            col = UI["alerta"] if sin else UI["texto"]
            self.t_usr.rows.append(ft.DataRow(cells=[ft.DataCell(_t(v, 12, c)) for v, c in [
                (u.get("usuario"), col), ((u.get("pasillos") or "")[:60], UI["texto_2"]), (_n(tot_u), col), (_n(cont_u), col),
                (_n(u.get("pendientes")), col), (_pct(cont_u / tot_u if tot_u else None), UI["acento"]),
                (_n(u.get("reconteos_pend")), UI["alerta"] if u.get("reconteos_pend") else col), (_n(u.get("vacias")), col),
                (u.get("ritmo_hora") if u.get("ritmo_hora") is not None else "—", col), (_hora(u.get("ultimo")) or "—", col)]]))
        if not self.t_usr.rows:
            self.t_usr.rows = self._fila_vacia("Todavía no hay contadores asignados.", 10)
        self.t_pas.rows = []
        for p in tb.get("pasillos") or []:
            t, c = int(p.get("total") or 0), int(p.get("contadas") or 0)
            u = ritmo.get(p.get("asignado")) or {}
            self.t_pas.rows.append(ft.DataRow(cells=[
                ft.DataCell(_t(f"{p.get('pasillo')} · {str(p.get('tipo') or '').title()}", 12.5, peso=ft.FontWeight.W_600)),
                ft.DataCell(_t(p.get("asignado") or "SIN CONTADOR", 12, UI["texto"] if p.get("asignado") else UI["alerta"])),
                ft.DataCell(_t(f"{_n(c)} / {_n(t)}", 12)),
                ft.DataCell(ft.Row([ft.ProgressBar(value=c / t if t else 0, width=90, height=6, color=UI["exito"] if c == t and t else UI["acento"],
                                                   bgcolor=UI["card_alt"]), _t(_pct(c / t if t else None), 11.5, UI["texto_2"])], spacing=6)),
                ft.DataCell(_t(_n(p.get("en_reconteo")) if p.get("en_reconteo") else "—", 12, UI["alerta"] if p.get("en_reconteo") else UI["texto_3"])),
                ft.DataCell(_t(u.get("ritmo_hora") if u.get("ritmo_hora") is not None else "—", 12, UI["texto_2"])),
                ft.DataCell(_t(_hora(u.get("ultimo")) or "—", 12, UI["texto_2"])),
            ]))
        if not self.t_pas.rows:
            self.t_pas.rows = self._fila_vacia("Genere las tareas en Preparación.", 7)
        self._pintar_agregadas()
        opciones = [ft.DropdownOption(key=str(u["usuario"]).upper(), text=str(u["usuario"])) for u in self.usuarios] if self.usuarios else []
        rec = tb.get("reconteos") or []
        self.t_rec.rows = [] if rec else self._fila_vacia("No hay reconteos pendientes.", 6)
        for r in rec:
            d = ft.Dropdown(dense=True, width=170, value=r.get("asignado_a") or None, options=opciones, bgcolor=UI["input"],
                            border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]))

            def cambio(e, tid=r["id"], d=d):
                try:
                    self._rpc("inv_asignar_tarea", {"p_tarea": tid, "p_asignado": d.value})
                except Exception as ex:
                    self._notificar(f"No se pudo asignar: {_error(ex)}", "#B91C1C")
                self._cargar_avance()
                self._update()
            d.on_change = cambio
            d.on_select = cambio
            self.t_rec.rows.append(ft.DataRow(cells=[
                ft.DataCell(_t(r.get("conteo"), 12)), ft.DataCell(_t(r.get("ubicacion"), 12.5, peso=ft.FontWeight.W_600)),
                ft.DataCell(_t(r.get("ronda"), 12, UI["alerta"])), ft.DataCell(_t((r.get("motivo") or "")[:40], 12, UI["texto_2"])),
                ft.DataCell(_t(r.get("contaron") or "", 12, UI["texto_2"])), ft.DataCell(d)]))
        self.t_ult.rows = [ft.DataRow(
            on_select_change=lambda e, u=c.get("ubicacion"): self._detalle_ubicacion(u),
            cells=[ft.DataCell(_t(_hora(c.get("contado_en")), 12, UI["texto_2"])), ft.DataCell(_t(c.get("conteo"), 12)),
                   ft.DataCell(_t(c.get("ubicacion"), 12.5, peso=ft.FontWeight.W_600)), ft.DataCell(_t(c.get("usuario"), 12)),
                   ft.DataCell(_t(_n(c.get("skus")), 12)), ft.DataCell(_t(_n(c.get("unidades")), 12)),
                   ft.DataCell(_chip("VACÍA", UI["texto_3"]) if c.get("resultado") == "VACIA"
                               else (_chip(f"Reconteo {c.get('ronda')}", UI["alerta"]) if int(c.get("ronda") or 1) > 1 else _t(""))),
                   ft.DataCell(ft.IconButton(_ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), icon_size=17,
                                             tooltip=f"Mandar {c.get('ubicacion')} a reconteo",
                                             on_click=lambda e, u=c.get("ubicacion"): self._dialogo_elegir_reconteo([u]))
                               if self._abierto else _t(""))])
            for c in (tb.get("ultimos") or [])[:40]] or self._fila_vacia("Todavía no hay conteos.", 8)

    # ------------------------------------------------------------------ ubicaciones agregadas (script 103)
    def _pintar_agregadas(self):
        self._cargar_usuarios()
        if not self.dd_nueva_usr.options:
            self.dd_nueva_usr.options = [ft.DropdownOption(key="", text="Sin contador")] + [
                ft.DropdownOption(key=str(u["usuario"]).upper(), text=str(u["usuario"])) for u in self.usuarios]
            self.dd_nueva_usr.value = ""
        try:
            filas = list(self._rpc("ubicaciones_agregadas", {"p_inv": self._inv}) or []) if self._inv else []
        except Exception as ex:
            msg = _error(ex)
            self.t_agregadas.rows = self._fila_vacia("Falta ejecutar 103_inventario_ubicacion_nueva.sql en Supabase."
                                                     if "agregadas" in msg else f"No se pudo leer: {msg}", 7)
            return
        col_est = {"CONTADA": UI["exito"], "EN_RECONTEO": UI["alerta"], "PENDIENTE": UI["texto_2"]}
        self.t_agregadas.rows = [ft.DataRow(
            on_select_change=lambda e, u=f.get("ubicacion"): self._detalle_ubicacion(u),
            cells=[ft.DataCell(_t(f.get("ubicacion"), 12.5, peso=ft.FontWeight.W_600)),
                   ft.DataCell(_t(str(f.get("tipo") or "").title(), 12, UI["texto_2"])),
                   ft.DataCell(_t(f.get("agregada_por") or "", 12)), ft.DataCell(_t(_hora(f.get("agregada_en")), 12, UI["texto_2"])),
                   ft.DataCell(_t(f.get("asignado_a") or "SIN CONTADOR", 12, UI["texto"] if f.get("asignado_a") else UI["alerta"])),
                   ft.DataCell(_t(str(f.get("estado") or "").replace("_", " ").title(), 12, col_est.get(f.get("estado"), UI["texto"]))),
                   ft.DataCell(_t(_n(f.get("fisico_un")), 12))])
            for f in filas] or self._fila_vacia("Ninguna por ahora.", 7)

    def _agregar_ubicacion(self):
        ubic = str(self.txt_nueva_ubic.value or "").strip().upper()
        if not self._inv or not self._abierto:
            self._notificar("No hay un inventario en conteo.", "#D97706")
            return
        if not ubic:
            self._notificar("Escriba la ubicación que quiere agregar.", "#D97706")
            return
        try:
            r = self._rpc("agregar_ubicacion", {"p_ubicacion": ubic, "p_tipo": self.dd_nueva_tipo.value or None,
                                                "p_asignado": self.dd_nueva_usr.value or "", "p_usuario": self._usuario()}) or {}
        except Exception as ex:
            msg = _error(ex)
            if "agregar_ubicacion" in msg and ("PGRST202" in msg or "Could not find" in msg):
                msg = "falta ejecutar 103_inventario_ubicacion_nueva.sql en Supabase"
            self._notificar(f"No se agregó: {msg}", "#B91C1C")
            return
        self.txt_nueva_ubic.value = ""
        self._notificar(f"{r.get('ubicacion')} {'agregada' if r.get('agregada') else 'ya estaba en el inventario'} "
                        f"({r.get('conteo')}) · {r.get('asignado_a') or 'sin contador'}.",
                        "#047857" if r.get("agregada") else "#D97706")
        self._cargar_avance()
        self._update()

    def _detalle_ubicacion(self, ubicacion):
        try:
            d = list(self._rpc("inv_detalle_ubicacion", {"p_inv": self._inv, "p_ubicacion": ubicacion}) or [])
        except Exception as ex:
            self._notificar(f"No se pudo leer el detalle: {_error(ex)}", "#B91C1C")
            return
        bloques = []
        for c in d:
            bloques.append(_t(f"{c.get('conteo')} · ronda {c.get('ronda')} · "
                              f"{c.get('usuario') or ('pendiente: ' + str(c.get('asignado_a') or 'sin contador'))} · {_hora(c.get('contado_en'))}",
                              13, peso=ft.FontWeight.W_700))
            t = self._tabla(["SKU", "Lote", "Vence", "Cajas", "Sueltas", "Unidades", ""], (3, 4, 5))
            t.rows = [ft.DataRow(cells=[ft.DataCell(_t(v, 12)) for v in (
                l.get("sku"), l.get("lote"), str(l.get("vencimiento") or "")[:10], _n(l.get("cajas")), _n(l.get("sueltas")),
                _n(l.get("unidades")), "SKU nuevo" if l.get("nuevo_sku") else "")]) for l in c.get("lineas") or []]
            if c.get("contado_en"):
                bloques.append(t if t.rows else _t("VACÍA", 12, UI["texto_2"]))
        self._dialogo(f"Ubicación {ubicacion}", ft.Column(bloques, spacing=8, scroll=ft.ScrollMode.AUTO),
                      [ui_boton("Cerrar", None, self._cerrar_dialogo, "texto")], 760, 480)

    # ================================================================== 3. conciliación
    def _cargar_conciliacion(self):
        self.conciliacion, self.zona_gris = {}, []
        if self._inv:
            try:
                self.conciliacion = dict(self._rpc("inv_conciliacion", {"p_inv": self._inv}) or {})
                self.zona_gris = list(self._rpc("inv_zona_gris_lista", {"p_inv": self._inv}) or [])
            except Exception as ex:
                self._notificar(f"No se pudo calcular la conciliación: {_error(ex)}", "#B91C1C")
        self._pintar_conciliacion()

    def _diferente(self, f):
        ok = ("OK", "OK CON ZONA GRIS", "CUADRA, CAMBIA EL LOTE")
        return f.get("clasificacion") not in ok or (f.get("clasificacion_wms") not in (None,) + ok)

    @staticmethod
    def _clasif(dif, fisico, zg, ref):
        if dif == 0:
            return "OK CON ZONA GRIS" if zg > 0 else "OK"
        if fisico == 0 and zg == 0:
            return "NO ENCONTRADO"
        if ref is None:
            return None
        return "SOBRANTE" if dif > 0 else "FALTANTE"

    def _por_sku(self, filas, wms):
        """Suma los lotes de cada SKU (misma regla que la conciliación por lote, script 83)."""
        grupos = {}
        for f in filas:
            g = grupos.setdefault(f.get("sku"), {"sku": f.get("sku"), "descripcion": f.get("descripcion"), "lotes": 0,
                                                 "fisico": 0.0, "zona_gris": 0.0, "ns": None, "wms": None, "valor_dif": None,
                                                 "_ubic": [], "_lotes_dif": 0, "_lotes_dif_wms": 0})
            g["lotes"] += 1
            g["fisico"] += float(f.get("fisico") or 0)
            g["zona_gris"] += float(f.get("zona_gris") or 0)
            if f.get("ns") is not None:
                g["ns"] = (g["ns"] or 0) + float(f.get("ns") or 0)
            if f.get("wms") is not None:
                g["wms"] = (g["wms"] or 0) + float(f.get("wms") or 0)
            if f.get("valor_dif") is not None:
                g["valor_dif"] = (g["valor_dif"] or 0) + float(f.get("valor_dif") or 0)
            for u in str(f.get("ubicaciones") or "").split(","):
                if u.strip() and u.strip() not in g["_ubic"]:
                    g["_ubic"].append(u.strip())
            g["_lotes_dif"] += 1 if f.get("dif") else 0
            g["_lotes_dif_wms"] += 1 if f.get("dif_wms") else 0
        res = []
        for g in grupos.values():
            dif = round(g["fisico"] + g["zona_gris"] - (g["ns"] or 0))
            dif_wms = round(g["fisico"] - (g["wms"] or 0))
            clas = self._clasif(dif, g["fisico"], g["zona_gris"], g["ns"]) or "NO ESTÁ EN NETSUITE"
            if clas == "OK" and g["_lotes_dif"]:
                clas = "CUADRA, CAMBIA EL LOTE"
            clas_w = None
            if wms:
                clas_w = (self._clasif(dif_wms, g["fisico"], 0, g["wms"]) or "NO ESTÁ EN EL WMS")
                if clas_w == "OK" and g["_lotes_dif_wms"]:
                    clas_w = "CUADRA, CAMBIA EL LOTE"
            res.append({**g, "lote": f"{g['lotes']} lote" + ("s" if g["lotes"] != 1 else ""), "dif": dif, "dif_wms": dif_wms,
                        "valor_dif": g["valor_dif"] if dif else None, "ubicaciones": ", ".join(g["_ubic"]),
                        "clasificacion": clas, "clasificacion_wms": clas_w})
        res.sort(key=lambda x: (-abs(x["dif"]), -abs(x["dif_wms"]), str(x["sku"])))
        return res

    def _pintar_conciliacion(self):
        c = self.conciliacion or {}
        k, av = c.get("kpi") or {}, c.get("avance") or {}
        wms = bool(c.get("tiene_wms"))
        filas_lote = c.get("filas") or []
        skus = self._por_sku(filas_lote, wms)
        filas_all = skus if self._modo_conc == "SKU" else filas_lote
        con_dif = [f for f in filas_all if self._diferente(f)]
        ok_sku = sum(1 for g in skus if g["dif"] == 0)
        stats = [self._stat(_pct(k.get("exactitud")), "Exactitud vs NetSuite",
                            f"{_n(k.get('ok'))} de {_n(k.get('skus_lote'))} SKU-lote"
                            + (f" · por SKU {_pct(ok_sku / len(skus))}" if skus else ""), UI["acento"])]
        if wms:
            stats.append(self._stat(_pct(k.get("exactitud_wms")), "Exactitud vs WMS", f"dif. {_s(k.get('dif_wms_neta'))} UN", "#A78BFA"))
        stats += [
            self._stat(_n(k.get("unidades_fisico")), "Unidades contadas",
                       f"NetSuite {_n(k.get('unidades_ns'))}" + (f" · WMS {_n(k.get('unidades_wms'))}" if wms else ""), UI["exito"]),
            self._stat(_s(k.get("dif_neta")), "Diferencia vs NetSuite", f"absoluta {_n(k.get('dif_abs'))} UN", UI["alerta"]),
        ]
        if k.get("valor_abs") is not None:
            stats.append(self._stat(_s(k.get("valor_neto")), "Diferencia valorizada", f"absoluta {_n(k.get('valor_abs'))}", UI["peligro"]))
        if av.get("pendientes"):
            stats.append(self._stat(_n(av.get("pendientes")), "Ubicaciones sin cerrar", "el cierre exige todo contado", UI["texto_3"]))
        self.fila_stats.controls = stats
        n_zg = len(self.zona_gris)
        self.btn_zg.content.value = f"Zona gris ({n_zg})" if n_zg else "Zona gris"
        filtros = [("DIF", f"Con diferencia ({len(con_dif)})"), ("TODO", f"Todo ({len(filas_all)})"), ("FALTANTE", "Faltantes"),
                   ("SOBRANTE", "Sobrantes"), ("NO ENCONTRADO", "No encontrados")]
        if self._modo_conc == "SKU":
            n_lote = sum(1 for g in skus if "CUADRA, CAMBIA EL LOTE" in (g["clasificacion"], g["clasificacion_wms"]))
            filtros.insert(1, ("CUADRA, CAMBIA EL LOTE", f"Cuadra, cambia el lote ({n_lote})"))
        self.fila_filtros.controls = [ft.Container(
            padding=ft.Padding.symmetric(horizontal=10, vertical=6), border_radius=14, ink=True,
            bgcolor=ft.Colors.with_opacity(0.2, UI["acento"]) if self._filtro == kf else UI["card_alt"],
            border=ft.Border.all(1, UI["acento"] if self._filtro == kf else UI["borde"]),
            on_click=lambda e, x=kf: self._set_filtro(x), content=_t(tx, 11.5)) for kf, tx in filtros]
        q = str(self.txt_buscar.value or "").strip().upper()
        if self._filtro == "DIF":
            filas = con_dif
        elif self._filtro == "TODO":
            filas = filas_all
        else:
            filas = [f for f in filas_all if self._filtro in (f.get("clasificacion"), f.get("clasificacion_wms"))]
        if q:
            filas = [f for f in filas if q in f"{f.get('sku')} {f.get('descripcion') or ''}".upper()]
        hay_zg = any(f.get("zona_gris") for f in filas_all)
        cols = ["SKU", "Descripción", "Lotes" if self._modo_conc == "SKU" else "Lote", "Físico"] + (["Zona gris"] if hay_zg else []) + ["NetSuite", "Dif. NS"] + \
               (["WMS", "Dif. WMS"] if wms else []) + (["Valor dif."] if k.get("valor_abs") is not None else []) + ["Dónde se contó", "Estado"] + \
               ([""] if self._modo_conc == "SKU" else [])
        num = {i for i, n in enumerate(cols) if n in ("Físico", "Zona gris", "NetSuite", "Dif. NS", "WMS", "Dif. WMS", "Valor dif.")}
        self.t_conc = self._tabla(cols, num)
        filas_ui = []
        for f in filas[:1500]:
            celdas = [_t(f.get("sku"), 12, peso=ft.FontWeight.W_600), _t((f.get("descripcion") or "")[:34], 12, UI["texto_2"]),
                      _t(_limpio(f.get("lote")) or "S/L", 12), _t(_n(f.get("fisico")), 12)]
            if hay_zg:
                celdas.append(_t(_n(f.get("zona_gris")) if f.get("zona_gris") else "—", 12, "#A78BFA"))
            celdas += [_t(_n(f.get("ns")) if f.get("ns") is not None else "—", 12),
                       _t(_s(f.get("dif")) if f.get("dif") else "0", 12, UI["peligro"] if f.get("dif") else UI["texto_3"])]
            if wms:
                celdas += [_t(_n(f.get("wms")) if f.get("wms") is not None else "—", 12),
                           _t(_s(f.get("dif_wms")) if f.get("dif_wms") else "0", 12, UI["peligro"] if f.get("dif_wms") else UI["texto_3"])]
            if k.get("valor_abs") is not None:
                celdas.append(_t(_s(f.get("valor_dif")) if f.get("valor_dif") else "—", 12))
            celdas.append(_t((f.get("ubicaciones") or "—")[:34], 11.5, UI["texto_2"]))
            est = f.get("clasificacion")
            if wms and f.get("clasificacion_wms") not in (None, "OK") and est in ("OK", "OK CON ZONA GRIS"):
                est = f"{f.get('clasificacion_wms')} (WMS)"
            celdas.append(_chip(est, COLOR_CLASIF.get(str(est).replace(" (WMS)", ""), UI["texto_2"])))
            if self._modo_conc == "SKU":
                celdas.append(ft.IconButton(_ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), icon_size=17,
                                            tooltip=f"Recontar {f.get('sku')} en todas sus ubicaciones",
                                            on_click=lambda e, x=f.get("sku"): self._dialogo_reconteo_ns([x]))
                              if f.get("dif") and self._abierto else _t(""))
            filas_ui.append(ft.DataRow(cells=[ft.DataCell(x) for x in celdas]))
        self.t_conc.rows = filas_ui or self._fila_vacia("Sin filas para este filtro." if filas_all else "Aún no hay datos para conciliar.", len(cols))
        self.cont_conc.content = ui_tabla(self.t_conc, 520, encabezado_fijo=True)
        sin = c.get("zona_gris_sin_aplicar") or []
        notas = []
        if len(filas) > 1500:
            notas.append(f"Mostrando 1.500 de {_n(len(filas))} filas: el Excel tiene todo.")
        if sin:
            notas.append("Zona gris sin aplicar (no hay faltante de ese SKU, revise): "
                         + ", ".join(f"{z.get('sku')} {_n(z.get('cantidad'))} UN" for z in sin[:6]))
        self.lbl_conc.value = " · ".join(notas)
        self._update()

    def _set_filtro(self, f):
        self._filtro = f
        self._pintar_conciliacion()

    def _reconteos(self, e=None):
        def hacer():
            try:
                r = self._rpc("inv_generar_reconteos", {"p_inv": self._inv, "p_skus": None, "p_usuario": self._usuario()})
                self._notificar(f"{_n(r.get('reconteos'))} ubicaciones a reconteo por {_n(r.get('skus'))} SKU con diferencia.", "#047857")
            except Exception as ex:
                self._notificar(f"No se generaron: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._confirmar("Generar reconteos", "Cada SKU con diferencia se vuelve a contar en todas las ubicaciones donde se encontró, "
                        "por un contador distinto. Vale el último conteo de cada ubicación.", hacer, "Generar")

    MOTIVOS_RECONTEO = ["Diferencia vs NetSuite", "Conteo dudoso", "Producto o lote mal identificado",
                        "Ubicación desordenada / mezclada", "Pedido del supervisor"]

    def _falta_126(self, ex):
        m = _error(ex)
        return ("Falta ejecutar 126_inventario_sede_reconteo_supervisor.sql en Supabase."
                if ("inv_mandar_reconteo" in m or "inv_reconteo_por_sku" in m or "inv_ubicaciones_estado" in m) else m)

    def _dialogo_elegir_reconteo(self, preseleccion=None):
        """Marcar con un clic las ubicaciones ya contadas que vuelven a contarse (igual que el inventario de Santiago)."""
        if not self._inv or not self._abierto:
            self._notificar("El inventario no está en conteo.", "#D97706")
            return
        try:
            ubics = [u for u in (self._rpc("inv_ubicaciones_estado", {"p_inv": self._inv}) or []) if u.get("estado") == "CONTADA"]
        except Exception as ex:
            self._notificar(self._falta_126(ex), "#B91C1C")
            return
        self._cargar_usuarios()
        sel = set(x for x in (preseleccion or []) if x)
        txt_q = self._campo("Buscar (ej. P-01)", "", 190)
        dd_pas = self._dd("Pasillo / zona", 150)
        dd_pas.options = [ft.DropdownOption(key="", text="Todos")] + \
            [ft.DropdownOption(key=p, text=p) for p in sorted({str(u.get("pasillo") or "") for u in ubics if u.get("pasillo")})]
        dd_pas.value = ""
        lista = ft.Column(spacing=0, scroll=ft.ScrollMode.AUTO, height=300)
        lbl_sel = _t("", 12.5, peso=ft.FontWeight.W_700)
        dd_usr = self._dd("Asignar a (opcional)", 240)
        dd_usr.options = [ft.DropdownOption(key="", text="Sin asignar (elegir después)")] + \
            [ft.DropdownOption(key=str(u["usuario"]).upper(), text=str(u["usuario"])) for u in self.usuarios]
        dd_usr.value = ""
        dd_mot = self._dd("Motivo", 250)
        dd_mot.options = [ft.DropdownOption(key=m, text=m) for m in self.MOTIVOS_RECONTEO]
        dd_mot.value = "Pedido del supervisor" if preseleccion else self.MOTIVOS_RECONTEO[0]

        def visibles():
            q = str(txt_q.value or "").strip().upper()
            return [u for u in ubics if (not q or q in str(u.get("ubicacion") or "").upper())
                    and (not dd_pas.value or u.get("pasillo") == dd_pas.value)]

        def contar():
            lbl_sel.value = f"{len(sel)} ubicación(es) marcada(s)"
            self._update()

        def pintar(e=None):
            vis = visibles()
            lista.controls = [ft.Checkbox(
                value=u["ubicacion"] in sel,
                label=(f"{u['ubicacion']}  ·  {str(u.get('tipo') or '').title()}  ·  "
                       f"{'vacía' if u.get('resultado') == 'VACIA' else _n(u.get('unidades')) + ' UN'}  ·  {u.get('contado_por') or ''}"),
                label_style=ft.TextStyle(size=12.5, color=UI["texto"]),
                on_change=lambda ev, x=u["ubicacion"]: (sel.add(x) if ev.control.value else sel.discard(x), contar()))
                for u in vis[:400]] or [_t("No hay ubicaciones contadas con este filtro.", 12, UI["texto_2"])]
            if len(vis) > 400:
                lista.controls.append(_t(f"Mostrando 400 de {len(vis)}: filtre por pasillo o búsqueda.", 11, UI["texto_2"]))
            contar()

        def marcar(valor):
            for u in visibles()[:400]:
                (sel.add if valor else sel.discard)(u["ubicacion"])
            pintar()

        txt_q.on_change = pintar
        dd_pas.on_change = pintar
        dd_pas.on_select = pintar

        def enviar(e=None):
            if not sel:
                self._notificar("Marque al menos una ubicación.", "#D97706")
                return
            try:
                r = self._rpc("inv_mandar_reconteo", {"p_inv": self._inv, "p_ubicaciones": sorted(sel),
                                                      "p_asignado": dd_usr.value or None, "p_motivo": dd_mot.value,
                                                      "p_usuario": self._usuario()}) or {}
            except Exception as ex:
                self._notificar(f"No se mandó a reconteo: {self._falta_126(ex)}", "#B91C1C")
                return
            self._cerrar_dialogo()
            om = r.get("omitidas") or []
            texto = f"{_n(r.get('reconteos'))} ubicación(es) a reconteo"
            texto += (f", asignadas a {dd_usr.value}." if dd_usr.value else ": asígnelas en Reconteos.")
            if om:
                texto += " No se mandaron: " + "; ".join(f"{o.get('ubicacion')} ({o.get('motivo')})" for o in om[:4])
            self._notificar(texto, "#D97706" if om else "#047857")
            self.refrescar()

        self._dialogo("Elegir ubicaciones para reconteo", ft.Column([
            ft.Row([txt_q, dd_pas], spacing=8, wrap=True),
            ft.Row([ui_boton("Marcar visibles", ft.Icons.CHECK_BOX_OUTLINED, lambda e: marcar(True), "texto"),
                    ui_boton("Desmarcar", ft.Icons.CHECK_BOX_OUTLINE_BLANK_ROUNDED, lambda e: marcar(False), "texto"),
                    lbl_sel], spacing=6, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
            ft.Container(content=lista, border=ft.Border.all(1, UI["borde"]), border_radius=8, padding=6),
            ft.Row([dd_usr, dd_mot], spacing=8, wrap=True),
            _t("Cada ubicación vuelve a contarse a ciegas, por un contador distinto al que ya la contó.", 11, UI["texto_2"]),
        ], spacing=10, tight=True), [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"),
                                     ui_boton("Mandar a reconteo", _ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), enviar)], 620)
        pintar()

    def _dialogo_reconteo_ns(self, skus=None):
        """Reconteo dirigido por NetSuite: todas las ubicaciones de los SKU cuya diferencia supera el umbral."""
        if not self._inv or not self._abierto:
            self._notificar("El inventario no está en conteo.", "#D97706")
            return
        c = self.conciliacion or {}
        grupos = [g for g in self._por_sku(c.get("filas") or [], bool(c.get("tiene_wms"))) if g.get("dif")]
        fijo = skus is not None
        txt_un, txt_val = self._campo("Diferencia mayor a (UN)", "12", 190), self._campo("o valor mayor a ($)", "50000", 190)
        lbl, lbl_det = _t("", 12.5), _t("", 11.5, UI["texto_2"])
        elegidos = {"skus": []}

        def calcular(e=None):
            if fijo:
                sel = list(skus)
            else:
                try:
                    un, val = abs(float(txt_un.value or 0)), abs(float(txt_val.value or 0))
                except ValueError:
                    lbl.value = "Los umbrales deben ser números."
                    self._update()
                    return
                sel = [g["sku"] for g in grupos if abs(g["dif"]) > un or (val > 0 and abs(g.get("valor_dif") or 0) > val)]
            elegidos["skus"] = sel
            if not sel:
                lbl.value, lbl_det.value = "Ningún SKU supera el umbral.", ""
                self._update()
                return
            try:
                r = self._rpc("inv_reconteo_por_sku", {"p_inv": self._inv, "p_skus": sel, "p_motivo": None,
                                                       "p_usuario": self._usuario(), "p_simular": True}) or {}
            except Exception as ex:
                lbl.value = self._falta_126(ex)
                self._update()
                return
            lbl.value = f"{_n(len(sel))} SKU · {_n(r.get('ubicaciones'))} ubicaciones contadas van a reconteo."
            lbl_det.value = ", ".join(sel[:15]) + (" …" if len(sel) > 15 else "")
            self._update()

        def enviar(e=None):
            if not elegidos["skus"]:
                calcular()
                return
            try:
                r = self._rpc("inv_reconteo_por_sku", {
                    "p_inv": self._inv, "p_skus": elegidos["skus"], "p_usuario": self._usuario(), "p_simular": False,
                    "p_motivo": "Diferencia vs NetSuite" + ("" if fijo else f" > {txt_un.value} UN o ${txt_val.value}")}) or {}
            except Exception as ex:
                self._notificar(f"No se mandó a reconteo: {self._falta_126(ex)}", "#B91C1C")
                return
            self._cerrar_dialogo()
            self._notificar(f"{_n(r.get('ubicaciones'))} ubicaciones a reconteo ({_n(r.get('skus'))} SKU). "
                            "Asígnelas en Avance › Reconteos.", "#047857")
            self.refrescar()

        txt_un.on_change = calcular
        txt_val.on_change = calcular
        contenido = [_t("Cada ubicación donde se contó esos SKU vuelve a contarse a ciegas, por otro contador. "
                        "Los SKU que cuadran en cantidad (aunque cambie el lote) no se recuentan.", 12, UI["texto_2"])]
        if not fijo:
            contenido.append(ft.Row([txt_un, txt_val], spacing=10, wrap=True))
        contenido += [lbl, lbl_det]
        self._dialogo("Reconteo por diferencia vs NetSuite" if not fijo else f"Recontar {skus[0]}",
                      ft.Column(contenido, spacing=12, tight=True),
                      [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"),
                       ui_boton("Mandar a reconteo", _ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), enviar)], 520)
        calcular()

    def _cerrar(self, e=None):
        chk = ft.Checkbox(value=True, label_style=ft.TextStyle(size=12, color=UI["texto"]),
                          label="Guardar el físico como stock del inventario" + (" de Perú (stock inicial del WMS Perú)" if self.pre == "pe"
                                                                                 else " (no cambia el WMS de Chile)"))

        def ok(ev):
            self._cerrar_dialogo()
            try:
                r = self._rpc("inv_cerrar", {"p_inv": self._inv, "p_cargar_stock": bool(chk.value), "p_usuario": self._usuario()})
                self._notificar("Inventario cerrado" + (f": {_n(r.get('filas_stock'))} filas de stock." if chk.value else "."), "#047857")
            except Exception as ex:
                self._notificar(f"No se pudo cerrar: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._dialogo("Cerrar inventario", ft.Column([
            _t("Exige todas las ubicaciones y reconteos terminados. Descargue antes el Excel y el CSV de ajuste.", 13, UI["texto_2"]), chk],
            tight=True, spacing=10), [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton("Cerrar", None, ok, "peligro")], 500)

    # ---------- zona gris (en una ventana: no ocupa la pantalla)
    def _dialogo_zona_gris(self, e=None):
        t = self._tabla(["SKU", "Lote", "Cantidad", "Documento", "Cliente", "Origen", ""], (2,))
        t.rows = [ft.DataRow(cells=[
            ft.DataCell(_t(z.get("sku"), 12, peso=ft.FontWeight.W_600)), ft.DataCell(_t(z.get("lote"), 12)),
            ft.DataCell(_t(_n(z.get("cantidad")), 12)), ft.DataCell(_t(z.get("documento") or "—", 12)),
            ft.DataCell(_t((z.get("cliente") or "")[:24], 12, UI["texto_2"])), ft.DataCell(_t(str(z.get("origen") or "").title(), 12, UI["texto_2"])),
            ft.DataCell(ft.IconButton(ft.Icons.DELETE_OUTLINE_ROUNDED, icon_size=16, icon_color=UI["peligro"], disabled=not self._abierto,
                                      on_click=lambda e, i=z.get("id"): self._zg_borrar(i))),
        ]) for z in self.zona_gris[:800]] or self._fila_vacia("Sin zona gris cargada.", 7)
        tot = sum(float(z.get("cantidad") or 0) for z in self.zona_gris)
        self._dialogo("Zona gris: facturado sin pickear", ft.Column([
            _t("No se cuenta físicamente: se sustenta con su OV o factura y suma al físico en la conciliación "
               "(diferencia = físico + zona gris − NetSuite). Sin lote se reparte entre los lotes faltantes del SKU. No genera ajuste.",
               12, UI["texto_2"]),
            ft.Row([ui_boton("Traer de NetSuite", _ic("CLOUD_DOWNLOAD_ROUNDED", "CLOUD_ROUNDED"), self._zg_netsuite, "secundario", disabled=not self._abierto),
                    ui_boton("Importar Excel", ft.Icons.UPLOAD_FILE_ROUNDED, lambda e: self._importar("ZONA_GRIS"), "secundario", disabled=not self._abierto),
                    ui_boton("Agregar", ft.Icons.ADD_ROUNDED, self._zg_agregar, "texto", disabled=not self._abierto),
                    _t(f"{_n(len(self.zona_gris))} líneas · {_n(tot)} UN", 12, UI["texto_2"])], spacing=8, wrap=True),
            ui_tabla(t, 340, encabezado_fijo=True)], spacing=10),
            [ui_boton("Cerrar", None, self._cerrar_dialogo, "texto")], 800, 520)

    def _zg_netsuite(self, e=None):
        self._cerrar_dialogo()
        self._notificar("Leyendo de NetSuite las OV facturadas sin despachar...")
        df, _ = self._consultar_ns(Q_ZONA_GRIS_NS)
        if df is None:
            self._notificar(f"NetSuite no devolvió OV facturadas sin despachar ({obtener_ultimo_error_netsuite() or 'sin datos'}). "
                            "Puede cargarlas con «Importar Excel».", "#D97706")
            return
        df = df[df["cantidad"] > 0]

        def guardar(elegidas):
            sub = df[df["ubicacion_ns"].isin(elegidas)]
            filas = [{"sku": str(r.get("sku") or ""), "cantidad": float(r.get("cantidad") or 0), "documento": str(r.get("documento") or ""),
                      "cliente": str(r.get("cliente") or "") if "cliente" in sub.columns else "", "ubicacion_ns": r.get("ubicacion_ns")}
                     for _, r in sub.iterrows()]
            try:
                r = self._rpc("inv_zona_gris_cargar", {"p_inv": self._inv, "p_filas": filas, "p_origen": "NETSUITE",
                                                       "p_reemplazar": True, "p_usuario": self._usuario()})
                self._notificar(f"Zona gris desde NetSuite: {_n(r.get('cargadas'))} líneas ({_n(r.get('unidades'))} UN).", "#047857")
            except Exception as ex:
                self._notificar(f"No se guardó la zona gris: {_error(ex)}", "#B91C1C")
            self._cargar_conciliacion()
        self._elegir_ubicaciones_ns(df.groupby("ubicacion_ns")["cantidad"].sum().to_dict(), "Zona gris · OV facturadas sin despachar",
                                    guardar, preseleccion=(self.evento or {}).get("ns_ubicaciones"))

    def _zg_agregar(self, e=None):
        t_sku, t_lote = self._campo("SKU", "", 160), self._campo("Lote (vacío = S/L)", "", 150)
        t_cant, t_doc, t_cli = self._campo("Cantidad (UN)", "", 120), self._campo("OV / factura", "", 160), self._campo("Cliente", "", 220)

        def guardar(ev):
            try:
                cant = float(str(t_cant.value or "0").replace(",", "."))
            except ValueError:
                cant = 0
            if not str(t_sku.value or "").strip() or cant <= 0 or not str(t_doc.value or "").strip():
                self._notificar("SKU, cantidad y documento son obligatorios.", "#D97706")
                return
            try:
                self._rpc("inv_zona_gris_cargar", {"p_inv": self._inv, "p_filas": [{"sku": t_sku.value, "lote": t_lote.value,
                          "cantidad": cant, "documento": t_doc.value, "cliente": t_cli.value}], "p_origen": "MANUAL",
                          "p_reemplazar": False, "p_usuario": self._usuario()})
                self._cerrar_dialogo()
                self._cargar_conciliacion()
                self._dialogo_zona_gris()
            except Exception as ex:
                self._notificar(f"No se guardó: {_error(ex)}", "#B91C1C")
        self._dialogo("Agregar a zona gris", ft.Column([ft.Row([t_sku, t_lote, t_cant], spacing=10, wrap=True),
                                                       ft.Row([t_doc, t_cli], spacing=10, wrap=True)], tight=True, spacing=10),
                      [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton("Agregar", ft.Icons.ADD_ROUNDED, guardar)], 560)

    def _zg_borrar(self, zid):
        try:
            self._rpc("inv_zona_gris_borrar", {"p_id": zid})
        except Exception as ex:
            self._notificar(f"No se pudo quitar: {_error(ex)}", "#B91C1C")
        self._cerrar_dialogo()
        self._cargar_conciliacion()
        self._dialogo_zona_gris()

    # ---------- archivos
    def _filas_ajuste(self):
        ev = self.evento or {}
        ubic = (ev.get("ns_ubicaciones") or [""])[0] if ev.get("ns_ubicaciones") else ""
        out = []
        try:   # nombre del lote en NetSuite (lote_ns, script 130) para que el ajuste caiga en el lote correcto
            foto_ns = list((dict(self._rpc("inv_exportar", {"p_inv": self._inv}) or {})).get("foto_ns") or [])
        except Exception:
            foto_ns = []
        for f in (self.conciliacion or {}).get("filas") or []:
            d = int(round(float(f.get("dif") or 0)))
            if d == 0:
                continue
            out.append({"ID externo": ev.get("codigo"), "Fecha": datetime.now().strftime("%d/%m/%Y"), "Ubicación": ubic,
                        "Artículo": f.get("sku"), "Lote": nombre_lote_netsuite(foto_ns, f.get("sku"), f.get("lote"), f.get("vencimiento")),
                        "Vencimiento": str(f.get("vencimiento") or "")[:10], "Ajustar cantidad en": d,
                        "Costo unitario": f.get("costo_unit") if f.get("costo_unit") is not None else "",
                        "Memo": f"Inventario {self.cfg['nombre']} {ev.get('codigo')} - físico {int(f.get('fisico') or 0)}"
                                + (f" + zona gris {int(f.get('zona_gris') or 0)}" if f.get("zona_gris") else "")
                                + f" vs NetSuite {int(round(float(f.get('ns') or 0)))}"})
        return out

    def _csv_ns(self):
        if not self.conciliacion:
            self._cargar_conciliacion()
        filas = self._filas_ajuste()
        if not filas:
            self._notificar("No hay diferencias con NetSuite.", "#047857")
            return
        ruta = self._ruta(f"Ajuste_NetSuite_{(self.evento or {}).get('codigo')}", "csv")
        with open(ruta, "w", newline="", encoding="utf-8-sig") as fh:
            w = csv.DictWriter(fh, fieldnames=list(filas[0].keys()))
            w.writeheader()
            w.writerows(filas)
        self._notificar(f"Archivo de ajuste listo ({len(filas)} líneas).", "#047857")
        descargar_o_abrir_archivo(self.page, ruta)

    def _excel(self):
        if not self._inv:
            return
        try:
            if not self.conciliacion:
                self._cargar_conciliacion()
            ex = dict(self._rpc("inv_exportar", {"p_inv": self._inv}) or {})
            tb = dict(self._rpc("inv_tablero", {"p_inv": self._inv}) or {})
            ev, c = self.evento or {}, self.conciliacion or {}
            k, wms = c.get("kpi") or {}, bool(c.get("tiene_wms"))
            resumen = pd.DataFrame([(a, b) for a, b in [
                ("Sede", self.cfg["nombre"]), ("Inventario", ev.get("codigo")), ("Nombre", ev.get("nombre")), ("Estado", ev.get("estado")),
                ("Foto NetSuite", _fh(ev.get("foto_ns_en"))), ("Ubicaciones NetSuite", ", ".join(ev.get("ns_ubicaciones") or [])),
                ("Foto WMS", _fh(ev.get("foto_wms_en")) if wms else None),
                ("SKU-lote", k.get("skus_lote")), ("Exactitud vs NetSuite", k.get("exactitud")),
                ("Exactitud vs WMS", k.get("exactitud_wms") if wms else None),
                ("Unidades físico", k.get("unidades_fisico")), ("Unidades NetSuite", k.get("unidades_ns")),
                ("Unidades WMS", k.get("unidades_wms") if wms else None), ("Zona gris aplicada", k.get("unidades_zona_gris")),
                ("Diferencia neta vs NetSuite", k.get("dif_neta")), ("Diferencia absoluta vs NetSuite", k.get("dif_abs")),
                ("Diferencia neta vs WMS", k.get("dif_wms_neta") if wms else None),
                ("Valor neto", k.get("valor_neto")), ("Valor absoluto", k.get("valor_abs")),
                ("Generado", datetime.now().strftime("%d/%m/%Y %H:%M")), ("Por", self._usuario())] if b is not None or a in ("Valor neto",)],
                columns=["Indicador", "Valor"])
            conc = pd.DataFrame([{**{"SKU": f.get("sku"), "Descripción": f.get("descripcion"), "Lote": f.get("lote"),
                                     "Vencimiento": str(f.get("vencimiento") or "")[:10], "Físico": f.get("fisico"),
                                     "Zona gris": f.get("zona_gris"), "NetSuite": f.get("ns"), "Dif. NetSuite": f.get("dif"),
                                     "Costo unit.": f.get("costo_unit"), "Valor dif.": f.get("valor_dif")},
                                  **({"WMS": f.get("wms"), "Dif. WMS": f.get("dif_wms"), "Estado WMS": f.get("clasificacion_wms"),
                                      "Ubicaciones WMS": f.get("ubicaciones_wms")} if wms else {}),
                                  "Ubicaciones contadas": f.get("ubicaciones"), "Documentos zona gris": f.get("documentos"),
                                  "Estado NetSuite": f.get("clasificacion")} for f in c.get("filas") or []])
            tareas = pd.DataFrame([{"ID conteo": t.get("conteo"), "Ubicación": t.get("ubicacion"), "Tipo": t.get("tipo"), "Pasillo": t.get("pasillo"),
                                    "Ronda": t.get("ronda"), "Motivo": t.get("motivo"), "Asignado a": t.get("asignado_a"),
                                    "Contado por": t.get("contado_por"), "Hora": _fh(t.get("contado_en")),
                                    "Estado": t.get("estado"), "Resultado": t.get("resultado")} for t in ex.get("tareas") or []])
            conteos = pd.DataFrame([{"ID conteo": x.get("conteo"), "Ubicación": x.get("ubicacion"), "SKU": x.get("sku"), "Lote": x.get("lote"),
                                     "Vencimiento": x.get("vencimiento"), "Cajas": x.get("cajas"), "Sueltas": x.get("sueltas"),
                                     "Unidades": x.get("unidades"), "SKU nuevo": "SÍ" if x.get("nuevo_sku") else "",
                                     "Contador": x.get("usuario"), "Hora": _fh(x.get("creado_en"))} for x in ex.get("conteos") or []])
            por_sku = pd.DataFrame([{**{"SKU": g["sku"], "Descripción": g.get("descripcion"), "Lotes": g["lotes"],
                                        "Físico": g["fisico"], "Zona gris": g["zona_gris"], "NetSuite": g["ns"],
                                        "Dif. NetSuite": g["dif"], "Valor dif.": g["valor_dif"]},
                                     **({"WMS": g["wms"], "Dif. WMS": g["dif_wms"], "Estado WMS": g["clasificacion_wms"]} if wms else {}),
                                     "Ubicaciones contadas": g["ubicaciones"], "Estado NetSuite": g["clasificacion"]}
                                    for g in self._por_sku(c.get("filas") or [], wms)])
            hojas = [("Resumen", resumen), ("Por SKU (cantidades)", por_sku), ("Conciliación SKU-lote", conc),
                     ("Por contador", pd.DataFrame(tb.get("usuarios") or [])),
                     ("Tareas", tareas), ("Conteos", conteos), ("Foto NetSuite", pd.DataFrame(ex.get("foto_ns") or []))]
            if wms:
                hojas.append(("Foto WMS", pd.DataFrame(ex.get("foto_wms") or [])))
            hojas += [("Zona gris", pd.DataFrame(ex.get("zona_gris") or [])), ("Ajuste NetSuite", pd.DataFrame(self._filas_ajuste()))]
            ruta = self._ruta(f"Inventario_{ev.get('codigo')}", "xlsx")
            from openpyxl.styles import Alignment, Font, PatternFill
            from openpyxl.utils import get_column_letter
            with pd.ExcelWriter(ruta, engine="openpyxl") as xw:
                for nombre, df in hojas:
                    (df if not df.empty else pd.DataFrame({"Sin datos": []})).to_excel(xw, sheet_name=nombre, index=False)
                    ws = xw.sheets[nombre]
                    for cel in ws[1]:
                        cel.font = Font(name="Arial", bold=True, color="FFFFFF")
                        cel.fill = PatternFill("solid", fgColor="1F3864")
                        cel.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)
                    for i, col in enumerate(ws.columns, start=1):
                        largo = max((len(str(x.value)) for x in list(col)[:300] if x.value is not None), default=8)
                        ws.column_dimensions[get_column_letter(i)].width = min(max(10, largo + 2), 45)
                    ws.freeze_panes = "A2"
            self._notificar(f"Excel generado: {os.path.basename(ruta)}", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"Error generando el Excel: {_error(ex)}", "#B91C1C")

    # ---------- importar Excel (productos, ubicaciones, zona gris)
    def _importar(self, que):
        self.page.run_task(self._elegir_archivo, ["xlsx", "xls", "csv"], lambda ruta: self._procesar_excel(que, ruta))

    def _procesar_excel(self, que, ruta):
        try:
            df = pd.read_csv(ruta, dtype=str) if ruta.lower().endswith(".csv") else pd.read_excel(ruta, dtype=str)
            df.columns = [str(c).strip().lower().replace(" ", "_") for c in df.columns]
            filas = [{k: (None if pd.isna(v) else str(v).strip()) for k, v in r.items()} for r in df.to_dict("records")]
            if que == "ZONA_GRIS":
                if "sku" not in df.columns or "cantidad" not in df.columns:
                    raise ValueError("el Excel debe tener las columnas 'sku' y 'cantidad' (y opcional lote, documento, cliente)")
                r = self._rpc("inv_zona_gris_cargar", {"p_inv": self._inv, "p_filas": filas, "p_origen": "EXCEL",
                                                       "p_reemplazar": True, "p_usuario": self._usuario()})
                self._notificar(f"Zona gris: {_n(r.get('cargadas'))} líneas desde Excel ({_n(r.get('unidades'))} UN).", "#047857")
            elif que == "MAESTRA":
                if "sku" not in df.columns:
                    raise ValueError("el Excel debe tener la columna 'sku' (y opcional descripcion, codigo_barras, unidades_por_caja)")
                r = self._rpc("maestra_cargar", {"p_filas": filas})
                self._notificar(f"{_n(r.get('cargados'))} productos cargados desde Excel.", "#047857")
            else:
                if "codigo" not in df.columns:
                    raise ValueError("el Excel debe tener la columna 'codigo' (y opcional tipo, pasillo)")
                r = self._rpc("ubicaciones_cargar", {"p_filas": filas, "p_usuario": self._usuario()})
                self._notificar(f"{_n(r.get('cargadas'))} ubicaciones cargadas desde Excel.", "#047857")
        except Exception as ex:
            self._notificar(f"No se pudo importar: {_error(ex)}", "#B91C1C")
        self.refrescar()

    async def _elegir_archivo(self, exts, al_tener_ruta):
        """Selector que funciona en escritorio y en la web (Render): bytes, ruta local o subida."""
        if self._picker is None:
            kw = {}
            if "on_upload" in inspect.signature(ft.FilePicker.__init__).parameters:
                kw["on_upload"] = self._al_subir
            self._picker = ft.FilePicker(**kw)
            try:
                if self._picker not in self.page.services:
                    self.page.services.append(self._picker)
            except Exception:
                self.page.overlay.append(self._picker)
        self._al_archivo = al_tener_ruta
        kw = {"allow_multiple": False, "allowed_extensions": exts}
        if "with_data" in inspect.signature(self._picker.pick_files).parameters:
            kw["with_data"] = True
        res = self._picker.pick_files(**kw)
        if inspect.iscoroutine(res):
            res = await res
        archivos = getattr(res, "files", res) if res is not None else None
        if not archivos:
            return
        f = archivos[0]
        nombre = os.path.basename(getattr(f, "name", "archivo.xlsx"))
        os.makedirs(os.path.join("assets", "uploads"), exist_ok=True)
        datos = getattr(f, "bytes", None)
        if datos:
            destino = os.path.join("assets", "uploads", nombre)
            with open(destino, "wb") as fh:
                fh.write(bytes(datos))
            al_tener_ruta(destino)
            return
        ruta = getattr(f, "path", None)
        if ruta and os.path.exists(ruta):
            al_tener_ruta(ruta)
            return
        self._nombre_subida = nombre
        kw_up = {"upload_url": self.page.get_upload_url(nombre, 600)}
        sig_up = inspect.signature(ft.FilePickerUploadFile.__init__).parameters
        if "name" in sig_up:
            kw_up["name"] = nombre
        if "id" in sig_up and hasattr(f, "id"):
            kw_up["id"] = f.id
        r = self._picker.upload([ft.FilePickerUploadFile(**kw_up)])
        if inspect.iscoroutine(r):
            await r

    async def _al_subir(self, e):
        if getattr(e, "error", None):
            self._notificar(f"Error al subir el archivo: {e.error}", "#B91C1C")
            return
        if getattr(e, "progress", None) is not None and e.progress < 1.0:
            return
        ruta = os.path.join("assets", "uploads", os.path.basename(getattr(e, "file_name", None) or self._nombre_subida))
        if os.path.exists(ruta) and self._al_archivo:
            self._al_archivo(ruta)


# ====================================================================== portal Perú (usuarios 'Bodega Peru')
SUBS = [("Preparación", "CHECKLIST_ROUNDED"), ("Avance", "MONITOR_HEART_OUTLINED"),
        ("Conciliación y cierre", "TASK_ALT_ROUNDED")]


def mostrar_portal_peru(page: ft.Page, al_salir):
    """Pantalla completa del PC para usuarios de Perú: solo el inventario de Perú."""
    page.controls.clear()
    page.bgcolor = UI["bg"]
    modulo = InventarioSede(page, "PERU")
    estado = {"sub": 0}
    fila_tabs = ft.Row(spacing=4, wrap=True)

    def pintar_tabs():
        fila_tabs.controls = []
        for i, (txt, ico) in enumerate(SUBS):
            activo = i == estado["sub"]
            fila_tabs.controls.append(ft.Container(
                padding=ft.Padding.only(left=14, right=14, top=9, bottom=9), ink=True,
                border=ft.Border(bottom=ft.BorderSide(2.5, "#38BDF8" if activo else "transparent")),
                on_click=lambda e, i=i: ir(i),
                content=ft.Row([ft.Icon(_ic(ico, "CIRCLE_OUTLINED"), size=16, color="#38BDF8" if activo else "#94A3B8"),
                                ft.Text(txt, size=13, color="#FFFFFF" if activo else "#CBD5E1",
                                        weight=ft.FontWeight.W_600 if activo else ft.FontWeight.W_500)], spacing=7, tight=True)))

    def ir(i):
        estado["sub"] = i
        pintar_tabs()
        modulo.sel_sub(i)
        page.update()

    def salir(e=None):
        modulo._set_vivo(False)
        page._al_vencer_sesion_pc = None
        try:
            cerrar_sesion_pc(page)
        except Exception:
            pass
        al_salir()

    page._al_vencer_sesion_pc = lambda: salir()
    # Mismo menú superior que Santiago y Concepción, solo con lo habilitado en Perú
    from servicios.menu_superior import MenuSuperior
    menu = MenuSuperior(page, [{"titulo": "Inventario", "modulos": [{
        "idx": 0, "nombre": "Inventario Perú", "desc": "Conteo ciego por ubicación, contra NetSuite",
        "icono": _ic("FACT_CHECK_OUTLINED", "INVENTORY_2_OUTLINED"),
        "pantallas": [(i, t) for i, (t, _ico) in enumerate(SUBS)]}]}],
        al_ir=lambda _idx, sub: ir(sub), al_inicio=lambda: ir(0), mostrar_inicio=False)
    menu.marcar_modulo(0)
    encabezado = ft.Container(
        bgcolor="#141A1B", padding=ft.Padding.symmetric(horizontal=18, vertical=10),
        content=ft.Row([
            ft.Row([ft.Column([
                ft.Text("LUDIPEK WMS", size=15, weight=ft.FontWeight.W_900, color="#FFFFFF"),
                ft.Text("Bodega Perú", size=11, color="#94A3B8")], spacing=0, tight=True),
                ft.Container(width=14), menu.barra], spacing=10, vertical_alignment=ft.CrossAxisAlignment.CENTER),
            ft.Row([menu.buscador, ft.Text(f"{getattr(page, 'usuario_actual', '')}", size=12.5, color="#CBD5E1"),
                    ui_boton("Salir", ft.Icons.LOGOUT_ROUNDED, salir, "texto")], spacing=10,
                   vertical_alignment=ft.CrossAxisAlignment.CENTER),
        ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN))
    permisos = {x.strip().upper() for x in str(getattr(page, "modulos_pc_usuario", "") or "").split(",") if x.strip()}
    rol = str(getattr(page, "rol_actual", "") or "").upper()
    if permisos and "PC_INVENTARIO_PERU" not in permisos and not any(r in rol for r in ("ADMIN", "SUPERVISOR", "JEFE")):
        menu.barra.visible = False
        menu.buscador.visible = False
        page.add(ft.Column([encabezado, ft.Container(padding=40, content=ft.Text(
            "Su usuario cuenta desde el celular. El PC de Perú es para quien administra el inventario "
            "(permiso «Inventario Perú» en Admin › Usuarios).", size=14, color=UI["texto"]))], spacing=0, expand=True))
        page.update()
        return None
    barra = ft.Container(bgcolor="#1F2729", padding=ft.Padding.only(left=12, right=12, top=4),
                         border=ft.Border(bottom=ft.BorderSide(1, "#334044")), content=fila_tabs)
    page.add(ft.Column([encabezado, ft.Stack([ft.Column([barra, modulo.vista], spacing=0, expand=True), menu.capa],
                                             expand=True)], spacing=0, expand=True))
    ir(0)
    return modulo
