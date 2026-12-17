"""Reporte logístico de uno o varios SKU para planificación (script 120: wms_reporte_logistico).

Excel con tres hojas:
  · Ficha logística: una fila por SKU con unidad, display, caja master y pallet (EAN/DUN, medidas, volumen,
    peso bruto y neto, unidades por caja, cajas y unidades por pallet, peso y volumen del pallet), stock WMS
    y qué datos faltan.
  · Detalle por empaque: una fila por presentación activa de la maestra.
  · Notas: de dónde sale cada dato.
Las cajas por pallet salen de la ficha (maestra_sku.cajas_por_pallet) o, si no está, de los pallets
realmente recibidos (cantidad de cajas más frecuente en LPN de un solo SKU).
"""
import os
import re
from datetime import datetime

from openpyxl import Workbook
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.utils import get_column_letter

from dependencias import supabase

FUENTE = "Arial"
AZUL = "1F3864"
GRIS = "F2F2F2"


def separar_skus(texto: str) -> list:
    vistos, salida = set(), []
    for p in re.split(r"[\s,;]+", (texto or "").upper()):
        p = re.sub(r"[^A-Z0-9_\-\.\/]", "", p)
        if p and p not in vistos:
            vistos.add(p)
            salida.append(p)
    return salida


def _num(v):
    try:
        f = float(v)
        return None if f != f else f
    except (TypeError, ValueError):
        return None


def _elegir(empaques):
    """(unidad, display, caja master) de la lista de empaques activos."""
    unidad = None
    for e in empaques:
        if int(_num(e.get("multiplo")) or 0) == 1 and (unidad is None or str(e.get("unidad_medida")) == "UNIDAD"):
            unidad = e
    mayores = [e for e in empaques if int(_num(e.get("multiplo")) or 0) > 1]
    cajas = [e for e in mayores if str(e.get("unidad_medida") or "").upper() in ("CAJA_MASTER", "CAJA")]
    caja = max(cajas or mayores, key=lambda e: _num(e.get("multiplo")) or 0) if (cajas or mayores) else None
    displays = [e for e in mayores if e is not caja]
    display = min(displays, key=lambda e: _num(e.get("multiplo")) or 0) if displays else None
    return unidad, display, caja


def leer(skus: list, bodega: str = None) -> list:
    res = supabase.rpc("wms_reporte_logistico", {"p_skus": skus, "p_bodega": bodega}).execute().data
    return list(res or [])


