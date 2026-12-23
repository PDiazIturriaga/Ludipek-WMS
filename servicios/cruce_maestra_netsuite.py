"""Cruce de la maestra del WMS (maestra_sku) con el catálogo de artículos de NetSuite.

Lee en línea todos los artículos de NetSuite (código, nombre, código de barras, activo, controla lote, tipo) y su
stock por país (Chile / Perú), los compara con la maestra del WMS y arma un Excel:
  · Resumen
  · Faltan en el WMS      artículos activos de NetSuite que no están en la maestra (primero los con stock)
  · No están en NetSuite  SKU activos del WMS que NetSuite no tiene (código mal escrito, SKU antiguo o propio)
  · Inactivos en NetSuite activos en el WMS (y si tienen stock en NetSuite)
  · Código de barras      UPC de NetSuite vs código de la UNIDAD en el WMS (distinto, falta en uno u otro)
  · Control de lote       NetSuite controla lote y el WMS no pide vencimiento, o al revés
  · Nombre distinto       mismo SKU con otro nombre (para revisar; el WMS puede usar un nombre propio)
Solo lee: no cambia nada ni en NetSuite ni en el WMS.
"""
import os
import re
import unicodedata
from datetime import datetime

import pandas as pd

PALABRAS_PERU = ("CENTRICA", "TRUJILLO", "PERU", "LIMA", "CALLAO")
# Material POP / trade marketing: por ahora el WMS no lo controla (hoja aparte, no cuenta como faltante)
_POP = re.compile(r"FOLLETO|FLYER|BOLSA|GANCHERA|CARTEL|STOPPER|MUESTRA|POST IT|CINTA|CAJA |MANTA|EXHIBIDOR|PROTECTOR|"
                  r"FLEJERA|VIBRIN|BANDERITA|CUBOS|DIPTICO|TRIPTICO|SOBREMESON|COUNTER|RULETA|POSTER|AFICHE|PENDON|"
                  r"LETRERO|STICKER|ADHESIVO|LLAVERO|TAZON|POLERA|GORRO|DELANTAL|CATALOGO|TARJETA|TOTEM|HABLADOR|PRECIO")
_NO_STOCK = {"MELICE"}


def es_material_pop(nombre, clase) -> bool:
    return _txt(clase).upper() == "TRADE MARKETING" or bool(_POP.search(_sin_acentos(_txt(nombre).upper())))


def _txt(v) -> str:
    if v is None:
        return ""
    try:
        if v != v:
            return ""
    except Exception:
        pass
    t = str(v).strip()
    return "" if t.lower() in ("nan", "none", "null") else t


def _sin_acentos(t: str) -> str:
    return "".join(c for c in unicodedata.normalize("NFD", t) if unicodedata.category(c) != "Mn")


def _norm_nombre(t) -> str:
    t = _sin_acentos(_txt(t).upper())
    t = re.sub(r"[^A-Z0-9]+", " ", t)
    return " ".join(t.split())


def _norm_cod(c) -> str:
    c = _txt(c).upper().replace(" ", "")
    if c.endswith(".0") and c[:-2].isdigit():
        c = c[:-2]
    return c.lstrip("0") if c.isdigit() else c


def _gtin_valido(c: str) -> bool:
    c = _txt(c)
    if not c.isdigit() or len(c) not in (8, 12, 13, 14):
        return False
    cuerpo, dv = c[:-1], int(c[-1])
    s = sum(int(d) * (3 if i % 2 == 0 else 1) for i, d in enumerate(reversed(cuerpo)))
    return (10 - s % 10) % 10 == dv


def _sku_base(s) -> str:
    s = _txt(s).upper()
    return s[:-3].strip() if s.endswith("-FA") else s


def _id(v) -> str:
    """Id interno de NetSuite como texto entero: 123, "123" y 123.0 son el mismo artículo."""
    t = _txt(v)
    try:
        return str(int(float(t)))
    except (TypeError, ValueError):
        return t


def _si(v) -> bool:
    return _txt(v).upper() in ("T", "TRUE", "1", "Y", "S", "SI", "SÍ")


