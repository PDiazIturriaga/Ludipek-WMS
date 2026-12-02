"""
LUDIPEK WMS · PERÚ (script 80). Portal propio del PC para los usuarios con bodega 'Bodega Peru':
solo se ve el Inventario Perú, con datos en el esquema "peru" (separado de Chile).
  1. Productos y ubicaciones: productos desde NetSuite (o Excel), unidades por caja, ubicaciones (generador o Excel)
     y etiquetas PDF de ubicaciones y productos.
  2. Preparación: crear el inventario, generar las tareas (una por ubicación), foto de NetSuite y asignar pasillos.
  3. Avance en vivo.
  4. Conciliación y cierre: físico vs NetSuite, reconteo dirigido por SKU, Excel, CSV de ajuste para NetSuite
     y carga del físico como stock inicial del WMS Perú.
"""
import csv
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

BODEGA_PERU = "Bodega Peru"
TIPOS = [("ALTURA", "Altura"), ("PICKING", "Picking"), ("PISO", "Piso")]


def _ic(*nombres):
    for n in nombres:
        v = getattr(ft.Icons, n, None)
        if v is not None:
            return v
    return ft.Icons.CIRCLE_OUTLINED


def _error(ex) -> str:
    t = str(getattr(ex, "message", None) or ex)
    return t.split("WMS:", 1)[1].strip() if "WMS:" in t else t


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


def _hora(v) -> str:
    t = str(v or "")
    return t[11:16] if len(t) >= 16 else t


def es_bodega_peru(bodega: str) -> bool:
    return "PERU" in str(bodega or "").upper().replace("Ú", "U")


