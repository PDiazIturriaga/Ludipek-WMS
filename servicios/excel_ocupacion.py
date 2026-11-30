"""
Excel de Ocupación del CD con el mismo formato de la planilla del jefe de operaciones:
  · Datos X semanas <año>   (% Uso y Familia por ubicación, una pareja de columnas por semana medida en el WMS)
  · Ubicaciones             (medición de la semana: racks + bloque de piso + resumen por marca)
  · Ocupacion CD            (una fila por semana: Total CD, Pallets CD, Uso libre, % Uso CD, Racks, Piso, Pasillo)
  · Promedio Uso CD XMarca  (uso por marca: Inaba, America Litter, GiGwi, Premier y Resto)
  · Imprimir                (hoja de terreno: Ubicación / Uso / Provee en tres columnas)
Las tablas dinámicas de la planilla original se reemplazan por tablas con PROMEDIO.SI (AVERAGEIF) y gráficos nativos.
"""
from datetime import date, datetime, timedelta

from openpyxl import Workbook
from openpyxl.chart import BarChart, LineChart, Reference
from openpyxl.comments import Comment
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.utils import get_column_letter

AZUL = "002060"
F_BASE = Font(name="Arial", size=10)
F_NEG = Font(name="Arial", size=10, bold=True)
F_HDR = Font(name="Arial", size=10, bold=True, color="FFFFFF")
F_TIT = Font(name="Arial", size=12, bold=True, color=AZUL)
RELLENO_HDR = PatternFill("solid", fgColor=AZUL)
RELLENO_SUAVE = PatternFill("solid", fgColor="DDEBF7")
RELLENO_TOTAL = PatternFill("solid", fgColor="FFF2CC")
FINO = Side(style="thin", color="BFBFBF")
BORDE = Border(left=FINO, right=FINO, top=FINO, bottom=FINO)
CENTRO = Alignment(horizontal="center", vertical="center", wrap_text=True)

MESES = ["Enero", "Febrero", "Marzo", "Abril", "Mayo", "Junio", "Julio", "Agosto",
         "Septiembre", "Octubre", "Noviembre", "Diciembre"]

# Columnas de marca de la planilla (hoja "Promedio Uso CD XMarca")
GRUPOS = ["INABA", "AMERICA LITTER", "GIGWI", "PREMIER", "RESTO"]


def _hdr(ws, fila, col, texto, ancho=None):
    c = ws.cell(row=fila, column=col, value=texto)
    c.font, c.fill, c.alignment, c.border = F_HDR, RELLENO_HDR, CENTRO, BORDE
    if ancho:
        ws.column_dimensions[get_column_letter(col)].width = ancho
    return c


def _cel(ws, fila, col, valor, fmt=None, negrita=False, relleno=None, borde=True):
    c = ws.cell(row=fila, column=col, value=valor)
    c.font = F_NEG if negrita else F_BASE
    if fmt:
        c.number_format = fmt
    if relleno:
        c.fill = relleno
    if borde:
        c.border = BORDE
    return c


def _a_fecha(v):
    if isinstance(v, (date, datetime)):
        return v if isinstance(v, date) else v.date()
    try:
        return datetime.strptime(str(v)[:10], "%Y-%m-%d").date()
    except Exception:
        return None


def _grupo(marca, grupos_marca):
    g = (grupos_marca or {}).get(marca)
    if g:
        return g.upper()
    m = (marca or "").replace(" ", "").lower()
    for nombre, grupo in (("inaba", "INABA"), ("americalitter", "AMERICA LITTER"), ("gigwi", "GIGWI"),
                          ("premier", "PREMIER")):
        if m.startswith(nombre):
            return grupo
    return "RESTO"


def _por_grupo(marcas: dict, grupos_marca: dict) -> dict:
    out = {g: {"rack": 0, "piso": 0} for g in GRUPOS}
    for nombre, v in (marcas or {}).items():
        g = _grupo(nombre, grupos_marca)
        out[g]["rack"] += int((v or {}).get("rack") or 0)
        out[g]["piso"] += int((v or {}).get("piso") or 0)
    return out


