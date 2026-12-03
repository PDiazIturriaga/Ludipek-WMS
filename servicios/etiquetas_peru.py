"""Etiquetas PDF (hoja A4, 2 x 6 por página) para el inventario por sede (Perú, Concepción): ubicaciones y productos.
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


def pdf_etiquetas_ubicaciones(ubicaciones: list, ruta: str, sede: str = "PERÚ") -> str:
    """ubicaciones: [{"codigo","tipo","pasillo"}]"""
    c = canvas.Canvas(ruta, pagesize=A4)
    c.setTitle("Etiquetas de ubicaciones - Perú")
    for i, u in enumerate(ubicaciones):
        tipo = {"ALTURA": "Altura", "PICKING": "Picking", "PISO": "Piso"}.get(u.get("tipo"), u.get("tipo") or "")
        _etiqueta(c, i, str(u["codigo"]), f"LUDIPEK {sede} · UBICACIÓN", f"Pasillo {u.get('pasillo') or ''} · {tipo}")
    if len(ubicaciones) % (COLS * FILAS):
        c.showPage()
    c.save()
    return ruta


def pdf_etiquetas_productos(productos: list, ruta: str, copias: int = 1, sede: str = "PERÚ") -> str:
    """productos: [{"sku","descripcion","unidades_por_caja"}]"""
    c = canvas.Canvas(ruta, pagesize=A4)
    c.setTitle("Etiquetas de productos - Perú")
    i = 0
    for p in productos:
        for _ in range(max(1, int(copias or 1))):
            _etiqueta(c, i, str(p["sku"]), f"LUDIPEK {sede} · PRODUCTO", str(p.get("descripcion") or ""),
                      f"Caja = {int(p.get('unidades_por_caja') or 1)} UN")
            i += 1
    if i % (COLS * FILAS):
        c.showPage()
    c.save()
    return ruta


def pdf_carteles_preimpresos(ubicaciones: list, ruta: str, inventario: str = "", sede: str = "PERÚ") -> str:
    """Cartel INVENTARIADO preimpreso por ubicación (A4, 2 x 4), para pegar apenas se guarda el conteo.
    Lleva la ubicación, su QR y líneas para anotar a mano quién contó, hora e ID de conteo.
    ubicaciones: [{"codigo","tipo","pasillo"}] en el orden de recorrido."""
    cols, filas = 2, 4
    mx, my = 8 * mm, 10 * mm
    an, al = (A4[0] - 2 * mx) / cols, (A4[1] - 2 * my) / filas
    verde = (0.02, 0.47, 0.34)
    c = canvas.Canvas(ruta, pagesize=A4)
    c.setTitle("Carteles INVENTARIADO preimpresos - Perú")
    for i, u in enumerate(ubicaciones):
        pos = i % (cols * filas)
        x0 = mx + (pos % cols) * an
        y0 = A4[1] - my - (pos // cols + 1) * al
        cod = str(u.get("codigo") or u.get("ubicacion") or "")
        c.setStrokeColorRGB(*verde)
        c.setLineWidth(2.2)
        c.roundRect(x0 + 3, y0 + 3, an - 6, al - 6, 8)
        c.setFillColorRGB(*verde)
        c.roundRect(x0 + 3, y0 + al - 17 * mm, an - 6, 14 * mm, 8, fill=1, stroke=0)
        c.setFillColorRGB(1, 1, 1)
        c.setFont("Helvetica-Bold", 22)
        c.drawCentredString(x0 + an / 2, y0 + al - 12.5 * mm, "INVENTARIADO")
        lado = 17 * mm
        _qr(c, cod, x0 + an - lado - 6 * mm, y0 + al - 20 * mm - lado, lado)
        c.setFillColorRGB(0, 0, 0)
        _texto_ajustado(c, cod, x0 + 7 * mm, y0 + al - 30 * mm, an - lado - 18 * mm, "Helvetica-Bold", 30, 12)
        tipo = {"ALTURA": "Altura", "PICKING": "Picking", "PISO": "Piso"}.get(u.get("tipo"), u.get("tipo") or "")
        c.setFont("Helvetica", 8.5)
        c.setFillColorRGB(0.35, 0.35, 0.35)
        c.drawString(x0 + 7 * mm, y0 + al - 35 * mm, f"Pasillo {u.get('pasillo') or ''} · {tipo}")
        c.setFillColorRGB(0, 0, 0)
        c.setFont("Helvetica", 9.5)
        c.setLineWidth(0.6)
        c.setStrokeColorRGB(0.3, 0.3, 0.3)
        for k, (et, ancho) in enumerate((("Contó:", 40), ("Hora:", 22), ("ID conteo: PE-", 18))):
            yy = y0 + al - 44 * mm - (k // 2) * 7 * mm
            xx = x0 + 7 * mm + (k % 2) * 48 * mm if k < 2 else x0 + 7 * mm
            c.drawString(xx, yy, et)
            w = c.stringWidth(et, "Helvetica", 9.5) + 1.5
            c.line(xx + w, yy - 1, xx + w + ancho * mm - w if k < 2 else xx + w + ancho * mm, yy - 1)
        c.rect(x0 + 50 * mm, y0 + al - 51.5 * mm, 3.2 * mm, 3.2 * mm, stroke=1, fill=0)
        c.drawString(x0 + 55 * mm, y0 + al - 51 * mm, "Reconteo")
        c.setFont("Helvetica-Bold", 11)
        c.setFillColorRGB(0.72, 0.11, 0.11)
        c.drawString(x0 + 7 * mm, y0 + 12 * mm, "NO MOVER MERCADERÍA HASTA EL CIERRE")
        c.setFillColorRGB(0.4, 0.4, 0.4)
        c.setFont("Helvetica", 7.5)
        c.drawString(x0 + 7 * mm, y0 + 6.5 * mm, f"LUDIPEK {sede} {inventario}".strip() + " · pegar al guardar el conteo")
        c.setFillColorRGB(0, 0, 0)
        if pos == cols * filas - 1:
            c.showPage()
    if len(ubicaciones) % (cols * filas):
        c.showPage()
    c.save()
    return ruta
