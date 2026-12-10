"""Menú superior del PC: grupos por proceso que se despliegan al pasar el puntero, más un buscador (Ctrl+K).

Se usa en la torre de control (Santiago y Concepción) y en el portal de Perú. Muestra SOLO los módulos que
recibe (los habilitados del usuario): no hay candados. Un grupo sin módulos no se muestra.

    menu = MenuSuperior(page, grupos, al_ir=lambda idx, sub: ..., al_inicio=...)
    encabezado: [logo, menu.barra, menu.buscador, ...]      cuerpo: ft.Stack([contenido, menu.capa])

grupos = [{"titulo": "Entradas", "modulos": [{"idx": 1, "nombre": "Recepción", "desc": "...", "icono": ft.Icons.X,
                                               "pantallas": [(0, "Recepción y validación"), ...]}]}]
"""
import unicodedata

import flet as ft

C_FONDO = "#141A1B"
C_PANEL = "#162022"
C_BORDE = "#2B3A40"
C_TEXTO = "#E2E8F0"
C_TEXTO_2 = "#94A3B8"
C_ACENTO = "#38BDF8"
C_ACTIVO = "#0E3A47"


def _norm(t: str) -> str:
    t = unicodedata.normalize("NFD", str(t or "").lower())
    return "".join(c for c in t if unicodedata.category(c) != "Mn")


def _es_true(data) -> bool:
    return str(data).strip().lower() in ("true", "1")


