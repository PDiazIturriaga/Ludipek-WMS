import os
import math
import inspect
import unicodedata
from datetime import datetime, timedelta, timezone
import pandas as pd
import flet as ft
from dependencias import *
from dependencias import _cliente_de


# =====================================================================
# AVANCE DE LA OT A CONCEPCIÓN (script 93) · Cargas de camión › 3. Avance OT Concepción
#   · Qué pallets LPN se están armando, cuánto falta (cajas y unidades) y en cuánto se termina al ritmo actual.
#   · Lo pickeado sale de las cajas registradas en el celular con su foto (wms_ot_cajas).
#   · "Sumar Excel": agrega a la OT (mientras está en picking) las cantidades de un Excel adicional.
# Pantalla aparte: no cambia la lógica de Cargas ni del picking.
# =====================================================================

PAUSA_MAX_MIN = 15            # pausas más largas entre cajas no cuentan como tiempo de picking
REFRESCO_SEG = 60
ARCHIVO_SQL = "93_ot_avance_sumar.sql"

try:
    from zoneinfo import ZoneInfo
    TZ_CL = ZoneInfo("America/Santiago")
except Exception:
    TZ_CL = timezone(timedelta(hours=-3))


def _ic(*nombres):
    """Icono que exista en la versión instalada de Flet (si no, uno genérico)."""
    for n in nombres + ("CHECK_ROUNDED", "CIRCLE"):
        v = getattr(ft.Icons, n, None)
        if v is not None:
            return v
    return None


def _n(valor) -> int:
    try:
        return int(float(valor or 0))
    except (TypeError, ValueError):
        return 0


def _miles(valor) -> str:
    return f"{_n(valor):,}".replace(",", ".")


def _dt(valor):
    if not valor:
        return None
    try:
        d = datetime.fromisoformat(str(valor).replace("Z", "+00:00"))
        return d if d.tzinfo else d.replace(tzinfo=timezone.utc)
    except Exception:
        return None


def _hora(valor) -> str:
    d = _dt(valor)
    return d.astimezone(TZ_CL).strftime("%d-%m %H:%M") if d else "—"


def _duracion(horas: float) -> str:
    if horas is None:
        return "—"
    minutos = int(round(horas * 60))
    if minutos < 60:
        return f"{minutos} min"
    return f"{minutos // 60} h {minutos % 60:02d} min"


def _texto_cajas(un: int, mult: int) -> str:
    un, mult = _n(un), max(_n(mult), 1)
    if mult <= 1:
        return f"{_miles(un)} UN"
    cj, sueltas = divmod(un, mult)
    if sueltas == 0:
        return f"{_miles(cj)} cj"
    return f"{_miles(cj)} cj + {_miles(sueltas)} UN" if cj else f"{_miles(sueltas)} UN"


def _error(ex) -> str:
    msg = getattr(ex, "message", None) or str(ex)
    if isinstance(msg, dict):
        msg = msg.get("message") or str(msg)
    msg = str(msg)
    if ("wms_ot_avance" in msg or "wms_ot_sumar_lineas" in msg) and ("PGRST202" in msg or "Could not find" in msg):
        return f"falta ejecutar {ARCHIVO_SQL} en Supabase"
    return msg.replace("WMS: ", "", 1)


def _norm(texto) -> str:
    t = unicodedata.normalize("NFKD", str(texto or "")).encode("ascii", "ignore").decode()
    return " ".join(t.lower().replace("_", " ").split())


def _celda(texto, color=None, peso=None, tam=11.5):
    return ft.DataCell(ft.Text(str(texto), size=tam, color=color or UI["texto"], weight=peso))


def _tabla(columnas):
    return ft.DataTable(
        heading_row_height=38, data_row_min_height=36, data_row_max_height=48,
        columns=[ft.DataColumn(ft.Text(t, size=11.5, weight=ft.FontWeight.W_600, color=UI["texto_2"]), numeric=num)
                 for t, num in columnas],
        rows=[],
    )


# ---------------------------------------------------------------------
# Lectura del Excel adicional
# ---------------------------------------------------------------------
CLAVES_SKU = {"sku", "articulo", "codigo", "item", "producto", "codigo articulo"}
CLAVES_UN = {"cantidad", "unidades", "un", "cant", "qty", "cantidad un", "unidades un"}
CLAVES_CJ = {"cajas", "cj", "cantidad cajas", "cajas cj", "n cajas"}


def sku_excel(texto) -> str:
    """SKU del Excel de abastecimiento: "USA603 FC" o "LKD650 FC (PO184)" → USA603 / LKD650 (primera palabra)."""
    t = str(texto or "").strip().upper()
    return t.split()[0] if t else t


def leer_excel_adicional(ruta: str, destino: str = "CCP"):
    """Devuelve (lineas, en_cajas, hoja). lineas: [{sku, cantidad, descripcion}] con SKU repetidos sumados.
    Formatos: el Excel de abastecimiento (columna "SCL a CCP (Un)", o "SCL a ZCO (Un)" si la OT es de Temuco)
    o cualquier hoja con columnas SKU/Artículo y Cantidad/Unidades (o Cajas)."""
    col_destino = "scl a zco" if destino == "ZCO" else "scl a ccp"
    if ruta.lower().endswith(".csv"):
        hojas = {"CSV": pd.read_csv(ruta, header=None, dtype=str)}
    else:
        hojas = pd.read_excel(ruta, sheet_name=None, header=None, dtype=str)
    orden = sorted(hojas.keys(), key=lambda h: 0 if _norm(h) == "traslado" else 1)
    for hoja in orden:
        df = hojas[hoja]
        for fila_enc in range(min(len(df), 15)):
            enc = [_norm(x) for x in df.iloc[fila_enc].tolist()]
            col_sku = next((i for i, c in enumerate(enc) if c in CLAVES_SKU), None)
            if col_sku is None:
                continue
            col_un = next((i for i, c in enumerate(enc) if c == col_destino + " (un)"), None)
            if col_un is None and any(c.startswith("scl a ") for c in enc):
                continue  # columnas en pallets (hoja "Total pallets") o de otro destino: no sirven
            if col_un is None:
                col_un = next((i for i, c in enumerate(enc) if c in CLAVES_UN), None)
            col_cj = next((i for i, c in enumerate(enc) if c in CLAVES_CJ), None) if col_un is None else None
            col_desc = next((i for i, c in enumerate(enc) if c.startswith("descrip")), None)
            if col_un is None and col_cj is None:
                continue
            col_cant = col_un if col_un is not None else col_cj
            por_sku = {}
            for _, fila in df.iloc[fila_enc + 1:].iterrows():
                sku = str(fila.iloc[col_sku] if not pd.isna(fila.iloc[col_sku]) else "").strip().upper()
                if not sku or sku == "NAN" or "TOTAL" in sku:
                    continue
                sku = sku_excel(sku)
                try:
                    cant = float(str(fila.iloc[col_cant]).replace(",", ".")) if not pd.isna(fila.iloc[col_cant]) else 0
                except (TypeError, ValueError):
                    cant = 0
                if cant <= 0:
                    continue
                desc = ""
                if col_desc is not None and not pd.isna(fila.iloc[col_desc]):
                    desc = str(fila.iloc[col_desc]).strip().upper()
                x = por_sku.setdefault(sku, {"sku": sku, "cantidad": 0, "descripcion": desc})
                x["cantidad"] += int(round(cant))
            if por_sku:
                return list(por_sku.values()), col_un is None, str(hoja)
    raise ValueError("no encontré columnas de SKU (o Artículo) y Cantidad, Unidades, \"SCL a CCP (Un)\", \"SCL a ZCO (Un)\" o Cajas con valores mayores que cero")


