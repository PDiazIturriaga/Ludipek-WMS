"""Documentos de una OT de traslado Santiago -> Concepción (Gestión de OT en el PC).

1. reporte_ot_traslado: Excel para hacer la guía de traslado, con el mismo formato de los reportes de
   recepción y despacho (Resumen, Consolidado por SKU y Detalle por pallet).
2. generar_pdf_pallets_ot: hoja de contenido para pegar en cada pallet (una página por pallet), con el
   LPN en grande y su código de barras para escanearlo al recibir en Concepción.

Datos: wms_ot_avance (OT, líneas con pedido y múltiplo, pallets) + wms_ot_cajas_detalle (una fila por
caja registrada en el celular) + pesos de maestra_sku (opcional).
"""
import io
from datetime import date, datetime

from openpyxl import Workbook

from servicios.reporte_ejecutivo import (FMT_FECHA, FMT_FECHA_HORA, FMT_MILES, FMT_PCT, _cabecera_tabla, _datos_generales,
                                         _fila, _grafico_sku, _kpis, _seccion, _titulo, _anchos, _ajustar_texto, _venc)

ORIGEN = "Bodega Santiago"
DESTINO = "Bodega Concepción"


def _n(v) -> int:
    try:
        return int(float(v or 0))
    except (TypeError, ValueError):
        return 0


def _dt(v):
    """Fecha/hora de Supabase -> datetime local sin zona (para Excel)."""
    if not v:
        return None
    try:
        d = datetime.fromisoformat(str(v).replace("Z", "+00:00"))
        try:
            from zoneinfo import ZoneInfo
            d = d.astimezone(ZoneInfo("America/Santiago"))
        except Exception:
            pass
        return d.replace(tzinfo=None)
    except ValueError:
        return None


def _txt_dt(v) -> str:
    d = _dt(v)
    return d.strftime("%d-%m-%Y %H:%M") if d else "—"


