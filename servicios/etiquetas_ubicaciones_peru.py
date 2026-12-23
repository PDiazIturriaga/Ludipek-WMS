"""Etiquetas de ubicación de la Bodega Perú Céntrica (scripts 148 y 149: racks A-D y estante E1).

Formatos (todas con QR del código WMS, que es lo que lee el celular):
  · Rack nivel 01 (picking) y pisos P1-P5 ......... 200 × 100 mm (de pie, a la vista del operador)
  · Rack nivel 02 en adelante (reserva) ............ 100 × 100 mm (viga, se lee desde el piso)
  · Estante E1 y refrigeradoras R01-R07 ............ 100 × 50 mm (borde de bandeja o puerta)
  · Cartel de zona (uno por rack, piso, estante o cadena de frío) ... A4 horizontal, opcional
La franja inferior va en el color del tipo de ubicación para distinguirlo de lejos:
picking verde, reserva gris oscuro, piso naranjo, estante turquesa, cadena de frío azul.
"""
import re
import shutil
from pathlib import Path

import qrcode
from fpdf import FPDF

BODEGA = "Bodega Peru Centrica"
MARCA = "LUDIPEK PERÚ · CÉNTRICA"
COLOR = {"PICKING": (4, 120, 87), "RESERVA": (30, 41, 59), "PISO": (194, 65, 12), "ESTANTE": (15, 118, 110),
         "FRIO": (29, 78, 216), "OTRA": (30, 30, 30)}
PISOS = {"P1": ("PISO INABA P1", 6), "P2": ("PISO INABA P2", 4), "P3": ("PISO INABA P3", 6),
         "P4": ("PISO P4 · RAMPA", 8), "P5": ("PISO FARMINA P5", 8)}
_RACK = re.compile(r"^([A-Z])-(\d{2})-(\d{2})$")
_EST = re.compile(r"^E1-(\d{2})-(\d{2})$")
_FRIO = re.compile(r"^R-(\d{2})-(\d{2})$")
_PISO = re.compile(r"^(P[1-9])-(\d{2})$")


def describir_ubicacion_peru(codigo: str, capacidad=None) -> dict:
    """Grupo, tipo y textos de la etiqueta de una ubicación de Céntrica."""
    c = str(codigo or "").strip().upper()
    m = _FRIO.match(c)
    if m:
        r, n = int(m.group(1)), int(m.group(2))
        return {"codigo": c, "grupo": "FRIO", "zona": "CADENA DE FRÍO (R01-R07)", "tipo": "FRIO", "formato": "BANDEJA",
                "columna": r, "nivel": n, "titulo": f"REFRIGERADORA R{r:02d}", "detalle": f"NIVEL {n:02d}",
                "pie": "CADENA DE FRÍO · PICKING"}
    m = _EST.match(c)
    if m:
        p, n = int(m.group(1)), int(m.group(2))
        return {"codigo": c, "grupo": "ESTANTE_E1", "zona": "ESTANTE E1", "tipo": "ESTANTE", "formato": "BANDEJA",
                "columna": p, "nivel": n, "titulo": f"ESTANTE E1 · POSICIÓN {p:02d}", "detalle": f"NIVEL {n:02d}",
                "pie": "ESTANTE E1 · PICKING"}
    m = _PISO.match(c)
    if m:
        z, k = m.group(1), int(m.group(2))
        nom, cap_def = PISOS.get(z, (f"PISO {z}", None))
        cap = capacidad or cap_def
        tipo = "PICKING" if z == "P1" else "PISO"
        return {"codigo": c, "grupo": f"PISO_{z}", "zona": nom, "tipo": tipo, "formato": "GRANDE", "columna": k, "nivel": 0,
                "titulo": f"{nom} · POSICIÓN {k:02d}", "detalle": f"CAPACIDAD {cap} PALLETS" if cap else "",
                "pie": f"{nom} · {'PICKING' if tipo == 'PICKING' else 'ALMACENAJE EN PISO'}"}
    m = _RACK.match(c)
    if m:
        l, col, niv = m.group(1), int(m.group(2)), int(m.group(3))
        pick = niv == 1
        return {"codigo": c, "grupo": f"RACK_{l}", "zona": f"RACK {l}", "tipo": "PICKING" if pick else "RESERVA",
                "formato": "GRANDE" if pick else "ALTURA", "columna": col, "nivel": niv, "letra": l,
                "titulo": f"RACK {l} · COLUMNA {col:02d} · NIVEL {niv:02d}", "detalle": "NIVEL PICKING" if pick else f"RESERVA NIVEL {niv:02d}",
                "pie": f"RACK {l} · COL {col:02d} · NIVEL {niv:02d} · {'PICKING' if pick else 'RESERVA'}"}
    return {"codigo": c, "grupo": "OTRAS", "zona": "OTRAS", "tipo": "OTRA", "formato": "GRANDE", "columna": 0, "nivel": 0,
            "titulo": "BODEGA PERÚ CÉNTRICA", "detalle": "", "pie": "BODEGA PERÚ CÉNTRICA"}