class MenuSuperior:
    def __init__(self, page: ft.Page, grupos: list, al_ir, al_inicio, mostrar_inicio: bool = True):
        self.page = page
        self.grupos = [g for g in grupos if g.get("modulos")]
        self.al_ir = al_ir
        self.al_inicio = al_inicio
        self.abierto = None          # índice del grupo desplegado, "buscar" o None
        self.grupo_activo = -1       # grupo del módulo abierto (-1 = Inicio)
        self.botones = []

        # ---- barra de grupos ----
        self.btn_inicio = self._boton("Inicio", None, lambda e: self._ir_inicio()) if mostrar_inicio else None
        for i, g in enumerate(self.grupos):
            self.botones.append(self._boton(g["titulo"], i, lambda e, k=i: self._alternar(k)))
        self.barra = ft.Row(([self.btn_inicio] if self.btn_inicio else []) + self.botones, spacing=2, tight=True,
                            vertical_alignment=ft.CrossAxisAlignment.CENTER)

        # ---- buscador ----
        self.txt_buscar = ft.TextField(
            hint_text="Buscar pantalla…", dense=True, border=ft.InputBorder.NONE, expand=True,
            text_style=ft.TextStyle(size=13, color=C_TEXTO), hint_style=ft.TextStyle(size=13, color=C_TEXTO_2),
            content_padding=ft.Padding.only(left=0, right=0, top=8, bottom=8), cursor_color=C_ACENTO,
            on_change=self._al_escribir, on_submit=self._al_enter, on_focus=self._al_escribir)
        self.buscador = ft.Container(
            width=250, height=38, border_radius=10, bgcolor="#1A2427", border=ft.Border.all(1, C_BORDE),
            padding=ft.Padding.only(left=12, right=8),
            content=ft.Row([
                ft.Icon(ft.Icons.SEARCH_ROUNDED, size=17, color=C_TEXTO_2),
                self.txt_buscar,
                ft.Container(padding=ft.Padding.symmetric(horizontal=6, vertical=2), border_radius=5,
                             border=ft.Border.all(1, C_BORDE),
                             content=ft.Text("Ctrl K", size=10.5, color=C_TEXTO_2)),
            ], spacing=8, vertical_alignment=ft.CrossAxisAlignment.CENTER))

        # ---- capa desplegable (va en un Stack encima del contenido) ----
        self.panel = ft.Container(
            bgcolor=C_PANEL, border=ft.Border(bottom=ft.BorderSide(1, C_BORDE)),
            shadow=ft.BoxShadow(blur_radius=30, color="#73000000", offset=ft.Offset(0, 14)),
            padding=ft.Padding.only(left=32, right=32, top=20, bottom=24),
            on_hover=lambda e: None)
        self.fondo = ft.Container(
            expand=True, bgcolor=ft.Colors.with_opacity(0.35, "#000000"),
            on_hover=lambda e: self.cerrar() if _es_true(e.data) and self.abierto != "buscar" else None,
            on_click=lambda e: self.cerrar())
        self.capa = ft.Container(
            left=0, top=0, right=0, bottom=0, visible=False,
            content=ft.Column([self.panel, self.fondo], spacing=0, expand=True))

        self._instalar_atajo()

    # ------------------------------------------------------------------ piezas
    def _boton(self, texto, idx, al_click):
        lbl = ft.Text(texto, size=14, weight=ft.FontWeight.W_600, color="#CBD5E1")
        fila = [lbl] if idx is None else [lbl, ft.Icon(ft.Icons.KEYBOARD_ARROW_DOWN_ROUNDED, size=17, color=C_TEXTO_2)]
        cont = ft.Container(
            padding=ft.Padding.only(left=12, right=8 if idx is not None else 12, top=8, bottom=8), border_radius=8,
            ink=True, on_click=al_click,
            on_hover=(lambda e, k=idx: self._hover_boton(k, e)),
            content=ft.Row(fila, spacing=2, tight=True, vertical_alignment=ft.CrossAxisAlignment.CENTER))
        cont.data = {"lbl": lbl, "idx": idx}
        return cont

    def _pintar_botones(self):
        todos = ([self.btn_inicio] if self.btn_inicio else []) + self.botones
        for b in todos:
            idx = b.data["idx"]
            abierto = idx is not None and idx == self.abierto
            activo = (idx is None and self.grupo_activo == -1 and self.abierto is None) or \
                     (idx is not None and idx == self.grupo_activo)
            b.bgcolor = C_ACTIVO if abierto else ("#1E2A2E" if activo else None)
            b.data["lbl"].color = "#7DD3FC" if abierto else ("#FFFFFF" if activo else "#CBD5E1")

    def _columna_modulo(self, m: dict):
        filas = [ft.Container(
            padding=ft.Padding.only(left=10, right=10, bottom=8), ink=True, border_radius=8,
            on_click=lambda e, i=m["idx"]: self._ir(i, 0),
            content=ft.Row([
                ft.Container(width=32, height=32, border_radius=8, bgcolor=C_ACTIVO, alignment=ft.Alignment.CENTER,
                             content=ft.Icon(m.get("icono") or ft.Icons.APPS_ROUNDED, size=18, color=C_ACENTO)),
                ft.Column([
                    ft.Text(m["nombre"], size=14, weight=ft.FontWeight.W_700, color="#FFFFFF"),
                    ft.Text(m.get("desc") or "", size=11.5, color=C_TEXTO_2, max_lines=1,
                            overflow=ft.TextOverflow.ELLIPSIS),
                ], spacing=0, tight=True, expand=True),
            ], spacing=10, vertical_alignment=ft.CrossAxisAlignment.CENTER))]
        for s_idx, texto in m.get("pantallas") or []:
            filas.append(ft.Container(
                padding=ft.Padding.only(left=52, right=10, top=6, bottom=6), border_radius=7, ink=True,
                on_click=lambda e, i=m["idx"], s=s_idx: self._ir(i, s),
                content=ft.Text(texto, size=13, color="#CBD5E1")))
        return ft.Container(col={"xs": 12, "md": 6, "lg": 3}, content=ft.Column(filas, spacing=0, tight=True))

    def _resultados(self, texto: str):
        q = _norm(texto)
        hits = []
        for g in self.grupos:
            for m in g["modulos"]:
                nm = _norm(m["nombre"])
                if q in nm or q in _norm(m.get("desc") or ""):
                    hits.append((0, m, 0, m["nombre"], m.get("desc") or g["titulo"]))
                for s_idx, t in m.get("pantallas") or []:
                    if q in _norm(t) or q in nm + " " + _norm(t):
                        hits.append((1, m, s_idx, f"{m['nombre']} › {t}", g["titulo"]))
        hits.sort(key=lambda h: h[0])
        return hits[:12]

    # ------------------------------------------------------------------ acciones
    def _hover_boton(self, idx, e):
        if not _es_true(e.data):
            return
        if idx is None:
            if self.abierto is not None and self.abierto != "buscar":
                self.cerrar()
            return
        if self.abierto != idx:
            self.abrir(idx)

    def _alternar(self, idx):
        if self.abierto == idx:
            self.cerrar()
        else:
            self.abrir(idx)

    def abrir(self, idx: int):
        g = self.grupos[idx]
        self.abierto = idx
        self.panel.content = ft.ResponsiveRow([self._columna_modulo(m) for m in g["modulos"]],
                                              spacing=26, run_spacing=18)
        self.capa.visible = True
        self._pintar_botones()
        self.page.update()

    def cerrar(self):
        if self.abierto is None and not self.capa.visible:
            return
        self.abierto = None
        self.capa.visible = False
        self._pintar_botones()
        self.page.update()

    def _ir(self, idx_mod: int, sub: int):
        self.abierto = None
        self.capa.visible = False
        self.txt_buscar.value = ""
        self.marcar_modulo(idx_mod)
        self.page.update()
        self.al_ir(idx_mod, sub)

    def _ir_inicio(self):
        self.abierto = None
        self.capa.visible = False
        self.marcar_modulo(-1)
        self.page.update()
        self.al_inicio()

    def marcar_modulo(self, idx_mod: int):
        """Resalta el grupo del módulo abierto (-1 = Inicio)."""
        self.grupo_activo = -1
        for i, g in enumerate(self.grupos):
            if any(m["idx"] == idx_mod for m in g["modulos"]):
                self.grupo_activo = i
                break
        self._pintar_botones()

    # ------------------------------------------------------------------ buscador
    def _al_escribir(self, e=None):
        texto = str(self.txt_buscar.value or "").strip()
        if len(texto) < 2:
            if self.abierto == "buscar":
                self.cerrar()
            return
        hits = self._resultados(texto)
        filas = [ft.Text(f"Resultados para «{texto}»", size=12, color=C_TEXTO_2)]
        for tipo, m, s_idx, etiqueta, detalle in hits:
            filas.append(ft.Container(
                padding=ft.Padding.symmetric(horizontal=10, vertical=8), border_radius=8, ink=True,
                on_click=lambda e, i=m["idx"], s=s_idx: self._ir(i, s),
                content=ft.Row([
                    ft.Icon(m.get("icono") or ft.Icons.APPS_ROUNDED, size=18, color=C_ACENTO),
                    ft.Text(etiqueta, size=13.5, color="#FFFFFF", weight=ft.FontWeight.W_600, expand=True),
                    ft.Text(detalle, size=12, color=C_TEXTO_2),
                ], spacing=12, vertical_alignment=ft.CrossAxisAlignment.CENTER)))
        if not hits:
            filas.append(ft.Text("No hay pantallas con ese nombre entre tus módulos.", size=13, color=C_TEXTO))
        self.panel.content = ft.Row([ft.Container(width=640, content=ft.Column(filas, spacing=2, tight=True))],
                                    alignment=ft.MainAxisAlignment.END)
        self.abierto = "buscar"
        self.capa.visible = True
        self._pintar_botones()
        self.page.update()

    def _al_enter(self, e=None):
        texto = str(self.txt_buscar.value or "").strip()
        hits = self._resultados(texto) if len(texto) >= 2 else []
        if hits:
            _, m, s_idx, _, _ = hits[0]
            self._ir(m["idx"], s_idx)

    def _instalar_atajo(self):
        anterior = getattr(self.page, "on_keyboard_event", None)

        def al_tecla(e):
            try:
                if e.ctrl and str(e.key).upper() == "K":
                    self.txt_buscar.focus()
                    return
                if str(e.key) == "Escape" and self.capa.visible:
                    self.txt_buscar.value = ""
                    self.cerrar()
                    return
            except Exception:
                pass
            if callable(anterior) and getattr(anterior, "__name__", "") != "al_tecla":
                anterior(e)

        self.page.on_keyboard_event = al_tecla


