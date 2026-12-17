"""Mov. Stock > Picking fijo por SKU (script 123, sobre el script 19).

Panel para administrar desde el PC la ubicación de picking fija de cada SKU (tabla wms_ubicacion_picking_sku):
ver todas las ubicaciones de picking (nivel 01) con su SKU y su stock, asignar, cambiar o quitar, ver los SKU con
stock que no tienen picking, cargar muchas asignaciones desde Excel y ver el historial de cambios.
Cambiar el picking no mueve stock: lo que quede en la ubicación anterior se mueve con «Consolidar picking».
"""
import inspect
import os
import re
from datetime import datetime

import flet as ft
import pandas as pd

from dependencias import (supabase, UI, ui_boton, ui_tarjeta, ui_tabla, ui_kpi, notificar_global,
                          obtener_bodega_activa, descargar_o_abrir_archivo)


def _miles(n) -> str:
    try:
        return f"{int(n):,}".replace(",", ".")
    except Exception:
        return str(n or 0)


def _t(txt, peso=None, color=None, size=12):
    return ft.Text(str(txt if txt is not None else ""), size=size, weight=peso, color=color or UI["texto"])


def _col(txt, numerica=False):
    return ft.DataColumn(ft.Text(txt, size=11.5, weight=ft.FontWeight.W_600, color=UI["texto_2"]), numeric=numerica)


def _ic(*nombres):
    for n in nombres:
        if hasattr(ft.Icons, n):
            return getattr(ft.Icons, n)
    return ft.Icons.CIRCLE_OUTLINED


def _fecha(v) -> str:
    """Hora de Chile: Supabase entrega las fechas en UTC (en Render el servidor también está en UTC)."""
    s = str(v or "")
    if not s:
        return ""
    try:
        from dependencias import formatear_fecha_hora_chile
        return formatear_fecha_hora_chile(s)
    except Exception:
        return s[:16].replace("T", " ")


def _columna(ubic: str) -> int:
    m = re.match(r"^[A-Z]-(\d{2})-01$", str(ubic or ""))
    return int(m.group(1)) if m else 0


