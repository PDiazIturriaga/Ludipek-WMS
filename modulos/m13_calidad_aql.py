"""
Calidad AQL (MIL-STD-105E) — módulo aparte (script 76).
La auditoría se hace en el celular frente al rack (sorteo o producto escaneado). Aquí:
  1. Auditorías: historial con filtros, detalle, PDF corporativo, registro de la acción ante un rechazo, Excel.
  2. Por proveedor: % de rechazo, defectos y tipos de defecto más frecuentes.
  3. Avisos por correo: destinatarios de los avisos de rechazo y estado de los envíos.
"""
import os
import re
from datetime import date, datetime, timedelta

import flet as ft
from dependencias import *
from servicios.calidad_aql import pdf_auditoria, excel_historial, nombre_pdf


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


def _pct(v) -> str:
    return "—" if v is None else f"{float(v) * 100:.1f}%"


def _fecha(v, hora=False) -> str:
    s = str(v or "")
    if len(s) < 10:
        return s
    return f"{s[8:10]}-{s[5:7]}-{s[0:4]}" + (f" {s[11:16]}" if hora and len(s) >= 16 else "")


COLOR_EST = {"APROBADO": "#10B981", "RECHAZADO": "#F87171", "EN_CURSO": "#F59E0B", "ANULADA": "#94A3B8"}


