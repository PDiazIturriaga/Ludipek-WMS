"""Consola de operación (centro de control en vivo) · pestaña 4 del tablero.

Datos reales de una sola función de Supabase: wms_consola_operacion (script 152). Se refresca sola
cada 60 s mientras la pestaña está en pantalla.

Reglas de visualización (iguales al tablero m0):
  · valores y etiquetas en tinta neutra; el color solo marca la serie o el estado
  · el embudo de salidas es una sola tonalidad ordenada (azul, validada para el fondo #232B2D)
  · los estados (bueno / advertencia / crítico) llevan siempre ícono y texto, nunca solo color
  · tooltips con el dato exacto en cada barra
"""
import threading
import time

import flet as ft

from dependencias import *

SUPERFICIE = UI["card"]
FONDO_2 = UI["card_alt"]
INK = UI["texto"]
INK_2 = UI["texto_2"]
INK_3 = UI["texto_3"]
GRILLA = "#2E393C"
MAGNITUD = "#3987e5"
ESTADO = {"bueno": "#0ca30c", "advertencia": "#fab219", "serio": "#ec835a", "critico": "#d03b3b"}
ICONO_ESTADO = {"bueno": ft.Icons.CHECK_CIRCLE_ROUNDED, "advertencia": ft.Icons.WARNING_AMBER_ROUNDED,
                "serio": ft.Icons.ERROR_OUTLINE_ROUNDED, "critico": ft.Icons.REPORT_ROUNDED}
# Embudo de salidas: rampa ordinal de una tonalidad (validada: monótona, 2,06:1 el paso más oscuro sobre #232B2D)
EMBUDO = [("sin_asignar", "Sin asignar", "#1757ac"), ("asignadas", "Asignadas", "#2370cd"),
          ("en_picking", "En picking", "#338ced"), ("en_packing", "En packing", "#6aabf1"),
          ("por_facturar", "Por facturar", "#9dc8f7")]
AREAS = {"RECEPCION": ("Recepción", ft.Icons.MOVE_TO_INBOX_ROUNDED), "ALMACENAMIENTO": ("Almacenamiento", ft.Icons.SHELVES),
         "REABASTECIMIENTO": ("Reabastecimiento", ft.Icons.SWAP_VERT_ROUNDED), "PICKING": ("Picking", ft.Icons.SHOPPING_CART_OUTLINED),
         "PACKING": ("Packing", ft.Icons.INVENTORY_2_OUTLINED), "CONTEO": ("Conteo cíclico", ft.Icons.FACT_CHECK_OUTLINED)}
UNIDAD_AREA = {"PACKING": "OV"}


def _miles(n) -> str:
    try:
        return f"{int(round(float(n))):,}".replace(",", ".")
    except Exception:
        return "–"


def _horas(h) -> str:
    """3.5 → '3:30 h' · 50 → '2,1 días'."""
    if h is None:
        return "–"
    h = float(h)
    if h >= 48:
        return f"{h / 24:.1f} días".replace(".", ",")
    return f"{int(h)}:{int(round((h - int(h)) * 60)):02d} h"


def _pct(v) -> str:
    return "–" if v is None else f"{float(v):.1f}%".replace(".", ",").replace(",0%", "%")


def _chip(nivel: str, texto: str):
    return ft.Container(
        padding=ft.Padding.symmetric(horizontal=8, vertical=3), border_radius=20,
        bgcolor=ft.Colors.with_opacity(0.14, ESTADO[nivel]),
        content=ft.Row([ft.Icon(ICONO_ESTADO[nivel], size=13, color=ESTADO[nivel]),
                        ft.Text(texto, size=11, color=INK, weight=ft.FontWeight.W_500)], spacing=4, tight=True))


def _panel(titulo: str, contenido, col=None, accion=None, subtitulo: str = None):
    return ft.Container(
        col=col, padding=16, bgcolor=SUPERFICIE, border_radius=10, border=ft.Border.all(1, UI["borde"]),
        content=ft.Column([
            ft.Row([ft.Column([ft.Text(titulo.upper(), size=11, weight=ft.FontWeight.W_700, color=INK_2),
                               *([ft.Text(subtitulo, size=11, color=INK_3)] if subtitulo else [])],
                              spacing=1, tight=True, expand=True),
                    *([accion] if accion else [])], vertical_alignment=ft.CrossAxisAlignment.START),
            contenido], spacing=12, tight=True))