def _orden_ubic(u: str):
    p = (u or "").split("-")
    return (p[0], int(p[1]) if len(p) > 1 and p[1].isdigit() else 0, int(p[2]) if len(p) > 2 and p[2].isdigit() else 0)


# ----------------------------------------------------------------------------------------------
def _hoja_datos_semanas(wb, anio, racks, semanas_detalle, historial):
    ws = wb.create_sheet(f"Datos X semanas {anio}")
    ws.column_dimensions["A"].width = 4
    ws.column_dimensions["B"].width = 13
    _cel(ws, 3, 1, "N°", negrita=True)
    _cel(ws, 3, 2, "Ubicación ", negrita=True)
    fila_de = {}
    for i, r in enumerate(sorted(racks, key=lambda x: _orden_ubic(x["ubicacion"]))):
        f = 4 + i
        fila_de[r["ubicacion"]] = f
        _cel(ws, f, 1, r.get("pasillo") or r["ubicacion"].split("-")[0])
        _cel(ws, f, 2, r["ubicacion"])
    info = {h["id"]: h for h in historial}
    col = 3
    for med_id, det in semanas_detalle:
        h = info.get(med_id, {})
        fch = _a_fecha(h.get("fecha"))
        _cel(ws, 1, col, (h.get("mes") or "").lower(), borde=False)
        c = _cel(ws, 2, col, fch, "dd/mm/yy", borde=False)
        _cel(ws, 2, col + 1, f"=WEEKNUM({c.coordinate})", "00", borde=False)
        _hdr(ws, 3, col, "% Uso", 11)
        _hdr(ws, 3, col + 1, "Familia", 13)
        for d in det:
            if d.get("tipo") != "RACK":
                continue
            f = fila_de.get(d["ubicacion"])
            if f is None:   # ubicación que ya no está en la maestra
                f = 4 + len(fila_de)
                fila_de[d["ubicacion"]] = f
                _cel(ws, f, 1, d["ubicacion"].split("-")[0])
                _cel(ws, f, 2, d["ubicacion"])
            _cel(ws, f, col, float(d.get("pct") or 0), "0%")
            _cel(ws, f, col + 1, d.get("familia") or "")
        col += 2
    if col == 3:
        _cel(ws, 1, 3, "Aún no hay semanas medidas en el WMS.", borde=False)
    ws.freeze_panes = "C4"
    return ws


