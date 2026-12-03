"""
LUDIPEK WMS · Llegadas de contenedores (script 82).
Módulo propio, separado de Recepción:
  1. Calendario de llegadas: cada día con los contenedores que llegan (hora · contenedor · OC). Clic en un
     contenedor muestra su OC (NetSuite), el PL contra lo recibido y permite reprogramar o cancelar la cita.
  2. Agenda y reportes: el panel de recepciones (agendar desde el correo, lo recibido, lo esperado y el
     reporte automático), el mismo que antes estaba dentro de Recepción.
"""
import calendar
from datetime import date, datetime, timedelta

import flet as ft
from dependencias import (supabase, UI, ui_boton, ui_tarjeta, ui_tabla, ui_kpi, notificar_global,
                          obtener_bodega_activa, formatear_fecha_hora_chile)

MESES = ["Enero", "Febrero", "Marzo", "Abril", "Mayo", "Junio", "Julio", "Agosto", "Septiembre",
         "Octubre", "Noviembre", "Diciembre"]
DIAS = ["Lu", "Ma", "Mi", "Ju", "Vi", "Sá", "Do"]

# Estado de la llegada: color + texto (nunca solo color)
ESTADOS = {
    "PROGRAMADO": ("#38BDF8", "Programado"),
    "HOY": ("#A78BFA", "Llega hoy"),
    "ATRASADO": ("#d03b3b", "Atrasado"),
    "LLEGO": ("#0ca30c", "Llegó"),
}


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