def _qr(codigo: str, carpeta: Path) -> Path:
    carpeta.mkdir(parents=True, exist_ok=True)
    ruta = carpeta / f"{codigo}.png"
    if not ruta.exists():
        q = qrcode.QRCode(border=1, box_size=12, error_correction=qrcode.constants.ERROR_CORRECT_M)
        q.add_data(codigo); q.make(fit=True); q.make_image().save(ruta)
    return ruta


def _ajustar(pdf: FPDF, texto: str, ancho: float, tam: float, minimo: float = 10, estilo: str = "B"):
    pdf.set_font("Helvetica", estilo, tam)
    while pdf.get_string_width(texto) > ancho and tam > minimo:
        tam -= 1
        pdf.set_font("Helvetica", estilo, tam)
    return tam


def _flecha(pdf: FPDF, x: float, y: float, largo: float = 9, hacia: str = "abajo"):
    pdf.set_line_width(0.9)
    if hacia == "abajo":
        pdf.line(x, y, x, y + largo); pdf.line(x, y + largo, x - 2.6, y + largo - 3); pdf.line(x, y + largo, x + 2.6, y + largo - 3)
    else:
        pdf.line(x, y, x, y - largo); pdf.line(x, y - largo, x - 2.6, y - largo + 3); pdf.line(x, y - largo, x + 2.6, y - largo + 3)


def _grande(pdf: FPDF, d: dict, qr: Path):
    """200 × 100 mm: código grande y QR (rack nivel 01 y pisos)."""
    r, g, b = COLOR.get(d["tipo"], COLOR["OTRA"])
    pdf.add_page()
    pdf.set_fill_color(r, g, b); pdf.rect(0, 0, 6, 100, style="F")              # banda lateral de color
    pdf.set_text_color(100, 116, 139); pdf.set_font("Helvetica", "B", 12)
    pdf.set_xy(12, 9); pdf.cell(100, 6, "UBICACIÓN")
    pdf.set_text_color(15, 23, 42)
    _ajustar(pdf, d["codigo"], 104, 64, 30)
    pdf.set_xy(10, 18); pdf.cell(106, 30, d["codigo"])
    pdf.set_draw_color(203, 213, 225); pdf.set_line_width(0.4); pdf.line(12, 52, 112, 52)
    _ajustar(pdf, d["titulo"], 100, 13, 8)
    pdf.set_text_color(30, 41, 59); pdf.set_xy(12, 56); pdf.cell(100, 7, d["titulo"])
    if d["detalle"]:
        pdf.set_font("Helvetica", "B", 15); pdf.set_text_color(r, g, b)
        pdf.set_xy(12, 66); pdf.cell(100, 8, d["detalle"])
    if d["tipo"] == "PICKING" and d["grupo"].startswith("RACK_"):
        pdf.set_draw_color(r, g, b); _flecha(pdf, 108, 66, 9, "abajo")          # el pallet está debajo de la etiqueta
    pdf.set_draw_color(203, 213, 225); pdf.set_line_width(0.4); pdf.rect(124, 8, 70, 70)
    pdf.image(str(qr), x=126, y=10, w=66)
    pdf.set_fill_color(r, g, b); pdf.rect(0, 85, 200, 15, style="F")
    pdf.set_text_color(255, 255, 255); pdf.set_font("Helvetica", "B", 11)
    pdf.set_xy(12, 89.5); pdf.cell(80, 6, MARCA)
    _ajustar(pdf, d["pie"], 104, 11, 7)
    pdf.set_xy(88, 89.5); pdf.cell(106, 6, d["pie"], align="R")
    pdf.set_draw_color(15, 23, 42); pdf.set_line_width(0.3); pdf.rect(0.3, 0.3, 199.4, 99.4)