def _hoja_ubicaciones(wb, resumen, racks, zonas, marcas_orden):
    ws = wb.create_sheet("Ubicaciones")
    for col, ancho in zip("ABCDEFGHIJKLMNOPQRS", [6, 12, 9, 15, 3, 11, 10, 11, 10, 9, 11, 16, 8, 3, 16, 8, 8, 9, 10]):
        ws.column_dimensions[col].width = ancho
    fch = _a_fecha(resumen.get("fecha"))
    n = len(racks)
    f_ini, f_fin = 4, 4 + max(n, 1) - 1
    rng_c, rng_d = f"$C${f_ini}:$C${f_fin}", f"$D${f_ini}:$D${f_fin}"

    _cel(ws, 1, 1, "TOTAL UBICACIONES ", negrita=True, borde=False)
    _cel(ws, 1, 3, resumen.get("mes"), negrita=True, borde=False)
    _cel(ws, 2, 3, fch, "dd/mm/yy", borde=False)
    _cel(ws, 2, 4, "=WEEKNUM(C2)", "00", borde=False)
    for col, txt in zip(range(1, 5), ["N°", "Ubicación ", "% Uso", "Familia"]):
        _hdr(ws, 3, col, txt)

    for i, r in enumerate(sorted(racks, key=lambda x: _orden_ubic(x["ubicacion"]))):
        f = f_ini + i
        _cel(ws, f, 1, r.get("pasillo") or r["ubicacion"].split("-")[0])
        _cel(ws, f, 2, r["ubicacion"])
        _cel(ws, f, 3, None if r.get("pct") is None else float(r["pct"]), "0%")
        _cel(ws, f, 4, r.get("familia") or "")

    # --- Resumen RACKS (E:H) ---
    _cel(ws, 1, 5, "=D2", "00", borde=False)
    for col, txt in zip((6, 7, 8), ("Total Ubic", "Ocupada", "Disponible")):
        _hdr(ws, 1, col, txt)
    _cel(ws, 2, 5, "RACKS", negrita=True)
    _cel(ws, 2, 6, f"=COUNTA($B${f_ini}:$B${f_fin})", "#,##0")
    _cel(ws, 2, 7, f'=COUNTIF({rng_c},">0")', "#,##0")
    _cel(ws, 2, 8, "=+F2-G2", "#,##0")
    _cel(ws, 3, 7, "=IF(F2=0,0,G2/F2)", "0.0%")
    _cel(ws, 3, 8, "=IF(F2=0,0,H2/F2)", "0%")

    # --- Bloque PISO (I:L): zonas con pallets por marca ---
    _cel(ws, 1, 9, "=D2", "00", borde=False)
    for col, txt in zip((10, 11, 12), ("Total Ubic", "Ocupada", "Disponible")):
        _hdr(ws, 1, col, txt)
    _cel(ws, 2, 9, "PISO", negrita=True)
    for col, txt in zip((9, 10, 11, 12, 13), ("Zona", "Pallets", "Capacidad", "Marca", "% Uso")):
        _hdr(ws, 5, col, txt)
    f = 6
    filas_piso, filas_pasillo, filas_cap = [], [], []
    for z in zonas:
        lineas = z.get("lineas") or [{"familia": "", "pallets": 0}]
        primera = True
        for ln in lineas:
            _cel(ws, f, 9, z["zona"])
            _cel(ws, f, 10, int(ln.get("pallets") or 0), "#,##0")
            _cel(ws, f, 11, int(z.get("capacidad") or 0) if primera else None, "#,##0")
            _cel(ws, f, 12, ln.get("familia") or "")
            _cel(ws, f, 13, float(ln.get("pct") if ln.get("pct") is not None else 1), "0%")
            (filas_pasillo if z.get("tipo") == "PASILLO" else filas_piso).append(f)
            if primera and z.get("tipo") != "PASILLO":
                filas_cap.append(f)
            primera = False
            f += 1
    f_fin_piso = max(f - 1, 6)
    rng_zona_j, rng_zona_l, rng_zona_i = f"$J$6:$J${f_fin_piso}", f"$L$6:$L${f_fin_piso}", f"$I$6:$I${f_fin_piso}"
    rng_zona_m = f"$M$6:$M${f_fin_piso}"
    # pallets ocupados del piso = pallets × % de uso (igual que el WMS)
    ocup_piso = f'ROUND(SUMPRODUCT(({rng_zona_i}<>"PASILLO")*{rng_zona_j}*{rng_zona_m}),0)'
    ocup_pasillo = f'ROUND(SUMPRODUCT(({rng_zona_i}="PASILLO")*{rng_zona_j}*{rng_zona_m}),0)'
    _cel(ws, 2, 10, f"=SUMIFS($K$6:$K${f_fin_piso},{rng_zona_i},\"<>PASILLO\")", "#,##0")
    _cel(ws, 2, 11, f"={ocup_piso}", "#,##0")
    _cel(ws, 2, 12, "=+J2-K2", "#,##0")
    _cel(ws, 3, 11, "=IF(J2=0,0,K2/J2)", "0.0%")
    _cel(ws, 3, 12, "=IF(J2=0,0,L2/J2)", "0%")
    _cel(ws, f_fin_piso + 1, 9, "Total piso (pallets × %)", negrita=True, relleno=RELLENO_TOTAL)
    _cel(ws, f_fin_piso + 1, 10, "=K2", "#,##0", negrita=True, relleno=RELLENO_TOTAL)
    _cel(ws, f_fin_piso + 1, 11, "=J2", "#,##0", negrita=True, relleno=RELLENO_TOTAL)
    _cel(ws, f_fin_piso + 2, 9, "Pasillo", negrita=True)
    _cel(ws, f_fin_piso + 2, 10, f"={ocup_pasillo}", "#,##0", negrita=True)

    # --- Total CD (F5:G7) ---
    _cel(ws, 5, 6, "Total", negrita=True)
    _cel(ws, 5, 7, "=IF((F2+J2)=0,0,(G2+K2)/(F2+J2))", "0.0%", negrita=True, relleno=RELLENO_TOTAL)
    _cel(ws, 6, 6, "Ocupado", negrita=True)
    _cel(ws, 6, 7, "=G2+K2", "#,##0")
    _cel(ws, 7, 6, "Capacidad", negrita=True)
    _cel(ws, 7, 7, "=F2+J2", "#,##0")

    # --- Resumen por marca (N:R) ---
    for col, txt in zip(range(15, 20), ("Marca", "Rack", "Piso", "Total", "% Uso CD")):
        _hdr(ws, 1, col, txt)
    fm = 2
    for m in marcas_orden:
        _cel(ws, fm, 15, m)
        _cel(ws, fm, 16, f'=COUNTIFS({rng_d},O{fm},{rng_c},">0")', "#,##0")
        _cel(ws, fm, 17, f'=ROUND(SUMPRODUCT(({rng_zona_l}=O{fm})*({rng_zona_i}<>"PASILLO")*{rng_zona_j}*{rng_zona_m}),0)', "#,##0")
        _cel(ws, fm, 18, f"=P{fm}+Q{fm}", "#,##0")
        _cel(ws, fm, 19, f"=IF($G$6=0,0,R{fm}/$G$6)", "0.0%")
        fm += 1
    _cel(ws, fm, 15, "Total", negrita=True, relleno=RELLENO_TOTAL)
    for col in (16, 17, 18):
        L = get_column_letter(col)
        _cel(ws, fm, col, f"=SUM({L}2:{L}{fm - 1})", "#,##0", negrita=True, relleno=RELLENO_TOTAL)
    _cel(ws, fm, 19, f"=SUM(S2:S{fm - 1})", "0.0%", negrita=True, relleno=RELLENO_TOTAL)
    ws.freeze_panes = "A4"
    return ws