def armar_datos_ot(avance: dict, cajas: list, pesos: dict = None) -> dict:
    """Agrupa las cajas por pallet + SKU + lote + vencimiento y por SKU. Las cajas son registros del celular:
    uno con las unidades de la caja completa (múltiplo) cuenta como caja; uno con menos, como unidades sueltas."""
    pesos = pesos or {}
    ot = avance.get("ot") or {}
    lineas = list(avance.get("lineas") or [])
    info = {str(l.get("sku") or "").upper(): l for l in lineas}
    orden_pallets = [str(p.get("lpn")) for p in (avance.get("pallets") or [])]
    pallets_info = {str(p.get("lpn")): p for p in (avance.get("pallets") or [])}

    detalle = {}
    for c in cajas or []:
        lpn = str(c.get("lpn") or "")
        sku = str(c.get("sku") or "").upper()
        lote = str(c.get("lote") or "S/L").upper()
        venc = str(c.get("fecha_vencimiento_cl") or "").strip()
        un = _n(c.get("unidades"))
        mult = max(_n(info.get(sku, {}).get("mult")), 1)
        k = (lpn, sku, lote, venc)
        d = detalle.setdefault(k, {"lpn": lpn, "sku": sku, "lote": lote, "venc": venc, "cajas": 0, "sueltas": 0,
                                   "unidades": 0, "mult": mult, "usuarios": set(), "ultima": None,
                                   "descripcion": c.get("descripcion") or info.get(sku, {}).get("descripcion") or ""})
        if mult > 1 and un == mult:
            d["cajas"] += 1
        else:
            d["sueltas"] += un
        d["unidades"] += un
        if c.get("usuario"):
            d["usuarios"].add(str(c.get("usuario")))
        t = _dt(c.get("creado_en"))
        if t and (d["ultima"] is None or t > d["ultima"]):
            d["ultima"] = t
    for d in detalle.values():
        d["peso"] = round(d["unidades"] * float(pesos.get(d["sku"]) or 0), 2)

    def orden_lpn(lpn):
        return orden_pallets.index(lpn) if lpn in orden_pallets else len(orden_pallets)

    filas = sorted(detalle.values(), key=lambda d: (orden_lpn(d["lpn"]), d["sku"], d["venc"], d["lote"]))

    # Pallets (en el orden en que se armaron)
    pallets = []
    for lpn in sorted({d["lpn"] for d in filas}, key=orden_lpn):
        ls = [d for d in filas if d["lpn"] == lpn]
        p = pallets_info.get(lpn, {})
        pallets.append({
            "lpn": lpn, "numero": orden_lpn(lpn) + 1, "estado": "ARMANDO" if p.get("estado") == "ABIERTO" else (p.get("estado") or ""),
            "lineas": ls, "skus": len({d["sku"] for d in ls}), "cajas": sum(d["cajas"] for d in ls),
            "sueltas": sum(d["sueltas"] for d in ls), "unidades": sum(d["unidades"] for d in ls),
            "peso": round(sum(d["peso"] for d in ls), 2),
            "operadores": ", ".join(sorted({u for d in ls for u in d["usuarios"]})),
            "cerrado": _dt(p.get("cerrado_en")), "inicio": _dt(p.get("primera") or p.get("creado_en")),
        })

    # SKU contra el pedido
    skus = []
    for sku in sorted({str(l.get("sku") or "").upper() for l in lineas} | {d["sku"] for d in filas}):
        ls = [d for d in filas if d["sku"] == sku]
        l = info.get(sku, {})
        pedido = _n(l.get("pedido"))
        un = sum(d["unidades"] for d in ls)
        skus.append({
            "sku": sku, "descripcion": l.get("descripcion") or (ls[0]["descripcion"] if ls else ""),
            "lotes": sorted({d["lote"] for d in ls}), "vencs": sorted({d["venc"] or "S/F" for d in ls}),
            "pallets": len({d["lpn"] for d in ls}), "cajas": sum(d["cajas"] for d in ls),
            "sueltas": sum(d["sueltas"] for d in ls), "unidades": un, "pedido": pedido, "mult": max(_n(l.get("mult")), 1),
            "peso": round(sum(d["peso"] for d in ls), 2), "en_pedido": sku in info,
        })
    return {"ot": ot, "numero": ot.get("numero") or ot.get("numero_ov") or "OT", "filas": filas, "pallets": pallets,
            "skus": skus, "con_peso": any(pesos.values()) if pesos else False}


