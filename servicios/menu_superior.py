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
ANCHO_LISTA = 330      # columna de módulos del desplegable
ANCHO_SUB = 290        # menú lateral con las pantallas del módulo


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
        self.x_boton = {}           # posición horizontal de cada botón de grupo (para abrir el menú debajo)
        self.mod_activo = None      # módulo con el menú lateral abierto
        self.filas_mod = {}

        # ---- barra de grupos ----
        self.btn_inicio = self._boton("Inicio", None, lambda e: self._ir_inicio()) if mostrar_inicio else None
        for i, g in enumerate(self.grupos):
            self.botones.append(self._boton(g["titulo"], i, lambda e, k=i: self._alternar(k)))
        self.barra = ft.Row(([self.btn_inicio] if self.btn_inicio else []) + [b.data["envoltorio"] for b in self.botones],
                            spacing=2, tight=True,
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
        # Desplegable: tarjeta bajo el botón del grupo, con los módulos hacia abajo y, al pasar por uno,
        # sus pantallas en un menú al lado.
        self.panel = ft.Container(
            top=0, left=0, bgcolor=C_PANEL, border=ft.Border.all(1, C_BORDE),
            border_radius=ft.BorderRadius.only(bottom_left=12, bottom_right=12),
            shadow=ft.BoxShadow(blur_radius=30, color="#73000000", offset=ft.Offset(0, 14)),
            padding=8, on_hover=lambda e: None)
        self.fondo = ft.Container(
            left=0, top=0, right=0, bottom=0, bgcolor=ft.Colors.with_opacity(0.35, "#000000"),
            on_hover=lambda e: self.cerrar() if _es_true(e.data) and self.abierto != "buscar" else None,
            on_click=lambda e: self.cerrar())
        self.capa = ft.Container(
            left=0, top=0, right=0, bottom=0, visible=False,
            content=ft.Stack([self.fondo, self.panel], expand=True))

        self._instalar_atajo()

    # ------------------------------------------------------------------ piezas
    def _boton(self, texto, idx, al_click):
        lbl = ft.Text(texto, size=14, weight=ft.FontWeight.W_600, color="#CBD5E1")
        fila = [lbl] if idx is None else [lbl, ft.Icon(ft.Icons.KEYBOARD_ARROW_DOWN_ROUNDED, size=17, color=C_TEXTO_2)]
        cont = ft.Container(
            padding=ft.Padding.only(left=12, right=8 if idx is not None else 12, top=8, bottom=8), border_radius=8,
            ink=True, on_click=al_click,
            on_hover=(lambda e: self._hover_boton(None, e)) if idx is None else None,
            content=ft.Row(fila, spacing=2, tight=True, vertical_alignment=ft.CrossAxisAlignment.CENTER))
        cont.data = {"lbl": lbl, "idx": idx, "envoltorio": cont}
        if idx is not None:
            # El GestureDetector entrega la posición del puntero: con ella el desplegable se abre bajo el botón
            cont.data["envoltorio"] = ft.GestureDetector(
                content=cont, mouse_cursor=ft.MouseCursor.CLICK,
                on_enter=lambda e, k=idx: self._entrar_boton(k, e))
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

    def _fila_modulo(self, m: dict):
        con_menu = len(m.get("pantallas") or []) > 1
        flecha = ft.Icon(ft.Icons.CHEVRON_RIGHT_ROUNDED, size=20, color=C_TEXTO_2, visible=con_menu)
        fila = ft.Container(
            padding=ft.Padding.only(left=10, right=6, top=8, bottom=8), border_radius=9, ink=True,
            on_click=lambda e, i=m["idx"], s0=m.get("inicio", 0): self._ir(i, s0),
            on_hover=lambda e, mm=m: self._hover_modulo(mm, e),
            content=ft.Row([
                ft.Container(width=32, height=32, border_radius=8, bgcolor=C_ACTIVO, alignment=ft.Alignment.CENTER,
                             content=ft.Icon(m.get("icono") or ft.Icons.APPS_ROUNDED, size=18, color=C_ACENTO)),
                ft.Column([
                    ft.Text(m["nombre"], size=14, weight=ft.FontWeight.W_700, color="#FFFFFF"),
                    ft.Text(m.get("desc") or "", size=11.5, color=C_TEXTO_2, max_lines=1,
                            overflow=ft.TextOverflow.ELLIPSIS),
                ], spacing=0, tight=True, expand=True),
                flecha,
            ], spacing=10, vertical_alignment=ft.CrossAxisAlignment.CENTER))
        fila.data = {"flecha": flecha}
        return fila

    def _menu_lateral(self, m: dict):
        filas = [ft.Container(padding=ft.Padding.only(left=12, top=6, bottom=6),
                              content=ft.Text(m["nombre"].upper(), size=10.5, weight=ft.FontWeight.W_700,
                                              color=C_TEXTO_2))]
        for s_idx, texto in m.get("pantallas") or []:
            filas.append(ft.Container(
                padding=ft.Padding.symmetric(horizontal=12, vertical=8), border_radius=7, ink=True,
                on_click=lambda e, i=m["idx"], s=s_idx: self._ir(i, s),
                on_hover=self._hover_pantalla,
                content=ft.Text(texto, size=13, color="#CBD5E1")))
        return ft.Column(filas, spacing=0, tight=True)

    def _resultados(self, texto: str):
        q = _norm(texto)
        hits = []
        for g in self.grupos:
            for m in g["modulos"]:
                nm = _norm(m["nombre"])
                if q in nm or q in _norm(m.get("desc") or ""):
                    hits.append((0, m, m.get("inicio", 0), m["nombre"], m.get("desc") or g["titulo"]))
                for s_idx, t in m.get("pantallas") or []:
                    if q in _norm(t) or q in nm + " " + _norm(t):
                        hits.append((1, m, s_idx, f"{m['nombre']} › {t}", g["titulo"]))
        hits.sort(key=lambda h: h[0])
        return hits[:12]

    # ------------------------------------------------------------------ acciones
    def _entrar_boton(self, idx, e):
        try:
            self.x_boton[idx] = float(e.global_position.x) - float(e.local_position.x)
        except Exception:
            pass
        if self.abierto != idx:
            self.abrir(idx)

    def _hover_modulo(self, m: dict, e):
        if not _es_true(e.data) or self.mod_activo == m["idx"]:
            return
        self.mod_activo = m["idx"]
        for idx_m, fila in self.filas_mod.items():
            activo = idx_m == self.mod_activo
            fila.bgcolor = C_ACTIVO if activo else None
            fila.data["flecha"].color = C_ACENTO if activo else C_TEXTO_2
        con_menu = len(m.get("pantallas") or []) > 1
        self.sub.content = self._menu_lateral(m) if con_menu else None
        self.sub.visible = con_menu
        self.page.update()

    def _hover_pantalla(self, e):
        e.control.bgcolor = "#1E2A2E" if _es_true(e.data) else None
        e.control.update()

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
        self.mod_activo = None
        self.filas_mod = {m["idx"]: self._fila_modulo(m) for m in g["modulos"]}
        self.sub = ft.Container(
            width=ANCHO_SUB, visible=False, margin=ft.Margin.only(left=8),
            padding=ft.Padding.only(left=8), border=ft.Border(left=ft.BorderSide(1, C_BORDE)))
        self.panel.content = ft.Row([
            ft.Container(width=ANCHO_LISTA, content=ft.Column(list(self.filas_mod.values()), spacing=2, tight=True)),
            self.sub,
        ], spacing=0, tight=True, vertical_alignment=ft.CrossAxisAlignment.START)
        # Bajo el botón del grupo, sin salirse de la pantalla por la derecha
        x = self.x_boton.get(idx, 220 + 110 * idx)
        ancho = ANCHO_LISTA + 18 + (ANCHO_SUB + 17 if any(len(m.get("pantallas") or []) > 1 for m in g["modulos"]) else 0)
        ancho_pag = float(getattr(self.page, "width", None) or 1400)
        self.panel.left = max(8, min(x, ancho_pag - ancho - 12))
        self.panel.right = None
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
        grupo = self.abierto if isinstance(self.abierto, int) else None   # un módulo puede estar en dos grupos
        self._ultimo_elegido = (idx_mod, grupo)
        self.abierto = None
        self.capa.visible = False
        self.txt_buscar.value = ""
        self.marcar_modulo(idx_mod, grupo)
        self.page.update()
        self.al_ir(idx_mod, sub)

    def _ir_inicio(self):
        self.abierto = None
        self.capa.visible = False
        self.marcar_modulo(-1)
        self.page.update()
        self.al_inicio()

    def marcar_modulo(self, idx_mod: int, grupo: int = None):
        """Resalta el grupo del módulo abierto (-1 = Inicio). Si el módulo está en varios grupos, el del menú usado."""
        self.grupo_activo = -1
        if grupo is None and getattr(self, "_ultimo_elegido", (None, None))[0] == idx_mod:
            grupo = self._ultimo_elegido[1]          # main.py vuelve a marcar el módulo al abrirlo
        if grupo is not None and 0 <= grupo < len(self.grupos) and any(m["idx"] == idx_mod for m in self.grupos[grupo]["modulos"]):
            self.grupo_activo = grupo
            self._pintar_botones()
            return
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
        self.panel.content = ft.Container(width=640, padding=ft.Padding.symmetric(horizontal=12, vertical=8),
                                          content=ft.Column(filas, spacing=2, tight=True))
        self.panel.left = None
        self.panel.right = 16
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
# Cada entrada es un código de módulo (todas sus pantallas) o (código, [pantallas], nombre, descripción) para
# mostrar solo algunas pantallas de un módulo bajo otro nombre: así un módulo grande queda repartido por tarea
# (por ejemplo, Almacenamiento: "Ubicar y mover pallets" en Mov. LPN y "Gemelo y ocupación" en Inventario).
GRUPOS_TORRE = [
    ("Recepción", ["PC_LLEGADAS", "PC_RECEPCION", "PC_DEVOLUCIONES", "PC_CALIDAD_AQL", "PC_RECEPCION_CCP",
                   ("PC_IMPRESION", [0, 1], "Etiquetas de pallet", "LPN nuevas y reimprimir pallet recibido")]),
    ("Mov. LPN", [("PC_ALMACENAMIENTO", [0, 1, 2], "Ubicar y mover pallets", "Mapa de racks, reabastecimiento y buscar pallet"),
                  ("PC_INVENTARIO", [4, 6], "Trazabilidad y consolidación", "Historia de cada LPN y consolidar picking")]),
    ("Inventario", [("PC_INVENTARIO", [0, 1, 2, 3, 5, 7], "Inventario", "Stock, conteos, conciliación y picking fijo"),
                    "PC_INVENTARIO_GENERAL", "PC_INVENTARIO_CCP",
                    ("PC_ALMACENAMIENTO", [3, 4], "Gemelo y ocupación", "Gemelo digital 3D y ocupación del CD"),
                    ("PC_IMPRESION", [2], "Etiquetas de ubicación", "Ubicación y tótem por rack o zona")]),
    ("Despacho", ["PC_OLAS", "PC_GESTION_OT", "PC_CARGAS", "PC_DESPACHOS", "PC_RUTEO",
                  ("PC_IMPRESION", [3, 4], "Etiquetas de cliente", "Cencosud y Mercado Libre")]),
    ("Indicadores", ["PC_DASHBOARD", "MONITOR"]),
    ("Administración", ["PC_ADMIN_MAESTRA", "PC_CLAVES", "PC_DESARROLLADOR"]),
]


def _codigo_entrada(entrada) -> str:
    return entrada if isinstance(entrada, str) else entrada[0]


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
        for entrada in codigos:
            cod = _codigo_entrada(entrada)
            for i, k in claves.items():
                if k == cod and permitido(i):
                    pantallas = [(s, texto_sub(t)) for s, (t, _ico) in enumerate(vistas_mapa[i][5])]
                    m = {"idx": i, "nombre": nombre_corto(i), "desc": descripcion(i), "icono": vistas_mapa[i][1],
                         "pantallas": pantallas}
                    if not isinstance(entrada, str):            # solo algunas pantallas del módulo
                        _c, solo, nombre, desc = entrada
                        filtradas = [p for p in pantallas if p[0] in solo]
                        if not filtradas:
                            continue
                        m.update({"nombre": nombre, "desc": desc, "pantallas": filtradas, "inicio": filtradas[0][0]})
                    mods.append(m)
        if mods:
            grupos.append({"titulo": titulo, "modulos": mods})
    # Un módulo nuevo que no esté en ningún grupo igual aparece (al final, en "Otros")
    usados = {m["idx"] for g in grupos for m in g["modulos"]}
    otros = [i for i in range(len(vistas_mapa)) if i not in usados and permitido(i)
             and claves[i] not in {_codigo_entrada(c) for _, cs in GRUPOS_TORRE for c in cs}]
    if otros:
        grupos.append({"titulo": "Otros", "modulos": [
            {"idx": i, "nombre": nombre_corto(i), "desc": descripcion(i), "icono": vistas_mapa[i][1],
             "pantallas": [(s, texto_sub(t)) for s, (t, _ico) in enumerate(vistas_mapa[i][5])]} for i in otros]})
    return grupos