def _hoja_ocupacion_cd(wb, historial):
    ws = wb.create_sheet("Ocupacion CD")
    cab = ["Mes", "Semana", "Total CD", "Pallets CD", "Uso Libre%", "% Uso CD", "Total Racks", "Pallets Racks",
           "% Uso Racks", "Total Piso", "Pallets Piso", "% Uso Piso", "Pallets Pasillo"]
    anchos = [12, 8, 9, 10, 10, 9, 10, 9, 10, 9, 9, 9, 9]
    for i, (t, a) in enumerate(zip(cab, anchos), start=1):
        _hdr(ws, 1, i, t, a)
    ws.row_dimensions[1].height = 30
    f = 2
    for h in historial:
        _cel(ws, f, 1, h.get("mes"))
        _cel(ws, f, 2, int(h.get("semana") or 0))
        _cel(ws, f, 3, f"=G{f}+J{f}", "#,##0")
        _cel(ws, f, 4, f"=H{f}+K{f}", "#,##0")
        _cel(ws, f, 5, f"=1-F{f}", "0.0%")
        _cel(ws, f, 6, f"=IF(C{f}=0,0,D{f}/C{f})", "0.0%", relleno=RELLENO_SUAVE)
        _cel(ws, f, 7, int(h.get("total_racks") or 0), "0")
        _cel(ws, f, 8, int(h.get("pallets_racks") or 0), "0")
        _cel(ws, f, 9, f"=IF(G{f}=0,0,H{f}/G{f})", "0.0%")
        _cel(ws, f, 10, int(h.get("total_piso") or 0), "0")
        _cel(ws, f, 11, int(h.get("pallets_piso") or 0), "0")
        _cel(ws, f, 12, f"=IF(J{f}=0,0,K{f}/J{f})", "0.0%")
        _cel(ws, f, 13, int(h.get("pallets_pasillo") or 0), "0")
        if h.get("origen") == "WMS" and h.get("estado") == "ABIERTA":
            ws.cell(row=f, column=2).comment = Comment("Semana en curso (medición abierta)", "WMS")
        f += 1
    ult = max(f - 1, 2)

    # Promedio mensual (reemplaza la tabla dinámica)
    _hdr(ws, 1, 15, "Mes", 12)
    _hdr(ws, 1, 16, "Promedio de % Uso CD", 14)
    meses = [m for m in MESES if any(h.get("mes") == m for h in historial)]
    fm = 2
    for m in meses:
        _cel(ws, fm, 15, m)
        _cel(ws, fm, 16, f'=AVERAGEIF($A$2:$A${ult},O{fm},$F$2:$F${ult})', "0.0%")
        fm += 1
    _cel(ws, fm, 15, "Total general", negrita=True, relleno=RELLENO_TOTAL)
    _cel(ws, fm, 16, f"=AVERAGE($F$2:$F${ult})", "0.0%", negrita=True, relleno=RELLENO_TOTAL)

    if f > 2:
        lc = LineChart()
        lc.title = "% Uso CD por semana"
        lc.height, lc.width = 8, 22
        lc.y_axis.number_format = "0%"
        lc.x_axis.title = "Semana"
        for col in (6, 9, 12):
            lc.add_data(Reference(ws, min_col=col, min_row=1, max_row=ult), titles_from_data=True)
        lc.set_categories(Reference(ws, min_col=2, min_row=2, max_row=ult))
        for s in lc.series:
            s.smooth = False
        _estilo_grafico(lc)
        ws.add_chart(lc, f"O{fm + 3}")
    if meses:
        bc = BarChart()
        bc.title = "Promedio de % Uso CD por mes"
        bc.height, bc.width = 8, 14
        bc.y_axis.number_format = "0%"
        bc.add_data(Reference(ws, min_col=16, min_row=1, max_row=fm - 1), titles_from_data=True)
        bc.set_categories(Reference(ws, min_col=15, min_row=2, max_row=fm - 1))
        bc.legend = None
        _estilo_grafico(bc, etiquetas=True)
        ws.add_chart(bc, f"O{fm + 21}")
    ws.freeze_panes = "C2"
    return ws, ult


