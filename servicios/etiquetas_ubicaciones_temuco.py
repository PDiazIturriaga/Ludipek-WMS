"""Etiquetas de ubicación de la Bodega Temuco (script 155, layout Layout_CD_Temuco).

Formatos (todas con QR del código WMS, que es lo que lee el celular):
  · Posiciones de piso (AL, GW, IN, GC, ME, MT, FC) y zona de picking ZP ... 200 × 100 mm (en el piso o el muro)
  · Estantes por columna y nivel (EI, ET, EM, EF, EV, EB) ................ 100 × 50 mm (borde de bandeja)
  · Cartel de zona (uno por fila de piso o estante) ...................... A4 horizontal, opcional
Franja de color por tipo: piso naranjo, picking verde, estante turquesa, merma rojo.
"""
import re
import shutil
from pathlib import Path

import qrcode
from fpdf import FPDF

BODEGA = "Bodega Temuco"
MARCA = "LUDIPEK · CD TEMUCO"
COLOR = {"PISO": (194, 65, 12), "PICKING": (4, 120, 87), "ESTANTE": (15, 118, 110), "MERMA": (185, 28, 28), "OTRA": (30, 30, 30)}
ZONAS = {"AL": ("AMERICA LITTER", "PISO"), "GW": ("GIGWI", "PISO"), "IN": ("INABA", "PISO"), "GC": ("GIGWI CAMAS · PISO 2", "PISO"),
         "ME": ("MERMAS", "MERMA"), "MT": ("MARKETING", "PISO"), "FC": ("FECHA CORTA", "PISO"), "ZP": ("ZONA PICKING", "PICKING"),
         "EI": ("ESTANTE INABA", "ESTANTE"), "ET": ("ESTANTE TRIXIE", "ESTANTE"), "EM": ("ESTANTE MARKETING", "ESTANTE"),
         "EF": ("ESTANTE FERAL", "ESTANTE"), "EV": ("ESTANTE VETPLUS", "ESTANTE"), "EB": ("ESTANTE BOEHRINGER · PISO 2", "ESTANTE")}
_COD = re.compile(r"^([A-Z]{2})-(\d{2})-(\d{2})$")


def describir_ubicacion_temuco(codigo: str, marca: str = "") -> dict:
    c = str(codigo or "").strip().upper()
    m = _COD.match(c)
    if not m or m.group(1) not in ZONAS:
        return {"codigo": c, "grupo": "OTRAS", "tipo": "OTRA", "formato": "GRANDE", "columna": 0, "nivel": 0,
                "titulo": "BODEGA TEMUCO", "detalle": "", "pie": "BODEGA TEMUCO", "zona": "OTRAS"}
    pre, a, b = m.group(1), int(m.group(2)), int(m.group(3))
    nombre, tipo = ZONAS[pre]
    if tipo == "ESTANTE":
        return {"codigo": c, "grupo": pre, "zona": nombre, "tipo": tipo, "formato": "BANDEJA", "columna": a, "nivel": b,
                "titulo": f"{nombre} · COLUMNA {a:02d}", "detalle": f"NIVEL {b:02d}" + (f" · {marca}" if marca else ""),
                "pie": f"{nombre.split(' · ')[0]} · PICKING"}
    if tipo == "PICKING":
        return {"codigo": c, "grupo": pre, "zona": nombre, "tipo": tipo, "formato": "GRANDE", "columna": a, "nivel": b,
                "titulo": f"{nombre} · FILA {a:02d} · POSICIÓN {b:02d}", "detalle": "PICKING", "pie": f"{nombre} · PICKING"}
    pie = "MERMA · NO SE PICKEA" if tipo == "MERMA" else "ALMACENAJE EN PISO · 1 PALLET"
    return {"codigo": c, "grupo": f"{pre}-{a:02d}", "zona": f"{nombre} · FILA {a:02d}", "tipo": tipo, "formato": "GRANDE",
            "columna": b, "nivel": 0, "titulo": f"{nombre} · FILA {a:02d} · POSICIÓN {b:02d}", "detalle": "1 PALLET",
            "pie": f"{nombre.split(' · ')[0]} · {pie}"}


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


def _grande(pdf: FPDF, d: dict, qr: Path):
    """200 × 100 mm: código grande y QR (posiciones de piso y zona de picking)."""
    r, g, b = COLOR.get(d["tipo"], COLOR["OTRA"])
    pdf.add_page()
    pdf.set_fill_color(r, g, b); pdf.rect(0, 0, 6, 100, style="F")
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
    pdf.set_draw_color(203, 213, 225); pdf.set_line_width(0.4); pdf.rect(124, 8, 70, 70)
    pdf.image(str(qr), x=126, y=10, w=66)
    pdf.set_fill_color(r, g, b); pdf.rect(0, 85, 200, 15, style="F")
    pdf.set_text_color(255, 255, 255); pdf.set_font("Helvetica", "B", 11)
    pdf.set_xy(12, 89.5); pdf.cell(80, 6, MARCA)
    _ajustar(pdf, d["pie"], 104, 11, 7)
    pdf.set_xy(88, 89.5); pdf.cell(106, 6, d["pie"], align="R")
    pdf.set_draw_color(15, 23, 42); pdf.set_line_width(0.3); pdf.rect(0.3, 0.3, 199.4, 99.4)


