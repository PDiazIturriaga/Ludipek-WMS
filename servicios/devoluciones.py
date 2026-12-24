"""Devoluciones (logística inversa, script 154): Excel para facturación y aviso por correo al cerrar.

El celular cierra la devolución y queda un aviso en cola (wms_devoluciones.aviso_estado = PENDIENTE).
El programa del PC lo toma cada minuto (mismo ciclo y mismo correo de los reportes de recepción) y lo envía
a los destinatarios tipo DEVOLUCIONES con el Excel de la devolución, para emitir la nota de crédito.
"""
import os
from datetime import datetime

from openpyxl import Workbook
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.utils import get_column_letter

ORIGEN = {"RECHAZO_ENTREGA": "Rechazo en la entrega", "DEVOLUCION_CLIENTE": "Devolución del cliente",
          "RETIRO_PROGRAMADO": "Retiro programado"}
MOTIVO = {"CLIENTE_NO_RECIBE": "Cliente no recibe", "ERROR_DESPACHO": "Error de despacho", "PRODUCTO_DANADO": "Producto dañado",
          "VENCIMIENTO": "Vencido o vencimiento corto", "RECHAZO_COMERCIAL": "Rechazo comercial",
          "ARREPENTIMIENTO": "Arrepentimiento de compra", "OTRO": "Otro"}
CLASE = {"A": "A · Óptimo (vuelve a stock)", "B": "B · Reacondicionable", "C": "C · Merma"}
ESTADO_LINEA = {"CUARENTENA": "En cuarentena", "APTO": "Disponible", "REACOND": "En reacondicionamiento",
                "REACOND_LIBERADO": "Reacondicionado y disponible", "MERMA": "Merma"}
NC = {"PENDIENTE": "Pendiente", "INFORMADA": "Informada a facturación", "NC_EMITIDA": "NC emitida", "NO_APLICA": "No aplica"}


def fecha(v, hora=False) -> str:
    s = str(v or "")
    if len(s) < 10:
        return s
    return f"{s[8:10]}-{s[5:7]}-{s[0:4]}" + (f" {s[11:16]}" if hora and len(s) >= 16 else "")


def nombre(t: dict, k: str) -> str:
    return str(t.get(k) or "")


def _hoja(ws, titulo: str, columnas: list, filas: list, anchos: list):
    oscuro, claro = "1F2937", "F3F4F6"
    borde = Border(bottom=Side(style="thin", color="D1D5DB"))
    ws["A1"] = titulo
    ws["A1"].font = Font(name="Arial", size=13, bold=True, color=oscuro)
    ws["A2"] = f"LUDIPEK WMS · generado {datetime.now():%d-%m-%Y %H:%M}"
    ws["A2"].font = Font(name="Arial", size=9, color="6B7280")
    for j, c in enumerate(columnas, 1):
        cel = ws.cell(row=4, column=j, value=c)
        cel.font = Font(name="Arial", size=10, bold=True, color="FFFFFF")
        cel.fill = PatternFill("solid", fgColor=oscuro)
        cel.alignment = Alignment(vertical="center", wrap_text=True)
    for i, fila in enumerate(filas, 5):
        for j, v in enumerate(fila, 1):
            cel = ws.cell(row=i, column=j, value=v)
            cel.font = Font(name="Arial", size=10)
            cel.border = borde
            if i % 2 == 0:
                cel.fill = PatternFill("solid", fgColor=claro)
    for j, a in enumerate(anchos, 1):
        ws.column_dimensions[get_column_letter(j)].width = a
    ws.freeze_panes = "A5"
    if filas:
        ws.auto_filter.ref = f"A4:{get_column_letter(len(columnas))}{4 + len(filas)}"