def _estilo_grafico(ch, etiquetas=False):
    from openpyxl.chart.label import DataLabelList
    from openpyxl.chart.layout import Layout, ManualLayout
    ch.roundedCorners = False
    ch.x_axis.delete = False
    ch.y_axis.delete = False
    if ch.title is not None:
        ch.title.overlay = False
    for eje in (ch.x_axis, ch.y_axis):
        if eje.title is not None:
            eje.title.overlay = False
    if ch.legend is not None:
        ch.legend.position = "b"          # leyenda abajo: el título queda solo arriba
        ch.legend.overlay = False
    # área del gráfico con margen arriba para el título y abajo para la leyenda
    ch.plot_area.layout = Layout(manualLayout=ManualLayout(
        layoutTarget="inner", xMode="edge", yMode="edge", x=0.08, y=0.16, w=0.89, h=0.62 if ch.legend is not None else 0.70))
    if etiquetas:
        ch.dataLabels = DataLabelList()
        ch.dataLabels.showVal = True
        ch.dataLabels.showSerName = False
        ch.dataLabels.showCatName = False
        ch.dataLabels.showLegendKey = False
        ch.dataLabels.showPercent = False


def _hoja_x_marca(wb, historial, grupos_marca, ult_cd):
    ws = wb.create_sheet("Promedio Uso CD XMarca")
    cab = ["Mes", "% Uso CD", "Rack Inaba", "Piso Inaba", "% Uso Inaba", "Piso America Litter", "% Uso America Litter",
           "Rack GiGwi", "% Uso GiGwi", "Racks Premier", "Piso Premier", "% Uso Premier", "Racks Resto", "Piso Resto",
           "% Uso Resto"]
    anchos = [12, 9, 8, 8, 8, 10, 10, 8, 8, 9, 9, 9, 8, 8, 8]
    for i, (t, a) in enumerate(zip(cab, anchos), start=1):
        _hdr(ws, 1, i, t, a)
    ws.row_dimensions[1].height = 42
    ws["F1"].comment = Comment("Si hay pallets de America Litter en racks se suman aquí (la planilla solo tenía piso).", "WMS")
    ws["H1"].comment = Comment("Si hay pallets de GiGwi en piso se suman aquí (la planilla solo tenía rack).", "WMS")
    f = 2
    for h in historial:
        g = _por_grupo(h.get("marcas") or {}, grupos_marca)
        cd = f"'Ocupacion CD'!$D{f}"
        _cel(ws, f, 1, h.get("mes"))
        _cel(ws, f, 2, f"='Ocupacion CD'!F{f}", "0.0%", relleno=RELLENO_SUAVE)
        _cel(ws, f, 3, g["INABA"]["rack"])
        _cel(ws, f, 4, g["INABA"]["piso"])
        _cel(ws, f, 5, f"=IF({cd}=0,0,(C{f}+D{f})/{cd})", "0%")
        _cel(ws, f, 6, g["AMERICA LITTER"]["rack"] + g["AMERICA LITTER"]["piso"])
        _cel(ws, f, 7, f"=IF({cd}=0,0,F{f}/{cd})", "0%")
        _cel(ws, f, 8, g["GIGWI"]["rack"] + g["GIGWI"]["piso"])
        _cel(ws, f, 9, f"=IF({cd}=0,0,H{f}/{cd})", "0%")
        _cel(ws, f, 10, g["PREMIER"]["rack"])
        _cel(ws, f, 11, g["PREMIER"]["piso"])
        _cel(ws, f, 12, f"=IF({cd}=0,0,(J{f}+K{f})/{cd})", "0%")
        _cel(ws, f, 13, g["RESTO"]["rack"])
        _cel(ws, f, 14, g["RESTO"]["piso"])
        _cel(ws, f, 15, f"=IF({cd}=0,0,(M{f}+N{f})/{cd})", "0%")
        f += 1
    ult = max(f - 1, 2)

    # Promedio mensual por marca (reemplaza la tabla dinámica)
    cab2 = ["Mes", "% Uso CD", "% Uso Inaba", "% Uso America Litter", "% Uso GiGwi", "% Uso Premier", "% Uso Resto"]
    src = ["B", "E", "G", "I", "L", "O"]
    for i, t in enumerate(cab2):
        _hdr(ws, 1, 17 + i, t, 12 if i == 0 else 10)
    meses = [m for m in MESES if any(h.get("mes") == m for h in historial)]
    fm = 2
    for m in meses:
        _cel(ws, fm, 17, m)
        for j, s in enumerate(src):
            _cel(ws, fm, 18 + j, f"=AVERAGEIF($A$2:$A${ult},$Q{fm},{s}$2:{s}${ult})", "0.0%")
        fm += 1
    if meses:
        bc = BarChart()
        bc.type = "col"
        bc.grouping = "stacked"
        bc.overlap = 100
        bc.title = "Uso del CD por marca (promedio mensual)"
        bc.y_axis.scaling.min = 0
        bc.y_axis.scaling.max = 1
        bc.height, bc.width = 9, 22
        bc.y_axis.number_format = "0%"
        bc.add_data(Reference(ws, min_col=19, max_col=23, min_row=1, max_row=fm - 1), titles_from_data=True)
        bc.set_categories(Reference(ws, min_col=17, min_row=2, max_row=fm - 1))
        _estilo_grafico(bc)
        ws.add_chart(bc, f"Q{fm + 2}")
    ws.freeze_panes = "B2"
    return ws


