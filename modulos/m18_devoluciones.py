"""
Devoluciones — logística inversa (script 154).
La devolución se abre y se recibe en el celular (no hay orden previa: se parte de la factura rechazada, la OV o la guía).
Aquí:
  1. Devoluciones: historial con filtros, detalle con trazabilidad, nota de crédito, anular, Excel y CSV para facturación.
  2. Reacondicionamiento: productos clase B en ZONA-REACOND para liberar (vuelven a stock) o mandar a merma.
  Correo a facturación: destinatarios tipo DEVOLUCIONES (lo envía el programa del PC al cerrar cada devolución).
"""
import os
import re
from datetime import date, datetime, timedelta

import flet as ft
from dependencias import *
from servicios.devoluciones import (ORIGEN, MOTIVO, CLASE, ESTADO_LINEA, NC, fecha, excel_devoluciones, csv_netsuite)


def _ic(*nombres):
    for n in nombres:
        v = getattr(ft.Icons, n, None)
        if v is not None:
            return v
    return ft.Icons.CIRCLE_OUTLINED


def _error(ex) -> str:
    t = str(getattr(ex, "message", None) or ex)
    if "wms_dev_" in t and ("Could not find" in t or "does not exist" in t):
        return "falta ejecutar 154_devoluciones_logistica_inversa.sql en Supabase"
    return t.split("WMS:", 1)[1].strip() if "WMS:" in t else t


def _n(v) -> str:
    try:
        return f"{int(round(float(v or 0))):,}".replace(",", ".")
    except (TypeError, ValueError):
        return "—"


COLOR_ESTADO = {"EN_RECEPCION": UI["alerta"], "CERRADA": UI["exito"], "ANULADA": UI["texto_3"]}
COLOR_CLASE = {"A": UI["exito"], "B": UI["alerta"], "C": UI["peligro"]}
TEXTO_ESTADO = {"EN_RECEPCION": "En recepción", "CERRADA": "Cerrada", "ANULADA": "Anulada"}


