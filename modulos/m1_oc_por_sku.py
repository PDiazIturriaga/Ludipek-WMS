"""Recepción > Seguimiento de OC > OC por SKU.

Se escriben uno o varios SKU (separados por coma, espacio o salto de línea) y el WMS busca en NetSuite
todas las órdenes de compra que los traen: OC, PO o referencia del proveedor, proveedor, fecha, fecha
esperada, estado, cantidad pedida, recibida en NetSuite y pendiente, más lo recibido en el WMS (ASN de esa OC).
Solo lee NetSuite y el WMS: no cambia nada.
"""
import os
import re
import threading
from datetime import date, datetime, timedelta

import flet as ft
from dependencias import (supabase, UI, ui_boton, ui_tarjeta, ui_tabla, ui_kpi, notificar_global,
                          descargar_o_abrir_archivo)

try:
    import conexion_erp
    from conexion_erp import consultar_netsuite
    NETSUITE_OK = True
except Exception:
    conexion_erp = None
    consultar_netsuite = None
    NETSUITE_OK = False

# Estados de OC abiertas en NetSuite (igual que el calendario de OC)
FILTRO_ABIERTAS = "t.status IN ('PurchOrd:A', 'PurchOrd:B', 'PurchOrd:D', 'PurchOrd:E')"
MAX_SKU = 60


def _t(txt, size=12, color=None, peso=None, **kw):
    return ft.Text("" if txt is None else str(txt), size=size, color=color or UI["texto"], weight=peso, **kw)


def _col(txt, numerica=False):
    return ft.DataColumn(ft.Text(txt, size=11.5, weight=ft.FontWeight.W_600, color=UI["texto_2"]), numeric=numerica)


def _chip(texto, color):
    return ft.Container(
        padding=ft.Padding.symmetric(horizontal=8, vertical=3), border_radius=4,
        bgcolor=ft.Colors.with_opacity(0.16, color), border=ft.Border.all(1, ft.Colors.with_opacity(0.5, color)),
        content=ft.Text(texto, size=11, weight=ft.FontWeight.W_600, color=UI["texto"]))


def _num(v):
    try:
        f = float(v)
        return None if f != f else f          # NaN -> None
    except (TypeError, ValueError):
        return None


def _miles(v) -> str:
    f = _num(v)
    if f is None:
        return "—"
    if abs(f - round(f)) > 0.001:
        return f"{f:,.2f}".replace(",", "X").replace(".", ",").replace("X", ".")
    return f"{int(round(f)):,}".replace(",", ".")


def _fd(v) -> str:
    s = str(v or "")
    if not s or s in ("None", "nan"):
        return "—"
    try:
        return date.fromisoformat(s[:10]).strftime("%d-%m-%Y")
    except Exception:
        return s[:10]


def _txt(v) -> str:
    s = str(v if v is not None else "").strip()
    return "" if s in ("None", "nan", "NaN") else s


def separar_skus(texto: str) -> list:
    """'USA606, usa603\\nLLBG' -> ['USA606', 'USA603', 'LLBG'] (sin repetir, en el orden escrito)."""
    vistos, salida = set(), []
    for p in re.split(r"[\s,;]+", (texto or "").upper()):
        p = re.sub(r"[^A-Z0-9_\-\.\/]", "", p)
        if p and p not in vistos:
            vistos.add(p)
            salida.append(p)
    return salida