def _altura(pdf: FPDF, d: dict, qr: Path):
    """100 × 100 mm: rack nivel 02 en adelante, se lee desde el piso."""
    r, g, b = COLOR["RESERVA"]
    pdf.add_page()
    pdf.set_fill_color(r, g, b); pdf.rect(0, 0, 100, 13, style="F")
    pdf.set_text_color(255, 255, 255); pdf.set_font("Helvetica", "B", 11)
    pdf.set_xy(0, 3.5); pdf.cell(100, 6, f"RACK {d['letra']} · COLUMNA {d['columna']:02d}", align="C")
    pdf.set_text_color(15, 23, 42); pdf.set_font("Helvetica", "B", 17)
    pdf.set_xy(0, 15.5); pdf.cell(100, 8, f"NIVEL {d['nivel']:02d}", align="C")
    _ajustar(pdf, d["codigo"], 90, 30, 18)
    pdf.set_xy(0, 24); pdf.cell(100, 13, d["codigo"], align="C")
    pdf.image(str(qr), x=26, y=40, w=48)
    pdf.set_fill_color(r, g, b); pdf.rect(0, 91, 100, 9, style="F")
    pdf.set_text_color(255, 255, 255); pdf.set_font("Helvetica", "B", 8.5)
    pdf.set_xy(0, 93); pdf.cell(100, 5, f"{MARCA} · RESERVA", align="C")
    pdf.set_draw_color(15, 23, 42); pdf.set_line_width(0.3); pdf.rect(0.3, 0.3, 99.4, 99.4)


def _bandeja(pdf: FPDF, d: dict, qr: Path):
    """100 × 50 mm: borde de bandeja del estante o de la refrigeradora."""
    r, g, b = COLOR.get(d["tipo"], COLOR["OTRA"])
    pdf.add_page()
    pdf.image(str(qr), x=3, y=3, w=36)
    pdf.set_text_color(15, 23, 42)
    _ajustar(pdf, d["codigo"], 56, 26, 14)
    pdf.set_xy(41, 4); pdf.cell(57, 12, d["codigo"])
    pdf.set_font("Helvetica", "B", 8.5); pdf.set_text_color(51, 65, 85)
    _ajustar(pdf, d["titulo"], 56, 8.5, 6)
    pdf.set_xy(41, 18); pdf.cell(57, 5, d["titulo"])
    pdf.set_font("Helvetica", "B", 13); pdf.set_text_color(r, g, b)
    pdf.set_xy(41, 25); pdf.cell(57, 7, d["detalle"])
    pdf.set_fill_color(r, g, b); pdf.rect(0, 40, 100, 10, style="F")
    pdf.set_text_color(255, 255, 255); pdf.set_font("Helvetica", "B", 7.5)
    pdf.set_xy(3, 42.5); pdf.cell(50, 5, MARCA)
    pdf.set_xy(47, 42.5); pdf.cell(50, 5, d["pie"], align="R")
    pdf.set_draw_color(15, 23, 42); pdf.set_line_width(0.3); pdf.rect(0.3, 0.3, 99.4, 49.4)


def _niveles(nivs) -> str:
    return f"{len(nivs)} NIVEL" + ("ES" if len(nivs) != 1 else "")