def _tiempo(titulo: str, valor: str, detalle: str, nivel: str = None, col=None):
    return ft.Container(
        col=col or {"xs": 12, "sm": 6, "lg": 4, "xl": 2.4}, padding=14, bgcolor=SUPERFICIE, border_radius=10,
        border=ft.Border.all(1, UI["borde"]), height=150,
        content=ft.Column([
            ft.Text(titulo, size=11, color=INK_2, weight=ft.FontWeight.W_600, max_lines=1, overflow=ft.TextOverflow.ELLIPSIS),
            ft.Text(valor, size=28, weight=ft.FontWeight.W_700, color=INK),
            ft.Container(height=30, content=ft.Text(detalle, size=11, color=INK_3, max_lines=2, overflow=ft.TextOverflow.ELLIPSIS)),
            *([_chip(nivel, {"bueno": "En meta", "advertencia": "Atención", "critico": "Fuera de meta"}.get(nivel, ""))] if nivel else []),
        ], spacing=4, tight=True))


def _anillo(frac, texto: str, etiqueta: str, color: str = MAGNITUD, tooltip: str = None):
    """Indicador circular (una magnitud de 0 a 100 %)."""
    v = None if frac is None else max(0.0, min(1.0, float(frac)))
    return ft.Container(tooltip=tooltip, content=ft.Column([
        ft.Stack([
            ft.ProgressRing(value=v if v is not None else 0, width=64, height=64, stroke_width=7, color=color, bgcolor=GRILLA),
            ft.Container(width=64, height=64, alignment=ft.Alignment.CENTER,
                         content=ft.Text(texto, size=13, weight=ft.FontWeight.W_700, color=INK)),
        ], width=64, height=64),
        ft.Text(etiqueta, size=10, color=INK_2, text_align=ft.TextAlign.CENTER, width=100, max_lines=1),
    ], spacing=4, tight=True, horizontal_alignment=ft.CrossAxisAlignment.CENTER))


def _mini_columnas(valores: list, desde_hora: int = 6, alto: int = 34, unidad: str = "UN"):
    """Unidades por hora de hoy (una serie, una sola tonalidad)."""
    vals = [float(v or 0) for v in (valores or [])]
    tope = max(vals) if vals and max(vals) > 0 else 0
    barras = []
    for i, v in enumerate(vals):
        h = 0 if tope <= 0 or v <= 0 else max(2, v / tope * alto)
        barras.append(ft.Container(expand=True, height=alto, tooltip=f"{desde_hora + i:02d}:00 · {_miles(v)} {unidad}",
                                   alignment=ft.Alignment.BOTTOM_CENTER,
                                   content=ft.Container(height=h, bgcolor=MAGNITUD,
                                                        border_radius=ft.BorderRadius(top_left=2, top_right=2, bottom_left=0, bottom_right=0))))
    return ft.Column([
        ft.Container(height=alto, border=ft.Border(bottom=ft.BorderSide(1, GRILLA)), content=ft.Row(barras, spacing=2)),
        ft.Row([ft.Text(f"{desde_hora:02d}h", size=9, color=INK_3), ft.Container(expand=True),
                ft.Text(f"{desde_hora + len(vals) - 1:02d}h", size=9, color=INK_3)]),
    ], spacing=2, tight=True)