class PanelPickingFijo:
    def __init__(self, page: ft.Page):
        self.page = page
        self.datos = {}
        self.historial = []
        self._vista_det = "UBI"
        self._picker = None
        self._al_archivo = None
        self._nombre_subida = None

        estilo = dict(dense=True, text_size=12, color=UI["texto"], bgcolor=UI["input"], border_color=UI["borde"],
                      focused_border_color=UI["acento"], label_style=ft.TextStyle(size=11, color=UI["texto_2"]))
        self.txt_buscar = ft.TextField(label="Buscar SKU, descripción, marca o ubicación", width=320,
                                       on_change=lambda e: self._pintar(), **estilo)
        self.dd_filtro = ft.Dropdown(label="Mostrar", width=230, value="OCUPADAS", dense=True, bgcolor=UI["input"],
                                     border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]),
                                     options=[ft.DropdownOption(key=k, text=t) for k, t in (
                                         ("TODAS", "Todas las ubicaciones"), ("OCUPADAS", "Con SKU asignado"),
                                         ("LIBRES", "Libres"), ("COMPARTIDAS", "Compartidas (2+ SKU)"),
                                         ("AJENO", "Con stock de otro SKU"))])
        self.dd_pasillo = ft.Dropdown(label="Pasillo", width=130, value="", dense=True, bgcolor=UI["input"],
                                      border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]),
                                      options=[ft.DropdownOption(key="", text="Todos")])
        for d in (self.dd_filtro, self.dd_pasillo):
            d.on_change = lambda e: self._pintar()
            d.on_select = lambda e: self._pintar()

        self.k_ubic, self.k_skus, self.k_sin, self.k_ajeno = (ft.Text("—") for _ in range(4))
        self.d_ubic, self.d_skus, self.d_sin, self.d_ajeno = (ft.Text("", size=11, color=UI["texto_2"]) for _ in range(4))

        self.t_ubic = ft.DataTable(columns=[
            _col("Ubicación"), _col("SKU asignado"), _col("Descripción"), _col("Marca"), _col("UN aquí", True),
            _col("UN en bodega", True), _col("Otro stock aquí"), _col("Último cambio"), _col("")], rows=[])
        self.t_sin = ft.DataTable(columns=[
            _col("SKU"), _col("Descripción"), _col("Marca"), _col("UN en bodega", True), _col("Ubicaciones", True),
            _col("Sugerencia"), _col("")], rows=[])
        self.t_hist = ft.DataTable(columns=[
            _col("Fecha"), _col("SKU"), _col("Antes"), _col("Ahora"), _col("Usuario")], rows=[])
        self.lbl_huerfanas = ft.Text("", size=12, color=UI["alerta"], weight=ft.FontWeight.W_600, visible=False)

        self.fila_pestanas = ft.Row(spacing=8, wrap=True, run_spacing=8)
        self.panel_det = ft.Container()
        self.fila_filtros = ft.Row([self.txt_buscar, self.dd_filtro, self.dd_pasillo], spacing=10, wrap=True,
                                   run_spacing=8, vertical_alignment=ft.CrossAxisAlignment.CENTER)
        self._det = {
            "UBI": ("Ubicaciones de picking", _ic("GRID_VIEW_ROUNDED", "VIEW_COLUMN_OUTLINED"), ui_tabla(self.t_ubic, 520)),
            "SIN": ("SKU con stock sin picking", _ic("WRONG_LOCATION_OUTLINED", "LOCATION_OFF_OUTLINED"), ft.Column([
                ft.Text("SKU con stock en la bodega que no tienen ubicación de picking: el picking no sabe dónde buscarlos "
                        "primero y la reposición no tiene destino. La sugerencia es una ubicación libre cerca de los SKU de "
                        "la misma marca.", size=11.5, color=UI["texto_2"]),
                ui_tabla(self.t_sin, 480)], spacing=8)),
            "HIS": ("Historial de cambios", _ic("HISTORY_ROUNDED", "RESTORE_ROUNDED"), ui_tabla(self.t_hist, 480)),
        }

        self.vista = ft.Column([
            ft.ResponsiveRow([
                ui_kpi(self.k_ubic, "Ubicaciones de picking", _ic("GRID_VIEW_ROUNDED", "VIEW_COLUMN_OUTLINED"), UI["acento"], self.d_ubic),
                ui_kpi(self.k_skus, "SKU con picking fijo", _ic("PUSH_PIN_OUTLINED", "PLACE_ROUNDED"), UI["primario"], self.d_skus),
                ui_kpi(self.k_sin, "SKU con stock sin picking", _ic("WRONG_LOCATION_OUTLINED", "LOCATION_OFF_OUTLINED"), UI["alerta"], self.d_sin),
                ui_kpi(self.k_ajeno, "Ubicaciones con stock de otro SKU", _ic("SWAP_HORIZ_ROUNDED", "SWAP_VERT_ROUNDED"), UI["peligro"], self.d_ajeno),
            ], spacing=10, run_spacing=10),
            ui_tarjeta(ft.Column([
                ft.Row([
                    ui_boton("Asignar SKU a ubicación", _ic("ADD_LOCATION_ALT_ROUNDED", "ADD_LOCATION_ROUNDED"),
                             lambda e: self._dialogo_asignar(), "primario"),
                    ui_boton("Cargar desde Excel", _ic("UPLOAD_FILE_ROUNDED", "FILE_UPLOAD_ROUNDED"), self._importar, "secundario",
                             tooltip="Columnas: sku y ubicacion. Ubicación vacía = quitar el picking del SKU."),
                    ui_boton("Descargar Excel", ft.Icons.DOWNLOAD_ROUNDED, self._exportar, "texto"),
                    ui_boton("Actualizar", ft.Icons.SYNC_ROUNDED, lambda e: self.refrescar(), "texto"),
                ], spacing=8, wrap=True, run_spacing=8),
                self.lbl_huerfanas,
                self.fila_pestanas,
                self.fila_filtros,
                self.panel_det,
            ], spacing=12), titulo="Ubicación de picking de cada SKU",
                subtitulo="Cada SKU tiene una ubicación de picking (nivel 01). El picking descuenta primero de ahí, la "
                          "reposición la usa como destino y el almacenamiento sugiere dejar el pallet arriba de ella.",
                icono=_ic("PUSH_PIN_OUTLINED", "PLACE_ROUNDED")),
        ], spacing=12)
        self._ver("UBI", actualizar=False)

    # ------------------------------------------------------------------ utilidades
    def _update(self):
        try:
            self.page.update()
        except Exception:
            pass

    def _bodega(self):
        return obtener_bodega_activa(self.page)

    def _usuario(self):
        return str(getattr(self.page, "usuario_login", None) or getattr(self.page, "usuario_actual", None) or "PC").upper()

    def _notificar(self, texto, color="#0284C7"):
        notificar_global(self.page, texto, color)

    @staticmethod
    def _msg(ex) -> str:
        m = str(getattr(ex, "message", None) or ex)
        if "wms_picking_fijo_" in m and ("not find" in m or "does not exist" in m):
            return "falta ejecutar 123_picking_fijo_panel.sql en Supabase"
        return m.replace("WMS: ", "")

    def _cerrar(self, e=None):
        try:
            self.page.pop_dialog()
        except Exception:
            pass

    def _dialogo(self, titulo, contenido, acciones, ancho=520):
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], modal=True,
            title_text_style=ft.TextStyle(color=UI["texto"], size=18, weight=ft.FontWeight.BOLD),
            content_text_style=ft.TextStyle(color=UI["texto"], size=13),
            title=ft.Text(titulo, weight=ft.FontWeight.BOLD), content=ft.Container(width=ancho, content=contenido),
            actions=acciones, actions_alignment=ft.MainAxisAlignment.END))

    def _ver(self, clave, actualizar=True, cargar=True):
        self._vista_det = clave
        etiquetas = {"UBI": "", "SIN": f" ({len(self.datos.get('sin_picking') or [])})" if self.datos else "", "HIS": ""}
        self.fila_pestanas.controls = [
            ui_boton(texto + etiquetas.get(k, ""), icono, lambda e, k=k: self._ver(k), "primario" if k == clave else "secundario")
            for k, (texto, icono, _) in self._det.items()]
        self.panel_det.content = self._det[clave][2]
        self.fila_filtros.visible = clave == "UBI"
        if clave == "HIS" and cargar:
            self._cargar_historial()
        if actualizar:
            self._update()

    # ------------------------------------------------------------------ datos
    def refrescar(self, e=None):
        try:
            self.datos = dict(supabase.rpc("wms_picking_fijo_panel", {"p_bodega": self._bodega()}).execute().data or {})
        except Exception as ex:
            self._notificar(f"No se pudo cargar el picking fijo: {self._msg(ex)}", "#B45309")
            self.datos = {}
        pasillos = sorted({u.get("pasillo") for u in self.datos.get("ubicaciones") or [] if u.get("pasillo")})
        actual = self.dd_pasillo.value or ""
        self.dd_pasillo.options = [ft.DropdownOption(key="", text="Todos")] + [ft.DropdownOption(key=p, text=p) for p in pasillos]
        self.dd_pasillo.value = actual if actual in pasillos else ""
        if self._vista_det == "HIS":
            self._cargar_historial()
        self._pintar()

    def _cargar_historial(self):
        try:
            self.historial = list(supabase.rpc("wms_picking_fijo_historial_lista",
                                               {"p_bodega": self._bodega(), "p_limite": 300}).execute().data or [])
        except Exception as ex:
            self._notificar(f"No se pudo leer el historial: {self._msg(ex)}", "#B45309")
            self.historial = []
        self.t_hist.rows = [ft.DataRow(cells=[
            ft.DataCell(_t(_fecha(h.get("creado_en")), color=UI["texto_2"])),
            ft.DataCell(_t(h.get("sku"), ft.FontWeight.W_600, UI["acento"])),
            ft.DataCell(_t(h.get("ubicacion_anterior") or "—", color=UI["texto_2"])),
            ft.DataCell(_t(h.get("ubicacion_nueva") or "Quitado", ft.FontWeight.W_600,
                           UI["exito"] if h.get("ubicacion_nueva") else UI["alerta"])),
            ft.DataCell(_t(h.get("usuario") or "", color=UI["texto_2"])),
        ]) for h in self.historial] or [self._vacia("Sin cambios registrados todavía.", 5)]

    @staticmethod
    def _vacia(texto, n):
        return ft.DataRow(cells=[ft.DataCell(_t(texto if i == 0 else "", color=UI["texto_2"])) for i in range(n)])

    def _libres(self):
        # Solo racks (A-01-01); FARMACIA y ESTANTE-GIWI se asignan a mano
        return [u["ubicacion"] for u in self.datos.get("ubicaciones") or []
                if not u.get("asignados") and _columna(u["ubicacion"])
                and str(u.get("estado") or "Habilitada").lower().startswith("habil")]

    def _sugerir(self, marca, n=4, sin_marca_vacio=False):
        """Ubicaciones libres más cerca de los SKU de la misma marca (mismo pasillo, columna más cercana)."""
        libres = self._libres()
        if not libres:
            return []
        propias = [(u["ubicacion"][0], _columna(u["ubicacion"])) for u in self.datos.get("ubicaciones") or []
                   for a in u.get("asignados") or [] if marca and str(a.get("marca") or "").upper() == str(marca).upper()]
        if not propias:
            return [] if sin_marca_vacio else libres[:n]

        def distancia(ubic):
            return min(abs(_columna(ubic) - c) + (0 if ubic[0] == p else 100) for p, c in propias)
        return sorted(libres, key=lambda x: (distancia(x), x))[:n]

    # ------------------------------------------------------------------ pintar
    def _pintar(self):
        d = self.datos or {}
        ubics = d.get("ubicaciones") or []
        libres = [u for u in ubics if not u.get("asignados")]
        compartidas = [u for u in ubics if len(u.get("asignados") or []) > 1]
        ajeno = [u for u in ubics if u.get("otros_skus")]
        n_skus = sum(len(u.get("asignados") or []) for u in ubics) + len(d.get("huerfanas") or [])
        sin = d.get("sin_picking") or []
        self.k_ubic.value = _miles(len(ubics))
        self.d_ubic.value = f"{_miles(len(ubics) - len(libres))} ocupadas · {_miles(len(libres))} libres · {_miles(len(compartidas))} compartidas"
        self.k_skus.value, self.d_skus.value = _miles(n_skus), "Asignaciones vigentes en esta bodega"
        self.k_sin.value, self.d_sin.value = _miles(len(sin)), f"{_miles(sum(int(s.get('un_total') or 0) for s in sin))} UN en bodega"
        self.k_ajeno.value, self.d_ajeno.value = _miles(len(ajeno)), "Resolver con «Consolidar picking»"
        huerf = d.get("huerfanas") or []
        self.lbl_huerfanas.visible = bool(huerf)
        self.lbl_huerfanas.value = ("⚠ Asignaciones a ubicaciones que ya no existen o no son de picking: "
                                    + ", ".join(f"{h.get('sku')} → {h.get('ubicacion')}" for h in huerf[:8])
                                    + (" …" if len(huerf) > 8 else "") + ". Reasígnelas o quítelas.")

        q = str(self.txt_buscar.value or "").strip().upper()
        filtro, pas = self.dd_filtro.value or "OCUPADAS", self.dd_pasillo.value or ""
        filas = []
        for u in ubics:
            asig = u.get("asignados") or []
            if pas and u.get("pasillo") != pas:
                continue
            if (filtro == "OCUPADAS" and not asig) or (filtro == "LIBRES" and asig) or \
               (filtro == "COMPARTIDAS" and len(asig) < 2) or (filtro == "AJENO" and not u.get("otros_skus")):
                continue
            texto = " ".join([u["ubicacion"]] + [f"{a.get('sku')} {a.get('descripcion') or ''} {a.get('marca') or ''}" for a in asig]).upper()
            if q and q not in texto:
                continue
            otros = ", ".join(f"{o.get('sku')} ({_miles(o.get('un'))})" for o in u.get("otros_skus") or [])
            celda_ubic = _t(u["ubicacion"], ft.FontWeight.W_700, UI["texto"])
            if not asig:
                filas.append(ft.DataRow(cells=[
                    ft.DataCell(celda_ubic), ft.DataCell(_t("Libre", color=UI["exito"])), ft.DataCell(_t("")),
                    ft.DataCell(_t("")), ft.DataCell(_t("")), ft.DataCell(_t("")),
                    ft.DataCell(_t(otros or "", color=UI["peligro"], size=11.5)), ft.DataCell(_t("")),
                    ft.DataCell(ft.TextButton("Asignar", on_click=lambda e, x=u["ubicacion"]: self._dialogo_asignar(ubicacion=x))),
                ]))
                continue
            for i, a in enumerate(asig):
                filas.append(ft.DataRow(cells=[
                    ft.DataCell(celda_ubic if i == 0 else _t("")),
                    ft.DataCell(_t(a.get("sku"), ft.FontWeight.W_600, UI["acento"])),
                    ft.DataCell(_t(str(a.get("descripcion") or "")[:38], color=UI["texto_2"], size=11.5)),
                    ft.DataCell(_t(a.get("marca") or "-", color=UI["texto_2"], size=11.5)),
                    ft.DataCell(_t(_miles(a.get("un_aqui")), color=UI["texto"] if a.get("un_aqui") else UI["texto_3"])),
                    ft.DataCell(_t(_miles(a.get("un_total")), color=UI["texto_2"])),
                    ft.DataCell(_t(otros if i == 0 else "", color=UI["peligro"], size=11.5)),
                    ft.DataCell(_t(f"{_fecha(a.get('actualizado_en'))} · {a.get('actualizado_por') or ''}", color=UI["texto_3"], size=11)),
                    ft.DataCell(ft.Row([
                        ft.IconButton(ft.Icons.EDIT_LOCATION_ALT_OUTLINED, icon_size=18, tooltip="Cambiar ubicación",
                                      on_click=lambda e, s=a.get("sku"): self._dialogo_asignar(sku=s)),
                        ft.IconButton(ft.Icons.LOCATION_OFF_OUTLINED, icon_size=18, icon_color=UI["peligro"], tooltip="Quitar picking",
                                      on_click=lambda e, s=a.get("sku"), x=u["ubicacion"]: self._confirmar_quitar(s, x)),
                    ], spacing=0, tight=True)),
                ]))
        self.t_ubic.rows = filas[:2000] or [self._vacia("Sin ubicaciones para este filtro." if ubics else
                                                       "No hay ubicaciones de picking (nivel 01) en esta bodega.", 9)]

        self.t_sin.rows = [ft.DataRow(cells=[
            ft.DataCell(_t(s.get("sku"), ft.FontWeight.W_600, UI["acento"])),
            ft.DataCell(_t(str(s.get("descripcion") or "")[:40], color=UI["texto_2"], size=11.5)),
            ft.DataCell(_t(s.get("marca") or "-", color=UI["texto_2"], size=11.5)),
            ft.DataCell(_t(_miles(s.get("un_total")))),
            ft.DataCell(_t(_miles(s.get("ubicaciones")), color=UI["texto_2"])),
            ft.DataCell(_t(", ".join(self._sugerir(s.get("marca"), 2, True)) or "Marca sin picking: elegir", color=UI["exito"], size=11.5)),
            ft.DataCell(ft.TextButton("Asignar", on_click=lambda e, x=s.get("sku"): self._dialogo_asignar(sku=x))),
        ]) for s in sin[:2000]] or [self._vacia("Todos los SKU con stock tienen picking asignado.", 7)]
        self._ver(self._vista_det, actualizar=False, cargar=False)
        self._update()

    # ------------------------------------------------------------------ asignar / quitar
    def _asignacion_de(self, sku):
        sku = str(sku or "").strip().upper()
        for u in self.datos.get("ubicaciones") or []:
            for a in u.get("asignados") or []:
                if str(a.get("sku") or "").upper() == sku:
                    return u["ubicacion"], a
        for h in self.datos.get("huerfanas") or []:
            if str(h.get("sku") or "").upper() == sku:
                return h.get("ubicacion"), h
        return None, None

    def _info_sku(self, sku):
        actual, a = self._asignacion_de(sku)
        if a:
            return actual, a.get("descripcion"), a.get("marca"), a.get("un_aqui", 0)
        for s in self.datos.get("sin_picking") or []:
            if str(s.get("sku") or "").upper() == sku:
                return None, s.get("descripcion"), s.get("marca"), 0
        try:
            r = supabase.table("maestra_sku").select("descripcion,marca").eq("sku", sku).limit(1).execute().data or []
            if r:
                return None, r[0].get("descripcion"), r[0].get("marca"), 0
        except Exception:
            pass
        return None, None, None, 0

    def _dialogo_asignar(self, sku=None, ubicacion=None):
        estilo = dict(dense=True, text_size=13, color=UI["texto"], bgcolor=UI["input"], border_color=UI["borde"],
                      focused_border_color=UI["acento"], label_style=ft.TextStyle(size=11, color=UI["texto_2"]),
                      capitalization=ft.TextCapitalization.CHARACTERS)  # Flet 1.1.4: existe
        txt_sku = ft.TextField(label="SKU", value=sku or "", width=220, autofocus=not sku, **estilo)
        txt_ubic = ft.TextField(label="Ubicación de picking (ej. H-03-01)", value=ubicacion or "", width=250,
                                autofocus=bool(sku) and not ubicacion, **estilo)
        lbl_info = ft.Text("", size=12, color=UI["texto_2"])
        lbl_aviso = ft.Text("", size=12, color=UI["alerta"], weight=ft.FontWeight.W_600)
        fila_sug = ft.Row(spacing=6, wrap=True, run_spacing=6)

        def revisar(e=None):
            s = str(txt_sku.value or "").strip().upper()
            u = str(txt_ubic.value or "").strip().upper()
            avisos = []
            fila_sug.controls = []
            if s:
                actual, desc, marca, un_aqui = self._info_sku(s)
                lbl_info.value = (f"{desc or 'SKU no encontrado en la maestra'}" + (f" · {marca}" if marca else "")
                                  + (f"\nHoy: {actual}" if actual else "\nHoy: sin picking asignado"))
                if actual and u and u != actual:
                    avisos.append(f"Se cambia de {actual} a {u}."
                                  + (f" En {actual} quedan {_miles(un_aqui)} UN: muévalas con «Consolidar picking»." if un_aqui else ""))
                sug = [x for x in self._sugerir(marca, 5) if x != u]
                if sug:
                    fila_sug.controls = [ft.Text("Libres sugeridas:", size=11.5, color=UI["texto_2"])] + [
                        ft.OutlinedButton(x, on_click=lambda ev, x=x: (setattr(txt_ubic, "value", x), revisar())) for x in sug]
            else:
                lbl_info.value = ""
            if u:
                info_u = next((x for x in self.datos.get("ubicaciones") or [] if x["ubicacion"] == u), None)
                if info_u is None:
                    avisos.append(f"{u} no es una ubicación de picking de esta bodega (debe ser nivel 01, ej. H-03-01).")
                else:
                    otros = [a.get("sku") for a in info_u.get("asignados") or [] if str(a.get("sku")).upper() != s]
                    if otros:
                        avisos.append(f"{u} ya es el picking de {', '.join(otros)}: quedará compartida.")
            lbl_aviso.value = "\n".join(avisos)
            self._update()

        txt_sku.on_blur = revisar
        txt_sku.on_submit = revisar
        txt_ubic.on_blur = revisar
        txt_ubic.on_submit = lambda e: guardar()

        def guardar(e=None):
            s = str(txt_sku.value or "").strip().upper()
            u = str(txt_ubic.value or "").strip().upper()
            if not s or not u:
                lbl_aviso.value = "Escriba el SKU y la ubicación."
                self._update()
                return
            try:
                r = supabase.rpc("wms_picking_fijo_guardar", {"p_bodega": self._bodega(), "p_sku": s, "p_ubicacion": u,
                                                               "p_usuario": self._usuario()}).execute().data or {}
            except Exception as ex:
                lbl_aviso.value = f"No se guardó: {self._msg(ex)}"
                self._update()
                return
            self._cerrar()
            if r.get("sin_cambio"):
                self._notificar(f"{s} ya tenía {u} como picking.", "#0284C7")
            else:
                extra = f" (antes {r['anterior']})" if r.get("anterior") else ""
                extra += f" · comparte con {r['comparte_con']}" if r.get("comparte_con") else ""
                self._notificar(f"Picking de {s}: {r.get('ubicacion')}{extra}.", "#047857")
            self.refrescar()

        self._dialogo("Asignar ubicación de picking", ft.Column([
            ft.Row([txt_sku, txt_ubic], spacing=10, wrap=True), lbl_info, fila_sug, lbl_aviso,
            ft.Text("No mueve stock. El cambio aplica de inmediato al picking, la reposición y el almacenamiento.",
                    size=11, color=UI["texto_3"]),
        ], tight=True, spacing=10), [ui_boton("Cancelar", None, self._cerrar, "texto"),
                                     ui_boton("Guardar", ft.Icons.SAVE_ROUNDED, guardar, "primario")], 560)
        if sku or ubicacion:
            revisar()

    def _confirmar_quitar(self, sku, ubic):
        def quitar(e=None):
            self._cerrar()
            try:
                supabase.rpc("wms_picking_fijo_guardar", {"p_bodega": self._bodega(), "p_sku": sku, "p_ubicacion": "",
                                                          "p_usuario": self._usuario()}).execute()
                self._notificar(f"{sku} quedó sin ubicación de picking.", "#047857")
            except Exception as ex:
                self._notificar(f"No se quitó: {self._msg(ex)}", "#B91C1C")
            self.refrescar()
        self._dialogo("Quitar picking fijo", _t(
            f"{sku} deja de tener picking en {ubic}. El picking buscará el SKU en cualquier ubicación y la reposición "
            "no tendrá destino hasta que le asigne otra. El stock no se mueve.", size=12.5),
            [ui_boton("Cancelar", None, self._cerrar, "texto"),
             ui_boton("Quitar", ft.Icons.LOCATION_OFF_OUTLINED, quitar, "peligro")], 460)

    # ------------------------------------------------------------------ Excel
    def _exportar(self, e=None):
        try:
            filas = []
            for u in self.datos.get("ubicaciones") or []:
                otros = ", ".join(f"{o.get('sku')} ({o.get('un')})" for o in u.get("otros_skus") or [])
                for a in u.get("asignados") or [{}]:
                    filas.append({"ubicacion": u["ubicacion"], "sku": a.get("sku") or "", "descripcion": a.get("descripcion") or "",
                                  "marca": a.get("marca") or "", "un_en_ubicacion": a.get("un_aqui") or 0,
                                  "un_en_bodega": a.get("un_total") or 0, "otro_stock_en_ubicacion": otros,
                                  "actualizado_por": a.get("actualizado_por") or "", "actualizado_en": _fecha(a.get("actualizado_en")) if a else ""})
            sin = [{"sku": s.get("sku"), "descripcion": s.get("descripcion"), "marca": s.get("marca"),
                    "un_en_bodega": s.get("un_total"), "ubicaciones": s.get("ubicaciones"),
                    "sugerencia": ", ".join(self._sugerir(s.get("marca"), 2, True))} for s in self.datos.get("sin_picking") or []]
            os.makedirs("reportes_recepcion", exist_ok=True)
            ruta = os.path.join("reportes_recepcion", f"Picking_fijo_{self._bodega().replace(' ', '_')}_{datetime.now():%Y%m%d_%H%M}.xlsx")
            from openpyxl.styles import Font, PatternFill
            from openpyxl.utils import get_column_letter
            with pd.ExcelWriter(ruta, engine="openpyxl") as xw:
                for hoja, df in (("Picking fijo", pd.DataFrame(filas)), ("SKU sin picking", pd.DataFrame(sin))):
                    (df if not df.empty else pd.DataFrame({"Sin registros": []})).to_excel(xw, sheet_name=hoja, index=False)
                    ws = xw.sheets[hoja]
                    for cel in ws[1]:
                        cel.font = Font(name="Arial", bold=True, color="FFFFFF")
                        cel.fill = PatternFill("solid", fgColor="1F3864")
                    for i in range(1, ws.max_column + 1):
                        ws.column_dimensions[get_column_letter(i)].width = 20
                    ws.freeze_panes = "A2"
            self._notificar(f"Excel generado: {os.path.basename(ruta)}. Para cargar cambios use las columnas sku y ubicacion.", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"No se pudo generar el Excel: {ex}", "#B91C1C")

    def _importar(self, e=None):
        self.page.run_task(self._elegir_archivo, ["xlsx", "xls", "csv"], self._procesar_excel)

    def _procesar_excel(self, ruta):
        try:
            df = pd.read_csv(ruta, dtype=str) if ruta.lower().endswith(".csv") else pd.read_excel(ruta, dtype=str)
            df.columns = [str(c).strip().lower().replace(" ", "_").replace("ó", "o") for c in df.columns]
            if "sku" not in df.columns or "ubicacion" not in df.columns:
                raise ValueError("el Excel debe tener las columnas 'sku' y 'ubicacion'")
            filas = []
            for r in df.to_dict("records"):
                s = "" if pd.isna(r.get("sku")) else str(r.get("sku")).strip().upper()
                u = "" if pd.isna(r.get("ubicacion")) else str(r.get("ubicacion")).strip().upper()
                if s:
                    filas.append((s, u))
        except Exception as ex:
            self._notificar(f"No se pudo leer el Excel: {ex}", "#B91C1C")
            return
        cambios = [(s, u) for s, u in filas if (self._asignacion_de(s)[0] or "") != u]
        if not cambios:
            self._notificar("El Excel no trae cambios: todas las asignaciones ya están así.", "#0284C7")
            return
        quitar = sum(1 for _, u in cambios if not u)
        muestra = "\n".join(f"· {s}: {self._asignacion_de(s)[0] or 'sin picking'} → {u or 'QUITAR'}" for s, u in cambios[:12])

        def aplicar(ev=None):
            self._cerrar()
            ok, errores = 0, []
            for s, u in cambios:
                try:
                    supabase.rpc("wms_picking_fijo_guardar", {"p_bodega": self._bodega(), "p_sku": s, "p_ubicacion": u,
                                                              "p_usuario": self._usuario()}).execute()
                    ok += 1
                except Exception as ex:
                    errores.append(f"{s} → {u or 'quitar'}: {self._msg(ex)}")
            self.refrescar()
            if errores:
                self._dialogo(f"{ok} cambios guardados · {len(errores)} con error", ft.Column(
                    [_t(x, size=12, color=UI["alerta"]) for x in errores[:40]], tight=True, spacing=4, scroll=ft.ScrollMode.AUTO, height=300),
                    [ui_boton("Cerrar", None, self._cerrar, "primario")], 560)
            else:
                self._notificar(f"{ok} cambios de picking fijo guardados desde Excel.", "#047857")

        self._dialogo("Cargar picking fijo desde Excel", ft.Column([
            _t(f"{len(filas)} filas leídas · {len(cambios)} cambios ({len(cambios) - quitar} asignaciones, {quitar} para quitar). "
               "Las filas iguales a lo actual se omiten.", size=12.5),
            _t(muestra + ("\n…" if len(cambios) > 12 else ""), size=12, color=UI["texto_2"]),
            _t("Cada cambio se valida (SKU en la maestra, ubicación de picking existente) y queda en el historial.",
               size=11, color=UI["texto_3"]),
        ], tight=True, spacing=10, scroll=ft.ScrollMode.AUTO), [
            ui_boton("Cancelar", None, self._cerrar, "texto"),
            ui_boton(f"Aplicar {len(cambios)} cambios", ft.Icons.CHECK_ROUNDED, aplicar, "primario")], 560)

    async def _elegir_archivo(self, exts, al_tener_ruta):
        """Selector que funciona en escritorio y en la web (Render): bytes, ruta local o subida (igual que m14)."""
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
