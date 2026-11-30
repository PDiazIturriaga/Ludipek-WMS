"""Auditoría de calidad AQL (MIL-STD-105E, script 76): PDF corporativo, Excel historial y aviso de rechazos.

· pdf_auditoria(a, ruta)       → PDF con el diseño del programa "Recepción de Calidad" (franja azul, logo,
                                  detalles, trazabilidad, defectos, dictamen y firmas).
· excel_historial(lista, ruta) → Historial con las columnas de Historial_Auditorias.xlsx + trazabilidad.
· procesar_avisos(cliente, equipo) → envía por correo los rechazos pendientes (lo llama el envío automático
                                  de reportes del PC cada minuto; destinatarios tipo CALIDAD_AQL).
"""
import os
from datetime import datetime

AZUL = (17, 46, 81)
CELESTE = (218, 227, 243)
VERDE = (39, 174, 96)
ROJO = (227, 0, 15)


def _t(v) -> str:
    """Texto seguro para las fuentes base del PDF (latin-1)."""
    s = "" if v is None else str(v)
    s = s.replace("—", "-").replace("–", "-").replace("…", "...").replace("“", '"').replace("”", '"').replace("’", "'")
    return s.encode("latin-1", "replace").decode("latin-1")


def _fecha(v, con_hora=False) -> str:
    s = str(v or "")
    if len(s) < 10:
        return s
    f = f"{s[8:10]}-{s[5:7]}-{s[0:4]}"
    return f + (f" {s[11:16]}" if con_hora and len(s) >= 16 else "")


def _ruta_logo():
    for base in (os.path.dirname(os.path.dirname(os.path.abspath(__file__))), os.getcwd()):
        r = os.path.join(base, "assets", "logo.png")
        if os.path.exists(r):
            return r
    return None


