"""Etiquetas PDF (hoja A4, 2 x 6 por página) para el inventario de Perú: ubicaciones y productos.
Cada etiqueta lleva el código en grande, código de barras Code128 y QR (el celular lee cualquiera de los dos)."""
from reportlab.graphics import renderPDF
from reportlab.graphics.barcode import code128
from reportlab.graphics.barcode.qr import QrCodeWidget
from reportlab.graphics.shapes import Drawing
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.pdfgen import canvas

COLS, FILAS = 2, 6
MARGEN_X, MARGEN_Y = 8 * mm, 10 * mm
ANCHO = (A4[0] - 2 * MARGEN_X) / COLS
ALTO = (A4[1] - 2 * MARGEN_Y) / FILAS


def _qr(c, valor, x, y, lado):
    w = QrCodeWidget(valor)
    b = w.getBounds()
    d = Drawing(lado, lado, transform=[lado / (b[2] - b[0]), 0, 0, lado / (b[3] - b[1]), 0, 0])
    d.add(w)
    renderPDF.draw(d, c, x, y)


def _texto_ajustado(c, texto, x, y, ancho_max, fuente, tam_max, tam_min=7):
    tam = tam_max
    while tam > tam_min and c.stringWidth(texto, fuente, tam) > ancho_max:
        tam -= 1
    c.setFont(fuente, tam)
    c.drawString(x, y, texto)


def _etiqueta(c, i, codigo, titulo, linea2="", linea3=""):
    pos = i % (COLS * FILAS)
    col, fila = pos % COLS, pos // COLS
    x0 = MARGEN_X + col * ANCHO
    y0 = A4[1] - MARGEN_Y - (fila + 1) * ALTO
    c.setStrokeColorRGB(0.75, 0.75, 0.75)
    c.setLineWidth(0.4)
    c.roundRect(x0 + 2, y0 + 2, ANCHO - 4, ALTO - 4, 6)
    lado_qr = ALTO - 16 * mm
    _qr(c, codigo, x0 + ANCHO - lado_qr - 6 * mm, y0 + 10 * mm, lado_qr)
    ancho_txt = ANCHO - lado_qr - 16 * mm
    c.setFillColorRGB(0.07, 0.18, 0.32)
    c.setFont("Helvetica", 7.5)
    c.drawString(x0 + 6 * mm, y0 + ALTO - 9 * mm, titulo)
    c.setFillColorRGB(0, 0, 0)
    _texto_ajustado(c, codigo, x0 + 6 * mm, y0 + ALTO - 20 * mm, ancho_txt, "Helvetica-Bold", 26, 10)
    if linea2:
        _texto_ajustado(c, linea2[:60], x0 + 6 * mm, y0 + ALTO - 26 * mm, ancho_txt, "Helvetica", 8.5, 6)
    if linea3:
        _texto_ajustado(c, linea3[:60], x0 + 6 * mm, y0 + ALTO - 30.5 * mm, ancho_txt, "Helvetica", 8.5, 6)
    bc = code128.Code128(codigo, barHeight=9 * mm, barWidth=0.95)
    escala = min(1.0, ancho_txt / max(bc.width, 1))
    c.saveState()
    c.translate(x0 + 6 * mm, y0 + 5 * mm)
    c.scale(escala, 1)
    bc.drawOn(c, 0, 0)
    c.restoreState()
    if pos == COLS * FILAS - 1:
        c.showPage()


def pdf_etiquetas_ubicaciones(ubicaciones: list, ruta: str) -> str:
    """ubicaciones: [{"codigo","tipo","pasillo"}]"""
    c = canvas.Canvas(ruta, pagesize=A4)
    c.setTitle("Etiquetas de ubicaciones - Perú")
    for i, u in enumerate(ubicaciones):
        tipo = {"ALTURA": "Altura", "PICKING": "Picking", "PISO": "Piso"}.get(u.get("tipo"), u.get("tipo") or "")
        _etiqueta(c, i, str(u["codigo"]), "LUDIPEK PERÚ · UBICACIÓN", f"Pasillo {u.get('pasillo') or ''} · {tipo}")
    if len(ubicaciones) % (COLS * FILAS):
        c.showPage()
    c.save()
    return ruta


def pdf_etiquetas_productos(productos: list, ruta: str, copias: int = 1) -> str:
    """productos: [{"sku","descripcion","unidades_por_caja"}]"""
    c = canvas.Canvas(ruta, pagesize=A4)
    c.setTitle("Etiquetas de productos - Perú")
    i = 0
    for p in productos:
        for _ in range(max(1, int(copias or 1))):
            _etiqueta(c, i, str(p["sku"]), "LUDIPEK PERÚ · PRODUCTO", str(p.get("descripcion") or ""),
                      f"Caja = {int(p.get('unidades_por_caja') or 1)} UN")
            i += 1
    if i % (COLS * FILAS):
        c.showPage()
    c.save()
    return ruta