def _hoja_imprimir(wb, racks, zonas):
    ws = wb.create_sheet("Imprimir")
    filas = sorted(racks, key=lambda x: _orden_ubic(x["ubicacion"]))
    alto = (len(filas) + 2) // 3 or 1
    grupos = [filas[i * alto:(i + 1) * alto] for i in range(3)]
    for g, col0 in zip(grupos, (1, 6, 11)):
        for k, (t, a) in enumerate((("Ubicación ", 11), (" Uso", 6), ("", 2), ("Provee", 13))):
            c = _hdr(ws, 1, col0 + k, t, a)
            if k == 2:
                c.fill = PatternFill(fill_type=None)
        ws.merge_cells(start_row=1, start_column=col0 + 1, end_row=1, end_column=col0 + 2)
        for i, r in enumerate(g):
            f = 2 + i
            _cel(ws, f, col0, r["ubicacion"])
            _cel(ws, f, col0 + 1, None, "0%")
            _cel(ws, f, col0 + 2, None)
            _cel(ws, f, col0 + 3, r.get("familia") or r.get("marca_wms") or "")
        ws.column_dimensions[get_column_letter(col0 + 4)].width = 2
    # Zonas de piso al final (se anotan pallets por marca)
    f = alto + 3
    _cel(ws, f, 1, "PISO (pallets por marca)", negrita=True, borde=False)
    f += 1
    for k, t in enumerate(("Zona", "Capacidad", "", "Marca / pallets")):
        _hdr(ws, f, 1 + k, t)
    for z in zonas:
        f += 1
        _cel(ws, f, 1, z["zona"])
        _cel(ws, f, 2, int(z.get("capacidad") or 0) or None)
        _cel(ws, f, 3, None)
        _cel(ws, f, 4, None)
        ws.row_dimensions[f].height = 22
    ws.print_title_rows = "1:1"
    ws.page_setup.orientation = "portrait"
    ws.page_setup.fitToWidth = 1
    ws.page_setup.fitToHeight = 0
    ws.sheet_properties.pageSetUpPr.fitToPage = True
    ws.print_options.horizontalCentered = True
    ws.page_margins.left = ws.page_margins.right = 0.3
    return ws