# ============================================================================ Excel
def reporte_ot_traslado(datos: dict, ruta: str, emitido: datetime = None) -> str:
    emitido = emitido or datetime.now()
    ot, numero = datos["ot"], datos["numero"]
    filas, pallets, skus = datos["filas"], datos["pallets"], datos["skus"]

    wb = Workbook()
    ws = wb.active
    ws.title = "Resumen"
    wc = wb.create_sheet("Consolidado por SKU")
    wd = wb.create_sheet("Detalle por pallet")

    # ---------------- Detalle por pallet ----------------
    cols_d = ["N°", "OT", "Destino", "Pallet (LPN)", "Estado pallet", "SKU", "Descripción", "Lote", "Vencimiento", "Cajas",
              "Unid. sueltas", "Unidades", "Unid. / Caja", "Peso neto kg", "Registrado por", "Último registro"]
    _titulo(wd, "P", f"LUDIPEK WMS — DETALLE POR PALLET ({numero})", f"Traslado {ORIGEN} → {DESTINO}")
    _cabecera_tabla(wd, 4, cols_d)
    f0 = 5
    estado_lpn = {p["lpn"]: p["estado"] for p in pallets}
    for i, d in enumerate(filas):
        _fila(wd, f0 + i, [i + 1, numero, DESTINO, d["lpn"], estado_lpn.get(d["lpn"], ""), d["sku"],
                           str(d["descripcion"] or "")[:45], d["lote"], _venc(d["venc"]) if d["venc"] else "S/F",
                           d["cajas"], d["sueltas"], d["unidades"], d["mult"] if d["mult"] > 1 else "-", d["peso"],
                           ", ".join(sorted(d["usuarios"])), d["ultima"]],
             {8: FMT_FECHA, 9: FMT_MILES, 10: FMT_MILES, 11: FMT_MILES, 13: "#,##0.0", 15: FMT_FECHA_HORA})
    fin = f0 + max(len(filas), 1) - 1
    rt = fin + 1
    _fila(wd, rt, ["", "", "", f"{len(pallets)} pallets", "", "TOTAL", f'=COUNTA(F{f0}:F{fin})&" líneas"', "", "",
                   f"=SUM(J{f0}:J{fin})", f"=SUM(K{f0}:K{fin})", f"=SUM(L{f0}:L{fin})", "", f"=SUM(N{f0}:N{fin})", "", ""],
         {9: FMT_MILES, 10: FMT_MILES, 11: FMT_MILES, 13: "#,##0.0"}, total=True)
    _anchos(wd, [5, 14, 18, 16, 12, 14, 36, 12, 13, 9, 10, 11, 10, 11, 18, 17])
    wd.freeze_panes = "A5"
    wd.auto_filter.ref = f"A4:P{fin}"

    # ---------------- Consolidado por SKU (base para la guía) ----------------
    cols_c = ["SKU", "Descripción", "Lote(s)", "Vencimiento(s)", "Pallets", "Cajas", "Unid. sueltas", "Total Unidades",
              "Pedido UN", "Diferencia", "% Avance", "Peso neto kg", "Estatus"]
    _titulo(wc, "M", f"CONSOLIDADO POR SKU — {numero}", f"Para la guía de traslado {ORIGEN} → {DESTINO} | contra lo pedido en la OT")
    _cabecera_tabla(wc, 4, cols_c)
    c0 = 5
    for j, s in enumerate(skus):
        r = c0 + j
        if not s["en_pedido"]:
            est = "FUERA DE LA OT"
        elif s["unidades"] < s["pedido"]:
            est = f"FALTAN {s['pedido'] - s['unidades']:,}".replace(",", ".")
        elif s["unidades"] > s["pedido"]:
            est = f"SOBRAN {s['unidades'] - s['pedido']:,}".replace(",", ".")
        else:
            est = "COMPLETO"
        vencs = [v for v in s["vencs"]]
        _fila(wc, r, [s["sku"], str(s["descripcion"] or "")[:45], ", ".join(s["lotes"]) or "—", ", ".join(vencs) or "—",
                      s["pallets"], s["cajas"], s["sueltas"], s["unidades"], s["pedido"],
                      f"=H{r}-I{r}", f"=IF(I{r}>0,H{r}/I{r},\"-\")", s["peso"], est],
             {4: FMT_MILES, 5: FMT_MILES, 6: FMT_MILES, 7: FMT_MILES, 8: FMT_MILES, 9: '+#,##0;-#,##0;0', 10: FMT_PCT,
              11: "#,##0.0"})
        _ajustar_texto(wc, r, (3, 4), {3: 18, 4: 18})
    cfin = c0 + max(len(skus), 1) - 1
    ct = cfin + 1
    _fila(wc, ct, ["TOTAL", f'=COUNTA(A{c0}:A{cfin})&" SKU"', "", "", len(pallets), f"=SUM(F{c0}:F{cfin})",
                   f"=SUM(G{c0}:G{cfin})", f"=SUM(H{c0}:H{cfin})", f"=SUM(I{c0}:I{cfin})", f"=H{ct}-I{ct}",
                   f"=IF(I{ct}>0,H{ct}/I{ct},0)", f"=SUM(L{c0}:L{cfin})", ""],
         {4: FMT_MILES, 5: FMT_MILES, 6: FMT_MILES, 7: FMT_MILES, 8: FMT_MILES, 9: '+#,##0;-#,##0;0', 10: FMT_PCT,
          11: "#,##0.0"}, total=True)
    _anchos(wc, [15, 36, 18, 18, 9, 10, 11, 13, 12, 12, 10, 12, 18])
    wc.freeze_panes = "A5"
    wc.auto_filter.ref = f"A4:M{cfin}"

    # ---------------- Resumen ----------------
    tot_un = sum(s["unidades"] for s in skus)
    tot_ped = sum(s["pedido"] for s in skus)
    _titulo(ws, "H", f"RESUMEN DE TRASLADO — {numero}",
            f"LUDIPEK WMS | {ORIGEN} → {DESTINO} | Fecha de Emisión: {emitido:%d/%m/%Y %H:%M}")
    _kpis(ws, 4, [("TOTAL UNIDADES", f"='Consolidado por SKU'!H{ct}", FMT_MILES),
                  ("TOTAL CAJAS", f"='Consolidado por SKU'!F{ct}", FMT_MILES),
                  ("PALLETS (LPN)", len(pallets), FMT_MILES),
                  ("AVANCE SOBRE LA OT", f"='Consolidado por SKU'!K{ct}", FMT_PCT)])
    _kpis(ws, 6, [("UNID. SUELTAS", f"='Consolidado por SKU'!G{ct}", FMT_MILES),
                  ("SKU", len([s for s in skus if s["unidades"]]), FMT_MILES),
                  ("PEDIDO EN LA OT (UN)", tot_ped, FMT_MILES),
                  ("PESO NETO (KG)", f"='Consolidado por SKU'!L{ct}" if datos.get("con_peso") else "Sin peso en maestra",
                   "#,##0" if datos.get("con_peso") else "@")])
    _seccion(ws, 9, "H", "1. DATOS GENERALES DEL TRASLADO")
    abiertos = [p["lpn"] for p in pallets if p["estado"] == "ARMANDO"]
    fila = _datos_generales(ws, 10, [
        ("OT:", numero), ("Estado:", ot.get("estado") or "—"),
        ("Origen:", ORIGEN), ("Destino:", DESTINO),
        ("Unidades en pallets:", f"{tot_un:,}".replace(",", ".")), ("Pedido en la OT:", f"{tot_ped:,}".replace(",", ".")),
        ("Pallets:", f"{len(pallets)}" + (f" ({len(abiertos)} aún armándose: {', '.join(abiertos)})" if abiertos else " (todos cerrados)")),
        ("Emitido:", emitido.strftime("%d/%m/%Y %H:%M")),
    ])

    fila += 1
    _seccion(ws, fila, "H", "2. RESUMEN POR PALLET (LPN)")
    fila += 1
    _cabecera_tabla(ws, fila, ["Pallet", "LPN", "Estado", "SKU(s)", "Cajas", "Unidades", "Peso neto kg", "Cerrado"])
    fila += 1
    p0 = fila
    for p in pallets or [{"lpn": "—", "numero": "", "estado": "", "lineas": [], "cajas": 0, "unidades": 0, "peso": 0,
                          "cerrado": None}]:
        _fila(ws, fila, [p["numero"], p["lpn"], p["estado"], ", ".join(sorted({d["sku"] for d in p["lineas"]})), p["cajas"],
                         p["unidades"], p["peso"], p["cerrado"] or "—"],
              {4: FMT_MILES, 5: FMT_MILES, 6: "#,##0.0", 7: FMT_FECHA_HORA})
        _ajustar_texto(ws, fila, (4,), {4: 30})
        fila += 1
    _fila(ws, fila, ["TOTAL", f"{len(pallets)} pallets", "", "", f"=SUM(E{p0}:E{fila - 1})", f"=SUM(F{p0}:F{fila - 1})",
                     f"=SUM(G{p0}:G{fila - 1})", ""], {4: FMT_MILES, 5: FMT_MILES, 6: "#,##0.0"}, total=True)

    fila += 2
    _seccion(ws, fila, "H", "3. RESUMEN POR FECHA DE VENCIMIENTO")
    fila += 1
    _cabecera_tabla(ws, fila, ["Fecha Vencimiento", "SKUs", "Lotes Incluidos", "Pallets", "Líneas", "Cajas", "Unidades",
                               "% Unidades"])
    fila += 1
    v0 = fila
    por_v = {}
    for d in filas:
        v = _venc(d["venc"]) if d["venc"] else None
        x = por_v.setdefault(v, {"skus": set(), "lotes": set(), "lpns": set(), "lineas": 0, "cajas": 0, "un": 0})
        x["skus"].add(d["sku"])
        x["lotes"].add(d["lote"])
        x["lpns"].add(d["lpn"])
        x["lineas"] += 1
        x["cajas"] += d["cajas"]
        x["un"] += d["unidades"]
    vencs = sorted(por_v, key=lambda x: (not isinstance(x, date), str(x)))
    total_fila = v0 + max(len(vencs), 1)
    for v in vencs or [None]:
        x = por_v.get(v, {"skus": set(), "lotes": set(), "lpns": set(), "lineas": 0, "cajas": 0, "un": 0})
        _fila(ws, fila, [v if v else "S/F", ", ".join(sorted(x["skus"])), ", ".join(sorted(x["lotes"])), len(x["lpns"]),
                         x["lineas"], x["cajas"], x["un"], f"=IF($G${total_fila}>0,G{fila}/$G${total_fila},0)"],
              {0: FMT_FECHA, 3: FMT_MILES, 4: FMT_MILES, 5: FMT_MILES, 6: FMT_MILES, 7: FMT_PCT})
        _ajustar_texto(ws, fila, (2, 3), {2: 26, 3: 30})
        fila += 1
    _fila(ws, fila, ["TOTAL", "", "", "", f"=SUM(E{v0}:E{fila - 1})", f"=SUM(F{v0}:F{fila - 1})", f"=SUM(G{v0}:G{fila - 1})",
                     f"=SUM(H{v0}:H{fila - 1})"], {4: FMT_MILES, 5: FMT_MILES, 6: FMT_MILES, 7: FMT_PCT}, total=True)

    fila += 2
    _seccion(ws, fila, "H", "4. UNIDADES EN PALLETS POR SKU CONTRA LA OT")
    _grafico_sku(ws, f"A{fila + 1}", wc, 1, 8, c0, cfin, "En pallets vs pedido por SKU", col_val2=9,
                 nombres=("En pallets", "Pedido"))
    # Título, leyenda y nombre del eje en su propio espacio (si no, Excel los dibuja encima del gráfico)
    if ws._charts:
        g = ws._charts[-1]
        for t in (g.title, getattr(g.y_axis, "title", None), getattr(g.x_axis, "title", None)):
            if t is not None and hasattr(t, "overlay"):
                t.overlay = False
        if g.legend is not None:
            g.legend.position = "b"
            g.legend.overlay = False
        g.roundedCorners = False
        g.height += 1.5
    _anchos(ws, [16, 18, 26, 30, 10, 13, 14, 17])
    wb.save(ruta)
    return ruta