# ---------------------------------------------------------------------------------------------------------------
# NetSuite
# ---------------------------------------------------------------------------------------------------------------
def _paginar(consultar, plantilla: str, clave: str, lote: int = 1000, maximo: int = 200000) -> list:
    """Lee por rangos de id (evita el tope de 5.000 filas y los repetidos de la paginación por offset)."""
    filas, ultimo = [], 0
    while len(filas) < maximo:
        df = consultar(plantilla.format(ultimo=ultimo), max_registros=lote)
        if df is None:
            raise RuntimeError("NetSuite no respondió")
        if df.empty:
            break
        df.columns = [str(c).lower() for c in df.columns]
        recs = df.to_dict("records")
        filas += recs
        nuevo = max(int(float(r.get(clave) or 0)) for r in recs)
        if len(recs) < lote or nuevo <= ultimo:
            break
        ultimo = nuevo
    return filas


def leer_articulos_ns(consultar) -> list:
    columnas = [
        "i.id AS ns_id, i.itemid AS sku, i.displayname AS nombre, i.upccode AS upc, i.isinactive AS inactivo, "
        "i.islotitem AS lote, i.itemtype AS tipo, BUILTIN.DF(i.class) AS clase",
        "i.id AS ns_id, i.itemid AS sku, i.displayname AS nombre, i.upccode AS upc, i.isinactive AS inactivo, "
        "i.itemtype AS tipo",
        "i.id AS ns_id, i.itemid AS sku, i.displayname AS nombre, i.upccode AS upc, i.isinactive AS inactivo",
    ]
    error = None
    for cols in columnas:
        try:
            return _paginar(consultar, f"SELECT {cols} FROM item i WHERE i.id > {{ultimo}} ORDER BY i.id", "ns_id")
        except Exception as ex:
            error = ex
    raise RuntimeError(f"No se pudo leer el catálogo de NetSuite: {error}")


def leer_stock_ns(consultar) -> dict:
    """{ns_id: {"CL": un, "PE": un}} sumando todas las ubicaciones de cada país.
    Las ubicaciones se sacan del propio stock (como el inventario por sede), no de la tabla location."""
    locs = consultar("SELECT ib.location AS loc_id, BUILTIN.DF(ib.location) AS nombre FROM inventorybalance ib "
                     "WHERE NVL(ib.quantityonhand, 0) <> 0 GROUP BY ib.location, BUILTIN.DF(ib.location)", max_registros=1000)
    if locs is None:
        raise RuntimeError("NetSuite no entregó las ubicaciones con stock")
    locs.columns = [str(c).lower() for c in locs.columns]
    ids_pe, ids_cl = [], []
    for _, l in locs.iterrows():
        nombre = _sin_acentos(_txt(l.get("nombre")).upper())
        lid = _id(l.get("loc_id"))
        if lid.isdigit():
            (ids_pe if any(p in nombre for p in PALABRAS_PERU) else ids_cl).append(lid)
    stock = {}
    for pais, ids in (("CL", ids_cl), ("PE", ids_pe)):
        if not ids:
            continue
        filas = _paginar(consultar,
                         "SELECT ib.item AS item, SUM(NVL(ib.quantityonhand, 0)) AS un FROM inventorybalance ib "
                         f"WHERE ib.location IN ({', '.join(ids)}) AND ib.item > {{ultimo}} "
                         "GROUP BY ib.item ORDER BY ib.item", "item")
        for f in filas:
            k = _id(f.get("item"))
            stock.setdefault(k, {"CL": 0.0, "PE": 0.0})[pais] += float(f.get("un") or 0)
    stock["_diag"] = {"ubic_cl": len(ids_cl), "ubic_pe": len(ids_pe), "articulos": len(stock)}
    return stock