def pdf_auditoria(a: dict, ruta: str) -> str:
    from fpdf import FPDF
    traz = (a.get("trazabilidad") or {}).get("principal") or {}
    pdf = FPDF(orientation="P")
    pdf.set_auto_page_break(True, margin=15)
    pdf.add_page()

    pdf.set_fill_color(*AZUL)
    pdf.rect(0, 0, 210, 40, "F")
    logo = _ruta_logo()
    if logo:
        try:
            pdf.image(logo, x=165, y=5, h=30)
        except Exception:
            pass
    pdf.set_text_color(255, 255, 255)
    pdf.set_font("helvetica", "B", 18)
    pdf.set_xy(10, 11)
    pdf.cell(150, 10, _t("REPORTE DE AUDITORÍA DE CALIDAD"))
    pdf.set_font("helvetica", "I", 9)
    pdf.set_xy(10, 21)
    pdf.cell(150, 5, _t("Centro de Distribución Ludipek | Control MIL-STD-105E sobre stock almacenado"))
    pdf.set_xy(10, 27)
    pdf.set_font("helvetica", "B", 10)
    pdf.cell(150, 5, _t(f"{a.get('codigo') or ''} · {a.get('bodega') or ''}"))

    def seccion(titulo):
        pdf.ln(4)
        pdf.set_x(10)
        pdf.set_fill_color(*CELESTE)
        pdf.set_text_color(0, 0, 0)
        pdf.set_font("helvetica", "B", 11)
        pdf.cell(190, 8, _t(" " + titulo), fill=True, new_x="LMARGIN", new_y="NEXT")
        pdf.ln(2)

    def dato(et1, v1, et2=None, v2=None):
        pdf.set_x(10)
        pdf.set_font("helvetica", "B", 9)
        pdf.cell(30, 6, _t(et1))
        pdf.set_font("helvetica", "", 9)
        pdf.cell(65, 6, _t(v1 if v1 not in (None, "") else "-"))
        if et2:
            pdf.set_font("helvetica", "B", 9)
            pdf.cell(30, 6, _t(et2))
            pdf.set_font("helvetica", "", 9)
            pdf.cell(65, 6, _t(v2 if v2 not in (None, "") else "-"))
        pdf.ln(6)

    pdf.set_xy(10, 46)
    seccion("1. DETALLES DE LA AUDITORÍA")
    dato("Fecha:", _fecha(a.get("cerrado_en") or a.get("creado_en"), True), "Auditor:", a.get("auditor"))
    dato("Selección:", a.get("motivo_seleccion") or a.get("seleccion"), "Nivel insp.:",
         "Personalizado" if a.get("nivel") == "PERSONALIZADO" else f"{a.get('nivel')} (letra {a.get('letra')})")
    dato("Ubicación:", a.get("ubicacion"), "LPN:", a.get("lpn"))

    seccion("2. PRODUCTO Y ORIGEN")
    dato("SKU:", a.get("sku"), "Lote:", a.get("lote"))
    dato("Descripción:", (a.get("descripcion") or "")[:45], "Vencimiento:", _fecha(a.get("vencimiento")))
    dato("Proveedor:", traz.get("proveedor") or a.get("proveedor"), "Orden compra:", traz.get("numero_oc") or a.get("numero_oc"))
    dato("Contenedor:", traz.get("contenedor") or a.get("contenedor"), "Factura:", traz.get("factura"))
    dato("Recepción:", _fecha(traz.get("fecha_recepcion")), "ASN:", traz.get("asn"))
    dato("Lote en bodega:", f"{int(a.get('lote_unidades') or 0):,} UN".replace(",", "."), "Muestra:",
         f"{a.get('muestra') or '-'} UN")

    seccion("3. EVALUACIÓN DE DEFECTOS")
    pdf.set_x(10)
    pdf.set_font("helvetica", "B", 9)
    pdf.set_fill_color(*AZUL)
    pdf.set_text_color(255, 255, 255)
    w = [60, 30, 30, 35, 35]
    for txt, ancho in zip(["Defecto", "Acepta (Ac)", "Rechaza (Re)", "Encontrados", "Evaluación"], w):
        pdf.cell(ancho, 8, _t(txt), border=1, align="C", fill=True)
    pdf.ln(8)
    pdf.set_text_color(0, 0, 0)
    personalizado = a.get("nivel") == "PERSONALIZADO"
    for nombre, ac, re_, enc in (("Crítico (AQL 0,65)", a.get("ac_critico"), a.get("re_critico"), a.get("criticos")),
                                 ("Mayor (AQL 2,5)", a.get("ac_mayor"), a.get("re_mayor"), a.get("mayores")),
                                 ("Menor (AQL 4,0)", a.get("ac_menor"), a.get("re_menor"), a.get("menores"))):
        enc = int(enc or 0)
        malo = (not personalizado) and re_ is not None and enc >= int(re_)
        pdf.set_x(10)
        pdf.set_font("helvetica", "", 9)
        pdf.cell(w[0], 8, _t(nombre), border=1)
        pdf.cell(w[1], 8, "N/A" if personalizado else str(ac), border=1, align="C")
        pdf.cell(w[2], 8, "N/A" if personalizado else str(re_), border=1, align="C")
        if enc > 0:
            pdf.set_text_color(*ROJO)
        pdf.cell(w[3], 8, str(enc), border=1, align="C")
        pdf.set_text_color(*(ROJO if malo else VERDE))
        pdf.set_font("helvetica", "B", 9)
        pdf.cell(w[4], 8, "N/A" if personalizado else ("RECHAZA" if malo else "OK"), border=1, align="C")
        pdf.set_text_color(0, 0, 0)
        pdf.ln(8)
    if personalizado:
        pdf.set_x(10)
        pdf.set_font("helvetica", "I", 9)
        pdf.cell(190, 6, _t(f"Nivel personalizado: muestra {a.get('resultado_manual') or ''}".strip()), new_x="LMARGIN", new_y="NEXT")
    tipos = a.get("defectos") or []
    if tipos:
        pdf.ln(2)
        pdf.set_x(10)
        pdf.set_font("helvetica", "B", 9)
        pdf.cell(190, 6, _t("Defectos observados:"), new_x="LMARGIN", new_y="NEXT")
        pdf.set_font("helvetica", "", 9)
        for t in tipos:
            pdf.set_x(14)
            pdf.cell(186, 5, _t(f"- {t}"), new_x="LMARGIN", new_y="NEXT")

    seccion("4. DICTAMEN FINAL DE CALIDAD")
    pdf.set_x(10)
    pdf.set_font("helvetica", "I", 9)
    pdf.multi_cell(190, 6, _t(f"OBSERVACIONES EN TERRENO: {a.get('observacion') or 'Sin observaciones.'}"), align="C")
    if a.get("accion"):
        pdf.set_x(10)
        pdf.multi_cell(190, 6, _t(f"ACCIÓN TOMADA: {a.get('accion')} ({a.get('revisado_por') or ''})"), align="C")
    pdf.ln(4)
    estado = a.get("estado") or ""
    texto_estado = {"APROBADO": "APROBADO", "RECHAZADO": "RECHAZADO", "ANULADA": "ANULADA", "EN_CURSO": "EN CURSO"}.get(estado, estado)
    pdf.set_x(10)
    pdf.set_fill_color(*(VERDE if estado == "APROBADO" else ROJO if estado == "RECHAZADO" else (120, 120, 120)))
    pdf.set_text_color(255, 255, 255)
    pdf.set_font("helvetica", "B", 16)
    pdf.cell(190, 12, _t(f"ESTADO: {texto_estado}"), align="C", fill=True, new_x="LMARGIN", new_y="NEXT")
    if estado == "RECHAZADO":
        pdf.set_text_color(0, 0, 0)
        pdf.set_font("helvetica", "I", 8)
        pdf.set_x(10)
        pdf.cell(190, 5, _t("Registro informativo: el stock no fue bloqueado por el sistema."), align="C", new_x="LMARGIN", new_y="NEXT")

    pdf.set_text_color(0, 0, 0)
    if pdf.get_y() > 245:
        pdf.add_page()
    pdf.ln(22)
    y = pdf.get_y()
    pdf.line(10, y, 65, y)
    pdf.line(75, y, 135, y)
    pdf.line(145, y, 200, y)
    pdf.ln(2)
    pdf.set_x(10)
    pdf.set_font("helvetica", "B", 9)
    pdf.cell(55, 5, _t(a.get("auditor") or ""), align="C")
    pdf.cell(10, 5, "")
    pdf.cell(60, 5, _t("Jefe de Operaciones"), align="C")
    pdf.cell(10, 5, "")
    pdf.cell(55, 5, _t("Calidad / Compras"), align="C", new_x="LMARGIN", new_y="NEXT")
    pdf.set_x(10)
    pdf.set_font("helvetica", "", 8)
    pdf.cell(55, 4, _t("Auditor a cargo"), align="C")
    pdf.cell(10, 4, "")
    pdf.cell(60, 4, _t("Centro de Distribución"), align="C")
    pdf.cell(10, 4, "")
    pdf.cell(55, 4, _t("Firma y nombre"), align="C", new_x="LMARGIN", new_y="NEXT")
    pdf.output(ruta)
    return ruta


