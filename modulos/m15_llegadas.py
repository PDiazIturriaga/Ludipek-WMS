"""
LUDIPEK WMS · Llegadas de contenedores (script 82).
Módulo propio, separado de Recepción. Sigue el orden real de cada contenedor:
  PL informado (Ricci, antes de la liberación) → Agendado (Marco da fecha y hora) → Recepcionado (el WMS
  marca el día y la hora al escanear el primer pallet).
  1. Calendario de llegadas: arriba los PL informados por agendar (con "Cargar PL" y "Agendar"); en el
     calendario cada contenedor en su día de cita o, si ya llegó, en el día que se recepcionó. Clic en un
     contenedor: su OC (NetSuite), la línea de tiempo y el PL contra lo recibido.
  2. Agenda y reportes: el panel de recepciones (agendar desde el correo, lo recibido, lo esperado y el
     reporte automático), el mismo que antes estaba dentro de Recepción.
"""
import asyncio
import calendar
import inspect
import os
import re
from datetime import date, datetime, timedelta

import pandas as pd

import flet as ft
from dependencias import (supabase, UI, ui_boton, ui_tarjeta, ui_tabla, ui_kpi, notificar_global,
                          obtener_bodega_activa, formatear_fecha_hora_chile)

MESES = ["Enero", "Febrero", "Marzo", "Abril", "Mayo", "Junio", "Julio", "Agosto", "Septiembre",
         "Octubre", "Noviembre", "Diciembre"]
DIAS = ["Lu", "Ma", "Mi", "Ju", "Vi", "Sá", "Do"]

# Estado de la llegada: color + texto (nunca solo color)
ESTADOS = {
    "POR_AGENDAR": ("#94A3B8", "PL informado · por agendar"),
    "PROGRAMADO": ("#38BDF8", "Programado"),
    "HOY": ("#A78BFA", "Llega hoy"),
    "ATRASADO": ("#d03b3b", "Atrasado"),
    "LLEGO": ("#0ca30c", "Recepcionado"),
}

# Próximos arribos del correo (script 99): PO con ETA, antes de saber el contenedor
ESTADO_ARRIBO = {
    "SIN_CONTENEDOR": ("#F59E0B", "ETA informada · sin contenedor"),
    "CON_CONTENEDOR": ("#38BDF8", "Con contenedor"),
    "LLEGO": ("#0ca30c", "Recepcionado"),
}
ESTADO_CONT_ARRIBO = {
    "EN_CAMINO": ("#94A3B8", "En camino"),
    "PL_CARGADO": ("#38BDF8", "PL cargado"),
    "AGENDADO": ("#A78BFA", "Agendado"),
    "LLEGO": ("#0ca30c", "Recepcionado"),
}
BODEGAS_ARRIBO = {"SCL": "Bodega Santiago", "CCP": "Bodega Concepcion",
                  "PEC": "Bodega Peru Centrica", "PET": "Bodega Peru Trujillo"}
RE_FECHA_CORREO = re.compile(r"(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})")


def leer_tabla_arribos(texto: str, bodega_defecto: str) -> list:
    """Filas de la tabla «Próximos arribos» copiada del correo: MARCA · PO · ETA A CD.
    La marca puede venir solo en la primera fila de su grupo (celdas combinadas): se repite hacia abajo.
    El destino sale del final de la PO («- CCP» Concepción, «- SCL» Santiago); si no dice, la bodega activa."""
    filas, marca = [], ""
    for linea in (texto or "").splitlines():
        if not linea.strip():
            continue
        m = RE_FECHA_CORREO.search(linea)
        if not m:
            continue                                   # encabezados, títulos y líneas sin fecha
        try:
            eta = date(int(m.group(3)), int(m.group(2)), int(m.group(1))).isoformat()
        except ValueError:
            continue
        antes = linea[:m.start()]
        celdas = [c.strip() for c in (antes.split("\t") if "\t" in antes else re.split(r"\s{2,}", antes)) if c.strip()]
        if not celdas:
            continue
        if len(celdas) >= 2:
            marca, po = celdas[0], " ".join(celdas[1:])
        else:
            po = celdas[0]
        dest = re.search(r"-\s*(CCP|SCL)\s*$", po.upper())
        filas.append({"marca": marca.upper(), "po": re.sub(r"\s+", " ", po), "eta": eta,
                      "bodega": BODEGAS_ARRIBO[dest.group(1)] if dest else bodega_defecto})
    return filas


PROMPT_PL = (
    "Actúa como especialista en comercio exterior. Extrae los datos del packing list adjunto y devuelve SOLO un JSON válido. "
    "CONTENEDOR: solo números de contenedor ISO 6346 (4 letras + 7 números, ej. MSKU1234567). El nombre del barco, la nave, "
    "el viaje (V.xxx), el BL o el booking NO son contenedores: si el documento no trae un número de contenedor, deja "
    "'contenedor' vacío. Si separa la mercadería por contenedor, entrega un elemento por contenedor. "
    "ORDEN: copia la referencia de orden tal como aparece (PO, OC, Order No.). "
    "CANTIDADES: 'cajas' = cartones/cajas; 'multiplo' = unidades por caja SOLO si el documento lo dice explícitamente "
    "(si no, 0); 'unidades' = total de unidades SOLO si el documento lo dice explícitamente (si no, 0). No multipliques tú. "
    "Si no trae lote explícito pon 'S/L' en lote y las fechas solo en vencimiento (DD-MM-YYYY); nunca una fecha como lote. "
    'Formato: {"proveedor": "", "orden": "", "referencia_pl": "número de PL o invoice", "eta": "DD-MM-YYYY o vacío", '
    '"contenedores": [{"contenedor": "", "lineas": [{"sku": "", "descripcion": "", "lote": "S/L", '
    '"vencimiento": "", "cajas": 0, "multiplo": 0, "unidades": 0}]}]}'
)

RE_CONTENEDOR = re.compile(r"[A-Z]{4}\d{7}")


def contenedor_normal(txt) -> str:
    """El número de contenedor dentro del texto (sin espacios ni guiones), o '' si no hay uno válido."""
    t = re.sub(r"[\s\-_./]", "", str(txt or "").upper())
    m = RE_CONTENEDOR.search(t)
    return m.group(0) if m else ""


def digito_control_ok(cont: str) -> bool:
    """Dígito de control ISO 6346 (el último número). Un error de tipeo casi siempre lo rompe."""
    if not re.fullmatch(r"[A-Z]{4}\d{7}", cont or ""):
        return False
    valores, v = {}, 10
    for letra in "ABCDEFGHIJKLMNOPQRSTUVWXYZ":
        if v % 11 == 0:
            v += 1
        valores[letra] = v
        v += 1
    total = sum((valores[c] if c.isalpha() else int(c)) * (2 ** i) for i, c in enumerate(cont[:10]))
    return (total % 11) % 10 == int(cont[10])


def _fecha_iso(txt):
    t = str(txt or "").strip()
    for fmt in ("%d-%m-%Y", "%d/%m/%Y", "%Y-%m-%d", "%d.%m.%Y"):
        try:
            return datetime.strptime(t[:10], fmt).date().isoformat()
        except ValueError:
            pass
    return None


def _entero(v, defecto=0):
    try:
        return int(round(float(str(v).replace(",", "."))))
    except (TypeError, ValueError):
        return defecto


def _t(txt, size=12, color=None, peso=None):
    return ft.Text(str(txt if txt is not None else ""), size=size, color=color or UI["texto"], weight=peso)


def _chip(texto: str, color: str):
    return ft.Container(
        padding=ft.Padding.symmetric(horizontal=8, vertical=3), border_radius=4,
        bgcolor=ft.Colors.with_opacity(0.16, color), border=ft.Border.all(1, ft.Colors.with_opacity(0.5, color)),
        content=ft.Text(texto, size=11, weight=ft.FontWeight.W_600, color=UI["texto"]),
    )


def _col(txt: str, numerica: bool = False):
    return ft.DataColumn(ft.Text(txt, size=11.5, weight=ft.FontWeight.W_600, color=UI["texto_2"]), numeric=numerica)


def _miles(v) -> str:
    try:
        return f"{int(round(float(v))):,}".replace(",", ".")
    except (TypeError, ValueError):
        return "—"


def _fecha(v) -> str:
    if not v:
        return "—"
    s = str(v)
    if len(s) <= 10:
        try:
            return date.fromisoformat(s[:10]).strftime("%d-%m-%Y")
        except ValueError:
            return s
    return formatear_fecha_hora_chile(v)


def texto_ocs(c: dict, largo: int = 40) -> str:
    """'OC 1967' / 'OC 1967, 2200' / 'Sin OC'."""
    ocs = [str(o.get("tranid") or o.get("numero_oc") or "") for o in (c.get("ocs") or []) if o.get("numero_oc")]
    return ("OC " + ", ".join(ocs))[:largo] if ocs else "Sin OC"


def leer_llegadas(page, desde: date, hasta: date) -> list:
    return list(supabase.rpc("wms_llegadas_contenedores", {"p_bodega": obtener_bodega_activa(page),
                                                           "p_desde": desde.isoformat(), "p_hasta": hasta.isoformat()}
                             ).execute().data or [])


def leer_arribos(page) -> list:
    return list(supabase.rpc("wms_arribos_programados", {"p_bodega": obtener_bodega_activa(page)}).execute().data or [])