def _bandeja(pdf: FPDF, d: dict, qr: Path):
    """100 × 50 mm: borde de bandeja del estante."""
    r, g, b = COLOR.get(d["tipo"], COLOR["OTRA"])
    pdf.add_page()
    pdf.image(str(qr), x=3, y=3, w=36)
    pdf.set_text_color(15, 23, 42)
    _ajustar(pdf, d["codigo"], 56, 26, 14)
    pdf.set_xy(41, 4); pdf.cell(57, 12, d["codigo"])
    pdf.set_text_color(51, 65, 85)
    _ajustar(pdf, d["titulo"], 56, 8.5, 6)
    pdf.set_xy(41, 18); pdf.cell(57, 5, d["titulo"])
    pdf.set_text_color(r, g, b)
    _ajustar(pdf, d["detalle"], 56, 12, 7)
    pdf.set_xy(41, 25); pdf.cell(57, 7, d["detalle"])
    pdf.set_fill_color(r, g, b); pdf.rect(0, 40, 100, 10, style="F")
    pdf.set_text_color(255, 255, 255); pdf.set_font("Helvetica", "B", 7.5)
    pdf.set_xy(3, 42.5); pdf.cell(50, 5, MARCA)
    pdf.set_xy(47, 42.5); pdf.cell(50, 5, d["pie"], align="R")
    pdf.set_draw_color(15, 23, 42); pdf.set_line_width(0.3); pdf.rect(0.3, 0.3, 99.4, 49.4)


def _carteles(por_grupo: dict, ruta: Path):
    pdf = FPDF(orientation="L", unit="mm", format="A4")
    pdf.set_auto_page_break(False)
    for grupo, items in por_grupo.items():
        d0 = items[0]
        r, g, b = COLOR.get(d0["tipo"], COLOR["OTRA"])
        if d0["formato"] == "BANDEJA":
            cols = sorted({d["columna"] for d in items}); nivs = sorted({d["nivel"] for d in items})
            titulo = d0["zona"]
            sub = f"{len(cols)} COLUMNA{'S' if len(cols) != 1 else ''} · {len(nivs)} NIVELES · TODO ES PICKING"
        else:
            pos = sorted({d["columna"] for d in items})
            titulo = d0["zona"]
            sub = f"POSICIONES {pos[0]:02d} A {pos[-1]:02d} · " + ("PICKING" if d0["tipo"] == "PICKING" else
                                                                ("MERMA" if d0["tipo"] == "MERMA" else "1 PALLET POR POSICIÓN"))
        pdf.add_page()
        pdf.set_fill_color(r, g, b); pdf.rect(0, 0, 297, 34, style="F")
        pdf.set_text_color(255, 255, 255); pdf.set_font("Helvetica", "B", 16)
        pdf.set_xy(14, 12); pdf.cell(200, 10, MARCA)
        pdf.set_text_color(15, 23, 42)
        _ajustar(pdf, titulo, 270, 80, 30)
        pdf.set_xy(0, 58); pdf.cell(297, 60, titulo, align="C")
        _ajustar(pdf, sub, 260, 22, 12)
        pdf.set_text_color(51, 65, 85); pdf.set_xy(0, 130); pdf.cell(297, 14, sub, align="C")
        pdf.set_fill_color(r, g, b); pdf.rect(0, 196, 297, 14, style="F")
        pdf.set_draw_color(15, 23, 42); pdf.set_line_width(0.4); pdf.rect(0.4, 0.4, 296.2, 209.2)
    pdf.output(str(ruta))


def generar_pdfs_ubicaciones_temuco(codigos, carpeta_salida: str, marcas: dict | None = None, carteles: bool = True) -> list[str]:
    """Un PDF por formato y zona (pisos 200×100, estantes 100×50) y, si se pide, los carteles A4 de cada zona."""
    salida = Path(carpeta_salida); salida.mkdir(parents=True, exist_ok=True)
    qr_dir = salida / "_qrs_temuco"
    marcas = marcas or {}
    por_archivo, por_grupo = {}, {}
    for c in codigos:
        d = describir_ubicacion_temuco(c, marcas.get(str(c).upper(), ""))
        pre = d["codigo"][:2]
        por_archivo.setdefault((pre, d["formato"]), []).append(d)
        por_grupo.setdefault(d["grupo"], []).append(d)
    dibujo = {"GRANDE": ((100, 200), "L", _grande), "BANDEJA": ((50, 100), "L", _bandeja)}
    archivos = []
    for (pre, formato), items in sorted(por_archivo.items()):
        items.sort(key=lambda d: d["codigo"])
        tam, orient, dibujar = dibujo[formato]
        pdf = FPDF(orientation=orient, unit="mm", format=tam)
        pdf.set_auto_page_break(False)
        for d in items:
            dibujar(pdf, d, _qr(d["codigo"], qr_dir))
        nombre = ZONAS.get(pre, ("OTRAS", ""))[0].split(" · ")[0].replace(" ", "_")
        ruta = salida / f"Etiquetas_TEMUCO_{pre}_{nombre}.pdf"
        pdf.output(str(ruta)); archivos.append(str(ruta))
    if carteles and por_grupo:
        ruta = salida / "Carteles_zona_TEMUCO.pdf"
        _carteles({g: sorted(v, key=lambda d: d["codigo"]) for g, v in sorted(por_grupo.items()) if g != "OTRAS"}, ruta)
        archivos.append(str(ruta))
    shutil.rmtree(qr_dir, ignore_errors=True)
    return archivos