def nombre_pdf(a: dict) -> str:
    prov = str((a.get("proveedor") or "SIN_PROVEEDOR")).strip().replace(" ", "_")[:30]
    return f"Auditoria_{a.get('codigo')}_{a.get('sku')}_{prov}.pdf".replace("/", "-")


def excel_historial(lista: list, ruta: str, titulo_periodo: str = "") -> str:
    from openpyxl import Workbook
    from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
    wb = Workbook()
    ws = wb.active
    ws.title = "Historial"
    ws.merge_cells("A1:W2")
    ws["A1"] = f"HISTORIAL DE AUDITORÍAS DE CALIDAD - CONTROL EN TERRENO {titulo_periodo}".strip()
    ws["A1"].font = Font(name="Arial", size=18, bold=True, color="002060")
    ws["A1"].alignment = Alignment(horizontal="left", vertical="center")
    cab = ["Fecha", "Proveedor", "Orden de Compra", "Total Lote", "Muestra Evaluada", "SKU", "Descripción", "Def. Críticos",
           "Def. Mayores", "Def. Menores", "Total Defectos", "Estado Final", "Observaciones", "Auditor",
           "Código", "Lote", "Ubicación", "LPN", "Contenedor", "Nivel", "Letra", "Tipos de defecto", "Selección"]
    fino = Side(style="thin")
    borde = Border(left=fino, right=fino, top=fino, bottom=fino)
    centro = Alignment(horizontal="center", vertical="center", wrap_text=True)
    for c, t in enumerate(cab, 1):
        cel = ws.cell(row=3, column=c, value=t)
        cel.fill = PatternFill("solid", fgColor="112E51")
        cel.font = Font(name="Arial", color="FFFFFF", bold=True)
        cel.alignment = centro
        cel.border = borde
    anchos = [12, 22, 15, 12, 15, 14, 45, 12, 12, 12, 14, 15, 35, 15, 13, 14, 12, 14, 16, 10, 8, 45, 30]
    for i, an in enumerate(anchos, 1):
        ws.column_dimensions[ws.cell(row=3, column=i).column_letter].width = an
    f = 4
    for a in lista:
        if a.get("estado") not in ("APROBADO", "RECHAZADO"):
            continue
        tot = int(a.get("criticos") or 0) + int(a.get("mayores") or 0) + int(a.get("menores") or 0)
        fila = [_fecha(a.get("cerrado_en") or a.get("creado_en")), a.get("proveedor"), a.get("numero_oc"),
                int(a.get("lote_unidades") or 0), int(a.get("muestra") or 0), a.get("sku"), a.get("descripcion"),
                int(a.get("criticos") or 0), int(a.get("mayores") or 0), int(a.get("menores") or 0), tot, a.get("estado"),
                " ".join(x for x in [a.get("observacion") or "", f"| Acción: {a['accion']}" if a.get("accion") else ""] if x).strip(),
                a.get("auditor"), a.get("codigo"), a.get("lote"), a.get("ubicacion"), a.get("lpn"), a.get("contenedor"),
                a.get("nivel"), a.get("letra"), "; ".join(a.get("defectos") or []), a.get("motivo_seleccion")]
        for c, v in enumerate(fila, 1):
            cel = ws.cell(row=f, column=c, value=v)
            cel.border = borde
            cel.font = Font(name="Arial", size=10)
            cel.alignment = Alignment(horizontal="left", vertical="center", wrap_text=True) if c in (7, 13, 22, 23) else centro
            if c == 12:
                cel.font = Font(name="Arial", size=10, bold=True, color="00B050" if v == "APROBADO" else "FF0000")
        f += 1
    ws.auto_filter.ref = f"A3:W{max(f - 1, 3)}"
    ws.freeze_panes = "A4"
    wb.save(ruta)
    return ruta