class LlegadasModulo:
    def __init__(self, page: ft.Page, panel_recepciones=None, recepcion=None):
        self.page = page
        self.panel_recepciones = panel_recepciones
        self.recepcion = recepcion           # para leer el PDF del PL con la misma IA de Recepción
        self._picker = None
        self._al_archivo = None
        self._nombre_subida = ""
        hoy = date.today()
        self.anio, self.mes = hoy.year, hoy.month
        self.citas = []
        self._sub = 0
        if panel_recepciones is not None:       # al guardar la agenda, el calendario también se actualiza
            panel_recepciones.al_guardar_agenda = self._refrescar_si_visible

        self.lbl_mes = _t("", 18, peso=ft.FontWeight.W_700)
        self.txt_buscar = ft.TextField(
            hint_text="Buscar contenedor, OC o proveedor", dense=True, width=260, bgcolor=UI["input"], color=UI["texto"],
            border_color=UI["borde"], focused_border_color=UI["acento"], border_radius=6,
            prefix_icon=ft.Icons.SEARCH_ROUNDED, text_style=ft.TextStyle(size=12), on_change=lambda e: self._pintar())
        self.k_mes, self.k_mes_d = ft.Text("0"), _t("", 11, UI["texto_3"])
        self.k_hoy, self.k_hoy_d = ft.Text("0"), _t("", 11, UI["texto_3"])
        self.k_prox, self.k_prox_d = ft.Text("0"), _t("próximos 7 días", 11, UI["texto_3"])
        self.k_atr, self.k_atr_d = ft.Text("0"), _t("pasó la cita y no llegan", 11, UI["texto_3"])
        self.k_pa, self.k_pa_d = ft.Text("0"), _t("PL informado, falta la cita", 11, UI["texto_3"])
        self.tabla_pa = ft.DataTable(
            heading_row_height=38, data_row_min_height=40, data_row_max_height=52,
            columns=[_col("Contenedor"), _col("OC"), _col("Proveedor"), _col("PL"), _col("Unidades", True), _col("Informado"),
                     _col("ETA"), _col("")], rows=[])
        self.txt_vacio_pa = _t("No hay PL informados pendientes de agenda.", 12.5, UI["texto_2"])
        self.arribos = []
        self.tabla_arr = ft.DataTable(
            heading_row_height=38, data_row_min_height=44, data_row_max_height=72,
            columns=[_col("ETA a CD"), _col("Marca"), _col("PO"), _col("OC NetSuite"), _col("Contenedor(es)"), _col("Estado"),
                     _col("")], rows=[])
        self.txt_vacio_arr = _t("No hay arribos informados. Use «Pegar tabla del correo» o «Agregar PO».", 12.5, UI["texto_2"])
        self.grilla = ft.Column(spacing=4, tight=True)
        self.tabla = ft.DataTable(
            heading_row_height=38, data_row_min_height=40, data_row_max_height=52, show_checkbox_column=False,
            columns=[_col("Fecha"), _col("Hora"), _col("Contenedor"), _col("OC"), _col("Proveedor"), _col("PL"),
                     _col("Unidades PL", True), _col("Estado")], rows=[])
        self.txt_vacio = _t("No hay contenedores agendados este mes. Use «Agendar contenedores».", 12.5, UI["texto_2"])
        leyenda = ft.Row([_chip(t, c) for c, t in ESTADOS.values()] + [_chip("ETA del correo · sin contenedor", "#F59E0B")],
                         spacing=8, wrap=True)

        # Cabecera común (mes, acciones e indicadores) y un cuerpo por sub-módulo: calendario / PL por agendar / del mes
        self.cabecera_cal = ft.Column([
            ft.Container(
                padding=14, border_radius=10, bgcolor=UI["card"], border=ft.Border.all(1, UI["borde"]),
                content=ft.Row([
                    ft.Row([
                        ft.IconButton(icon=ft.Icons.CHEVRON_LEFT_ROUNDED, icon_color=UI["acento"], tooltip="Mes anterior",
                                      on_click=lambda e: self._mover_mes(-1)),
                        self.lbl_mes,
                        ft.IconButton(icon=ft.Icons.CHEVRON_RIGHT_ROUNDED, icon_color=UI["acento"], tooltip="Mes siguiente",
                                      on_click=lambda e: self._mover_mes(1)),
                        ui_boton("Hoy", None, lambda e: self._ir_hoy(), "texto"),
                    ], spacing=4, tight=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
                    ft.Row([self.txt_buscar,
                            ui_boton("Cargar PL", ft.Icons.UPLOAD_FILE_ROUNDED, lambda e: self._cargar_pl()),
                            ui_boton("Agenda de Marco", ft.Icons.EVENT_AVAILABLE_OUTLINED, lambda e: self._agendar(), "secundario"),
                            ui_boton("Actualizar", ft.Icons.REFRESH_ROUNDED, lambda e: self.refrescar(), "secundario")],
                           spacing=8, wrap=True, run_spacing=8),
                ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN, wrap=True, run_spacing=8,
                   vertical_alignment=ft.CrossAxisAlignment.CENTER),
            ),
            ft.ResponsiveRow([
                ui_kpi(self.k_pa, "Por agendar", ft.Icons.PENDING_ACTIONS_ROUNDED, ESTADOS["POR_AGENDAR"][0], self.k_pa_d),
                ui_kpi(self.k_hoy, "Llegan hoy", ft.Icons.TODAY_ROUNDED, ESTADOS["HOY"][0], self.k_hoy_d),
                ui_kpi(self.k_prox, "Por llegar", ft.Icons.LOCAL_SHIPPING_OUTLINED, ESTADOS["PROGRAMADO"][0], self.k_prox_d),
                ui_kpi(self.k_atr, "Atrasados", ft.Icons.REPORT_PROBLEM_OUTLINED, ESTADOS["ATRASADO"][0], self.k_atr_d),
                ui_kpi(self.k_mes, "Contenedores del mes", ft.Icons.CALENDAR_MONTH_OUTLINED, UI["acento"], self.k_mes_d),
            ], spacing=12, run_spacing=12),
        ], spacing=14, tight=True)
        self.cuerpo_arr = ui_tarjeta(
            ft.Column([ui_tabla(self.tabla_arr, 420), self.txt_vacio_arr], spacing=8, tight=True),
            titulo="Próximos arribos (correo)",
            subtitulo="PO con su ETA a CD, antes de saber el contenedor. Cuando llegue el dato, «Contenedor». Con el contenedor "
                      "asignado, el estado avanza solo: PL cargado, agendado y recepcionado.",
            acciones=[ui_boton("Pegar tabla del correo", ft.Icons.CONTENT_PASTE_ROUNDED, lambda e: self._arribos_pegar()),
                      ui_boton("Agregar PO", ft.Icons.ADD_ROUNDED, lambda e: self._arribo_editar(None), "secundario")],
            icono=ft.Icons.SAILING_OUTLINED)
        self.cuerpo_pl = ui_tarjeta(ft.Column([ui_tabla(self.tabla_pa, 520), self.txt_vacio_pa], spacing=8, tight=True),
                       titulo="PL informados por agendar",
                       subtitulo="Ricci informa el PL antes de la liberación: se carga aquí con «Cargar PL». Cuando Marco da la "
                                 "hora, «Agendar» (o pegue su correo en «Agenda de Marco»).",
                       icono=ft.Icons.PENDING_ACTIONS_ROUNDED)
        self.cuerpo_pa = ft.Column([self.cuerpo_arr, self.cuerpo_pl], spacing=14, tight=True)
        self.cuerpo_cal = ui_tarjeta(ft.Column([leyenda, self.grilla], spacing=10, tight=True), titulo="Calendario de llegada de contenedores",
                       subtitulo="Agendados en su día de cita; los recepcionados, en el día que el WMS escaneó el primer pallet. "
                                 "Clic en un contenedor para ver su OC, la línea de tiempo y el PL contra lo recibido.",
                       icono=ft.Icons.CALENDAR_MONTH_OUTLINED)
        self.cuerpo_mes = ui_tarjeta(ft.Column([ui_tabla(self.tabla, 520), self.txt_vacio], spacing=8, tight=True),
                                     titulo="Contenedores del mes", icono=ft.Icons.VIEW_LIST_ROUNDED)
        self.cuerpo_llegadas = ft.Container(content=self.cuerpo_cal)
        self.vista_calendario = ft.Column([self.cabecera_cal, self.cuerpo_llegadas], spacing=14, tight=True)

        self.contenedor = ft.Container(content=self.vista_calendario)
        self.vista = ft.Container(padding=14, bgcolor=UI["bg"], expand=True,
                                  content=ft.Column([self.contenedor], spacing=12, scroll=ft.ScrollMode.AUTO, expand=True))

    # ================================================================== navegación
    # Sub-módulos: 0 calendario · 1 PL por agendar · 2 contenedores del mes · 3 recibido · 4 esperado sin recibir
    def sel_sub(self, idx: int):
        self._sub = idx if idx in (0, 1, 2, 3, 4) else 0
        if self._sub >= 3 and self.panel_recepciones is not None:
            self.panel_recepciones.mostrar("esperado" if self._sub == 4 else "recibido")
            self.contenedor.content = self.panel_recepciones.vista
            self.panel_recepciones.refrescar()
        else:
            self._sub = min(self._sub, 2)
            self.cuerpo_llegadas.content = [self.cuerpo_cal, self.cuerpo_pa, self.cuerpo_mes][self._sub]
            self.contenedor.content = self.vista_calendario
            self.refrescar()

    def refrescar(self, e=None):
        if self._sub >= 3 and self.panel_recepciones is not None:
            self.panel_recepciones.refrescar()
            return
        ini, fin = self._rango_mes()
        hoy = date.today()
        try:   # el mes visible + los próximos 7 días (para los indicadores)
            self.citas = leer_llegadas(self.page, min(ini, hoy - timedelta(days=30)), max(fin, hoy + timedelta(days=7)))
        except Exception as ex:
            self.citas = []
            msg = str(getattr(ex, "message", None) or ex)
            if "wms_llegadas_contenedores" in msg or "PGRST202" in msg:
                msg = "falta ejecutar 82_llegadas_contenedores.sql en Supabase"
            self._notificar(f"No se pudo leer la agenda: {msg}", "#B91C1C")
        try:
            self.arribos = leer_arribos(self.page)
        except Exception as ex:
            self.arribos = []
            msg = str(getattr(ex, "message", None) or ex)
            if "wms_arribos_programados" in msg or "PGRST202" in msg:
                self.txt_vacio_arr.value = "Falta ejecutar 99_arribos_programados.sql en Supabase."
            else:
                self._notificar(f"No se pudieron leer los próximos arribos: {msg}", "#B91C1C")
        self._pintar()

    def _refrescar_si_visible(self):
        if self._sub <= 2:
            self.refrescar()

    def _rango_mes(self):
        return date(self.anio, self.mes, 1), date(self.anio, self.mes, calendar.monthrange(self.anio, self.mes)[1])

    def _mover_mes(self, delta: int):
        m = self.mes + delta
        self.anio += (m - 1) // 12
        self.mes = (m - 1) % 12 + 1
        self.refrescar()

    def _ir_hoy(self):
        hoy = date.today()
        self.anio, self.mes = hoy.year, hoy.month
        self.refrescar()

    # ================================================================== pintar
    def _notificar(self, t, c="#0284C7"):
        notificar_global(self.page, t, c)

    def _update(self):
        try:
            self.page.update()
        except Exception:
            pass

    def _filtradas(self):
        q = (self.txt_buscar.value or "").strip().upper()
        if not q:
            return list(self.citas)
        return [c for c in self.citas
                if q in f"{c.get('contenedor')} {texto_ocs(c, 200)} {c.get('proveedor') or ''} {c.get('referencia') or ''}".upper()]

    def _pintar(self):
        ini, fin = self._rango_mes()
        hoy = date.today()
        self.lbl_mes.value = f"{MESES[self.mes - 1]} {self.anio}"
        todas = self._filtradas()
        por_agendar = [c for c in todas if c.get("estado") == "POR_AGENDAR"]
        todas = [c for c in todas if c.get("estado") != "POR_AGENDAR"]
        del_mes = [c for c in todas if ini.isoformat() <= str(c.get("fecha"))[:10] <= fin.isoformat()]
        hoy_l = [c for c in todas if str(c.get("fecha"))[:10] == hoy.isoformat()]
        prox = [c for c in todas if c.get("estado") == "PROGRAMADO" and str(c.get("fecha"))[:10] <= (hoy + timedelta(days=7)).isoformat()]
        self.k_pa.value = str(len(por_agendar))
        self.k_pa_d.value = (f"{_miles(sum(int(c.get('unidades_pl') or 0) for c in por_agendar))} UN en PL · falta la cita"
                             if por_agendar else "PL informado, falta la cita")
        self.tabla_pa.rows = [ft.DataRow(
            on_select_change=lambda e, x=c: self._detalle(x),
            cells=[
                ft.DataCell(_t(c.get("contenedor"), 12.5, UI["acento"], ft.FontWeight.W_700)),
                ft.DataCell(_t(texto_ocs(c), 12)),
                ft.DataCell(_t(str(c.get("proveedor") or "—")[:28], 12, UI["texto_2"])),
                ft.DataCell(_t(c.get("referencia") or "—", 12, UI["texto_2"])),
                ft.DataCell(_t(_miles(c.get("unidades_pl")) if c.get("unidades_pl") else "—", 12)),
                ft.DataCell(_t(_fecha(c.get("pl_informado_en"))[:10], 12, UI["texto_2"])),
                ft.DataCell(_t(_fecha(c.get("eta")) if c.get("eta") else "—", 12, UI["texto_2"])),
                ft.DataCell(ui_boton("Agendar", ft.Icons.EVENT_AVAILABLE_OUTLINED, lambda e, x=c: self._agendar_uno(x), "texto")),
            ]) for c in por_agendar]
        self.txt_vacio_pa.visible = not por_agendar
        q = (self.txt_buscar.value or "").strip().upper()
        arribos = [a for a in self.arribos
                   if not q or q in f"{a.get('marca')} {a.get('po')} {' '.join(x.get('contenedor') or '' for x in a.get('contenedores') or [])}".upper()]
        self.tabla_arr.rows = [ft.DataRow(cells=[
            ft.DataCell(_t(_fecha(a.get("eta")) if a.get("eta") else "—", 12.5, peso=ft.FontWeight.W_700)),
            ft.DataCell(_t(a.get("marca") or "—", 12)),
            ft.DataCell(_t(a.get("po"), 12.5, UI["acento"], ft.FontWeight.W_700)),
            ft.DataCell(self._celda_oc(a)),
            ft.DataCell(ft.Column([
                ft.Row([_t(x.get("contenedor"), 12, peso=ft.FontWeight.W_600),
                        _chip(*reversed(ESTADO_CONT_ARRIBO.get(x.get("estado"), (UI["texto_2"], x.get("estado") or ""))))
                        if x.get("estado") != "AGENDADO" else
                        _chip(f"Agendado {_fecha(x.get('fecha_cita'))} {x.get('hora_cita') or ''}".strip(), ESTADO_CONT_ARRIBO["AGENDADO"][0])],
                       spacing=6) for x in (a.get("contenedores") or [])] or [_t("Sin contenedor", 12, UI["texto_3"])],
                spacing=2, tight=True)),
            ft.DataCell(_chip("ETA pasada · sin contenedor", "#d03b3b")
                        if a.get("estado") == "SIN_CONTENEDOR" and a.get("eta") and str(a["eta"])[:10] < hoy.isoformat() else
                        _chip(*reversed(ESTADO_ARRIBO.get(a.get("estado"), (UI["texto_2"], a.get("estado") or ""))))),
            ft.DataCell(ft.Row([
                ui_boton("Contenedor", ft.Icons.DIRECTIONS_BOAT_OUTLINED, lambda e, x=a: self._arribo_contenedores(x), "texto"),
                ft.IconButton(icon=ft.Icons.EDIT_OUTLINED, icon_color=UI["texto_2"], tooltip="Editar ETA, marca o PO",
                              on_click=lambda e, x=a: self._arribo_editar(x)),
                ft.IconButton(icon=ft.Icons.DELETE_OUTLINE_ROUNDED, icon_color="#d03b3b", tooltip="Quitar este arribo",
                              on_click=lambda e, x=a: self._arribo_quitar(x)),
            ], spacing=0, tight=True)),
        ]) for a in arribos]
        self.txt_vacio_arr.visible = not arribos
        atr = [c for c in todas if c.get("estado") == "ATRASADO"]
        self.k_hoy.value = str(len(hoy_l))
        llegaron = sum(1 for c in hoy_l if c.get("estado") == "LLEGO")
        sig = sorted([c for c in hoy_l if c.get("estado") != "LLEGO"], key=lambda c: str(c.get("hora_cita") or "99"))
        self.k_hoy_d.value = (f"{llegaron} ya llegaron" + (f" · próximo {sig[0].get('hora_cita') or 'sin hora'} {sig[0].get('contenedor')}"
                                                         if sig else ""))
        self.k_prox.value = str(len(prox))
        self.k_atr.value = str(len(atr))
        self.k_mes.value = str(len(del_mes))
        self.k_mes_d.value = f"{sum(1 for c in del_mes if c.get('estado') == 'LLEGO')} llegaron"
        por_dia = {}
        for c in del_mes:
            por_dia.setdefault(str(c.get("fecha"))[:10], []).append(c)
        eta_dia = {}
        for a in arribos:      # en el calendario: solo los que aún no tienen contenedor, en su ETA
            if a.get("estado") == "SIN_CONTENEDOR" and a.get("eta") and ini.isoformat() <= str(a["eta"])[:10] <= fin.isoformat():
                eta_dia.setdefault(str(a["eta"])[:10], []).append(a)
        self._pintar_grilla(por_dia, eta_dia)
        self.tabla.rows = [ft.DataRow(
            on_select_change=lambda e, x=c: self._detalle(x),
            cells=[
                ft.DataCell(_t(_fecha(c.get("fecha")), 12)),
                ft.DataCell(_t(c.get("hora_cita") or "—", 12, peso=ft.FontWeight.W_600)),
                ft.DataCell(_t(c.get("contenedor"), 12.5, UI["acento"], ft.FontWeight.W_700)),
                ft.DataCell(_t(texto_ocs(c), 12)),
                ft.DataCell(_t(str(c.get("proveedor") or "—")[:28], 12, UI["texto_2"])),
                ft.DataCell(_t(c.get("referencia") or "—", 12, UI["texto_2"])),
                ft.DataCell(_t(_miles(c.get("unidades_pl")) if c.get("unidades_pl") else "—", 12)),
                ft.DataCell(self._chip_estado(c)),
            ]) for c in del_mes]
        self.txt_vacio.visible = not del_mes
        self._update()

    def _chip_estado(self, c):
        color, nombre = ESTADOS.get(c.get("estado"), (UI["texto_2"], c.get("estado") or ""))
        if c.get("estado") == "LLEGO" and c.get("llego_en"):
            nombre = f"Recepcionado {formatear_fecha_hora_chile(c.get('llego_en'))[-5:]}"
        return _chip(nombre, color)

    def _pintar_grilla(self, por_dia, eta_dia=None):
        hoy = date.today()
        semanas = calendar.Calendar(firstweekday=0).monthdatescalendar(self.anio, self.mes)
        filas = [ft.Row([ft.Container(expand=1, content=_t(d, 11.5, UI["texto_2"], ft.FontWeight.W_600)) for d in DIAS], spacing=4)]
        for semana in semanas:
            celdas = []
            for d in semana:
                del_mes = d.month == self.mes
                lista = sorted(por_dia.get(d.isoformat(), []), key=lambda c: str(c.get("hora_cita") or "99"))
                chips = []
                for c in lista[:4]:
                    color, nombre = ESTADOS.get(c.get("estado"), (UI["texto_2"], ""))
                    chips.append(ft.Container(
                        padding=ft.Padding.symmetric(horizontal=6, vertical=2), border_radius=4,
                        bgcolor=ft.Colors.with_opacity(0.18, color), border=ft.Border(left=ft.BorderSide(3, color)),
                        ink=True, on_click=lambda e, x=c: self._detalle(x),
                        tooltip=f"{nombre} · {c.get('contenedor')} · {texto_ocs(c, 80)} · {c.get('proveedor') or ''}",
                        content=ft.Column([
                            ft.Text(f"{(formatear_fecha_hora_chile(c.get('llego_en'))[-5:] if c.get('estado') == 'LLEGO' and c.get('llego_en') else c.get('hora_cita')) or '--:--'}  {c.get('contenedor')}", size=10.5, color=UI["texto"],
                                    weight=ft.FontWeight.W_600, max_lines=1, overflow=ft.TextOverflow.ELLIPSIS),
                            ft.Text(texto_ocs(c, 30), size=10, color=UI["texto_2"], max_lines=1, overflow=ft.TextOverflow.ELLIPSIS),
                        ], spacing=0, tight=True)))
                if len(lista) > 4:
                    chips.append(ft.Text(f"+{len(lista) - 4} más", size=10.5, color=UI["acento"]))
                etas = (eta_dia or {}).get(d.isoformat(), [])
                cupo = max(0, 4 - len(lista[:4]))
                for a in etas[:cupo]:
                    chips.append(ft.Container(
                        padding=ft.Padding.symmetric(horizontal=6, vertical=2), border_radius=4,
                        bgcolor=ft.Colors.with_opacity(0.10, "#F59E0B"), border=ft.Border.all(1, ft.Colors.with_opacity(0.6, "#F59E0B")),
                        ink=True, on_click=lambda e, x=a: self._arribo_contenedores(x),
                        tooltip=f"ETA del correo · {a.get('marca') or ''} {a.get('po')} · sin contenedor (clic para asignarlo)",
                        content=ft.Text(f"ETA  {a.get('po')}", size=10.5, color=UI["texto"], weight=ft.FontWeight.W_600,
                                        max_lines=1, overflow=ft.TextOverflow.ELLIPSIS)))
                if len(etas) > cupo:
                    chips.append(ft.Text(f"+{len(etas) - cupo} ETA", size=10.5, color="#F59E0B"))
                celdas.append(ft.Container(
                    expand=1, height=150, padding=6, border_radius=6,
                    bgcolor=UI["card_alt"] if del_mes else UI["bg"],
                    border=ft.Border.all(2 if d == hoy else 1, UI["acento"] if d == hoy else UI["borde"]),
                    on_click=(lambda e, dd=d, ll=lista: self._dialogo_dia(dd, ll)) if lista else None,
                    content=ft.Column([
                        ft.Row([ft.Text(str(d.day), size=12, weight=ft.FontWeight.W_700,
                                        color=UI["texto"] if del_mes else UI["texto_3"]),
                                *([_t(f"{len(lista)} cont.", 10.5, UI["texto_3"])] if lista else [])],
                               alignment=ft.MainAxisAlignment.SPACE_BETWEEN),
                        *chips,
                    ], spacing=3, tight=True),
                ))
            filas.append(ft.Row(celdas, spacing=4, vertical_alignment=ft.CrossAxisAlignment.START))
        self.grilla.controls = filas

    # ================================================================== diálogos
    def _cerrar(self, e=None):
        try:
            self.page.pop_dialog()
        except Exception:
            pass

    def _dialogo(self, titulo, contenido, acciones, ancho=640, alto=None):
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=_t(titulo, 18, peso=ft.FontWeight.W_700),
            content=ft.Container(width=ancho, height=alto, content=contenido), actions=acciones,
            actions_alignment=ft.MainAxisAlignment.END))

    def _dialogo_dia(self, d, lista):
        filas = []
        for c in lista:
            color, _ = ESTADOS.get(c.get("estado"), (UI["texto_2"], ""))
            filas.append(ft.Container(
                padding=8, border_radius=6, bgcolor=UI["card_alt"], border=ft.Border(left=ft.BorderSide(3, color)), ink=True,
                on_click=lambda e, x=c: (self._cerrar(), self._detalle(x)),
                content=ft.Row([_t(c.get("hora_cita") or "--:--", 12.5, peso=ft.FontWeight.W_700),
                                _t(c.get("contenedor"), 12.5, UI["acento"], ft.FontWeight.W_700),
                                _t(texto_ocs(c), 12), _t(str(c.get("proveedor") or "")[:30], 12, UI["texto_2"]),
                                self._chip_estado(c)], spacing=10, wrap=True)))
        self._dialogo(f"{d.strftime('%d-%m-%Y')} · {len(lista)} contenedor(es)",
                      ft.Column(filas, spacing=6, scroll=ft.ScrollMode.AUTO),
                      [ui_boton("Cerrar", None, self._cerrar, "texto")], 560, min(440, 64 * len(lista) + 20))

    def _detalle(self, c):
        """La OC del contenedor: datos de NetSuite y, por OC, el PL del contenedor contra lo recibido."""
        def paso(hecho, titulo, valor, nota=""):
            return ft.Row([
                ft.Icon(ft.Icons.CHECK_CIRCLE_ROUNDED if hecho else ft.Icons.RADIO_BUTTON_UNCHECKED_ROUNDED, size=18,
                        color=ESTADOS["LLEGO"][0] if hecho else UI["texto_3"]),
                ft.Column([_t(titulo, 12.5, peso=ft.FontWeight.W_600),
                           _t(valor + (f"  ·  {nota}" if nota else ""), 12, UI["texto_2"])], spacing=0, tight=True),
            ], spacing=8)

        atraso = c.get("dias_atraso_cita")
        bloques = [
            ft.Row([self._chip_estado(c), _t(f"PL {c.get('referencia')}" if c.get("referencia") else "", 12, UI["texto_2"]),
                    _t(f"Naviera {c.get('naviera')}" if c.get("naviera") else "", 12, UI["texto_2"])], spacing=12, wrap=True),
            paso(c.get("pl_cargado"), "1 · PL informado (Ricci)",
                 _fecha(c.get("pl_informado_en")) if c.get("pl_cargado") else "Sin PL cargado",
                 (f"{_miles(c.get('unidades_pl'))} UN en {c.get('lineas_pl') or 0} líneas" if c.get("unidades_pl") else "")
                 + (f" · ETA {_fecha(c.get('eta'))}" if c.get("eta") else "")),
            paso(bool(c.get("fecha_cita")), "2 · Agendado (Marco)",
                 f"{_fecha(c.get('fecha_cita'))} {c.get('hora_cita') or ''}".strip() if c.get("fecha_cita") else "Falta la cita",
                 f"agendado el {_fecha(c.get('agendado_en'))[:10]}" if c.get("agendado_en") else ""),
            paso(bool(c.get("llego_en")), "3 · Recepcionado en el CD (primer pallet escaneado)",
                 formatear_fecha_hora_chile(c.get("llego_en")) if c.get("llego_en") else "Aún no llega",
                 (f"{_miles(c.get('pallets_recibidos'))} pallets · {_miles(c.get('unidades_recibidas'))} UN"
                  + (f" · último {formatear_fecha_hora_chile(c.get('ultimo_pallet_en'))[-5:]}" if c.get("ultimo_pallet_en") else "")
                  + (f" · {atraso} día(s) después de la cita" if atraso and atraso > 0 else (" · el día de la cita" if atraso == 0 else ""))
                  + (f" · {str(c.get('dias_pl_a_llegada')).replace('.', ',')} d desde el PL" if c.get("dias_pl_a_llegada") is not None else ""))
                 if c.get("llego_en") else ""),
        ]
        if c.get("observacion"):
            bloques.append(_t(c.get("observacion"), 11.5, UI["texto_3"]))
        ocs = c.get("ocs") or []
        if not ocs:
            bloques.append(_t("Este contenedor no tiene OC asociada: cárguele el PL con «Cargar PL» o indique la OC al agendar.",
                              12.5, UI["alerta"]))
        for o in ocs:
            num = o.get("numero_oc")
            bloques.append(ft.Divider(height=10, color=UI["borde"]))
            bloques.append(ft.Row([
                _t(f"OC {o.get('tranid') or num}", 16, UI["acento"], ft.FontWeight.W_700),
                _t(o.get("proveedor") or c.get("proveedor") or "", 13, peso=ft.FontWeight.W_600),
            ], spacing=12, wrap=True))
            bloques.append(_t(f"NetSuite: {o.get('estado_ns') or 'sin dato (actualice desde NetSuite en Recepción)'}"
                              + (f" · esperada {_fecha(o.get('fecha_esperada'))}" if o.get("fecha_esperada") else "")
                              + (f" · {_miles(o.get('unidades'))} UN en la OC" if o.get("unidades") else ""), 12, UI["texto_2"]))
            try:
                det = supabase.rpc("wms_oc_contenedor_detalle", {"p_numero_oc": num, "p_contenedor": c.get("contenedor")}
                                   ).execute().data or {}
            except Exception:
                det = {}
            lineas = det.get("lineas") or []
            base = det.get("contenedor") or {}
            if lineas:
                un_pl = sum(int(x.get("unidades_pl") or 0) for x in lineas)
                un_rec = sum(int(x.get("unidades_recibidas") or 0) for x in lineas)
                bloques.append(_t(f"Packing list del contenedor: {_miles(un_pl)} UN en {len(lineas)} SKU · recibido {_miles(un_rec)} UN"
                                  + (f" en {_miles(base.get('pallets'))} pallets" if base.get("pallets") else ""), 12.5,
                                  peso=ft.FontWeight.W_600))
                t = ft.DataTable(heading_row_height=32, data_row_min_height=30, data_row_max_height=36, column_spacing=16,
                                 columns=[_col("SKU"), _col("Descripción"), _col("Lotes PL"), _col("PL", True), _col("Recibido", True),
                                          _col("Dif.", True)], rows=[])
                for x in lineas[:60]:
                    dif = int(x.get("diferencia") or 0)
                    t.rows.append(ft.DataRow(cells=[
                        ft.DataCell(_t(x.get("sku"), 11.5, peso=ft.FontWeight.W_600)),
                        ft.DataCell(_t(str(x.get("descripcion") or "")[:34], 11.5, UI["texto_2"])),
                        ft.DataCell(_t(str(x.get("lotes_pl") or "—")[:20], 11.5, UI["texto_2"])),
                        ft.DataCell(_t(_miles(x.get("unidades_pl")) if x.get("unidades_pl") is not None else "—", 11.5)),
                        ft.DataCell(_t(_miles(x.get("unidades_recibidas")), 11.5)),
                        ft.DataCell(_t(("+" if dif > 0 else "") + _miles(dif) if dif else "0", 11.5,
                                       UI["peligro"] if dif else UI["texto_3"]))]))
                bloques.append(ft.Row([t], scroll=ft.ScrollMode.AUTO))
                if len(lineas) > 60:
                    bloques.append(_t(f"… y {len(lineas) - 60} SKU más (detalle completo en Recepción › Seguimiento de OC).", 11.5, UI["texto_3"]))
            else:
                bloques.append(_t("Sin packing list cargado para este contenedor.", 12, UI["texto_3"]))
        acciones = [ui_boton("Cerrar", None, self._cerrar, "texto")]
        if c.get("estado") == "POR_AGENDAR":
            acciones = [ui_boton("Quitar PL", ft.Icons.DELETE_OUTLINE_ROUNDED, lambda e: self._quitar_pl(c), "texto"),
                        ui_boton("Agendar", ft.Icons.EVENT_AVAILABLE_OUTLINED, lambda e: (self._cerrar(), self._agendar_uno(c)),
                                 "secundario")] + acciones
        elif c.get("estado") != "LLEGO" and c.get("id"):
            acciones = [ui_boton("Cancelar cita", ft.Icons.EVENT_BUSY_ROUNDED, lambda e: self._cancelar(c), "texto"),
                        ui_boton("Reprogramar", ft.Icons.EDIT_CALENDAR_ROUNDED, lambda e: self._reprogramar(c), "secundario")] + acciones
        self._dialogo(f"Contenedor {c.get('contenedor')}", ft.Column(bloques, spacing=8, scroll=ft.ScrollMode.AUTO),
                      acciones, 760, 520)

    def _reprogramar(self, c):
        self._cerrar()
        txt_f = ft.TextField(label="Nueva fecha (DD-MM-AAAA)", value=_fecha(c.get("fecha_cita")), dense=True, width=190,
                             bgcolor=UI["input"], color=UI["texto"], border_color=UI["borde"], text_style=ft.TextStyle(size=12))
        txt_h = ft.TextField(label="Hora (HH:MM)", value=c.get("hora_cita") or "", dense=True, width=120,
                             bgcolor=UI["input"], color=UI["texto"], border_color=UI["borde"], text_style=ft.TextStyle(size=12))

        def guardar(e):
            try:
                f = datetime.strptime((txt_f.value or "").strip(), "%d-%m-%Y").date()
            except ValueError:
                self._notificar("Fecha inválida: use DD-MM-AAAA.", "#D97706")
                return
            try:
                supabase.rpc("wms_agenda_reprogramar", {"p_id": c.get("id"), "p_fecha": f.isoformat(), "p_hora": txt_h.value,
                                                        "p_usuario": str(getattr(self.page, "usuario_actual", "") or "PC")}).execute()
                self._cerrar()
                self._notificar(f"{c.get('contenedor')} reprogramado al {f.strftime('%d-%m-%Y')} {txt_h.value or ''}.", "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se pudo reprogramar: {str(getattr(ex, 'message', None) or ex).replace('WMS: ', '')}", "#B91C1C")
        self._dialogo(f"Reprogramar {c.get('contenedor')}", ft.Row([txt_f, txt_h], spacing=10),
                      [ui_boton("Cancelar", None, self._cerrar, "texto"), ui_boton("Guardar", ft.Icons.SAVE_ROUNDED, guardar)], 380)

    def _cancelar(self, c):
        self._cerrar()

        def ok(e):
            try:
                supabase.rpc("wms_agenda_cancelar", {"p_id": c.get("id"),
                                                     "p_usuario": str(getattr(self.page, "usuario_actual", "") or "PC")}).execute()
                self._cerrar()
                self._notificar(f"Cita de {c.get('contenedor')} cancelada.", "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se pudo cancelar: {ex}", "#B91C1C")
        self._dialogo("Cancelar cita", _t(f"Se cancela la cita de {c.get('contenedor')} del {_fecha(c.get('fecha_cita'))}.", 13),
                      [ui_boton("Volver", None, self._cerrar, "texto"), ui_boton("Cancelar cita", None, ok, "peligro")], 420)

    # ================================================================== próximos arribos (correo, script 99)
    def _campo(self, label, value="", width=None, **kw):
        return ft.TextField(label=label, value=value, dense=True, width=width, bgcolor=UI["input"], color=UI["texto"],
                            border_color=UI["borde"], focused_border_color=UI["acento"], text_style=ft.TextStyle(size=12), **kw)

    def _usuario(self):
        return str(getattr(self.page, "usuario_actual", "") or "PC")

    def _error(self, ex):
        return str(getattr(ex, "message", None) or ex).replace("WMS: ", "")

    def _celda_oc(self, a):
        """OC de NetSuite cuya nota trae la PO (o la elegida a mano)."""
        oc = a.get("oc") or {}
        if oc.get("tranid"):
            est = str(oc.get("estado_ns") or "").split(":")[-1].strip()
            return ft.Column([
                _t(f"OC {oc.get('tranid')}" + (" (a mano)" if oc.get("como") == "MANUAL" else ""), 12.5, peso=ft.FontWeight.W_600),
                _t(est[:30] or "—", 11, UI["texto_2"])], spacing=0, tight=True,
                tooltip=f"{oc.get('proveedor') or ''} · nota: {oc.get('nota') or ''}")
        if oc.get("como") == "POR_CONFIRMAR":
            ops = ", ".join(str(o.get("tranid")) for o in oc.get("opciones") or [])
            return ft.Container(content=_chip("Por confirmar", "#D97706"), ink=True, on_click=lambda e, x=a: self._arribo_editar(x),
                                tooltip=f"Hay más de una OC con esta PO en la nota ({ops}). Clic para elegirla.")
        return _t("Sin OC en NetSuite", 12, UI["texto_3"])

    def _arribos_pegar(self):
        """Pega la tabla «Próximos arribos» del correo: se revisa antes de guardar."""
        bodega = obtener_bodega_activa(self.page)
        txt = self._campo("Pegue aquí la tabla del correo (MARCA · PO · ETA A CD)", None, 630, multiline=True, min_lines=6, max_lines=10)
        vista = ft.Column(spacing=4, tight=True)
        estado = {"filas": []}
        btn = ui_boton("Guardar arribos", ft.Icons.SAVE_ROUNDED, None, disabled=True)

        def revisar(e=None):
            estado["filas"] = leer_tabla_arribos(txt.value, bodega)
            vista.controls = [ft.Row([
                _t(_fecha(f["eta"]), 12, peso=ft.FontWeight.W_700), _t(f["marca"] or "—", 12, UI["texto_2"]),
                _t(f["po"], 12, UI["acento"], ft.FontWeight.W_600),
                _t("Llega a " + ("Concepción" if "Concep" in f["bodega"] else "Santiago" if "Santiago" in f["bodega"] else f["bodega"]),
                   12, UI["texto_2"])], spacing=12) for f in estado["filas"]] or [
                _t("Todavía no se reconoce ninguna fila con fecha (DD-MM-AAAA).", 12, UI["texto_3"])]
            btn.disabled = not estado["filas"]
            btn.content.value = f"Guardar {len(estado['filas'])} arribo(s)" if estado["filas"] else "Guardar arribos"
            self._update()

        def guardar(e):
            try:
                r = supabase.rpc("wms_arribos_guardar", {"p_filas": estado["filas"], "p_bodega": bodega,
                                                          "p_usuario": self._usuario(), "p_origen": "Correo próximos arribos"}).execute().data or {}
                self._cerrar()
                self._notificar(f"Arribos guardados: {r.get('nuevos', 0)} nuevos, {r.get('actualizados', 0)} con ETA actualizada.",
                                "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se pudieron guardar: {self._error(ex)}", "#B91C1C")

        txt.on_change = revisar
        btn.on_click = guardar
        revisar()
        self._dialogo("Pegar arribos del correo", ft.Column([
            _t("Copie la tabla del correo (desde el encabezado hasta la última fila) y péguela. Si una PO ya está registrada, "
               "se actualiza su ETA. Las PO que terminan en «- CCP» quedan para Concepción y «- SCL» para Santiago; "
               "las demás, para la bodega activa.", 12, UI["texto_2"]),
            txt, _t("Se van a guardar:", 12.5, peso=ft.FontWeight.W_600),
            ft.Container(content=ft.Column([vista], scroll=ft.ScrollMode.AUTO), height=200)], spacing=10, tight=True),
            [ui_boton("Cancelar", None, self._cerrar, "texto"), btn], 660)

    def _arribo_editar(self, a):
        a = a or {}
        bodega = a.get("bodega") or obtener_bodega_activa(self.page)
        f_marca = self._campo("Marca", a.get("marca") or "", 200)
        f_po = self._campo("PO", a.get("po") or "", 260)
        f_eta = self._campo("ETA a CD (DD-MM-AAAA)", _fecha(a.get("eta")) if a.get("eta") else "", 200)
        f_obs = self._campo("Observación (opcional)", a.get("observacion") or "", 470)
        oc = a.get("oc") or {}
        f_oc = self._campo("OC NetSuite (opcional)", a.get("oc_manual") or "", 260,
                           hint_text="Solo si no la encuentra sola")
        ayuda_oc = (f"Encontrada por la nota: OC {oc.get('tranid')} ({oc.get('nota')})." if oc.get("como") == "NOTA" else
                    "Más de una OC tiene esta PO en la nota: " + ", ".join(
                        f"{o.get('tranid')} ({o.get('nota')})" for o in oc.get("opciones") or []) + ". Escriba la correcta."
                    if oc.get("como") == "POR_CONFIRMAR" else
                    "El WMS busca la OC cuya nota en NetSuite trae esta PO y la marca. Escríbala solo si no aparece o es otra.")
        dd = ft.Dropdown(label="Llega a", value=bodega, dense=True, width=240, bgcolor=UI["input"], color=UI["texto"],
                         border_color=UI["borde"], text_style=ft.TextStyle(size=12),
                         options=[ft.DropdownOption(key=v, text=v) for v in dict.fromkeys(list(BODEGAS_ARRIBO.values()) + [bodega])])

        def guardar(e):
            eta = _fecha_iso(f_eta.value) if (f_eta.value or "").strip() else None
            if (f_eta.value or "").strip() and not eta:
                self._notificar("ETA inválida: use DD-MM-AAAA.", "#D97706")
                return
            if not (f_po.value or "").strip():
                self._notificar("Falta la PO.", "#D97706")
                return
            fila = {"marca": f_marca.value, "po": f_po.value, "eta": eta or "", "bodega": dd.value, "observacion": f_obs.value,
                    "oc": (f_oc.value or "").strip()}
            if a.get("id"):
                fila["id"] = a["id"]
            try:
                supabase.rpc("wms_arribos_guardar", {"p_filas": [fila], "p_bodega": dd.value, "p_usuario": self._usuario(),
                                                      "p_origen": "Agregado a mano"}).execute()
                self._cerrar()
                self._notificar(f"Arribo {f_po.value.strip()} guardado.", "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se pudo guardar: {self._error(ex)}", "#B91C1C")
        self._dialogo("Editar arribo" if a.get("id") else "Agregar PO por llegar", ft.Column([
            ft.Row([f_marca, f_po], spacing=10, wrap=True), ft.Row([f_eta, dd], spacing=10, wrap=True),
            ft.Row([f_oc], spacing=10), _t(ayuda_oc, 11.5, UI["texto_2"]), f_obs],
            spacing=10, tight=True),
            [ui_boton("Cancelar", None, self._cerrar, "texto"), ui_boton("Guardar", ft.Icons.SAVE_ROUNDED, guardar)], 560)

    def _arribo_contenedores(self, a):
        """Asigna el o los contenedores de la PO (uno por línea o separados por coma)."""
        actuales = [x.get("contenedor") for x in (a.get("contenedores") or []) if x.get("contenedor")]
        sugeridos = [c for c in (a.get("contenedores_oc") or []) if c and c not in actuales]
        txt = self._campo("Contenedor(es)", "\n".join(actuales), 480, multiline=True, min_lines=2, max_lines=6,
                          hint_text="Ej. MSKU1234567 · uno por línea o separados por coma")
        aviso = _t("", 12, "#D97706")
        estado = {"confirmar": False}

        def agregar(c):
            lineas = [x for x in re.split(r"[,;\n]+", txt.value or "") if x.strip()]
            if c not in [contenedor_normal(x) for x in lineas]:
                txt.value = "\n".join(lineas + [c])
                self._update()

        def guardar(e):
            partes = [p for p in re.split(r"[,;\n]+", txt.value or "") if p.strip()]
            lista, malos, dudosos = [], [], []
            for p in partes:
                c = contenedor_normal(p)
                if not c:
                    malos.append(p.strip())
                    continue
                if not digito_control_ok(c):
                    dudosos.append(c)
                lista.append(c)
            if malos:
                aviso.value = f"No es un contenedor (4 letras y 7 números): {', '.join(malos)}"
                aviso.color = "#B91C1C"
                self._update()
                return
            if dudosos and not estado["confirmar"]:
                estado["confirmar"] = True
                aviso.value = (f"Revise {', '.join(dudosos)}: el dígito de control no calza (suele ser un error de tipeo). "
                               "Si está bien, toque Guardar otra vez.")
                aviso.color = "#D97706"
                self._update()
                return
            try:
                supabase.rpc("wms_arribo_contenedores", {"p_id": a.get("id"), "p_contenedores": list(dict.fromkeys(lista)),
                                                         "p_usuario": self._usuario()}).execute()
                self._cerrar()
                self._notificar(f"{a.get('po')}: " + (f"{len(lista)} contenedor(es) asignado(s)." if lista else "sin contenedor."),
                                "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se pudo asignar: {self._error(ex)}", "#B91C1C")
        self._dialogo(f"Contenedor de {a.get('po')}", ft.Column([
            _t(f"{a.get('marca') or ''} · ETA {_fecha(a.get('eta')) if a.get('eta') else 'sin fecha'}", 12.5, UI["texto_2"]),
            _t("Con el contenedor asignado, el arribo sigue solo: cuando se cargue su PL, se agende o se reciba el primer pallet, "
               "aquí se ve.", 12, UI["texto_2"]),
            *([ft.Row([_t(f"La OC {(a.get('oc') or {}).get('tranid')} ya tiene en el WMS: ", 12, UI["texto_2"]),
                       *[ui_boton(c, ft.Icons.ADD_ROUNDED, lambda e, cc=c: agregar(cc), "texto") for c in sugeridos]],
                      spacing=4, wrap=True)] if sugeridos else []),
            txt, aviso], spacing=10, tight=True),
            [ui_boton("Cancelar", None, self._cerrar, "texto"), ui_boton("Guardar", ft.Icons.SAVE_ROUNDED, guardar)], 520)

    def _arribo_quitar(self, a):
        def ok(e):
            try:
                supabase.rpc("wms_arribo_anular", {"p_id": a.get("id"), "p_usuario": self._usuario()}).execute()
                self._cerrar()
                self._notificar(f"Arribo {a.get('po')} quitado.", "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se pudo quitar: {self._error(ex)}", "#B91C1C")
        self._dialogo("Quitar arribo", _t(f"Se quita {a.get('po')} ({a.get('marca') or ''}) de los próximos arribos. "
                                          "Úselo si la PO no va a llegar o se registró dos veces.", 13),
                      [ui_boton("Volver", None, self._cerrar, "texto"), ui_boton("Quitar", None, ok, "peligro")], 460)

    def _agendar(self):
        if self.panel_recepciones is None:
            self._notificar("La agenda no está disponible.", "#D97706")
            return
        self.panel_recepciones._dialogo_agenda()

    # ================================================================== agendar uno (cita de Marco)
    def _agendar_uno(self, c):
        hoy = date.today()
        txt_f = ft.TextField(label="Fecha (DD-MM-AAAA)", value=hoy.strftime("%d-%m-%Y"), dense=True, width=180,
                             bgcolor=UI["input"], color=UI["texto"], border_color=UI["borde"], text_style=ft.TextStyle(size=12))
        txt_h = ft.TextField(label="Hora (HH:MM)", value="", dense=True, width=120, bgcolor=UI["input"], color=UI["texto"],
                             border_color=UI["borde"], text_style=ft.TextStyle(size=12))
        ocs = [o.get("numero_oc") for o in (c.get("ocs") or []) if o.get("numero_oc")]

        def guardar(e):
            f = _fecha_iso(txt_f.value)
            if not f:
                self._notificar("Fecha inválida: use DD-MM-AAAA.", "#D97706")
                return
            try:
                res = supabase.rpc("wms_agenda_guardar", {
                    "p_filas": [{"contenedor": c.get("contenedor"), "fecha_cita": f, "hora_cita": (txt_h.value or "").strip(),
                                 "numero_oc": ocs[0] if ocs else "", "referencia": c.get("referencia") or "",
                                 "proveedor": c.get("proveedor") or ""}],
                    "p_bodega": obtener_bodega_activa(self.page),
                    "p_usuario": str(getattr(self.page, "usuario_actual", "") or "PC"), "p_origen": "Agendado en Llegadas"}).execute().data or {}
                self._cerrar()
                self._notificar(f"{c.get('contenedor')} agendado el {_fecha(f)} {txt_h.value or ''}.".strip(), "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se pudo agendar: {str(getattr(ex, 'message', None) or ex).replace('WMS: ', '')}", "#B91C1C")
        self._dialogo(f"Agendar {c.get('contenedor')}", ft.Column([
            _t(f"{texto_ocs(c, 80)} · {c.get('proveedor') or ''}", 12.5, UI["texto_2"]),
            ft.Row([txt_f, txt_h], spacing=10)], spacing=10, tight=True),
            [ui_boton("Cancelar", None, self._cerrar, "texto"), ui_boton("Agendar", ft.Icons.SAVE_ROUNDED, guardar)], 420)

    def _quitar_pl(self, c):
        self._cerrar()

        def ok(e):
            try:
                n = supabase.rpc("wms_pl_preaviso_eliminar", {"p_contenedor": c.get("contenedor")}).execute().data
                self._cerrar()
                self._notificar(f"PL de {c.get('contenedor')} quitado ({n} registro(s)).", "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se pudo quitar: {str(getattr(ex, 'message', None) or ex).replace('WMS: ', '')}", "#B91C1C")
        self._dialogo("Quitar PL informado", _t(f"Se borra el PL del contenedor {c.get('contenedor')} ({texto_ocs(c, 80)}). "
                                               "Úselo si no va a llegar o se cargó con el contenedor equivocado.", 13),
                      [ui_boton("Volver", None, self._cerrar, "texto"), ui_boton("Quitar PL", None, ok, "peligro")], 460)

    # ================================================================== cargar PL (Ricci, antes de la liberación)
    def _cargar_pl(self):
        """Carga del PL con tres controles: contenedor válido (ISO 6346), unidades según la maestra y OC de NetSuite."""
        estado = {"grupos": [], "archivo": None, "oc_info": None, "correcciones": []}
        campo = lambda label, ancho: ft.TextField(label=label, dense=True, width=ancho, bgcolor=UI["input"], color=UI["texto"],
                                                  border_color=UI["borde"], focused_border_color=UI["acento"],
                                                  text_style=ft.TextStyle(size=12))
        t_oc, t_cont, t_ref = campo("OC de NetSuite *", 150), campo("Contenedor *", 170), campo("N° PL / invoice", 150)
        t_prov, t_eta = campo("Proveedor", 240), campo("ETA (DD-MM-AAAA)", 150)
        lbl = _t("", 12, UI["texto_2"])
        fila_oc = ft.Row(spacing=6, wrap=True, run_spacing=6)
        avisos = ft.Column(spacing=4, tight=True)
        resumen = ft.Column(spacing=4, tight=True)
        forzar = ft.Checkbox(label="Guardar igual: no es un contenedor (carga suelta o guía)", value=False, visible=False,
                             label_style=ft.TextStyle(size=11.5, color=UI["texto_2"]))

        def total_pl():
            return sum(_entero(x.get("unidades")) for g in estado["grupos"] for x in g["lineas"])

        def aviso(texto, color):
            avisos.controls.append(ft.Container(
                padding=ft.Padding.symmetric(horizontal=10, vertical=6), border_radius=6,
                bgcolor=ft.Colors.with_opacity(0.12, color), border=ft.Border(left=ft.BorderSide(3, color)),
                content=_t(texto, 11.5)))

        def revisar(e=None):
            """Vuelve a pintar los avisos con lo que hay en pantalla."""
            avisos.controls = []
            conts = [g["contenedor"] for g in estado["grupos"]] if len(estado["grupos"]) > 1 else [(t_cont.value or "")]
            malos = []
            for c in conts:
                n = contenedor_normal(c)
                if not n:
                    malos.append(c or "(vacío)")
                elif not digito_control_ok(n):
                    aviso(f"⚠ {n}: el dígito de control no calza. Revise si hay un número cambiado.", UI["alerta"])
            if malos:
                aviso("✖ Contenedor no válido: " + ", ".join(malos) + ". Debe ser 4 letras + 7 números (ej. MSKU1234567), "
                      "nunca el nombre del barco ni el viaje. Búsquelo en el BL o en el correo de Ricci.", UI["peligro"])
            forzar.visible = bool(malos)
            for c in estado["correcciones"][:8]:
                aviso("↺ " + c, UI["acento"])
            if len(estado["correcciones"]) > 8:
                aviso(f"↺ … y {len(estado['correcciones']) - 8} líneas más recalculadas con la maestra.", UI["acento"])
            info = estado["oc_info"]
            tot = total_pl()
            if info and info.get("unidades") and tot:
                dif = (tot - float(info["unidades"])) / float(info["unidades"])
                if abs(dif) > 0.10:
                    aviso(f"⚠ El PL suma {_miles(tot)} UN y la OC {info.get('tranid') or info.get('numero_oc')} en NetSuite tiene "
                          f"{_miles(info['unidades'])} UN ({dif:+.0%}). Revise cajas y unidades por caja antes de guardar "
                          "(si la OC trae varios contenedores, es normal que este PL sea solo una parte).", UI["alerta"])
                else:
                    aviso(f"✔ Unidades consistentes con la OC {info.get('tranid') or info.get('numero_oc')} de NetSuite "
                          f"({_miles(tot)} de {_miles(info['unidades'])} UN).", UI["exito"])
            self._update()

        def pintar():
            resumen.controls = []
            for g in estado["grupos"]:
                un = sum(_entero(x.get("unidades")) for x in g["lineas"])
                resumen.controls.append(_t(f"{g.get('contenedor') or '(sin contenedor)'}: {len(g['lineas'])} líneas · {_miles(un)} UN",
                                           12.5, peso=ft.FontWeight.W_600))
                for x in g["lineas"][:6]:
                    resumen.controls.append(_t(f"   {x.get('sku')} · {str(x.get('descripcion') or '')[:34]} · lote {x.get('lote') or 'S/L'}"
                                               f" · {_entero(x.get('cajas'))} cj × {x.get('multiplo')} = {_miles(_entero(x.get('unidades')))} UN",
                                               11.5, UI["texto_2"]))
                if len(g["lineas"]) > 6:
                    resumen.controls.append(_t(f"   … {len(g['lineas']) - 6} líneas más", 11.5, UI["texto_3"]))
            varios = len(estado["grupos"]) > 1
            t_cont.disabled = varios
            if varios:
                t_cont.value = ", ".join(g.get("contenedor") or "?" for g in estado["grupos"])
            revisar()

        def normalizar(lineas):
            out = []
            for x in lineas or []:
                sku = str(x.get("sku") or "").strip().upper()
                if not sku:
                    continue
                cajas = _entero(x.get("cajas") or x.get("cajas_esperadas"))
                mult = _entero(x.get("multiplo") or x.get("multiplo_empaque"), 0)
                un = _entero(x.get("unidades") or x.get("unidades_esperadas"))
                lote = str(x.get("lote") or x.get("lote_sugerido") or "S/L").strip().upper() or "S/L"
                out.append({"sku": sku, "descripcion": str(x.get("descripcion") or "").strip(), "lote": lote,
                            "vencimiento": str(x.get("vencimiento") or x.get("vencimiento_sugerido_cl") or "").strip() or None,
                            "cajas": cajas, "multiplo": mult, "unidades": un})
            return out

        def con_maestra():
            """Unidades por caja de la maestra: corrige las líneas donde el PL no calza (ej. 462 cj × 400)."""
            estado["correcciones"] = []
            skus = sorted({x["sku"] for g in estado["grupos"] for x in g["lineas"]})
            try:
                mult = dict(supabase.rpc("wms_multiplos_sku", {"p_skus": skus}).execute().data or {}) if skus else {}
            except Exception:
                mult = {}
            for g in estado["grupos"]:
                for x in g["lineas"]:
                    m = int(mult.get(x["sku"]) or 0)
                    cajas, un = x["cajas"], x["unidades"]
                    if m > 1 and cajas > 0:
                        esperado = cajas * m
                        if un and un != esperado:
                            estado["correcciones"].append(f"{x['sku']}: el PL dice {_miles(un)} UN ({cajas} cj); con la maestra "
                                                          f"(caja = {m}) son {_miles(esperado)} UN. Se usa la maestra.")
                        x["multiplo"], x["unidades"] = m, esperado
                    else:
                        x["multiplo"] = x["multiplo"] or (un // cajas if cajas and un else 1) or 1
                        x["unidades"] = un or cajas * x["multiplo"]

        def elegir_oc(o):
            t_oc.value = str(o.get("tranid") or o.get("numero_oc"))
            estado["oc_info"] = o
            pintar_sugerencias(estado.get("sugerencias") or [])
            revisar()

        def pintar_sugerencias(lista):
            estado["sugerencias"] = lista
            fila_oc.controls = []
            if not lista:
                return
            fila_oc.controls.append(_t("OC de NetSuite sugeridas:", 11.5, UI["texto_2"]))
            for o in lista[:4]:
                elegida = str(t_oc.value or "").strip() == str(o.get("tranid") or o.get("numero_oc"))
                fila_oc.controls.append(ft.Container(
                    padding=ft.Padding.symmetric(horizontal=10, vertical=5), border_radius=14, ink=True,
                    bgcolor=ft.Colors.with_opacity(0.22 if elegida else 0.08, UI["acento"]),
                    border=ft.Border.all(1, UI["acento"] if elegida else UI["borde"]),
                    tooltip=f"{o.get('proveedor') or ''} · {o.get('motivo') or ''}",
                    on_click=lambda e, x=o: elegir_oc(x),
                    content=_t(f"OC {o.get('tranid') or o.get('numero_oc')} · {_miles(o.get('unidades'))} UN"
                               + (" · abierta" if o.get("abierta") else ""), 11.5, peso=ft.FontWeight.W_600 if elegida else None)))

        def buscar_oc(texto_ref):
            """Si lo leído no es un número de OC de NetSuite, sugiere la OC por referencia, proveedor y unidades."""
            try:
                lista = list(supabase.rpc("wms_oc_sugerir", {"p_texto": texto_ref, "p_proveedor": t_prov.value or "",
                                                             "p_unidades": total_pl() or None}).execute().data or [])
            except Exception:
                lista = []
            pintar_sugerencias(lista)
            leido = str(t_oc.value or "").strip()
            exacta = next((o for o in lista if leido and leido in (str(o.get("tranid")), str(o.get("numero_oc")))), None)
            if exacta:
                estado["oc_info"] = exacta
            elif lista and float(lista[0].get("puntaje") or 0) >= 8:
                elegir_oc(lista[0])          # coincidencia clara: se propone sola (se puede cambiar)
            else:
                estado["oc_info"] = None

        def oc_cambiada(e=None):
            leido = str(t_oc.value or "").strip()
            estado["oc_info"] = next((o for o in estado.get("sugerencias") or []
                                      if leido in (str(o.get("tranid")), str(o.get("numero_oc")))), None)
            if estado["oc_info"] is None and leido:
                buscar_oc(leido)
            pintar_sugerencias(estado.get("sugerencias") or [])
            revisar()

        t_oc.on_blur = oc_cambiada
        t_oc.on_submit = oc_cambiada
        t_cont.on_change = revisar

        async def leer_pdf(ruta):
            if self.recepcion is None or not hasattr(self.recepcion, "ia_leer_documento"):
                lbl.value = "La lectura con IA no está disponible: use el Excel."
                self._update()
                return
            lbl.value = f"Leyendo {os.path.basename(ruta)} con IA (puede tardar un minuto)..."
            self._update()
            try:
                texto = await asyncio.to_thread(self.recepcion.ia_leer_documento, ruta, PROMPT_PL)
                d = self.recepcion.ia_json(texto)
                d = d[0] if isinstance(d, list) and d else (d if isinstance(d, dict) else {})
            except Exception as ex:
                lbl.value = f"No se pudo leer el PDF: {ex}"
                self._update()
                return
            grupos = [{"contenedor": contenedor_normal(g.get("contenedor")), "leido": str(g.get("contenedor") or ""),
                       "lineas": normalizar(g.get("lineas"))} for g in (d.get("contenedores") or [])]
            if not grupos and d.get("lineas"):
                grupos = [{"contenedor": contenedor_normal(d.get("contenedor_referencia")), "leido": "", "lineas": normalizar(d.get("lineas"))}]
            grupos = [g for g in grupos if g["lineas"]]
            if len(grupos) > 1 and len({g["contenedor"] for g in grupos}) == 1:      # mismo contenedor repetido: se juntan
                grupos = [{"contenedor": grupos[0]["contenedor"], "leido": grupos[0]["leido"],
                           "lineas": [x for g in grupos for x in g["lineas"]]}]
            estado["grupos"], estado["archivo"] = grupos, os.path.basename(ruta)
            ref_orden = str(d.get("orden") or "").strip()
            t_ref.value = t_ref.value or str(d.get("referencia_pl") or "").strip()
            t_prov.value = t_prov.value or str(d.get("proveedor") or "").strip()
            t_eta.value = t_eta.value or str(d.get("eta") or "").strip()
            if len(grupos) == 1:
                t_cont.value = grupos[0]["contenedor"] or t_cont.value
            con_maestra()
            t_oc.value = t_oc.value or (ref_orden if re.fullmatch(r"(OC|PO)?\s*\d{3,6}", ref_orden.upper()) else "")
            buscar_oc(" ".join(x for x in (ref_orden, t_ref.value, estado["archivo"]) if x))
            leidos_malos = [g["leido"] for g in grupos if g["leido"] and not g["contenedor"]]
            lbl.value = ("Revise los datos antes de guardar."
                         + (f" La IA leyó «{', '.join(leidos_malos)}» como contenedor, pero no lo es." if leidos_malos else "")
                         + (f" Referencia de orden en el PL: {ref_orden}." if ref_orden and ref_orden != t_oc.value else "")
                         if grupos else "La IA no encontró líneas en el PDF.")
            pintar()

        async def leer_excel(ruta):
            try:
                df = pd.read_csv(ruta, dtype=str) if ruta.lower().endswith(".csv") else pd.read_excel(ruta, dtype=str)
                df.columns = [str(c).strip().lower().replace(" ", "_") for c in df.columns]
                if "sku" not in df.columns:
                    raise ValueError("falta la columna 'sku' (y cajas / multiplo / unidades, lote, vencimiento, descripcion)")
                filas = [{k: (None if pd.isna(v) else v) for k, v in r.items()} for r in df.to_dict("records")]
                if "contenedor" in df.columns:
                    grupos = {}
                    for f in filas:
                        grupos.setdefault(contenedor_normal(f.get("contenedor")), []).append(f)
                    estado["grupos"] = [{"contenedor": k, "lineas": normalizar(v)} for k, v in grupos.items()]
                else:
                    estado["grupos"] = [{"contenedor": contenedor_normal(t_cont.value), "lineas": normalizar(filas)}]
                estado["archivo"] = os.path.basename(ruta)
                if len(estado["grupos"]) == 1 and estado["grupos"][0]["contenedor"]:
                    t_cont.value = estado["grupos"][0]["contenedor"]
                con_maestra()
                buscar_oc(" ".join(x for x in (t_oc.value, t_ref.value, estado["archivo"]) if x))
                lbl.value = "Revise los datos antes de guardar."
            except Exception as ex:
                lbl.value = f"No se pudo leer el Excel: {ex}"
            pintar()

        def guardar(e):
            oc = (t_oc.value or "").strip()
            if not oc:
                self._notificar("Indique la OC de NetSuite (o elija una de las sugeridas).", "#D97706")
                return
            grupos = estado["grupos"] or [{"contenedor": "", "lineas": []}]
            if len(grupos) == 1:
                escrito = (t_cont.value or "").strip().upper()
                grupos[0]["contenedor"] = contenedor_normal(escrito) or (re.sub(r"\s+", "", escrito) if forzar.value else "")
            if any(not g["contenedor"] for g in grupos):
                revisar()
                self._notificar("Falta un número de contenedor válido (4 letras + 7 números).", "#D97706")
                return
            eta = _fecha_iso(t_eta.value) if (t_eta.value or "").strip() else None
            ok = 0
            for g in grupos:
                try:
                    supabase.rpc("wms_pl_preaviso", {
                        "p_numero_oc": oc, "p_contenedor": g["contenedor"], "p_lineas": g["lineas"],
                        "p_referencia": (t_ref.value or "").strip() or None, "p_proveedor": (t_prov.value or "").strip() or None,
                        "p_eta": eta, "p_bodega": obtener_bodega_activa(self.page), "p_nota": None,
                        "p_archivo": estado["archivo"], "p_usuario": str(getattr(self.page, "usuario_actual", "") or "PC")}).execute()
                    ok += 1
                except Exception as ex:
                    msg = str(getattr(ex, "message", None) or ex)
                    if "wms_pl_preaviso" in msg or "PGRST202" in msg:
                        msg = "falta ejecutar 82_llegadas_contenedores.sql"
                    self._notificar(f"No se guardó el PL de {g['contenedor']}: {msg.replace('WMS: ', '')}", "#B91C1C")
            if ok:
                self._cerrar()
                self._notificar(f"PL de {ok} contenedor(es) cargado(s): quedan «Por agendar».", "#047857")
                self.refrescar()

        def elegir(exts, fn):
            self.page.run_task(self._elegir_archivo, exts, fn, lbl)

        self._dialogo("Cargar PL informado (antes de la agenda)", ft.Column([
            _t("Ricci informa el packing list antes de la liberación: cárguelo aquí y el contenedor queda «Por agendar». "
               "El WMS revisa el contenedor, recalcula las unidades con la maestra y sugiere la OC de NetSuite.", 12, UI["texto_2"]),
            ft.Row([ui_boton("PDF del PL (IA)", ft.Icons.AUTO_FIX_HIGH_ROUNDED, lambda e: elegir(["pdf"], leer_pdf), "secundario"),
                    ui_boton("Excel", ft.Icons.TABLE_VIEW_ROUNDED, lambda e: elegir(["xlsx", "xls", "csv"], leer_excel), "secundario")],
                   spacing=8),
            ft.Row([t_oc, t_cont, t_ref], spacing=8, wrap=True),
            fila_oc,
            ft.Row([t_prov, t_eta], spacing=8, wrap=True),
            lbl, avisos, forzar, resumen,
        ], spacing=10, tight=True, scroll=ft.ScrollMode.AUTO),
            [ui_boton("Cancelar", None, self._cerrar, "texto"), ui_boton("Guardar PL", ft.Icons.SAVE_ROUNDED, guardar)], 720, 560)

    async def _elegir_archivo(self, exts, al_tener_ruta, lbl=None):
        """Selector de archivo que funciona en escritorio y en la web (Render): bytes, ruta local o subida."""
        if self._picker is None:
            kw = {}
            sig = inspect.signature(ft.FilePicker.__init__).parameters
            if "on_upload" in sig:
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
        nombre = os.path.basename(getattr(f, "name", "documento"))
        os.makedirs(os.path.join("assets", "uploads"), exist_ok=True)
        destino = os.path.join("assets", "uploads", nombre)
        datos = getattr(f, "bytes", None)
        if datos:
            with open(destino, "wb") as fh:
                fh.write(bytes(datos))
            await al_tener_ruta(destino)
            return
        ruta = getattr(f, "path", None)
        if ruta and os.path.exists(ruta):
            await al_tener_ruta(ruta)
            return
        if lbl is not None:
            lbl.value = f"Subiendo {nombre}..."
            self._update()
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
            await self._al_archivo(ruta)
