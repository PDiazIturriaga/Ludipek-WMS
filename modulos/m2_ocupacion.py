"""
Ocupación del CD (Almacenamiento › Ocupación CD).
La medición la hace el operador en el celular (módulo OCUPACIÓN DE BODEGA): % de uso y familia por ubicación
de rack y pallets por marca en las zonas de piso (PIA0, PIA1... CD2, MKT, PASILLO).
Aquí se ven los mismos resultados de la planilla del jefe de operaciones y se descarga el Excel con su formato.
"""
import os
from datetime import datetime

import flet as ft
from dependencias import *
from servicios.excel_ocupacion import generar_excel_ocupacion, _por_grupo, GRUPOS


def _ic(*nombres):
    """Icono seguro: el primero que exista en la versión instalada de Flet."""
    for n in nombres:
        v = getattr(ft.Icons, n, None)
        if v is not None:
            return v
    return ft.Icons.CIRCLE_OUTLINED


def _error(ex) -> str:
    t = str(getattr(ex, "message", None) or ex)
    return t.split("WMS:", 1)[1].strip() if "WMS:" in t else t


def _pct(v) -> str:
    return "—" if v is None else f"{float(v) * 100:.1f}%"


def _n(v) -> str:
    return f"{int(v or 0):,}".replace(",", ".")