class InventarioPeruModulo:
    def __init__(self, page: ft.Page):
        self.page = page
        self.eventos, self.evento, self.tablero, self.conciliacion = [], None, {}, {}
        self.maestra, self.ubicaciones, self.usuarios = [], [], []
        self._sub = 0
        self._vivo = False
        self._hilo = None

        def campo(label, valor="", ancho=150):
            return ft.TextField(label=label, value=valor, dense=True, width=ancho, bgcolor=UI["input"], border_color=UI["borde"],
                                text_style=ft.TextStyle(size=12, color=UI["texto"]))

        def dd(label, ancho=240, on_change=None):
            d = ft.Dropdown(label=label, dense=True, width=ancho, bgcolor=UI["input"], border_color=UI["borde"],
                            focused_border_color=UI["acento"], text_style=ft.TextStyle(size=12, color=UI["texto"]), border_radius=6)
            if on_change:
                d.on_change = on_change
                d.on_select = on_change
            return d

        def tabla(cols, numericas=()):
            return ft.DataTable(columns=[ft.DataColumn(ft.Text(c, size=12, weight=ft.FontWeight.W_600, color=UI["texto"]),
                                                       numeric=i in numericas) for i, c in enumerate(cols)], rows=[])
        self._tabla, self._campo, self._dd = tabla, campo, dd

        # ---------------- 1. Productos y ubicaciones
        self.txt_buscar_sku = campo("Buscar producto", "", 260)
        self.txt_buscar_sku.on_change = lambda e: self._pintar_maestra()
        self.lbl_maestra = ft.Text("", size=12, color=UI["texto_2"])
        self.t_maestra = tabla(["SKU", "Descripción", "Código de barras", "Caja (UN)", ""], numericas=(3,))
        self.txt_pasillos = campo("Pasillos (ej. A, B, C)", "", 200)
        self.txt_columnas = campo("Columnas por pasillo", "10", 150)
        self.txt_niveles = campo("Niveles", "4", 90)
        self.txt_nivel_pick = campo("Nivel de picking", "1", 120)
        self.lbl_ubic = ft.Text("", size=12, color=UI["texto_2"])
        self.t_ubic = tabla(["Pasillo", "Altura", "Picking", "Piso", "Total", ""], numericas=(1, 2, 3, 4))
        self.vista_maestros = ft.Column([
            ui_tarjeta(ft.Column([
                ft.Row([self.txt_buscar_sku, self.lbl_maestra], spacing=12, wrap=True,
                       vertical_alignment=ft.CrossAxisAlignment.CENTER),
                ui_tabla(self.t_maestra, 380, encabezado_fijo=True),
            ], spacing=10), titulo="Productos de Perú", icono=_ic("INVENTORY_2_OUTLINED", "CATEGORY_OUTLINED"),
                subtitulo="Vienen de NetSuite (subsidiaria Perú). Revise las unidades por caja: el celular cuenta cajas + unidades sueltas.",
                acciones=[ui_boton("Traer de NetSuite", _ic("CLOUD_DOWNLOAD_ROUNDED", "CLOUD_ROUNDED"), self._maestra_netsuite),
                          ui_boton("Importar Excel", ft.Icons.UPLOAD_FILE_ROUNDED, lambda e: self._importar_excel("MAESTRA"), "secundario"),
                          ui_boton("Etiquetas de productos", _ic("QR_CODE_2_ROUNDED", "QR_CODE_ROUNDED"), self._etiquetas_productos, "secundario")]),
            ui_tarjeta(ft.Column([
                ft.Text("Formato de ubicación: PASILLO-COLUMNA-NIVEL (A-01-01). El nivel de picking queda como Picking; el resto como Altura. "
                        "Zonas de piso u otras: cárguelas con Excel (columnas codigo, tipo, pasillo).", size=12, color=UI["texto_2"]),
                ft.Row([self.txt_pasillos, self.txt_columnas, self.txt_niveles, self.txt_nivel_pick,
                        ui_boton("Crear ubicaciones", ft.Icons.ADD_LOCATION_ALT_ROUNDED, self._generar_ubicaciones)], spacing=10, wrap=True),
                self.lbl_ubic,
                ui_tabla(self.t_ubic, 300),
            ], spacing=10), titulo="Ubicaciones de Perú", icono=_ic("GRID_VIEW_ROUNDED", "VIEW_COLUMN_OUTLINED"),
                acciones=[ui_boton("Importar Excel", ft.Icons.UPLOAD_FILE_ROUNDED, lambda e: self._importar_excel("UBICACIONES"), "secundario"),
                          ui_boton("Etiquetas de ubicaciones", _ic("QR_CODE_2_ROUNDED", "QR_CODE_ROUNDED"),
                                   lambda e: self._etiquetas_ubicaciones(None), "secundario"),
                          ui_boton("Carteles INVENTARIADO", _ic("VERIFIED_ROUNDED", "TASK_ALT_ROUNDED"),
                                   lambda e: self._carteles_preimpresos(None), "secundario")]),
        ], spacing=12)

        # ---------------- 2. Preparación
        self.dd_evento = dd("Inventario", 360, self._cambiar_evento)
        self.lbl_evento = ft.Text("", size=12, color=UI["texto_2"])
        self.lbl_pasos = ft.Column(spacing=6)
        self.btn_iniciar = ui_boton("Generar tareas de conteo", ft.Icons.PLAYLIST_ADD_CHECK_ROUNDED, self._iniciar)
        self.btn_foto = ui_boton("Fotografiar NetSuite", _ic("CLOUD_DOWNLOAD_ROUNDED", "CLOUD_ROUNDED"), self._foto_ns, "secundario")
        self.t_asig = tabla(["Pasillo", "Tipo", "Ubicaciones", "Pendientes", "Asignado a", ""], numericas=(2, 3))
        self.dd_asig_usuario = dd("Asignar a", 240)
        self.dd_asig_tipo = dd("Tipo", 200)
        self.dd_asig_tipo.options = [ft.DropdownOption(key="TODOS", text="Altura + Picking + Piso")] + \
            [ft.DropdownOption(key=k, text=t) for k, t in TIPOS]
        self.dd_asig_tipo.value = "TODOS"
        self.txt_asig_pasillos = campo("Pasillos (ej. A, B)", "", 200)
        self.vista_prep = ft.Column([
            ui_tarjeta(ft.Column([self.lbl_pasos,
                                  ft.Row([self.btn_iniciar, self.btn_foto,
                                          ui_boton("Anular inventario", ft.Icons.BLOCK_ROUNDED, self._anular, "texto")], spacing=10, wrap=True)],
                                 spacing=12),
                       titulo="Pasos", icono=_ic("CHECKLIST_ROUNDED", "LIST_ALT_ROUNDED"),
                       subtitulo="1) Productos y ubicaciones listos y etiquetados · 2) Generar tareas · 3) Foto NetSuite · 4) Asignar · 5) Contar"),
            ui_tarjeta(ft.Column([
                ft.Row([self.txt_asig_pasillos, self.dd_asig_tipo, self.dd_asig_usuario,
                        ui_boton("Asignar", ft.Icons.PERSON_ADD_ALT_1_ROUNDED, self._asignar_masivo)], spacing=10, wrap=True),
                ui_tabla(self.t_asig, 420, encabezado_fijo=True)], spacing=12),
                titulo="Asignación por pasillo", icono=_ic("ASSIGNMENT_IND_ROUNDED", "PERSON_ROUNDED"),
                subtitulo="Cada pasillo y tipo lo cuenta un solo usuario. Se puede reasignar durante el conteo."),
        ], spacing=12)

        # ---------------- 3. Avance en vivo
        self.k_av, self.k_pend, self.k_rec, self.k_nuevos = (ft.Text("—") for _ in range(4))
        self.d_av, self.d_pend, self.d_rec, self.d_nuevos = (ft.Text("", size=11, color=UI["texto_2"]) for _ in range(4))
        self.barra = ft.ProgressBar(value=0, color=UI["acento"], bgcolor=UI["card_alt"], height=10)
        self.sw_vivo = ft.Switch(label="En vivo (cada 10 s)", value=True, active_color=UI["acento"])
        self.sw_vivo.on_change = lambda e: self._set_vivo(bool(self.sw_vivo.value))
        self.lbl_hora = ft.Text("", size=11, color=UI["texto_2"])
        self.t_usr = tabla(["Usuario", "Pasillos", "Asignadas", "Contadas", "Faltan", "Avance", "Reconteos", "Vacías", "Ritmo (ubic/h)",
                            "Último"], numericas=(2, 3, 4, 6, 7, 8))
        self.t_pas = tabla(["Pasillo", "Tipo", "Asignado", "Total", "Faltan", "En reconteo", "Contadas", "Avance"], numericas=(3, 4, 5, 6))
        self.t_rec = tabla(["ID conteo", "Ubicación", "Ronda", "Motivo", "Ya contaron", "Asignado a"])
        self.t_ult = tabla(["ID conteo", "Hora", "Ubicación", "Tipo", "Ronda", "Usuario", "SKU", "Unidades", "Resultado"], numericas=(4, 6, 7))
        self.vista_vivo = ft.Column([
            ft.Row([self.sw_vivo, self.lbl_hora], spacing=12),
            ft.ResponsiveRow([
                ui_kpi(self.k_av, "Avance", _ic("DONUT_LARGE_ROUNDED", "PIE_CHART_OUTLINE"), UI["acento"], self.d_av),
                ui_kpi(self.k_pend, "Ubicaciones por contar", _ic("PENDING_ACTIONS_ROUNDED", "HOURGLASS_EMPTY_ROUNDED"), UI["texto_2"], self.d_pend),
                ui_kpi(self.k_rec, "En reconteo", _ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), UI["alerta"], self.d_rec),
                ui_kpi(self.k_nuevos, "SKU fuera de la maestra", _ic("NEW_RELEASES_ROUNDED", "FIBER_NEW_ROUNDED"), UI["peligro"], self.d_nuevos),
            ], spacing=12, run_spacing=12),
            self.barra,
            ui_tarjeta(ui_tabla(self.t_usr, 300), titulo="Avance por usuario", icono=_ic("GROUPS_ROUNDED", "PEOPLE_ROUNDED")),
            ft.ResponsiveRow([
                ui_tarjeta(ui_tabla(self.t_pas, 360, encabezado_fijo=True), titulo="Avance por pasillo",
                           icono=_ic("VIEW_COLUMN_OUTLINED", "GRID_VIEW_ROUNDED"), col={"xs": 12, "xl": 7}),
                ui_tarjeta(ui_tabla(self.t_rec, 360, encabezado_fijo=True), titulo="Reconteos pendientes",
                           icono=_ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), col={"xs": 12, "xl": 5}),
            ], spacing=12, run_spacing=12),
            ui_tarjeta(ui_tabla(self.t_ult, 460, encabezado_fijo=True), titulo="Conteos en vivo",
                       subtitulo="Últimos 300. Clic en una fila para ver lo contado en esa ubicación.",
                       icono=_ic("TABLE_ROWS_ROUNDED", "LIST_ROUNDED")),
        ], spacing=12)

        # ---------------- 4. Conciliación y cierre
        self.k_exact, self.k_fis, self.k_dif, self.k_valor, self.k_zg = (ft.Text("—") for _ in range(5))
        self.d_exact, self.d_fis, self.d_dif, self.d_valor, self.d_zg = (ft.Text("", size=11, color=UI["texto_2"]) for _ in range(5))
        self.zona_gris = []
        self.t_zg = tabla(["SKU", "Descripción", "Lote", "Cantidad", "Documento", "Cliente", "Origen", ""], numericas=(3,))
        self.lbl_zg = ft.Text("", size=12, color=UI["texto_2"])
        self.dd_filtro = dd("Mostrar", 240, lambda e: self._pintar_conciliacion())
        self.dd_filtro.options = [ft.DropdownOption(key=k, text=t) for k, t in (
            ("DIF", "Solo con diferencia"), ("TODO", "Todo"), ("FALTANTE", "Faltantes"), ("SOBRANTE", "Sobrantes"),
            ("NO ENCONTRADO", "No encontrados"), ("NO ESTÁ EN NETSUITE", "No están en NetSuite"),
            ("OK CON ZONA GRIS", "Cuadran con zona gris"))]
        self.dd_filtro.value = "DIF"
        self.t_conc = tabla(["SKU", "Descripción", "Lote", "Físico", "Zona gris", "NetSuite", "Dif.", "Valor dif.", "Dónde se contó",
                             "Documentos", "Clasificación"], numericas=(3, 4, 5, 6, 7))
        self.chk_stock = ft.Checkbox(value=True, label="Al cerrar, dejar el físico como stock inicial del WMS Perú",
                                     label_style=ft.TextStyle(size=12, color=UI["texto"]))
        self.vista_conc = ft.Column([
            ft.ResponsiveRow([
                ui_kpi(self.k_exact, "Exactitud SKU-lote vs NetSuite", _ic("GPS_FIXED_ROUNDED", "MY_LOCATION_ROUNDED"), UI["acento"], self.d_exact),
                ui_kpi(self.k_fis, "Unidades contadas", _ic("INVENTORY_ROUNDED", "INVENTORY_2_OUTLINED"), UI["exito"], self.d_fis),
                ui_kpi(self.k_dif, "Diferencia en unidades", _ic("COMPARE_ARROWS_ROUNDED", "COMPARE_ROUNDED"), UI["alerta"], self.d_dif),
                ui_kpi(self.k_valor, "Diferencia valorizada", _ic("ATTACH_MONEY_ROUNDED", "PAID_OUTLINED"), UI["peligro"], self.d_valor),
                ui_kpi(self.k_zg, "Zona gris aplicada (UN)", _ic("RECEIPT_LONG_ROUNDED", "DESCRIPTION_OUTLINED"), "#A78BFA", self.d_zg),
            ], spacing=12, run_spacing=12),
            ui_tarjeta(ft.Column([
                ft.Row([ui_boton("Generar reconteos de las diferencias", ft.Icons.REPLAY_ROUNDED, self._reconteos),
                        ui_boton("Excel completo", ft.Icons.DOWNLOAD_ROUNDED, self._excel, "secundario"),
                        ui_boton("CSV de ajuste NetSuite", _ic("UPLOAD_FILE_ROUNDED", "FILE_UPLOAD_ROUNDED"), self._csv_ns, "secundario")],
                       spacing=10, wrap=True),
                ft.Row([self.chk_stock, ui_boton("Cerrar inventario", ft.Icons.LOCK_OUTLINE_ROUNDED, self._cerrar, "peligro")],
                       spacing=10, wrap=True),
            ], spacing=10), titulo="Cierre", icono=_ic("TASK_ALT_ROUNDED", "DONE_ALL_ROUNDED"),
                subtitulo="Reconteo dirigido: cada SKU con diferencia se recuenta en todas las ubicaciones donde apareció, por otro usuario. "
                          "Vale el último conteo de cada ubicación."),
            ui_tarjeta(ft.Column([self.lbl_zg, ui_tabla(self.t_zg, 260, encabezado_fijo=True)], spacing=10),
                       titulo="Zona gris: facturado sin pickear (no se cuenta, se sustenta con OV / factura)",
                       icono=_ic("RECEIPT_LONG_ROUNDED", "DESCRIPTION_OUTLINED"),
                       subtitulo="Suma al físico en la conciliación: diferencia = físico + zona gris − NetSuite. Sin lote se reparte entre los "
                                 "lotes faltantes de ese SKU. No genera ajuste en NetSuite.",
                       acciones=[ui_boton("Traer de NetSuite", _ic("CLOUD_DOWNLOAD_ROUNDED", "CLOUD_ROUNDED"), self._zg_netsuite),
                                 ui_boton("Importar Excel", ft.Icons.UPLOAD_FILE_ROUNDED, lambda e: self._importar_excel("ZONA_GRIS"), "secundario"),
                                 ui_boton("Agregar", ft.Icons.ADD_ROUNDED, self._zg_agregar, "secundario")]),
            ui_tarjeta(ft.Column([self.dd_filtro, ui_tabla(self.t_conc, 480, encabezado_fijo=True)], spacing=10),
                       titulo="Conciliación por SKU y lote: físico + zona gris vs NetSuite", icono=_ic("COMPARE_ARROWS_ROUNDED", "COMPARE_ROUNDED")),
        ], spacing=12)

        self.cab_evento = ui_tarjeta(
            ft.Row([self.dd_evento, self.lbl_evento], spacing=14, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
            titulo="Inventario Perú", icono=_ic("INVENTORY_ROUNDED", "INVENTORY_2_OUTLINED"),
            subtitulo="Datos de Perú en su propio esquema (separado de Chile) · conteo ciego en el celular",
            acciones=[ui_boton("Actualizar", ft.Icons.SYNC_ROUNDED, lambda e: self.refrescar(), "texto"),
                      ui_boton("Nuevo inventario", ft.Icons.ADD_ROUNDED, self._nuevo, "secundario")])
        self.contenedor = ft.Container(content=self.vista_maestros)
        self.col_cab = ft.Container(content=self.cab_evento, visible=False)
        self.vista = ft.Container(padding=ft.Padding.only(left=16, top=14, right=16, bottom=16), bgcolor=UI["bg"], expand=True,
                                  content=ft.Column([self.col_cab, self.contenedor], spacing=12, scroll=ft.ScrollMode.AUTO, expand=True))

    # ================================================================== utilidades
    def _usuario(self):
        return str(getattr(self.page, "usuario_login", None) or getattr(self.page, "usuario_actual", None) or "PC").upper()

    def _rpc(self, nombre, params=None):
        return supabase.rpc(nombre, params or {}).execute().data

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

    def _dialogo(self, titulo, contenido, acciones, ancho=520, alto=None):
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=ft.Text(titulo, size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content_text_style=ft.TextStyle(color=UI["texto"], size=13),
            content=ft.Container(width=ancho, height=alto, content=contenido), actions=acciones,
            actions_alignment=ft.MainAxisAlignment.END))

    def _confirmar(self, titulo, texto, al_aceptar, etiqueta="Aceptar", tipo="primario"):
        def ok(e):
            self._cerrar_dialogo()
            al_aceptar()
        self._dialogo(titulo, ft.Text(texto, size=13, color=UI["texto_2"]),
                      [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton(etiqueta, None, ok, tipo)], 480)

    @property
    def _inv(self):
        return (self.evento or {}).get("id")

    def _descargar(self, ruta):
        descargar_o_abrir_archivo(self.page, ruta)

    # ================================================================== navegación
    def sel_sub(self, idx: int):
        self._sub = idx if idx in (0, 1, 2, 3) else 0
        self.contenedor.content = [self.vista_maestros, self.vista_prep, self.vista_vivo, self.vista_conc][self._sub]
        self.col_cab.visible = self._sub != 0
        self.refrescar()
        self._set_vivo(self._sub == 2 and bool(self.sw_vivo.value))

    def refrescar(self, e=None):
        if self._sub == 0:
            self._cargar_maestros()
        else:
            self._cargar_eventos()
            if self._sub == 1:
                self._cargar_prep()
            elif self._sub == 2:
                self._cargar_tablero()
            else:
                self._cargar_conciliacion()
        self._update()

    def _set_vivo(self, activo):
        self._vivo = activo
        if activo and (self._hilo is None or not self._hilo.is_alive()):
            def bucle():
                while self._vivo:
                    time.sleep(10)
                    if self._vivo and self._sub == 2:
                        try:
                            self._cargar_tablero()
                            self._update()
                        except Exception:
                            pass
            self._hilo = threading.Thread(target=bucle, daemon=True)
            self._hilo.start()

    # ================================================================== 1. productos y ubicaciones
    def _cargar_maestros(self):
        try:
            self.maestra = list(self._rpc("pe_maestra_lista") or [])
            self.ubicaciones = list(self._rpc("pe_ubicaciones_lista") or [])
        except Exception as ex:
            self._notificar(f"No se pudo leer Perú: {_error(ex)} (¿ejecutó el script 80?)", "#B91C1C")
            return
        self._pintar_maestra()
        self._pintar_ubicaciones()

    def _pintar_maestra(self):
        q = str(self.txt_buscar_sku.value or "").strip().upper()
        filas = [m for m in self.maestra if not q or q in f"{m.get('sku')} {m.get('descripcion') or ''} {m.get('codigo_barras') or ''}".upper()]
        sin_caja = sum(1 for m in self.maestra if int(m.get("unidades_por_caja") or 1) == 1)
        self.lbl_maestra.value = f"{_n(len(self.maestra))} productos · {_n(sin_caja)} con caja = 1 (revise si corresponde)"
        self.t_maestra.rows = []
        for m in filas[:500]:
            self.t_maestra.rows.append(ft.DataRow(cells=[
                ft.DataCell(ft.Text(m.get("sku"), size=12, color=UI["texto"], weight=ft.FontWeight.W_600)),
                ft.DataCell(ft.Text((m.get("descripcion") or "")[:55], size=12, color=UI["texto_2"])),
                ft.DataCell(ft.Text(m.get("codigo_barras") or "—", size=12, color=UI["texto_2"])),
                ft.DataCell(ft.Text(_n(m.get("unidades_por_caja")), size=12,
                                    color=UI["alerta"] if int(m.get("unidades_por_caja") or 1) == 1 else UI["texto"])),
                ft.DataCell(ft.IconButton(ft.Icons.EDIT_OUTLINED, icon_size=16, icon_color=UI["acento"], tooltip="Editar caja / código",
                                          on_click=lambda e, x=m: self._editar_producto(x))),
            ]))
        if not self.t_maestra.rows:
            self.t_maestra.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text("Sin productos. Use «Traer de NetSuite».", size=12, color=UI["texto_2"]))]
                                   + [ft.DataCell(ft.Text("")) for _ in range(4)])]

    def _pintar_ubicaciones(self):
        activas = [u for u in self.ubicaciones if u.get("activo")]
        por = {}
        for u in activas:
            d = por.setdefault(u.get("pasillo"), {"ALTURA": 0, "PICKING": 0, "PISO": 0})
            d[u.get("tipo")] = d.get(u.get("tipo"), 0) + 1
        self.lbl_ubic.value = f"{_n(len(activas))} ubicaciones activas en {_n(len(por))} pasillos/zonas"
        self.t_ubic.rows = [ft.DataRow(cells=[
            ft.DataCell(ft.Text(p, size=12, color=UI["texto"], weight=ft.FontWeight.W_600)),
            ft.DataCell(ft.Text(_n(d["ALTURA"]), size=12, color=UI["texto"])),
            ft.DataCell(ft.Text(_n(d["PICKING"]), size=12, color=UI["texto"])),
            ft.DataCell(ft.Text(_n(d["PISO"]), size=12, color=UI["texto"])),
            ft.DataCell(ft.Text(_n(sum(d.values())), size=12, color=UI["texto"])),
            ft.DataCell(ft.Row([
                ft.IconButton(_ic("QR_CODE_2_ROUNDED", "QR_CODE_ROUNDED"), icon_size=16, icon_color=UI["acento"],
                              tooltip=f"Etiquetas del pasillo {p}", on_click=lambda e, x=p: self._etiquetas_ubicaciones(x)),
                ft.IconButton(_ic("VERIFIED_ROUNDED", "TASK_ALT_ROUNDED"), icon_size=16, icon_color=UI["exito"],
                              tooltip=f"Carteles INVENTARIADO del pasillo {p}", on_click=lambda e, x=p: self._carteles_preimpresos(x)),
            ], spacing=0, tight=True)),
        ]) for p, d in sorted(por.items())]

    def _editar_producto(self, m):
        txt_caja = self._campo("Unidades por caja", str(m.get("unidades_por_caja") or 1), 160)
        txt_ean = self._campo("Código de barras", m.get("codigo_barras") or "", 220)

        def guardar(e):
            try:
                self._rpc("pe_maestra_editar", {"p_sku": m.get("sku"), "p_unidades_por_caja": int(str(txt_caja.value or "1").strip() or 1),
                                                "p_codigo_barras": txt_ean.value})
                self._cerrar_dialogo()
                self._cargar_maestros()
                self._update()
            except ValueError:
                self._notificar("Las unidades por caja deben ser un número entero.", "#D97706")
            except Exception as ex:
                self._notificar(f"No se guardó: {_error(ex)}", "#B91C1C")
        self._dialogo(f"{m.get('sku')}", ft.Column([ft.Text(m.get("descripcion") or "", size=12, color=UI["texto_2"]),
                                                     ft.Row([txt_caja, txt_ean], spacing=10)], tight=True, spacing=10),
                      [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton("Guardar", ft.Icons.SAVE_ROUNDED, guardar)], 460)

    def _elegir_ubicaciones_ns(self, totales: dict, titulo: str, al_elegir, preseleccion=None):
        """Diálogo para marcar qué ubicaciones de NetSuite son de Perú."""
        totales = {str(u or ""): float(t or 0) for u, t in totales.items()}
        sugeridas = [u for u in totales if any(k in u.upper() for k in ("PERU", "PERÚ", "LIMA", "CALLAO"))]
        if preseleccion:
            sugeridas = [u for u in totales if u in set(preseleccion)] or sugeridas
        checks = {}
        filas = []
        for u, t in sorted(totales.items(), key=lambda kv: -kv[1]):
            chk = ft.Checkbox(value=u in sugeridas, active_color=UI["acento"], check_color="#FFFFFF")
            checks[u] = chk

            def alternar(e, chk=chk):
                chk.value = not chk.value
                self._update()
            filas.append(ft.Container(padding=ft.Padding.symmetric(horizontal=8, vertical=2), border_radius=6, ink=True,
                                      on_click=alternar, bgcolor=UI["card_alt"],
                                      content=ft.Row([chk, ft.Text(u or "(sin ubicación)", size=13, weight=ft.FontWeight.W_600,
                                                                   color=UI["texto"], expand=True),
                                                      ft.Text(f"{_n(t)} UN", size=12.5, color=UI["texto_2"])], spacing=10)))

        def ok(e):
            elegidas = [u for u, c in checks.items() if c.value]
            if not elegidas:
                self._notificar("Marque al menos una ubicación de NetSuite.", "#D97706")
                return
            self._cerrar_dialogo()
            al_elegir(elegidas)
        self._dialogo(titulo, ft.Column([ft.Text("Marque las ubicaciones de NetSuite que corresponden a Perú.", size=12, color=UI["texto_2"])]
                                        + filas, spacing=6, scroll=ft.ScrollMode.AUTO),
                      [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton("Continuar", None, ok)], 560, 380)

    def _consultar_ns(self, consultas):
        if consultar_netsuite is None:
            return None, -1
        for i, q in enumerate(consultas):
            try:
                df = consultar_netsuite(q, max_registros=100000)
            except TypeError:
                df = consultar_netsuite(q)
            except Exception:
                df = None
            if df is not None and not df.empty:
                df.columns = [str(c).lower() for c in df.columns]
                # NetSuite devuelve todo como texto: cantidades y costos a número, ubicación siempre texto
                for col in ("cantidad", "costo_unit"):
                    if col in df.columns:
                        df[col] = pd.to_numeric(df[col], errors="coerce")
                if "cantidad" in df.columns:
                    df["cantidad"] = df["cantidad"].fillna(0)
                if "ubicacion_ns" in df.columns:
                    df["ubicacion_ns"] = df["ubicacion_ns"].fillna("").astype(str).str.strip()
                return df, i
        return None, -1

    def _maestra_netsuite(self, e=None):
        self._notificar("Leyendo productos de NetSuite (puede tardar un minuto)...", "#0284C7")
        consultas = [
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
        df, _ = self._consultar_ns(consultas)
        if df is None:
            self._notificar(f"NetSuite no devolvió productos: {obtener_ultimo_error_netsuite() or 'sin datos'}", "#B91C1C")
            return
        totales = df.groupby("ubicacion_ns")["cantidad"].sum().to_dict()

        def cargar(elegidas):
            sub = df[df["ubicacion_ns"].isin(elegidas)].drop_duplicates("sku")
            filas = [{"sku": str(r.get("sku") or ""), "descripcion": str(r.get("descripcion") or "") if "descripcion" in sub.columns else "",
                      "codigo_barras": str(r.get("codigo_barras") or "") if "codigo_barras" in sub.columns else "",
                      "ns_id": str(r.get("ns_id") or "")} for _, r in sub.iterrows()]
            filas = [{k: (None if v in ("", "None", "nan") else v) for k, v in f.items()} for f in filas]
            try:
                r = self._rpc("pe_maestra_cargar", {"p_filas": filas})
                self._notificar(f"Productos de Perú actualizados: {_n(r.get('cargados'))} desde NetSuite ({_n(r.get('total'))} en total).", "#047857")
            except Exception as ex:
                self._notificar(f"No se guardaron los productos: {_error(ex)}", "#B91C1C")
            self._cargar_maestros()
            self._update()
        self._elegir_ubicaciones_ns(totales, "Productos de Perú desde NetSuite", cargar)

    def _importar_excel(self, que):
        selector = ft.FilePicker()

        async def elegir(e=None):
            try:
                archivos = await selector.pick_files(allowed_extensions=["xlsx", "xls", "csv"], allow_multiple=False)
            except TypeError:
                archivos = await selector.pick_files()
            if not archivos:
                return
            f = archivos[0]
            ruta = getattr(f, "path", None)
            if not ruta:
                self._notificar("En la versión web, suba el Excel desde el PC de escritorio o pídalo al administrador.", "#D97706")
                return
            self._procesar_excel(que, ruta)
        try:
            if selector not in self.page.services:
                self.page.services.append(selector)
        except Exception:
            try:
                self.page.overlay.append(selector)
            except Exception:
                pass
        self.page.run_task(elegir)

    def _procesar_excel(self, que, ruta):
        try:
            df = pd.read_csv(ruta, dtype=str) if ruta.lower().endswith(".csv") else pd.read_excel(ruta, dtype=str)
            df.columns = [str(c).strip().lower().replace(" ", "_") for c in df.columns]
            filas = [{k: (None if pd.isna(v) else str(v).strip()) for k, v in r.items()} for r in df.to_dict("records")]
            if que == "ZONA_GRIS":
                if not self._inv:
                    raise ValueError("primero elija el inventario")
                if "sku" not in df.columns or "cantidad" not in df.columns:
                    raise ValueError("el Excel debe tener las columnas 'sku' y 'cantidad' (y opcional lote, documento, cliente)")
                r = self._rpc("pe_inv_zona_gris_cargar", {"p_inv": self._inv, "p_filas": filas, "p_origen": "EXCEL",
                                                          "p_reemplazar": True, "p_usuario": self._usuario()})
                self._notificar(f"Zona gris: {_n(r.get('cargadas'))} líneas desde Excel ({_n(r.get('unidades'))} UN en total).", "#047857")
                self._cargar_conciliacion()
                self._update()
                return
            if que == "MAESTRA":
                if "sku" not in df.columns:
                    raise ValueError("el Excel debe tener la columna 'sku' (y opcional descripcion, codigo_barras, unidades_por_caja)")
                r = self._rpc("pe_maestra_cargar", {"p_filas": filas})
                self._notificar(f"{_n(r.get('cargados'))} productos cargados desde Excel.", "#047857")
            else:
                if "codigo" not in df.columns:
                    raise ValueError("el Excel debe tener la columna 'codigo' (y opcional tipo, pasillo)")
                r = self._rpc("pe_ubicaciones_cargar", {"p_filas": filas, "p_usuario": self._usuario()})
                self._notificar(f"{_n(r.get('cargadas'))} ubicaciones cargadas desde Excel.", "#047857")
        except Exception as ex:
            self._notificar(f"No se pudo importar: {_error(ex)}", "#B91C1C")
        self._cargar_maestros()
        self._update()

    def _generar_ubicaciones(self, e=None):
        try:
            pasillos = [p.strip().upper() for p in str(self.txt_pasillos.value or "").replace(";", ",").split(",") if p.strip()]
            cols, niv, pick = int(self.txt_columnas.value), int(self.txt_niveles.value), int(self.txt_nivel_pick.value or 1)
        except ValueError:
            self._notificar("Columnas, niveles y nivel de picking deben ser números.", "#D97706")
            return
        if not pasillos:
            self._notificar("Escriba los pasillos (ej. A, B, C).", "#D97706")
            return

        def hacer():
            try:
                r = self._rpc("pe_ubicaciones_generar", {"p_pasillos": pasillos, "p_columnas": cols, "p_niveles": niv,
                                                         "p_nivel_picking": pick, "p_usuario": self._usuario()})
                self._notificar(f"{_n(r.get('creadas'))} ubicaciones nuevas ({_n(r.get('total'))} activas en total).", "#047857")
            except Exception as ex:
                self._notificar(f"No se crearon: {_error(ex)}", "#B91C1C")
            self._cargar_maestros()
            self._update()
        self._confirmar("Crear ubicaciones", f"Pasillos {', '.join(pasillos)} · {cols} columnas · {niv} niveles "
                        f"= {len(pasillos) * cols * niv} ubicaciones (las que ya existen no se duplican).", hacer, "Crear")

    def _etiquetas_ubicaciones(self, pasillo):
        if not self.ubicaciones:
            self._cargar_maestros()
        lista = [u for u in self.ubicaciones if u.get("activo") and (pasillo is None or u.get("pasillo") == pasillo)]
        if not lista:
            self._notificar("No hay ubicaciones para imprimir.", "#D97706")
            return
        os.makedirs("reportes_recepcion", exist_ok=True)
        ruta = os.path.join("reportes_recepcion", f"Etiquetas_Ubicaciones_Peru_{pasillo or 'todas'}_{datetime.now():%Y%m%d_%H%M}.pdf")
        try:
            pdf_etiquetas_ubicaciones(sorted(lista, key=lambda u: (u.get("pasillo") or "", u.get("orden") or 0, u.get("codigo"))), ruta)
            self._notificar(f"{len(lista)} etiquetas generadas.", "#047857")
            self._descargar(ruta)
        except Exception as ex:
            self._notificar(f"No se generaron las etiquetas: {_error(ex)}", "#B91C1C")

    def _etiquetas_productos(self, e=None):
        q = str(self.txt_buscar_sku.value or "").strip().upper()
        lista = [m for m in self.maestra if m.get("activo") and
                 (not q or q in f"{m.get('sku')} {m.get('descripcion') or ''}".upper())]
        if not lista:
            self._notificar("No hay productos para imprimir (use el buscador para filtrar).", "#D97706")
            return
        os.makedirs("reportes_recepcion", exist_ok=True)
        ruta = os.path.join("reportes_recepcion", f"Etiquetas_Productos_Peru_{datetime.now():%Y%m%d_%H%M}.pdf")
        try:
            pdf_etiquetas_productos(lista, ruta)
            self._notificar(f"{len(lista)} etiquetas de productos generadas" + (" (filtradas por el buscador)." if q else "."), "#047857")
            self._descargar(ruta)
        except Exception as ex:
            self._notificar(f"No se generaron las etiquetas: {_error(ex)}", "#B91C1C")

    # ================================================================== eventos
    def _cargar_eventos(self):
        try:
            self.eventos = list(self._rpc("pe_inv_lista") or [])
        except Exception as ex:
            self._notificar(f"No se pudo leer los inventarios de Perú: {_error(ex)}", "#B91C1C")
            self.eventos = []
        ids = [x["id"] for x in self.eventos]
        actual = self._inv if self._inv in ids else next((x["id"] for x in self.eventos if x.get("estado") in ("PREPARACION", "CONTEO")),
                                                         ids[0] if ids else None)
        self.evento = next((x for x in self.eventos if x["id"] == actual), None)
        self.dd_evento.options = [ft.DropdownOption(key=str(x["id"]), text=f"{x['codigo']} · {x.get('nombre') or ''} · {x['estado']}")
                                  for x in self.eventos]
        self.dd_evento.value = str(actual) if actual else None
        ev = self.evento or {}
        self.lbl_evento.value = (" · ".join([f"Estado: {ev.get('estado')}"]
                                            + ([f"Foto NetSuite {str(ev['foto_ns_en'])[:16].replace('T', ' ')}"] if ev.get("foto_ns_en") else []))
                                 if ev else "No hay inventarios. Cree uno con «Nuevo inventario».")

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
        txt = self._campo("Nombre", f"Inventario Perú {meses[hoy.month - 1]} {hoy.year}", 420)

        def crear(ev):
            try:
                r = self._rpc("pe_inv_crear", {"p_nombre": txt.value, "p_usuario": self._usuario()})
                self._cerrar_dialogo()
                self.evento = r
                self._notificar(f"Inventario {r.get('codigo')} creado.", "#047857")
                self.sel_sub(1)
            except Exception as ex:
                self._notificar(f"No se pudo crear: {_error(ex)}", "#B91C1C")
        self._dialogo("Nuevo inventario de Perú", txt, [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"),
                                                         ui_boton("Crear", ft.Icons.ADD_ROUNDED, crear)], 460)

    def _anular(self, e=None):
        if not self._inv:
            return

        def hacer():
            try:
                self._rpc("pe_inv_anular", {"p_inv": self._inv, "p_usuario": self._usuario()})
                self._notificar("Inventario anulado.", "#047857")
            except Exception as ex:
                self._notificar(f"No se pudo anular: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._confirmar("Anular inventario", "Se descarta este inventario con sus tareas y conteos.", hacer, "Anular", "peligro")

    # ================================================================== 2. preparación
    def _cargar_prep(self):
        ev = self.evento or {}
        abierto = ev.get("estado") in ("PREPARACION", "CONTEO")
        self.tablero = {}
        if self._inv:
            try:
                self.tablero = dict(self._rpc("pe_inv_tablero", {"p_inv": self._inv}) or {})
            except Exception as ex:
                self._notificar(f"No se pudo leer el avance: {_error(ex)}", "#B91C1C")
        hay_conteos = any(u.get("contadas") for u in self.tablero.get("usuarios") or [])
        try:
            self.usuarios = [u for u in (supabase.table("wms_usuarios").select("usuario,nombre_completo,bodega,activo").execute().data or [])
                             if u.get("activo") is not False]
        except Exception:
            self.usuarios = []
        peru = [u for u in self.usuarios if es_bodega_peru(u.get("bodega"))] or self.usuarios
        self.dd_asig_usuario.options = [ft.DropdownOption(key="", text="— Quitar asignación —")] + [
            ft.DropdownOption(key=str(u["usuario"]).upper(), text=f"{u['usuario']} · {u.get('nombre_completo') or ''}")
            for u in sorted(peru, key=lambda x: str(x.get("usuario") or ""))]
        res = self.tablero.get("resumen") or {}

        def paso(ok, texto):
            return ft.Row([ft.Icon(ft.Icons.CHECK_CIRCLE_ROUNDED if ok else ft.Icons.RADIO_BUTTON_UNCHECKED_ROUNDED, size=18,
                                   color=UI["exito"] if ok else UI["texto_3"]),
                           ft.Text(texto, size=12.5, color=UI["texto"] if ok else UI["texto_2"])], spacing=8)
        self.lbl_pasos.controls = [
            paso(bool(ev), f"Inventario creado: {ev.get('codigo', '—')}"),
            paso(ev.get("estado") == "CONTEO", "Tareas de conteo generadas (una por ubicación)"
                 + (f" · {_n(res.get('ubicaciones'))} ubicaciones" if ev.get("estado") == "CONTEO" else "")),
            paso(bool(ev.get("foto_ns_en")), "Foto de NetSuite (stock teórico por SKU y lote)"),
            paso(ev.get("estado") == "CONTEO" and not res.get("sin_asignar"),
                 "Pasillos asignados" + (f" · faltan {_n(res.get('sin_asignar'))} ubicaciones" if res.get("sin_asignar") else "")),
        ]
        self.btn_iniciar.disabled = not abierto or hay_conteos
        self.btn_foto.disabled = not abierto
        self.t_asig.rows = []
        for p in self.tablero.get("pasillos") or []:
            pas, tipo = p.get("pasillo"), p.get("tipo")
            d = ft.Dropdown(dense=True, width=230, value=str(p.get("asignado") or ""), options=self.dd_asig_usuario.options,
                            bgcolor=UI["input"], border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]),
                            disabled=not abierto)

            def cambio(e, pas=pas, tipo=tipo, d=d):
                self._asignar(pas, tipo, d.value or None)
            d.on_change = cambio
            d.on_select = cambio
            self.t_asig.rows.append(ft.DataRow(cells=[
                ft.DataCell(ft.Text(pas, size=12, color=UI["texto"], weight=ft.FontWeight.W_600)),
                ft.DataCell(ft.Text(str(tipo).title(), size=12, color=UI["texto_2"])),
                ft.DataCell(ft.Text(_n(p.get("total")), size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(_n(p.get("pendientes")), size=12, color=UI["texto"])), ft.DataCell(d),
                ft.DataCell(ft.Icon(ft.Icons.CHECK_ROUNDED if p.get("asignado") else ft.Icons.WARNING_AMBER_ROUNDED, size=16,
                                    color=UI["exito"] if p.get("asignado") else UI["alerta"]))]))
        if not self.t_asig.rows:
            self.t_asig.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text("Primero «Generar tareas de conteo».", size=12, color=UI["texto_2"]))]
                                + [ft.DataCell(ft.Text("")) for _ in range(5)])]

    def _iniciar(self, e=None):
        if not self._inv:
            return

        def hacer():
            try:
                r = self._rpc("pe_inv_iniciar", {"p_inv": self._inv, "p_usuario": self._usuario()})
                self._notificar(f"Tareas creadas: {_n(r.get('ubicaciones'))} ubicaciones.", "#047857")
            except Exception as ex:
                self._notificar(f"No se crearon las tareas: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._confirmar("Generar tareas de conteo", "Se crea un ID de conteo por cada ubicación activa de Perú. "
                        "Se puede repetir mientras nadie haya contado (por ejemplo si agregó ubicaciones).", hacer, "Generar")

    def _asignar(self, pasillo, tipo, usuario):
        try:
            self._rpc("pe_inv_asignar", {"p_inv": self._inv, "p_pasillo": pasillo, "p_tipo": tipo, "p_asignado": usuario,
                                         "p_usuario": self._usuario()})
            self._notificar(f"{pasillo} {str(tipo).title()} → {usuario or 'sin asignar'}", "#047857")
        except Exception as ex:
            self._notificar(f"No se pudo asignar: {_error(ex)}", "#B91C1C")
        self._cargar_prep()
        self._update()

    def _asignar_masivo(self, e=None):
        pasillos = [p.strip().upper() for p in str(self.txt_asig_pasillos.value or "").replace(";", ",").split(",") if p.strip()]
        if not pasillos or not self._inv:
            self._notificar("Escriba los pasillos separados por coma.", "#D97706")
            return
        tipos = [k for k, _ in TIPOS] if self.dd_asig_tipo.value == "TODOS" else [self.dd_asig_tipo.value]
        existentes = {(p.get("pasillo"), p.get("tipo")) for p in self.tablero.get("pasillos") or []}
        n = 0
        for pas in pasillos:
            for t in tipos:
                if existentes and (pas, t) not in existentes:
                    continue
                try:
                    self._rpc("pe_inv_asignar", {"p_inv": self._inv, "p_pasillo": pas, "p_tipo": t,
                                                 "p_asignado": self.dd_asig_usuario.value or None, "p_usuario": self._usuario()})
                    n += 1
                except Exception as ex:
                    self._notificar(f"No se pudo asignar {pas}: {_error(ex)}", "#B91C1C")
        self._notificar(f"{n} asignaciones guardadas.", "#047857")
        self._cargar_prep()
        self._update()

    def _foto_ns(self, e=None):
        if not self._inv:
            return
        self._notificar("Leyendo el stock de NetSuite (puede tardar un minuto)...", "#0284C7")
        consultas = [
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
        df, i = self._consultar_ns(consultas)
        if df is None:
            self._notificar(f"NetSuite no devolvió stock: {obtener_ultimo_error_netsuite() or 'sin datos'}", "#B91C1C")
            return
        sin_lote = i == 2
        filas = [{"ubicacion_ns": str(r.get("ubicacion_ns") or "").strip(), "sku": str(r.get("sku") or "").strip().upper(),
                  "lote": "" if sin_lote else str(r.get("lote") or "").strip(),
                  "vencimiento": "" if sin_lote else str(r.get("vencimiento") or "").strip(),
                  "cantidad": float(r.get("cantidad") or 0),
                  "costo_unit": float(r["costo_unit"]) if "costo_unit" in df.columns and pd.notna(r.get("costo_unit")) else None}
                 for _, r in df.iterrows()]
        totales = {}
        for f in filas:
            totales[f["ubicacion_ns"]] = totales.get(f["ubicacion_ns"], 0) + f["cantidad"]

        def guardar(elegidas):
            try:
                r = self._rpc("pe_inv_cargar_foto_ns", {"p_inv": self._inv, "p_filas": [f for f in filas if f["ubicacion_ns"] in elegidas],
                                                        "p_ubicaciones_ns": elegidas, "p_usuario": self._usuario()})
                self._notificar(f"Foto de NetSuite guardada: {_n(r.get('filas'))} filas"
                                + (" (sin lotes: se concilia por SKU)." if sin_lote else "."), "#047857")
            except Exception as ex:
                self._notificar(f"No se guardó la foto: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._elegir_ubicaciones_ns(totales, "Foto de NetSuite · Perú", guardar)

    # ================================================================== 3. avance
    def _cargar_tablero(self):
        if not self._inv:
            return
        try:
            self.tablero = dict(self._rpc("pe_inv_tablero", {"p_inv": self._inv}) or {})
        except Exception as ex:
            self._notificar(f"No se pudo leer el avance: {_error(ex)}", "#B91C1C")
            return
        tb, res = self.tablero, self.tablero.get("resumen") or {}
        tot, cont = int(res.get("ubicaciones") or 0), int(res.get("contadas") or 0)
        self.k_av.value = _pct(cont / tot if tot else None)
        self.d_av.value = f"{_n(cont)} de {_n(tot)} ubicaciones contadas"
        self.barra.value = cont / tot if tot else 0
        self.k_pend.value = _n(res.get("pendientes"))
        self.d_pend.value = f"Sin asignar: {_n(res.get('sin_asignar'))} · vacías {_n(res.get('vacias'))}"
        self.k_rec.value = _n(res.get("en_reconteo"))
        self.d_rec.value = "Ubicaciones esperando reconteo"
        self.k_nuevos.value = _n(res.get("skus_nuevos"))
        self.d_nuevos.value = "Contados pero no están en la maestra de Perú"
        self.lbl_hora.value = f"Actualizado {datetime.now():%H:%M:%S}"
        self.t_usr.rows = []
        for u in tb.get("usuarios") or []:
            t, c = int(u.get("total") or 0), int(u.get("contadas") or 0)
            col = UI["alerta"] if u.get("usuario") == "SIN ASIGNAR" else UI["texto"]
            self.t_usr.rows.append(ft.DataRow(cells=[ft.DataCell(ft.Text(str(v), size=12, color=cc)) for v, cc in [
                (u.get("usuario"), col), ((u.get("pasillos") or "")[:50], UI["texto_2"]), (_n(t), col), (_n(c), col),
                (_n(u.get("pendientes")), col), (_pct(c / t if t else None), UI["acento"]),
                (_n(u.get("reconteos_pend")), UI["alerta"] if u.get("reconteos_pend") else col), (_n(u.get("vacias")), col),
                (u.get("ritmo_hora") if u.get("ritmo_hora") is not None else "—", col), (_hora(u.get("ultimo")) or "—", col)]]))
        self.t_pas.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text(str(v), size=12, color=cc)) for v, cc in [
            (p.get("pasillo"), UI["texto"]), (str(p.get("tipo") or "").title(), UI["texto_2"]),
            (p.get("asignado") or "SIN ASIGNAR", UI["texto"] if p.get("asignado") else UI["alerta"]), (_n(p.get("total")), UI["texto"]),
            (_n(p.get("pendientes")), UI["texto"]), (_n(p.get("en_reconteo")), UI["alerta"] if p.get("en_reconteo") else UI["texto"]),
            (_n(p.get("contadas")), UI["exito"]),
            (_pct(int(p.get("contadas") or 0) / int(p.get("total") or 1)), UI["acento"])]]) for p in tb.get("pasillos") or []]
        opciones = [ft.DropdownOption(key=str(u["usuario"]).upper(), text=str(u["usuario"]))
                    for u in sorted(self.usuarios, key=lambda x: str(x.get("usuario") or ""))] if self.usuarios else []
        self.t_rec.rows = []
        for r in tb.get("reconteos") or []:
            d = ft.Dropdown(dense=True, width=160, value=r.get("asignado_a") or None, options=opciones, bgcolor=UI["input"],
                            border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]))

            def cambio(e, tid=r["id"], d=d):
                try:
                    self._rpc("pe_inv_asignar_tarea", {"p_tarea": tid, "p_asignado": d.value})
                except Exception as ex:
                    self._notificar(f"No se pudo asignar: {_error(ex)}", "#B91C1C")
                self._cargar_tablero()
                self._update()
            d.on_change = cambio
            d.on_select = cambio
            self.t_rec.rows.append(ft.DataRow(cells=[
                ft.DataCell(ft.Text(r.get("conteo"), size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(r.get("ubicacion"), size=12, color=UI["texto"], weight=ft.FontWeight.W_600)),
                ft.DataCell(ft.Text(str(r.get("ronda")), size=12, color=UI["alerta"])),
                ft.DataCell(ft.Text((r.get("motivo") or "")[:40], size=12, color=UI["texto_2"])),
                ft.DataCell(ft.Text(r.get("contaron") or "", size=12, color=UI["texto_2"])), ft.DataCell(d)]))
        self.t_ult.rows = [ft.DataRow(
            on_select_change=lambda e, u=c.get("ubicacion"): self._detalle_ubicacion(u),
            cells=[ft.DataCell(ft.Text(str(v), size=12, color=cc)) for v, cc in [
                (c.get("conteo"), UI["texto"]), (_hora(c.get("contado_en")), UI["texto_2"]), (c.get("ubicacion"), UI["texto"]),
                (str(c.get("tipo") or "").title(), UI["texto_2"]), (c.get("ronda"), UI["texto"]), (c.get("usuario"), UI["texto"]),
                (_n(c.get("skus")), UI["texto"]), (_n(c.get("unidades")), UI["texto"]),
                ("VACÍA" if c.get("resultado") == "VACIA" else "Contada", UI["texto_2"] if c.get("resultado") == "VACIA" else UI["exito"])]])
            for c in tb.get("ultimos") or []]

    def _detalle_ubicacion(self, ubicacion):
        try:
            d = list(self._rpc("pe_inv_detalle_ubicacion", {"p_inv": self._inv, "p_ubicacion": ubicacion}) or [])
        except Exception as ex:
            self._notificar(f"No se pudo leer el detalle: {_error(ex)}", "#B91C1C")
            return
        bloques = []
        for c in d:
            bloques.append(ft.Text(f"{c.get('conteo')} · ronda {c.get('ronda')} · {c.get('motivo')} · "
                                   f"{c.get('usuario') or ('pendiente: ' + str(c.get('asignado_a') or 'sin asignar'))} · {_hora(c.get('contado_en'))}",
                                   size=13, weight=ft.FontWeight.W_700, color=UI["texto"]))
            t = self._tabla(["SKU", "Lote", "Vence", "Cajas", "Sueltas", "Unidades", ""], numericas=(3, 4, 5))
            for l in c.get("lineas") or []:
                t.rows.append(ft.DataRow(cells=[ft.DataCell(ft.Text(str(v), size=12, color=UI["texto"])) for v in (
                    l.get("sku"), l.get("lote"), str(l.get("vencimiento") or "")[:10], _n(l.get("cajas")), _n(l.get("sueltas")),
                    _n(l.get("unidades")), "SKU nuevo" if l.get("nuevo_sku") else "")]))
            if c.get("contado_en"):
                bloques.append(t if t.rows else ft.Text("VACÍA", size=12, color=UI["texto_2"]))
        self._dialogo(f"Ubicación {ubicacion}", ft.Column(bloques, spacing=8, scroll=ft.ScrollMode.AUTO),
                      [ui_boton("Cerrar", None, self._cerrar_dialogo, "texto")], 760, 480)

    # ================================================================== 4. conciliación y cierre
    def _cargar_conciliacion(self):
        self.conciliacion = {}
        if self._inv:
            try:
                self.conciliacion = dict(self._rpc("pe_inv_conciliacion", {"p_inv": self._inv}) or {})
                self.zona_gris = list(self._rpc("pe_inv_zona_gris_lista", {"p_inv": self._inv}) or [])
            except Exception as ex:
                self._notificar(f"No se pudo calcular la conciliación: {_error(ex)} (¿ejecutó el script 81?)", "#B91C1C")
        self._pintar_conciliacion()

    def _pintar_conciliacion(self):
        c = self.conciliacion or {}
        k, av = c.get("kpi") or {}, c.get("avance") or {}
        self.k_exact.value = _pct(k.get("exactitud"))
        self.d_exact.value = f"{_n(k.get('ok'))} de {_n(k.get('skus_lote'))} SKU-lote sin diferencia"
        self.k_fis.value = _n(k.get("unidades_fisico"))
        self.d_fis.value = f"NetSuite {_n(k.get('unidades_ns'))} · ubicaciones {_n(av.get('contadas'))}/{_n(av.get('ubicaciones'))}"
        self.k_dif.value = _s(k.get("dif_neta"))
        self.d_dif.value = f"Absoluta {_n(k.get('dif_abs'))} UN"
        vn = k.get("valor_neto")
        self.k_valor.value = (("-" if float(vn) < 0 else "+" if float(vn) > 0 else "") + _n(abs(float(vn)))) if vn is not None else "—"
        self.d_valor.value = f"Absoluta {_n(k.get('valor_abs'))} (costo promedio NetSuite)" if k.get("valor_abs") is not None else "Sin costo"
        self.k_zg.value = _n(k.get("unidades_zona_gris"))
        sin = float(k.get("zona_gris_sin_aplicar") or 0)
        self.d_zg.value = (f"Cargada {_n(k.get('zona_gris_cargada'))} · {_n(k.get('ok_con_zona_gris'))} SKU-lote cuadran con ella"
                           + (f" · ¡{_n(sin)} UN sin aplicar!" if sin else ""))
        self.d_zg.color = UI["peligro"] if sin else UI["texto_2"]
        sin_lista = c.get("zona_gris_sin_aplicar") or []
        tot_zg = sum(float(z.get("cantidad") or 0) for z in self.zona_gris)
        self.lbl_zg.value = (f"{_n(len(self.zona_gris))} líneas · {_n(tot_zg)} UN"
                             + ("" if not sin_lista else " · Sin aplicar (no hay faltante de ese SKU; revise): "
                                + ", ".join(f"{z.get('sku')} {_n(z.get('cantidad'))} UN" for z in sin_lista[:8])))
        self.lbl_zg.color = UI["alerta"] if sin_lista else UI["texto_2"]
        abierto = (self.evento or {}).get("estado") in ("PREPARACION", "CONTEO")
        self.t_zg.rows = [ft.DataRow(cells=[
            ft.DataCell(ft.Text(z.get("sku"), size=12, color=UI["texto"], weight=ft.FontWeight.W_600)),
            ft.DataCell(ft.Text((z.get("descripcion") or "")[:36], size=12, color=UI["texto_2"])),
            ft.DataCell(ft.Text(z.get("lote"), size=12, color=UI["texto"])),
            ft.DataCell(ft.Text(_n(z.get("cantidad")), size=12, color=UI["texto"])),
            ft.DataCell(ft.Text(z.get("documento") or "—", size=12, color=UI["texto"])),
            ft.DataCell(ft.Text((z.get("cliente") or "")[:28], size=12, color=UI["texto_2"])),
            ft.DataCell(ft.Text(str(z.get("origen") or "").title(), size=12, color=UI["texto_2"])),
            ft.DataCell(ft.IconButton(ft.Icons.DELETE_OUTLINE_ROUNDED, icon_size=16, icon_color=UI["peligro"], tooltip="Quitar",
                                      disabled=not abierto, on_click=lambda e, i=z.get("id"): self._zg_borrar(i))),
        ]) for z in self.zona_gris[:1000]]
        if not self.t_zg.rows:
            self.t_zg.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text("Sin zona gris cargada.", size=12, color=UI["texto_2"]))]
                              + [ft.DataCell(ft.Text("")) for _ in range(7)])]
        filtro = self.dd_filtro.value or "DIF"
        filas = c.get("filas") or []
        if filtro == "DIF":
            filas = [f for f in filas if f.get("clasificacion") not in ("OK", "OK CON ZONA GRIS")]
        elif filtro != "TODO":
            filas = [f for f in filas if f.get("clasificacion") == filtro]
        col = {"OK": UI["exito"], "FALTANTE": UI["peligro"], "SOBRANTE": UI["alerta"], "NO ENCONTRADO": UI["peligro"],
               "NO ESTÁ EN NETSUITE": "#A78BFA", "OK CON ZONA GRIS": UI["exito"]}
        self.t_conc.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text(str(v), size=12, color=cc)) for v, cc in [
            (f.get("sku"), UI["texto"]), ((f.get("descripcion") or "")[:38], UI["texto_2"]), (f.get("lote"), UI["texto"]),
            (_n(f.get("fisico")), UI["texto"]), (_n(f.get("zona_gris")) if f.get("zona_gris") else "—", "#A78BFA"),
            (_n(f.get("ns")) if f.get("ns") is not None else "—", UI["texto"]),
            (_s(f.get("dif")) if f.get("dif") else "0", UI["peligro"] if f.get("dif") else UI["texto_2"]),
            (_s(f.get("valor_dif")) if f.get("valor_dif") else "—", UI["texto"]), ((f.get("ubicaciones") or "—")[:40], UI["texto_2"]),
            ((f.get("documentos") or "—")[:30], UI["texto_2"]),
            (f.get("clasificacion"), col.get(f.get("clasificacion"), UI["texto"]))]]) for f in filas[:1500]]
        if not self.t_conc.rows:
            self.t_conc.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text("Sin filas para este filtro.", size=12, color=UI["texto_2"]))]
                                + [ft.DataCell(ft.Text("")) for _ in range(10)])]
        self._update()

    # ------------------------------------------------------------------ zona gris
    def _zg_netsuite(self, e=None):
        if not self._inv:
            return
        self._notificar("Leyendo de NetSuite las OV facturadas sin despachar...", "#0284C7")
        consultas = [
            """SELECT t.tranid AS documento, BUILTIN.DF(t.entity) AS cliente, BUILTIN.DF(tl.location) AS ubicacion_ns,
                      UPPER(TRIM(i.itemid)) AS sku,
                      SUM(ABS(NVL(tl.quantitybilled, 0)) - ABS(NVL(tl.quantityshiprecv, 0))) AS cantidad
                 FROM transaction t INNER JOIN transactionline tl ON tl.transaction = t.id INNER JOIN item i ON i.id = tl.item
                WHERE t.type = 'SalesOrd' AND tl.mainline = 'F' AND NVL(tl.isclosed, 'F') = 'F'
                  AND ABS(NVL(tl.quantitybilled, 0)) > ABS(NVL(tl.quantityshiprecv, 0))
                GROUP BY t.tranid, BUILTIN.DF(t.entity), BUILTIN.DF(tl.location), UPPER(TRIM(i.itemid))""",
            """SELECT t.tranid AS documento, BUILTIN.DF(tl.location) AS ubicacion_ns, UPPER(TRIM(i.itemid)) AS sku,
                      SUM(ABS(NVL(tl.quantitybilled, 0)) - ABS(NVL(tl.quantityshiprecv, 0))) AS cantidad
                 FROM transaction t INNER JOIN transactionline tl ON tl.transaction = t.id INNER JOIN item i ON i.id = tl.item
                WHERE t.type = 'SalesOrd' AND tl.mainline = 'F'
                  AND ABS(NVL(tl.quantitybilled, 0)) > ABS(NVL(tl.quantityshiprecv, 0))
                GROUP BY t.tranid, BUILTIN.DF(tl.location), UPPER(TRIM(i.itemid))""",
        ]
        df, _ = self._consultar_ns(consultas)
        if df is None:
            self._notificar("NetSuite no devolvió OV facturadas sin despachar "
                            f"({obtener_ultimo_error_netsuite() or 'sin datos'}). Puede cargarlas con «Importar Excel».", "#D97706")
            return
        df = df[df["cantidad"] > 0]
        totales = df.groupby("ubicacion_ns")["cantidad"].sum().to_dict()

        def guardar(elegidas):
            sub = df[df["ubicacion_ns"].isin(elegidas)]
            filas = [{"sku": str(r.get("sku") or ""), "cantidad": float(r.get("cantidad") or 0), "documento": str(r.get("documento") or ""),
                      "cliente": str(r.get("cliente") or "") if "cliente" in sub.columns else "", "ubicacion_ns": r.get("ubicacion_ns")}
                     for _, r in sub.iterrows()]
            try:
                r = self._rpc("pe_inv_zona_gris_cargar", {"p_inv": self._inv, "p_filas": filas, "p_origen": "NETSUITE",
                                                          "p_reemplazar": True, "p_usuario": self._usuario()})
                self._notificar(f"Zona gris desde NetSuite: {_n(r.get('cargadas'))} líneas ({_n(r.get('unidades'))} UN en total).", "#047857")
            except Exception as ex:
                self._notificar(f"No se guardó la zona gris: {_error(ex)}", "#B91C1C")
            self._cargar_conciliacion()
        self._elegir_ubicaciones_ns(totales, "Zona gris · OV facturadas sin despachar", guardar,
                                    preseleccion=(self.evento or {}).get("ns_ubicaciones"))

    def _zg_agregar(self, e=None):
        if not self._inv:
            return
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
                self._rpc("pe_inv_zona_gris_cargar", {"p_inv": self._inv, "p_filas": [{"sku": t_sku.value, "lote": t_lote.value,
                          "cantidad": cant, "documento": t_doc.value, "cliente": t_cli.value}], "p_origen": "MANUAL",
                          "p_reemplazar": False, "p_usuario": self._usuario()})
                self._cerrar_dialogo()
                self._cargar_conciliacion()
            except Exception as ex:
                self._notificar(f"No se guardó: {_error(ex)}", "#B91C1C")
        self._dialogo("Agregar a zona gris", ft.Column([ft.Row([t_sku, t_lote, t_cant], spacing=10, wrap=True),
                                                       ft.Row([t_doc, t_cli], spacing=10, wrap=True)], tight=True, spacing=10),
                      [ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton("Agregar", ft.Icons.ADD_ROUNDED, guardar)], 560)

    def _zg_borrar(self, zid):
        try:
            self._rpc("pe_inv_zona_gris_borrar", {"p_id": zid})
        except Exception as ex:
            self._notificar(f"No se pudo quitar: {_error(ex)}", "#B91C1C")
        self._cargar_conciliacion()

    # ------------------------------------------------------------------ carteles preimpresos
    def _carteles_preimpresos(self, pasillo=None):
        """Un cartel INVENTARIADO por ubicación, impreso ANTES del conteo: el contador lo pega al guardar."""
        if not self.ubicaciones:
            self._cargar_maestros()
        lista = sorted([u for u in self.ubicaciones if u.get("activo") and (pasillo is None or u.get("pasillo") == pasillo)],
                       key=lambda u: (u.get("pasillo") or "", u.get("orden") or 0, u.get("codigo")))
        if not lista:
            self._notificar("No hay ubicaciones para imprimir carteles.", "#D97706")
            return
        ev = next((x for x in self.eventos if x.get("estado") in ("PREPARACION", "CONTEO")), None) if self.eventos else None
        cod = (ev or self.evento or {}).get("codigo") or ""
        os.makedirs("reportes_recepcion", exist_ok=True)
        ruta = os.path.join("reportes_recepcion", f"Carteles_INVENTARIADO_{pasillo or 'todas'}_{datetime.now():%Y%m%d_%H%M%S}.pdf")
        try:
            pdf_carteles_preimpresos(lista, ruta, cod)
            self._notificar(f"{len(lista)} carteles INVENTARIADO generados (8 por hoja, en orden de recorrido).", "#047857")
            self._descargar(ruta)
        except Exception as ex:
            self._notificar(f"No se generaron los carteles: {_error(ex)}", "#B91C1C")

    def _reconteos(self, e=None):
        def hacer():
            try:
                r = self._rpc("pe_inv_generar_reconteos", {"p_inv": self._inv, "p_skus": None, "p_usuario": self._usuario()})
                self._notificar(f"{_n(r.get('reconteos'))} ubicaciones a reconteo por {_n(r.get('skus'))} SKU con diferencia.", "#047857")
            except Exception as ex:
                self._notificar(f"No se generaron: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._confirmar("Generar reconteos", "Cada SKU-lote con diferencia contra NetSuite se vuelve a contar en todas las ubicaciones "
                        "donde se encontró, por un usuario distinto. Los SKU 'no encontrados' no tienen ubicación: búsquelos aparte.",
                        hacer, "Generar")

    def _cerrar(self, e=None):
        cargar = bool(self.chk_stock.value)

        def hacer():
            try:
                r = self._rpc("pe_inv_cerrar", {"p_inv": self._inv, "p_cargar_stock": cargar, "p_usuario": self._usuario()})
                self._notificar("Inventario cerrado" + (f": {_n(r.get('filas_stock'))} filas de stock inicial cargadas." if cargar else "."),
                                "#047857")
            except Exception as ex:
                self._notificar(f"No se pudo cerrar: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._confirmar("Cerrar inventario", "Exige todas las ubicaciones y reconteos terminados."
                        + (" El físico reemplaza el stock del WMS Perú." if cargar else ""), hacer, "Cerrar", "peligro")

    def _filas_ajuste(self):
        ev = self.evento or {}
        ubic = (ev.get("ns_ubicaciones") or [""])[0] if ev.get("ns_ubicaciones") else ""
        out = []
        for f in (self.conciliacion or {}).get("filas") or []:
            d = int(round(float(f.get("dif") or 0)))
            if d == 0:
                continue
            out.append({"ID externo": ev.get("codigo"), "Fecha": datetime.now().strftime("%d/%m/%Y"), "Ubicación": ubic,
                        "Artículo": f.get("sku"), "Lote": "" if f.get("lote") == "S/L" else f.get("lote"),
                        "Vencimiento": str(f.get("vencimiento") or "")[:10], "Ajustar cantidad en": d,
                        "Costo unitario": f.get("costo_unit") if f.get("costo_unit") is not None else "",
                        "Memo": f"Inventario Perú {ev.get('codigo')} - físico {int(f.get('fisico') or 0)} vs NetSuite {int(round(float(f.get('ns') or 0)))}"})
        return out

    def _csv_ns(self, e=None):
        if not self.conciliacion:
            self._cargar_conciliacion()
        filas = self._filas_ajuste()
        if not filas:
            self._notificar("No hay diferencias con NetSuite.", "#047857")
            return
        os.makedirs("reportes_recepcion", exist_ok=True)
        ruta = os.path.join("reportes_recepcion", f"Ajuste_NetSuite_{(self.evento or {}).get('codigo')}_{datetime.now():%Y%m%d_%H%M}.csv")
        with open(ruta, "w", newline="", encoding="utf-8-sig") as fh:
            w = csv.DictWriter(fh, fieldnames=list(filas[0].keys()))
            w.writeheader()
            w.writerows(filas)
        self._notificar(f"Archivo de ajuste listo ({len(filas)} líneas).", "#047857")
        self._descargar(ruta)

    def _excel(self, e=None):
        if not self._inv:
            return
        try:
            if not self.conciliacion:
                self._cargar_conciliacion()
            ex = dict(self._rpc("pe_inv_exportar", {"p_inv": self._inv}) or {})
            tb = dict(self._rpc("pe_inv_tablero", {"p_inv": self._inv}) or {})
            ev, c = self.evento or {}, self.conciliacion or {}
            k = c.get("kpi") or {}
            resumen = pd.DataFrame([("Inventario", ev.get("codigo")), ("Nombre", ev.get("nombre")), ("Estado", ev.get("estado")),
                                    ("Foto NetSuite", str(ev.get("foto_ns_en") or "")[:19]),
                                    ("Ubicaciones NetSuite", ", ".join(ev.get("ns_ubicaciones") or [])),
                                    ("SKU-lote", k.get("skus_lote")), ("Sin diferencia", k.get("ok")), ("Exactitud", k.get("exactitud")),
                                    ("Unidades físico", k.get("unidades_fisico")), ("Unidades NetSuite", k.get("unidades_ns")),
                                    ("Diferencia neta", k.get("dif_neta")), ("Diferencia absoluta", k.get("dif_abs")),
                                    ("Valor neto", k.get("valor_neto")), ("Valor absoluto", k.get("valor_abs")),
                                    ("Zona gris aplicada (UN)", k.get("unidades_zona_gris")), ("Zona gris sin aplicar (UN)", k.get("zona_gris_sin_aplicar")),
                                    ("Generado", datetime.now().strftime("%d/%m/%Y %H:%M")), ("Por", self._usuario())],
                                   columns=["Indicador", "Valor"])
            conc = pd.DataFrame([{"SKU": f.get("sku"), "Descripción": f.get("descripcion"), "Lote": f.get("lote"),
                                  "Vencimiento": str(f.get("vencimiento") or "")[:10], "Físico": f.get("fisico"), "NetSuite": f.get("ns"),
                                  "Zona gris": f.get("zona_gris"), "Diferencia bruta": f.get("dif_bruta"),
                                  "Diferencia": f.get("dif"), "Costo unit.": f.get("costo_unit"), "Valor dif.": f.get("valor_dif"),
                                  "Ubicaciones": f.get("ubicaciones"), "Documentos zona gris": f.get("documentos"),
                                  "Clasificación": f.get("clasificacion")} for f in c.get("filas") or []])
            zgris = pd.DataFrame([{"SKU": z.get("sku"), "Descripción": z.get("descripcion"), "Lote": z.get("lote"),
                                   "Cantidad": z.get("cantidad"), "Documento": z.get("documento"), "Cliente": z.get("cliente"),
                                   "Ubicación NetSuite": z.get("ubicacion_ns"), "Origen": z.get("origen"), "Cargado por": z.get("creado_por")}
                                  for z in ex.get("zona_gris") or []])
            usuarios = pd.DataFrame(tb.get("usuarios") or [])
            tareas = pd.DataFrame([{"ID conteo": t.get("conteo"), "Ubicación": t.get("ubicacion"), "Tipo": t.get("tipo"),
                                    "Pasillo": t.get("pasillo"), "Ronda": t.get("ronda"), "Motivo": t.get("motivo"),
                                    "Asignado a": t.get("asignado_a"), "Contado por": t.get("contado_por"),
                                    "Hora": str(t.get("contado_en") or "")[:19], "Estado": t.get("estado"), "Resultado": t.get("resultado")}
                                   for t in ex.get("tareas") or []])
            conteos = pd.DataFrame([{"ID conteo": x.get("conteo"), "Ubicación": x.get("ubicacion"), "SKU": x.get("sku"), "Lote": x.get("lote"),
                                     "Vencimiento": x.get("vencimiento"), "Cajas": x.get("cajas"), "Sueltas": x.get("sueltas"),
                                     "Unidades": x.get("unidades"), "SKU nuevo": "SÍ" if x.get("nuevo_sku") else "",
                                     "Usuario": x.get("usuario"), "Hora": str(x.get("creado_en") or "")[:19]} for x in ex.get("conteos") or []])
            foto = pd.DataFrame(ex.get("foto_ns") or [])
            ajuste = pd.DataFrame(self._filas_ajuste())
            os.makedirs("reportes_recepcion", exist_ok=True)
            ruta = os.path.join("reportes_recepcion", f"Inventario_Peru_{ev.get('codigo')}_{datetime.now():%Y%m%d_%H%M}.xlsx")
            from openpyxl.styles import Alignment, Font, PatternFill
            from openpyxl.utils import get_column_letter
            with pd.ExcelWriter(ruta, engine="openpyxl") as xw:
                for nombre, df in [("Resumen", resumen), ("Conciliación", conc), ("Por usuario", usuarios), ("Tareas", tareas),
                                   ("Conteos", conteos), ("Foto NetSuite", foto), ("Zona gris", zgris), ("Ajuste NetSuite", ajuste)]:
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
            self._descargar(ruta)
        except Exception as ex:
            self._notificar(f"Error generando el Excel: {_error(ex)}", "#B91C1C")