class CalidadAqlModulo:
    def __init__(self, page: ft.Page, tarjetas_adaptables=None, kpis_adaptables=None):
        self.page = page
        self.lista = []
        self.resumen = {}
        self._sub = 0

        def campo(label, valor="", ancho=150):
            return ft.TextField(label=label, value=valor, dense=True, width=ancho, bgcolor=UI["input"], border_color=UI["borde"],
                                text_style=ft.TextStyle(size=12, color=UI["texto"]))

        def tabla(cols, numericas=()):
            return ft.DataTable(columns=[ft.DataColumn(ft.Text(c, size=12, weight=ft.FontWeight.W_600, color=UI["texto"]),
                                                       numeric=i in numericas) for i, c in enumerate(cols)], rows=[])
        hoy = date.today()
        self.txt_desde = campo("Desde (dd-mm-aaaa)", (hoy - timedelta(days=30)).strftime("%d-%m-%Y"))
        self.txt_hasta = campo("Hasta (dd-mm-aaaa)", hoy.strftime("%d-%m-%Y"))
        self.dd_estado = ft.Dropdown(label="Estado", dense=True, width=180, value="TODOS", bgcolor=UI["input"], border_color=UI["borde"],
                                     text_style=ft.TextStyle(size=12, color=UI["texto"]), border_radius=6,
                                     options=[ft.DropdownOption(key=k, text=t) for k, t in (
                                         ("TODOS", "Todos"), ("RECHAZADO", "Rechazados"), ("SIN_REVISAR", "Rechazos sin acción"),
                                         ("APROBADO", "Aprobados"), ("EN_CURSO", "En curso"), ("ANULADA", "Anuladas"))])
        self.dd_estado.on_change = lambda e: self._pintar()
        self.dd_estado.on_select = lambda e: self._pintar()
        self.txt_buscar = campo("Buscar SKU, proveedor, OC, contenedor", "", 280)
        self.txt_buscar.on_change = lambda e: self._pintar()

        self.k_total, self.k_aprob, self.k_rech, self.k_pend = (ft.Text("—") for _ in range(4))
        self.d_total, self.d_aprob, self.d_rech, self.d_pend = (ft.Text("", size=11, color=UI["texto_2"]) for _ in range(4))
        self.t_aud = tabla(["Código", "Fecha", "SKU", "Lote", "Ubicación", "Proveedor", "OC", "Contenedor", "Lote UN", "Muestra",
                            "Crít.", "May.", "Men.", "Estado", "Acción", "Auditor"], numericas=(8, 9, 10, 11, 12))
        filtros = ft.Row([self.txt_desde, self.txt_hasta, self.dd_estado, self.txt_buscar,
                          ui_boton("Aplicar", ft.Icons.FILTER_ALT_ROUNDED, lambda e: self.refrescar(), "secundario")],
                         spacing=10, wrap=True)
        self.vista_aud = ft.Column([
            ui_tarjeta(filtros, titulo="Auditorías de calidad AQL", icono=_ic("FACT_CHECK_ROUNDED", "VERIFIED_ROUNDED"),
                       subtitulo="MIL-STD-105E sobre stock en rack · Crítico 0,65 · Mayor 2,5 · Menor 4,0. Clic en una fila para ver el detalle y el PDF.",
                       acciones=[ui_boton("Excel historial", ft.Icons.DOWNLOAD_ROUNDED, self._excel, "secundario")]),
            ft.ResponsiveRow([
                ui_kpi(self.k_total, "Auditorías", _ic("FACT_CHECK_ROUNDED", "CHECKLIST_ROUNDED"), UI["acento"], self.d_total),
                ui_kpi(self.k_aprob, "Aprobadas", _ic("VERIFIED_ROUNDED", "CHECK_CIRCLE_ROUNDED"), UI["exito"], self.d_aprob),
                ui_kpi(self.k_rech, "Rechazadas", _ic("CANCEL_ROUNDED", "HIGHLIGHT_OFF_ROUNDED"), UI["peligro"], self.d_rech),
                ui_kpi(self.k_pend, "Rechazos sin acción", _ic("PENDING_ACTIONS_ROUNDED", "WARNING_AMBER_ROUNDED"), UI["alerta"], self.d_pend),
            ], spacing=12, run_spacing=12),
            ui_tarjeta(ui_tabla(self.t_aud, 520, encabezado_fijo=True), titulo="Historial", icono=_ic("HISTORY_ROUNDED", "LIST_ROUNDED")),
        ], spacing=12)

        self.t_prov = tabla(["Proveedor", "Auditorías", "Rechazadas", "% rechazo", "Críticos", "Mayores", "Menores", "UN revisadas"],
                            numericas=(1, 2, 3, 4, 5, 6, 7))
        self.t_tipos = tabla(["Tipo de defecto", "Veces"], numericas=(1,))
        self.vista_prov = ft.Column([
            ui_tarjeta(ft.Text("Mismo período y bodega de la pestaña Auditorías. Los proveedores con rechazos tienen más "
                               "probabilidad de salir en el sorteo del celular.", size=12, color=UI["texto_2"]),
                       titulo="Calidad por proveedor", icono=_ic("STOREFRONT_ROUNDED", "BUSINESS_ROUNDED")),
            ft.ResponsiveRow([
                ui_tarjeta(ui_tabla(self.t_prov, 460, encabezado_fijo=True), titulo="Ranking por proveedor",
                           icono=_ic("LEADERBOARD_ROUNDED", "BAR_CHART_ROUNDED"), col={"xs": 12, "xl": 8}),
                ui_tarjeta(ui_tabla(self.t_tipos, 460), titulo="Defectos más frecuentes",
                           icono=_ic("REPORT_PROBLEM_ROUNDED", "WARNING_AMBER_ROUNDED"), col={"xs": 12, "xl": 4}),
            ], spacing=12, run_spacing=12),
        ], spacing=12)

        self.txt_correo = campo("Correo", "", 260)
        self.txt_nombre = campo("Nombre (opcional)", "", 200)
        self.col_dest = ft.Column(spacing=6)
        self.t_avisos = tabla(["Código", "Fecha", "SKU", "Proveedor", "Aviso", "Enviado a", "Error"])
        self.vista_avisos = ft.Column([
            ui_tarjeta(ft.Column([
                ft.Text("Cuando una auditoría sale RECHAZADA se envía un correo con el PDF a estas personas. "
                        "Lo envía el programa del PC en segundo plano (mismo correo de los reportes de recepción). "
                        "El stock no se bloquea.", size=12, color=UI["texto_2"]),
                ft.Row([self.txt_correo, self.txt_nombre, ui_boton("Agregar", ft.Icons.PERSON_ADD_ALT_1_ROUNDED, self._agregar_dest)],
                       spacing=10, wrap=True),
                self.col_dest,
            ], spacing=10), titulo="Destinatarios de avisos de rechazo", icono=_ic("MARK_EMAIL_UNREAD_ROUNDED", "EMAIL_ROUNDED")),
            ui_tarjeta(ui_tabla(self.t_avisos, 360), titulo="Avisos de rechazo enviados", icono=_ic("OUTBOX_ROUNDED", "SEND_ROUNDED")),
        ], spacing=12)

        self.contenedor = ft.Container(content=self.vista_aud)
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
        self._sub = idx if idx in (0, 1, 2) else 0
        self.contenedor.content = [self.vista_aud, self.vista_prov, self.vista_avisos][self._sub]
        self.refrescar()

    def refrescar(self, e=None):
        d, h = self._rango()
        try:
            self.lista = list(self._rpc("wms_aql_lista", {"p_bodega": self._bodega(), "p_desde": d.isoformat(), "p_hasta": h.isoformat()}) or [])
            self.resumen = dict(self._rpc("wms_aql_resumen", {"p_bodega": self._bodega(), "p_desde": d.isoformat(), "p_hasta": h.isoformat()}) or {})
        except Exception as ex:
            self._notificar(f"No se pudieron leer las auditorías: {_error(ex)}", "#B91C1C")
            return
        if self._sub == 2:
            self._cargar_destinatarios()
        self._pintar()

    # ------------------------------------------------------------------
    def _filtradas(self):
        est = self.dd_estado.value or "TODOS"
        q = str(self.txt_buscar.value or "").strip().upper()
        out = []
        for a in self.lista:
            if est == "SIN_REVISAR":
                if not (a.get("estado") == "RECHAZADO" and not a.get("revisado_en")):
                    continue
            elif est != "TODOS" and a.get("estado") != est:
                continue
            if q and q not in " ".join(str(a.get(k) or "") for k in ("sku", "proveedor", "numero_oc", "contenedor", "lote",
                                                                      "descripcion", "codigo", "ubicacion", "lpn")).upper():
                continue
            out.append(a)
        return out

    def _pintar(self):
        r = self.resumen or {}
        tot = int(r.get("total") or 0)
        self.k_total.value = _n(tot)
        self.d_total.value = f"{_n(r.get('unidades_revisadas'))} UN revisadas en el período"
        self.k_aprob.value = _n(r.get("aprobadas"))
        self.d_aprob.value = _pct(int(r.get("aprobadas") or 0) / tot if tot else None) + " de aprobación"
        self.k_rech.value = _n(r.get("rechazadas"))
        df = r.get("defectos") or {}
        self.d_rech.value = f"Defectos: {_n(df.get('criticos'))} crít. · {_n(df.get('mayores'))} may. · {_n(df.get('menores'))} men."
        self.k_pend.value = _n(r.get("rechazos_sin_revisar"))
        self.d_pend.value = "Registre la acción tomada (reclamo, revisión del lote…)"

        self.t_aud.rows = []
        for a in self._filtradas()[:800]:
            est = a.get("estado")
            accion = a.get("accion") or ("PENDIENTE" if est == "RECHAZADO" else "")
            self.t_aud.rows.append(ft.DataRow(
                on_select_change=lambda e, x=a: self._detalle(x),
                cells=[ft.DataCell(ft.Text(str(v if v is not None else ""), size=12, color=c)) for v, c in [
                    (a.get("codigo"), UI["texto"]), (_fecha(a.get("cerrado_en") or a.get("creado_en"), True), UI["texto_2"]),
                    (a.get("sku"), UI["texto"]), (a.get("lote"), UI["texto"]), (a.get("ubicacion"), UI["texto_2"]),
                    ((a.get("proveedor") or "—")[:28], UI["texto"]), (a.get("numero_oc") or "—", UI["texto_2"]),
                    (a.get("contenedor") or "—", UI["texto_2"]), (_n(a.get("lote_unidades")), UI["texto"]),
                    (_n(a.get("muestra")), UI["texto"]),
                    (a.get("criticos") if a.get("criticos") is not None else "—", UI["peligro"] if (a.get("criticos") or 0) else UI["texto"]),
                    (a.get("mayores") if a.get("mayores") is not None else "—", UI["alerta"] if (a.get("mayores") or 0) else UI["texto"]),
                    (a.get("menores") if a.get("menores") is not None else "—", UI["texto"]),
                    ("EN CURSO" if est == "EN_CURSO" else est, COLOR_EST.get(est, UI["texto"])),
                    (accion[:30], UI["alerta"] if accion == "PENDIENTE" else UI["texto_2"]),
                    (a.get("auditor"), UI["texto_2"])]]))
        if not self.t_aud.rows:
            self.t_aud.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text("Sin auditorías para este filtro.", size=12, color=UI["texto_2"]))]
                                          + [ft.DataCell(ft.Text("")) for _ in range(15)])]

        self.t_prov.rows = []
        for p in r.get("proveedores") or []:
            pr = float(p.get("pct_rechazo") or 0)
            self.t_prov.rows.append(ft.DataRow(cells=[ft.DataCell(ft.Text(str(v), size=12, color=c)) for v, c in [
                (p.get("proveedor"), UI["texto"]), (_n(p.get("auditorias")), UI["texto"]),
                (_n(p.get("rechazadas")), UI["peligro"] if p.get("rechazadas") else UI["texto"]),
                (_pct(pr), UI["peligro"] if pr >= 0.2 else (UI["alerta"] if pr > 0 else UI["exito"])),
                (_n(p.get("criticos")), UI["texto"]), (_n(p.get("mayores")), UI["texto"]), (_n(p.get("menores")), UI["texto"]),
                (_n(p.get("unidades_revisadas")), UI["texto"])]]))
        self.t_tipos.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text(str(t.get("tipo")), size=12, color=UI["texto"])),
                                               ft.DataCell(ft.Text(_n(t.get("veces")), size=12, color=UI["texto"]))])
                             for t in r.get("tipos_defecto") or []]

        self.t_avisos.rows = []
        for a in [x for x in self.lista if x.get("estado") == "RECHAZADO"][:200]:
            av = a.get("aviso_estado") or "—"
            self.t_avisos.rows.append(ft.DataRow(cells=[ft.DataCell(ft.Text(str(v or ""), size=12, color=c)) for v, c in [
                (a.get("codigo"), UI["texto"]), (_fecha(a.get("cerrado_en"), True), UI["texto_2"]), (a.get("sku"), UI["texto"]),
                ((a.get("proveedor") or "—")[:28], UI["texto"]),
                (av, UI["exito"] if av == "ENVIADO" else (UI["peligro"] if av == "ERROR" else UI["alerta"])),
                (a.get("aviso_enviado_a") or "", UI["texto_2"]), ((a.get("aviso_error") or "")[:60], UI["peligro"])]]))
        self._update()

    # ------------------------------------------------------------------
    def _detalle(self, a):
        traz = (a.get("trazabilidad") or {})
        p = traz.get("principal") or {}

        def linea(et, v):
            return ft.Row([ft.Text(et, size=12, color=UI["texto_2"], width=130),
                           ft.Text(str(v) if v not in (None, "") else "—", size=12.5, color=UI["texto"], weight=ft.FontWeight.W_600,
                                   expand=True, selectable=True)], spacing=8)
        rec = traz.get("recepciones") or []
        t_rec = ft.DataTable(columns=[ft.DataColumn(ft.Text(c, size=11.5, color=UI["texto"])) for c in
                                      ("LPN", "Fecha", "Proveedor", "OC", "Contenedor", "UN")],
                             rows=[ft.DataRow(cells=[ft.DataCell(ft.Text(str(v or ""), size=11.5, color=UI["texto"])) for v in (
                                 r.get("lpn"), _fecha(r.get("fecha")), r.get("proveedor"), r.get("numero_oc"), r.get("contenedor"),
                                 _n(r.get("unidades")))]) for r in rec[:10]], column_spacing=14)
        est = a.get("estado")
        txt_accion = ft.TextField(label="Acción tomada con el rechazo (reclamo al proveedor, revisión del lote, retiro...)",
                                  value=a.get("accion") or "", multiline=True, min_lines=2, dense=True, bgcolor=UI["input"],
                                  border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]))

        def guardar_accion(e):
            try:
                self._rpc("wms_aql_marcar_revisado", {"p_id": a["id"], "p_accion": txt_accion.value, "p_usuario": self._usuario()})
                self._cerrar_dialogo()
                self._notificar(f"Acción registrada en {a.get('codigo')}.", "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se guardó: {_error(ex)}", "#B91C1C")

        def pdf(e):
            try:
                os.makedirs("reportes_recepcion", exist_ok=True)
                ruta = os.path.join("reportes_recepcion", nombre_pdf(a))
                pdf_auditoria(a, ruta)
                descargar_o_abrir_archivo(self.page, ruta)
            except Exception as ex:
                self._notificar(f"No se generó el PDF: {_error(ex)}", "#B91C1C")

        contenido = [
            ft.Text(f"{'EN CURSO' if est == 'EN_CURSO' else est}", size=16, weight=ft.FontWeight.W_700, color=COLOR_EST.get(est, UI["texto"])),
            linea("Selección", a.get("motivo_seleccion")),
            linea("Producto", f"{a.get('sku')} · {a.get('descripcion') or ''}"),
            linea("Lote / vence", f"{a.get('lote')} · {_fecha(a.get('vencimiento'))}"),
            linea("Ubicación / LPN", f"{a.get('ubicacion') or '—'} · {a.get('lpn') or '—'}"),
            linea("Proveedor", p.get("proveedor") or a.get("proveedor")),
            linea("OC / factura", f"{p.get('numero_oc') or '—'} · {p.get('factura') or '—'}"),
            linea("Contenedor / ASN", f"{p.get('contenedor') or '—'} · {p.get('asn') or '—'}"),
            linea("Recepción", f"{_fecha(p.get('fecha_recepcion'), True)} · LPN {p.get('lpn_recepcion') or '—'}"),
            linea("Plan", f"Lote {_n(a.get('lote_unidades'))} UN · nivel {a.get('nivel')} · letra {a.get('letra') or '—'} · muestra {a.get('muestra') or '—'} UN"),
            linea("Ac / Re", f"Crítico {a.get('ac_critico')}/{a.get('re_critico')} · Mayor {a.get('ac_mayor')}/{a.get('re_mayor')} · "
                             f"Menor {a.get('ac_menor')}/{a.get('re_menor')}" if a.get("nivel") != "PERSONALIZADO"
                  else f"Personalizado · muestra {a.get('resultado_manual') or '—'}"),
            linea("Encontrados", f"Críticos {a.get('criticos') or 0} · Mayores {a.get('mayores') or 0} · Menores {a.get('menores') or 0}"),
            linea("Tipos de defecto", "; ".join(a.get("defectos") or []) or "—"),
            linea("Observación", a.get("observacion")),
            linea("Auditor", f"{a.get('auditor') or '—'} · {_fecha(a.get('cerrado_en') or a.get('creado_en'), True)}"),
        ]
        if a.get("anulado_motivo"):
            contenido.append(linea("Anulada", a.get("anulado_motivo")))
        if rec:
            contenido += [ft.Text(f"Recepciones de este SKU + lote ({traz.get('pallets_recibidos') or len(rec)} pallets)",
                                  size=12.5, weight=ft.FontWeight.W_700, color=UI["texto"]), t_rec]
        acciones = [ui_boton("PDF", ft.Icons.PICTURE_AS_PDF_ROUNDED, pdf, "secundario")]
        if est == "RECHAZADO":
            if a.get("revisado_en"):
                contenido.append(linea("Revisado", f"{a.get('revisado_por')} · {_fecha(a.get('revisado_en'), True)}"))
            contenido.append(txt_accion)
            acciones.append(ui_boton("Guardar acción", ft.Icons.SAVE_ROUNDED, guardar_accion))
        acciones.append(ui_boton("Cerrar", None, self._cerrar_dialogo, "texto"))
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=ft.Text(f"{a.get('codigo')} · {a.get('sku')}", size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=760, height=560, content=ft.Column(contenido, spacing=6, scroll=ft.ScrollMode.AUTO)),
            actions=acciones, actions_alignment=ft.MainAxisAlignment.END))

    def _excel(self, e=None):
        try:
            d, h = self._rango()
            os.makedirs("reportes_recepcion", exist_ok=True)
            ruta = os.path.join("reportes_recepcion", f"Historial_Auditorias_AQL_{d:%Y%m%d}_{h:%Y%m%d}.xlsx")
            excel_historial(self._filtradas(), ruta, f"({d:%d-%m-%Y} a {h:%d-%m-%Y})")
            self._notificar(f"Excel generado: {os.path.basename(ruta)}", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"Error generando el Excel: {_error(ex)}", "#B91C1C")

    # ------------------------------------------------------------------
    def _cargar_destinatarios(self):
        try:
            filas = supabase.table("wms_destinatarios_reportes").select("*").eq("tipo", "CALIDAD_AQL").order("correo").execute().data or []
        except Exception as ex:
            self._notificar(f"No se pudieron leer los destinatarios: {_error(ex)}", "#B91C1C")
            filas = []
        self.col_dest.controls = []
        for f in filas:
            sw = ft.Switch(value=bool(f.get("activo")), active_color=UI["acento"])

            def cambiar(e, i=f["id"], sw=sw):
                try:
                    supabase.table("wms_destinatarios_reportes").update({"activo": bool(sw.value)}).eq("id", i).execute()
                except Exception as ex:
                    self._notificar(f"No se pudo cambiar: {_error(ex)}", "#B91C1C")
            sw.on_change = cambiar

            def quitar(e, i=f["id"]):
                try:
                    supabase.table("wms_destinatarios_reportes").delete().eq("id", i).execute()
                except Exception as ex:
                    self._notificar(f"No se pudo quitar: {_error(ex)}", "#B91C1C")
                self._cargar_destinatarios()
                self._update()
            self.col_dest.controls.append(ft.Container(
                padding=ft.Padding.symmetric(horizontal=10, vertical=4), bgcolor=UI["card_alt"], border_radius=6,
                content=ft.Row([sw, ft.Text(f.get("correo"), size=12.5, color=UI["texto"], expand=True),
                                ft.Text(f.get("nombre") or "", size=12, color=UI["texto_2"]),
                                ft.IconButton(ft.Icons.DELETE_OUTLINE_ROUNDED, icon_color=UI["peligro"], icon_size=18, on_click=quitar)],
                               vertical_alignment=ft.CrossAxisAlignment.CENTER)))
        if not filas:
            self.col_dest.controls = [ft.Text("Sin destinatarios: los avisos quedan en cola hasta que agregue uno.",
                                              size=12, color=UI["alerta"])]

    def _agregar_dest(self, e=None):
        correo = str(self.txt_correo.value or "").strip().lower()
        if not re.match(r"^[^@\s]+@[^@\s]+\.[^@\s]+$", correo):
            self._notificar("Correo no válido.", "#D97706")
            return
        try:
            supabase.table("wms_destinatarios_reportes").upsert(
                {"tipo": "CALIDAD_AQL", "correo": correo, "nombre": str(self.txt_nombre.value or "").strip() or None, "activo": True},
                on_conflict="tipo,correo").execute()
        except Exception as ex:
            self._notificar(f"No se pudo agregar: {_error(ex)}", "#B91C1C")
            return
        self.txt_correo.value, self.txt_nombre.value = "", ""
        self._cargar_destinatarios()
        self._update()