class DevolucionesModulo:
    def __init__(self, page: ft.Page, tarjetas_adaptables=None, kpis_adaptables=None):
        self.page = page
        self.lista = []
        self.lineas = []
        self._sub = 0

        def campo(label, valor="", ancho=150):
            return ft.TextField(label=label, value=valor, dense=True, width=ancho, bgcolor=UI["input"], border_color=UI["borde"],
                                text_style=ft.TextStyle(size=12, color=UI["texto"]))

        def tabla(cols, numericas=()):
            return ft.DataTable(columns=[ft.DataColumn(ft.Text(c, size=11.5, weight=ft.FontWeight.W_600, color=UI["texto_2"]),
                                                       numeric=i in numericas) for i, c in enumerate(cols)], rows=[])
        self._campo = campo
        hoy = date.today()
        self.txt_desde = campo("Desde", (hoy - timedelta(days=30)).strftime("%d-%m-%Y"), 130)
        self.txt_hasta = campo("Hasta", hoy.strftime("%d-%m-%Y"), 130)
        self.dd_estado = ft.Dropdown(label="Estado", dense=True, width=210, value="TODOS", bgcolor=UI["input"], border_color=UI["borde"],
                                     text_style=ft.TextStyle(size=12, color=UI["texto"]),
                                     options=[ft.DropdownOption(key=k, text=t) for k, t in (
                                         ("TODOS", "Todas"), ("EN_RECEPCION", "En recepción"), ("CERRADA", "Cerradas"),
                                         ("NC_PENDIENTE", "Nota de crédito pendiente"), ("CON_ALERTA", "Con alertas"),
                                         ("ANULADA", "Anuladas"))])
        self.dd_estado.on_select = lambda e: self._pintar()
        self.txt_buscar = campo("Buscar", "", 300)
        self.txt_buscar.hint_text = "Código, factura, OV, cliente o patente"
        self.txt_buscar.prefix_icon = ft.Icons.SEARCH_ROUNDED
        self.txt_buscar.on_change = lambda e: self._pintar()

        self.k_total, self.k_un, self.k_apto, self.k_reac, self.k_nc = (ft.Text("—") for _ in range(5))
        self.d_total, self.d_un, self.d_apto, self.d_reac, self.d_nc = (ft.Text("", size=11, color=UI["texto_2"]) for _ in range(5))
        self.t_dev = tabla(["Código", "Fecha", "Origen", "Documento", "Cliente", "Motivo", "UN", "A", "B", "C", "Estado",
                            "Nota de crédito", "Correo"], numericas=(6, 7, 8, 9))
        filtros = ft.Row([self.txt_desde, self.txt_hasta, self.dd_estado, self.txt_buscar,
                          ui_boton("Aplicar", ft.Icons.FILTER_ALT_ROUNDED, lambda e: self.refrescar(), "secundario")],
                         spacing=10, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER)
        self.vista_dev = ft.Column([
            ui_tarjeta(filtros, titulo="Devoluciones y rechazos", icono=_ic("ASSIGNMENT_RETURN_ROUNDED", "KEYBOARD_RETURN_ROUNDED"),
                       subtitulo="Se abren y se reciben en el celular con la factura, OV o guía. Clic en una fila para ver el detalle.",
                       acciones=[
                           ui_boton("Excel para facturación", ft.Icons.DOWNLOAD_ROUNDED, self._excel),
                           ui_menu("Más", _ic("MORE_HORIZ_ROUNDED", "MORE_HORIZ"), [
                               ("CSV para NetSuite (cantidades por factura y SKU)", _ic("UPLOAD_FILE_ROUNDED", "FILE_UPLOAD_ROUNDED"), self._csv),
                               ("Destinatarios del correo a facturación", _ic("MARK_EMAIL_UNREAD_ROUNDED", "EMAIL_ROUNDED"), self._dialogo_destinatarios),
                           ]),
                       ]),
            ft.ResponsiveRow([
                ui_kpi(self.k_total, "Devoluciones", _ic("ASSIGNMENT_RETURN_ROUNDED", "INVENTORY_2_OUTLINED"), UI["acento"], self.d_total),
                ui_kpi(self.k_un, "Unidades recibidas", _ic("INVENTORY_2_OUTLINED", "WIDGETS_OUTLINED"), UI["acento"], self.d_un),
                ui_kpi(self.k_apto, "Vuelve a stock (A)", _ic("VERIFIED_ROUNDED", "CHECK_CIRCLE_ROUNDED"), UI["exito"], self.d_apto),
                ui_kpi(self.k_nc, "Nota de crédito pendiente", _ic("RECEIPT_LONG_ROUNDED", "REQUEST_QUOTE_OUTLINED"), UI["alerta"], self.d_nc),
            ], spacing=12, run_spacing=12),
            ui_tarjeta(ui_tabla(self.t_dev, 520), titulo="Historial", icono=_ic("HISTORY_ROUNDED", "LIST_ROUNDED")),
        ], spacing=12)

        self.t_reac = tabla(["Devolución", "Recibida", "Cliente", "SKU", "Descripción", "Lote", "Vence", "UN", "Observación", ""],
                            numericas=(7,))
        self.lbl_reac = ft.Text("", size=12, color=UI["texto_2"])
        self.vista_reac = ft.Column([
            ui_tarjeta(ft.Column([
                ft.Text("Productos clase B (caja rota, etiqueta o empaque). Están en ZONA-REACOND en cuarentena: no se pickean. "
                        "Al reacondicionarlos, «Liberar» los deja disponibles (LPN DEV-xxxxxx-R, se ubican con Almacenamiento). "
                        "Si no tienen arreglo, «Merma».", size=12, color=UI["texto_2"]),
                self.lbl_reac,
            ], spacing=6), titulo="Reacondicionamiento", icono=_ic("BUILD_CIRCLE_OUTLINED", "HANDYMAN_OUTLINED")),
            ui_tarjeta(ui_tabla(self.t_reac, 520), titulo="Pendientes", icono=_ic("PENDING_ACTIONS_ROUNDED", "HOURGLASS_EMPTY_ROUNDED")),
        ], spacing=12)

        self.contenedor = ft.Container(content=self.vista_dev)
        self.vista = ft.Container(
            padding=ft.Padding.only(left=16, top=14, right=16, bottom=16), bgcolor=UI["bg"], expand=True,
            content=ft.Column([self.contenedor], spacing=12, scroll=ft.ScrollMode.AUTO, expand=True))

    # ------------------------------------------------------------------
    def _bodega(self):
        return obtener_bodega_activa(self.page)

    def _usuario(self):
        return str(getattr(self.page, "usuario_actual", None) or "PC")

    def _rpc(self, nombre, params):
        return supabase.rpc(nombre, params).execute().data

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

    def _rango(self):
        def leer(t, defecto):
            try:
                return datetime.strptime(str(t.value or "").strip(), "%d-%m-%Y").date()
            except ValueError:
                return defecto
        hoy = date.today()
        d, h = leer(self.txt_desde, hoy - timedelta(days=30)), leer(self.txt_hasta, hoy)
        return (d, h) if d <= h else (h, d)

    def sel_sub(self, idx: int):
        self._sub = idx if idx in (0, 1) else 0
        self.contenedor.content = [self.vista_dev, self.vista_reac][self._sub]
        self.refrescar()

    def refrescar(self, e=None):
        d, h = self._rango()
        try:
            if self._sub == 0:
                self.lista = list(self._rpc("wms_dev_lista", {"p_bodega": self._bodega(), "p_desde": d.isoformat(),
                                                              "p_hasta": h.isoformat()}) or [])
            else:
                # Reacondicionamiento: todo lo pendiente, sin importar la fecha
                self.lineas = [l for l in (self._rpc("wms_dev_lineas", {"p_bodega": self._bodega(), "p_desde": None,
                                                                         "p_hasta": None}) or [])
                               if l.get("estado") == "REACOND"]
        except Exception as ex:
            self._notificar(f"No se pudieron leer las devoluciones: {_error(ex)}", "#B91C1C")
            return
        self._pintar()

    # ------------------------------------------------------------------
    def _filtradas(self):
        est = self.dd_estado.value or "TODOS"
        q = str(self.txt_buscar.value or "").strip().upper()
        out = []
        for a in self.lista:
            if est == "NC_PENDIENTE":
                if not (a.get("estado") == "CERRADA" and a.get("nc_estado") in ("PENDIENTE", "INFORMADA")):
                    continue
            elif est == "CON_ALERTA":
                if not int(a.get("alertas") or 0):
                    continue
            elif est != "TODOS" and a.get("estado") != est:
                continue
            if q and q not in " ".join(str(a.get(k) or "") for k in ("codigo", "documento", "numero_factura", "numero_ov",
                                                                      "cliente", "motivo", "patente")).upper():
                continue
            out.append(a)
        return out

    def _chip(self, texto, color):
        return ft.Container(
            padding=ft.Padding.symmetric(horizontal=8, vertical=3), border_radius=12,
            bgcolor=ft.Colors.with_opacity(0.14, color), border=ft.Border.all(1, ft.Colors.with_opacity(0.5, color)),
            content=ft.Text(texto, size=11, weight=ft.FontWeight.W_600, color=color))

    def _pintar(self):
        if self._sub == 1:
            self._pintar_reac()
            self._update()
            return
        filas = self._filtradas()
        cerradas = [a for a in self.lista if a.get("estado") == "CERRADA"]
        un = sum(int(a.get("unidades") or 0) for a in self.lista if a.get("estado") != "ANULADA")
        ua = sum(int(a.get("unidades_a") or 0) for a in self.lista if a.get("estado") != "ANULADA")
        ub = sum(int(a.get("unidades_b") or 0) for a in self.lista if a.get("estado") != "ANULADA")
        uc = sum(int(a.get("unidades_c") or 0) for a in self.lista if a.get("estado") != "ANULADA")
        nc_pend = [a for a in cerradas if a.get("nc_estado") in ("PENDIENTE", "INFORMADA")]
        abiertas = sum(1 for a in self.lista if a.get("estado") == "EN_RECEPCION")
        self.k_total.value = _n(len([a for a in self.lista if a.get("estado") != "ANULADA"]))
        self.d_total.value = f"{abiertas} en recepción · {len(cerradas)} cerradas"
        self.k_un.value = _n(un)
        self.d_un.value = f"B {_n(ub)} reacondicionar · C {_n(uc)} merma"
        self.k_apto.value = f"{(ua * 100 / un):.0f}%" if un else "—"
        self.d_apto.value = f"{_n(ua)} UN vuelven a stock"
        self.k_nc.value = _n(len(nc_pend))
        self.d_nc.value = "Devoluciones cerradas sin nota de crédito registrada"

        rows = []
        for a in filas:
            est = str(a.get("estado") or "")
            aviso = {"ENVIADO": ("Enviado", UI["exito"]), "ERROR": ("Error", UI["peligro"]),
                     "PENDIENTE": ("En cola", UI["texto_2"]), "ENVIANDO": ("Enviando", UI["texto_2"])}.get(str(a.get("aviso_estado") or ""),
                                                                                                         ("—", UI["texto_3"]))
            rows.append(ft.DataRow(
                on_select_change=lambda e, x=a: self._detalle(x["id"]),
                cells=[
                    ft.DataCell(ft.Row([ft.Text(a.get("codigo") or "", size=12, weight=ft.FontWeight.W_700, color=UI["texto"]),
                                        *([ft.Icon(ft.Icons.WARNING_AMBER_ROUNDED, size=15, color=UI["alerta"],
                                                   tooltip="SKU que no venía en la OV o lote distinto al despachado")]
                                          if int(a.get("alertas") or 0) else [])], spacing=4, tight=True)),
                    ft.DataCell(ft.Text(fecha(a.get("creado_en"), True), size=12, color=UI["texto_2"])),
                    ft.DataCell(ft.Text(ORIGEN.get(str(a.get("origen")), a.get("origen") or ""), size=12, color=UI["texto"])),
                    ft.DataCell(ft.Text(" · ".join(x for x in (a.get("numero_factura") and f"F {a.get('numero_factura')}",
                                                               a.get("numero_ov") and f"OV {a.get('numero_ov')}") if x)
                                        or a.get("documento") or "", size=12, color=UI["texto"])),
                    ft.DataCell(ft.Text(str(a.get("cliente") or "—")[:30], size=12, color=UI["texto"], tooltip=a.get("cliente"))),
                    ft.DataCell(ft.Text(MOTIVO.get(str(a.get("motivo")), a.get("motivo") or ""), size=12, color=UI["texto_2"])),
                    ft.DataCell(ft.Text(_n(a.get("unidades")), size=12, weight=ft.FontWeight.W_700, color=UI["texto"])),
                    ft.DataCell(ft.Text(_n(a.get("unidades_a")), size=12, color=UI["texto"])),
                    ft.DataCell(ft.Text(_n(a.get("unidades_b")), size=12, color=UI["texto"])),
                    ft.DataCell(ft.Text(_n(a.get("unidades_c")), size=12, color=UI["texto"])),
                    ft.DataCell(self._chip(TEXTO_ESTADO.get(est, est), COLOR_ESTADO.get(est, UI["texto_2"]))),
                    ft.DataCell(ft.Text(NC.get(str(a.get("nc_estado")), a.get("nc_estado") or "")
                                        + (f" {a.get('nc_numero')}" if a.get("nc_numero") else ""), size=12,
                                        color=UI["alerta"] if est == "CERRADA" and a.get("nc_estado") in ("PENDIENTE", "INFORMADA")
                                        else UI["texto_2"])),
                    ft.DataCell(ft.Text(aviso[0], size=12, color=aviso[1], tooltip=a.get("aviso_error") or a.get("aviso_enviado_a"))),
                ]))
        if not rows:
            rows = [ft.DataRow(cells=[ft.DataCell(ft.Text("Sin devoluciones en el período." if not self.lista else
                                                          "Ninguna coincide con el filtro.", size=12, color=UI["texto_2"]))]
                                     + [ft.DataCell(ft.Text("")) for _ in range(12)])]
        self.t_dev.rows = rows
        self._update()

    def _pintar_reac(self):
        rows = []
        for l in self.lineas:
            rows.append(ft.DataRow(cells=[
                ft.DataCell(ft.Text(l.get("codigo") or "", size=12, weight=ft.FontWeight.W_700, color=UI["texto"])),
                ft.DataCell(ft.Text(fecha(l.get("fecha")), size=12, color=UI["texto_2"])),
                ft.DataCell(ft.Text(str(l.get("cliente") or "—")[:26], size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(l.get("sku") or "", size=12, weight=ft.FontWeight.W_600, color=UI["texto"])),
                ft.DataCell(ft.Text(str(l.get("descripcion") or "")[:34], size=12, color=UI["texto_2"], tooltip=l.get("descripcion"))),
                ft.DataCell(ft.Text(l.get("lote") or "", size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(l.get("fecha_vencimiento_cl") or "S/F", size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(_n(l.get("unidades")), size=12, weight=ft.FontWeight.W_700, color=UI["texto"])),
                ft.DataCell(ft.Text(str(l.get("observacion") or "")[:40], size=12, color=UI["texto_2"], tooltip=l.get("observacion"))),
                ft.DataCell(ft.Row([
                    ui_boton("Liberar", _ic("LOCK_OPEN_ROUNDED", "CHECK_ROUNDED"), lambda e, x=l: self._resolver(x, "LIBERAR"), "secundario"),
                    ui_boton("Merma", ft.Icons.DELETE_SWEEP_OUTLINED, lambda e, x=l: self._resolver(x, "MERMA"), "texto"),
                ], spacing=4, tight=True)),
            ]))
        un = sum(int(l.get("unidades") or 0) for l in self.lineas)
        self.lbl_reac.value = (f"{len(self.lineas)} producto(s) · {_n(un)} UN esperando reacondicionamiento."
                               if self.lineas else "Nada pendiente de reacondicionar.")
        self.t_reac.rows = rows

    # ------------------------------------------------------------------
    def _resolver(self, l: dict, resultado: str):
        txt = ("Queda disponible en ZONA-REACOND con LPN " + f"{l.get('codigo')}-R. Ubíquelo con Almacenamiento."
               if resultado == "LIBERAR" else "Pasa a ZONA-MERMA y sale del stock disponible.")

        def ok(e=None):
            self._cerrar_dialogo()
            try:
                self._rpc("wms_dev_reacond_resolver", {"p_linea_id": l["id"], "p_resultado": resultado, "p_usuario": self._usuario()})
            except Exception as ex:
                self._notificar(f"No se pudo: {_error(ex)}", "#B91C1C")
                return
            self._notificar(f"{l.get('sku')} · {_n(l.get('unidades'))} UN " + ("liberadas." if resultado == "LIBERAR" else "a merma."),
                            "#047857")
            self.refrescar()

        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], modal=True,
            title=ft.Text("Liberar reacondicionado" if resultado == "LIBERAR" else "Mandar a merma", color=UI["texto"]),
            content=ft.Text(f"{l.get('codigo')} · {l.get('sku')} {l.get('descripcion') or ''} · lote {l.get('lote')} · "
                            f"{_n(l.get('unidades'))} UN.\n\n{txt}", size=13, color=UI["texto"]),
            actions=[ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"),
                     ui_boton("Liberar" if resultado == "LIBERAR" else "Mandar a merma", None, ok,
                              "primario" if resultado == "LIBERAR" else "peligro")],
            actions_alignment=ft.MainAxisAlignment.END))

    def _detalle(self, id_dev):
        try:
            d = dict(self._rpc("wms_dev_detalle", {"p_id": id_dev}) or {})
        except Exception as ex:
            self._notificar(f"No se pudo leer la devolución: {_error(ex)}", "#B91C1C")
            return
        r = d.get("resumen") or {}
        est = str(d.get("estado") or "")

        def dato(titulo, valor):
            return ft.Column([ft.Text(titulo, size=11, color=UI["texto_2"]),
                              ft.Text(str(valor or "—"), size=13, weight=ft.FontWeight.W_600, color=UI["texto"])],
                             spacing=0, tight=True, col={"xs": 6, "md": 3})

        t_lin = ft.DataTable(columns=[ft.DataColumn(ft.Text(c, size=11.5, weight=ft.FontWeight.W_600, color=UI["texto_2"]))
                                      for c in ("SKU", "Descripción", "Lote", "Vence", "UN", "Clase", "Estado", "Ubicación / LPN",
                                                "Trazabilidad", "Observación")], rows=[])
        for l in d.get("lineas") or []:
            alertas = []
            if l.get("en_despacho") is False:
                alertas.append("no venía en la OV")
            if l.get("lote_coincide") is False:
                alertas.append("lote distinto")
            t_lin.rows.append(ft.DataRow(cells=[
                ft.DataCell(ft.Text(l.get("sku") or "", size=12, weight=ft.FontWeight.W_600, color=UI["texto"])),
                ft.DataCell(ft.Text(str(l.get("descripcion") or "")[:32], size=12, color=UI["texto_2"], tooltip=l.get("descripcion"))),
                ft.DataCell(ft.Text(l.get("lote") or "", size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(l.get("fecha_vencimiento_cl") or "S/F", size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(_n(l.get("unidades")), size=12, weight=ft.FontWeight.W_700, color=UI["texto"])),
                ft.DataCell(self._chip(str(l.get("clase")), COLOR_CLASE.get(str(l.get("clase")), UI["texto_2"]))),
                ft.DataCell(ft.Text(ESTADO_LINEA.get(str(l.get("estado")), l.get("estado") or ""), size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(f"{l.get('ubicacion')} · {l.get('lpn')}", size=12, color=UI["texto_2"])),
                ft.DataCell(ft.Row([ft.Icon(ft.Icons.WARNING_AMBER_ROUNDED, size=15, color=UI["alerta"]),
                                    ft.Text(", ".join(alertas), size=12, color=UI["alerta"])], spacing=4, tight=True)
                            if alertas else ft.Text("OK" if l.get("en_despacho") else "Sin documento", size=12, color=UI["texto_2"])),
                ft.DataCell(ft.Text(str(l.get("observacion") or "")[:40], size=12, color=UI["texto_2"], tooltip=l.get("observacion"))),
            ]))

        dd_nc = ft.Dropdown(label="Nota de crédito", dense=True, width=230, value=d.get("nc_estado") or "PENDIENTE",
                            bgcolor=UI["input"], border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]),
                            options=[ft.DropdownOption(key=k, text=t) for k, t in NC.items()])
        txt_nc = self._campo("N° nota de crédito", d.get("nc_numero") or "", 180)

        def guardar_nc(e=None):
            try:
                self._rpc("wms_dev_marcar_nc", {"p_devolucion_id": id_dev, "p_estado": dd_nc.value, "p_numero": txt_nc.value,
                                                "p_usuario": self._usuario()})
            except Exception as ex:
                self._notificar(f"No se guardó: {_error(ex)}", "#B91C1C")
                return
            self._notificar("Nota de crédito actualizada.", "#047857")
            self._cerrar_dialogo()
            self.refrescar()

        def excel_uno(e=None):
            try:
                lineas = [dict(l, codigo=d.get("codigo"), numero_factura=d.get("numero_factura"), numero_ov=d.get("numero_ov"),
                               cliente=d.get("cliente"), estado_devolucion=d.get("estado")) for l in (d.get("lineas") or [])]
                cab = dict(d, **{k: r.get(k) for k in ("unidades", "unidades_a", "unidades_b", "unidades_c", "alertas")})
                os.makedirs("reportes_recepcion", exist_ok=True)
                ruta = os.path.join("reportes_recepcion", f"Devolucion_{d.get('codigo')}.xlsx")
                excel_devoluciones([cab], lineas, ruta, str(d.get("codigo") or ""))
                descargar_o_abrir_archivo(self.page, ruta)
            except Exception as ex:
                self._notificar(f"Error generando el Excel: {_error(ex)}", "#B91C1C")

        acciones = [ui_boton("Cerrar", None, self._cerrar_dialogo, "texto"),
                    ui_boton("Excel", ft.Icons.DOWNLOAD_ROUNDED, excel_uno, "secundario")]
        if est == "EN_RECEPCION":
            acciones.insert(1, ui_boton("Anular", ft.Icons.BLOCK_ROUNDED, lambda e: self._anular(d), "peligro"))
        contenido = [
            ft.Row([self._chip(TEXTO_ESTADO.get(est, est), COLOR_ESTADO.get(est, UI["texto_2"])),
                    ft.Text(f"{ORIGEN.get(str(d.get('origen')), d.get('origen'))} · {MOTIVO.get(str(d.get('motivo')), d.get('motivo'))}",
                            size=12.5, color=UI["texto_2"])], spacing=10),
            ft.ResponsiveRow([
                dato("Cliente", d.get("cliente")), dato("Documento escaneado", d.get("documento")),
                dato("Factura", d.get("numero_factura")), dato("OV", d.get("numero_ov")),
                dato("Transportista", d.get("transportista")), dato("Patente", d.get("patente")),
                dato("Abierta", f"{fecha(d.get('creado_en'), True)} · {d.get('creado_por') or ''}"),
                dato("Cerrada", f"{fecha(d.get('cerrado_en'), True)} · {d.get('cerrado_por') or ''}" if d.get("cerrado_en") else None),
            ], spacing=10, run_spacing=8),
            *([ft.Text(f"Observación: {d.get('observacion')}", size=12, color=UI["texto_2"])] if d.get("observacion") else []),
            *([ft.Text(f"Anulada: {d.get('anulado_motivo')}", size=12, color=UI["peligro"])] if d.get("anulado_motivo") else []),
            ft.Text(f"{_n(r.get('unidades'))} UN recibidas · A {_n(r.get('unidades_a'))} · B {_n(r.get('unidades_b'))} · "
                    f"C {_n(r.get('unidades_c'))}", size=14, weight=ft.FontWeight.W_700, color=UI["texto"]),
            ft.Container(content=ft.Row([t_lin], scroll=ft.ScrollMode.AUTO), border=ft.Border.all(1, UI["borde"]), border_radius=8),
        ]
        if est == "CERRADA":
            contenido += [
                ft.Divider(height=1, color=UI["borde"]),
                ft.Text("Nota de crédito", size=13, weight=ft.FontWeight.W_600, color=UI["texto"]),
                ft.Row([dd_nc, txt_nc, ui_boton("Guardar", ft.Icons.SAVE_ROUNDED, guardar_nc)], spacing=10, wrap=True,
                       vertical_alignment=ft.CrossAxisAlignment.CENTER),
                ft.Text(("Correo a facturación: " + {"ENVIADO": f"enviado a {d.get('aviso_enviado_a') or ''}",
                                                     "ERROR": f"error ({d.get('aviso_error') or ''})",
                                                     "PENDIENTE": "en cola", "ENVIANDO": "enviando"}.get(str(d.get("aviso_estado")), "—")),
                        size=11.5, color=UI["texto_2"]),
            ]
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], modal=True,
            title=ft.Text(f"{d.get('codigo')} · {d.get('cliente') or 'cliente sin identificar'}", size=18,
                          weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=900, height=560, content=ft.Column(contenido, spacing=10, scroll=ft.ScrollMode.AUTO)),
            actions=acciones, actions_alignment=ft.MainAxisAlignment.END))

    def _anular(self, d: dict):
        txt = self._campo("Motivo de la anulación", "", 420)
        lbl = ft.Text("", size=12, color=UI["peligro"])

        def ok(e=None):
            try:
                self._rpc("wms_dev_anular", {"p_devolucion_id": d["id"], "p_motivo": txt.value, "p_usuario": self._usuario()})
            except Exception as ex:
                lbl.value = _error(ex)
                self._update()
                return
            self._cerrar_dialogo()
            self._notificar(f"{d.get('codigo')} anulada: lo recibido salió de ZONA-DEV.", "#047857")
            self.refrescar()

        self._cerrar_dialogo()
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], modal=True, title=ft.Text(f"Anular {d.get('codigo')}", color=UI["texto"]),
            content=ft.Column([ft.Text("Todo lo recibido sale de ZONA-DEV (queda en el kardex). Úselo solo si la devolución "
                                       "se abrió por error.", size=12.5, color=UI["texto_2"]), txt, lbl], tight=True, spacing=10),
            actions=[ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton("Anular", None, ok, "peligro")],
            actions_alignment=ft.MainAxisAlignment.END))

    # ------------------------------------------------------------------
    def _lineas_periodo(self):
        d, h = self._rango()
        return list(self._rpc("wms_dev_lineas", {"p_bodega": self._bodega(), "p_desde": d.isoformat(), "p_hasta": h.isoformat()}) or []), d, h

    def _excel(self, e=None):
        try:
            lineas, d, h = self._lineas_periodo()
            os.makedirs("reportes_recepcion", exist_ok=True)
            ruta = os.path.join("reportes_recepcion", f"Devoluciones_{d:%Y%m%d}_{h:%Y%m%d}.xlsx")
            codigos = {a.get("codigo") for a in self._filtradas()}
            excel_devoluciones(self._filtradas(), [l for l in lineas if l.get("codigo") in codigos], ruta,
                               f"({d:%d-%m-%Y} a {h:%d-%m-%Y})")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"Error generando el Excel: {_error(ex)}", "#B91C1C")

    def _csv(self, e=None):
        try:
            lineas, d, h = self._lineas_periodo()
            os.makedirs("reportes_recepcion", exist_ok=True)
            ruta = os.path.join("reportes_recepcion", f"Devoluciones_NetSuite_{d:%Y%m%d}_{h:%Y%m%d}.csv")
            csv_netsuite(lineas, ruta)
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"Error generando el CSV: {_error(ex)}", "#B91C1C")

    def _dialogo_destinatarios(self, e=None):
        txt_correo = self._campo("Correo", "", 260)
        txt_nombre = self._campo("Nombre (opcional)", "", 200)
        col = ft.Column(spacing=6, tight=True)

        def cargar():
            try:
                filas = supabase.table("wms_destinatarios_reportes").select("*").eq("tipo", "DEVOLUCIONES").order("correo").execute().data or []
            except Exception as ex:
                self._notificar(f"No se pudieron leer los destinatarios: {_error(ex)}", "#B91C1C")
                filas = []
            col.controls = []
            for f in filas:
                sw = ft.Switch(value=bool(f.get("activo")), active_color=UI["acento"])

                def cambiar(ev, i=f["id"], sw=sw):
                    try:
                        supabase.table("wms_destinatarios_reportes").update({"activo": bool(sw.value)}).eq("id", i).execute()
                    except Exception as ex:
                        self._notificar(f"No se pudo cambiar: {_error(ex)}", "#B91C1C")
                sw.on_change = cambiar

                def quitar(ev, i=f["id"]):
                    try:
                        supabase.table("wms_destinatarios_reportes").delete().eq("id", i).execute()
                    except Exception as ex:
                        self._notificar(f"No se pudo quitar: {_error(ex)}", "#B91C1C")
                    cargar()
                    self._update()
                col.controls.append(ft.Container(
                    padding=ft.Padding.symmetric(horizontal=10, vertical=4), bgcolor=UI["card_alt"], border_radius=6,
                    content=ft.Row([sw, ft.Text(f.get("correo"), size=12.5, color=UI["texto"], expand=True),
                                    ft.Text(f.get("nombre") or "", size=12, color=UI["texto_2"]),
                                    ft.IconButton(ft.Icons.DELETE_OUTLINE_ROUNDED, icon_color=UI["peligro"], icon_size=18,
                                                  on_click=quitar)],
                                   vertical_alignment=ft.CrossAxisAlignment.CENTER)))
            if not filas:
                col.controls = [ft.Text("Sin destinatarios: los avisos quedan en cola hasta que agregue uno.", size=12, color=UI["alerta"])]

        def agregar(ev=None):
            correo = str(txt_correo.value or "").strip().lower()
            if not re.match(r"^[^@\s]+@[^@\s]+\.[^@\s]+$", correo):
                self._notificar("Correo no válido.", "#D97706")
                return
            try:
                supabase.table("wms_destinatarios_reportes").upsert(
                    {"tipo": "DEVOLUCIONES", "correo": correo, "nombre": str(txt_nombre.value or "").strip() or None, "activo": True},
                    on_conflict="tipo,correo").execute()
            except Exception as ex:
                self._notificar(f"No se pudo agregar: {_error(ex)}", "#B91C1C")
                return
            txt_correo.value, txt_nombre.value = "", ""
            cargar()
            self._update()

        cargar()
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], modal=True, title=ft.Text("Correo a facturación", color=UI["texto"]),
            content=ft.Container(width=620, content=ft.Column([
                ft.Text("Al cerrar cada devolución se envía un correo con el Excel a estas personas, para emitir la nota de crédito. "
                        "Lo envía el programa del PC en segundo plano (mismo correo de los reportes de recepción).",
                        size=12, color=UI["texto_2"]),
                ft.Row([txt_correo, txt_nombre, ui_boton("Agregar", ft.Icons.PERSON_ADD_ALT_1_ROUNDED, agregar)], spacing=10, wrap=True),
                col,
            ], spacing=10, tight=True, scroll=ft.ScrollMode.AUTO)),
            actions=[ui_boton("Cerrar", None, self._cerrar_dialogo, "texto")],
            actions_alignment=ft.MainAxisAlignment.END))