# ============================================================================ PDF por pallet
def generar_pdf_pallets_ot(datos: dict, lpns: list = None) -> bytes:
    """Una hoja carta por pallet para pegar en el pallet: OT, destino, LPN con código de barras, totales y
    el detalle de SKU, lote, vencimiento, cajas y unidades."""
    from reportlab.graphics.barcode import code128
    from reportlab.lib import colors
    from reportlab.lib.pagesizes import letter
    from reportlab.lib.styles import ParagraphStyle
    from reportlab.lib.units import mm
    from reportlab.platypus import PageBreak, Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle

    azul = colors.HexColor("#1F3A52")
    gris = colors.HexColor("#EAF1F6")
    p_txt = ParagraphStyle("t", fontName="Helvetica", fontSize=8.5, leading=10)
    p_lpn = ParagraphStyle("l", fontName="Helvetica-Bold", fontSize=30, leading=34)
    p_sub = ParagraphStyle("s", fontName="Helvetica", fontSize=10, leading=13, textColor=colors.HexColor("#334155"))
    p_pie = ParagraphStyle("p", fontName="Helvetica", fontSize=8, leading=10, textColor=colors.grey)

    pallets = [p for p in datos["pallets"] if not lpns or p["lpn"] in lpns]
    total_pallets = len(datos["pallets"])
    buf = io.BytesIO()
    doc = SimpleDocTemplate(buf, pagesize=letter, leftMargin=12 * mm, rightMargin=12 * mm, topMargin=10 * mm,
                            bottomMargin=10 * mm, title=f"Pallets {datos['numero']}")
    ancho = letter[0] - 24 * mm
    hist = []
    for k, p in enumerate(pallets):
        cab = Table([["LUDIPEK WMS · CONTENIDO DE PALLET", f"Pallet {p['numero']} de {total_pallets}"]],
                    colWidths=[ancho * 0.7, ancho * 0.3])
        cab.setStyle(TableStyle([
            ("BACKGROUND", (0, 0), (-1, -1), azul), ("TEXTCOLOR", (0, 0), (-1, -1), colors.white),
            ("FONTNAME", (0, 0), (-1, -1), "Helvetica-Bold"), ("FONTSIZE", (0, 0), (0, 0), 14), ("FONTSIZE", (1, 0), (1, 0), 12),
            ("ALIGN", (1, 0), (1, 0), "RIGHT"), ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
            ("TOPPADDING", (0, 0), (-1, -1), 8), ("BOTTOMPADDING", (0, 0), (-1, -1), 8),
        ]))
        barra = code128.Code128(p["lpn"], barHeight=18 * mm, barWidth=0.42 * mm, humanReadable=False)
        estado = "EN ARMADO (aún abierto)" if p["estado"] == "ARMANDO" else (p["estado"] or "")
        ident = Table([[[Paragraph(p["lpn"], p_lpn),
                         Paragraph(f"<b>{datos['numero']}</b> · {ORIGEN} → <b>{DESTINO.upper()}</b>", p_sub),
                         Paragraph(f"Estado: {estado}" + (f" · cerrado {p['cerrado']:%d-%m-%Y %H:%M}" if p["cerrado"] else ""),
                                   p_sub)],
                        barra]], colWidths=[ancho * 0.55, ancho * 0.45])
        ident.setStyle(TableStyle([("VALIGN", (0, 0), (-1, -1), "MIDDLE"), ("ALIGN", (1, 0), (1, 0), "RIGHT"),
                                   ("BOX", (0, 0), (-1, -1), 1.2, azul), ("TOPPADDING", (0, 0), (-1, -1), 8),
                                   ("BOTTOMPADDING", (0, 0), (-1, -1), 8)]))
        kpis = Table([["SKU", "Cajas", "Unid. sueltas", "Unidades", "Peso neto kg"],
                      [str(p["skus"]), f"{p['cajas']:,}".replace(",", "."), f"{p['sueltas']:,}".replace(",", "."),
                       f"{p['unidades']:,}".replace(",", "."),
                       (f"{p['peso']:,.1f}".replace(",", "X").replace(".", ",").replace("X", ".") if datos.get("con_peso") else "—")]],
                     colWidths=[ancho / 5] * 5)
        kpis.setStyle(TableStyle([
            ("BACKGROUND", (0, 0), (-1, -1), gris), ("FONTSIZE", (0, 0), (-1, 0), 8), ("TEXTCOLOR", (0, 0), (-1, 0), colors.grey),
            ("FONTNAME", (0, 1), (-1, 1), "Helvetica-Bold"), ("FONTSIZE", (0, 1), (-1, 1), 16), ("TEXTCOLOR", (0, 1), (-1, 1), azul),
            ("ALIGN", (0, 0), (-1, -1), "CENTER"), ("LINEAFTER", (0, 0), (-2, -1), 2, colors.white),
            ("TOPPADDING", (0, 0), (-1, -1), 5), ("BOTTOMPADDING", (0, 1), (-1, 1), 7),
        ]))
        filas = [["SKU", "Descripción", "Lote", "Vencimiento", "Cajas", "Sueltas", "Unidades"]]
        for d in p["lineas"]:
            filas.append([d["sku"], Paragraph(str(d["descripcion"] or "")[:70], p_txt), d["lote"], d["venc"] or "S/F",
                          f"{d['cajas']:,}".replace(",", ".") + (f" × {d['mult']}" if d["mult"] > 1 and d["cajas"] else ""),
                          f"{d['sueltas']:,}".replace(",", ".") if d["sueltas"] else "—",
                          f"{d['unidades']:,}".replace(",", ".")])
        filas.append(["TOTAL", "", "", "", f"{p['cajas']:,}".replace(",", "."), f"{p['sueltas']:,}".replace(",", "."),
                      f"{p['unidades']:,}".replace(",", ".")])
        tabla = Table(filas, repeatRows=1, colWidths=[24 * mm, 70 * mm, 22 * mm, 22 * mm, 22 * mm, 15 * mm, ancho - 175 * mm])
        tabla.setStyle(TableStyle([
            ("BACKGROUND", (0, 0), (-1, 0), azul), ("TEXTCOLOR", (0, 0), (-1, 0), colors.white),
            ("FONTNAME", (0, 0), (-1, 0), "Helvetica-Bold"), ("FONTSIZE", (0, 0), (-1, -1), 9),
            ("FONTNAME", (0, 1), (0, -1), "Helvetica-Bold"),
            ("GRID", (0, 0), (-1, -1), 0.3, colors.HexColor("#C9D6E2")), ("VALIGN", (0, 0), (-1, -1), "MIDDLE"),
            ("ALIGN", (4, 0), (-1, -1), "RIGHT"),
            ("BACKGROUND", (0, -1), (-1, -1), gris), ("FONTNAME", (0, -1), (-1, -1), "Helvetica-Bold"),
            ("ROWBACKGROUNDS", (0, 1), (-1, -2), [colors.white, colors.HexColor("#F8FAFC")]),
        ]))
        firmas = Table([["", "", ""], ["Armado por (Santiago)", "Transportista", "Recibido por (Concepción)"]],
                       colWidths=[ancho / 3] * 3, rowHeights=[16 * mm, 6 * mm])
        firmas.setStyle(TableStyle([("LINEABOVE", (0, 1), (-1, 1), 0.6, colors.grey), ("FONTSIZE", (0, 1), (-1, 1), 8),
                                    ("TEXTCOLOR", (0, 1), (-1, 1), colors.grey), ("ALIGN", (0, 0), (-1, -1), "CENTER"),
                                    ("LEFTPADDING", (0, 0), (-1, -1), 10), ("RIGHTPADDING", (0, 0), (-1, -1), 10)]))
        hist += [cab, Spacer(1, 4 * mm), ident, Spacer(1, 4 * mm), kpis, Spacer(1, 5 * mm), tabla, Spacer(1, 8 * mm), firmas,
                 Spacer(1, 3 * mm),
                 Paragraph(f"Armado por: {p['operadores'] or '—'} · Emitido {datetime.now():%d-%m-%Y %H:%M} · "
                           "Escanee el código de barras del LPN al recibir en Concepción.", p_pie)]
        if k < len(pallets) - 1:
            hist.append(PageBreak())
    if not hist:
        hist = [Paragraph("Esta OT todavía no tiene pallets con cajas.", p_sub)]
    doc.build(hist)
    return buf.getvalue()