def _carteles(items_por_grupo: dict, ruta: Path):
    """A4 horizontal: un cartel por rack / piso / estante / cadena de frío, para la cabecera o el muro."""
    pdf = FPDF(orientation="L", unit="mm", format="A4")
    pdf.set_auto_page_break(False)
    for grupo, items in items_por_grupo.items():
        d0 = items[0]
        tipo = "PISO" if grupo.startswith("PISO_") and grupo != "PISO_P1" else ("PICKING" if grupo == "PISO_P1" else d0["tipo"])
        if grupo.startswith("RACK_"):
            tipo = "RESERVA"
        r, g, b = COLOR.get(tipo, COLOR["OTRA"])
        cols = sorted({d["columna"] for d in items}); nivs = sorted({d["nivel"] for d in items if d["nivel"]})
        if grupo.startswith("RACK_"):
            titulo, sub = d0["zona"], f"COLUMNAS {cols[0]:02d} A {cols[-1]:02d} · {_niveles(nivs)} · NIVEL 01 ES PICKING"
        elif grupo == "FRIO":
            titulo, sub = "CADENA DE FRÍO", f"REFRIGERADORAS R{cols[0]:02d} A R{cols[-1]:02d} · {_niveles(nivs)} · TODO ES PICKING"
        elif grupo == "ESTANTE_E1":
            titulo, sub = "ESTANTE A", f"POSICIONES {cols[0]:02d} A {cols[-1]:02d} · {_niveles(nivs)} · TODO ES PICKING"
        else:
            titulo = d0["zona"]
            sub = f"POSICIONES {cols[0]:02d} A {cols[-1]:02d}" + (f" · {d0['detalle']} C/U" if d0["detalle"] else "") + (" · PICKING" if grupo == "PISO_P1" else "")
        pdf.add_page()
        pdf.set_fill_color(r, g, b); pdf.rect(0, 0, 297, 34, style="F")
        pdf.set_text_color(255, 255, 255); pdf.set_font("Helvetica", "B", 16)
        pdf.set_xy(14, 12); pdf.cell(200, 10, MARCA)
        pdf.set_text_color(15, 23, 42)
        _ajustar(pdf, titulo, 270, 110, 40)
        pdf.set_xy(0, 58); pdf.cell(297, 60, titulo, align="C")
        _ajustar(pdf, sub, 260, 22, 12)
        pdf.set_text_color(51, 65, 85); pdf.set_xy(0, 130); pdf.cell(297, 14, sub, align="C")
        pdf.set_fill_color(r, g, b); pdf.rect(0, 196, 297, 14, style="F")
        pdf.set_draw_color(15, 23, 42); pdf.set_line_width(0.4); pdf.rect(0.4, 0.4, 296.2, 209.2)
    pdf.output(str(ruta))


def generar_pdfs_ubicaciones_peru(codigos, carpeta_salida: str, capacidades: dict | None = None, carteles: bool = True) -> list[str]:
    """Un PDF por grupo y formato (p. ej. RACK_B picking, RACK_B altura, PISO_P1, FRIO) y, si se pide, los carteles de zona."""
    salida = Path(carpeta_salida); salida.mkdir(parents=True, exist_ok=True)
    qr_dir = salida / "_qrs"
    capacidades = capacidades or {}
    grupos, por_zona = {}, {}
    for c in codigos:
        d = describir_ubicacion_peru(c, capacidades.get(str(c).upper()))
        grupos.setdefault((d["grupo"], d["formato"]), []).append(d)
        por_zona.setdefault(d["grupo"], []).append(d)
    formatos = {"GRANDE": ((100, 200), "L", _grande), "ALTURA": ((100, 100), "P", _altura), "BANDEJA": ((50, 100), "L", _bandeja)}
    sufijo = {"GRANDE": "", "ALTURA": "_ALTURA", "BANDEJA": ""}
    archivos = []
    for (grupo, formato), items in sorted(grupos.items()):
        items.sort(key=lambda d: (d["nivel"], d["columna"], d["codigo"]) if formato == "ALTURA" else (d["columna"], d["nivel"], d["codigo"]))
        tam, orient, dibujar = formatos[formato]
        pdf = FPDF(orientation=orient, unit="mm", format=tam)
        pdf.set_auto_page_break(False)
        for d in items:
            dibujar(pdf, d, _qr(d["codigo"], qr_dir))
        ruta = salida / f"Etiquetas_CENTRICA_{grupo}{sufijo[formato]}.pdf"
        pdf.output(str(ruta)); archivos.append(str(ruta))
    if carteles and por_zona:
        orden = sorted(por_zona, key=lambda g: (0 if g.startswith("RACK_") else 1 if g == "ESTANTE_E1" else 2 if g == "FRIO" else 3, g))
        ruta = salida / "Carteles_zona_CENTRICA.pdf"
        _carteles({g: sorted(por_zona[g], key=lambda d: (d["columna"], d["nivel"])) for g in orden if g != "OTRAS"}, ruta)
        archivos.append(str(ruta))
    shutil.rmtree(qr_dir, ignore_errors=True)
    return archivos