def generar_excel_ocupacion(ruta: str, resumen: dict, lista: dict, historial: list, semanas_detalle: list,
                            grupos_marca: dict = None, marcas_orden: list = None) -> str:
    """
    resumen: wms_ocupacion_resumen de la semana elegida · lista: wms_ocupacion_lista de esa semana
    historial: wms_ocupacion_historial del año · semanas_detalle: [(medicion_id, wms_ocupacion_detalle_medicion), ...]
    grupos_marca: {"Inaba": "INABA", ...} (wms_ocupacion_marcas) · marcas_orden: orden de las marcas
    """
    racks = list((lista or {}).get("racks") or [])
    zonas = list((lista or {}).get("zonas") or [])
    marcas_orden = list(marcas_orden or [])
    usadas = {r.get("familia") for r in racks if r.get("familia")} | {
        ln.get("familia") for z in zonas for ln in (z.get("lineas") or []) if ln.get("familia")}
    marcas_orden = [m for m in marcas_orden if m in usadas] + sorted(usadas - set(marcas_orden))
    anio = int(resumen.get("anio") or date.today().year)

    wb = Workbook()
    wb.remove(wb.active)
    _hoja_datos_semanas(wb, anio, racks, semanas_detalle, historial)
    _hoja_ubicaciones(wb, resumen, racks, zonas, marcas_orden)
    _, ult_cd = _hoja_ocupacion_cd(wb, historial)
    _hoja_x_marca(wb, historial, grupos_marca, ult_cd)
    _hoja_imprimir(wb, racks, zonas)
    wb.active = 1   # abre en "Ubicaciones"
    wb.save(ruta)
    return ruta