# ====================================================================== portal Perú
SUBS = [("Productos y ubicaciones", "INVENTORY_2_OUTLINED"), ("Preparación y asignación", "ASSIGNMENT_IND_ROUNDED"),
        ("Avance en vivo", "MONITOR_HEART_OUTLINED"), ("Conciliación y cierre", "TASK_ALT_ROUNDED")]


def mostrar_portal_peru(page: ft.Page, al_salir):
    """Pantalla completa del PC para usuarios de Perú: solo Inventario Perú."""
    page.controls.clear()
    page.bgcolor = UI["bg"]
    modulo = InventarioPeruModulo(page)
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
        try:
            cerrar_sesion_pc(page)
        except Exception:
            pass
        al_salir()

    page._al_vencer_sesion_pc = lambda: salir()
    encabezado = ft.Container(
        bgcolor="#141A1B", padding=ft.Padding.symmetric(horizontal=18, vertical=10),
        content=ft.Row([
            ft.Row([ft.Text("🇵🇪", size=22), ft.Column([
                ft.Text("LUDIPEK WMS · PERÚ", size=17, weight=ft.FontWeight.W_700, color="#FFFFFF"),
                ft.Text("Inventario general", size=11.5, color="#94A3B8")], spacing=0, tight=True)], spacing=10),
            ft.Row([ft.Text(f"{getattr(page, 'usuario_actual', '')}", size=12.5, color="#CBD5E1"),
                    ui_boton("Salir", ft.Icons.LOGOUT_ROUNDED, salir, "texto")], spacing=10),
        ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN))
    barra = ft.Container(bgcolor="#1F2729", padding=ft.Padding.only(left=12, right=12, top=4),
                         border=ft.Border(bottom=ft.BorderSide(1, "#334044")), content=fila_tabs)
    permisos = {x.strip().upper() for x in str(getattr(page, "modulos_pc_usuario", "") or "").split(",") if x.strip()}
    rol = str(getattr(page, "rol_actual", "") or "").upper()
    if permisos and "PC_INVENTARIO_PERU" not in permisos and not any(r in rol for r in ("ADMIN", "SUPERVISOR", "JEFE")):
        # El conteo se hace en el celular; el PC de Perú es para quien administra el inventario
        page.add(ft.Column([encabezado, ft.Container(padding=40, content=ft.Text(
            "Su usuario cuenta desde el celular. El PC de Perú es para el administrador del inventario "
            "(permiso «Inventario Perú» en Admin › Usuarios).", size=14, color=UI["texto"]))], spacing=0, expand=True))
        page.update()
        return None
    page.add(ft.Column([encabezado, barra, modulo.vista], spacing=0, expand=True))
    ir(0)
    return modulo