def procesar_avisos(cliente, equipo: str, enviar=None, maximo: int = 10) -> int:
    """Envía por correo los rechazos AQL pendientes, con el PDF adjunto."""
    import tempfile
    from email.message import EmailMessage
    import smtplib
    enviados = 0
    for _ in range(maximo):
        a = cliente.rpc("wms_aql_aviso_tomar", {"p_equipo": equipo}).execute().data
        if not a:
            break
        para = [c for c in (a.get("destinatarios") or []) if c]
        try:
            ruta = os.path.join(tempfile.gettempdir(), nombre_pdf(a))
            pdf_auditoria(a, ruta)
            traz = (a.get("trazabilidad") or {}).get("principal") or {}
            asunto = (f"RECHAZO AQL {a.get('codigo')} · {a.get('sku')} lote {a.get('lote')} · "
                      f"{traz.get('proveedor') or a.get('proveedor') or 'sin proveedor'}")
            cuerpo = (
                f"Se rechazó una auditoría de calidad (MIL-STD-105E) en {a.get('bodega')}.\n\n"
                f"Auditoría: {a.get('codigo')}  ·  Auditor: {a.get('auditor')}  ·  {_fecha(a.get('cerrado_en'), True)}\n"
                f"Producto: {a.get('sku')} - {a.get('descripcion') or ''}\n"
                f"Lote: {a.get('lote')}  ·  Vence: {_fecha(a.get('vencimiento'))}  ·  Ubicación: {a.get('ubicacion')}  ·  LPN: {a.get('lpn') or '-'}\n"
                f"Proveedor: {traz.get('proveedor') or a.get('proveedor') or '-'}  ·  OC: {traz.get('numero_oc') or '-'}  ·  "
                f"Contenedor: {traz.get('contenedor') or '-'}\n\n"
                f"Muestra: {a.get('muestra')} UN de un lote de {a.get('lote_unidades')} UN (nivel {a.get('nivel')})\n"
                f"Defectos: críticos {a.get('criticos')} · mayores {a.get('mayores')} · menores {a.get('menores')}\n"
                f"Tipos: {'; '.join(a.get('defectos') or []) or '-'}\n"
                f"Observación: {a.get('observacion') or '-'}\n\n"
                "El stock NO fue bloqueado. Registre la acción tomada en el PC: Calidad AQL › Auditorías.\n"
                "-- LUDIPEK WMS")
            with open(ruta, "rb") as fh:
                adj = fh.read()
            if enviar is not None:
                enviar(para, asunto, cuerpo, adj, os.path.basename(ruta))
            else:
                user, pwd = os.getenv("SMTP_USER", "").strip(), os.getenv("SMTP_PASS", "").strip()
                host = os.getenv("SMTP_HOST", "smtp.office365.com").strip()
                port = int(os.getenv("SMTP_PORT", "587"))
                msg = EmailMessage()
                msg["Subject"] = asunto
                msg["From"] = os.getenv("SMTP_FROM", user).strip()
                msg["To"] = ", ".join(para)
                msg.set_content(cuerpo)
                msg.add_attachment(adj, maintype="application", subtype="pdf", filename=os.path.basename(ruta))
                if port == 465:
                    with smtplib.SMTP_SSL(host, port, timeout=30) as s:
                        s.login(user, pwd)
                        s.send_message(msg)
                else:
                    with smtplib.SMTP(host, port, timeout=30) as s:
                        s.starttls()
                        s.login(user, pwd)
                        s.send_message(msg)
            cliente.rpc("wms_aql_aviso_marcar", {"p_id": a["id"], "p_ok": True, "p_enviado_a": ", ".join(para)}).execute()
            enviados += 1
        except Exception as ex:
            cliente.rpc("wms_aql_aviso_marcar", {"p_id": a["id"], "p_ok": False, "p_error": str(ex)[:400]}).execute()
    return enviados