class OcupacionCD:
    def __init__(self, page: ft.Page):
        self.page = page
        self.historial = []
        self.medicion_id = None
        self.resumen = {}
        self.lista = {"racks": [], "zonas": []}
        self.marcas_cat = []

        self.dd_semana = ft.Dropdown(
            label="Semana", dense=True, width=300,
            bgcolor=UI["input"], border_color=UI["borde"], focused_border_color=UI["acento"],
            text_style=ft.TextStyle(size=12, color=UI["texto"]), border_radius=6,
        )
        self.dd_semana.on_change = self._cambiar_semana
        self.dd_semana.on_select = self._cambiar_semana
        self.lbl_estado = ft.Text("", size=12, color=UI["texto_2"])

        self.k_total_cd, self.k_pallets_cd, self.k_uso_cd, self.k_libre = (ft.Text("—") for _ in range(4))
        self.k_racks, self.k_piso = ft.Text("—"), ft.Text("—")
        self.d_racks, self.d_piso, self.d_cd, self.d_libre = (ft.Text("", size=11, color=UI["texto_2"]) for _ in range(4))
        self.d_total, self.d_pallets = ft.Text("", size=11, color=UI["texto_2"]), ft.Text("", size=11, color=UI["texto_2"])

        def tabla(cols):
            return ft.DataTable(columns=[ft.DataColumn(ft.Text(c, size=12, weight=ft.FontWeight.W_600, color=UI["texto"]),
                                                       numeric=i > 0) for i, c in enumerate(cols)], rows=[])
        self.t_marcas = tabla(["Marca", "Rack", "Piso", "Total pallets", "% Uso CD"])
        self.t_grupos = tabla(["Columna planilla", "Rack", "Piso", "% Uso CD"])
        self.t_zonas = tabla(["Zona", "Capacidad", "Pallets ocupados", "% Uso", "Detalle por marca"])
        self.t_pasillos = tabla(["Pasillo", "Ubicaciones", "Revisadas", "Ocupadas", "% Uso"])
        self.t_hist = tabla(["Mes", "Semana", "Total CD", "Pallets CD", "Uso Libre%", "% Uso CD", "Total Racks",
                             "Pallets Racks", "% Uso Racks", "Total Piso", "Pallets Piso", "% Uso Piso", "Pallets Pasillo", "Origen"])

        self.btn_cerrar = ui_boton("Cerrar medición", ft.Icons.LOCK_OUTLINE_ROUNDED, self._cerrar, "secundario")
        self.btn_reabrir = ui_boton("Reabrir", ft.Icons.LOCK_OPEN_ROUNDED, self._reabrir, "texto")
        self.btn_limpiar = ui_boton("Limpiar medición", _ic("CLEANING_SERVICES_OUTLINED", "DELETE_SWEEP_OUTLINED"),
                                    self._limpiar, "texto", tooltip="Borra todo lo anotado en la semana abierta")

        kpis = ft.ResponsiveRow([
            ui_kpi(self.k_uso_cd, "% Uso CD", _ic("DONUT_LARGE_ROUNDED", "PIE_CHART_OUTLINE"), UI["acento"], self.d_cd),
            ui_kpi(self.k_pallets_cd, "Pallets CD", ft.Icons.VIEW_IN_AR_ROUNDED, UI["exito"], self.d_pallets),
            ui_kpi(self.k_total_cd, "Total CD (capacidad)", ft.Icons.WAREHOUSE_OUTLINED, "#8B5CF6", self.d_total),
            ui_kpi(self.k_libre, "Uso libre", ft.Icons.CHECK_BOX_OUTLINE_BLANK_ROUNDED, UI["texto_2"], self.d_libre),
            ui_kpi(self.k_racks, "% Uso racks", ft.Icons.VIEW_COLUMN_OUTLINED, "#0EA5E9", self.d_racks),
            ui_kpi(self.k_piso, "% Uso piso", _ic("GRID_ON_ROUNDED", "GRID_VIEW_ROUNDED"), UI["alerta"], self.d_piso),
        ], spacing=12, run_spacing=12)

        self.vista = ft.Column([
            ui_tarjeta(
                ft.Row([self.dd_semana, self.lbl_estado], spacing=14, wrap=True,
                       vertical_alignment=ft.CrossAxisAlignment.CENTER),
                titulo="Ocupación del CD", icono=_ic("STACKED_BAR_CHART_ROUNDED", "BAR_CHART_ROUNDED"),
                subtitulo="La medición se hace en el celular (módulo OCUPACIÓN DE BODEGA). "
                          "Mismos cálculos de la planilla: racks = ubicaciones con % > 0; piso = pallets × % de uso / capacidad.",
                acciones=[
                    ui_boton("Actualizar", ft.Icons.SYNC_ROUNDED, lambda e: self.cargar(), "texto"),
                    ui_boton("Zonas de piso (PIA)", _ic("TUNE_ROUNDED", "SETTINGS_ROUNDED"), self._dialogo_capacidades, "texto",
                             tooltip="Agregar, modificar, activar o desactivar zonas de piso (PIA, CD2, MKT...) y su capacidad"),
                    self.btn_limpiar, self.btn_reabrir, self.btn_cerrar,
                    ui_boton("Descargar Excel", ft.Icons.DOWNLOAD_ROUNDED, self._excel),
                ],
            ),
            kpis,
            ft.ResponsiveRow([
                ui_tarjeta(ui_tabla(self.t_marcas, 300), titulo="Uso por marca", icono=_ic("SELL_OUTLINED", "LABEL_OUTLINE"),
                           subtitulo="Rack = ubicaciones ocupadas · Piso = pallets en zonas (sin pasillo)",
                           col={"xs": 12, "lg": 7}),
                ui_tarjeta(ui_tabla(self.t_grupos, 300), titulo="Como en la planilla", icono=_ic("TABLE_CHART_OUTLINED", "TABLE_VIEW_ROUNDED"),
                           subtitulo="Inaba · America Litter · GiGwi · Premier · Resto", col={"xs": 12, "lg": 5}),
            ], spacing=12, run_spacing=12),
            ft.ResponsiveRow([
                ui_tarjeta(ui_tabla(self.t_zonas, 300), titulo="Piso de rebalse", icono=_ic("GRID_ON_ROUNDED", "GRID_VIEW_ROUNDED"),
                           col={"xs": 12, "lg": 7}),
                ui_tarjeta(ui_tabla(self.t_pasillos, 300), titulo="Racks por pasillo", icono=ft.Icons.VIEW_COLUMN_OUTLINED,
                           col={"xs": 12, "lg": 5}),
            ], spacing=12, run_spacing=12),
            ui_tarjeta(ui_tabla(self.t_hist, 380, encabezado_fijo=True), titulo="Ocupación CD por semana",
                       icono=_ic("TIMELINE_ROUNDED", "SHOW_CHART_ROUNDED"),
                       subtitulo="Semanas 2 a 40 cargadas desde la planilla; desde ahí, las medidas en el WMS."),
        ], spacing=12)

    # ------------------------------------------------------------------
    def _bodega(self) -> str:
        return obtener_bodega_activa(self.page)

    def _usuario(self) -> str:
        return str(getattr(self.page, "usuario_actual", None) or "PC")

    def _rpc(self, nombre, params):
        return supabase.rpc(nombre, params).execute().data

    def _notificar(self, texto, color="#0284C7"):
        notificar_global(self.page, texto, color)

    def cargar(self, mantener=True):
        try:
            anio = datetime.now().year
            self.historial = list(self._rpc("wms_ocupacion_historial", {"p_bodega": self._bodega(), "p_anio": anio}) or [])
            if not any(h.get("origen") == "WMS" for h in self.historial):
                # aún no se mide en el WMS: abre la semana para que el celular y el PC vean la misma
                self._rpc("wms_ocupacion_abrir", {"p_bodega": self._bodega(), "p_usuario": self._usuario()})
                self.historial = list(self._rpc("wms_ocupacion_historial", {"p_bodega": self._bodega(), "p_anio": anio}) or [])
            self.marcas_cat = list(supabase.table("wms_ocupacion_marcas").select("nombre,grupo,orden")
                                   .eq("activo", True).order("orden").execute().data or [])
        except Exception as ex:
            self._notificar(f"No se pudo leer la ocupación: {_error(ex)}", "#B91C1C")
            return
        ids = [h["id"] for h in self.historial]
        if not (mantener and self.medicion_id in ids):
            self.medicion_id = ids[-1] if ids else None
        self.dd_semana.options = [
            ft.DropdownOption(key=str(h["id"]),
                              text=f"Semana {h['semana']} · {h['mes']} · {_pct(h.get('pct_uso_cd'))}"
                                   f"{' · ABIERTA' if h.get('estado') == 'ABIERTA' else ''}"
                                   f"{' · planilla' if h.get('origen') == 'PLANILLA' else ''}")
            for h in reversed(self.historial)]
        self.dd_semana.value = str(self.medicion_id) if self.medicion_id else None
        self._cargar_medicion()

    def _cambiar_semana(self, e=None):
        try:
            self.medicion_id = int(self.dd_semana.value)
        except (TypeError, ValueError):
            return
        self._cargar_medicion()

    def _cargar_medicion(self):
        if not self.medicion_id:
            self._pintar()
            return
        try:
            self.resumen = dict(self._rpc("wms_ocupacion_resumen", {"p_medicion_id": self.medicion_id}) or {})
            self.lista = dict(self._rpc("wms_ocupacion_lista", {"p_medicion_id": self.medicion_id}) or {})
        except Exception as ex:
            self._notificar(f"No se pudo leer la medición: {_error(ex)}", "#B91C1C")
            return
        self._pintar()

    # ------------------------------------------------------------------
    def _celdas(self, valores, colores=None):
        colores = colores or {}
        return ft.DataRow(cells=[ft.DataCell(ft.Text(str(v), size=12, color=colores.get(i, UI["texto"])))
                                 for i, v in enumerate(valores)])

    def _pintar(self):
        r = self.resumen or {}
        abierta = r.get("estado") == "ABIERTA"
        planilla = r.get("origen") == "PLANILLA"
        self.btn_cerrar.visible = abierta
        self.btn_limpiar.visible = abierta and not planilla
        self.btn_reabrir.visible = (not abierta) and not planilla and bool(r)
        if r:
            rev = "" if planilla else f" · racks revisados {r.get('racks_revisados') or 0}/{r.get('racks_total_wms') or 0}"
            self.lbl_estado.value = (f"{'ABIERTA (en medición)' if abierta else 'CERRADA'}"
                                     f"{' · cargada desde la planilla' if planilla else ''}{rev}")
            self.lbl_estado.color = UI["alerta"] if abierta else UI["exito"]
        self.k_uso_cd.value = _pct(r.get("pct_uso_cd"))
        self.k_pallets_cd.value = _n(r.get("pallets_cd"))
        self.k_total_cd.value = _n(r.get("total_cd"))
        libre = None if r.get("pct_uso_cd") is None else 1 - float(r["pct_uso_cd"])
        self.k_libre.value = _pct(libre)
        self.k_racks.value = _pct(r.get("pct_uso_racks"))
        self.k_piso.value = _pct(r.get("pct_uso_piso"))
        self.d_cd.value = f"Semana {r.get('semana', '—')} · {r.get('mes', '')}"
        self.d_pallets.value = f"Racks {_n(r.get('pallets_racks'))} · Piso {_n(r.get('pallets_piso'))}"
        self.d_total.value = f"Racks {_n(r.get('total_racks'))} · Piso {_n(r.get('total_piso'))}"
        self.d_libre.value = f"{_n((r.get('total_cd') or 0) - (r.get('pallets_cd') or 0))} posiciones libres"
        self.d_racks.value = f"{_n(r.get('pallets_racks'))} de {_n(r.get('total_racks'))} ubicaciones"
        self.d_piso.value = f"{_n(r.get('pallets_piso'))} de {_n(r.get('total_piso'))} pallets · pasillo {_n(r.get('pallets_pasillo'))}"

        pallets_cd = float(r.get("pallets_cd") or 0)
        marcas = r.get("marcas") or {}
        orden = {m["nombre"]: m.get("orden", 999) for m in self.marcas_cat}
        filas = sorted(marcas.items(), key=lambda kv: (-(kv[1].get("rack", 0) + kv[1].get("piso", 0)), orden.get(kv[0], 999)))
        self.t_marcas.rows = [self._celdas([m, _n(v.get("rack")), _n(v.get("piso")), _n((v.get("rack") or 0) + (v.get("piso") or 0)),
                                            _pct(((v.get("rack") or 0) + (v.get("piso") or 0)) / pallets_cd if pallets_cd else None)])
                              for m, v in filas]
        grupos = _por_grupo(marcas, {m["nombre"]: m.get("grupo") for m in self.marcas_cat})
        self.t_grupos.rows = [self._celdas([g.title(), _n(grupos[g]["rack"]), _n(grupos[g]["piso"]),
                                            _pct((grupos[g]["rack"] + grupos[g]["piso"]) / pallets_cd if pallets_cd else None)])
                              for g in GRUPOS]

        self.t_zonas.rows = []
        for z in self.lista.get("zonas") or []:
            tot = round(sum(int(l.get("pallets") or 0) * float(l.get("pct") if l.get("pct") is not None else 1)
                            for l in z.get("lineas") or []))
            cap = int(z.get("capacidad") or 0)
            det = " · ".join(f"{l.get('familia')} {l.get('pallets')}"
                             + (f" al {float(l['pct']) * 100:.0f}%" if l.get("pct") is not None and float(l["pct"]) < 1 else "")
                             for l in z.get("lineas") or []) or \
                ("vacía" if z.get("revisada") else "sin revisar")
            self.t_zonas.rows.append(self._celdas([z.get("zona"), _n(cap) if cap else "—", _n(tot),
                                                   _pct(tot / cap) if cap else "—", det],
                                                  {4: UI["texto_2"] if z.get("revisada") else UI["alerta"]}))

        por_pasillo = {}
        for x in self.lista.get("racks") or []:
            p = por_pasillo.setdefault(x.get("pasillo") or "?", [0, 0, 0])
            p[0] += 1
            if x.get("pct") is not None:
                p[1] += 1
                if float(x["pct"]) > 0:
                    p[2] += 1
        self.t_pasillos.rows = [self._celdas([k, _n(v[0]), _n(v[1]), _n(v[2]), _pct(v[2] / v[0] if v[0] else None)],
                                             {2: UI["exito"] if v[1] == v[0] else UI["alerta"]})
                                for k, v in sorted(por_pasillo.items())]
        if planilla:
            self.t_pasillos.rows = [self._celdas(["Semana cargada desde la planilla: sin detalle por ubicación", "", "", "", ""],
                                                 {0: UI["texto_2"]})]

        self.t_hist.rows = []
        for h in reversed(self.historial):
            tr, tp = int(h.get("total_racks") or 0), int(h.get("total_piso") or 0)
            sel = h["id"] == self.medicion_id
            self.t_hist.rows.append(ft.DataRow(
                selected=sel,
                on_select_change=lambda e, i=h["id"]: self._elegir(i),
                cells=[ft.DataCell(ft.Text(str(v), size=12, color=UI["acento"] if sel else UI["texto"])) for v in [
                    h.get("mes"), h.get("semana"), _n(h.get("total_cd")), _n(h.get("pallets_cd")),
                    _pct(None if h.get("pct_uso_cd") is None else 1 - float(h["pct_uso_cd"])), _pct(h.get("pct_uso_cd")),
                    _n(tr), _n(h.get("pallets_racks")), _pct(h.get("pct_uso_racks")), _n(tp), _n(h.get("pallets_piso")),
                    _pct(h.get("pct_uso_piso")), _n(h.get("pallets_pasillo")),
                    ("WMS" + (" (abierta)" if h.get("estado") == "ABIERTA" else "")) if h.get("origen") == "WMS" else "Planilla"]]))
        try:
            self.page.update()
        except Exception:
            pass

    def _elegir(self, med_id):
        self.medicion_id = med_id
        self.dd_semana.value = str(med_id)
        self._cargar_medicion()

    # ------------------------------------------------------------------
    def _confirmar(self, titulo, texto, al_aceptar, etiqueta="Aceptar"):
        def ok(e):
            self.page.pop_dialog()
            al_aceptar()
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=ft.Text(titulo, size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=440, content=ft.Text(texto, size=13, color=UI["texto_2"])),
            actions=[ui_boton("Cancelar", None, lambda e: self.page.pop_dialog(), "texto"), ui_boton(etiqueta, None, ok)],
            actions_alignment=ft.MainAxisAlignment.END))

    def _cerrar(self, e=None):
        r = self.resumen or {}
        falt = int(r.get("racks_total_wms") or 0) - int(r.get("racks_revisados") or 0)
        texto = ("Se guardan los totales de la semana y ya no se puede medir desde el celular. "
                 + (f"Quedan {falt} ubicaciones de rack sin revisar: cuentan como libres." if falt > 0 else ""))

        def hacer():
            try:
                self._rpc("wms_ocupacion_cerrar", {"p_medicion_id": self.medicion_id, "p_usuario": self._usuario()})
                self._notificar("Medición cerrada.", "#047857")
                self.cargar()
            except Exception as ex:
                self._notificar(f"No se pudo cerrar: {_error(ex)}", "#B91C1C")
        self._confirmar(f"Cerrar semana {r.get('semana')}", texto, hacer, "Cerrar medición")

    def _limpiar(self, e=None):
        r = self.resumen or {}

        def hacer():
            try:
                self._rpc("wms_ocupacion_limpiar", {"p_medicion_id": self.medicion_id, "p_usuario": self._usuario()})
                self._notificar("Medición limpia: todas las ubicaciones quedan sin revisar.", "#047857")
                self.cargar()
            except Exception as ex:
                self._notificar(f"No se pudo limpiar: {_error(ex)}", "#B91C1C")
        self._confirmar(f"Limpiar semana {r.get('semana')}",
                        "Se borra TODO lo anotado en racks y piso de esta semana. No se puede deshacer.", hacer, "Limpiar todo")

    def _reabrir(self, e=None):
        def hacer():
            try:
                self._rpc("wms_ocupacion_reabrir", {"p_medicion_id": self.medicion_id, "p_usuario": self._usuario()})
                self._notificar("Medición reabierta: se puede corregir desde el celular.", "#047857")
                self.cargar()
            except Exception as ex:
                self._notificar(f"No se pudo reabrir: {_error(ex)}", "#B91C1C")
        self._confirmar("Reabrir medición", "La semana vuelve a quedar abierta para corregirla desde el celular.", hacer, "Reabrir")

    def _dialogo_capacidades(self, e=None):
        """Zonas de piso (PIA0, PIA1... CD2, MKT, PASILLO): nombre, capacidad, orden y activa/inactiva, y agregar zonas.
        El celular lee las zonas ACTIVAS de esta tabla (wms_ocupacion_lista) al abrir Ocupación o tocar Actualizar.
        Una zona no se borra (las semanas anteriores la usan): se desactiva."""
        try:
            zonas = list(supabase.table("wms_ocupacion_zonas").select("codigo,nombre,tipo,capacidad,orden,activo")
                         .eq("bodega", self._bodega()).order("orden").execute().data or [])
        except Exception as ex:
            self._notificar(f"No se pudieron leer las zonas: {_error(ex)}", "#B91C1C")
            return

        def campo(valor, ancho, etiqueta=None, numero=False, deshabilitado=False):
            return ft.TextField(value=str(valor if valor is not None else ""), width=ancho, dense=True, label=etiqueta,
                                text_align=ft.TextAlign.RIGHT if numero else ft.TextAlign.LEFT, disabled=deshabilitado,
                                bgcolor=UI["input"], border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]))

        lbl_total = ft.Text("", size=12, weight=ft.FontWeight.W_600, color=UI["acento"])
        editores = []

        def recalcular(ev=None):
            tot = 0
            for ed in editores:
                if ed["tipo"] == "PISO" and ed["activo"].value:
                    try:
                        tot += int(str(ed["cap"].value or "0").strip() or 0)
                    except ValueError:
                        pass
            lbl_total.value = f"Total piso (zonas activas): {tot:,} pallets".replace(",", ".")
            try:
                lbl_total.update()
            except Exception:
                pass

        filas = [ft.Row([ft.Text(t, width=w, size=11, weight=ft.FontWeight.W_600, color=UI["texto_2"]) for t, w in
                         [("Código", 80), ("Nombre", 200), ("Capacidad", 95), ("Orden", 70), ("Activa", 70)]], spacing=8)]
        for z in zonas:
            pasillo = z.get("tipo") == "PASILLO"
            ed = {"codigo": z["codigo"], "tipo": z.get("tipo") or "PISO", "orig": z,
                  "nombre": campo(z.get("nombre") or "", 200),
                  "cap": campo(z.get("capacidad") or 0, 95, numero=True, deshabilitado=pasillo),
                  "orden": campo(z.get("orden") or 0, 70, numero=True),
                  "activo": ft.Switch(value=bool(z.get("activo")), active_color=UI["exito"])}
            ed["cap"].on_change = recalcular
            ed["activo"].on_change = recalcular
            editores.append(ed)
            filas.append(ft.Row([
                ft.Text(z["codigo"] + (" (pasillo)" if pasillo else ""), width=80, size=12, weight=ft.FontWeight.W_600,
                        color=UI["texto"] if z.get("activo") else UI["texto_3"]),
                ed["nombre"], ed["cap"], ed["orden"], ft.Container(ed["activo"], width=70),
            ], spacing=8, vertical_alignment=ft.CrossAxisAlignment.CENTER))

        orden_sig = max([int(z.get("orden") or 0) for z in zonas] or [0]) + 10
        nuevo_cod = campo("", 80, "Código")
        nuevo_nom = campo("", 200, "Nombre")
        nuevo_cap = campo("", 95, "Capacidad", numero=True)
        nuevo_ord = campo(orden_sig, 70, "Orden", numero=True)
        recalcular()

        def entero(tf, nombre):
            try:
                v = int(str(tf.value or "0").strip() or 0)
            except ValueError:
                raise ValueError(f"{nombre} debe ser un número entero.")
            if v < 0:
                raise ValueError(f"{nombre} no puede ser negativo.")
            return v

        def guardar(ev):
            cambios, nueva = [], None
            try:
                for ed in editores:
                    o = ed["orig"]
                    datos = {"nombre": (ed["nombre"].value or "").strip() or ed["codigo"],
                             "orden": entero(ed["orden"], f"El orden de {ed['codigo']}"),
                             "activo": bool(ed["activo"].value)}
                    if ed["tipo"] != "PASILLO":
                        datos["capacidad"] = entero(ed["cap"], f"La capacidad de {ed['codigo']}")
                    if any(datos[k] != (o.get(k) if k != "nombre" else (o.get("nombre") or "")) for k in datos):
                        cambios.append((ed["codigo"], datos))
                cod = " ".join((nuevo_cod.value or "").upper().split())
                if cod:
                    if any(z["codigo"].upper() == cod for z in zonas):
                        raise ValueError(f"La zona {cod} ya existe: modifíquela o actívela en la lista.")
                    nueva = {"bodega": self._bodega(), "codigo": cod, "nombre": (nuevo_nom.value or "").strip() or cod,
                             "tipo": "PISO", "capacidad": entero(nuevo_cap, "La capacidad de la zona nueva"),
                             "orden": entero(nuevo_ord, "El orden de la zona nueva"), "activo": True}
            except ValueError as ex:
                self._notificar(str(ex), "#D97706")
                return
            if not cambios and not nueva:
                self.page.pop_dialog()
                return
            try:
                for cod, datos in cambios:
                    supabase.table("wms_ocupacion_zonas").update(datos).eq("bodega", self._bodega()).eq("codigo", cod).execute()
                if nueva:
                    supabase.table("wms_ocupacion_zonas").insert(nueva).execute()
            except Exception as ex:
                self._notificar(f"No se guardó: {_error(ex)}", "#B91C1C")
                return
            self.page.pop_dialog()
            partes = [f"{len(cambios)} zona(s) modificada(s)"] if cambios else []
            if nueva:
                partes.append(f"zona {nueva['codigo']} agregada")
            texto = ", ".join(partes)
            self._notificar(texto[:1].upper() + texto[1:] + ". En el celular se ve al abrir Ocupación o tocar Actualizar.",
                            "#047857")
            self.cargar()

        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"],
            title=ft.Text("Zonas de piso (PIA, CD2, MKT...)", size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=600, content=ft.Column(
                [ft.Text("Total Piso de la planilla = suma de la capacidad de las zonas activas. Una zona inactiva no aparece en "
                         "el celular ni suma capacidad; lo ya anotado en ella se mantiene. Las semanas cerradas guardan su total.",
                         size=12, color=UI["texto_2"]),
                 lbl_total] + filas + [
                    ft.Divider(color=UI["borde"]),
                    ft.Text("Agregar zona de piso", size=12.5, weight=ft.FontWeight.W_600, color=UI["texto"]),
                    ft.Row([nuevo_cod, nuevo_nom, nuevo_cap, nuevo_ord], spacing=8),
                ], tight=True, spacing=8, scroll=ft.ScrollMode.AUTO)),
            actions=[ui_boton("Cancelar", None, lambda e: self.page.pop_dialog(), "texto"), ui_boton("Guardar", None, guardar)],
            actions_alignment=ft.MainAxisAlignment.END))

    def _excel(self, e=None):
        if not self.resumen:
            self._notificar("No hay medición para exportar.", "#D97706")
            return
        try:
            semanas = []
            for h in self.historial:
                if h.get("origen") == "WMS":
                    semanas.append((h["id"], list(self._rpc("wms_ocupacion_detalle_medicion", {"p_medicion_id": h["id"]}) or [])))
            os.makedirs("reportes_recepcion", exist_ok=True)
            r = self.resumen
            ruta = os.path.join("reportes_recepcion",
                                f"Ocupacion_de_CD_{self._bodega().replace(' ', '_')}_S{int(r.get('semana') or 0):02d}_"
                                f"{datetime.now().strftime('%Y%m%d_%H%M')}.xlsx")
            generar_excel_ocupacion(ruta, r, self.lista, self.historial, semanas,
                                    {m["nombre"]: m.get("grupo") for m in self.marcas_cat},
                                    [m["nombre"] for m in self.marcas_cat])
            self._notificar(f"Excel generado: {os.path.basename(ruta)}", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"Error generando el Excel: {_error(ex)}", "#B91C1C")