# ---------------------------------------------------------------------------------------------------------------
# Cruce
# ---------------------------------------------------------------------------------------------------------------
def cruzar(articulos: list, stock: dict, maestra: list) -> dict:
    ns = {}
    for a in articulos:
        sku = _txt(a.get("sku")).upper()
        if sku:
            st = stock.get(_id(a.get("ns_id")), {"CL": 0.0, "PE": 0.0})
            ns[sku] = {**a, "stock_cl": st["CL"], "stock_pe": st["PE"]}

    wms = {}
    for m in maestra:
        sku = _sku_base(m.get("sku"))
        if sku:
            wms.setdefault(sku, []).append(m)

    def act(filas):
        return [f for f in filas if f.get("activo") is not False]

    faltan, no_ns, inactivos, codigos, lotes, nombres, pop = [], [], [], [], [], [], []
    tipos_inv = {"INVTPART", "ASSEMBLY", "INVENTORYITEM", ""}

    for sku, a in ns.items():
        tipo = _txt(a.get("tipo")).upper()
        filas = wms.get(sku)
        # Fecha corta (scripts 139): "USA603 FC" en NetSuite = lotes FC del SKU base USA603 en el WMS (no falta)
        m_fc = re.match(r"^([A-Z]+\d+[A-Z]?)[\s-]*FC$", sku)
        if not filas and m_fc and m_fc.group(1) in wms:
            continue
        if not filas:
            if sku in _NO_STOCK or sku.startswith("("):
                continue
            if not _si(a.get("inactivo")) and tipo in tipos_inv and es_material_pop(a.get("nombre"), a.get("clase")):
                pop.append({"SKU": sku, "Nombre NetSuite": _txt(a.get("nombre")), "Clase": _txt(a.get("clase")),
                            "Stock Chile": a["stock_cl"], "Stock Perú": a["stock_pe"]})
            elif not _si(a.get("inactivo")) and tipo in tipos_inv:
                faltan.append({"SKU": sku, "Nombre NetSuite": _txt(a.get("nombre")), "Código de barras NetSuite": _txt(a.get("upc")),
                               "Controla lote": "Sí" if _si(a.get("lote")) else ("No" if _txt(a.get("lote")) else ""),
                               "Clase": _txt(a.get("clase")), "Stock Chile": a["stock_cl"], "Stock Perú": a["stock_pe"],
                               "Con stock": "Sí" if (a["stock_cl"] or a["stock_pe"]) else "No"})
            continue
        activas = act(filas)
        if _si(a.get("inactivo")) and activas:
            inactivos.append({"SKU": sku, "Nombre WMS": _txt(activas[0].get("descripcion")),
                              "Stock Chile": a["stock_cl"], "Stock Perú": a["stock_pe"],
                              "Qué hacer": "Inactivar en el WMS" if not (a["stock_cl"] or a["stock_pe"])
                              else "Tiene stock en NetSuite: revisar antes de inactivar"})
        if not activas or _si(a.get("inactivo")):
            continue
        unidad = next((f for f in activas if _txt(f.get("unidad_medida")).upper() == "UNIDAD"), activas[0])
        nombre_wms = _txt(unidad.get("descripcion"))
        # código de barras de la unidad
        upc = _norm_cod(a.get("upc"))
        cod_wms = _norm_cod(unidad.get("codigo_barras"))
        crudo = _txt(unidad.get("codigo_barras")).replace(" ", "")
        cod_wms_real = crudo.isdigit() and len(crudo) >= 8 and (_gtin_valido(crudo) or _gtin_valido(crudo.zfill(13)))
        todos_wms = {_norm_cod(f.get("codigo_barras")) for f in activas}
        if upc and upc.isdigit():
            if not cod_wms_real:
                caso, que = "El WMS no tiene código real en la unidad", "Cargar el código de NetSuite en el WMS (verificar en el producto)"
            elif upc != cod_wms:
                if upc in todos_wms:
                    caso, que = "NetSuite tiene el código de otro empaque (display/caja)", "Revisar el UPC en NetSuite"
                else:
                    caso, que = "Códigos distintos", "Verificar en el producto cuál es el correcto"
            else:
                caso = None
        elif cod_wms_real:
            caso, que = "NetSuite no tiene código de barras", "Cargar el código del WMS en NetSuite"
        else:
            caso = None
        if caso:
            codigos.append({"SKU": sku, "Nombre": nombre_wms or _txt(a.get("nombre")), "Caso": caso,
                            "Código NetSuite": _txt(a.get("upc")), "Código unidad WMS": _txt(unidad.get("codigo_barras")),
                            "Otros códigos WMS": ", ".join(sorted(_txt(f.get("codigo_barras")) for f in activas if f is not unidad)),
                            "Stock Chile": a["stock_cl"], "Stock Perú": a["stock_pe"], "Qué hacer": que})
        # control de lote / vencimiento
        if _txt(a.get("lote")):
            lote_ns = _si(a.get("lote"))
            venc_wms = any(f.get("requiere_vencimiento") is True for f in activas)
            if lote_ns != venc_wms:
                lotes.append({"SKU": sku, "Nombre": nombre_wms, "NetSuite controla lote": "Sí" if lote_ns else "No",
                              "WMS pide vencimiento": "Sí" if venc_wms else "No",
                              "Stock Chile": a["stock_cl"], "Stock Perú": a["stock_pe"],
                              "Qué hacer": "Marcar 'controla vencimiento' en el WMS" if lote_ns
                              else "Revisar: NetSuite no controla lote (no podrá recibir el lote)"})
        # nombre
        if nombre_wms and _txt(a.get("nombre")) and _norm_nombre(nombre_wms) != _norm_nombre(a.get("nombre")):
            nombres.append({"SKU": sku, "Nombre NetSuite": _txt(a.get("nombre")), "Nombre WMS": nombre_wms,
                            "Stock Chile": a["stock_cl"], "Stock Perú": a["stock_pe"]})

    for sku, filas in wms.items():
        activas = act(filas)
        if activas and sku not in ns:
            no_ns.append({"SKU": sku, "Nombre WMS": _txt(activas[0].get("descripcion")), "Marca": _txt(activas[0].get("marca")),
                          "Empaques": ", ".join(sorted({f"{_txt(f.get('unidad_medida'))} x{f.get('multiplo') or 1}" for f in activas})),
                          "Qué hacer": "Corregir el SKU al de NetSuite, o inactivarlo si ya no se usa"})

    orden = lambda l: sorted(l, key=lambda r: -(float(r.get("Stock Chile") or 0) + float(r.get("Stock Perú") or 0)))
    return {
        "Faltan en el WMS": orden(faltan),
        "No están en NetSuite": sorted(no_ns, key=lambda r: r["SKU"]),
        "Inactivos en NetSuite": orden(inactivos),
        "Código de barras": orden(codigos),
        "Control de lote": orden(lotes),
        "Nombre distinto": orden(nombres),
        "Material POP": orden(pop),
        "_totales": {"articulos_ns": len(ns), "skus_wms": sum(1 for f in wms.values() if act(f)),
                     "stock": stock.get("_diag", {})},
    }