def excel_devoluciones(cabeceras: list, lineas: list, ruta: str, subtitulo: str = "") -> str:
    """Excel para facturación: resumen por devolución, detalle por producto y hoja para la nota de crédito."""
    wb = Workbook()
    ws = wb.active
    ws.title = "Devoluciones"
    _hoja(ws, f"Devoluciones {subtitulo}".strip(),
          ["Código", "Fecha", "Estado", "Origen", "Documento", "Factura", "OV", "Cliente", "Motivo", "Transportista", "Patente",
           "UN recibidas", "UN aptas (A)", "UN reacond. (B)", "UN merma (C)", "Alertas", "Nota de crédito", "N° NC", "Cerrada"],
          [[c.get("codigo"), fecha(c.get("creado_en"), True), c.get("estado"), ORIGEN.get(nombre(c, "origen"), nombre(c, "origen")),
            c.get("documento"), c.get("numero_factura"), c.get("numero_ov"), c.get("cliente"),
            MOTIVO.get(nombre(c, "motivo"), nombre(c, "motivo")), c.get("transportista"), c.get("patente"),
            int(c.get("unidades") or 0), int(c.get("unidades_a") or 0), int(c.get("unidades_b") or 0), int(c.get("unidades_c") or 0),
            int(c.get("alertas") or 0), NC.get(nombre(c, "nc_estado"), nombre(c, "nc_estado")), c.get("nc_numero"),
            fecha(c.get("cerrado_en"), True)] for c in cabeceras],
          [13, 16, 13, 20, 14, 13, 12, 28, 22, 18, 10, 12, 12, 13, 12, 9, 20, 12, 16])
    ws2 = wb.create_sheet("Detalle")
    _hoja(ws2, "Detalle por producto",
          ["Código", "Factura", "OV", "Cliente", "SKU", "Descripción", "Lote", "Vencimiento", "Cajas", "Unidades", "Clase",
           "Estado", "Ubicación", "LPN", "Venía en la OV", "Lote coincide", "Observación"],
          [[l.get("codigo"), l.get("numero_factura"), l.get("numero_ov"), l.get("cliente"), l.get("sku"), l.get("descripcion"),
            l.get("lote"), l.get("fecha_vencimiento_cl"), int(l.get("cajas") or 0), int(l.get("unidades") or 0),
            CLASE.get(nombre(l, "clase"), nombre(l, "clase")), ESTADO_LINEA.get(nombre(l, "estado"), nombre(l, "estado")),
            l.get("ubicacion"), l.get("lpn"),
            "" if l.get("en_despacho") is None else ("Sí" if l.get("en_despacho") else "NO"),
            "" if l.get("lote_coincide") is None else ("Sí" if l.get("lote_coincide") else "NO"),
            l.get("observacion")] for l in lineas],
          [13, 13, 12, 26, 12, 34, 12, 12, 8, 10, 24, 22, 13, 15, 12, 12, 30])
    ws3 = wb.create_sheet("Para nota de crédito")
    agrup = {}
    for l in lineas:
        if l.get("estado_devolucion") != "CERRADA":
            continue
        k = (l.get("codigo"), l.get("numero_factura"), l.get("numero_ov"), l.get("cliente"), l.get("sku"), l.get("descripcion"))
        agrup[k] = agrup.get(k, 0) + int(l.get("unidades") or 0)
    _hoja(ws3, "Cantidades recibidas para la nota de crédito (solo devoluciones cerradas)",
          ["Código", "Factura", "OV", "Cliente", "SKU (ítem)", "Descripción", "Cantidad recibida"],
          [[*k, v] for k, v in agrup.items()], [13, 13, 12, 28, 14, 36, 16])
    os.makedirs(os.path.dirname(ruta) or ".", exist_ok=True)
    wb.save(ruta)
    return ruta


def csv_netsuite(lineas: list, ruta: str) -> str:
    """CSV simple para cargar la autorización de devolución / nota de crédito (una fila por factura y SKU)."""
    import csv
    agrup = {}
    for l in lineas:
        if l.get("estado_devolucion") != "CERRADA":
            continue
        k = (l.get("codigo"), l.get("numero_factura") or "", l.get("numero_ov") or "", l.get("cliente") or "", l.get("sku"))
        agrup[k] = agrup.get(k, 0) + int(l.get("unidades") or 0)
    os.makedirs(os.path.dirname(ruta) or ".", exist_ok=True)
    with open(ruta, "w", newline="", encoding="utf-8-sig") as f:
        w = csv.writer(f, delimiter=";")
        w.writerow(["Referencia WMS", "Factura", "Orden de venta", "Cliente", "Item", "Cantidad"])
        for (cod, fac, ov, cli, sku), q in agrup.items():
            w.writerow([cod, fac, ov, cli, sku, q])
    return ruta