class LlegadasModulo:
    def __init__(self, page: ft.Page, panel_recepciones=None):
        self.page = page
        self.panel_recepciones = panel_recepciones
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
        self.grilla = ft.Column(spacing=4, tight=True)
        self.tabla = ft.DataTable(
            heading_row_height=38, data_row_min_height=40, data_row_max_height=52, show_checkbox_column=False,
            columns=[_col("Fecha"), _col("Hora"), _col("Contenedor"), _col("OC"), _col("Proveedor"), _col("PL"),
                     _col("Unidades PL", True), _col("Estado")], rows=[])
        self.txt_vacio = _t("No hay contenedores agendados este mes. Use «Agendar contenedores».", 12.5, UI["texto_2"])
        leyenda = ft.Row([_chip(t, c) for c, t in ESTADOS.values()], spacing=8, wrap=True)

        self.vista_calendario = ft.Column([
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
                            ui_boton("Agendar contenedores", ft.Icons.EVENT_AVAILABLE_OUTLINED, lambda e: self._agendar()),
                            ui_boton("Actualizar", ft.Icons.REFRESH_ROUNDED, lambda e: self.refrescar(), "secundario")],
                           spacing=8, wrap=True, run_spacing=8),
                ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN, wrap=True, run_spacing=8,
                   vertical_alignment=ft.CrossAxisAlignment.CENTER),
            ),
            ft.ResponsiveRow([
                ui_kpi(self.k_hoy, "Llegan hoy", ft.Icons.TODAY_ROUNDED, ESTADOS["HOY"][0], self.k_hoy_d),
                ui_kpi(self.k_prox, "Por llegar", ft.Icons.LOCAL_SHIPPING_OUTLINED, ESTADOS["PROGRAMADO"][0], self.k_prox_d),
                ui_kpi(self.k_atr, "Atrasados", ft.Icons.REPORT_PROBLEM_OUTLINED, ESTADOS["ATRASADO"][0], self.k_atr_d),
                ui_kpi(self.k_mes, "Contenedores del mes", ft.Icons.CALENDAR_MONTH_OUTLINED, UI["acento"], self.k_mes_d),
            ], spacing=12, run_spacing=12),
            ui_tarjeta(ft.Column([leyenda, self.grilla], spacing=10, tight=True), titulo="Calendario de llegada de contenedores",
                       subtitulo="Clic en un contenedor para ver su OC, el packing list y lo recibido; clic en el día para ver todos",
                       icono=ft.Icons.CALENDAR_MONTH_OUTLINED),
            ui_tarjeta(ft.Column([ui_tabla(self.tabla, 420), self.txt_vacio], spacing=8, tight=True),
                       titulo="Contenedores del mes", icono=ft.Icons.VIEW_LIST_ROUNDED),
        ], spacing=14, tight=True)

        self.contenedor = ft.Container(content=self.vista_calendario)
        self.vista = ft.Container(padding=14, bgcolor=UI["bg"], expand=True,
                                  content=ft.Column([self.contenedor], spacing=12, scroll=ft.ScrollMode.AUTO, expand=True))

    # ================================================================== navegación
    def sel_sub(self, idx: int):
        self._sub = idx if idx in (0, 1) else 0
        if self._sub == 1 and self.panel_recepciones is not None:
            self.contenedor.content = self.panel_recepciones.vista
            self.panel_recepciones.refrescar()
        else:
            self._sub = 0
            self.contenedor.content = self.vista_calendario
            self.refrescar()

    def refrescar(self, e=None):
        if self._sub == 1 and self.panel_recepciones is not None:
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
        self._pintar()

    def _refrescar_si_visible(self):
        if self._sub == 0:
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
        del_mes = [c for c in todas if ini.isoformat() <= str(c.get("fecha_cita"))[:10] <= fin.isoformat()]
        hoy_l = [c for c in todas if str(c.get("fecha_cita"))[:10] == hoy.isoformat()]
        prox = [c for c in todas if c.get("estado") == "PROGRAMADO" and str(c.get("fecha_cita"))[:10] <= (hoy + timedelta(days=7)).isoformat()]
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
            por_dia.setdefault(str(c.get("fecha_cita"))[:10], []).append(c)
        self._pintar_grilla(por_dia)
        self.tabla.rows = [ft.DataRow(
            on_select_change=lambda e, x=c: self._detalle(x),
            cells=[
                ft.DataCell(_t(_fecha(c.get("fecha_cita")), 12)),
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
            nombre = f"Llegó {formatear_fecha_hora_chile(c.get('llego_en'))[-5:]}"
        return _chip(nombre, color)

    def _pintar_grilla(self, por_dia):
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
                            ft.Text(f"{c.get('hora_cita') or '--:--'}  {c.get('contenedor')}", size=10.5, color=UI["texto"],
                                    weight=ft.FontWeight.W_600, max_lines=1, overflow=ft.TextOverflow.ELLIPSIS),
                            ft.Text(texto_ocs(c, 30), size=10, color=UI["texto_2"], max_lines=1, overflow=ft.TextOverflow.ELLIPSIS),
                        ], spacing=0, tight=True)))
                if len(lista) > 4:
                    chips.append(ft.Text(f"+{len(lista) - 4} más", size=10.5, color=UI["acento"]))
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
        bloques = [
            ft.Row([self._chip_estado(c), _t(f"Cita {_fecha(c.get('fecha_cita'))} {c.get('hora_cita') or ''}", 13, peso=ft.FontWeight.W_600),
                    _t(f"PL {c.get('referencia')}" if c.get("referencia") else "", 12, UI["texto_2"]),
                    _t(f"Naviera {c.get('naviera')}" if c.get("naviera") else "", 12, UI["texto_2"])], spacing=12, wrap=True),
        ]
        if c.get("observacion"):
            bloques.append(_t(c.get("observacion"), 11.5, UI["texto_3"]))
        ocs = c.get("ocs") or []
        if not ocs:
            bloques.append(_t("Este contenedor no tiene OC asociada. Agréguela al agendar (columna OC) o cargue su PL en Recepción.",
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
        if c.get("estado") != "LLEGO":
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

    def _agendar(self):
        if self.panel_recepciones is None:
            self._notificar("La agenda no está disponible.", "#D97706")
            return
        self.panel_recepciones._dialogo_agenda()