def excel_cruce(res: dict, carpeta: str = "reportes_recepcion") -> str:
    from openpyxl import Workbook
    from openpyxl.styles import Font, PatternFill, Alignment, Border, Side
    from openpyxl.utils import get_column_letter
    F = "Arial"
    os.makedirs(carpeta, exist_ok=True)
    ruta = os.path.join(carpeta, f"Cruce_Maestra_WMS_vs_NetSuite_{datetime.now():%Y%m%d_%H%M}.xlsx")
    wb = Workbook()
    ws = wb.active
    ws.title = "Resumen"
    ws.sheet_view.showGridLines = False
    ws["A1"] = "Cruce de la maestra del WMS con NetSuite"
    ws["A1"].font = Font(name=F, size=14, bold=True, color="1F3864")
    ws["A2"] = (f"Generado {datetime.now():%d-%m-%Y %H:%M} · {res['_totales']['articulos_ns']:,} artículos en NetSuite · "
                f"{res['_totales']['skus_wms']:,} SKU activos en el WMS · stock de "
                f"{res['_totales'].get('stock', {}).get('ubic_cl', 0)} ubicaciones de Chile y "
                f"{res['_totales'].get('stock', {}).get('ubic_pe', 0)} de Perú "
                f"({res['_totales'].get('stock', {}).get('articulos', 0):,} artículos con stock)").replace(",", ".")
    ws["A2"].font = Font(name=F, size=9, italic=True, color="595959")
    explic = {
        "Faltan en el WMS": "Activos en NetSuite y no están en la maestra. Los con stock no se pueden recibir ni contar.",
        "No están en NetSuite": "SKU activos del WMS que NetSuite no tiene: código mal escrito, antiguo o propio.",
        "Inactivos en NetSuite": "Inactivos en NetSuite y activos en el WMS.",
        "Código de barras": "El código de la unidad no coincide entre NetSuite y el WMS, o falta en uno.",
        "Control de lote": "NetSuite controla lote y el WMS no pide vencimiento, o al revés.",
        "Nombre distinto": "Mismo SKU con otro nombre (revisar; el WMS puede usar un nombre propio).",
        "Material POP": "Material de trade marketing (folletos, bolsas, gancheras…): por ahora fuera del WMS. Solo informativo.",
    }
    lado = Side(style="thin", color="D9D9D9")
    borde = Border(left=lado, right=lado, top=lado, bottom=lado)
    for j, t in enumerate(["Revisión", "Casos", "Con stock", "Qué es"], 1):
        c = ws.cell(4, j, t)
        c.font, c.fill, c.border = Font(name=F, bold=True, color="FFFFFF", size=10), PatternFill("solid", fgColor="1F3864"), borde
    for i, (hoja, texto) in enumerate(explic.items(), 5):
        filas = res[hoja]
        con_stock = sum(1 for r in filas if float(r.get("Stock Chile") or 0) or float(r.get("Stock Perú") or 0))
        vals = [hoja, len(filas), con_stock if "Stock Chile" in (filas[0] if filas else {"Stock Chile": 0}) else "", texto]
        for j, v in enumerate(vals, 1):
            c = ws.cell(i, j, v)
            c.font, c.border = Font(name=F, size=10, bold=(j == 1), color="0563C1" if j == 1 else "000000"), borde
            if j == 1:
                c.hyperlink = f"#'{hoja}'!A1"
    for col, w in zip("ABCD", (26, 10, 11, 90)):
        ws.column_dimensions[col].width = w

    for hoja in explic:
        filas = res[hoja]
        wh = wb.create_sheet(hoja[:31])
        cols = list(filas[0].keys()) if filas else ["Sin casos"]
        for j, t in enumerate(cols, 1):
            c = wh.cell(1, j, t)
            c.font = Font(name=F, bold=True, color="FFFFFF", size=10)
            c.fill = PatternFill("solid", fgColor="1F3864")
            c.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)
        for i, r in enumerate(filas, 2):
            for j, t in enumerate(cols, 1):
                v = r.get(t)
                c = wh.cell(i, j, v)
                c.font = Font(name=F, size=10)
                if "digo" in t:
                    c.number_format = "@"
                    c.value = _txt(v)
                elif t.startswith("Stock"):
                    c.number_format = "#,##0;-#,##0;-"
        for j, t in enumerate(cols, 1):
            largo = max([len(str(t))] + [len(str(r.get(t) or "")) for r in filas[:500]])
            wh.column_dimensions[get_column_letter(j)].width = min(max(10, largo + 2), 60)
        wh.freeze_panes = "B2"
        if filas:
            wh.auto_filter.ref = wh.dimensions
    wb.save(ruta)
    return ruta


def generar_cruce(supabase, consultar, leer_tabla_paginada) -> tuple:
    articulos = leer_articulos_ns(consultar)
    stock = leer_stock_ns(consultar)
    maestra = leer_tabla_paginada(lambda: supabase.table("maestra_sku").select(
        "sku,descripcion,marca,unidad_medida,multiplo,codigo_barras,activo,requiere_vencimiento"))
    res = cruzar(articulos, stock, maestra)
    return excel_cruce(res), res