def cuerpo_correo(d: dict) -> tuple:
    r = d.get("resumen") or {}
    asunto = (f"DEVOLUCIÓN {d.get('codigo')} · {d.get('cliente') or 'cliente sin identificar'} · "
              f"factura {d.get('numero_factura') or d.get('documento') or '-'} · {int(r.get('unidades') or 0)} UN")
    lineas = "\n".join(
        f"  · {l.get('sku')} {l.get('descripcion') or ''} · lote {l.get('lote')} · {int(l.get('unidades') or 0)} UN · clase {l.get('clase')}"
        + (" · ⚠ no venía en la OV" if l.get("en_despacho") is False else "")
        + (" · ⚠ lote distinto al despachado" if l.get("lote_coincide") is False else "")
        for l in (d.get("lineas") or []))
    cuerpo = (
        f"Se recibió una devolución en {d.get('bodega')}.\n\n"
        f"Código: {d.get('codigo')}  ·  Cerrada: {fecha(d.get('cerrado_en'), True)} por {d.get('cerrado_por') or '-'}\n"
        f"Origen: {ORIGEN.get(nombre(d, 'origen'), nombre(d, 'origen'))}  ·  Motivo: {MOTIVO.get(nombre(d, 'motivo'), nombre(d, 'motivo'))}\n"
        f"Cliente: {d.get('cliente') or '-'}\n"
        f"Documento: {d.get('documento')}  ·  Factura: {d.get('numero_factura') or '-'}  ·  OV: {d.get('numero_ov') or '-'}\n"
        f"Transportista: {d.get('transportista') or '-'}  ·  Patente: {d.get('patente') or '-'}\n\n"
        f"Recibido: {int(r.get('unidades') or 0)} UN  ·  Aptas (A): {int(r.get('unidades_a') or 0)}  ·  "
        f"Reacondicionar (B): {int(r.get('unidades_b') or 0)}  ·  Merma (C): {int(r.get('unidades_c') or 0)}\n\n"
        f"Productos:\n{lineas}\n\n"
        "Emita la nota de crédito por las cantidades recibidas y registre el número en el PC: Devoluciones › Detalle.\n"
        "-- LUDIPEK WMS")
    return asunto, cuerpo


def procesar_avisos(cliente, equipo: str, enviar=None, maximo: int = 10) -> int:
    """Envía por correo las devoluciones cerradas pendientes, con su Excel adjunto."""
    import tempfile
    if enviar is None:
        from servicios.reportes_recepcion import _enviar as enviar
    enviados = 0
    for _ in range(maximo):
        d = cliente.rpc("wms_dev_aviso_tomar", {"p_equipo": equipo}).execute().data
        if not d:
            break
        para = [c for c in (d.get("destinatarios") or []) if c]
        try:
            cab = dict(d)
            for k in ("unidades", "unidades_a", "unidades_b", "unidades_c", "alertas"):
                cab[k] = (d.get("resumen") or {}).get(k)
            lineas = [dict(l, codigo=d.get("codigo"), numero_factura=d.get("numero_factura"), numero_ov=d.get("numero_ov"),
                           cliente=d.get("cliente"), estado_devolucion=d.get("estado")) for l in (d.get("lineas") or [])]
            ruta = os.path.join(tempfile.gettempdir(), f"Devolucion_{d.get('codigo')}.xlsx")
            excel_devoluciones([cab], lineas, ruta, str(d.get("codigo") or ""))
            with open(ruta, "rb") as fh:
                adj = fh.read()
            asunto, cuerpo = cuerpo_correo(d)
            enviar(para, asunto, cuerpo, adj, os.path.basename(ruta))
            cliente.rpc("wms_dev_aviso_marcar", {"p_id": d["id"], "p_ok": True, "p_enviado_a": ", ".join(para)}).execute()
            enviados += 1
        except Exception as ex:
            cliente.rpc("wms_dev_aviso_marcar", {"p_id": d["id"], "p_ok": False, "p_error": str(ex)[:400]}).execute()
    return enviados