class AvanceOtPanel:
    def __init__(self, page: ft.Page):
        self.page = page
        self.activo = False
        self.lista = []
        self.orden_id = None
        self.data = None
        self.solo_pendientes = True
        self._bucle = False
        self._picker = None
        self._al_archivo = None
        self._nombre_subida = None

        self.dd_ot = ft.Dropdown(
            label="OT", dense=True, width=330, options=[],
            bgcolor=UI["input"], border_color=UI["borde"], focused_border_color=UI["acento"],
            text_style=ft.TextStyle(size=12, color=UI["texto"]), border_radius=6,
        )
        if "on_select" in inspect.signature(ft.Dropdown.__init__).parameters:
            self.dd_ot.on_select = self._al_elegir_ot
        else:
            self.dd_ot.on_change = self._al_elegir_ot
        self.sw_auto = ft.Switch(label=f"Actualizar cada {REFRESCO_SEG} s", value=True, active_color=UI["acento"])
        self.sw_auto.on_change = lambda e: self._iniciar_bucle()
        self.lbl_hora = ft.Text("", size=11, color=UI["texto_3"])
        self.btn_sumar = ui_boton("Sumar Excel a esta OT", _ic("PLAYLIST_ADD_ROUNDED"), self._sumar_excel, "secundario",
                                  tooltip="Agrega las cantidades de un Excel adicional (solo mientras la OT está en picking)")
        # Documentos de la OT: Excel para hacer la guía de traslado y hoja de contenido para pegar en cada pallet
        self.btn_excel_guia = ui_boton("Excel para guía", _ic("TABLE_VIEW_ROUNDED", "DOWNLOAD_ROUNDED"),
                                       lambda e: self._excel_guia(), "secundario",
                                       tooltip="Resumen, consolidado por SKU (lote, vencimiento, cajas, unidades, peso) y detalle por pallet")
        self.btn_lote = ui_boton("Cambiar lote / fecha", _ic("EDIT_CALENDAR_ROUNDED", "EDIT_OUTLINED"),
                                 lambda e: self._dialogo_lote(), "secundario",
                                 tooltip="Corrige el lote o el vencimiento de cajas pickeadas (y el stock de Santiago)")
        self.btn_pdf_pallets = ui_boton("PDF de pallets", _ic("PICTURE_AS_PDF_ROUNDED"), lambda e: self._pdf_pallets(),
                                        "secundario",
                                        tooltip="Una hoja por pallet para pegar: LPN con código de barras, SKU, lote, vencimiento y cantidades")

        # Indicadores
        self.k_avance, self.k_avance_det = ft.Text("—"), ft.Text("", size=11, color=UI["texto_3"])
        self.k_falta, self.k_falta_det = ft.Text("—"), ft.Text("", size=11, color=UI["texto_3"])
        self.k_ritmo, self.k_ritmo_det = ft.Text("—"), ft.Text("", size=11, color=UI["texto_3"])
        self.k_eta, self.k_eta_det = ft.Text("—"), ft.Text("", size=11, color=UI["texto_3"])
        fila_kpis = ft.ResponsiveRow([
            ui_kpi(self.k_avance, "Avance (unidades)", _ic("DONUT_LARGE_ROUNDED"), UI["exito"], self.k_avance_det),
            ui_kpi(self.k_falta, "Falta por pickear", _ic("INVENTORY_2_OUTLINED"), UI["alerta"], self.k_falta_det),
            ui_kpi(self.k_ritmo, "Ritmo actual", _ic("SPEED_ROUNDED"), UI["acento"], self.k_ritmo_det),
            ui_kpi(self.k_eta, "Tiempo estimado para terminar", _ic("SCHEDULE_ROUNDED"), UI["primario"], self.k_eta_det),
        ], spacing=12, run_spacing=12)

        self.barra = ft.ProgressBar(value=0, color=UI["exito"], bgcolor=UI["card_alt"], height=10)
        self.lbl_barra = ft.Text("", size=12, color=UI["texto_2"])
        self.lbl_calculo = ft.Text("", size=11, color=UI["texto_3"])

        self.tabla_pallets = _tabla([("#", True), ("LPN", False), ("Estado", False), ("Cajas", True), ("Unidades", True),
                                     ("SKU", True), ("Operadores", False), ("Inicio", False), ("Última caja / cierre", False),
                                     ("Duración", False), ("Revisión packing", False)])
        # Revisión de packing (script 101): pallets contados a ciegas en el celular antes de enviar
        self.revisiones = []
        self.lbl_revision = ft.Text("", size=12.5, color=UI["texto_2"])
        self.col_revision = ft.Column(spacing=10, tight=True)
        self.tabla_oper = _tabla([("Operador", False), ("Cajas", True), ("Unidades", True), ("Cajas última hora", True),
                                  ("Última caja", False)])
        self.fila_horas = ft.Row(spacing=6, vertical_alignment=ft.CrossAxisAlignment.END, scroll=ft.ScrollMode.AUTO)
        self.tabla_lineas = _tabla([("SKU", False), ("Descripción", False), ("Caja", True), ("Pedido", True),
                                    ("Pickeado", True), ("Falta", False), ("Avance", False), ("Última caja", False)])
        self.sw_pend = ft.Switch(label="Solo pendientes", value=True, active_color=UI["acento"])
        self.sw_pend.on_change = lambda e: (setattr(self, "solo_pendientes", bool(self.sw_pend.value)),
                                            self._pintar_lineas(), self._update())
        self.lbl_lineas = ft.Text("", size=11, color=UI["texto_3"])

        # Fotos de la fecha (por pallet)
        self.dd_pallet = ft.Dropdown(
            label="Pallet LPN", dense=True, width=330, options=[],
            bgcolor=UI["input"], border_color=UI["borde"], focused_border_color=UI["acento"],
            text_style=ft.TextStyle(size=12, color=UI["texto"]), border_radius=6,
        )
        if "on_select" in inspect.signature(ft.Dropdown.__init__).parameters:
            self.dd_pallet.on_select = lambda e: self._cargar_fotos()
        else:
            self.dd_pallet.on_change = lambda e: self._cargar_fotos()
        self.lbl_fotos = ft.Text("", size=12, color=UI["texto_2"])
        self.grid_fotos = ft.Row(wrap=True, spacing=10, run_spacing=10)
        self.cajas_detalle = None          # wms_ot_cajas_detalle de la OT elegida (se lee al abrir Fotos)

        # Cada sub-módulo muestra una sola cosa; la fila de arriba (OT, actualizar, sumar Excel) es común
        self.secciones = {
            "resumen": ft.Column([
                fila_kpis,
                ui_tarjeta(ft.Column([self.barra, self.lbl_barra, self.lbl_calculo], spacing=6, tight=True),
                           titulo="Avance de la OT", icono=_ic("MOVE_UP_ROUNDED")),
            ], spacing=14, tight=True),
            "pallets": ui_tarjeta(ui_tabla(self.tabla_pallets, 520), titulo="Pallets LPN",
                                  subtitulo="ARMANDO es el pallet que se está armando ahora · clic en un pallet para imprimir su hoja de contenido",
                                  icono=_ic("VIEW_IN_AR_OUTLINED")),
            "fotos": ui_tarjeta(ft.Column([
                ft.Row([self.dd_pallet, ui_boton("Ver fotos", _ic("PHOTO_LIBRARY_OUTLINED"), lambda e: self._cargar_fotos(),
                                                 "secundario")],
                       spacing=10, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
                self.lbl_fotos,
                self.grid_fotos,
            ], spacing=12, tight=True), titulo="Fotos de la fecha",
                subtitulo="Una foto por registro (cajas con el mismo lote y fecha). Clic para verla en grande.",
                icono=_ic("PHOTO_LIBRARY_OUTLINED")),
            "operadores": ft.Column([
                ui_tarjeta(ui_tabla(self.tabla_oper, 260), titulo="Operadores", icono=_ic("PEOPLE_ALT_OUTLINED")),
                ui_tarjeta(ft.Container(height=220, content=self.fila_horas, alignment=ft.Alignment.BOTTOM_LEFT),
                           titulo="Cajas por hora (últimas 24 h)", icono=_ic("BAR_CHART_ROUNDED")),
            ], spacing=14, tight=True),
            "skus": ui_tarjeta(ui_tabla(self.tabla_lineas, 520), titulo="SKU de la OT", icono=_ic("LIST_ALT_ROUNDED"),
                               acciones=[self.lbl_lineas, self.sw_pend]),
            "revision": ui_tarjeta(ft.Column([self.lbl_revision, self.col_revision], spacing=12, tight=True),
                                   titulo="Revisión de packing",
                                   subtitulo="Pallets contados a ciegas en el celular (módulo «Revisión de pallets OT») antes de "
                                             "enviar. Una diferencia de lote o fecha se corrige con «Corregir» (o «Cambiar lote / fecha» "
                                             "arriba) y después se marca resuelta.",
                                   icono=_ic("PLAYLIST_ADD_CHECK_ROUNDED", "FACT_CHECK_OUTLINED")),
        }
        self.seccion = "resumen"
        self.cuerpo = ft.Container(content=self.secciones["resumen"])
        self.vista = ft.Column([
            ft.Row([self.dd_ot, ui_boton("Actualizar", _ic("REFRESH_ROUNDED"), lambda e: self.refrescar(), "secundario"),
                    self.btn_sumar, self.btn_lote, self.btn_excel_guia, self.btn_pdf_pallets, self.sw_auto, self.lbl_hora],
                   spacing=10, wrap=True, run_spacing=8, vertical_alignment=ft.CrossAxisAlignment.CENTER),
            self.cuerpo,
        ], spacing=14, tight=True)

    def mostrar(self, seccion: str):
        """Cambia de sub-módulo: resumen, pallets, fotos, operadores, skus o revision."""
        self.seccion = seccion if seccion in self.secciones else "resumen"
        self.cuerpo.content = self.secciones[self.seccion]

    # ==================================================================
    # Utilidades
    # ==================================================================
    def _rpc(self, nombre, params):
        return _cliente_de(self.page).rpc(nombre, params).execute().data

    def _notificar(self, texto, color="#1E3A8A"):
        notificar_global(self.page, texto, color)

    def _usuario(self) -> str:
        return str(getattr(self.page, "usuario_actual", None) or "PC")

    def _update(self):
        try:
            self.page.update()
        except Exception:
            pass

    def _visible(self) -> bool:
        if not self.activo:
            return False
        try:
            return self.vista.page is not None
        except Exception:
            return False

    # ==================================================================
    # Datos
    # ==================================================================
    def refrescar(self, e=None):
        try:
            self.lista = list(self._rpc("wms_ot_avance_lista", {"p_bodega": obtener_bodega_activa(self.page)}) or [])
        except Exception as ex:
            self.lista = []
            self._notificar(f"No se pudo leer las OT: {_error(ex)}", "#B91C1C")
        ids = [x.get("id") for x in self.lista]
        if self.orden_id not in ids:
            en_picking = [x for x in self.lista if x.get("en_picking")]
            self.orden_id = (en_picking or self.lista or [{}])[0].get("id")
        self.dd_ot.options = [ft.DropdownOption(
            key=str(x.get("id")),
            text=f"{x.get('numero_ov')} · {x.get('estado_ns') or ''} · {_miles(x.get('pickeado'))}/{_miles(x.get('pedido'))} UN")
            for x in self.lista]
        self.dd_ot.value = str(self.orden_id) if self.orden_id else None
        self.cajas_detalle = None
        self._cargar_ot()
        if self.seccion == "fotos":
            self._cargar_fotos()
            self._update()
        self._iniciar_bucle()

    def _al_elegir_ot(self, e=None):
        try:
            self.orden_id = int(self.dd_ot.value)
        except (TypeError, ValueError):
            return
        self.cajas_detalle = None
        self.dd_pallet.value = None
        self._cargar_ot()
        if self.seccion == "fotos":
            self._cargar_fotos()
            self._update()

    def _cargar_ot(self):
        self.data = None
        self.revisiones = []
        if self.orden_id:
            try:
                self.data = self._rpc("wms_ot_avance", {"p_orden_id": int(self.orden_id)}) or None
            except Exception as ex:
                self._notificar(f"No se pudo leer el avance de la OT: {_error(ex)}", "#B91C1C")
            try:
                self.revisiones = list(self._rpc("wms_ot_revisiones_lista", {"p_orden_id": int(self.orden_id)}) or [])
            except Exception:
                self.revisiones = []          # falta 101_ot_revision_packing.sql: el resto sigue igual
        self._pintar()
        self._update()

    def _iniciar_bucle(self):
        if self._bucle or not self.sw_auto.value:
            return
        self._bucle = True

        async def bucle():
            import asyncio
            try:
                while self.sw_auto.value and self.activo:
                    await asyncio.sleep(REFRESCO_SEG)
                    if self.sw_auto.value and self._visible():
                        try:
                            self._cargar_ot()
                        except Exception:
                            pass
            finally:
                self._bucle = False

        try:
            self.page.run_task(bucle)
        except Exception:
            self._bucle = False

    # ==================================================================
    # Cálculos
    # ==================================================================
    def _calculos(self) -> dict:
        d = self.data or {}
        lineas = d.get("lineas") or []
        r = d.get("ritmo") or {}
        pedido = sum(_n(l.get("pedido")) for l in lineas)
        pick = sum(min(_n(l.get("pickeado")), _n(l.get("pedido"))) for l in lineas)
        falta_un = falta_cj = falta_sueltas = falta_registros = 0
        for l in lineas:
            f = max(_n(l.get("pedido")) - _n(l.get("pickeado")), 0)
            m = max(_n(l.get("mult")), 1)
            falta_un += f
            if f <= 0:
                continue
            if m > 1:
                falta_cj += f // m
                falta_sueltas += f % m
                falta_registros += math.ceil(f / m)
            else:
                falta_sueltas += f
                falta_registros += 1
        horas_activas = _n(r.get("segundos_activos")) / 3600.0
        cajas_tot = _n(r.get("cajas"))
        ritmo_prom = cajas_tot / horas_activas if horas_activas >= 5 / 60 and cajas_tot >= 3 else None
        un_prom = _n(r.get("unidades")) / horas_activas if ritmo_prom else None
        # Ritmo actual: cajas de la última hora sobre el tiempo trabajado en esa hora (sin pausas largas)
        cajas_hora = _n(r.get("cajas_ultima_hora"))
        seg_hora = float(r.get("segundos_activos_ultima_hora") or 0)
        ritmo_act = cajas_hora / (seg_hora / 3600.0) if cajas_hora >= 3 and seg_hora >= 600 else None
        un_act = _n(r.get("unidades_ultima_hora")) / (seg_hora / 3600.0) if ritmo_act else None
        ritmo = ritmo_act or ritmo_prom
        oper = max(_n(r.get("operadores_ultima_hora")), 1)
        eta = falta_registros / ritmo if ritmo and falta_registros else (0.0 if not falta_registros else None)
        eta_prom = falta_registros / ritmo_prom if ritmo_prom and falta_registros else None
        eta_mas_uno = falta_registros / (ritmo / oper * (oper + 1)) if ritmo and falta_registros else None
        ahora = _dt(r.get("ahora")) or datetime.now(timezone.utc)
        return dict(pedido=pedido, pick=pick, falta_un=falta_un, falta_cj=falta_cj, falta_sueltas=falta_sueltas,
                    falta_registros=falta_registros, ritmo=ritmo, ritmo_act=ritmo_act, ritmo_prom=ritmo_prom,
                    un_prom=un_prom, un_hora=un_act or 0, oper=_n(r.get("operadores_ultima_hora")),
                    eta=eta, eta_prom=eta_prom, eta_mas_uno=eta_mas_uno, ahora=ahora, horas_activas=horas_activas,
                    cajas_tot=cajas_tot)

    # ==================================================================
    # Pintar
    # ==================================================================
    def _pintar(self):
        self.lbl_hora.value = f"Actualizado {datetime.now(TZ_CL).strftime('%H:%M:%S')}"
        d = self.data
        if not d:
            for k in (self.k_avance, self.k_falta, self.k_ritmo, self.k_eta):
                k.value = "—"
            for k in (self.k_avance_det, self.k_falta_det, self.k_ritmo_det, self.k_eta_det):
                k.value = ""
            self.barra.value = 0
            self.lbl_barra.value = "No hay OT de traslado para mostrar." if not self.lista else ""
            self.lbl_calculo.value = ""
            self.tabla_pallets.rows, self.tabla_oper.rows, self.tabla_lineas.rows = [], [], []
            self.fila_horas.controls = []
            self.btn_sumar.disabled = True
            return
        ot = d.get("ot") or {}
        c = self._calculos()
        self.btn_sumar.disabled = not ot.get("en_picking")

        pct = c["pick"] / c["pedido"] if c["pedido"] else 0
        self.k_avance.value = f"{pct * 100:.1f}%"
        self.k_avance_det.value = f"{_miles(c['pick'])} de {_miles(c['pedido'])} UN"
        self.k_falta.value = f"{_miles(c['falta_cj'])} cajas"
        self.k_falta_det.value = (f"+ {_miles(c['falta_sueltas'])} UN sueltas · {_miles(c['falta_un'])} UN en total"
                                  if c["falta_un"] else "Todo pickeado")
        if c["ritmo"]:
            self.k_ritmo.value = f"{c['ritmo']:.0f} cajas/h"
            self.k_ritmo_det.value = (f"última hora · {_miles(c['un_hora'])} UN/h · {c['oper']} operador(es)"
                                      if c["ritmo_act"] else
                                      f"promedio · {_miles(c['un_prom'] or 0)} UN/h (sin cajas en la última hora)")
        else:
            self.k_ritmo.value = "—"
            self.k_ritmo_det.value = "Aún no hay suficientes cajas registradas"
        if c["falta_registros"] == 0 and c["pedido"]:
            self.k_eta.value = "Terminado"
            self.k_eta_det.value = "Falta cerrar el picking en el celular" if ot.get("en_picking") else str(ot.get("estado") or "")
        elif c["eta"] is not None:
            fin = (c["ahora"] + timedelta(hours=c["eta"])).astimezone(TZ_CL)
            hoy = c["ahora"].astimezone(TZ_CL).date()
            dia = "hoy" if fin.date() == hoy else ("mañana" if fin.date() == hoy + timedelta(days=1) else fin.strftime("%d-%m"))
            self.k_eta.value = _duracion(c["eta"])
            self.k_eta_det.value = f"terminaría {dia} {fin.strftime('%H:%M')} sin parar"
        else:
            self.k_eta.value = "—"
            self.k_eta_det.value = "Sin ritmo para calcular"

        self.barra.value = min(pct, 1.0)
        self.lbl_barra.value = (f"{ot.get('numero')} · {ot.get('estado') or ''} · {_miles(c['pick'])} / {_miles(c['pedido'])} UN "
                                f"· {_miles(c['cajas_tot'])} cajas registradas · "
                                f"{sum(1 for p in (d.get('pallets') or []) if p.get('estado') != 'ABIERTO')} pallets cerrados")
        partes = [f"Cálculo: faltan {_miles(c['falta_registros'])} cajas por tomar (una por caja; las unidades sueltas de un SKU cuentan como una)."]
        if c["ritmo_prom"]:
            partes.append(f"Ritmo promedio de la OT: {c['ritmo_prom']:.0f} cajas/h en {_duracion(c['horas_activas'])} de picking "
                          f"(pausas de más de {PAUSA_MAX_MIN} min no cuentan)"
                          + (f" → {_duracion(c['eta_prom'])}." if c["eta_prom"] else "."))
        if c["eta_mas_uno"] and c["oper"]:
            partes.append(f"Con {c['oper'] + 1} operadores en vez de {c['oper']}: ≈ {_duracion(c['eta_mas_uno'])}.")
        self.lbl_calculo.value = " ".join(partes)

        self._pintar_pallets()
        self._opciones_pallet()
        self._pintar_oper()
        self._pintar_horas()
        self._pintar_lineas()

    def _pintar_pallets(self):
        pallets = (self.data or {}).get("pallets") or []
        filas = []
        for i, p in enumerate(pallets, start=1):
            abierto = p.get("estado") == "ABIERTO"
            ini, fin = _dt(p.get("primera") or p.get("creado_en")), _dt(p.get("cerrado_en") or p.get("ultima"))
            dur = _duracion((fin - ini).total_seconds() / 3600) if ini and fin and fin >= ini else "—"
            color_est = UI["alerta"] if abierto else UI["exito"]
            filas.append(ft.DataRow(on_select_change=lambda e, l=p.get("lpn"): self._pdf_pallets([l]), cells=[
                _celda(i, UI["texto_2"]),
                _celda(p.get("lpn"), UI["acento"], ft.FontWeight.W_700),
                ft.DataCell(ft.Container(
                    padding=ft.Padding.symmetric(horizontal=8, vertical=2), border_radius=10,
                    bgcolor=ft.Colors.with_opacity(0.15, color_est),
                    content=ft.Text("ARMANDO" if abierto else str(p.get("estado") or ""), size=10.5,
                                    color=color_est, weight=ft.FontWeight.W_700))),
                _celda(_miles(p.get("cajas"))),
                _celda(_miles(p.get("unidades"))),
                _celda(_miles(p.get("skus"))),
                _celda(p.get("operadores") or p.get("usuario") or "—", UI["texto_2"]),
                _celda(_hora(p.get("primera") or p.get("creado_en")), UI["texto_2"]),
                _celda(_hora(p.get("ultima")) if abierto else _hora(p.get("cerrado_en")), UI["texto_2"]),
                _celda(dur, UI["texto_2"]),
                ft.DataCell(self._chip_revision(self._ultima_revision().get(str(p.get("lpn") or "").upper()))),
            ]))
        self.tabla_pallets.rows = filas
        self._pintar_revision()

    # ------------------------------------------------------------------ revisión de packing
    def _ultima_revision(self) -> dict:
        ultima = {}
        for r in sorted(self.revisiones or [], key=lambda x: x.get("id") or 0):
            ultima[str(r.get("lpn") or "").upper()] = r
        return ultima

    @staticmethod
    def _chip(texto, color):
        return ft.Container(
            padding=ft.Padding.symmetric(horizontal=8, vertical=2), border_radius=10,
            bgcolor=ft.Colors.with_opacity(0.15, color), border=ft.Border.all(1, ft.Colors.with_opacity(0.5, color)),
            content=ft.Text(texto, size=10.5, color=color, weight=ft.FontWeight.W_700))

    def _chip_revision(self, r):
        if r is None:
            return self._chip("Sin revisar", UI["texto_3"])
        if r.get("resultado") == "CONFORME":
            return self._chip("Conforme", UI["exito"])
        return self._chip("Corregida", "#38BDF8") if r.get("resuelta_en") else self._chip("Con diferencias", UI["alerta"])

    def _pintar_revision(self):
        pallets = [p for p in ((self.data or {}).get("pallets") or []) if p.get("estado") != "ABIERTO"]
        ultima = self._ultima_revision()
        revisados = [p for p in pallets if str(p.get("lpn") or "").upper() in ultima]
        pend = sum(1 for r in ultima.values() if r.get("resultado") == "CON_DIFERENCIAS" and not r.get("resuelta_en"))
        self.lbl_revision.value = (f"{len(revisados)} de {len(pallets)} pallets cerrados revisados"
                                   + (f" · {pend} con diferencias por corregir" if pend else "")
                                   if pallets else "Esta OT todavía no tiene pallets cerrados.")
        self.lbl_revision.color = UI["alerta"] if pend else UI["texto_2"]
        nombres = {"OK": ("Coincide", UI["exito"]), "FALTAN": ("Faltan", UI["alerta"]), "SOBRAN": ("Sobran", UI["alerta"]),
                   "LOTE_FECHA_DISTINTA": ("Lote o fecha distinta", UI["alerta"]),
                   "NO_ENCONTRADO": ("No se encontró en el pallet", "#d03b3b"), "NO_ESTABA": ("No debía estar", "#d03b3b")}
        bloques = []
        for r in sorted(self.revisiones or [], key=lambda x: -(x.get("id") or 0)):
            ok = r.get("resultado") == "CONFORME"
            color = UI["exito"] if ok else ("#38BDF8" if r.get("resuelta_en") else UI["alerta"])
            lineas = []
            for l in r.get("lineas") or []:
                nombre, col = nombres.get(l.get("estado"), (l.get("estado"), UI["texto_2"]))
                if l.get("estado") in ("FALTAN", "SOBRAN"):
                    nombre += f" {abs(_n(l.get('unidades_contadas')) - _n(l.get('unidades_sistema')))} UN"
                sis = (f"sistema {_miles(l.get('unidades_sistema'))} UN · {l.get('lote_sistema') or 'S/L'} · "
                       f"{l.get('venc_sistema') or 'S/F'}" if l.get("lote_sistema") or l.get("venc_sistema") else "")
                cnt = (f"contado {_miles(l.get('unidades_contadas'))} UN · {l.get('lote_contado') or 'S/L'} · "
                       f"{l.get('venc_contado') or 'S/F'}" if l.get("lote_contado") or l.get("venc_contado") else "")
                corregir = []
                if (l.get("estado") == "LOTE_FECHA_DISTINTA" and (l.get("lote_sistema") or l.get("venc_sistema"))
                        and not ok and not r.get("resuelta_en")):
                    contada = next((x for x in r.get("lineas") or [] if x.get("sku") == l.get("sku")
                                    and x.get("estado") == "LOTE_FECHA_DISTINTA" and (x.get("lote_contado") or x.get("venc_contado"))), {})
                    corregir = [ft.TextButton("Corregir", icon=_ic("EDIT_CALENDAR_ROUNDED", "EDIT_OUTLINED"),
                                              on_click=lambda e, rr=r, ll=l, cc=contada: self._dialogo_lote(
                                                  lpn=rr.get("lpn"), sku=ll.get("sku"), lote=ll.get("lote_sistema"),
                                                  venc=ll.get("venc_sistema"), nuevo_lote=cc.get("lote_contado"),
                                                  nuevo_venc=cc.get("venc_contado"),
                                                  motivo=f"Revisión de packing de {rr.get('lpn')}: la caja dice "
                                                         f"{cc.get('lote_contado') or 'S/L'} · {cc.get('venc_contado') or 'S/F'}"))]
                lineas.append(ft.Row([ft.Text(str(l.get("sku") or ""), size=12, weight=ft.FontWeight.W_700, color=UI["texto"], width=80),
                                      self._chip(nombre, col),
                                      ft.Text("  ·  ".join(x for x in (sis, cnt) if x), size=11.5, color=UI["texto_2"], expand=True),
                                      *corregir],
                                     spacing=8, vertical_alignment=ft.CrossAxisAlignment.CENTER))
            acciones = ([ui_boton("Marcar resuelta", _ic("TASK_ALT_ROUNDED", "CHECK_CIRCLE_OUTLINE"),
                                  lambda e, x=r: self._resolver_revision(x), "secundario")]
                        if not ok and not r.get("resuelta_en") else [])
            bloques.append(ft.Container(
                padding=10, border_radius=8, bgcolor=UI["card_alt"], border=ft.Border(left=ft.BorderSide(3, color)),
                content=ft.Column([
                    ft.Row([ft.Text(f"{r.get('lpn')} · {formatear_fecha_hora_chile(r.get('creado_en'))} · {r.get('usuario') or ''}"
                                    + (" · sorteado" if r.get("sorteado") else ""), size=12.5, weight=ft.FontWeight.W_700,
                                    color=UI["texto"], expand=True),
                            self._chip("Conforme" if ok else ("Corregida" if r.get("resuelta_en") else "Con diferencias"), color),
                            *acciones], spacing=8, vertical_alignment=ft.CrossAxisAlignment.CENTER),
                    *([ft.Text(f"Obs.: {r.get('observacion')}", size=11.5, color=UI["texto_2"])] if r.get("observacion") else []),
                    *([ft.Text(f"Resuelta {formatear_fecha_hora_chile(r.get('resuelta_en'))} · {r.get('resuelta_por') or ''}: "
                               f"{r.get('nota_resolucion') or ''}", size=11.5, color="#38BDF8")] if r.get("resuelta_en") else []),
                    *lineas,
                ], spacing=4, tight=True)))
        self.col_revision.controls = bloques or [ft.Text(
            "Ningún pallet de esta OT se ha revisado. Se hace en el celular: módulo «Revisión de pallets OT».",
            size=12.5, color=UI["texto_3"])]

    # ------------------------------------------------------------------ cambiar lote / fecha (antes solo en Cargas de camión)
    def _asegurar_cajas(self) -> list:
        if self.cajas_detalle is None and self.orden_id:
            try:
                self.cajas_detalle = list(self._rpc("wms_ot_cajas_detalle", {"p_orden_id": int(self.orden_id)}) or [])
            except Exception as ex:
                self.cajas_detalle = []
                self._notificar(f"No se pudieron leer las cajas de la OT: {_error(ex)}", "#B91C1C")
        return self.cajas_detalle or []

    def _dialogo_lote(self, lpn=None, sku=None, lote=None, venc=None, nuevo_lote=None, nuevo_venc=None, motivo=""):
        """Elegir pallet y producto (SKU · lote · vencimiento) y corregir el lote o la fecha de sus cajas.
        Usa wms_ot_ajustar_lote (script 40): corrige el stock de Santiago y regenera el packing list."""
        cajas = self._asegurar_cajas()
        if not cajas:
            self._notificar("Esta OT no tiene cajas pickeadas.", "#D97706")
            return

        def campo(label, ancho, valor="", **kw):
            return ft.TextField(label=label, value=valor or "", dense=True, width=ancho, bgcolor=UI["input"], color=UI["texto"],
                                border_color=UI["borde"], focused_border_color=UI["acento"], text_style=ft.TextStyle(size=12), **kw)

        def clave(c):
            return f"{c.get('sku')}|{c.get('lote') or 'S/L'}|{c.get('fecha_vencimiento_cl') or 'S/F'}"

        lpns = sorted({str(c.get("lpn") or "") for c in cajas})
        estilo_dd = dict(dense=True, bgcolor=UI["input"], border_color=UI["borde"], focused_border_color=UI["acento"],
                         color=UI["texto"], text_style=ft.TextStyle(size=12, color=UI["texto"]),
                         label_style=ft.TextStyle(color=UI["texto_2"]))
        dd_lpn = ft.Dropdown(label="Pallet (LPN)", width=220, value=lpn if lpn in lpns else (lpns[0] if lpns else None),
                             options=[ft.DropdownOption(key=x, text=x) for x in lpns], **estilo_dd)
        dd_prod = ft.Dropdown(label="Producto · lote · vencimiento", width=440, **estilo_dd)
        lbl_info = ft.Text("", size=12, color=UI["texto"])
        txt_cant = campo("Cajas a cambiar", 140, keyboard_type=ft.KeyboardType.NUMBER)
        txt_lote = campo("Lote correcto", 200, nuevo_lote)
        txt_venc = campo("Vencimiento (DD-MM-AAAA)", 220, str(nuevo_venc or "").replace("/", "-"))
        txt_motivo = campo("Motivo", 460, motivo, multiline=True)
        sw_stock = ft.Switch(label="Corregir también el stock de Santiago (devuelve el lote anterior y descuenta el nuevo)",
                             value=True, active_color=UI["exito"], label_text_style=ft.TextStyle(size=12, color=UI["texto"]))
        grupos = {}

        def pintar_productos(e=None, inicial=False):
            grupos.clear()
            for c in cajas:
                if str(c.get("lpn") or "") == dd_lpn.value:
                    grupos.setdefault(clave(c), []).append(c)
            dd_prod.options = [ft.DropdownOption(
                key=k, text=f"{k.split('|')[0]} · lote {k.split('|')[1]} · vence {k.split('|')[2]} · "
                            f"{len(v)} cj · {_miles(sum(_n(x.get('unidades')) for x in v))} UN")
                for k, v in sorted(grupos.items())]
            pedido = f"{sku}|{lote or 'S/L'}|{str(venc or 'S/F').replace('/', '-')}" if inicial and sku else None
            dd_prod.value = pedido if pedido in grupos else (next(iter(sorted(grupos)), None))
            elegir_producto()

        def elegir_producto(e=None):
            g = grupos.get(dd_prod.value) or []
            lbl_info.value = (f"{g[0].get('descripcion') or ''} · {len(g)} caja(s) · {_miles(sum(_n(x.get('unidades')) for x in g))} UN"
                              if g else "Elija el producto.")
            txt_cant.value = str(len(g)) if g else ""
            if g and not (txt_lote.value or "").strip() and not nuevo_lote:
                txt_lote.value = str(g[0].get("lote") or "")
            if g and not (txt_venc.value or "").strip() and not nuevo_venc:
                txt_venc.value = str(g[0].get("fecha_vencimiento_cl") or "")
            self._update()

        evento = "on_select" if "on_select" in inspect.signature(ft.Dropdown.__init__).parameters else "on_change"
        setattr(dd_lpn, evento, pintar_productos)
        setattr(dd_prod, evento, elegir_producto)
        pintar_productos(inicial=True)

        def confirmar(e=None):
            g = sorted(grupos.get(dd_prod.value) or [], key=lambda x: x.get("id") or 0)
            try:
                n = int(str(txt_cant.value or "0").strip())
            except ValueError:
                n = 0
            if not g or n <= 0 or n > len(g):
                self._notificar(f"Cajas a cambiar: entre 1 y {len(g)}.", "#D97706")
                return
            if len((txt_motivo.value or "").strip()) < 4:
                self._notificar("Escriba el motivo.", "#D97706")
                return
            try:
                r = self._rpc("wms_ot_ajustar_lote", {
                    "p_caja_ids": [c.get("id") for c in g[:n]], "p_lote": (txt_lote.value or "").strip(),
                    "p_vencimiento": (txt_venc.value or "").strip().replace("/", "-"), "p_motivo": txt_motivo.value.strip(),
                    "p_usuario": self._usuario(), "p_mover_stock": bool(sw_stock.value)}) or {}
            except Exception as ex:
                self._notificar(f"No se pudo cambiar el lote: {_error(ex)}", "#B91C1C")
                return
            self.page.pop_dialog()
            sin = _n(r.get("stock_sin_registro"))
            self._notificar(f"{r.get('cajas')} caja(s) corregidas en {r.get('numero_ov')}."
                            + (f" Atención: {sin} UN del lote nuevo no estaban en el stock (revisar con conteo)." if sin else "")
                            + (" Si la diferencia de la revisión quedó resuelta, márquela como resuelta." if lpn else ""),
                            "#B45309" if sin else "#047857")
            self.cajas_detalle = None
            self._cargar_ot()

        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=ft.Text("Cambiar lote / fecha", size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=600, content=ft.Column([
                ft.Row([dd_lpn, dd_prod], spacing=10, wrap=True),
                lbl_info,
                ft.Row([txt_cant, txt_lote, txt_venc], spacing=10, wrap=True),
                txt_motivo, sw_stock,
                ft.Text("Si no cambia todas las cajas, se cambian las primeras pickeadas. El packing list de la OT se actualiza: "
                        "Concepción recibe con el lote corregido.", size=11.5, color=UI["texto_3"]),
            ], spacing=10, tight=True)),
            actions=[ui_boton("Cancelar", None, lambda e: self.page.pop_dialog(), "texto"),
                     ui_boton("Guardar", _ic("SAVE_ROUNDED"), confirmar)]))

    def _resolver_revision(self, r):
        txt = ft.TextField(label="¿Qué se hizo? (ej. se cambió el lote con «Cambiar lote / fecha»)", multiline=True,
                           min_lines=2, dense=True, bgcolor=UI["input"], color=UI["texto"], border_color=UI["borde"],
                           text_style=ft.TextStyle(size=12), width=500)

        def confirmar(e=None):
            try:
                self._rpc("wms_ot_revision_resolver", {"p_id": r.get("id"), "p_nota": txt.value or "", "p_usuario": self._usuario()})
            except Exception as ex:
                self._notificar(f"No se pudo marcar: {_error(ex)}", "#B91C1C")
                return
            self.page.pop_dialog()
            self._notificar(f"Revisión de {r.get('lpn')} marcada como resuelta.", "#047857")
            self._cargar_ot()
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=ft.Text(f"Resolver diferencia · {r.get('lpn')}", size=18, weight=ft.FontWeight.W_700,
                                              color=UI["texto"]),
            content=txt,
            actions=[ui_boton("Cancelar", None, lambda e: self.page.pop_dialog(), "texto"),
                     ui_boton("Marcar resuelta", _ic("TASK_ALT_ROUNDED", "CHECK_CIRCLE_OUTLINE"), confirmar)]))

    def _pintar_oper(self):
        filas = []
        for o in (self.data or {}).get("operadores") or []:
            filas.append(ft.DataRow(cells=[
                _celda(o.get("usuario"), peso=ft.FontWeight.W_600),
                _celda(_miles(o.get("cajas"))),
                _celda(_miles(o.get("unidades"))),
                _celda(_miles(o.get("cajas_hora")), UI["acento"] if _n(o.get("cajas_hora")) else UI["texto_3"]),
                _celda(_hora(o.get("ultima")), UI["texto_2"]),
            ]))
        self.tabla_oper.rows = filas

    def _pintar_horas(self):
        horas = ((self.data or {}).get("horas") or [])[-14:]
        maximo = max([_n(h.get("cajas")) for h in horas] or [1]) or 1
        ctrls = []
        for h in horas:
            cj = _n(h.get("cajas"))
            ctrls.append(ft.Column([
                ft.Text(_miles(cj), size=10.5, color=UI["texto"], weight=ft.FontWeight.W_600),
                ft.Container(width=30, height=max(int(140 * cj / maximo), 2), bgcolor=UI["acento"],
                             border_radius=4,
                             tooltip=f"{h.get('hora')} · {cj} cajas · {_miles(h.get('unidades'))} UN"),
                ft.Text(str(h.get("hora") or "")[-5:-3] + "h", size=10, color=UI["texto_3"]),
            ], spacing=3, horizontal_alignment=ft.CrossAxisAlignment.CENTER, tight=True))
        if not ctrls:
            ctrls = [ft.Text("Sin cajas registradas en las últimas 24 horas.", size=11.5, color=UI["texto_3"])]
        self.fila_horas.controls = ctrls

    def _pintar_lineas(self):
        lineas = list((self.data or {}).get("lineas") or [])
        for l in lineas:
            l["_falta"] = max(_n(l.get("pedido")) - _n(l.get("pickeado")), 0)
        pend = [l for l in lineas if l["_falta"] > 0]
        mostrar = pend if self.solo_pendientes else lineas
        mostrar = sorted(mostrar, key=lambda l: (l["_falta"] == 0, -l["_falta"]))
        self.lbl_lineas.value = f"{len(pend)} de {len(lineas)} SKU con pendiente"
        filas = []
        for l in mostrar[:400]:
            ped, pk, m = _n(l.get("pedido")), _n(l.get("pickeado")), max(_n(l.get("mult")), 1)
            pct = min(pk / ped, 1) if ped else 0
            sobre = pk > ped
            filas.append(ft.DataRow(cells=[
                _celda(l.get("sku"), UI["acento"], ft.FontWeight.W_600),
                _celda(str(l.get("descripcion") or "")[:42], UI["texto_2"]),
                _celda(m if m > 1 else "—", UI["texto_2"]),
                _celda(_miles(ped)),
                _celda(_miles(pk), UI["peligro"] if sobre else None),
                _celda(_texto_cajas(l["_falta"], m) if l["_falta"] else ("Sobra " + _miles(pk - ped) if sobre else "Listo"),
                       UI["alerta"] if l["_falta"] else (UI["peligro"] if sobre else UI["exito"]), ft.FontWeight.W_600),
                ft.DataCell(ft.Row([
                    ft.ProgressBar(value=pct, width=80, height=6, color=UI["exito"] if pct >= 1 else UI["acento"],
                                   bgcolor=UI["card_alt"]),
                    ft.Text(f"{pct * 100:.0f}%", size=10.5, color=UI["texto_2"]),
                ], spacing=6, tight=True)),
                _celda(_hora(l.get("ultima")) if l.get("ultima") else "—", UI["texto_3"]),
            ]))
        self.tabla_lineas.rows = filas

    # ==================================================================
    # Fotos de la fecha por pallet (registro interno de Santiago)
    # ==================================================================
    def _opciones_pallet(self):
        pallets = (self.data or {}).get("pallets") or []
        self.dd_pallet.options = [ft.DropdownOption(
            key=str(p.get("lpn")),
            text=f"{p.get('lpn')} · {'ARMANDO' if p.get('estado') == 'ABIERTO' else p.get('estado')} · {_n(p.get('cajas'))} cajas")
            for p in reversed(pallets)]
        claves = [str(p.get("lpn")) for p in pallets]
        if self.dd_pallet.value not in claves:
            abierto = [str(p.get("lpn")) for p in pallets if p.get("estado") == "ABIERTO"]
            self.dd_pallet.value = (abierto or claves[-1:] or [None])[0]

    def _urls_firmadas(self, rutas: list) -> dict:
        urls = {}
        if not rutas:
            return urls
        try:
            firmadas = _cliente_de(self.page).storage.from_("fotos-picking").create_signed_urls(rutas, 3600) or []
            for f in firmadas:
                ruta = f.get("path") or f.get("name")
                url = f.get("signedURL") or f.get("signedUrl") or f.get("signed_url")
                if ruta and url:
                    urls[ruta] = url if url.startswith("http") else f"{SUPABASE_URL}/storage/v1{url}"
        except Exception as ex:
            self._notificar(f"No se pudieron abrir las fotos: {_error(ex)}", "#B45309")
        return urls

    def _cargar_fotos(self):
        self._opciones_pallet()
        lpn = self.dd_pallet.value
        if not self.orden_id or not lpn:
            self.lbl_fotos.value = "Esta OT todavía no tiene pallets."
            self.grid_fotos.controls = []
            self._update()
            return
        if self.cajas_detalle is None:
            try:
                self.cajas_detalle = list(self._rpc("wms_ot_cajas_detalle", {"p_orden_id": int(self.orden_id)}) or [])
            except Exception as ex:
                self.cajas_detalle = []
                self._notificar(f"No se pudieron leer las cajas de la OT: {_error(ex)}", "#B91C1C")
        cajas = [c for c in self.cajas_detalle if str(c.get("lpn")) == str(lpn)]
        # Una foto puede ser de varias cajas (mismo lote y fecha): una tarjeta por foto
        grupos = {}
        for c in cajas:
            clave = c.get("foto_path") or f"sin-foto-{c.get('id')}"
            g = grupos.setdefault(clave, {"foto": c.get("foto_path"), "cajas": 0, "un": 0, "c": c})
            g["cajas"] += 1
            g["un"] += _n(c.get("unidades"))
        lista = sorted(grupos.values(), key=lambda g: str(g["c"].get("creado_en") or ""), reverse=True)
        urls = self._urls_firmadas([g["foto"] for g in lista if g["foto"]])
        tarjetas = []
        for g in lista:
            c, url = g["c"], urls.get(g["foto"] or "")
            tarjetas.append(ft.Container(
                width=190, padding=8, border_radius=8, bgcolor=UI["card_alt"], border=ft.Border.all(1, UI["borde"]),
                content=ft.Column([
                    ft.Image(src=url, width=174, height=130) if url else
                    ft.Container(width=174, height=130, border_radius=6, bgcolor=UI["bg"], alignment=ft.Alignment.CENTER,
                                 content=ft.Text("sin foto", size=11, color=UI["texto_3"])),
                    ft.Text(f"{c.get('sku')} · {g['cajas']} caja(s) · {_miles(g['un'])} UN", size=11.5,
                            weight=ft.FontWeight.W_600, color=UI["texto"]),
                    ft.Text(str(c.get("descripcion") or "")[:34], size=10.5, color=UI["texto_2"]),
                    ft.Text(f"Lote {c.get('lote')} · vence {c.get('fecha_vencimiento_cl') or 'S/F'}", size=10.5, color=UI["texto_2"]),
                    ft.Text(f"{_hora(c.get('creado_en'))} · {c.get('usuario') or ''}", size=10.5, color=UI["texto_3"]),
                ], spacing=3, tight=True),
                tooltip="Clic para ver la foto en grande" if url else None,
                on_click=(lambda e, u=url, t=f"{c.get('sku')} · lote {c.get('lote')}": self._ver_foto(u, t)) if url else None,
                ink=bool(url),
            ))
        self.lbl_fotos.value = (f"{lpn}: {len(cajas)} cajas · {_miles(sum(_n(c.get('unidades')) for c in cajas))} UN · "
                                f"{sum(1 for g in lista if g['foto'])} foto(s)") if cajas else f"{lpn} todavía no tiene cajas."
        self.grid_fotos.controls = tarjetas
        self._update()

    # ==================================================================
    # Documentos: Excel para la guía y PDF de contenido por pallet (servicios/ot_documentos.py)
    # ==================================================================
    def _datos_documentos(self):
        """Cajas de la OT (wms_ot_cajas_detalle) agrupadas por pallet y SKU, con el peso de maestra_sku si existe."""
        if not self.orden_id or not self.data:
            self._notificar("Elija una OT primero.", "#D97706")
            return None
        try:
            cajas = list(self._rpc("wms_ot_cajas_detalle", {"p_orden_id": int(self.orden_id)}) or [])
        except Exception as ex:
            self._notificar(f"No se pudieron leer las cajas de la OT: {_error(ex)}", "#B91C1C")
            return None
        if not cajas:
            self._notificar("Esta OT todavía no tiene cajas registradas en pallets.", "#D97706")
            return None
        pesos = {}
        skus = sorted({str(c.get("sku") or "").upper() for c in cajas if c.get("sku")})
        try:
            res = _cliente_de(self.page).table("maestra_sku").select("sku, peso_kg, peso_gr").in_("sku", skus).execute()
            for r in res.data or []:
                try:
                    kg = float(r.get("peso_kg")) if r.get("peso_kg") not in (None, "") else (
                        float(r.get("peso_gr")) / 1000 if r.get("peso_gr") not in (None, "") else 0)
                except (TypeError, ValueError):
                    kg = 0
                if kg > 0:
                    pesos.setdefault(str(r.get("sku")).upper(), kg)
        except Exception:
            pass   # sin peso el documento sale igual (columna en 0)
        from servicios.ot_documentos import armar_datos_ot
        return armar_datos_ot(self.data, cajas, pesos)

    def _excel_guia(self):
        datos = self._datos_documentos()
        if not datos:
            return
        try:
            from servicios.ot_documentos import reporte_ot_traslado
            os.makedirs("reportes_traslados", exist_ok=True)
            ruta = reporte_ot_traslado(datos, os.path.join(
                "reportes_traslados", f"Traslado_{datos['numero']}_{datetime.now():%Y%m%d_%H%M}.xlsx"))
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"No se pudo armar el Excel: {ex}", "#B91C1C")

    def _pdf_pallets(self, lpns: list = None):
        datos = self._datos_documentos()
        if not datos:
            return
        try:
            from servicios.ot_documentos import generar_pdf_pallets_ot
            pdf = generar_pdf_pallets_ot(datos, lpns)
            os.makedirs("reportes_traslados", exist_ok=True)
            sufijo = lpns[0] if lpns and len(lpns) == 1 else "todos"
            ruta = os.path.join("reportes_traslados", f"Pallets_{datos['numero']}_{sufijo}_{datetime.now():%Y%m%d_%H%M}.pdf")
            with open(ruta, "wb") as f:
                f.write(pdf)
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"No se pudo armar el PDF: {ex}", "#B91C1C")

    def _ver_foto(self, url: str, titulo: str):
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"],
            title=ft.Text(titulo, size=16, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Column([
                ft.Image(src=url, width=640, height=480),
                ft.TextButton("Abrir en pestaña nueva", icon=_ic("OPEN_IN_NEW_ROUNDED"), url=url),
            ], spacing=8, tight=True),
            actions=[ui_boton("Cerrar", None, lambda e: self.page.pop_dialog(), "texto")],
            actions_alignment=ft.MainAxisAlignment.END,
        ))

    # ==================================================================
    # Sumar un Excel adicional a la OT
    # ==================================================================
    def _sumar_excel(self, e=None):
        ot = (self.data or {}).get("ot") or {}
        if not ot.get("en_picking"):
            self._notificar("Solo se puede sumar mientras la OT está en picking.", "#D97706")
            return
        self.page.run_task(self._elegir_archivo, ["xlsx", "xls", "csv"], self._previsualizar)

    def _previsualizar(self, ruta: str):
        ot = (self.data or {}).get("ot") or {}
        try:
            destino = "ZCO" if str(ot.get("numero") or "").upper().startswith("OT-ZCO-") else "CCP"
            lineas, en_cajas, hoja = leer_excel_adicional(ruta, destino)
        except Exception as ex:
            self._notificar(f"No se pudo leer el Excel: {ex}", "#B91C1C")
            return
        skus = [l["sku"] for l in lineas]
        try:
            maestra = {str(m.get("sku")).upper(): m for m in (self._rpc("wms_maestra_caja", {"p_skus": skus}) or [])}
        except Exception:
            maestra = {}
        if en_cajas:
            sin_caja = [s for s in skus if _n((maestra.get(s) or {}).get("mult_caja")) <= 1]
            if sin_caja:
                self._notificar("El Excel viene en CAJAS y estos SKU no tienen caja en la maestra: "
                                + ", ".join(sin_caja[:8]) + (" …" if len(sin_caja) > 8 else "")
                                + ". Use una columna en unidades.", "#B91C1C")
                return
            for l in lineas:
                l["cajas"] = l["cantidad"]
                l["cantidad"] = l["cantidad"] * _n(maestra[l["sku"]]["mult_caja"])
        actual = {str(l.get("sku")).upper(): _n(l.get("pedido")) for l in (self.data or {}).get("lineas") or []}
        no_maestra = [s for s in skus if s not in maestra]
        total = sum(l["cantidad"] for l in lineas)
        nuevas = sum(1 for l in lineas if l["sku"] not in actual)

        tabla = _tabla([("SKU", False), ("Descripción", False), ("Hoy en la OT", True), ("Se suma", True), ("Queda", True), ("", False)])
        for l in sorted(lineas, key=lambda x: x["sku"]):
            antes = actual.get(l["sku"], 0)
            m = maestra.get(l["sku"]) or {}
            aviso, color = ("NO ESTÁ EN LA MAESTRA", UI["peligro"]) if l["sku"] not in maestra else (
                ("SKU NUEVO EN LA OT", UI["alerta"]) if l["sku"] not in actual else ("", None))
            tabla.rows.append(ft.DataRow(cells=[
                _celda(l["sku"], UI["acento"], ft.FontWeight.W_600),
                _celda(str(m.get("descripcion") or l.get("descripcion") or "")[:36], UI["texto_2"]),
                _celda(_miles(antes)),
                _celda("+" + _miles(l["cantidad"]) + (f" ({l['cajas']} cj)" if en_cajas else ""), UI["exito"], ft.FontWeight.W_600),
                _celda(_miles(antes + l["cantidad"]), peso=ft.FontWeight.W_700),
                _celda(aviso, color, ft.FontWeight.W_700, 10.5),
            ]))

        def confirmar(ev=None):
            try:
                self.page.pop_dialog()
            except Exception:
                pass
            try:
                r = self._rpc("wms_ot_sumar_lineas", {
                    "p_orden_id": int(self.orden_id),
                    "p_lineas": [{"sku": l["sku"], "cantidad": int(l["cantidad"])} for l in lineas],
                    "p_usuario": self._usuario(), "p_archivo": os.path.basename(ruta)}) or {}
            except Exception as ex:
                self._notificar(f"No se sumó nada: {_error(ex)}", "#B91C1C")
                return
            self._notificar(f"{r.get('numero')}: se sumaron {_miles(r.get('unidades'))} UN "
                            f"({_n(r.get('sumadas'))} SKU que ya estaban + {_n(r.get('nuevas'))} SKU nuevos). "
                            "En el celular, vuelva a llamar la OT para ver las cantidades nuevas.", "#047857")
            self.refrescar()

        avisos = []
        if no_maestra:
            avisos.append(ft.Text(f"⚠ {len(no_maestra)} SKU no están en la maestra: el celular no podrá escanearlos hasta "
                                  "que se creen en Admin & Maestra.", size=11.5, color=UI["peligro"]))
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"],
            title=ft.Text(f"Sumar a la {ot.get('numero')}", size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=760, content=ft.Column([
                ft.Text(f"Archivo {os.path.basename(ruta)} · hoja {hoja} · {len(lineas)} SKU · "
                        f"{_miles(total)} UN en total · {nuevas} SKU nuevos en la OT"
                        + (" · el Excel venía en cajas y se pasó a unidades con la caja de la maestra" if en_cajas else ""),
                        size=12, color=UI["texto_2"]),
                *avisos,
                ui_tabla(tabla, 360),
                ft.Text("Se suma a lo que ya pide la OT; lo ya pickeado no cambia. Queda registrado en el historial de "
                        "ajustes de la OT.", size=11, color=UI["texto_3"]),
            ], spacing=10, tight=True)),
            actions=[ui_boton("Cancelar", None, lambda ev: self.page.pop_dialog(), "texto"),
                     ui_boton(f"Sumar {_miles(total)} UN", _ic("CHECK_ROUNDED"), confirmar)],
            actions_alignment=ft.MainAxisAlignment.END,
        ))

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