def consulta_suiteql(skus: list, desde, solo_abiertas: bool, nivel: int = 0) -> str:
    """nivel 0 = completa; 1 = sin unidad de medida; 2 = mínima (cuentas con menos campos)."""
    lista = ", ".join("'" + s.replace("'", "") + "'" for s in skus)
    filtros = [f"UPPER(i.itemid) IN ({lista})"]
    if desde:
        filtros.append(f"t.trandate >= TO_DATE('{desde.isoformat()}', 'YYYY-MM-DD')")
    if solo_abiertas:
        filtros.append(FILTRO_ABIERTAS)
    extra = ""
    join = ""
    if nivel <= 1:
        extra += (", t.otherrefnum AS po_proveedor, TO_CHAR(t.duedate, 'YYYY-MM-DD') AS fecha_esperada"
                  ", ABS(tl.quantityshiprecv) AS recibida_ns")
    if nivel == 0:
        extra += ", u.unitname AS unidad_ns, u.conversionrate AS factor_ns"
        join = "\n            LEFT JOIN unitstypeuom u ON u.internalid = tl.units"
    return f"""
        SELECT t.id AS ns_id, t.tranid AS oc, TO_CHAR(t.trandate, 'YYYY-MM-DD') AS fecha_oc,
               BUILTIN.DF(t.entity) AS proveedor, BUILTIN.DF(t.status) AS estado_ns, t.status AS estado_cod,
               t.memo AS nota, UPPER(i.itemid) AS sku, BUILTIN.DF(tl.item) AS articulo,
               ABS(tl.quantity) AS pedida{extra}
        FROM transaction t
            INNER JOIN transactionline tl ON tl.transaction = t.id
            INNER JOIN item i ON i.id = tl.item{join}
        WHERE t.type = 'PurchOrd' AND tl.mainline = 'F' AND {' AND '.join(filtros)}
        ORDER BY UPPER(i.itemid), t.trandate DESC, t.tranid
    """