def generar_excel(skus: list, bodega: str = None, carpeta: str = "reportes_recepcion") -> tuple:
    """Devuelve (ruta, cantidad_skus, skus_no_encontrados)."""
    datos = leer(skus, bodega)
    orden = {s: i for i, s in enumerate(skus)}
    datos.sort(key=lambda d: orden.get(str(d.get("sku") or "").upper(), len(orden)))
    wb = Workbook()
    ws = wb.active
    ws.title = "Ficha logística"

    f_norm = Font(name=FUENTE, size=10)
    f_bold = Font(name=FUENTE, size=10, bold=True)
    f_head = Font(name=FUENTE, size=10, bold=True, color="FFFFFF")
    f_grupo = Font(name=FUENTE, size=10, bold=True, color=AZUL)
    fill_head = PatternFill("solid", fgColor=AZUL)
    fill_grupo = PatternFill("solid", fgColor="D9E1F2")
    fill_falta = PatternFill("solid", fgColor="FCE4D6")
    borde = Border(bottom=Side(style="thin", color="BFBFBF"))
    centro = Alignment(horizontal="center", vertical="center", wrap_text=True)

    ws["A1"] = "Ficha logística de productos"
    ws["A1"].font = Font(name=FUENTE, size=14, bold=True)
    ws["A2"] = (f"Ludipek WMS · {bodega or 'todas las bodegas'} · generado el {datetime.now():%d-%m-%Y %H:%M} · "
                f"{len(datos)} SKU")
    ws["A2"].font = Font(name=FUENTE, size=9, italic=True, color="595959")

    grupos = [
        ("Producto", ["SKU", "Descripción", "Marca", "Requiere vencimiento", "Ubicación picking", "Stock WMS (UN)"]),
        ("Unidad", ["EAN unidad", "Alto (cm)", "Ancho (cm)", "Largo (cm)", "Volumen (cm³)", "Peso bruto (g)", "Peso neto (g)"]),
        ("Display / pack", ["Código display", "Unidades", "Alto (cm)", "Ancho (cm)", "Largo (cm)", "Peso bruto (g)"]),
        ("Caja master", ["DUN caja", "Unidades por caja", "Alto (cm)", "Ancho (cm)", "Largo (cm)", "Volumen (cm³)",
                         "Peso bruto (kg)", "Peso neto (kg)"]),
        ("Pallet", ["Cajas por pallet", "Origen cajas/pallet", "Unidades por pallet", "Peso carga pallet (kg)",
                    "Volumen carga pallet (m³)", "Pallets recibidos (muestra)"]),
        ("Control", ["Datos que faltan"]),
    ]
    col = 1
    fila_g, fila_h = 4, 5
    columnas = {}
    for nombre, cols in grupos:
        ws.cell(fila_g, col, nombre).font = f_grupo
        ws.cell(fila_g, col).fill = fill_grupo
        ws.cell(fila_g, col).alignment = centro
        if len(cols) > 1:
            ws.merge_cells(start_row=fila_g, start_column=col, end_row=fila_g, end_column=col + len(cols) - 1)
        for c in cols:
            ws.cell(fila_h, col, c).font = f_head
            ws.cell(fila_h, col).fill = fill_head
            ws.cell(fila_h, col).alignment = centro
            columnas[(nombre, c)] = col
            col += 1
    ultima_col = col - 1
    ws.row_dimensions[fila_h].height = 30

    def L(grupo, c):
        return get_column_letter(columnas[(grupo, c)])

    no_encontrados = []
    detalle = []
    r = fila_h
    for d in datos:
        sku = d.get("sku")
        emp = d.get("empaques") or []
        if not d.get("existe") or not emp:
            no_encontrados.append(sku)
        r += 1
        unidad, display, caja = _elegir(emp)
        base = unidad or caja or (emp[0] if emp else {})
        pal = d.get("pallet") or {}
        stock = (d.get("stock") or {}).get("stock")
        faltan = []

        def put(grupo, c, v, fmt=None):
            cell = ws.cell(r, columnas[(grupo, c)], v)
            cell.font = f_norm
            cell.border = borde
            if fmt:
                cell.number_format = fmt
            return cell

        put("Producto", "SKU", sku).font = f_bold
        put("Producto", "Descripción", base.get("descripcion") or ("NO ESTÁ EN LA MAESTRA" if not emp else ""))
        put("Producto", "Marca", base.get("marca"))
        rv = base.get("requiere_vencimiento")
        put("Producto", "Requiere vencimiento", "" if rv is None else ("Sí" if rv else "No"))
        put("Producto", "Ubicación picking", d.get("picking") or ("" if (base.get("ubicacion_picking_fija") or "-") == "-"
                                                                  else base.get("ubicacion_picking_fija")))
        put("Producto", "Stock WMS (UN)", _num(stock) or 0, "#,##0")

        if unidad:
            put("Unidad", "EAN unidad", str(unidad.get("codigo_barras") or ""))
            for c, k in (("Alto (cm)", "alto_cm"), ("Ancho (cm)", "ancho_cm"), ("Largo (cm)", "largo_cm")):
                put("Unidad", c, _num(unidad.get(k)), "0.0")
            put("Unidad", "Volumen (cm³)", _num(unidad.get("volumen_cm3")), "#,##0.0")
            put("Unidad", "Peso bruto (g)", _num(unidad.get("peso_bruto_gr")), "#,##0")
            put("Unidad", "Peso neto (g)", _num(unidad.get("peso_neto_gr")), "#,##0")
            if not re.fullmatch(r"\d{8,14}", str(unidad.get("codigo_barras") or "")):
                faltan.append("EAN unidad")
            if not _num(unidad.get("peso_bruto_gr")):
                faltan.append("peso unidad")
            if not _num(unidad.get("volumen_cm3")):
                faltan.append("medidas unidad")
        else:
            faltan.append("fila de unidad")
        if display:
            put("Display / pack", "Código display", str(display.get("codigo_barras") or ""))
            put("Display / pack", "Unidades", _num(display.get("multiplo")), "#,##0")
            for c, k in (("Alto (cm)", "alto_cm"), ("Ancho (cm)", "ancho_cm"), ("Largo (cm)", "largo_cm")):
                put("Display / pack", c, _num(display.get(k)), "0.0")
            put("Display / pack", "Peso bruto (g)", _num(display.get("peso_bruto_gr")), "#,##0")
        if caja:
            put("Caja master", "DUN caja", str(caja.get("codigo_barras") or ""))
            put("Caja master", "Unidades por caja", _num(caja.get("multiplo")), "#,##0")
            for c, k in (("Alto (cm)", "alto_cm"), ("Ancho (cm)", "ancho_cm"), ("Largo (cm)", "largo_cm")):
                put("Caja master", c, _num(caja.get(k)), "0.0")
            put("Caja master", "Volumen (cm³)", _num(caja.get("volumen_cm3")), "#,##0")
            pb = _num(caja.get("peso_bruto_gr"))
            pn = _num(caja.get("peso_neto_gr"))
            put("Caja master", "Peso bruto (kg)", round(pb / 1000, 3) if pb else None, "#,##0.00")
            put("Caja master", "Peso neto (kg)", round(pn / 1000, 3) if pn else None, "#,##0.00")
            if not pb:
                faltan.append("peso caja")
            if not _num(caja.get("volumen_cm3")):
                faltan.append("medidas caja")
        else:
            faltan.append("caja master")

        # Pallet: ficha > pallets recibidos (si se recibieron con la misma caja)
        cpp_ficha = next((_num(e.get("cajas_por_pallet")) for e in emp if _num(e.get("cajas_por_pallet"))), None)
        cpp_rec = _num(pal.get("cajas_frecuente"))
        mult_rec = _num(pal.get("mult_frecuente"))
        mult_caja = _num(caja.get("multiplo")) if caja else None
        if cpp_ficha:
            cpp, origen = cpp_ficha, "Ficha de la maestra"
        elif cpp_rec and (not mult_caja or not mult_rec or mult_rec == mult_caja):
            cpp, origen = cpp_rec, f"Recibido (más frecuente en {int(_num(pal.get('pallets_recibidos')) or 0)} pallets)"
        else:
            cpp, origen = None, ""
            faltan.append("cajas por pallet")
        put("Pallet", "Cajas por pallet", cpp, "#,##0")
        put("Pallet", "Origen cajas/pallet", origen)
        c_cpp = f"{L('Pallet', 'Cajas por pallet')}{r}"
        c_mult = f"{L('Caja master', 'Unidades por caja')}{r}"
        c_peso = f"{L('Caja master', 'Peso bruto (kg)')}{r}"
        c_vol = f"{L('Caja master', 'Volumen (cm³)')}{r}"
        put("Pallet", "Unidades por pallet", f'=IF(AND(ISNUMBER({c_cpp}),ISNUMBER({c_mult})),{c_cpp}*{c_mult},"")', "#,##0")
        put("Pallet", "Peso carga pallet (kg)", f'=IF(AND(ISNUMBER({c_cpp}),ISNUMBER({c_peso})),{c_cpp}*{c_peso},"")', "#,##0.0")
        put("Pallet", "Volumen carga pallet (m³)", f'=IF(AND(ISNUMBER({c_cpp}),ISNUMBER({c_vol})),{c_cpp}*{c_vol}/1000000,"")', "0.00")
        put("Pallet", "Pallets recibidos (muestra)", _num(pal.get("pallets_recibidos")) or 0, "#,##0")
        celda_f = put("Control", "Datos que faltan", ", ".join(faltan) if faltan else "Completo")
        if faltan:
            celda_f.fill = fill_falta

        for e in emp:
            detalle.append([sku, e.get("descripcion"), e.get("marca"), e.get("unidad_medida"), _num(e.get("multiplo")),
                            str(e.get("codigo_barras") or ""), _num(e.get("alto_cm")), _num(e.get("ancho_cm")),
                            _num(e.get("largo_cm")), _num(e.get("volumen_cm3")), _num(e.get("peso_bruto_gr")),
                            _num(e.get("peso_neto_gr")), _num(e.get("cajas_por_pallet")),
                            "Sí" if e.get("requiere_vencimiento") else "No"])

    anchos = {"SKU": 14, "Descripción": 40, "Marca": 14, "Datos que faltan": 34, "Origen cajas/pallet": 30,
              "EAN unidad": 16, "Código display": 16, "DUN caja": 17}
    for (g, c), i in columnas.items():
        ws.column_dimensions[get_column_letter(i)].width = anchos.get(c, 11)
    ws.freeze_panes = ws.cell(fila_h + 1, 2)
    ws.page_setup.orientation = "landscape"
    ws.page_setup.fitToWidth = 1
    ws.page_setup.fitToHeight = 0
    ws.sheet_properties.pageSetUpPr.fitToPage = True
    if r > fila_h:
        ws.auto_filter.ref = f"A{fila_h}:{get_column_letter(ultima_col)}{r}"

    # Detalle por empaque
    w2 = wb.create_sheet("Detalle por empaque")
    cab = ["SKU", "Descripción", "Marca", "Empaque", "Unidades", "Código de barras", "Alto (cm)", "Ancho (cm)",
           "Largo (cm)", "Volumen (cm³)", "Peso bruto (g)", "Peso neto (g)", "Cajas por pallet (ficha)",
           "Requiere vencimiento"]
    for i, c in enumerate(cab, 1):
        w2.cell(1, i, c).font = f_head
        w2.cell(1, i).fill = fill_head
        w2.cell(1, i).alignment = centro
    for j, fila in enumerate(detalle, 2):
        for i, v in enumerate(fila, 1):
            cell = w2.cell(j, i, v)
            cell.font = f_norm
            if i in (7, 8, 9):
                cell.number_format = "0.0"
            elif i in (5, 10, 11, 12, 13):
                cell.number_format = "#,##0"
    for i, a in enumerate([14, 40, 14, 13, 10, 17, 10, 10, 10, 13, 13, 13, 14, 12], 1):
        w2.column_dimensions[get_column_letter(i)].width = a
    w2.freeze_panes = "B2"
    if detalle:
        w2.auto_filter.ref = f"A1:N{len(detalle) + 1}"

    # Notas
    w3 = wb.create_sheet("Notas")
    notas = [
        ("De dónde sale cada dato", ""),
        ("Medidas, pesos y códigos", "Maestra de productos del WMS (solo empaques activos)."),
        ("Peso bruto", "Con empaque. Es el que se usa para despacho y transporte."),
        ("Peso neto", "Contenido sin empaque (de NetSuite, cuando está cargado)."),
        ("Cajas por pallet", "Ficha de la maestra; si no está, la cantidad de cajas más frecuente en los pallets "
                             "recibidos de ese SKU solo (no se usan pallets mixtos)."),
        ("Unidades, peso y volumen del pallet", "Cajas por pallet × dato de la caja master. Es la carga, sin la tarima."),
        ("Stock WMS", "Unidades en el inventario por ubicación al momento del reporte."),
        ("Datos que faltan", "Lo que hay que completar en la maestra (pesar, medir o escanear)."),
    ]
    for i, (a, b) in enumerate(notas, 1):
        w3.cell(i, 1, a).font = f_bold if i == 1 or b else f_norm
        w3.cell(i, 2, b).font = f_norm
    w3.column_dimensions["A"].width = 34
    w3.column_dimensions["B"].width = 100

    os.makedirs(carpeta, exist_ok=True)
    nombre = f"Ficha_logistica_{datetime.now():%Y%m%d_%H%M}.xlsx"
    ruta = os.path.join(carpeta, nombre)
    wb.save(ruta)
    return ruta, len(datos), no_encontrados