# ---------------------------------------------------------------------- grupos de la torre de control
# Orden y nombres del menú. Cada módulo se reconoce por su código de permiso (o por su título).
GRUPOS_TORRE = [
    ("Entradas", ["PC_LLEGADAS", "PC_RECEPCION", "PC_CALIDAD_AQL", "PC_RECEPCION_CCP"]),
    ("Almacén", ["PC_ALMACENAMIENTO", "PC_INVENTARIO", "PC_INVENTARIO_GENERAL", "PC_INVENTARIO_CCP", "PC_IMPRESION"]),
    ("Salidas", ["PC_OLAS", "PC_GESTION_OT", "PC_CARGAS", "PC_DESPACHOS", "PC_RUTEO"]),
    ("Indicadores", ["PC_DASHBOARD", "MONITOR"]),
    ("Administración", ["PC_ADMIN_MAESTRA", "PC_DESARROLLADOR"]),
]


def armar_grupos_torre(vistas_mapa, codigos_mod, permitido, nombre_corto, descripcion, texto_sub) -> list:
    """Arma los grupos del menú con SOLO los módulos permitidos. El módulo Monitor comparte código con Olas
    (PC_OLAS): se reconoce por su título."""
    def clave(i):
        titulo = str(vistas_mapa[i][0]).upper()
        if titulo.startswith("MONITOR"):
            return "MONITOR"
        return codigos_mod[i] if i < len(codigos_mod) else "PC_RECEPCION_CCP"

    claves = {i: clave(i) for i in range(len(vistas_mapa))}
    grupos = []
    for titulo, codigos in GRUPOS_TORRE:
        mods = []
        for cod in codigos:
            for i, k in claves.items():
                if k == cod and permitido(i):
                    mods.append({"idx": i, "nombre": nombre_corto(i), "desc": descripcion(i), "icono": vistas_mapa[i][1],
                                 "pantallas": [(s, texto_sub(t)) for s, (t, _ico) in enumerate(vistas_mapa[i][5])]})
        if mods:
            grupos.append({"titulo": titulo, "modulos": mods})
    # Un módulo nuevo que no esté en ningún grupo igual aparece (al final, en "Otros")
    usados = {m["idx"] for g in grupos for m in g["modulos"]}
    otros = [i for i in range(len(vistas_mapa)) if i not in usados and permitido(i)
             and claves[i] not in {c for _, cs in GRUPOS_TORRE for c in cs}]
    if otros:
        grupos.append({"titulo": "Otros", "modulos": [
            {"idx": i, "nombre": nombre_corto(i), "desc": descripcion(i), "icono": vistas_mapa[i][1],
             "pantallas": [(s, texto_sub(t)) for s, (t, _ico) in enumerate(vistas_mapa[i][5])]} for i in otros]})
    return grupos