class PanelOcPorSku:
    def __init__(self, page: ft.Page):
        self.page = page
        self.filas = []               # una fila por OC + SKU
        self.skus = []
        self.buscando = False

        estilo = dict(dense=True, bgcolor=UI["input"], color=UI["texto"], border_color=UI["borde"],
                      focused_border_color=UI["acento"], border_radius=6, text_style=ft.TextStyle(size=12))
        self.txt_skus = ft.TextField(
            label="SKU", hint_text="Uno o varios: USA606, USA603, LLBG (o pegue una columna de Excel)",
            multiline=True, min_lines=1, max_lines=4, width=460, prefix_icon=ft.Icons.QR_CODE_2_ROUNDED,
            **estilo)
        self.dd_desde = ft.Dropdown(
            label="Desde", dense=True, width=150, value="365",
            options=[ft.DropdownOption(key="90", text="3 meses"), ft.DropdownOption(key="180", text="6 meses"),
                     ft.DropdownOption(key="365", text="12 meses"), ft.DropdownOption(key="730", text="24 meses"),
                     ft.DropdownOption(key="0", text="Todo")],
            bgcolor=UI["input"], border_color=UI["borde"], focused_border_color=UI["acento"],
            text_style=ft.TextStyle(size=12, color=UI["texto"]), border_radius=6)
        self.chk_abiertas = ft.Checkbox(label="Solo OC abiertas", value=False,
                                        label_style=ft.TextStyle(size=12, color=UI["texto"]))
        self.txt_filtro = ft.TextField(
            hint_text="Filtrar resultado (OC, proveedor, nota)", width=240, prefix_icon=ft.Icons.SEARCH_ROUNDED,
            on_change=lambda e: self._pintar(), **estilo)
        self.btn_buscar = ui_boton("Buscar en NetSuite", ft.Icons.CLOUD_SYNC_OUTLINED, lambda e: self.buscar(), "primario")
        self.lbl_estado = _t("", 11.5, UI["texto_3"])
        self.barra = ft.ProgressBar(visible=False, color=UI["acento"], bgcolor=UI["borde"])
        self.fila_sin_oc = ft.Row(spacing=6, wrap=True, run_spacing=6)

        self.k_sku, self.k_sku_det = ft.Text("0"), ft.Text("", size=11, color=UI["texto_3"])
        self.k_oc, self.k_oc_det = ft.Text("0"), ft.Text("", size=11, color=UI["texto_3"])
        self.k_abiertas, self.k_abiertas_det = ft.Text("0"), ft.Text("", size=11, color=UI["texto_3"])
        self.k_pend, self.k_pend_det = ft.Text("0"), ft.Text("unidades por recibir en NetSuite", size=11, color=UI["texto_3"])

        self.tabla = ft.DataTable(
            heading_row_height=40, data_row_min_height=44, data_row_max_height=62, column_spacing=14,
            columns=[_col("SKU"), _col("OC"), _col("PO / ref. proveedor"), _col("Proveedor"), _col("Fecha OC"),
                     _col("Esperada"), _col("Estado NetSuite"), _col("Pedida", True), _col("Recibida NetSuite", True),
                     _col("Pendiente", True), _col("Recibida WMS", True), _col("Unidad NetSuite"), _col("Nota")],
            rows=[])
        self.txt_vacio = _t("Escriba uno o varios SKU y presione «Buscar en NetSuite».", 12.5, UI["texto_2"])

        self.vista = ft.Column([
            ft.Container(
                padding=14, border_radius=10, bgcolor=UI["card"], border=ft.Border.all(1, UI["borde"]),
                content=ft.Column([
                    ft.Row([
                        ft.Column([_t("OC por SKU", 18, peso=ft.FontWeight.W_700),
                                   _t("Todas las órdenes de compra de NetSuite que traen estos SKU, con lo pedido, "
                                      "lo recibido en NetSuite y lo recibido en el WMS", 12, UI["texto_2"])],
                                  spacing=2, tight=True),
                        ft.Row([self.btn_buscar,
                                ui_boton("Exportar", ft.Icons.DOWNLOAD_ROUNDED, lambda e: self._exportar(), "secundario")],
                               spacing=8, wrap=True),
                    ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN, wrap=True, run_spacing=8),
                    ft.Row([self.txt_skus, self.dd_desde, self.chk_abiertas], spacing=8, wrap=True, run_spacing=8,
                           vertical_alignment=ft.CrossAxisAlignment.START),
                    self.lbl_estado,
                    self.barra,
                    self.fila_sin_oc,
                ], spacing=10, tight=True)),
            ft.ResponsiveRow([
                ui_kpi(self.k_sku, "SKU con OC", ft.Icons.QR_CODE_2_ROUNDED, UI["acento"], self.k_sku_det),
                ui_kpi(self.k_oc, "Órdenes de compra", ft.Icons.RECEIPT_LONG_OUTLINED, UI["exito"], self.k_oc_det),
                ui_kpi(self.k_abiertas, "OC abiertas", ft.Icons.SCHEDULE_ROUNDED, UI["alerta"], self.k_abiertas_det),
                ui_kpi(self.k_pend, "Pendiente por llegar", ft.Icons.LOCAL_SHIPPING_OUTLINED, UI["peligro"], self.k_pend_det),
            ], spacing=12, run_spacing=12),
            ui_tarjeta(ft.Column([ft.Row([self.txt_filtro], wrap=True), self.txt_vacio,
                                  ui_tabla(self.tabla, 520, encabezado_fijo=True)], spacing=8, tight=True),
                       titulo="Órdenes de compra por SKU",
                       subtitulo="Cantidades en la unidad base de NetSuite (la misma del WMS). La más reciente primero.",
                       icono=ft.Icons.LIST_ALT_ROUNDED),
        ], spacing=14, tight=True)

    # ==================================================================
    def _notificar(self, t, c="#0284C7"):
        notificar_global(self.page, t, c)

    def _update(self):
        try:
            self.page.update()
        except Exception:
            pass

    def refrescar(self, *_):
        """Al entrar a la vista no consulta NetSuite: espera que el usuario busque."""
        self._pintar()

    def buscar(self):
        if self.buscando:
            return
        skus = separar_skus(self.txt_skus.value)
        if not skus:
            self._notificar("Escriba al menos un SKU.", "#D97706")
            return
        if len(skus) > MAX_SKU:
            self._notificar(f"Son {len(skus)} SKU: se buscan los primeros {MAX_SKU}.", "#D97706")
            skus = skus[:MAX_SKU]
        if not NETSUITE_OK:
            self._notificar("La conexión con NetSuite no está activa en este equipo (faltan las credenciales).", "#D97706")
            return
        dias = int(self.dd_desde.value or "0")
        desde = date.today() - timedelta(days=dias) if dias else None
        abiertas = bool(self.chk_abiertas.value)
        self.buscando = True
        self.btn_buscar.disabled = True
        self.barra.visible = True
        self.lbl_estado.value = f"Buscando {len(skus)} SKU en NetSuite…"
        self._update()

        def trabajo():
            filas, error = [], ""
            try:
                df = None
                for nivel in (0, 1, 2):
                    df = consultar_netsuite(consulta_suiteql(skus, desde, abiertas, nivel), max_registros=5000)
                    if df is not None:
                        break
                if df is None:
                    error = getattr(conexion_erp, "ULTIMO_ERROR_NETSUITE", "") or "sin respuesta de NetSuite"
                elif len(df):
                    filas = df.where(df.notna(), None).to_dict("records")
            except Exception as ex:
                error = str(ex)
            if not error:
                self._sumar_wms(filas, skus)
            self.filas, self.skus = filas, skus
            self.buscando = False
            self.btn_buscar.disabled = False
            self.barra.visible = False
            if error:
                self.lbl_estado.value = f"No se pudo consultar NetSuite: {error}"
                self.lbl_estado.color = UI["peligro"]
            else:
                n_oc = len({_txt(f.get('oc')) for f in filas})
                self.lbl_estado.value = (f"NetSuite: {n_oc} OC con {len({f.get('sku') for f in filas})} de los "
                                         f"{len(skus)} SKU buscados · {datetime.now():%H:%M}")
                self.lbl_estado.color = UI["texto_3"]
            self._pintar()

        threading.Thread(target=trabajo, daemon=True).start()

    def _sumar_wms(self, filas, skus):
        """Unidades recibidas en el WMS por OC y SKU (ASN de esa OC)."""
        if not filas:
            return
        recibido = {}            # "OC no cargada" = la OC no tiene ASN en el WMS
        try:
            datos = (supabase.table("asn_detalle")
                     .select("sku, unidades_recibidas, asn_cabecera!inner(numero_oc)")
                     .in_("sku", skus).limit(5000).execute().data or [])
            for d in datos:
                cab = d.get("asn_cabecera") or {}
                oc = _txt(cab.get("numero_oc") if isinstance(cab, dict) else "").upper()
                clave = (oc, _txt(d.get("sku")).upper())
                recibido[clave] = recibido.get(clave, 0) + (_num(d.get("unidades_recibidas")) or 0)
        except Exception:
            recibido = None              # sin lectura del WMS: la columna queda con "—"
        for f in filas:
            if recibido is None:
                f["recibida_wms"] = None
                continue
            oc = _txt(f.get("oc")).upper()
            sku = _txt(f.get("sku")).upper()
            f["recibida_wms"] = recibido.get((oc, sku), recibido.get(("OC" + oc, sku)))

    def _filtradas(self):
        q = (self.txt_filtro.value or "").strip().upper()
        if not q:
            return self.filas
        return [f for f in self.filas
                if q in " ".join(_txt(f.get(k)) for k in ("oc", "po_proveedor", "proveedor", "nota", "sku", "articulo")).upper()]

    @staticmethod
    def _pendiente(f):
        ped, rec = _num(f.get("pedida")), _num(f.get("recibida_ns"))
        if ped is None or rec is None:
            return None
        return max(ped - rec, 0)

    @staticmethod
    def _abierta(f):
        return _txt(f.get("estado_cod")) in ("PurchOrd:A", "PurchOrd:B", "PurchOrd:D", "PurchOrd:E")

    @staticmethod
    def _unidad(f):
        u = _txt(f.get("unidad_ns"))
        fac = _num(f.get("factor_ns"))
        ped = _num(f.get("pedida"))
        if not u:
            return ""
        if fac and fac > 1 and ped is not None:
            return f"{_miles(ped / fac)} {u}"
        return u

    def _pintar(self):
        filas = self._filtradas()
        con_oc = {_txt(f.get("sku")).upper() for f in self.filas}
        sin_oc = [s for s in self.skus if s not in con_oc]
        ocs = {_txt(f.get("oc")) for f in self.filas}
        abiertas = {_txt(f.get("oc")) for f in self.filas if self._abierta(f)}
        pend = sum((self._pendiente(f) or 0) for f in self.filas if self._abierta(f))
        self.k_sku.value = f"{len(con_oc)} / {len(self.skus)}"
        self.k_sku_det.value = f"{len(sin_oc)} sin OC en el período" if self.skus else ""
        self.k_oc.value = str(len(ocs))
        self.k_oc_det.value = f"{len(self.filas)} línea(s)" if self.filas else ""
        self.k_abiertas.value = str(len(abiertas))
        self.k_abiertas_det.value = "pendientes de recibir o facturar" if abiertas else ""
        self.k_pend.value = _miles(pend)

        self.fila_sin_oc.controls = ([_t("Sin OC en NetSuite en este período:", 11.5, UI["texto_2"])]
                                     + [_chip(s, UI["alerta"]) for s in sin_oc]) if sin_oc and self.filas is not None and self.skus else []

        rows = []
        for f in filas:
            pendiente = self._pendiente(f)
            abierta = self._abierta(f)
            rec_wms = f.get("recibida_wms")
            ped = _num(f.get("pedida"))
            color_wms = UI["texto"]
            if rec_wms is not None and ped is not None:
                color_wms = UI["exito"] if rec_wms >= ped else UI["alerta"]
            nota = _txt(f.get("nota"))
            rows.append(ft.DataRow(cells=[
                ft.DataCell(_t(_txt(f.get("sku")), 12, peso=ft.FontWeight.W_600, tooltip=_txt(f.get("articulo")))),
                ft.DataCell(_t(_txt(f.get("oc")), 12, peso=ft.FontWeight.W_600)),
                ft.DataCell(_t(_txt(f.get("po_proveedor")) or "—", 12)),
                ft.DataCell(_t(_txt(f.get("proveedor"))[:34], 12)),
                ft.DataCell(_t(_fd(f.get("fecha_oc")), 12)),
                ft.DataCell(_t(_fd(f.get("fecha_esperada")), 12)),
                ft.DataCell(_chip(_txt(f.get("estado_ns")) or "—", UI["alerta"] if abierta else UI["exito"])),
                ft.DataCell(_t(_miles(ped), 12)),
                ft.DataCell(_t(_miles(f.get("recibida_ns")), 12)),
                ft.DataCell(_t(_miles(pendiente), 12, color=UI["alerta"] if (pendiente or 0) > 0 and abierta else None)),
                ft.DataCell(_t(_miles(rec_wms), 12, color=color_wms) if rec_wms is not None
                            else _t("OC no cargada", 11, UI["texto_3"])),
                ft.DataCell(_t(self._unidad(f), 11.5, UI["texto_2"])),
                ft.DataCell(_t(nota[:50] + ("…" if len(nota) > 50 else ""), 11.5, UI["texto_2"], tooltip=nota or None)),
            ]))
        self.tabla.rows = rows
        if not self.skus:
            self.txt_vacio.value = "Escriba uno o varios SKU y presione «Buscar en NetSuite»."
        elif not self.filas:
            self.txt_vacio.value = "Ninguno de estos SKU tiene órdenes de compra en NetSuite en el período elegido."
        elif not rows:
            self.txt_vacio.value = "Ninguna fila coincide con el filtro."
        self.txt_vacio.visible = not rows
        self._update()

    def _exportar(self):
        if not self.filas:
            self._notificar("No hay resultados para exportar.", "#D97706")
            return
        try:
            import pandas as pd
            datos = [{
                "SKU": _txt(f.get("sku")), "Artículo": _txt(f.get("articulo")), "OC": _txt(f.get("oc")),
                "PO / ref. proveedor": _txt(f.get("po_proveedor")), "Proveedor": _txt(f.get("proveedor")),
                "Fecha OC": _fd(f.get("fecha_oc")), "Esperada": _fd(f.get("fecha_esperada")),
                "Estado NetSuite": _txt(f.get("estado_ns")), "Abierta": "Sí" if self._abierta(f) else "No",
                "Pedida": _num(f.get("pedida")), "Recibida NetSuite": _num(f.get("recibida_ns")),
                "Pendiente": self._pendiente(f), "Recibida WMS": f.get("recibida_wms"),
                "Unidad NetSuite": self._unidad(f), "Nota": _txt(f.get("nota")),
            } for f in self._filtradas()]
            carpeta = os.path.join(os.getcwd(), "reportes_recepcion")
            os.makedirs(carpeta, exist_ok=True)
            ruta = os.path.join(carpeta, f"OC_por_SKU_{datetime.now():%Y%m%d_%H%M}.xlsx")
            pd.DataFrame(datos).to_excel(ruta, index=False)
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"No se pudo exportar: {ex}", "#B91C1C")