class ConsolaOperacion:
    def __init__(self, page: ft.Page, activo=None):
        self.page = page
        self.activo = activo or (lambda: True)   # se refresca solo mientras está a la vista
        self.datos = None
        self.error = None
        self.contenedor = ft.Container()
        self._hilo = None

    # ------------------------------------------------------------------ datos
    def cargar(self):
        bodega = obtener_bodega_activa(self.page)
        try:
            self.datos = supabase.rpc("wms_consola_operacion", {"p_bodega": bodega}).execute().data or {}
            self.error = None
        except Exception as ex:
            msg = str(getattr(ex, "message", None) or ex)
            if "wms_consola_operacion" in msg and ("not find" in msg or "does not exist" in msg):
                msg = "Falta ejecutar 152_consola_operacion.sql en Supabase."
            self.error = msg

    def vista(self):
        """Contenedor de la consola (se rellena y se refresca solo cada 60 s mientras está en pantalla)."""
        self.cargar()
        self.contenedor.content = self.construir()
        self._iniciar_bucle()
        return self.contenedor

    def refrescar_en_fondo(self):
        """Carga los datos sin detener la pantalla (Inicio): primero un aviso y luego la consola."""
        if self.contenedor.content is None:
            self.contenedor.content = ft.Container(height=120, alignment=ft.Alignment.CENTER,
                                                   content=ft.Text("Cargando la consola de operación…", size=12, color=INK_3))
        def trabajo():
            try:
                self.cargar()
                self.contenedor.content = self.construir()
                if self.contenedor.page is not None:
                    self.contenedor.update()
            except Exception:
                pass
        threading.Thread(target=trabajo, daemon=True).start()
        self._iniciar_bucle()
        return self.contenedor

    def _iniciar_bucle(self):
        if self._hilo is None or not self._hilo.is_alive():
            self._hilo = threading.Thread(target=self._bucle, daemon=True)
            self._hilo.start()

    def _bucle(self):
        while True:
            time.sleep(60)
            try:
                if self.contenedor.page is None or not self.activo():
                    continue
                self.cargar()
                self.contenedor.content = self.construir()
                self.contenedor.update()
            except Exception:
                pass

    # ------------------------------------------------------------------ armado
    def construir(self):
        if self.error:
            return ft.Container(padding=30, content=ft.Text(f"No se pudo cargar la consola.\n{self.error}", size=12, color=INK_2))
        d = self.datos or {}
        return ft.Column([
            self._encabezado(d),
            self._fila_tiempos(d.get("tiempos") or {}, d.get("salidas") or {}),
            ft.ResponsiveRow([
                self._recursos(d.get("areas") or [], d.get("operadores") or [], {"xs": 12, "lg": 4}),
                ft.Column(col={"xs": 12, "lg": 8}, spacing=12, controls=[
                    self._entradas(d.get("entradas") or {}, d.get("tiempos") or {}),
                    self._salidas(d.get("salidas") or {}),
                ]),
            ], spacing=12, run_spacing=12, vertical_alignment=ft.CrossAxisAlignment.START),
            self._areas(d.get("areas") or []),
            self._operadores(d.get("operadores") or []),
        ], spacing=12)

    def _encabezado(self, d):
        return ft.Row([
            ft.Column([
                ft.Text("Centro de control en vivo", size=15, weight=ft.FontWeight.W_700, color=INK),
                ft.Text(f"{d.get('bodega', '')} · tiempos, flujo y personas del turno · se actualiza sola cada minuto",
                        size=11, color=INK_3),
            ], spacing=2, expand=True),
            ft.Container(padding=ft.Padding.symmetric(horizontal=10, vertical=5), border_radius=20,
                         border=ft.Border.all(1, UI["borde"]),
                         content=ft.Row([ft.Container(width=8, height=8, border_radius=4, bgcolor=ESTADO["bueno"]),
                                         ft.Text(f"En vivo · {d.get('hora', '')}", size=12, color=INK, weight=ft.FontWeight.W_600)],
                                        spacing=6, tight=True)),
        ], vertical_alignment=ft.CrossAxisAlignment.CENTER)

    def _fila_tiempos(self, t, s):
        d2s, anden, ciclo, exa = t.get("dock_to_stock_h"), t.get("anden_edad_h"), t.get("ciclo_pedido_h"), t.get("exactitud_pct")
        niv = lambda v, b, a: None if v is None else ("bueno" if v <= b else ("advertencia" if v <= a else "critico"))
        n_exa = None if exa is None else ("bueno" if exa >= 98 else ("advertencia" if exa >= 95 else "critico"))
        return ft.ResponsiveRow([
            _tiempo("Dock-to-stock", _horas(d2s), f"Recepción → almacenado · {_miles(t.get('dock_to_stock_lpn') or 0)} pallets en 7 días",
                    niv(d2s, 4, 24)),
            _tiempo("Tiempo en andén", _horas(anden), f"{_miles(t.get('anden_lpn') or 0)} pallets sin ubicar · "
                                                       f"{_miles(t.get('anden_24h') or 0)} con más de 24 h",
                    None if anden is None else ("critico" if (t.get("anden_24h") or 0) > 0 else "bueno")),
            _tiempo("Ciclo del pedido", _horas(ciclo), f"Entrada al WMS → empacado · {_miles(t.get('ciclo_pedido_ov') or 0)} OV en 7 días",
                    niv(ciclo, 24, 48)),
            _tiempo("Exactitud de inventario", _pct(exa), f"{_miles(t.get('exactitud_revisadas') or 0)} ubicaciones en cíclicos de 30 días",
                    n_exa),
            _tiempo("Órdenes cerradas hoy", _miles(s.get("cerradas_hoy") or 0), "Empacadas, despachadas o en tránsito"),
        ], spacing=12, run_spacing=12)

    def _recursos(self, areas, ops, col):
        hoy = len(ops)
        activos = sum(1 for o in ops if (o.get("min_sin_mov") or 999) <= 30)
        uso = (activos / hoy) if hoy else None
        filas = []
        tope = max([int(a.get("operadores_hoy") or 0) for a in areas] + [1])
        for a in areas:
            nom, ico = AREAS.get(a.get("area"), (a.get("area"), ft.Icons.CIRCLE_OUTLINED))
            n_hoy, n_act = int(a.get("operadores_hoy") or 0), int(a.get("activos_60m") or 0)
            frac_hoy, frac_act = n_hoy / tope, n_act / tope
            filas.append(ft.Container(
                tooltip=f"{nom}: {n_act} activos en la última hora de {n_hoy} que trabajaron hoy",
                content=ft.Row([
                    ft.Icon(ico, size=16, color=INK_2),
                    ft.Text(nom, size=12, color=INK_2, width=118, max_lines=1, overflow=ft.TextOverflow.ELLIPSIS),
                    ft.Container(expand=True, height=10, bgcolor=GRILLA, border_radius=5, content=ft.Row([
                        *([ft.Container(expand=max(1, int(frac_act * 1000)), height=10, bgcolor=MAGNITUD, border_radius=5)] if n_act else []),
                        *([ft.Container(expand=max(1, int((frac_hoy - frac_act) * 1000)), height=10,
                                        bgcolor=ft.Colors.with_opacity(0.35, MAGNITUD), border_radius=5)] if n_hoy > n_act else []),
                        ft.Container(expand=max(1, int((1 - frac_hoy) * 1000))),
                    ], spacing=2)),
                    ft.Text(f"{n_act}/{n_hoy}", size=12, color=INK, weight=ft.FontWeight.W_600, width=40, text_align=ft.TextAlign.RIGHT),
                ], spacing=8, vertical_alignment=ft.CrossAxisAlignment.CENTER)))
        bajo = self._bajo_ritmo(ops)
        return _panel("Recursos", ft.Column([
            ft.Row([
                self._cifra(_miles(hoy), "Operadores hoy"),
                self._cifra(_miles(activos), "Activos (30 min)"),
                self._cifra("–" if uso is None else f"{uso * 100:.0f}%", "Uso del equipo"),
            ], spacing=10),
            ft.Row([ft.Container(width=10, height=10, border_radius=2, bgcolor=MAGNITUD),
                    ft.Text("Activos última hora", size=11, color=INK_2),
                    ft.Container(width=10, height=10, border_radius=2, bgcolor=ft.Colors.with_opacity(0.35, MAGNITUD)),
                    ft.Text("Trabajaron hoy", size=11, color=INK_2)], spacing=6, wrap=True),
            ft.Column(filas, spacing=10),
            ft.Divider(height=1, color=UI["borde"]),
            ft.Row([_chip("advertencia" if bajo else "bueno", f"{len(bajo)} bajo el ritmo de su área" if bajo else "Todos en ritmo")]),
            *[ft.Text(f"{o.get('nombre')} · {AREAS.get(o.get('area'), (o.get('area'),))[0]} · {_miles(o.get('ritmo_hora'))} /h",
                      size=11, color=INK_2) for o in bajo[:5]],
        ], spacing=12, tight=True), col=col, subtitulo="Personas con movimientos hoy por área")

    @staticmethod
    def _bajo_ritmo(ops):
        """Operadores con ritmo bajo el 60 % de la mediana de su área (con al menos 3 personas en el área)."""
        por_area = {}
        for o in ops:
            por_area.setdefault(o.get("area"), []).append(float(o.get("ritmo_hora") or 0))
        bajo = []
        for o in ops:
            r = sorted(por_area.get(o.get("area")) or [])
            if len(r) < 3:
                continue
            med = r[len(r) // 2]
            if med > 0 and float(o.get("ritmo_hora") or 0) < 0.6 * med:
                bajo.append(o)
        return bajo

    @staticmethod
    def _cifra(valor, etiqueta):
        return ft.Container(expand=True, padding=10, bgcolor=FONDO_2, border_radius=8, content=ft.Column([
            ft.Text(valor, size=22, weight=ft.FontWeight.W_700, color=INK),
            ft.Text(etiqueta, size=11, color=INK_2)], spacing=0, tight=True))

    def _entradas(self, e, t):
        pasos = [
            ("Llegadas programadas", _miles(e.get("llegadas_14d") or 0), f"{_miles(e.get('contenedores_14d') or 0)} contenedores · 14 días", ft.Icons.LOCAL_SHIPPING_OUTLINED),
            ("OC en recepción", _miles(e.get("oc_en_recepcion") or 0), "con pallets recibidos", ft.Icons.RECEIPT_LONG_OUTLINED),
            ("Recibido hoy", _miles(e.get("recibido_hoy_lpn") or 0), f"pallets · {_miles(e.get('recibido_hoy_un') or 0)} UN", ft.Icons.MOVE_TO_INBOX_ROUNDED),
            ("En andén", _miles(t.get("anden_lpn") or 0), "pallets por ubicar", ft.Icons.PALLET),
            ("Almacenado hoy", _miles(e.get("almacenado_hoy_lpn") or 0), "pallets ubicados en rack", ft.Icons.SHELVES),
        ]
        celdas = []
        for i, (tit, val, det, ico) in enumerate(pasos):
            if i:
                celdas.append(ft.Icon(ft.Icons.CHEVRON_RIGHT_ROUNDED, size=18, color=INK_3))
            celdas.append(ft.Container(expand=True, padding=10, bgcolor=FONDO_2, border_radius=8, content=ft.Column([
                ft.Row([ft.Icon(ico, size=15, color=MAGNITUD), ft.Text(tit, size=11, color=INK_2, expand=True, max_lines=1,
                                                                      overflow=ft.TextOverflow.ELLIPSIS)], spacing=6),
                ft.Text(val, size=22, weight=ft.FontWeight.W_700, color=INK),
                ft.Text(det, size=10, color=INK_3, max_lines=2)], spacing=2, tight=True)))
        return _panel("Entradas", ft.Row(celdas, spacing=4, vertical_alignment=ft.CrossAxisAlignment.CENTER),
                      subtitulo="Del contenedor programado al pallet ubicado")

    def _salidas(self, s):
        total = sum(int(s.get(k) or 0) for k, _, _ in EMBUDO)
        segmentos = [(n, int(s.get(k) or 0), c) for k, n, c in EMBUDO if int(s.get(k) or 0) > 0]
        barra = ft.Container(height=14, bgcolor=GRILLA, border_radius=4, content=ft.Row([
            ft.Container(expand=max(1, int(v / max(1, total) * 1000)), height=14, bgcolor=c, tooltip=f"{n}: {_miles(v)} OV",
                         border_radius=ft.BorderRadius(top_left=4 if i == 0 else 0, bottom_left=4 if i == 0 else 0,
                                                       top_right=4 if i == len(segmentos) - 1 else 0,
                                                       bottom_right=4 if i == len(segmentos) - 1 else 0))
            for i, (n, v, c) in enumerate(segmentos)], spacing=2)) if total else ft.Text("Sin órdenes abiertas.", size=12, color=INK_3)
        cifras = ft.Row([ft.Container(expand=True, content=ft.Column([
            ft.Row([ft.Container(width=10, height=10, border_radius=2, bgcolor=c), ft.Text(n, size=11, color=INK_2)], spacing=6),
            ft.Text(_miles(s.get(k) or 0), size=22, weight=ft.FontWeight.W_700, color=INK)], spacing=2, tight=True))
            for k, n, c in EMBUDO], spacing=8)
        extra = f" · {_miles(s.get('en_transito'))} traslados en tránsito" if int(s.get("en_transito") or 0) else ""
        return _panel("Salidas", ft.Column([cifras, barra], spacing=12, tight=True),
                      subtitulo=f"{_miles(total)} órdenes de venta abiertas por etapa{extra}")

    def _areas(self, areas):
        tarjetas = []
        for a in areas:
            clave = a.get("area")
            nom, ico = AREAS.get(clave, (clave, ft.Icons.CIRCLE_OUTLINED))
            uni = UNIDAD_AREA.get(clave, "UN")
            r60, r14 = float(a.get("unidades_60m") or 0), a.get("ritmo_hora_14d")
            frac_ritmo = None if not r14 else r60 / float(r14)
            n_hoy, n_act = int(a.get("operadores_hoy") or 0), int(a.get("activos_60m") or 0)
            frac_uso = (n_act / n_hoy) if n_hoy else None
            tarjetas.append(ft.Container(
                col={"xs": 12, "sm": 6, "lg": 4, "xl": 2}, padding=14, bgcolor=SUPERFICIE, border_radius=10,
                border=ft.Border.all(1, UI["borde"]),
                content=ft.Column([
                    ft.Row([ft.Icon(ico, size=16, color=MAGNITUD),
                            ft.Text(nom, size=13, weight=ft.FontWeight.W_700, color=INK, expand=True, max_lines=1,
                                    overflow=ft.TextOverflow.ELLIPSIS)], spacing=6),
                    ft.Row([
                        _anillo(frac_ritmo, "–" if frac_ritmo is None else f"{frac_ritmo * 100:.0f}%", "Ritmo vs promedio",
                                tooltip=f"Última hora: {_miles(r60)} {uni} · promedio por hora (14 días): {_miles(r14 or 0)} {uni}\n"
                                        "Anillo completo = igual o sobre el promedio"),
                        _anillo(frac_uso, "–" if frac_uso is None else f"{frac_uso * 100:.0f}%", "Uso del equipo",
                                tooltip=f"{n_act} activos en la última hora de {n_hoy} que trabajaron hoy"),
                    ], alignment=ft.MainAxisAlignment.SPACE_AROUND),
                    ft.Row([ft.Column([ft.Text(_miles(a.get("unidades_hoy") or 0), size=17, weight=ft.FontWeight.W_700, color=INK),
                                       ft.Text(f"{uni} hoy", size=10, color=INK_2)], spacing=0, tight=True, expand=True),
                            ft.Column([ft.Text(_miles(a.get("movimientos_hoy") or 0), size=17, weight=ft.FontWeight.W_700, color=INK),
                                       ft.Text("movimientos", size=10, color=INK_2)], spacing=0, tight=True, expand=True)]),
                    _mini_columnas(a.get("por_hora") or [], unidad=uni),
                ], spacing=10, tight=True)))
        return ft.Column([
            ft.Text("ÁREAS", size=11, weight=ft.FontWeight.W_700, color=INK_2),
            ft.ResponsiveRow(tarjetas, spacing=12, run_spacing=12),
        ], spacing=8)

    def _operadores(self, ops):
        if not ops:
            cuerpo = ft.Text("Todavía no hay movimientos de operadores hoy.", size=12, color=INK_3)
        else:
            bajo = {o.get("usuario") for o in self._bajo_ritmo(ops)}
            enc = ft.Row([ft.Text(t, size=10, color=INK_3, weight=ft.FontWeight.W_700, width=w, expand=x, text_align=al)
                          for t, w, x, al in (("OPERADOR", None, 3, None), ("ÁREA", None, 2, None),
                                              ("UNIDADES", 80, None, ft.TextAlign.RIGHT), ("RITMO /H", 70, None, ft.TextAlign.RIGHT),
                                              ("ÚLTIMO", 60, None, ft.TextAlign.RIGHT), ("ESTADO", 130, None, None))], spacing=10)
            filas = []
            for o in ops:
                m = float(o.get("min_sin_mov") or 999)
                est = ("bueno", "Activo") if m <= 30 else (("advertencia", "En pausa") if m <= 90 else ("serio", "Sin movimientos"))
                if o.get("usuario") in bajo:
                    est = ("advertencia", "Bajo ritmo")
                filas.append(ft.Container(
                    padding=ft.Padding.symmetric(vertical=6), border=ft.Border(top=ft.BorderSide(1, GRILLA)),
                    content=ft.Row([
                        ft.Text(str(o.get("nombre") or o.get("usuario")), size=12, color=INK, expand=3, max_lines=1,
                                overflow=ft.TextOverflow.ELLIPSIS),
                        ft.Text(AREAS.get(o.get("area"), (o.get("area") or "–",))[0], size=12, color=INK_2, expand=2),
                        ft.Text(_miles(o.get("unidades")), size=12, color=INK, width=80, text_align=ft.TextAlign.RIGHT),
                        ft.Text(_miles(o.get("ritmo_hora")), size=12, color=INK, width=70, text_align=ft.TextAlign.RIGHT),
                        ft.Text(str(o.get("ultimo") or ""), size=12, color=INK_2, width=60, text_align=ft.TextAlign.RIGHT),
                        ft.Container(width=130, content=ft.Row([_chip(*est)])),
                    ], spacing=10, vertical_alignment=ft.CrossAxisAlignment.CENTER)))
            cuerpo = ft.Column([enc, *filas], spacing=0)
        return _panel("Operadores de hoy", cuerpo, subtitulo="Unidades procesadas, ritmo por hora y último movimiento")
