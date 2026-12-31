"""
Inventario General (módulo aparte de Inventario y del cíclico).
  1. Preparación: crear el evento, fotografiar WMS y NetSuite, asignar pasillos a usuarios.
  2. Avance en vivo: avance por usuario y pasillo, reconteos, tabla de conteos (se actualiza sola).
  3. Conciliación y cierre: físico vs WMS vs NetSuite, ajustes del WMS, Excel y archivo de ajuste para NetSuite.
La toma se hace con la bodega detenida. El celular cuenta a ciegas (módulo INVENTARIO GENERAL).
"""
import csv
import os
import threading
import time
from datetime import datetime

import flet as ft
import pandas as pd
from dependencias import *

try:
    from conexion_erp import consultar_netsuite, obtener_ultimo_error_netsuite
except Exception:  # pragma: no cover - sin módulo ERP (pruebas)
    consultar_netsuite = None

    def obtener_ultimo_error_netsuite():
        return "conexión ERP no disponible"

def _suiteql_ordenada(q: str) -> str:
    """Misma consulta con ORDER BY por las columnas del GROUP BY. NetSuite entrega de a 1.000 filas y, sin un
    orden fijo, entre páginas repite filas y se salta otras: así faltaban bodegas en la foto de NetSuite."""
    i = q.upper().rfind("GROUP BY")
    return q if i < 0 else q + "\n        ORDER BY " + q[i + len("GROUP BY"):].strip()



def _ic(*nombres):
    for n in nombres:
        v = getattr(ft.Icons, n, None)
        if v is not None:
            return v
    return ft.Icons.CIRCLE_OUTLINED


def _error(ex) -> str:
    t = str(getattr(ex, "message", None) or ex)
    return t.split("WMS:", 1)[1].strip() if "WMS:" in t else t


def _n(v) -> str:
    try:
        return f"{int(round(float(v or 0))):,}".replace(",", ".")
    except (TypeError, ValueError):
        return "—"


def _s(v) -> str:
    """Número con signo (+5 / -3)."""
    try:
        x = int(round(float(v)))
    except (TypeError, ValueError):
        return "—"
    return ("+" if x > 0 else "") + f"{x:,}".replace(",", ".")


def _pct(v) -> str:
    return "—" if v is None else f"{float(v) * 100:.1f}%"


def _limpio(v) -> str:
    """Texto sin los NaN de pandas: un lote vacío en NetSuite llegaba como 'nan' y se veía como lote 'NAN'."""
    if v is None:
        return ""
    try:
        if pd.isna(v):
            return ""
    except (TypeError, ValueError):
        pass
    t = str(v).strip()
    return "" if t.lower() in ("nan", "none", "null", "nat") else t


def _num(v) -> float:
    try:
        x = float(v)
        return 0.0 if x != x else x
    except (TypeError, ValueError):
        return 0.0


def _local(v):
    """Fecha/hora de Supabase (viene en UTC) en hora de Chile. None si no es una fecha."""
    t = str(v or "").strip()
    if not t or t in ("None", "null"):
        return None
    import re as _re
    from datetime import timezone, timedelta
    t = t.replace("Z", "+00:00").replace(" ", "T", 1)
    t = _re.sub(r"\.(\d+)", lambda m: "." + (m.group(1) + "000000")[:6], t)   # Python < 3.11: fracción de 6 dígitos
    t = _re.sub(r"([+-]\d{2})$", r"\1:00", t)
    try:
        dt = datetime.fromisoformat(t)
    except ValueError:
        return None
    if dt.tzinfo is None:
        return dt          # ya viene en hora local
    try:
        from zoneinfo import ZoneInfo
        tz = ZoneInfo("America/Santiago")
    except Exception:
        tz = timezone(timedelta(hours=-3))
    return dt.astimezone(tz)


def _hora(v) -> str:
    d = _local(v)
    if d is not None:
        return d.strftime("%H:%M")
    t = str(v or "")
    return t[11:16] if len(t) >= 16 else t


def _fh(v) -> str:
    """dd-mm-aaaa HH:MM en hora de Chile ('' si no hay fecha)."""
    d = _local(v)
    return d.strftime("%d-%m-%Y %H:%M") if d is not None else str(v or "")[:16].replace("T", " ")


TIPOS = [("ALTURA", "Altura"), ("PICKING", "Picking"), ("OTRAS", "Otras (arena, mermas, zonas)")]


def pasillo_de(ubicacion) -> str:
    """Mismo criterio que wms_invgen_pasillo (SQL): A-01-02 → A · columnas 05..15 → PLAYON · P1-03 → P1."""
    import re as _re
    u = str(ubicacion or "").strip().upper()
    if _re.fullmatch(r"[A-Z]{1,2}-[0-9]{2}(-[0-9]{2})?", u) or _re.fullmatch(r"P[0-9]-[0-9]{2}", u):
        return u.split("-")[0]
    if _re.fullmatch(r"[0-9]{1,2}", u):
        return "PLAYON"
    if _re.fullmatch(r"E1-[0-9]{2}-[0-9]{2}", u):
        return "E1"
    return u


def nombre_pasillo(p) -> str:
    """Nombre para mostrar: el código ESTANTE-GIWI se ve como «ESTANTERÍA» (el código interno no cambia)."""
    return "ESTANTERÍA" if str(p or "").strip().upper() == "ESTANTE-GIWI" else str(p or "")


def _bodega_norm(b) -> str:
    return str(b or "").strip().upper().replace("Ó", "O").replace("Ú", "U").replace("É", "E").replace("Í", "I").replace("Á", "A")
COLOR_ESTADO = {"OK": "#10B981", "CONFIRMADA": "#F87171", "DIFERENCIA": "#F59E0B", "PENDIENTE": "#94A3B8"}


# ---------------------------------------------------------------------
# Físico vs NetSuite (SKU, lote y vencimiento) con alerta de 3/4 de pallet
# ---------------------------------------------------------------------
FRACCION_PALLET_ALERTA = 0.75


import re as _re
_FECHA_EN_LOTE = _re.compile(r"[\s\-–_]*\(?\s*(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{2,4})\s*\)?\s*$")
# Mes/año adelante: "05/28 - TEGH" (igual que wms_lote_sin_fecha del script 137)
_MES_ANTES_LOTE = _re.compile(r"^(\d{1,2})[/.](\d{2}|\d{4})\s*[_–-]\s*([A-Z0-9][A-Z0-9 ._/-]*)$")


def lote_base_y_fecha(lote):
    """NetSuite nombra el lote con el código más el vencimiento ("TESH 27/5/2028", "TGEH - 13-07-2020");
    el WMS guarda solo el código ("TESH"). Devuelve (código, vencimiento AAAA-MM-DD o "") para compararlos.
    Sin código ("", ".", "-") → "S/L"."""
    t = str(lote or "").strip().upper()
    fecha = ""
    m = _FECHA_EN_LOTE.search(t)
    if m and m.start() > 0:
        d, mes, a = int(m.group(1)), int(m.group(2)), int(m.group(3))
        a = a + 2000 if a < 100 else a
        if 1 <= d <= 31 and 1 <= mes <= 12:
            fecha = f"{a:04d}-{mes:02d}-{d:02d}"
            t = t[:m.start()].strip(" -–_")
    else:
        m2 = _MES_ANTES_LOTE.match(t)
        if m2 and 1 <= int(m2.group(1)) <= 12 and m2.group(3).strip(" -–_"):
            t = m2.group(3).strip(" -–_")
    if t in ("", ".", "-", "S/L", "SL", "SIN LOTE", "NAN", "NONE"):
        t = "S/L"
    return t, fecha


def _donde_txt(d) -> str:
    """{(ubicación, lpn): UN} → "A-25-02 (LPN-100771): 4.080 · C-01-01 (sin LPN): 96" """
    if not d:
        return ""
    return " · ".join(f"{u} ({lpn or 'sin LPN'}): {un:,}".replace(",", ".") for (u, lpn), un in sorted(d.items()))


_SKU_FC = _re.compile(r"^([A-Z]+\d+[A-Z]?)[\s-]*FC$")


def sku_fisico(sku, skus_maestra=None) -> str:
    """Fecha corta de Inaba: NetSuite separa ese stock como SKU + "FC" (USA603FC, "LKD650 FC"); en la bodega es el
    mismo producto del SKU base (mismo código de barras, sus lotes vencen en 2027). Devuelve el SKU base si existe."""
    s = str(sku or "").strip().upper()
    m = _SKU_FC.match(s)
    if m and (skus_maestra is None or m.group(1) in skus_maestra) and (skus_maestra is None or s not in skus_maestra):
        return m.group(1)
    return s


def armar_fisico_vs_ns(tareas, conteos, ubicaciones, foto_wms, foto_ns, ns_ubicaciones, maestra, logistica):
    """Devuelve (por_lote, por_sku, info). Físico = último conteo de cada ubicación contada (incluye las que
    están en reconteo, con su primer conteo). Lo que el WMS tenía en ubicaciones aún sin contar va aparte
    ("WMS sin contar") para no confundirlo con un faltante. NetSuite = suma de las ubicaciones elegidas.
    UN por pallet: logística (wms_sku_logistica) > maestra (cajas por pallet × UN por caja) > el LPN más grande
    del SKU en la foto del WMS. El lote se compara por su código: "TESH 27/5/2028" de NetSuite = "TESH" del WMS
    (la fecha que trae el nombre se usa como vencimiento si no viene aparte)."""
    def k(x):
        return str(x or "").strip().upper()

    def venc(x):
        return str(x or "")[:10]

    ultima = {}
    for t in tareas:
        if t.get("estado") == "ANULADA" or not t.get("contado_en"):
            continue
        u = k(t.get("ubicacion"))
        if u not in ultima or int(t.get("ronda") or 1) > int(ultima[u].get("ronda") or 1):
            ultima[u] = t
    tareas_ok = {t["id"] for t in ultima.values()}
    contadas = set(ultima)
    fis, fis_venc, fis_nombres = {}, {}, {}
    lpn_contados = set()      # pallets contados (en cualquier ubicación)
    lpn_donde = {}            # (sku, lpn) -> {ubicación: unidades}: para avisar si el mismo LPN se contó en dos lugares
    fis_donde, sin_donde = {}, {}   # (sku, lote) -> {(ubicación, lpn): unidades}: dónde se contó / dónde falta contar
    for c in conteos:
        if c.get("tarea_id") not in tareas_ok:
            continue
        if c.get("lpn"):
            lpn_contados.add((k(c.get("sku")), k(c.get("lpn"))))
            d = lpn_donde.setdefault((k(c.get("sku")), k(c.get("lpn"))), {})
            d[k(c.get("ubicacion"))] = d.get(k(c.get("ubicacion")), 0) + int(c.get("unidades") or 0)
        lb, fl = lote_base_y_fecha(c.get("lote"))
        key = (k(c.get("sku")), lb)
        fis[key] = fis.get(key, 0) + int(c.get("unidades") or 0)
        if c.get("vencimiento") or fl:
            fis_venc.setdefault(key, set()).add(venc(c.get("vencimiento")) or fl)
        fis_nombres.setdefault(key, set()).add(k(c.get("lote")) or "S/L")
        dl = fis_donde.setdefault(key, {})
        cl = (k(c.get("ubicacion")) or "?", k(c.get("lpn")))
        dl[cl] = dl.get(cl, 0) + int(c.get("unidades") or 0)
    sin_contar, lpn_max = {}, {}
    por_lpn = {}
    for f in foto_wms:
        key = (k(f.get("sku")), lote_base_y_fecha(f.get("lote"))[0])
        # Un pallet que se movió después de la foto y se contó en otra ubicación ya está en el físico:
        # no se suma otra vez como "sin contar" en la ubicación donde estaba
        if k(f.get("ubicacion")) not in contadas and (k(f.get("sku")), k(f.get("lpn"))) not in lpn_contados:
            sin_contar[key] = sin_contar.get(key, 0) + int(f.get("unidades") or 0)
            ds = sin_donde.setdefault(key, {})
            cs = (k(f.get("ubicacion")) or "?", k(f.get("lpn")))
            ds[cs] = ds.get(cs, 0) + int(f.get("unidades") or 0)
        if f.get("lpn"):
            lk = (k(f.get("sku")), k(f.get("lpn")))
            por_lpn[lk] = por_lpn.get(lk, 0) + int(f.get("unidades") or 0)
    for (sku, _l), un in por_lpn.items():
        lpn_max[sku] = max(lpn_max.get(sku, 0), un)
    elegidas = {k(x) for x in (ns_ubicaciones or [])}
    skus_maestra = {k(m.get("sku")) for m in maestra}
    ns, ns_venc, ns_costo, ns_nombres = {}, {}, {}, {}
    for n in foto_ns:
        if elegidas and k(n.get("ubicacion_ns")) not in elegidas:
            continue
        lb, fl = lote_base_y_fecha(n.get("lote"))
        sku_ns = k(n.get("sku"))
        sku_wms = sku_fisico(sku_ns, skus_maestra)     # USA603FC (fecha corta) = USA603 en la bodega
        key = (sku_wms, lb)
        ns[key] = ns.get(key, 0) + float(n.get("cantidad") or 0)
        if n.get("vencimiento") or fl:
            ns_venc.setdefault(key, set()).add(venc(n.get("vencimiento")) or fl)
        nombre = str(n.get("lote_ns") or n.get("lote") or "").strip() or "S/L"
        ns_nombres.setdefault(key, set()).add(nombre if sku_ns == sku_wms else f"{nombre} [{sku_ns}]")
        if n.get("costo_unit") is not None:
            ns_costo[key[0]] = float(n.get("costo_unit"))
    info_m = {}
    for m in maestra:
        sku = k(m.get("sku"))
        d = info_m.setdefault(sku, {"descripcion": "", "marca": "", "caja": 1, "cajas_pallet": 0})
        if m.get("activo") is not False and m.get("descripcion") and not d["descripcion"]:
            d["descripcion"], d["marca"] = str(m.get("descripcion")), str(m.get("marca") or "").upper()
        um = k(m.get("unidad_medida"))
        if um in ("CAJA", "CAJA_MASTER") and int(m.get("multiplo") or 0) > d["caja"]:
            d["caja"] = int(m.get("multiplo") or 0)
        if int(m.get("cajas_por_pallet") or 0) > 0:
            d["cajas_pallet"] = int(m.get("cajas_por_pallet") or 0)
    pal_log = {k(x.get("sku")): int(x.get("pallet_unidades") or 0) for x in logistica if int(x.get("pallet_unidades") or 0) > 0}

    def pallet(sku):
        if pal_log.get(sku):
            return pal_log[sku], "Logística"
        d = info_m.get(sku) or {}
        if d.get("cajas_pallet") and d.get("caja"):
            return d["cajas_pallet"] * d["caja"], "Maestra"
        if lpn_max.get(sku):
            return lpn_max[sku], "LPN más grande en WMS"
        return 0, "Sin dato"

    claves = sorted(set(fis) | set(ns) | set(sin_contar))
    por_lote = []
    for sku, lote in claves:
        d = info_m.get(sku) or {}
        pu, fuente = pallet(sku)
        vf, vn = sorted(fis_venc.get((sku, lote), [])), sorted(ns_venc.get((sku, lote), []))
        por_lote.append({"SKU": sku, "Descripción": d.get("descripcion", ""), "Marca": d.get("marca", ""), "Lote": lote,
                         "Lote en NetSuite": " | ".join(sorted(ns_nombres.get((sku, lote), []))),
                         "Venc. físico": ", ".join(vf), "Venc. NetSuite": ", ".join(vn),
                         "Venc. distinto": "SÍ" if vf and vn and set(vf) != set(vn) else "",
                         "Físico UN": fis.get((sku, lote), 0), "NetSuite UN": ns.get((sku, lote), 0),
                         "WMS sin contar UN": sin_contar.get((sku, lote), 0),
                         "UN por pallet": pu, "Fuente pallet": fuente, "Costo unit.": ns_costo.get(sku),
                         "Contado en": _donde_txt(fis_donde.get((sku, lote))),
                         "Sin contar en": _donde_txt(sin_donde.get((sku, lote)))})
    agg = {}
    for r in por_lote:
        a = agg.setdefault(r["SKU"], {"SKU": r["SKU"], "Descripción": r["Descripción"], "Marca": r["Marca"], "Lotes": 0,
                                      "Físico UN": 0, "NetSuite UN": 0, "WMS sin contar UN": 0,
                                      "UN por pallet": r["UN por pallet"], "Fuente pallet": r["Fuente pallet"],
                                      "Costo unit.": r["Costo unit."]})
        a["Lotes"] += 1
        for c in ("Físico UN", "NetSuite UN", "WMS sin contar UN"):
            a[c] += r[c]
    pendientes = sum(1 for u in ubicaciones if u.get("estado") in ("PENDIENTE",) and k(u.get("ubicacion")) not in contadas)
    lpn_repetidos = [{"SKU": sku, "LPN": lpn, "Ubicaciones": ", ".join(f"{u}: {un:,}".replace(",", ".") for u, un in sorted(d.items())),
                      "UN contadas": sum(d.values())}
                     for (sku, lpn), d in sorted(lpn_donde.items()) if len([u for u in d if u]) > 1]
    info = {"contadas": len(contadas), "sin_contar": pendientes, "ubicaciones": len(ubicaciones),
            "ns_ubicaciones": sorted(elegidas), "lpn_repetidos": lpn_repetidos}
    return por_lote, list(agg.values()), info

class InventarioGeneralModulo:
    def __init__(self, page: ft.Page, tarjetas_adaptables=None, kpis_adaptables=None):
        self.page = page
        self.eventos = []
        self.evento = None
        self.tablero = {}
        self.usuarios = []
        self._vivo = False
        self._hilo = None
        self._sub = 0

        def dd(label, width=260, on_change=None):
            d = ft.Dropdown(label=label, dense=True, width=width, bgcolor=UI["input"], border_color=UI["borde"],
                            focused_border_color=UI["acento"], text_style=ft.TextStyle(size=12, color=UI["texto"]),
                            border_radius=6)
            if on_change:
                d.on_change = on_change
                d.on_select = on_change
            return d

        def tabla(cols, numericas=()):
            return ft.DataTable(columns=[ft.DataColumn(ft.Text(c, size=12, weight=ft.FontWeight.W_600, color=UI["texto"]),
                                                       numeric=i in numericas) for i, c in enumerate(cols)], rows=[])
        self._tabla = tabla
        self._dd = dd

        # ---------- encabezado común ----------
        self.dd_evento = dd("Inventario", 340, self._cambiar_evento)
        self.lbl_evento = ft.Text("", size=12, color=UI["texto_2"])
        self.btn_ocultar_pasos = ui_boton("Ocultar pasos", _ic("UNFOLD_LESS_ROUNDED", "EXPAND_LESS_ROUNDED"),
                                          lambda e: self._alternar_pasos(), "texto")
        self.btn_ocultar_pasos.visible = False
        self.encabezado = ui_tarjeta(
            ft.Row([self.dd_evento, self.lbl_evento], spacing=14, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
            titulo="Inventario en curso", icono=_ic("INVENTORY_ROUNDED", "INVENTORY_2_OUTLINED"),
            subtitulo="Bodega detenida · conteo ciego · reconteo por otro usuario ante cualquier diferencia",
            acciones=[
                self.btn_ocultar_pasos,
                ui_boton("Actualizar", ft.Icons.SYNC_ROUNDED, lambda e: self.refrescar(), "texto"),
                ui_boton("Nuevo inventario", ft.Icons.ADD_ROUNDED, self._dialogo_nuevo, "secundario"),
            ])

        # En Conteo en vivo y en Cierre basta una línea con el inventario (el selector completo queda en Preparación)
        self.lbl_inv_compacto = ft.Text("", size=13, weight=ft.FontWeight.W_700, color=UI["texto"])
        self.lbl_inv_compacto_2 = ft.Text("", size=11.5, color=UI["texto_2"])
        self.barra_inv = ft.Container(
            visible=False, padding=ft.Padding.symmetric(horizontal=14, vertical=8), border_radius=10, bgcolor=UI["card"],
            border=ft.Border.all(1, UI["borde"]),
            content=ft.Row([
                ft.Row([ft.Icon(_ic("INVENTORY_ROUNDED", "INVENTORY_2_OUTLINED"), size=18, color=UI["acento"]),
                        self.lbl_inv_compacto, self.lbl_inv_compacto_2], spacing=10, wrap=True,
                       vertical_alignment=ft.CrossAxisAlignment.CENTER),
                ft.IconButton(ft.Icons.SYNC_ROUNDED, icon_color=UI["acento"], tooltip="Actualizar", on_click=lambda e: self.refrescar()),
            ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN, vertical_alignment=ft.CrossAxisAlignment.CENTER))

        # ---------- 1. Preparación ----------
        self.lbl_pasos = ft.Column(spacing=6)
        self.btn_foto_wms = ui_boton("Fotografiar WMS", _ic("PHOTO_CAMERA_ROUNDED", "CAMERA_ALT_ROUNDED"), self._foto_wms)
        self.btn_foto_ns = ui_boton("Fotografiar NetSuite", _ic("CLOUD_DOWNLOAD_ROUNDED", "CLOUD_ROUNDED"), self._foto_ns, "secundario")
        self.btn_anular = ui_boton("Anular inventario", ft.Icons.BLOCK_ROUNDED, self._anular, "texto")
        # Evidencia del corte: cada foto se descarga en su propio Excel (no cambia aunque el stock se mueva después)
        self.btn_xls_wms = ui_boton("Descargar foto WMS (Excel)", ft.Icons.DOWNLOAD_ROUNDED,
                                    lambda e: self._excel_foto("WMS"), "texto")
        self.btn_xls_ns = ui_boton("Descargar foto NetSuite (Excel)", ft.Icons.DOWNLOAD_ROUNDED,
                                   lambda e: self._excel_foto("NS"), "texto")
        self.t_asig = tabla(["Pasillo", "Tipo", "Ubicaciones", "Pendientes", "Asignado a", "Equipo", ""], numericas=(2, 3))
        self.equipos = {}          # (pasillo, tipo) -> [usuarios] (script 163: varias personas en un pasillo)
        self.dd_asig_usuario = dd("Asignar a", 240)
        self.dd_asig_tipo = dd("Tipo", 200)
        self.dd_asig_tipo.options = [ft.DropdownOption(key="TODOS", text="Altura + Picking + Otras")] + \
            [ft.DropdownOption(key=k, text=t) for k, t in TIPOS]
        self.dd_asig_tipo.value = "TODOS"
        self.txt_asig_pasillos = ft.TextField(label="Pasillos (ej. A, B, C)", dense=True, width=220, bgcolor=UI["input"],
                                              border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]))
        self.col_previo = ft.Column(spacing=6)
        self.lbl_previo = ft.Text("", size=11, color=UI["texto_2"])
        self._previo = {}
        self.card_previo = ui_tarjeta(ft.Column([
            ft.Text("Conviene resolver esta lista antes de la foto (no la bloquea). Si aparecen pallets que nunca se registraron "
                    "en el WMS, se cuentan y quedan como hallazgo. Esta revisión se oculta después de la foto.",
                    size=11.5, color=UI["texto_2"]),
            self.col_previo,
            ft.Row([ui_boton("Revisar de nuevo", ft.Icons.SYNC_ROUNDED, lambda e: self._revisar_previo(), "secundario"),
                    ui_boton("Descargar detalle (Excel)", ft.Icons.DOWNLOAD_ROUNDED, lambda e: self._excel_previo(), "texto"),
                    self.lbl_previo], spacing=10, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
        ], spacing=10), titulo="¿Listo para fotografiar el WMS?",
            subtitulo="Lo que no está en una ubicación registrada o sigue en proceso no entra en la foto y después aparece como diferencia",
            icono=_ic("FACT_CHECK_ROUNDED", "CHECKLIST_ROUNDED"))

        # ---------- 2. Avance en vivo ----------
        self.k_avance, self.k_pend, self.k_recont, self.k_dif = (ft.Text("—") for _ in range(4))
        self.d_avance, self.d_pend, self.d_recont, self.d_dif = (ft.Text("", size=11, color=UI["texto_2"]) for _ in range(4))
        self.barra = ft.ProgressBar(value=0, color=UI["acento"], bgcolor=UI["card_alt"], height=10, border_radius=5)
        self.lbl_alerta = ft.Text("", size=12, color=UI["alerta"], weight=ft.FontWeight.W_600, visible=False)
        self.sw_vivo = ft.Switch(value=True, active_color=UI["acento"])
        self.sw_vivo.on_change = lambda e: self._set_vivo(bool(self.sw_vivo.value))
        self.lbl_hora = ft.Text("", size=11, color=UI["texto_2"])
        self.t_usr = tabla(["Usuario", "Pasillos", "Asignadas", "Contadas", "Faltan", "Avance", "Reconteos", "Con diferencia",
                            "Vacías", "Ritmo (ubic/h)", "Último conteo"], numericas=(2, 3, 4, 6, 7, 8, 9))
        self.t_pas = tabla(["Pasillo", "Tipo", "Asignado", "Total", "Faltan", "En reconteo", "OK", "Diferencia", "Avance"],
                           numericas=(3, 4, 5, 6, 7))
        # Reconteos agrupados por pasillo: se asigna el pasillo completo a una persona (antes, una fila por ubicación)
        self.t_recont = tabla(["Pasillo", "Ubicaciones en reconteo", "Ronda", "Ya contaron", "Asignado a", ""], numericas=(1,))
        self.t_ult = tabla(["ID conteo", "Hora", "Ubicación", "Tipo", "Ronda", "Usuario", "Sistema UN", "Físico UN", "Dif.",
                            "Hallazgos", "Resultado", ""], numericas=(4, 6, 7, 8, 9))
        self.t_desemp = tabla(["Contador", "Contadas", "Reconteos hechos", "Evaluadas", "Coinciden con el final", "Exactitud",
                               "Fueron a reconteo", "Hallazgos", "Ritmo (ubic/h)", "Primer conteo", "Último conteo"],
                              numericas=(1, 2, 3, 4, 5, 6, 7, 8))
        self.lbl_desemp = ft.Text("", size=11, color=UI["texto_2"])
        self.txt_rec_ubic = ft.TextField(label="Ubicación (ej. A-01-02)", dense=True, width=220, bgcolor=UI["input"],
                                         border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]),
                                         on_submit=lambda e: self._dialogo_reconteo(self.txt_rec_ubic.value))
        # Ubicación que no estaba registrada (script 103): se agrega al inventario y se cuenta
        self.txt_nueva_ubic = ft.TextField(label="Ubicación nueva", hint_text="ZONA-ARENA-1", dense=True, width=220, bgcolor=UI["input"],
                                           border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]),
                                           on_submit=lambda e: self._agregar_ubicacion())
        self.dd_nueva_tipo = dd("Cómo se cuenta", 230)
        self.dd_nueva_tipo.options = [ft.DropdownOption(key="", text="Según el código")] + \
            [ft.DropdownOption(key=k, text=t) for k, t in TIPOS]
        self.dd_nueva_tipo.value = ""
        self.dd_nueva_usr = dd("Asignar a", 220)
        self.t_agregadas = tabla(["Ubicación", "Tipo", "Agregada por", "Hora", "Asignado a", "Estado", "Físico UN", "Nueva en el WMS"],
                                 numericas=(6,))
        # ---------- 3. Conciliación y cierre ----------
        self.k_exact_ubic, self.k_exact_wms, self.k_exact_ns, self.k_valor = (ft.Text("—") for _ in range(4))
        self.d_exact_ubic, self.d_exact_wms, self.d_exact_ns, self.d_valor = (ft.Text("", size=11, color=UI["texto_2"]) for _ in range(4))
        self.dd_filtro_conc = dd("Mostrar", 240, lambda e: self._pintar_conciliacion())
        self.dd_filtro_conc.options = [ft.DropdownOption(key=k, text=t) for k, t in (
            ("DIF", "Solo con diferencia"), ("TODO", "Todo"), ("AJUSTAR SOLO WMS", "Ajustar solo WMS"),
            ("AJUSTAR SOLO NETSUITE", "Ajustar solo NetSuite"), ("AJUSTAR WMS Y NETSUITE", "Ajustar WMS y NetSuite"))]
        self.dd_filtro_conc.options.insert(1, ft.DropdownOption(key="SOLO_LOTE", text="Cuadra la cantidad, cambia el lote"))
        self.dd_filtro_conc.value = "DIF"
        # Por SKU (solo cantidades): suma todos los lotes. Muestra si la diferencia es real o solo de lote.
        self.t_conc_sku = tabla(["SKU", "Descripción", "Lotes", "Físico", "WMS", "NetSuite", "Dif. WMS", "Dif. NetSuite",
                                 "Valor dif. NS", "Clasificación", ""], numericas=(2, 3, 4, 5, 6, 7, 8))
        self._skus_conc = []
        self.txt_buscar_conc = ft.TextField(label="Buscar", hint_text="SKU o descripción", dense=True, width=240, bgcolor=UI["input"],
                                            border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]),
                                            prefix_icon=ft.Icons.SEARCH_ROUNDED, on_change=lambda e: self._pintar_conciliacion())
        self.t_conc = tabla(["SKU", "Descripción", "Lote", "Físico", "WMS", "NetSuite", "Dif. WMS", "Dif. NetSuite",
                             "Valor dif. NS", "Clasificación"], numericas=(3, 4, 5, 6, 7, 8))
        self.t_ubic_dif = tabla(["Ubicación", "Tipo", "ID conteo final", "Rondas", "Sistema UN", "Físico UN", "Dif."],
                                numericas=(3, 4, 5, 6))
        self.btn_ajustar = ui_boton("Aplicar ajustes al WMS", _ic("PUBLISHED_WITH_CHANGES_ROUNDED", "SYNC_ALT_ROUNDED"), self._aplicar_ajustes, "peligro")
        self.btn_cerrar = ui_boton("Cerrar inventario", ft.Icons.LOCK_OUTLINE_ROUNDED, self._cerrar, "secundario")
        self.conciliacion = {}

        # ==================================================================
        # 3 pantallas (antes 8): 1) Preparación · 2) Conteo en vivo · 3) Cierre y diferencias.
        # Dentro de cada pantalla, lo secundario va en pestañas: se ve una tabla a la vez.
        # ==================================================================
        # ---------- 1. Preparación: revisión previa + pasos + asignación ----------
        self._ver_pasos = False          # después de las fotos los pasos se ocultan; «Ver pasos y fotos» los muestra
        self.card_pasos = ui_tarjeta(ft.Column([
                self.lbl_pasos,
                # Las dos fotos a la vista; descargas y anular en «Más» (respetan el mismo habilitado de antes)
                ft.Row([self.btn_foto_wms, self.btn_foto_ns,
                        ui_menu("Más", _ic("MORE_HORIZ_ROUNDED", "MORE_HORIZ"), [
                            ("Descargar foto WMS (Excel)", ft.Icons.DOWNLOAD_ROUNDED, self._desde_menu(self.btn_xls_wms)),
                            ("Descargar foto NetSuite (Excel)", ft.Icons.DOWNLOAD_ROUNDED, self._desde_menu(self.btn_xls_ns)),
                            None,
                            ("Anular inventario", ft.Icons.BLOCK_ROUNDED, self._desde_menu(self.btn_anular), True),
                        ])],
                       spacing=10, wrap=True, run_spacing=8),
            ], spacing=12), titulo="Pasos", icono=_ic("CHECKLIST_ROUNDED", "LIST_ALT_ROUNDED"),
                subtitulo="Procesar pendientes y detener la bodega → fotografiar WMS y NetSuite → asignar pasillos → contar")
        self.btn_ver_pasos = ui_boton("Ver pasos y fotos", _ic("CHECKLIST_ROUNDED", "LIST_ALT_ROUNDED"),
                                      lambda e: self._alternar_pasos(), "texto")
        self.barra_inv.content.controls.insert(1, self.btn_ver_pasos)
        self.vista_prep = ft.Column([
            self.card_previo,
            self.card_pasos,
            ui_tarjeta(ft.Column([
                ft.Row([self.txt_asig_pasillos, self.dd_asig_tipo, self.dd_asig_usuario,
                        ui_boton("Asignar", ft.Icons.PERSON_ADD_ALT_1_ROUNDED, self._asignar_masivo)], spacing=10, wrap=True),
                ui_tabla(self.t_asig, 380, encabezado_fijo=True),
            ], spacing=12), titulo="Asignación por pasillo", icono=_ic("ASSIGNMENT_IND_ROUNDED", "PERSON_ROUNDED"),
                subtitulo="Un asignado por pasillo y tipo; con «Equipo» lo cuentan varias personas (quien abre una ubicación la toma). Se puede reasignar durante el conteo."),
        ], spacing=12)

        # ---------- 2. Conteo en vivo: indicadores + reconteos (lo que pide acción) + una tabla a la vez ----------
        self.card_reconteos = ui_tarjeta(ft.Column([
            ft.Row([ui_boton("Elegir ubicaciones para reconteo", _ic("CHECKLIST_ROUNDED", "PLAYLIST_ADD_CHECK_ROUNDED"),
                             lambda e: self._dialogo_elegir_reconteo(), "primario"),
                    self.txt_rec_ubic,
                    ui_boton("Mandar a reconteo", _ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"),
                             lambda e: self._dialogo_reconteo(self.txt_rec_ubic.value), "secundario")],
                   spacing=10, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
            # Sin alto fijo: crece con los reconteos pendientes (normalmente pocos) y no deja espacio vacío
            ft.Container(content=ft.Row([self.t_recont], scroll=ft.ScrollMode.AUTO), border=ft.Border.all(1, UI["borde"]),
                         border_radius=8, clip_behavior=ft.ClipBehavior.HARD_EDGE),
        ], spacing=10), titulo="Reconteos",
            subtitulo="Recuenta otro usuario, ojalá uno que esté terminando. Para ubicaciones ya contadas use «Elegir ubicaciones».",
            icono=_ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"))
        self._det_vivo = {
            "USR": ("Por contador", _ic("GROUPS_ROUNDED", "PEOPLE_ROUNDED"), ui_tabla(self.t_usr, 380, encabezado_fijo=True)),
            "PAS": ("Por pasillo", _ic("VIEW_COLUMN_OUTLINED", "GRID_VIEW_ROUNDED"), ui_tabla(self.t_pas, 380, encabezado_fijo=True)),
            "ULT": ("Últimos conteos", _ic("TABLE_ROWS_ROUNDED", "LIST_ROUNDED"), ft.Column([
                ft.Text("Últimos 300 conteos. Clic en una fila para ver el sistema vs cada conteo.", size=11, color=UI["texto_2"]),
                ui_tabla(self.t_ult, 420, encabezado_fijo=True)], spacing=8)),
            "AGR": ("Ubicaciones nuevas", _ic("ADD_LOCATION_ALT_OUTLINED", "ADD_LOCATION_ROUNDED", "PLACE_ROUNDED"), ft.Column([
                ft.Text("Ubicaciones que no estaban registradas: las agregan los contadores desde el celular o usted aquí. "
                        "Lo que se cuente en ellas va a reconteo.", size=11, color=UI["texto_2"]),
                ft.Row([self.txt_nueva_ubic, self.dd_nueva_tipo, self.dd_nueva_usr,
                        ui_boton("Agregar al inventario", ft.Icons.ADD_LOCATION_ALT_OUTLINED, lambda e: self._agregar_ubicacion(), "secundario")],
                       spacing=10, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
                ui_tabla(self.t_agregadas, 320, encabezado_fijo=True)], spacing=10)),
        }
        self.fila_det_vivo = ft.Row(spacing=8, wrap=True, run_spacing=8)
        self.panel_det_vivo = ft.Container()
        self.vista_vivo = ft.Column([
            ft.Row([self.sw_vivo, ft.Text("En vivo (cada 10 s)", size=12, color=UI["texto"]), self.lbl_hora],
                   spacing=12, vertical_alignment=ft.CrossAxisAlignment.CENTER),
            self.lbl_alerta,
            ft.ResponsiveRow([
                ui_kpi(self.k_avance, "Avance del inventario", _ic("DONUT_LARGE_ROUNDED", "PIE_CHART_OUTLINE"), UI["acento"], self.d_avance),
                ui_kpi(self.k_pend, "Ubicaciones por contar", _ic("PENDING_ACTIONS_ROUNDED", "HOURGLASS_EMPTY_ROUNDED"), UI["texto_2"], self.d_pend),
                ui_kpi(self.k_recont, "En reconteo", _ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), UI["alerta"], self.d_recont),
                ui_kpi(self.k_dif, "Diferencias confirmadas", _ic("REPORT_GMAILERRORRED_ROUNDED", "ERROR_OUTLINE_ROUNDED"), UI["peligro"], self.d_dif),
            ], spacing=12, run_spacing=12),
            self.barra,
            self.card_reconteos,
            ui_tarjeta(ft.Column([self.fila_det_vivo, self.panel_det_vivo], spacing=12), titulo="Detalle",
                       icono=_ic("TABLE_ROWS_ROUNDED", "LIST_ROUNDED")),
        ], spacing=12)
        self._ver_det_vivo("USR", actualizar=False)

        # ---------- 3. Cierre y diferencias ----------
        self._det_conc = {
            "CANT": ("Por SKU (cantidades)", _ic("NUMBERS_ROUNDED", "FUNCTIONS_ROUNDED", "COMPARE_ARROWS_ROUNDED"), ft.Column([
                ft.Text("Total por SKU, todos los lotes sumados: muestra si falta o sobra producto de verdad. "
                        "«Cuadra, cambia el lote» = la cantidad está bien y solo hay que corregir el lote.", size=11, color=UI["texto_2"]),
                ft.Row([ui_boton("Mandar a reconteo por diferencia vs NetSuite", _ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"),
                                 lambda e: self._dialogo_reconteo_ns(), "secundario",
                                 tooltip="Todas las ubicaciones de los SKU que superan el umbral van a reconteo (sin asignar)")],
                       wrap=True),
                ui_tabla(self.t_conc_sku, 460, encabezado_fijo=True)], spacing=8)),
            "SKU": ("Por SKU y lote", _ic("COMPARE_ARROWS_ROUNDED", "COMPARE_ROUNDED"), ft.Column([
                ft.Text("Detalle por lote: es lo que se ajusta en el WMS y en NetSuite (CSV).", size=11, color=UI["texto_2"]),
                ui_tabla(self.t_conc, 460, encabezado_fijo=True)], spacing=8)),
            "UBI": ("Ubicaciones con diferencia", _ic("PLACE_ROUNDED", "LOCATION_ON_OUTLINED"), ft.Column([
                ft.Text("Diferencias confirmadas. Clic en una fila para ver cada conteo.", size=11, color=UI["texto_2"]),
                ui_tabla(self.t_ubic_dif, 460, encabezado_fijo=True)], spacing=8)),
        }
        self._det_conc["DES"] = ("Desempeño", _ic("MILITARY_TECH_ROUNDED", "LEADERBOARD_ROUNDED", "INSIGHTS_ROUNDED"), ft.Column([
                ft.Row([ui_boton("Calcular desempeño", _ic("INSIGHTS_ROUNDED", "QUERY_STATS_ROUNDED"),
                                 lambda e: self._pintar_desempeno(), "secundario"), self.lbl_desemp],
                       spacing=10, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
                ft.Text("Exactitud: de sus ubicaciones ya cerradas, en cuántas su conteo coincidió con el resultado final.",
                        size=11, color=UI["texto_2"]),
                ui_tabla(self.t_desemp, 380, encabezado_fijo=True)], spacing=8))
        self.fila_det_conc = ft.Row(spacing=8, wrap=True, run_spacing=8)
        self.panel_det_conc = ft.Container()
        # Cierre: solo lo que el usuario necesita (avance, siguiente paso y acciones).
        # Los indicadores y tablas de diferencias quedan en «Ver análisis completo» (pantalla aparte).
        self.lbl_cierre_estado = ft.Text("", size=13, weight=ft.FontWeight.W_600, color=UI["texto"])
        self.barra_cierre = ft.ProgressBar(value=0, color=UI["acento"], bgcolor=UI["card_alt"], height=8, border_radius=4)
        self.lbl_cierre_siguiente = ft.Text("", size=12, color=UI["texto_2"])
        self.vista_conc = ft.Column([
            ui_tarjeta(ft.Column([
                # Las dos acciones del cierre a la vista; los 5 informes en un solo menú
                ft.Row([self.btn_ajustar, self.btn_cerrar,
                        ui_menu("Informes", _ic("DESCRIPTION_OUTLINED", "DOWNLOAD_ROUNDED"), [
                            ("Reporte de diferencias (Excel)", _ic("SUMMARIZE_ROUNDED", "ASSESSMENT_ROUNDED", "DOWNLOAD_ROUNDED"),
                             self._excel_diferencias),
                            ("Excel completo", ft.Icons.DOWNLOAD_ROUNDED, self._excel),
                            ("Físico vs NetSuite (Excel)", _ic("COMPARE_ARROWS_ROUNDED", "DOWNLOAD_ROUNDED"), self._excel_fisico_vs_ns),
                            ("Acta de cierre (PDF)", _ic("PICTURE_AS_PDF_ROUNDED", "PICTURE_AS_PDF_OUTLINED"), self._acta_pdf),
                            None,
                            ("Ajuste NetSuite (CSV)", _ic("UPLOAD_FILE_ROUNDED", "FILE_UPLOAD_ROUNDED"), self._csv_netsuite),
                        ], tooltip="Diferencias, Excel completo, físico vs NetSuite, acta PDF y CSV de ajuste"),
                        ui_boton("Ver análisis completo", _ic("INSIGHTS_ROUNDED", "QUERY_STATS_ROUNDED"),
                                 lambda e: self._ver_analisis(True), "secundario",
                                 tooltip="Exactitud, diferencias por SKU, lote y ubicación, y desempeño de los contadores")],
                       spacing=10, wrap=True, run_spacing=8),
                self.lbl_cierre_estado,
                self.barra_cierre,
                self.lbl_cierre_siguiente,
            ], spacing=10), titulo="Cierre", icono=_ic("TASK_ALT_ROUNDED", "DONE_ALL_ROUNDED"),
                subtitulo="Ubicaciones cerradas → aplicar ajustes al WMS → cargar el CSV en NetSuite → cerrar"),
        ], spacing=12)
        self.vista_analisis = ft.Column([
            ft.Row([ui_boton("Volver al cierre", ft.Icons.ARROW_BACK_ROUNDED, lambda e: self._ver_analisis(False), "secundario"),
                    ft.Text("Análisis completo del inventario", size=15, weight=ft.FontWeight.W_700, color=UI["texto"])],
                   spacing=12, vertical_alignment=ft.CrossAxisAlignment.CENTER),
            ft.ResponsiveRow([
                ui_kpi(self.k_exact_ubic, "Exactitud de ubicaciones (IRA)", _ic("GPS_FIXED_ROUNDED", "MY_LOCATION_ROUNDED"), UI["acento"], self.d_exact_ubic),
                ui_kpi(self.k_exact_wms, "Exactitud SKU-lote WMS", _ic("WAREHOUSE_OUTLINED", "WAREHOUSE_ROUNDED"), UI["acento"], self.d_exact_wms),
                ui_kpi(self.k_exact_ns, "Exactitud SKU-lote NetSuite", _ic("CLOUD_ROUNDED", "CLOUD_OUTLINED"), UI["acento"], self.d_exact_ns),
                ui_kpi(self.k_valor, "Diferencia NetSuite valorizada", _ic("ATTACH_MONEY_ROUNDED", "PAID_OUTLINED"), UI["alerta"], self.d_valor),
            ], spacing=12, run_spacing=12),
            ui_tarjeta(ft.Column([self.fila_det_conc,
                                  ft.Row([self.dd_filtro_conc, self.txt_buscar_conc,
                                          ft.Text("Físico vs WMS vs NetSuite", size=11, color=UI["texto_2"])],
                                         spacing=12, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
                                  self.panel_det_conc], spacing=12), titulo="Diferencias y desempeño",
                       icono=_ic("COMPARE_ARROWS_ROUNDED", "COMPARE_ROUNDED")),
        ], spacing=12)
        self._ver_det_conc("CANT", actualizar=False)

        self.contenedor = ft.Container(content=self.vista_prep)
        self.vista = ft.Container(
            padding=ft.Padding.only(left=16, top=14, right=16, bottom=16), bgcolor=UI["bg"], expand=True,
            content=ft.Column([self.encabezado, self.barra_inv, self.contenedor], spacing=12, scroll=ft.ScrollMode.AUTO, expand=True))

    # ==================================================================
    # utilidades
    # ==================================================================
    def _bodega(self) -> str:
        return obtener_bodega_activa(self.page)

    def _usuario(self) -> str:
        return str(getattr(self.page, "usuario_actual", None) or "PC")

    def _rpc(self, nombre, params):
        # Hasta 2 reintentos si la conexión falló antes de llegar a Supabase (Errno 11 y similares)
        for intento in range(3):
            try:
                return supabase.rpc(nombre, params).execute().data
            except Exception as ex:
                if intento < 2 and es_error_transitorio(ex):
                    time.sleep(0.5 * (intento + 1))
                    continue
                raise

    def _notificar(self, texto, color="#0284C7"):
        notificar_global(self.page, texto, color)

    def _desde_menu(self, btn):
        """Opción de menú que respeta el habilitado del botón original (mismas reglas que antes)."""
        def _clic(e=None):
            if btn.disabled:
                self._notificar(btn.tooltip or "No disponible en este estado del inventario.", "#B45309")
                return
            btn.on_click(e)
        return _clic

    def _update(self):
        try:
            self.page.update()
        except Exception:
            pass

    def _cerrar_dialogo(self, e=None):
        # Los avisos (SnackBar) también quedan en la pila de diálogos de Flet: si se mostró un aviso con el
        # diálogo abierto, pop_dialog() cerraba el aviso y el diálogo quedaba pegado. Se cierra el diálogo de arriba.
        try:
            pila = getattr(self.page, "_dialogs", None)
            if pila is None:
                self.page.pop_dialog()
                return
            dlg = next((d for d in reversed(pila.controls) if d.open and not isinstance(d, ft.SnackBar)), None)
            if dlg is not None:
                dlg.open = False
                dlg.update()
        except Exception:
            pass

    def _confirmar(self, titulo, texto, al_aceptar, etiqueta="Aceptar", tipo="primario"):
        def ok(e):
            self._cerrar_dialogo()
            al_aceptar()
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=ft.Text(titulo, size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=480, content=ft.Text(texto, size=13, color=UI["texto_2"])),
            actions=[ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton(etiqueta, None, ok, tipo)],
            actions_alignment=ft.MainAxisAlignment.END))

    # Orden fijo para paginar: sin él, Postgres puede devolver las páginas en distinto orden y
    # algunas filas salen repetidas y otras no salen (pasó en la foto de NetSuite del INV-2026-08).
    _ORDEN_PAGINAS = {
        "wms_invgen_foto_ns": ("id",), "wms_invgen_foto_wms": ("id",), "wms_invgen_tareas": ("id",),
        "wms_invgen_conteos": ("id",), "wms_invgen_ubicaciones": ("ubicacion",),
        "maestra_sku": ("sku", "codigo_barras", "unidad_medida"), "wms_usuarios": ("usuario",),
        "bodega_inventario_ubicacion": ("id",), "bodega_ubicaciones": ("codigo_ubicacion",),
        "wms_sku_logistica": ("sku",),
    }

    def _todo(self, tabla, columnas="*", **filtros):
        """Lee una tabla completa paginando de a 1000 filas (límite de Supabase), con orden fijo."""
        filas, desde = [], 0
        while True:
            q = supabase.table(tabla).select(columnas)
            for k, v in filtros.items():
                q = q.eq(k, v)
            for col in self._ORDEN_PAGINAS.get(tabla, ()):
                q = q.order(col)
            for intento in range(3):
                try:
                    lote = list(q.range(desde, desde + 999).execute().data or [])
                    break
                except Exception as ex:
                    if intento < 2 and es_error_transitorio(ex):
                        time.sleep(0.5 * (intento + 1))
                        continue
                    raise
            filas.extend(lote)
            if len(lote) < 1000:
                return filas
            desde += 1000

    @property
    def _ev_id(self):
        return (self.evento or {}).get("id")

    def _cargar_usuarios(self):
        """Solo los usuarios de la bodega del inventario: en Santiago no aparecen los de Perú y al revés.
        Los de bodega «Ambas/Todas» aparecen en todas. Sin bodega = Bodega Santiago (como en el login)."""
        bod = _bodega_norm((self.evento or {}).get("bodega") or self._bodega())
        try:
            todos = [u for u in self._todo("wms_usuarios", "usuario,nombre_completo,rol,activo,bodega") if u.get("activo") is not False]
        except Exception:
            try:
                todos = [u for u in self._todo("wms_usuarios", "usuario,nombre_completo,rol,activo") if u.get("activo") is not False]
            except Exception:
                todos = []

        def de_la_bodega(u):
            b = _bodega_norm(u.get("bodega") or "Bodega Santiago")
            return b == bod or "AMBAS" in b or "TODAS" in b
        self.usuarios = [u for u in todos if de_la_bodega(u)] if any("bodega" in u for u in todos) else todos
        return self.usuarios

    def _ajustar_encabezado(self):
        """Preparación: con las dos fotos hechas, se ocultan el selector grande y los pasos; arriba queda una línea con el
        número de inventario y abajo solo la asignación por pasillo. «Ver pasos y fotos» los vuelve a mostrar."""
        ev = self.evento or {}
        listo = bool(ev.get("foto_wms_en")) and bool(ev.get("foto_ns_en"))
        prep = self._sub == 0
        self.encabezado.visible = prep and (not listo or self._ver_pasos)
        self.barra_inv.visible = (not prep) or (listo and not self._ver_pasos)
        self.card_pasos.visible = (not listo) or self._ver_pasos
        self.btn_ver_pasos.visible = prep and listo
        self.btn_ocultar_pasos.visible = prep and listo and self._ver_pasos

    def _alternar_pasos(self):
        self._ver_pasos = not self._ver_pasos
        self._ajustar_encabezado()
        self._update()

    def _ver_analisis(self, ver: bool):
        """Cierre ↔ análisis completo (indicadores, diferencias y desempeño) en la misma pestaña."""
        self.contenedor.content = self.vista_analisis if ver else self.vista_conc
        self._update()

    # ==================================================================
    # navegación
    # ==================================================================
    # sub-módulo → grupo de datos: 0 preparación · 1 conteo en vivo · 2 cierre y diferencias
    GRUPO_SUB = (0, 1, 2)

    @property
    def _grupo(self) -> int:
        return self.GRUPO_SUB[self._sub] if 0 <= self._sub < len(self.GRUPO_SUB) else 0

    def sel_sub(self, idx: int):
        self._sub = idx if 0 <= idx < len(self.GRUPO_SUB) else 0
        self.contenedor.content = [self.vista_prep, self.vista_vivo, self.vista_conc][self._sub]
        self.refrescar()
        self._set_vivo(self._grupo == 1 and bool(self.sw_vivo.value))

    def _pestanas(self, fila, opciones, actual, al_elegir):
        fila.controls = [ui_boton(texto, icono, lambda e, k=k: al_elegir(k), "primario" if k == actual else "secundario")
                         for k, (texto, icono, _) in opciones.items()]

    def _ver_det_vivo(self, clave, actualizar=True):
        self._pestanas(self.fila_det_vivo, self._det_vivo, clave, self._ver_det_vivo)
        self.panel_det_vivo.content = self._det_vivo[clave][2]
        if actualizar:
            self._update()

    def _ver_det_conc(self, clave, actualizar=True):
        self._pestanas(self.fila_det_conc, self._det_conc, clave, self._ver_det_conc)
        self.panel_det_conc.content = self._det_conc[clave][2]
        if actualizar:
            self._update()

    def refrescar(self, e=None):
        self._cargar_eventos()
        if self._grupo == 0:
            self._cargar_preparacion()
        elif self._grupo == 1:
            self._cargar_tablero()
        else:
            self._cargar_conciliacion()
        self._ajustar_encabezado()
        self._update()

    def _set_vivo(self, activo: bool):
        self._vivo = activo
        if activo and (self._hilo is None or not self._hilo.is_alive()):
            def bucle():
                while self._vivo:
                    time.sleep(10)
                    if not self._vivo:
                        break
                    if self._grupo != 1 or self.contenedor.content is not self.vista_vivo:
                        continue
                    try:
                        self._cargar_tablero(silencioso=True)
                        self.page.update()
                    except Exception as ex:
                        if es_sesion_cerrada(ex):      # se cerró la pestaña: este hilo termina
                            self._vivo = False
                            break
            self._hilo = threading.Thread(target=bucle, daemon=True)
            self._hilo.start()

    # ==================================================================
    # eventos
    # ==================================================================
    def _cargar_eventos(self):
        try:
            self.eventos = list(self._rpc("wms_invgen_eventos_lista", {"p_bodega": self._bodega()}) or [])
        except Exception as ex:
            self._notificar(f"No se pudo leer los inventarios: {_error(ex)}", "#B91C1C")
            self.eventos = []
        ids = [e["id"] for e in self.eventos]
        actual = self._ev_id
        if actual not in ids:
            activos = [e for e in self.eventos if e.get("estado") in ("PREPARACION", "CONTEO")]
            actual = (activos or self.eventos or [{}])[0].get("id")
        self.evento = next((e for e in self.eventos if e["id"] == actual), None)
        self.dd_evento.options = [ft.DropdownOption(key=str(e["id"]),
                                                    text=f"{e['codigo']} · {e.get('nombre') or ''} · {e['estado']}")
                                  for e in self.eventos]
        self.dd_evento.value = str(actual) if actual else None
        ev = self.evento or {}
        if ev:
            partes = [f"Estado: {ev.get('estado')}"]
            if ev.get("foto_wms_en"):
                partes.append(f"Foto WMS {_fh(ev['foto_wms_en'])}")
            if ev.get("foto_ns_en"):
                partes.append(f"Foto NetSuite {_fh(ev['foto_ns_en'])}")
            self.lbl_evento.value = " · ".join(partes)
            self.lbl_inv_compacto.value = f"{ev.get('codigo') or ''} · {ev.get('nombre') or ''}"
            self.lbl_inv_compacto_2.value = " · ".join(partes)
        else:
            self.lbl_evento.value = "No hay inventarios. Cree uno con «Nuevo inventario»."
            self.lbl_inv_compacto.value = "Sin inventario"
            self.lbl_inv_compacto_2.value = "Créelo en Preparación"

    def _cambiar_evento(self, e=None):
        try:
            eid = int(self.dd_evento.value)
        except (TypeError, ValueError):
            return
        self.evento = next((x for x in self.eventos if x["id"] == eid), None)
        self.refrescar()

    def _dialogo_nuevo(self, e=None):
        meses = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre",
                 "noviembre", "diciembre"]
        hoy = datetime.now()
        txt = ft.TextField(label="Nombre (opcional)", value=f"Inventario general {meses[hoy.month - 1]} {hoy.year}",
                           dense=True, width=420, bgcolor=UI["input"], border_color=UI["borde"],
                           text_style=ft.TextStyle(size=12, color=UI["texto"]))

        def crear(ev):
            try:
                r = self._rpc("wms_invgen_crear", {"p_bodega": self._bodega(), "p_nombre": txt.value, "p_usuario": self._usuario()})
                self._cerrar_dialogo()
                self.evento = r
                self._notificar(f"Inventario {r.get('codigo')} creado. Siguiente paso: asignar pasillos y fotografiar.", "#047857")
                self.sel_sub(0)
            except Exception as ex:
                self._notificar(f"No se pudo crear: {_error(ex)}", "#B91C1C")
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=ft.Text("Nuevo inventario general", size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=460, content=ft.Column([
                ft.Text(f"Bodega: {self._bodega()}. Solo puede haber uno abierto por bodega.", size=12, color=UI["texto_2"]), txt],
                tight=True, spacing=10)),
            actions=[ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton("Crear", ft.Icons.ADD_ROUNDED, crear)],
            actions_alignment=ft.MainAxisAlignment.END))

    def _anular(self, e=None):
        if not self._ev_id:
            return

        def hacer():
            try:
                self._rpc("wms_invgen_anular", {"p_evento": self._ev_id, "p_usuario": self._usuario()})
                self._notificar("Inventario anulado. El stock del WMS no se modificó.", "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se pudo anular: {_error(ex)}", "#B91C1C")
        self._confirmar("Anular inventario", "Se descarta este inventario (fotos, asignaciones y conteos). El stock no cambia.",
                        hacer, "Anular", "peligro")

    # ==================================================================
    # 1. preparación
    # ==================================================================
    def _cargar_preparacion(self):
        ev = self.evento or {}
        # La revisión previa solo sirve antes de la foto del WMS: después se oculta (menos información en pantalla)
        self.card_previo.visible = not ev.get("foto_wms_en")
        if self._sub == 0 and self.card_previo.visible:
            self._revisar_previo(actualizar=False)
        abierto = ev.get("estado") in ("PREPARACION", "CONTEO")
        hay_conteos = False
        self.tablero = {}
        if self._ev_id:
            try:
                self.tablero = dict(self._rpc("wms_invgen_tablero", {"p_evento": self._ev_id}) or {})
                hay_conteos = any(u.get("contadas") for u in self.tablero.get("usuarios") or [])
            except Exception as ex:
                self._notificar(f"No se pudo leer el avance: {_error(ex)}", "#B91C1C")
        self._cargar_usuarios()
        self.dd_asig_usuario.options = [ft.DropdownOption(key="", text="— Quitar asignación —")] + [
            ft.DropdownOption(key=str(u["usuario"]).upper(), text=f"{u['usuario']} · {u.get('nombre_completo') or ''}")
            for u in sorted(self.usuarios, key=lambda x: str(x.get("usuario") or ""))]

        def paso(ok, texto):
            return ft.Row([ft.Icon(ft.Icons.CHECK_CIRCLE_ROUNDED if ok else ft.Icons.RADIO_BUTTON_UNCHECKED_ROUNDED,
                                   size=18, color=UI["exito"] if ok else UI["texto_3"]),
                           ft.Text(texto, size=12.5, color=UI["texto"] if ok else UI["texto_2"])], spacing=8)
        res = self.tablero.get("resumen") or {}
        self.lbl_pasos.controls = [
            paso(bool(ev), f"Inventario creado: {ev.get('codigo', '—')}"),
            paso(bool(ev.get("foto_wms_en")), "Foto del WMS (congela el stock y crea un ID de conteo por ubicación)"
                 + (f" · {_n(res.get('ubicaciones'))} ubicaciones" if ev.get("foto_wms_en") else "")),
            paso(bool(ev.get("foto_ns_en")), "Foto de NetSuite (saldo por SKU y lote)"),
            paso(bool(ev.get("foto_wms_en")) and not res.get("sin_asignar"),
                 "Pasillos asignados" + (f" · faltan {_n(res.get('sin_asignar'))} ubicaciones por asignar" if res.get("sin_asignar") else "")),
        ]
        self.btn_foto_wms.disabled = not abierto or hay_conteos
        self.btn_foto_wms.tooltip = "Ya hay conteos: la foto no se puede repetir" if hay_conteos else None
        self.btn_foto_ns.disabled = not abierto
        self.btn_anular.disabled = not abierto
        self.btn_xls_wms.disabled = not ev.get("foto_wms_en")
        self.btn_xls_wms.tooltip = None if ev.get("foto_wms_en") else "Primero fotografíe el WMS"
        self.btn_xls_ns.disabled = not ev.get("foto_ns_en")
        self.btn_xls_ns.tooltip = None if ev.get("foto_ns_en") else "Primero fotografíe NetSuite"

        self.equipos = {}
        if self._ev_id:
            try:   # script 163; sin él la columna Equipo queda vacía y el resto funciona igual
                for q in self._rpc("wms_invgen_equipo_lista", {"p_evento": self._ev_id}) or []:
                    self.equipos[(q.get("pasillo"), q.get("tipo"))] = list(q.get("usuarios") or [])
            except Exception:
                self.equipos = None
        self.t_asig.rows = []
        for p in self.tablero.get("pasillos") or []:
            pas, tipo = p.get("pasillo"), p.get("tipo")
            asig = str(p.get("asignado") or "").upper()
            ops = self.dd_asig_usuario.options
            if asig and not any(o.key == asig for o in ops):
                ops = ops + [ft.DropdownOption(key=asig, text=f"{asig} · otra bodega")]   # asignado antes del filtro por bodega
            dd = ft.Dropdown(dense=True, width=230, value=asig, options=ops,
                             bgcolor=UI["input"], border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]),
                             disabled=not abierto)

            def cambio(e, pas=pas, tipo=tipo, dd=dd):
                self._asignar(pas, tipo, dd.value or None)
            dd.on_change = cambio
            dd.on_select = cambio
            self.t_asig.rows.append(ft.DataRow(cells=[
                ft.DataCell(ft.Text(nombre_pasillo(pas), size=12, weight=ft.FontWeight.W_600, color=UI["texto"])),
                ft.DataCell(ft.Text(dict(TIPOS).get(tipo, tipo).split(" (")[0], size=12, color=UI["texto_2"])),
                ft.DataCell(ft.Text(_n(p.get("total")), size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(_n(p.get("pendientes")), size=12, color=UI["texto"])),
                ft.DataCell(dd),
                ft.DataCell(self._celda_equipo(pas, tipo, abierto)),
                ft.DataCell(ft.Icon(ft.Icons.CHECK_ROUNDED if p.get("asignado") else ft.Icons.WARNING_AMBER_ROUNDED, size=16,
                                    color=UI["exito"] if p.get("asignado") else UI["alerta"])),
            ]))
        if not self.t_asig.rows:
            self.t_asig.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text(
                "Primero «Fotografiar WMS»: ahí se crean los pasillos y sus ubicaciones." if ev else "Cree un inventario.",
                size=12, color=UI["texto_2"]))] + [ft.DataCell(ft.Text("")) for _ in range(6)])]

    def _celda_equipo(self, pasillo, tipo, abierto):
        """Equipo del pasillo (además del asignado): todos ven sus ubicaciones y quien abre una la toma."""
        if self.equipos is None:
            return ft.Text("Falta script 163", size=11, color=UI["texto_3"], italic=True)
        miembros = self.equipos.get((pasillo, tipo)) or []
        texto = ", ".join(miembros[:3]) + (f" +{len(miembros) - 3}" if len(miembros) > 3 else "") if miembros else "Agregar"
        return ft.TextButton(
            content=ft.Row([ft.Icon(ft.Icons.GROUP_ADD_OUTLINED if not miembros else ft.Icons.GROUPS_ROUNDED, size=16,
                                    color=UI["acento"]),
                            ft.Text(texto, size=12, color=UI["texto"] if miembros else UI["acento"])], spacing=4, tight=True),
            tooltip="Varias personas en este pasillo: todos ven sus ubicaciones y quien abre una la toma",
            disabled=not abierto,
            on_click=lambda e, pas=pasillo, t=tipo: self._dialogo_equipo(pas, t))

    def _dialogo_equipo(self, pasillo, tipo):
        actuales = {str(u).upper() for u in (self.equipos or {}).get((pasillo, tipo)) or []}
        principal = next((str(p.get("asignado") or "").upper() for p in self.tablero.get("pasillos") or []
                          if p.get("pasillo") == pasillo and p.get("tipo") == tipo), "")
        txt_filtro = ft.TextField(label="Buscar persona", dense=True, width=300, bgcolor=UI["input"], border_color=UI["borde"],
                                  text_style=ft.TextStyle(size=12, color=UI["texto"]))
        checks = []
        for u in sorted(self.usuarios, key=lambda x: str(x.get("usuario") or "")):
            cod = str(u.get("usuario") or "").upper()
            if not cod or cod == principal:
                continue
            checks.append(ft.Checkbox(label=f"{cod} · {u.get('nombre_completo') or ''}", value=cod in actuales, data=cod,
                                      label_style=ft.TextStyle(size=12, color=UI["texto"])))
        col = ft.Column(checks, spacing=0, scroll=ft.ScrollMode.AUTO, height=320)

        def filtrar(e=None):
            q = str(txt_filtro.value or "").strip().upper()
            for c in checks:
                c.visible = not q or q in str(c.label).upper()
            self._update()
        txt_filtro.on_change = filtrar

        def cerrar(e=None):
            self._cerrar_dialogo()
            self._update()

        def guardar(e=None):
            elegidos = [c.data for c in checks if c.value]
            try:
                self._rpc("wms_invgen_equipo_fijar", {"p_evento": self._ev_id, "p_pasillo": pasillo, "p_tipo": tipo,
                                                       "p_usuarios": elegidos, "p_usuario": self._usuario()})
                self._notificar(f"{nombre_pasillo(pasillo)} {dict(TIPOS).get(tipo, tipo).split(' (')[0]}: equipo de {len(elegidos)} persona(s)"
                                + (f" además de {principal}" if principal else "") + ".", "#047857")
            except Exception as ex:
                self._notificar(f"No se pudo guardar el equipo: {_error(ex)}", "#B91C1C")
                return
            cerrar()
            self._cargar_preparacion()
            self._update()

        self.page.show_dialog(ft.AlertDialog(
            modal=True, bgcolor=UI["card"],
            title=ft.Text(f"Equipo · {nombre_pasillo(pasillo)} {dict(TIPOS).get(tipo, tipo).split(' (')[0]}", color=UI["texto"]),
            content=ft.Container(width=440, content=ft.Column([
                ft.Text((f"Asignado: {principal}. " if principal else "Sin asignado principal. ")
                        + "Marque quiénes más cuentan este pasillo. Todos ven sus ubicaciones pendientes en el celular; "
                          "al abrir una queda tomada y los demás la ven en uso.", size=12, color=UI["texto_2"]),
                txt_filtro,
                col,
            ], spacing=10, tight=True)),
            actions=[ui_boton("Cancelar", None, cerrar, "texto"), ui_boton("Guardar equipo", ft.Icons.GROUPS_ROUNDED, guardar)],
            actions_alignment=ft.MainAxisAlignment.END))

    def _asignar(self, pasillo, tipo, usuario):
        try:
            r = self._rpc("wms_invgen_asignar", {"p_evento": self._ev_id, "p_pasillo": pasillo, "p_tipo": tipo,
                                                 "p_asignado": usuario, "p_usuario": self._usuario()})
            self._notificar(f"{nombre_pasillo(pasillo)} {tipo.title()} → {usuario or 'sin asignar'} ({r.get('tareas', 0)} ubicaciones pendientes)", "#047857")
        except Exception as ex:
            self._notificar(f"No se pudo asignar: {_error(ex)}", "#B91C1C")
        self._cargar_preparacion()
        self._update()

    def _asignar_masivo(self, e=None):
        if not self._ev_id:
            return
        pasillos = [p.strip().upper() for p in str(self.txt_asig_pasillos.value or "").replace(";", ",").split(",") if p.strip()]
        if not pasillos:
            self._notificar("Escriba los pasillos separados por coma (ej. A, B, C).", "#D97706")
            return
        usuario = self.dd_asig_usuario.value or None
        tipos = [k for k, _ in TIPOS] if self.dd_asig_tipo.value == "TODOS" else [self.dd_asig_tipo.value]
        existentes = {(p.get("pasillo"), p.get("tipo")) for p in self.tablero.get("pasillos") or []}
        n = 0
        try:
            for pas in pasillos:
                for t in tipos:
                    if existentes and (pas, t) not in existentes:
                        continue
                    self._rpc("wms_invgen_asignar", {"p_evento": self._ev_id, "p_pasillo": pas, "p_tipo": t,
                                                     "p_asignado": usuario, "p_usuario": self._usuario()})
                    n += 1
            self._notificar(f"{n} asignaciones guardadas para {usuario or 'nadie'}.", "#047857")
        except Exception as ex:
            self._notificar(f"No se pudo asignar: {_error(ex)}", "#B91C1C")
        self._cargar_preparacion()
        self._update()

    def _foto_wms(self, e=None):
        if not self._ev_id:
            return

        def hacer():
            try:
                r = self._rpc("wms_invgen_foto_wms", {"p_evento": self._ev_id, "p_usuario": self._usuario()})
                self._notificar(f"Foto del WMS lista: {_n(r.get('ubicaciones'))} ubicaciones y {_n(r.get('filas_stock'))} registros de stock.",
                                "#047857")
            except Exception as ex:
                self._notificar(f"No se pudo fotografiar el WMS: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._confirmar("Fotografiar WMS",
                        "Se congela el stock actual del WMS de esta bodega y se crea un ID de conteo por ubicación. "
                        "Antes: procesar recepciones, almacenamientos y despachos pendientes y detener la bodega. "
                        "Se puede repetir mientras nadie haya contado.", hacer, "Fotografiar")

    def _foto_ns(self, e=None):
        """Botón Fotografiar NetSuite: la lectura corre en segundo plano con una ventana de espera visible
        (antes la pantalla quedaba quieta varios minutos y parecía que el botón no hacía nada)."""
        if not self._ev_id:
            self._notificar("Primero elija o cree el inventario.", "#D97706")
            return
        if consultar_netsuite is None:
            self._notificar("La conexión con NetSuite no está disponible en este equipo.", "#B91C1C")
            return
        if getattr(self, "_leyendo_ns", False):
            self._notificar("Ya se está leyendo NetSuite, espere un momento.", "#D97706")
            return
        self._leyendo_ns = True
        self._lbl_espera_ns = ft.Text("Consultando el stock por bodega, SKU y lote...", size=12.5, color=UI["texto_2"])
        self.page.show_dialog(ft.AlertDialog(
            modal=True, bgcolor=UI["card"],
            title=ft.Text("Leyendo NetSuite", size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=420, content=ft.Row([
                ft.ProgressRing(width=28, height=28, stroke_width=3),
                ft.Column([self._lbl_espera_ns,
                           ft.Text("Puede tardar 1 a 3 minutos. No cierre esta pantalla.", size=11.5, color=UI["texto_3"])],
                          spacing=4, tight=True, expand=True),
            ], spacing=14, vertical_alignment=ft.CrossAxisAlignment.CENTER)),
        ))
        self._update()

        def trabajo():
            try:
                self._foto_ns_leer()
            except Exception as ex:
                self._cerrar_espera_ns()
                self._notificar(f"No se pudo leer NetSuite: {_error(ex)}", "#B91C1C")
            finally:
                self._leyendo_ns = False
        if hasattr(self.page, "run_thread"):
            self.page.run_thread(trabajo)
        else:
            import threading
            threading.Thread(target=trabajo, daemon=True).start()

    def _cerrar_espera_ns(self):
        if getattr(self, "_lbl_espera_ns", None) is not None:
            self._lbl_espera_ns = None
            self._cerrar_dialogo()
            self._update()

    def _ns_consulta(self, q):
        """(df, aviso). Prueba la consulta ordenada y, si NetSuite no la acepta, la original.
        aviso = NetSuite cortó la lectura a mitad de camino (no se usa una foto incompleta)."""
        for qq in (_suiteql_ordenada(q), q):
            try:
                df = consultar_netsuite(qq, max_registros=100000)
            except TypeError:
                df = consultar_netsuite(qq)
            except Exception:
                df = None
            if df is not None and not df.empty and obtener_ultimo_error_netsuite():
                return None, f"NetSuite cortó la lectura en {len(df):,} filas ({obtener_ultimo_error_netsuite()})".replace(",", ".")
            if df is not None and not df.empty:
                return df, ""
        return None, ""

    def _ns_ubicaciones_con_stock(self):
        """[(id, nombre, nombre completo)] de las ubicaciones de NetSuite con stock. El nombre completo trae la
        jerarquía ("CL_Fuera de CD : RM-D MARCELO SALAS") para reconocer las de Santiago y las de vendedores."""
        consultas = [
            """SELECT ib.location AS loc_id, BUILTIN.DF(ib.location) AS ubicacion_ns, MAX(l.fullname) AS nombre_completo
                 FROM inventorybalance ib LEFT JOIN location l ON l.id = ib.location
                WHERE NVL(ib.quantityonhand, 0) <> 0
                GROUP BY ib.location, BUILTIN.DF(ib.location)""",
            """SELECT ib.location AS loc_id, BUILTIN.DF(ib.location) AS ubicacion_ns
                 FROM inventorybalance ib
                WHERE NVL(ib.quantityonhand, 0) <> 0
                GROUP BY ib.location, BUILTIN.DF(ib.location)""",
        ]
        for q in consultas:
            df, aviso = self._ns_consulta(q)
            if df is None or aviso:
                continue
            df.columns = [str(c).lower() for c in df.columns]
            res = []
            for _, r in df.iterrows():
                if pd.isna(r.get("loc_id")):
                    continue
                completo = r.get("nombre_completo") if "nombre_completo" in df.columns else None
                res.append((int(float(r["loc_id"])), _limpio(r.get("ubicacion_ns")),
                            _limpio(completo) if completo is not None and pd.notna(completo) else ""))
            if res:
                return res
        return []

    def _foto_ns_leer(self):
        consultas = [
            # 1) por ubicación, SKU, lote y vencimiento, con costo promedio
            """SELECT BUILTIN.DF(ib.location) AS ubicacion_ns, UPPER(TRIM(i.itemid)) AS sku, inum.inventorynumber AS lote,
                      inum.expirationdate AS vencimiento, SUM(NVL(ib.quantityonhand, 0)) AS cantidad, MAX(i.averagecost) AS costo_unit
                 FROM inventorybalance ib INNER JOIN item i ON i.id = ib.item
                 LEFT JOIN inventorynumber inum ON inum.id = ib.inventorynumber
                WHERE NVL(ib.quantityonhand, 0) <> 0
                GROUP BY BUILTIN.DF(ib.location), UPPER(TRIM(i.itemid)), inum.inventorynumber, inum.expirationdate""",
            # 2) sin costo
            """SELECT BUILTIN.DF(ib.location) AS ubicacion_ns, UPPER(TRIM(i.itemid)) AS sku, inum.inventorynumber AS lote,
                      inum.expirationdate AS vencimiento, SUM(NVL(ib.quantityonhand, 0)) AS cantidad
                 FROM inventorybalance ib INNER JOIN item i ON i.id = ib.item
                 LEFT JOIN inventorynumber inum ON inum.id = ib.inventorynumber
                WHERE NVL(ib.quantityonhand, 0) <> 0
                GROUP BY BUILTIN.DF(ib.location), UPPER(TRIM(i.itemid)), inum.inventorynumber, inum.expirationdate""",
            # 3) sin lote (si la cuenta no expone inventorynumber)
            """SELECT BUILTIN.DF(ib.location) AS ubicacion_ns, UPPER(TRIM(i.itemid)) AS sku, SUM(NVL(ib.quantityonhand, 0)) AS cantidad
                 FROM inventorybalance ib INNER JOIN item i ON i.id = ib.item
                WHERE NVL(ib.quantityonhand, 0) <> 0
                GROUP BY BUILTIN.DF(ib.location), UPPER(TRIM(i.itemid))""",
        ]
        # NetSuite entrega como máximo 5.000 filas por consulta: todas las fotos anteriores quedaron cortadas justo
        # en 5.000 (faltaban bodegas y había filas repetidas). Se lee una ubicación de NetSuite a la vez.
        df, sin_lote, parcial = None, False, ""
        self._ns_nombre_completo = {}
        ubics = self._ns_ubicaciones_con_stock()
        if ubics:
            partes, var = [], None
            for k, (loc_id, nombre, completo) in enumerate(ubics, start=1):
                self._ns_nombre_completo[nombre] = completo or nombre
                if getattr(self, "_lbl_espera_ns", None) is not None:
                    self._lbl_espera_ns.value = f"Leyendo ubicación {k} de {len(ubics)}: {nombre}"
                    self._update()
                d_loc = None
                for i in (range(len(consultas)) if var is None else [var]):
                    q = consultas[i].replace("WHERE NVL(ib.quantityonhand, 0) <> 0",
                                             f"WHERE NVL(ib.quantityonhand, 0) <> 0 AND ib.location = {int(loc_id)}")
                    d_loc, parcial = self._ns_consulta(q)
                    if parcial:
                        parcial = f"{nombre}: {parcial}"
                        break
                    if d_loc is not None:
                        var = i
                        break
                if parcial:
                    break
                if d_loc is None:
                    parcial = f"No se pudo leer la ubicación {nombre} ({obtener_ultimo_error_netsuite() or 'sin datos'})"
                    break
                if len(d_loc) >= 5000:
                    parcial = f"{nombre} llegó al máximo de 5.000 filas de NetSuite"
                    break
                partes.append(d_loc)
            if not parcial and partes:
                partes = [x.rename(columns=lambda c: str(c).lower()) for x in partes]
                df = pd.concat(partes, ignore_index=True)
                sin_lote = var == 2
        else:
            # Sin lista de ubicaciones (la cuenta no la entrega): una sola consulta, como antes
            for i, q in enumerate(consultas):
                df, parcial = self._ns_consulta(q)
                if parcial or df is not None:
                    sin_lote = i == 2
                    break
            if df is not None and len(df) >= 5000:
                parcial, df = "NetSuite entregó el máximo de 5.000 filas: la foto quedaría incompleta", None
        self._cerrar_espera_ns()
        if parcial:
            self._notificar(f"{parcial}. No se guardó nada: vuelva a sacar la foto de NetSuite.", "#B91C1C")
            return
        if df is None or df.empty:
            self._notificar(f"NetSuite no devolvió stock: {obtener_ultimo_error_netsuite() or 'sin datos'}", "#B91C1C")
            return
        df.columns = [str(c).lower() for c in df.columns]
        filas = []
        for _, r in df.iterrows():
            filas.append({
                "ubicacion_ns": _limpio(r.get("ubicacion_ns")),
                "sku": _limpio(r.get("sku")).upper(),
                "lote": "" if sin_lote else _limpio(r.get("lote")),
                "vencimiento": "" if sin_lote else _limpio(r.get("vencimiento")),
                "cantidad": _num(r.get("cantidad")),
                "costo_unit": (float(r["costo_unit"]) if "costo_unit" in df.columns and pd.notna(r.get("costo_unit")) else None),
            })
        totales = {}
        for f in filas:
            totales[f["ubicacion_ns"]] = totales.get(f["ubicacion_ns"], 0) + f["cantidad"]
        # Sugerencia: Concepción -> "BODEGA CONCEPCION"; Santiago -> "SANTIAGO" o "BODEGA PRINCIPAL" (sin sub-bodegas "X : Y").
        # Si no calza ninguna, no se marca nada y el usuario elige.
        if "CONCEP" in self._bodega().upper():
            sugeridas = [u for u in totales if "CONCEP" in u.upper()]
        elif "TEMUCO" in self._bodega().upper():     # script 155
            sugeridas = [u for u in totales if "TEMUCO" in u.upper()]
        elif es_bodega_peru_wms(self._bodega()):     # Perú: "Céntrica 1" / "Bodega Trujillo Norte 1"
            sugeridas = [u for u in totales if ubicacion_ns_es_de_bodega(u, self._bodega())]
        else:
            sugeridas = [u for u in totales if "SANTIAGO" in u.upper()] or \
                        [u for u in totales if u.strip().upper() == "BODEGA PRINCIPAL"]
        checks = {}
        filas_chk = []
        completos = getattr(self, "_ns_nombre_completo", {}) or {}
        for u, t in sorted(totales.items(), key=lambda kv: (completos.get(kv[0]) or kv[0]).upper()):
            chk = ft.Checkbox(value=u in sugeridas, active_color=UI["acento"], check_color="#FFFFFF")
            checks[u] = chk

            def alternar(e, chk=chk):
                chk.value = not chk.value
                self._update()
            filas_chk.append(ft.Container(
                padding=ft.Padding.symmetric(horizontal=8, vertical=2), border_radius=6, ink=True, on_click=alternar,
                bgcolor=UI["card_alt"],
                content=ft.Row([
                    chk,
                    ft.Column([
                        ft.Text(u or "(sin ubicación)", size=13, weight=ft.FontWeight.W_600, color=UI["texto"]),
                        *([ft.Text(completos[u], size=11, color=UI["texto_3"])]
                          if completos.get(u) and completos[u].strip().upper() != (u or "").strip().upper() else []),
                    ], spacing=0, tight=True, expand=True),
                    ft.Text(f"{_n(t)} UN", size=12.5, color=UI["texto_2"]),
                ], spacing=10, vertical_alignment=ft.CrossAxisAlignment.CENTER)))

        def marcar_todas(valor):
            for c in checks.values():
                c.value = valor
            self._update()

        def marcar_santiago(e=None):
            """Todas las de Chile salvo Concepción y Temuco (incluye Fuera de CD y vendedores RM). Se puede ajustar a mano."""
            otras = ("CONCEP", "TEMUCO", "CENTRICA", "CÉNTRICA", "TRUJILLO", "LIMA", "PERU", "PERÚ")
            for u, c in checks.items():
                txt = f"{u} {completos.get(u) or ''}".upper()
                c.value = not any(k in txt for k in otras)
            self._update()

        def guardar(ev):
            elegidas = [u for u, c in checks.items() if c.value]
            if not elegidas:
                self._notificar("Elija al menos una ubicación de NetSuite.", "#D97706")
                return
            try:
                r = self._rpc("wms_invgen_cargar_foto_ns", {"p_evento": self._ev_id, "p_filas": filas,
                                                            "p_ubicaciones_ns": elegidas, "p_usuario": self._usuario()})
                self._cerrar_dialogo()
                self._notificar(f"Foto de NetSuite guardada: {_n(r.get('filas'))} filas"
                                + (" (NetSuite no entregó lotes: se concilia por SKU)" if sin_lote else "") + ".", "#047857")
                self.refrescar()
            except Exception as ex:
                self._notificar(f"No se guardó la foto de NetSuite: {_error(ex)}", "#B91C1C")
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=ft.Text("Ubicaciones de NetSuite de esta bodega", size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=520, height=360, content=ft.Column(
                [ft.Text("Marque las ubicaciones de NetSuite que corresponden a la bodega que se inventaría.", size=12, color=UI["texto_2"])]
                + [ft.Row([ui_boton("Marcar Santiago", None, marcar_santiago, "texto"),
                           ui_boton("Marcar todas", None, lambda e: marcar_todas(True), "texto"),
                           ui_boton("Ninguna", None, lambda e: marcar_todas(False), "texto")], spacing=4)]
                + filas_chk, spacing=6, scroll=ft.ScrollMode.AUTO)),
            actions=[ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"), ui_boton("Guardar foto", ft.Icons.SAVE_ROUNDED, guardar)],
            actions_alignment=ft.MainAxisAlignment.END))

    # ==================================================================
    # 2. avance en vivo
    # ==================================================================
    def _cargar_tablero(self, silencioso: bool = False):
        """silencioso: la actualización automática cada 10 s no avisa una falla de conexión pasajera
        (lo intenta de nuevo en la vuelta siguiente); solo avisa si falla 3 veces seguidas."""
        if not self._ev_id:
            self.tablero = {}
        else:
            try:
                self.tablero = dict(self._rpc("wms_invgen_tablero", {"p_evento": self._ev_id}) or {})
                self._fallas_vivo = 0
            except Exception as ex:
                if es_sesion_cerrada(ex):
                    raise
                self._fallas_vivo = getattr(self, "_fallas_vivo", 0) + 1
                if not silencioso or self._fallas_vivo == 3:
                    self._notificar(f"No se pudo leer el avance: {_error(ex)}", "#B91C1C")
                return
        tb = self.tablero
        res = tb.get("resumen") or {}
        total = int(res.get("ubicaciones") or 0)
        cerradas = int(res.get("ok") or 0) + int(res.get("diferencia") or 0)
        self.k_avance.value = _pct(cerradas / total if total else None)
        self.d_avance.value = f"{_n(cerradas)} de {_n(total)} ubicaciones cerradas"
        self.barra.value = cerradas / total if total else 0
        self.k_pend.value = _n(res.get("pendientes"))
        self.d_pend.value = f"Sin asignar: {_n(res.get('sin_asignar'))}" + "".join(
            f" · {k.title()} {_n(v.get('total', 0) - v.get('cerradas', 0))}" for k, v in (res.get("por_tipo") or {}).items())
        self.k_recont.value = _n(res.get("en_reconteo"))
        self.d_recont.value = "Ubicaciones esperando un segundo o tercer conteo"
        self.k_dif.value = _n(res.get("diferencia"))
        self.d_dif.value = f"OK {_n(res.get('ok'))} · vacías confirmadas {_n(res.get('vacias'))}"
        mov = int(tb.get("movimientos_post_foto") or 0)
        self.lbl_alerta.visible = mov > 0
        self.lbl_alerta.value = (f"⚠ Hay {mov} movimientos de stock posteriores a la foto del WMS: la bodega no estaba detenida. "
                                 "Revise el kardex antes de ajustar.")
        self.lbl_hora.value = f"Actualizado {datetime.now():%H:%M:%S}"

        self.t_usr.rows = []
        for u in tb.get("usuarios") or []:
            tot = int(u.get("total") or 0)
            cont = int(u.get("contadas") or 0)
            sin = u.get("usuario") == "SIN ASIGNAR"
            col = UI["alerta"] if sin else UI["texto"]
            self.t_usr.rows.append(ft.DataRow(cells=[ft.DataCell(ft.Text(str(v), size=12, color=c)) for v, c in [
                (u.get("usuario"), col), ((u.get("pasillos") or "")[:60], UI["texto_2"]), (_n(tot), col), (_n(cont), col),
                (_n(u.get("pendientes")), col), (_pct(cont / tot if tot else None), UI["acento"]),
                (_n(u.get("reconteos_pend")), UI["alerta"] if u.get("reconteos_pend") else col),
                (_n(u.get("con_diferencia")), UI["peligro"] if u.get("con_diferencia") else col), (_n(u.get("vacias")), col),
                (u.get("ritmo_hora") if u.get("ritmo_hora") is not None else "—", col), (_hora(u.get("ultimo")) or "—", col)]]))

        self.t_pas.rows = []
        for p in tb.get("pasillos") or []:
            tot = int(p.get("total") or 0)
            cer = int(p.get("ok") or 0) + int(p.get("diferencia") or 0)
            self.t_pas.rows.append(ft.DataRow(cells=[ft.DataCell(ft.Text(str(v), size=12, color=c)) for v, c in [
                (nombre_pasillo(p.get("pasillo")), UI["texto"]), (str(p.get("tipo") or "").title(), UI["texto_2"]),
                (p.get("asignado") or "SIN ASIGNAR", UI["texto"] if p.get("asignado") else UI["alerta"]),
                (_n(tot), UI["texto"]), (_n(p.get("pendientes")), UI["texto"]),
                (_n(p.get("en_reconteo")), UI["alerta"] if p.get("en_reconteo") else UI["texto"]), (_n(p.get("ok")), UI["exito"]),
                (_n(p.get("diferencia")), UI["peligro"] if p.get("diferencia") else UI["texto"]),
                (_pct(cer / tot if tot else None), UI["acento"])]]))

        self._pintar_reconteos(tb.get("reconteos") or [])

        self._pintar_agregadas()

        self.t_ult.rows = []
        for c in tb.get("ultimos") or []:
            dif = int(c.get("fisico_un") or 0) - int(c.get("sistema_un") or 0)
            est = c.get("estado")
            res_txt = {"OK": "OK", "DIFERENCIA": "A reconteo", "CONFIRMADA": "Diferencia confirmada"}.get(est, est)
            if c.get("resultado") == "VACIA":
                res_txt += " · vacía"
            self.t_ult.rows.append(ft.DataRow(
                on_select_change=lambda e, u=c.get("ubicacion"): self._detalle_ubicacion(u),
                cells=[ft.DataCell(ft.Text(str(v), size=12, color=col)) for v, col in [
                    (c.get("conteo"), UI["texto"]), (_hora(c.get("contado_en")), UI["texto_2"]), (c.get("ubicacion"), UI["texto"]),
                    (str(c.get("tipo") or "").title(), UI["texto_2"]), (c.get("ronda"), UI["texto"]), (c.get("usuario"), UI["texto"]),
                    (_n(c.get("sistema_un")), UI["texto"]), (_n(c.get("fisico_un")), UI["texto"]),
                    (_s(dif) if dif else "0", UI["peligro"] if dif else UI["texto_2"]),
                    (_n(c.get("hallazgos")), UI["alerta"] if c.get("hallazgos") else UI["texto_2"]),
                    (res_txt, COLOR_ESTADO.get(est, UI["texto"]))]] + [ft.DataCell(
                    ft.IconButton(_ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), icon_size=17, tooltip=f"Mandar {c.get('ubicacion')} a reconteo",
                                  on_click=lambda e, u=c.get("ubicacion"): self._dialogo_reconteo(u))
                    if est in ("OK", "CONFIRMADA") and (self.evento or {}).get("estado") == "CONTEO" else ft.Text(""))]))

    # ------------------------------------------------------------------ reconteos por pasillo
    def _pintar_reconteos(self, reconteos):
        """Una fila por pasillo con sus ubicaciones en reconteo; el pasillo completo se asigna a una persona
        (sus reconteos se suman en «Por contador»). El detalle por ubicación queda en el ojo de cada fila."""
        if not self.usuarios:
            self._cargar_usuarios()
        grupos = {}
        for r in reconteos:
            grupos.setdefault(pasillo_de(r.get("ubicacion")), []).append(r)
        self._reconteos_por_pasillo = grupos
        base = [ft.DropdownOption(key=str(u["usuario"]).upper(), text=str(u["usuario"]))
                for u in sorted(self.usuarios, key=lambda x: str(x.get("usuario") or ""))]
        self.t_recont.rows = []
        for pas in sorted(grupos):
            filas = grupos[pas]
            asignados = {str(r.get("asignado_a") or "").upper() for r in filas}
            valor = next(iter(asignados)) if len(asignados) == 1 and "" not in asignados else None
            opciones = list(base)
            if valor and not any(o.key == valor for o in opciones):
                opciones.append(ft.DropdownOption(key=valor, text=valor))   # asignado de otra bodega (antes del filtro)
            contaron = sorted({c.strip() for r in filas for c in str(r.get("contaron") or "").split(",") if c.strip()})
            sin = sum(1 for r in filas if not r.get("asignado_a"))
            dd = ft.Dropdown(dense=True, width=190, value=valor, options=opciones,
                             hint_text="Varios" if len(asignados - {""}) > 1 else "Sin asignar",
                             bgcolor=UI["input"], border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]))

            def cambio(e, pas=pas, dd=dd):
                self._asignar_reconteos_pasillo(pas, dd.value)
            dd.on_change = cambio
            dd.on_select = cambio
            self.t_recont.rows.append(ft.DataRow(cells=[
                ft.DataCell(ft.Text(nombre_pasillo(pas), size=12, weight=ft.FontWeight.W_700, color=UI["texto"])),
                ft.DataCell(ft.Text(_n(len(filas)) + (f" · {sin} sin asignar" if sin and sin < len(filas) else ""), size=12,
                                    color=UI["alerta"] if sin else UI["texto"])),
                ft.DataCell(ft.Text(str(max(int(r.get("ronda") or 2) for r in filas)), size=12, color=UI["alerta"])),
                ft.DataCell(ft.Text(", ".join(contaron)[:60], size=12, color=UI["texto_2"])),
                ft.DataCell(dd),
                ft.DataCell(ft.IconButton(ft.Icons.VISIBILITY_OUTLINED, icon_size=18, tooltip=f"Ver las ubicaciones del pasillo {pas}",
                                          on_click=lambda e, pas=pas: self._dialogo_reconteos_pasillo(pas))),
            ]))
        if not self.t_recont.rows:
            self.t_recont.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text("Sin reconteos pendientes." if i == 0 else "", size=12,
                                                                        color=UI["texto_2"])) for i in range(6)])]

    def _asignar_reconteos_pasillo(self, pasillo, usuario):
        filas = (getattr(self, "_reconteos_por_pasillo", {}) or {}).get(pasillo) or []
        ok, no = 0, []
        for r in filas:
            try:
                self._rpc("wms_invgen_asignar_tarea", {"p_tarea": r["id"], "p_asignado": usuario, "p_usuario": self._usuario()})
                ok += 1
            except Exception as ex:
                no.append(f"{r.get('ubicacion')} ({_error(ex)})" if "distinto" not in _error(ex) else str(r.get("ubicacion")))
        if no:
            self._notificar(f"Pasillo {pasillo}: {ok} reconteo(s) a {usuario}. No se asignaron {len(no)} porque {usuario} ya las contó "
                            f"(el reconteo lo hace otra persona): {', '.join(no[:6])}{' …' if len(no) > 6 else ''}. "
                            "Asígnelas con el ojo de la fila.", "#D97706")
        else:
            self._notificar(f"Pasillo {pasillo}: {ok} reconteo(s) asignados a {usuario}.", "#047857")
        self._cargar_tablero()
        self._update()

    def _dialogo_reconteos_pasillo(self, pasillo):
        filas = (getattr(self, "_reconteos_por_pasillo", {}) or {}).get(pasillo) or []
        opciones = [ft.DropdownOption(key=str(u["usuario"]).upper(), text=str(u["usuario"]))
                    for u in sorted(self.usuarios, key=lambda x: str(x.get("usuario") or ""))]
        t = self._tabla(["ID conteo", "Ubicación", "Ronda", "Ya contaron", "Asignado a", ""])

        def asignar_una(tid, valor):
            try:
                self._rpc("wms_invgen_asignar_tarea", {"p_tarea": tid, "p_asignado": valor, "p_usuario": self._usuario()})
                self._notificar(f"Reconteo asignado a {valor}.", "#047857")
            except Exception as ex:
                self._notificar(f"No se pudo asignar: {_error(ex)}", "#B91C1C")
            self._cargar_tablero()
            self._update()

        for r in sorted(filas, key=lambda x: str(x.get("ubicacion") or "")):
            val = str(r.get("asignado_a") or "").upper() or None
            ops = list(opciones) + ([ft.DropdownOption(key=val, text=val)] if val and not any(o.key == val for o in opciones) else [])
            dd = ft.Dropdown(dense=True, width=170, value=val, options=ops, bgcolor=UI["input"], border_color=UI["borde"],
                             text_style=ft.TextStyle(size=12, color=UI["texto"]))
            dd.on_change = dd.on_select = (lambda e, tid=r["id"], dd=dd: asignar_una(tid, dd.value))
            t.rows.append(ft.DataRow(cells=[
                ft.DataCell(ft.Text(r.get("conteo") or "", size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(r.get("ubicacion") or "", size=12, weight=ft.FontWeight.W_600, color=UI["texto"])),
                ft.DataCell(ft.Text(str(r.get("ronda")), size=12, color=UI["alerta"])),
                ft.DataCell(ft.Text(r.get("contaron") or "", size=12, color=UI["texto_2"])),
                ft.DataCell(dd),
                ft.DataCell(ft.IconButton(ft.Icons.VISIBILITY_OUTLINED, icon_size=18, tooltip="Ver sistema vs conteos",
                                          on_click=lambda e, u=r.get("ubicacion"): (self._cerrar_dialogo(), self._detalle_ubicacion(u)))),
            ]))
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], modal=True,
            title=ft.Text(f"Reconteos del pasillo {nombre_pasillo(pasillo)} · {len(filas)} ubicaciones", color=UI["texto"]),
            content=ft.Container(width=820, height=460, content=ft.Column([
                ft.Text("Puede asignar una ubicación a otra persona (debe ser distinta de quien ya la contó).", size=12, color=UI["texto_2"]),
                ft.Row([t], scroll=ft.ScrollMode.AUTO)], spacing=8, scroll=ft.ScrollMode.AUTO)),
            actions=[ui_boton("Cerrar", None, self._cerrar_dialogo, "texto")], actions_alignment=ft.MainAxisAlignment.END))

    # ------------------------------------------------------------------ ubicaciones agregadas (script 103)
    def _pintar_agregadas(self):
        if not self.usuarios:
            self._cargar_usuarios()
        valor_nueva = self.dd_nueva_usr.value or ""
        self.dd_nueva_usr.options = [ft.DropdownOption(key="", text="Sin asignar")] + [
            ft.DropdownOption(key=str(u["usuario"]).upper(), text=str(u["usuario"]))
            for u in sorted(self.usuarios, key=lambda x: str(x.get("usuario") or ""))]
        self.dd_nueva_usr.value = valor_nueva if any(o.key == valor_nueva for o in self.dd_nueva_usr.options) else ""
        filas = []
        if self._ev_id:
            try:
                filas = list(self._rpc("wms_invgen_ubicaciones_agregadas", {"p_evento": self._ev_id}) or [])
            except Exception as ex:
                msg = _error(ex)
                txt = ("Falta ejecutar 103_inventario_ubicacion_nueva.sql en Supabase." if "agregadas" in msg
                       else f"No se pudo leer: {msg}")
                self.t_agregadas.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text(txt if i == 0 else "", size=12, color=UI["alerta"]))
                                                           for i in range(8)])]
                return
        col_est = {"OK": UI["exito"], "DIFERENCIA": UI["peligro"], "EN_RECONTEO": UI["alerta"], "PENDIENTE": UI["texto_2"]}
        self.t_agregadas.rows = [ft.DataRow(
            on_select_change=lambda e, u=f.get("ubicacion"): self._detalle_ubicacion(u),
            cells=[ft.DataCell(ft.Text(str(v), size=12, color=c)) for v, c in [
                (f.get("ubicacion"), UI["texto"]), (str(f.get("tipo") or "").title(), UI["texto_2"]),
                (f.get("agregada_por") or "", UI["texto"]), (_hora(f.get("agregada_en")), UI["texto_2"]),
                (f.get("asignado_a") or "SIN ASIGNAR", UI["texto"] if f.get("asignado_a") else UI["alerta"]),
                (str(f.get("estado") or "").replace("_", " ").title(), col_est.get(f.get("estado"), UI["texto"])),
                (_n(f.get("fisico_un")), UI["texto"]), ("Sí" if f.get("creada_en_maestra") else "No", UI["texto_2"])]])
            for f in filas] or [ft.DataRow(cells=[ft.DataCell(ft.Text("Ninguna por ahora." if i == 0 else "", size=12,
                                                                     color=UI["texto_2"])) for i in range(8)])]

    def _agregar_ubicacion(self):
        ubic = str(self.txt_nueva_ubic.value or "").strip().upper()
        if not self._ev_id or (self.evento or {}).get("estado") != "CONTEO":
            self._notificar("El inventario no está en conteo.", "#D97706")
            return
        if not ubic:
            self._notificar("Escriba la ubicación que quiere agregar.", "#D97706")
            return
        try:
            r = self._rpc("wms_invgen_agregar_ubicacion", {
                "p_bodega": self._bodega(), "p_ubicacion": ubic, "p_tipo": self.dd_nueva_tipo.value or None,
                "p_asignado": self.dd_nueva_usr.value or "", "p_usuario": self._usuario()}) or {}
        except Exception as ex:
            msg = _error(ex)
            if "wms_invgen_agregar_ubicacion" in msg and ("PGRST202" in msg or "Could not find" in msg):
                msg = "falta ejecutar 103_inventario_ubicacion_nueva.sql en Supabase"
            self._notificar(f"No se agregó: {msg}", "#B91C1C")
            return
        self.txt_nueva_ubic.value = ""
        if r.get("agregada"):
            self._notificar(f"{r.get('ubicacion')} agregada ({r.get('conteo')}) · "
                            f"{r.get('asignado_a') or 'sin asignar: asígnela en Asignación por pasillo'}"
                            f"{' · creada en el WMS' if r.get('creada_en_maestra') else ''}.", "#047857")
        else:
            self._notificar(f"{r.get('ubicacion')} ya estaba en el inventario ({r.get('conteo')}, "
                            f"{r.get('asignado_a') or 'sin asignar'}).", "#D97706")
        self._cargar_tablero()
        self._update()

    def _detalle_ubicacion(self, ubicacion):
        if not ubicacion or not self._ev_id:
            return
        try:
            d = dict(self._rpc("wms_invgen_detalle_ubicacion", {"p_evento": self._ev_id, "p_ubicacion": ubicacion}) or {})
        except Exception as ex:
            self._notificar(f"No se pudo leer el detalle: {_error(ex)}", "#B91C1C")
            return

        def tabla_lineas(lineas, con_motivo=False):
            t = self._tabla(["LPN", "SKU", "Lote", "Vence", "Cajas", "Unidades"] + (["Hallazgo"] if con_motivo else []), numericas=(4, 5))
            for l in lineas:
                vals = [l.get("lpn") or "—", l.get("sku"), l.get("lote"), str(l.get("vencimiento") or "")[:10],
                        _n(l.get("cajas")), _n(l.get("unidades"))] + ([l.get("motivo") or ""] if con_motivo else [])
                t.rows.append(ft.DataRow(cells=[ft.DataCell(ft.Text(str(v), size=12, color=UI["texto"])) for v in vals]))
            if not lineas:
                t.rows.append(ft.DataRow(cells=[ft.DataCell(ft.Text("VACÍA", size=12, color=UI["texto_2"]))]
                                         + [ft.DataCell(ft.Text("")) for _ in range(5 + (1 if con_motivo else 0))]))
            return t
        bloques = [ft.Text("Sistema (foto del WMS)", size=13, weight=ft.FontWeight.W_700, color=UI["texto"]),
                   tabla_lineas(d.get("sistema") or [])]
        for c in d.get("conteos") or []:
            bloques.append(ft.Text(
                f"{c.get('conteo')} · ronda {c.get('ronda')} · {c.get('usuario') or ('pendiente: ' + str(c.get('asignado_a') or 'sin asignar'))}"
                f" · {_hora(c.get('contado_en'))} · {c.get('estado')}", size=13, weight=ft.FontWeight.W_700,
                color=COLOR_ESTADO.get(c.get("estado"), UI["texto"])))
            if c.get("contado_en"):
                bloques.append(tabla_lineas(c.get("lineas") or [], True))
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=ft.Text(f"Ubicación {ubicacion}", size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=820, height=520, content=ft.Column(bloques, spacing=8, scroll=ft.ScrollMode.AUTO)),
            actions=[
                *([ui_boton("Mandar a reconteo", _ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"),
                            lambda e, u=ubicacion: (self._cerrar_dialogo(), self._dialogo_reconteo(u)), "secundario")]
                  if (self.evento or {}).get("estado") == "CONTEO" else []),
                ui_boton("Cerrar", None, self._cerrar_dialogo, "texto"),
            ], actions_alignment=ft.MainAxisAlignment.END))

    def _dialogo_reconteo(self, ubicacion):
        """Pide a quién y por qué, y manda la ubicación a una nueva ronda de conteo."""
        ubic = str(ubicacion or "").strip().upper()
        if not self._ev_id:
            return
        if not ubic:
            self._notificar("Escriba la ubicación que quiere recontar.", "#D97706")
            return
        if (self.evento or {}).get("estado") != "CONTEO":
            self._notificar("El inventario no está en conteo.", "#D97706")
            return
        if not self.usuarios:
            self._cargar_usuarios()
        dd_usr = ft.Dropdown(label="Asignar a (otro usuario)", dense=True, width=300, value=None,
                             options=[ft.DropdownOption(key="", text="Sin asignar (elegir después)")] +
                                     [ft.DropdownOption(key=str(u["usuario"]).upper(),
                                                        text=f"{u['usuario']} · {u.get('nombre_completo') or ''}".strip(" ·"))
                                      for u in sorted(self.usuarios, key=lambda x: str(x.get("usuario") or ""))],
                             bgcolor=UI["input"], border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]))
        txt_motivo = ft.TextField(label="Motivo *", value="Pedido del supervisor", dense=True, width=420, bgcolor=UI["input"], border_color=UI["borde"],
                                  text_style=ft.TextStyle(size=12, color=UI["texto"]))

        def enviar(e=None):
            try:
                r = self._rpc("wms_invgen_mandar_reconteo", {
                    "p_evento": self._ev_id, "p_ubicacion": ubic, "p_asignado": dd_usr.value or None,
                    "p_motivo": txt_motivo.value, "p_usuario": self._usuario()}) or {}
            except Exception as ex:
                msg = _error(ex)
                if "wms_invgen_mandar_reconteo" in msg and ("PGRST202" in msg or "Could not find" in msg):
                    msg = "falta ejecutar 96_invgen_mandar_reconteo.sql en Supabase"
                self._notificar(f"No se mandó a reconteo: {msg}", "#B91C1C")
                return
            self._cerrar_dialogo()
            self.txt_rec_ubic.value = ""
            self._notificar(f"{r.get('ubicacion')} va a reconteo ({r.get('conteo')}, ronda {r.get('ronda')}) · "
                            f"{r.get('asignado_a') or 'sin asignar: elíjalo en Reconteos pendientes'}.", "#047857")
            self.refrescar()

        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=ft.Text(f"Mandar {ubic} a reconteo", size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=460, content=ft.Column([
                ft.Text("Se crea una nueva ronda de conteo ciego para esta ubicación. Debe contarla un usuario distinto "
                        "a los que ya la contaron.", size=12, color=UI["texto_2"]),
                dd_usr, txt_motivo,
            ], spacing=12, tight=True)),
            actions=[ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"),
                     ui_boton("Mandar a reconteo", _ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), enviar)],
            actions_alignment=ft.MainAxisAlignment.END))

    MOTIVOS_RECONTEO = ["Diferencia vs NetSuite", "Conteo dudoso", "Producto o lote mal identificado",
                        "Ubicación desordenada / mezclada", "Pedido del supervisor"]

    def _dialogo_elegir_reconteo(self):
        """Marcar con un clic las ubicaciones ya contadas que vuelven a contarse (sin escribirlas)."""
        ev = self.evento or {}
        if not self._ev_id or ev.get("estado") != "CONTEO":
            self._notificar("El inventario no está en conteo.", "#D97706")
            return
        try:
            ubics = [u for u in self._todo("wms_invgen_ubicaciones", "ubicacion,tipo,pasillo,estado", evento_id=self._ev_id)
                     if u.get("estado") in ("OK", "DIFERENCIA")]
            if not self.usuarios:
                self._cargar_usuarios()
        except Exception as ex:
            self._notificar(f"No se pudo leer las ubicaciones: {_error(ex)}", "#B91C1C")
            return
        ubics.sort(key=lambda u: str(u.get("ubicacion") or ""))
        sel = set()
        campo = dict(dense=True, bgcolor=UI["input"], border_color=UI["borde"], text_style=ft.TextStyle(size=12, color=UI["texto"]))
        txt_q = ft.TextField(label="Buscar (ej. A-01 o H-)", width=200, **campo)
        dd_pas = ft.Dropdown(label="Pasillo", width=120, value="", options=[ft.DropdownOption(key="", text="Todos")] +
                             [ft.DropdownOption(key=p, text=p) for p in sorted({str(u.get("pasillo") or "") for u in ubics if u.get("pasillo")})],
                             **campo)
        dd_est = ft.Dropdown(label="Mostrar", width=170, value="", options=[
            ft.DropdownOption(key="", text="Todas las contadas"), ft.DropdownOption(key="DIFERENCIA", text="Con diferencia"),
            ft.DropdownOption(key="OK", text="Cuadraron")], **campo)
        lista = ft.Column(spacing=0, scroll=ft.ScrollMode.AUTO, height=300)
        lbl_sel = ft.Text("", size=12.5, weight=ft.FontWeight.W_700, color=UI["texto"])
        dd_usr = ft.Dropdown(label="Asignar a (opcional)", width=250, value="",
                             options=[ft.DropdownOption(key="", text="Sin asignar (elegir después)")] +
                                     [ft.DropdownOption(key=str(u["usuario"]).upper(), text=str(u["usuario"]))
                                      for u in sorted(self.usuarios, key=lambda x: str(x.get("usuario") or ""))], **campo)
        dd_mot = ft.Dropdown(label="Motivo", width=250, value=self.MOTIVOS_RECONTEO[0],
                             options=[ft.DropdownOption(key=m, text=m) for m in self.MOTIVOS_RECONTEO], **campo)

        def visibles():
            q = str(txt_q.value or "").strip().upper()
            return [u for u in ubics if (not q or q in str(u.get("ubicacion") or "").upper())
                    and (not dd_pas.value or u.get("pasillo") == dd_pas.value)
                    and (not dd_est.value or u.get("estado") == dd_est.value)]

        def pintar(e=None):
            vis = visibles()
            col = {"OK": UI["exito"], "DIFERENCIA": UI["peligro"]}
            lista.controls = [ft.Checkbox(
                value=u["ubicacion"] in sel,
                label=f"{u['ubicacion']}  ·  {str(u.get('tipo') or '').title()}  ·  {'Cuadró' if u.get('estado') == 'OK' else 'Con diferencia'}",
                label_style=ft.TextStyle(size=12.5, color=col.get(u.get("estado"), UI["texto"])),
                on_change=lambda ev, x=u["ubicacion"]: (sel.add(x) if ev.control.value else sel.discard(x), contar())) for u in vis[:400]]
            if not vis:
                lista.controls = [ft.Text("No hay ubicaciones contadas con este filtro.", size=12, color=UI["texto_2"])]
            elif len(vis) > 400:
                lista.controls.append(ft.Text(f"Mostrando 400 de {len(vis)}: filtre por pasillo o búsqueda.", size=11, color=UI["texto_2"]))
            contar()

        def contar():
            lbl_sel.value = f"{len(sel)} ubicación(es) marcada(s)"
            self._update()

        def marcar(valor):
            for u in visibles()[:400]:
                (sel.add if valor else sel.discard)(u["ubicacion"])
            pintar()

        for c in (dd_pas, dd_est):
            c.on_change = pintar
            c.on_select = pintar
        txt_q.on_change = pintar

        def enviar(e=None):
            if not sel:
                self._notificar("Marque al menos una ubicación.", "#D97706")
                return
            ok, errores = 0, []
            for ubic in sorted(sel):
                try:
                    self._rpc("wms_invgen_mandar_reconteo", {"p_evento": self._ev_id, "p_ubicacion": ubic,
                                                             "p_asignado": dd_usr.value or None, "p_motivo": dd_mot.value,
                                                             "p_usuario": self._usuario()})
                    ok += 1
                except Exception as ex:
                    errores.append(f"{ubic}: {_error(ex)}")
            self._cerrar_dialogo()
            if errores:
                self._notificar(f"{ok} a reconteo · {len(errores)} no: " + "; ".join(errores[:3]), "#D97706")
            else:
                self._notificar(f"{ok} ubicación(es) a reconteo" + (f", asignadas a {dd_usr.value}." if dd_usr.value
                                                                     else ": asígnelas en la tabla de Reconteos."), "#047857")
            self.refrescar()

        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=ft.Text("Elegir ubicaciones para reconteo", size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=620, content=ft.Column([
                ft.Row([txt_q, dd_pas, dd_est], spacing=8, wrap=True),
                ft.Row([ui_boton("Marcar visibles", ft.Icons.CHECK_BOX_OUTLINED, lambda e: marcar(True), "texto"),
                        ui_boton("Desmarcar", ft.Icons.CHECK_BOX_OUTLINE_BLANK_ROUNDED, lambda e: marcar(False), "texto"),
                        lbl_sel], spacing=6, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
                ft.Container(content=lista, border=ft.Border.all(1, UI["borde"]), border_radius=8, padding=6),
                ft.Row([dd_usr, dd_mot], spacing=8, wrap=True),
                ft.Text("Cada ubicación vuelve a contarse a ciegas. Si asigna a alguien que ya la contó, esa ubicación queda "
                        "sin mandar (debe ser otro usuario).", size=11, color=UI["texto_2"]),
            ], spacing=10, tight=True)),
            actions=[ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"),
                     ui_boton("Mandar a reconteo", _ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), enviar)],
            actions_alignment=ft.MainAxisAlignment.END))
        pintar()

    def _dialogo_reconteo_ns(self, skus=None):
        """Reconteo dirigido por NetSuite: todas las ubicaciones de los SKU cuya diferencia supera el umbral (script 125)."""
        ev = self.evento or {}
        if not self._ev_id or ev.get("estado") != "CONTEO":
            self._notificar("El inventario no está en conteo.", "#D97706")
            return
        if not ev.get("foto_ns_en"):
            self._notificar("Falta la foto de NetSuite: sin ella no hay diferencia contra NetSuite.", "#D97706")
            return
        grupos = [g for g in (self._skus_conc or []) if g.get("dif_ns")]
        fijo = skus is not None
        campo = dict(dense=True, width=190, bgcolor=UI["input"], border_color=UI["borde"],
                     text_style=ft.TextStyle(size=12, color=UI["texto"]), keyboard_type=ft.KeyboardType.NUMBER)
        txt_un = ft.TextField(label="Diferencia mayor a (UN)", value="12", **campo)
        txt_val = ft.TextField(label="o valor mayor a ($)", value="50000", **campo)
        lbl = ft.Text("", size=12.5, color=UI["texto"])
        lbl_det = ft.Text("", size=11.5, color=UI["texto_2"])
        elegidos = {"skus": []}

        def calcular(e=None):
            if fijo:
                sel = list(skus)
            else:
                try:
                    un = abs(float(txt_un.value or 0))
                    val = abs(float(txt_val.value or 0))
                except ValueError:
                    lbl.value = "Los umbrales deben ser números."
                    self._update()
                    return
                sel = [g["sku"] for g in grupos
                       if abs(g["dif_ns"]) > un or (val > 0 and abs(g.get("valor_dif_ns") or 0) > val)]
            elegidos["skus"] = sel
            if not sel:
                lbl.value, lbl_det.value = "Ningún SKU supera el umbral.", ""
                self._update()
                return
            try:
                r = self._rpc("wms_invgen_reconteo_por_sku", {"p_evento": self._ev_id, "p_skus": sel, "p_motivo": None,
                                                              "p_usuario": self._usuario(), "p_simular": True}) or {}
            except Exception as ex:
                msg = _error(ex)
                lbl.value = ("Falta ejecutar 125_invgen_picking_y_reconteo_netsuite.sql en Supabase."
                             if "wms_invgen_reconteo_por_sku" in msg else f"No se pudo calcular: {msg}")
                self._update()
                return
            lbl.value = f"{_n(len(sel))} SKU · {_n(r.get('ubicaciones'))} ubicaciones cerradas van a reconteo."
            lbl_det.value = (", ".join(sel[:15]) + (" …" if len(sel) > 15 else "")
                             + (f" · {_n(r.get('pendientes_o_en_reconteo'))} ubicaciones de esos SKU aún se están contando."
                                if r.get("pendientes_o_en_reconteo") else ""))
            self._update()

        def enviar(e=None):
            if not elegidos["skus"]:
                calcular()
                return
            try:
                r = self._rpc("wms_invgen_reconteo_por_sku", {
                    "p_evento": self._ev_id, "p_skus": elegidos["skus"], "p_usuario": self._usuario(), "p_simular": False,
                    "p_motivo": "Diferencia vs NetSuite" + ("" if fijo else f" > {txt_un.value} UN o ${txt_val.value}")}) or {}
            except Exception as ex:
                self._notificar(f"No se mandó a reconteo: {_error(ex)}", "#B91C1C")
                return
            self._cerrar_dialogo()
            self._notificar(f"{_n(r.get('ubicaciones'))} ubicaciones a reconteo ({_n(r.get('skus'))} SKU). "
                            "Asígnelas en Conteo en vivo › Reconteos.", "#047857")
            self.refrescar()

        for t in (txt_un, txt_val):
            t.on_change = calcular
        contenido = [ft.Text("Cada ubicación donde se contó o donde el WMS tenía esos SKU vuelve a contarse a ciegas, "
                             "por otro usuario. Los SKU que cuadran en cantidad (aunque cambie el lote) no se recuentan.",
                             size=12, color=UI["texto_2"])]
        if not fijo:
            contenido.append(ft.Row([txt_un, txt_val], spacing=10, wrap=True))
        contenido += [lbl, lbl_det]
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], title=ft.Text("Reconteo por diferencia vs NetSuite" if not fijo else f"Recontar {skus[0]}",
                                              size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=520, content=ft.Column(contenido, spacing=12, tight=True)),
            actions=[ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"),
                     ui_boton("Mandar a reconteo", _ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), enviar)],
            actions_alignment=ft.MainAxisAlignment.END))
        calcular()

    # ==================================================================
    # 3. conciliación y cierre
    # ==================================================================
    def _cargar_conciliacion(self):
        self.conciliacion = {}
        if self._ev_id:
            try:
                self.conciliacion = dict(self._rpc("wms_invgen_conciliacion", {"p_evento": self._ev_id}) or {})
            except Exception as ex:
                self._notificar(f"No se pudo calcular la conciliación: {_error(ex)}", "#B91C1C")
        self._pintar_conciliacion()

    @staticmethod
    def _clasificar(dw, dn):
        if not dw and not dn:
            return "OK"
        if dw and dn:
            return "AJUSTAR WMS Y NETSUITE"
        return "AJUSTAR SOLO WMS" if dw else "AJUSTAR SOLO NETSUITE"

    def _por_sku(self, filas, con_ns):
        """Suma los lotes de cada SKU. 'Cuadra, cambia el lote' = el total del SKU cuadra pero algún lote no."""
        grupos = {}
        for f in filas:
            g = grupos.setdefault(f.get("sku"), {"sku": f.get("sku"), "descripcion": f.get("descripcion"), "marca": f.get("marca"),
                                                 "lotes": 0, "fisico": 0, "wms": 0, "ns": 0, "dif_wms": 0, "dif_ns": 0,
                                                 "valor_dif_ns": 0, "lotes_con_dif": 0, "costo_unit": f.get("costo_unit")})
            g["lotes"] += 1
            g["fisico"] += _num(f.get("fisico"))
            g["wms"] += _num(f.get("wms"))
            g["ns"] += _num(f.get("ns"))
            g["dif_wms"] += _num(f.get("dif_wms"))
            g["dif_ns"] += _num(f.get("dif_ns"))
            g["valor_dif_ns"] += _num(f.get("valor_dif_ns"))
            g["lotes_con_dif"] += 1 if f.get("clasificacion") != "OK" else 0
        res = []
        for g in grupos.values():
            dn = round(g["dif_ns"]) if con_ns else 0
            g["dif_ns"] = round(g["dif_ns"]) if con_ns else None
            g["ns"] = g["ns"] if con_ns else None
            g["dif_wms"] = round(g["dif_wms"])
            g["clasificacion"] = self._clasificar(g["dif_wms"], dn)
            if g["clasificacion"] == "OK" and g["lotes_con_dif"]:
                g["clasificacion"] = "CUADRA, CAMBIA EL LOTE"
            if not dn:
                g["valor_dif_ns"] = 0
            res.append(g)
        res.sort(key=lambda g: (g["clasificacion"] == "OK", g["clasificacion"] == "CUADRA, CAMBIA EL LOTE",
                                -abs(g["valor_dif_ns"] or 0), -abs(g["dif_wms"]), str(g["sku"])))
        return res

    def _pintar_conciliacion(self):
        c = self.conciliacion or {}
        k, ks = c.get("kpi") or {}, c.get("kpi_sku") or {}
        ev = self.evento or {}
        self.k_exact_ubic.value = _pct(k.get("exactitud_ubicaciones"))
        self.d_exact_ubic.value = f"{_n(k.get('cerradas'))} de {_n(k.get('ubicaciones'))} ubicaciones cerradas"
        self.k_exact_wms.value = _pct(ks.get("exactitud_wms"))
        self.d_exact_wms.value = f"Dif. neta {_s(ks.get('dif_wms_neta'))} UN · absoluta {_n(ks.get('dif_wms_abs'))} UN"
        self.k_exact_ns.value = _pct(ks.get("exactitud_ns")) if ev.get("foto_ns_en") else "—"
        self.d_exact_ns.value = (f"Dif. neta {_s(ks.get('dif_ns_neta'))} UN · absoluta {_n(ks.get('dif_ns_abs'))} UN"
                                 if ev.get("foto_ns_en") else "Falta la foto de NetSuite")
        vn = ks.get("valor_ns_neto")
        self.k_valor.value = (("-" if float(vn) < 0 else "+" if float(vn) > 0 else "") + "$" + _n(abs(float(vn)))) if vn is not None else "—"
        self.d_valor.value = (f"Absoluta ${_n(ks.get('valor_ns_abs'))} (costo promedio NetSuite)"
                              if ks.get("valor_ns_abs") is not None else "Sin costo de NetSuite")
        self.btn_ajustar.disabled = ev.get("estado") != "CONTEO"
        self.btn_cerrar.disabled = ev.get("estado") != "AJUSTADO"
        tot, cer = int(k.get("ubicaciones") or 0), int(k.get("cerradas") or 0)
        n_dif = len(c.get("ubicaciones_dif") or [])
        self.lbl_cierre_estado.value = (f"{_n(cer)} de {_n(tot)} ubicaciones cerradas · {_n(max(tot - cer, 0))} por cerrar · "
                                        f"{_n(n_dif)} con diferencia confirmada") if tot else "Aún no hay ubicaciones para cerrar."
        self.barra_cierre.value = cer / tot if tot else 0
        if ev.get("estado") == "CONTEO" and tot and cer < tot:   # el servidor igual lo exige: así no se intenta antes de tiempo
            self.btn_ajustar.disabled = True
            self.btn_ajustar.tooltip = f"Faltan {_n(tot - cer)} ubicaciones por cerrar"
        else:
            self.btn_ajustar.tooltip = None
        est = ev.get("estado")
        self.lbl_cierre_siguiente.value = (
            "Inventario cerrado: solo consulta." if est == "CERRADO" else
            "Siguiente paso: cargue el CSV de ajuste en NetSuite (Informes) y luego «Cerrar inventario»." if est == "AJUSTADO" else
            "Siguiente paso: «Aplicar ajustes al WMS»." if tot and cer >= tot else
            "Faltan ubicaciones por cerrar (conteos o reconteos en Conteo en vivo). El detalle está en «Ver análisis completo».")

        con_ns = bool(ev.get("foto_ns_en"))
        skus = self._por_sku(c.get("filas") or [], con_ns)
        if skus:   # exactitud por SKU (todos los lotes sumados) junto a la de SKU-lote
            n = len(skus)
            ok_w = sum(1 for g in skus if not g["dif_wms"])
            self.d_exact_wms.value += f" · por SKU {_pct(ok_w / n)}"
            if con_ns:
                ok_n = sum(1 for g in skus if not g["dif_ns"])
                self.d_exact_ns.value += f" · por SKU {_pct(ok_n / n)}"
        filtro = self.dd_filtro_conc.value or "DIF"
        col_clas = {"OK": UI["exito"], "AJUSTAR SOLO WMS": UI["alerta"], "AJUSTAR SOLO NETSUITE": "#A78BFA",
                    "AJUSTAR WMS Y NETSUITE": UI["peligro"], "CUADRA, CAMBIA EL LOTE": UI["acento"]}
        lotes_de = {}
        for g in skus:
            lotes_de[g["sku"]] = g["clasificacion"]
        if filtro == "DIF":
            skus_f = [g for g in skus if g["clasificacion"] not in ("OK",)]
        elif filtro == "SOLO_LOTE":
            skus_f = [g for g in skus if g["clasificacion"] == "CUADRA, CAMBIA EL LOTE"]
        elif filtro != "TODO":
            skus_f = [g for g in skus if g["clasificacion"] == filtro]
        else:
            skus_f = skus
        q = str(self.txt_buscar_conc.value or "").strip().upper()
        if q:
            skus_f = [g for g in skus_f if q in f"{g['sku']} {g.get('descripcion') or ''}".upper()]
        self.t_conc_sku.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text(str(v), size=12, color=col)) for v, col in [
            (g["sku"], UI["texto"]), ((g.get("descripcion") or "")[:40], UI["texto_2"]),
            (f"{g['lotes']}" + (f" ({g['lotes_con_dif']} con dif.)" if g["lotes_con_dif"] else ""), UI["texto_2"]),
            (_n(g["fisico"]), UI["texto"]), (_n(g["wms"]), UI["texto"]),
            (_n(g["ns"]) if g["ns"] is not None else "—", UI["texto"]),
            (_s(g["dif_wms"]) if g["dif_wms"] else "0", UI["peligro"] if g["dif_wms"] else UI["texto_2"]),
            ((_s(g["dif_ns"]) if g["dif_ns"] else "0") if g["dif_ns"] is not None else "—",
             UI["peligro"] if g["dif_ns"] else UI["texto_2"]),
            (_s(g["valor_dif_ns"]) if g["valor_dif_ns"] else "—", UI["texto"]),
            (g["clasificacion"], col_clas.get(g["clasificacion"], UI["texto"]))]] + [ft.DataCell(
                ft.IconButton(_ic("REPLAY_ROUNDED", "REFRESH_ROUNDED"), icon_size=17, tooltip=f"Recontar {g['sku']} en todas sus ubicaciones",
                              on_click=lambda e, x=g["sku"]: self._dialogo_reconteo_ns([x]))
                if g["dif_ns"] and ev.get("estado") == "CONTEO" else ft.Text(""))]) for g in skus_f[:1500]] or [
            ft.DataRow(cells=[ft.DataCell(ft.Text("Sin SKU para este filtro." if skus else "Aún no hay datos para conciliar.",
                                                  size=12, color=UI["texto_2"]))] + [ft.DataCell(ft.Text("")) for _ in range(10)])]
        self._skus_conc = skus

        filas = c.get("filas") or []
        if filtro == "DIF":
            filas = [f for f in filas if f.get("clasificacion") != "OK"]
        elif filtro == "SOLO_LOTE":
            filas = [f for f in filas if lotes_de.get(f.get("sku")) == "CUADRA, CAMBIA EL LOTE"]
        elif filtro != "TODO":
            filas = [f for f in filas if f.get("clasificacion") == filtro]
        if q:
            filas = [f for f in filas if q in f"{f.get('sku')} {f.get('descripcion') or ''}".upper()]
        self.t_conc.rows = []
        for f in filas[:1500]:
            dw, dn = f.get("dif_wms") or 0, f.get("dif_ns")
            self.t_conc.rows.append(ft.DataRow(cells=[ft.DataCell(ft.Text(str(v), size=12, color=col)) for v, col in [
                (f.get("sku"), UI["texto"]), ((f.get("descripcion") or "")[:40], UI["texto_2"]),
                (_limpio(f.get("lote")) or "S/L", UI["texto"]),
                (_n(f.get("fisico")), UI["texto"]), (_n(f.get("wms")), UI["texto"]),
                (_n(f.get("ns")) if f.get("ns") is not None else "—", UI["texto"]),
                (_s(dw) if dw else "0", UI["peligro"] if dw else UI["texto_2"]),
                ((_s(dn) if dn else "0") if dn is not None else "—", UI["peligro"] if dn else UI["texto_2"]),
                (_s(f.get("valor_dif_ns")) if f.get("valor_dif_ns") else "—", UI["texto"]),
                (f.get("clasificacion"), col_clas.get(f.get("clasificacion"), UI["texto"]))]]))
        if not self.t_conc.rows:
            self.t_conc.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text("Sin filas para este filtro.", size=12, color=UI["texto_2"]))]
                                           + [ft.DataCell(ft.Text("")) for _ in range(9)])]
        self.t_ubic_dif.rows = []
        ubics_dif = sorted(c.get("ubicaciones_dif") or [], key=lambda u: (str(u.get("tipo") or "").upper() == "PICKING",
                                                                            str(u.get("ubicacion") or "")))
        for u in ubics_dif:
            dif = int(u.get("fisico_un") or 0) - int(u.get("sistema_un") or 0)
            if str(u.get("tipo") or "").upper() == "PICKING":
                u = {**u, "tipo": "Picking · carga inicial"}   # el WMS no registra las salidas: vale lo contado (script 125)
            self.t_ubic_dif.rows.append(ft.DataRow(
                on_select_change=lambda e, x=u.get("ubicacion"): self._detalle_ubicacion(x),
                cells=[ft.DataCell(ft.Text(str(v), size=12, color=col)) for v, col in [
                    (u.get("ubicacion"), UI["texto"]), (str(u.get("tipo") or "").title(), UI["texto_2"]), (u.get("conteo"), UI["texto"]),
                    (u.get("rondas"), UI["texto"]), (_n(u.get("sistema_un")), UI["texto"]), (_n(u.get("fisico_un")), UI["texto"]),
                    (_s(dif), UI["peligro"] if dif else UI["texto_2"])]]))
        self._update()

    def _aplicar_ajustes(self, e=None):
        c = (self.conciliacion or {}).get("kpi") or {}
        n_dif = len((self.conciliacion or {}).get("ubicaciones_dif") or [])

        def hacer():
            try:
                r = self._rpc("wms_invgen_aplicar_ajustes", {"p_evento": self._ev_id, "p_usuario": self._usuario()})
                self._notificar(f"Ajustes aplicados: {_n(r.get('ubicaciones_ajustadas'))} ubicaciones · "
                                f"{_n(r.get('movimientos_positivos'))} entradas y {_n(r.get('movimientos_negativos'))} salidas en el kardex.",
                                "#047857")
            except Exception as ex:
                self._notificar(f"No se aplicaron los ajustes: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._confirmar("Aplicar ajustes al WMS",
                        f"{n_dif} ubicaciones con diferencia confirmada quedarán exactamente como se contaron "
                        f"(kardex AJUSTE_INV_GENERAL con el código {(self.evento or {}).get('codigo')}). "
                        f"Requiere las {_n(c.get('ubicaciones'))} ubicaciones cerradas. No se puede deshacer.",
                        hacer, "Aplicar ajustes", "peligro")

    def _cerrar(self, e=None):
        def hacer():
            try:
                self._rpc("wms_invgen_cerrar", {"p_evento": self._ev_id, "p_usuario": self._usuario()})
                self._notificar("Inventario cerrado. Ya se puede reanudar la operación.", "#047857")
            except Exception as ex:
                self._notificar(f"No se pudo cerrar: {_error(ex)}", "#B91C1C")
            self.refrescar()
        self._confirmar("Cerrar inventario", "Confirme que el archivo de ajuste ya se cargó en NetSuite. "
                        "Al cerrar, el inventario queda solo para consulta.", hacer, "Cerrar inventario")

    def _foto_ns_lotes(self):
        """Filas de la foto de NetSuite con el nombre original del lote (lote_ns, script 130)."""
        try:
            return self._todo("wms_invgen_foto_ns", "sku,lote,lote_ns,vencimiento,cantidad", evento_id=self._ev_id)
        except Exception:
            return self._todo("wms_invgen_foto_ns", "sku,lote,vencimiento,cantidad", evento_id=self._ev_id)

    def _filas_ajuste_ns(self):
        ev = self.evento or {}
        ubic_ns = (ev.get("ns_ubicaciones") or [""])[0] if ev.get("ns_ubicaciones") else ""
        filas = []
        try:
            foto_ns = self._foto_ns_lotes()
        except Exception:
            foto_ns = []
        # Fecha corta (script 139): el lote contado como USA603 que llegó en una OC especial es USA603FC en NetSuite.
        # Se pasa al SKU FC y se suma por artículo + lote: así no salen dos ajustes que se anulan (+USA603 / -USA603FC).
        try:
            fc = {(str(x.get("sku_base") or "").strip().upper(), str(x.get("lote") or "").strip().upper()): str(x.get("sku_fc"))
                  for x in self._todo("wms_lotes_fecha_corta", "sku_base,lote,sku_fc")}
        except Exception:
            fc = {}
        agrupado = {}
        for f in (self.conciliacion or {}).get("filas") or []:
            dn = f.get("dif_ns")
            if dn is None:
                continue
            sku = str(f.get("sku") or "").strip().upper()
            lote = str(f.get("lote") or "").strip().upper()
            sku = fc.get((sku, lote), sku)
            g = agrupado.setdefault((sku, lote), {"f": f, "dif": 0.0, "fisico": 0, "ns": 0.0})
            g["dif"] += float(dn)
            g["fisico"] += int(f.get("fisico") or 0)
            g["ns"] += float(f.get("ns") or 0)
            # el costo y el nombre del lote, de preferencia los de la fila que ya viene con el SKU de NetSuite (FC)
            if f.get("costo_unit") is not None and (g["f"].get("costo_unit") is None
                                                    or str(f.get("sku") or "").strip().upper() == sku):
                g["f"] = f
        for (sku, _lote), g in agrupado.items():
            f, dn = g["f"], g["dif"]
            if int(round(dn)) == 0:
                continue
            filas.append({
                "ID externo": f"{ev.get('codigo')}",
                "Fecha": datetime.now().strftime("%d/%m/%Y"),
                "Ubicación": ubic_ns,
                "Artículo": sku,
                "Lote": nombre_lote_netsuite(foto_ns, sku, f.get("lote"), f.get("vencimiento")),
                "Vencimiento": str(f.get("vencimiento") or "")[:10],
                "Ajustar cantidad en": int(round(dn)),
                "Costo unitario": f.get("costo_unit") if f.get("costo_unit") is not None else "",
                "Memo": f"Inventario general {ev.get('codigo')} - físico {g['fisico']} vs NetSuite {int(round(g['ns']))}",
            })
        return filas

    def _csv_netsuite(self, e=None):
        if not self._ev_id:
            return
        if not (self.evento or {}).get("foto_ns_en"):
            self._notificar("Falta la foto de NetSuite: sin ella no se puede calcular el ajuste.", "#D97706")
            return
        if not self.conciliacion:
            self._cargar_conciliacion()
        filas = self._filas_ajuste_ns()
        if not filas:
            self._notificar("No hay diferencias con NetSuite: no se necesita ajuste.", "#047857")
            return
        os.makedirs("reportes_recepcion", exist_ok=True)
        ruta = os.path.join("reportes_recepcion", f"Ajuste_NetSuite_{(self.evento or {}).get('codigo')}_{datetime.now():%Y%m%d_%H%M}.csv")
        with open(ruta, "w", newline="", encoding="utf-8-sig") as fh:
            w = csv.DictWriter(fh, fieldnames=list(filas[0].keys()))
            w.writeheader()
            w.writerows(filas)
        self._notificar(f"Archivo de ajuste listo ({len(filas)} líneas). Cárguelo en NetSuite › Importar CSV › Ajuste de inventario.", "#047857")
        descargar_o_abrir_archivo(self.page, ruta)

    def _excel_diferencias(self, e=None):
        """Reporte corto para gerencia: resumen, diferencias por SKU-lote y ubicaciones con diferencia."""
        if not self._ev_id:
            return
        try:
            if not self.conciliacion:
                self._cargar_conciliacion()
            from openpyxl import Workbook
            from openpyxl.styles import Font, PatternFill, Alignment, Border, Side
            from openpyxl.utils import get_column_letter
            ev = self.evento or {}
            c = self.conciliacion or {}
            k, ks = c.get("kpi") or {}, c.get("kpi_sku") or {}
            con_ns = bool(ev.get("foto_ns_en"))
            difs = [f for f in c.get("filas") or [] if f.get("clasificacion") != "OK"]
            difs.sort(key=lambda f: -abs(float(f.get("valor_dif_ns") or 0) or float(f.get("dif_wms") or 0)))
            ubics = sorted(c.get("ubicaciones_dif") or [], key=lambda u: u.get("ubicacion") or "")

            wb = Workbook()
            AZUL, GRIS = "1F3864", "D9E1F2"
            f_tit = Font(name="Arial", bold=True, size=14, color=AZUL)
            f_enc = Font(name="Arial", bold=True, color="FFFFFF")
            f_txt = Font(name="Arial", size=10)
            f_neg = Font(name="Arial", size=10, bold=True)
            borde = Border(bottom=Side(style="thin", color="BFBFBF"))
            n_entero, n_dif, n_pct, n_peso = "#,##0", "+#,##0;-#,##0;0", "0.0%", "$#,##0;-$#,##0;-"

            def encabezado(ws, fila, cols):
                for i, t in enumerate(cols, start=1):
                    cel = ws.cell(row=fila, column=i, value=t)
                    cel.font, cel.fill = f_enc, PatternFill("solid", fgColor=AZUL)
                    cel.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)

            # --- Resumen
            ws = wb.active
            ws.title = "Resumen"
            ws["A1"] = f"Reporte de diferencias · Inventario {ev.get('codigo') or ''}"
            ws["A1"].font = f_tit
            ws["A2"] = f"{ev.get('nombre') or ''} · {ev.get('bodega') or ''} · generado {datetime.now():%d/%m/%Y %H:%M} por {self._usuario()}"
            ws["A2"].font = Font(name="Arial", size=10, italic=True, color="595959")
            filas_res = [
                ("Estado del inventario", ev.get("estado"), None),
                ("Ubicaciones del inventario", k.get("ubicaciones"), n_entero),
                ("Ubicaciones cerradas", k.get("cerradas"), n_entero),
                ("Ubicaciones con diferencia confirmada", len(ubics), n_entero),
                ("Exactitud de ubicaciones (IRA)", k.get("exactitud_ubicaciones"), n_pct),
                ("Exactitud SKU-lote vs WMS", ks.get("exactitud_wms"), n_pct),
                ("Unidades contadas (físico)", ks.get("unidades_fisico"), n_entero),
                ("Unidades según WMS", ks.get("unidades_wms"), n_entero),
                ("Diferencia WMS neta (UN)", ks.get("dif_wms_neta"), n_dif),
                ("Diferencia WMS absoluta (UN)", ks.get("dif_wms_abs"), n_entero),
            ]
            if con_ns:
                filas_res += [
                    ("Exactitud SKU-lote vs NetSuite", ks.get("exactitud_ns"), n_pct),
                    ("Unidades según NetSuite", ks.get("unidades_ns"), n_entero),
                    ("Diferencia NetSuite neta (UN)", ks.get("dif_ns_neta"), n_dif),
                    ("Diferencia NetSuite absoluta (UN)", ks.get("dif_ns_abs"), n_entero),
                    ("Diferencia NetSuite valorizada neta ($)", ks.get("valor_ns_neto"), n_peso),
                    ("Diferencia NetSuite valorizada absoluta ($)", ks.get("valor_ns_abs"), n_peso),
                ]
            else:
                filas_res.append(("NetSuite", "Sin foto de NetSuite: solo se compara contra el WMS", None))
            filas_res.append(("SKU-lote con diferencia", len(difs), n_entero))
            encabezado(ws, 4, ["Indicador", "Valor"])
            for i, (t, v, fmt) in enumerate(filas_res, start=5):
                a, b = ws.cell(row=i, column=1, value=t), ws.cell(row=i, column=2, value=v)
                a.font, b.font, a.border, b.border = f_txt, f_neg, borde, borde
                if fmt and v is not None:
                    b.number_format = fmt
                b.alignment = Alignment(horizontal="right")
            ws.column_dimensions["A"].width, ws.column_dimensions["B"].width = 44, 26
            ws.freeze_panes = "A5"

            # --- Diferencias por SKU (todos los lotes sumados)
            ws_s = wb.create_sheet("Diferencias por SKU")
            cols_s = ["SKU", "Descripción", "Lotes", "Físico", "WMS", "Dif. WMS"] + \
                (["NetSuite", "Dif. NetSuite", "Valor dif. NS ($)"] if con_ns else []) + ["Clasificación"]
            encabezado(ws_s, 1, cols_s)
            grupos = [g for g in self._por_sku(c.get("filas") or [], con_ns) if g["clasificacion"] != "OK"]
            for r, g in enumerate(grupos, start=2):
                vals = [g["sku"], g.get("descripcion"), g["lotes"], g["fisico"], g["wms"], g["dif_wms"]]
                if con_ns:
                    vals += [g["ns"], g["dif_ns"], g["valor_dif_ns"]]
                vals.append(g["clasificacion"])
                for cidx, v in enumerate(vals, start=1):
                    ws_s.cell(row=r, column=cidx, value=v).font = f_txt
            for cidx, nombre in enumerate(cols_s, start=1):
                fmt = {"Físico": n_entero, "WMS": n_entero, "NetSuite": n_entero, "Dif. WMS": n_dif,
                       "Dif. NetSuite": n_dif, "Valor dif. NS ($)": n_peso, "Lotes": n_entero}.get(nombre)
                if fmt:
                    for fila in ws_s.iter_rows(min_row=2, min_col=cidx, max_col=cidx):
                        fila[0].number_format = fmt
                ws_s.column_dimensions[get_column_letter(cidx)].width = {"Descripción": 42, "Clasificación": 26, "SKU": 16}.get(nombre, 13)
            ws_s.freeze_panes = "B2"
            if not grupos:
                ws_s.cell(row=2, column=1, value="Sin diferencias por SKU.").font = f_txt

            # --- Diferencias por SKU y lote
            ws2 = wb.create_sheet("Diferencias SKU-lote")
            cols = ["SKU", "Descripción", "Lote", "Vencimiento", "Físico", "WMS", "Dif. WMS"]
            if con_ns:
                cols += ["NetSuite", "Dif. NetSuite", "Valor dif. NS ($)"]
            cols.append("Acción sugerida")
            encabezado(ws2, 1, cols)
            for r, f in enumerate(difs, start=2):
                vals = [f.get("sku"), f.get("descripcion"), f.get("lote"), str(f.get("vencimiento") or "")[:10],
                        f.get("fisico"), f.get("wms"), f.get("dif_wms")]
                if con_ns:
                    vals += [f.get("ns"), f.get("dif_ns"), f.get("valor_dif_ns")]
                vals.append(f.get("clasificacion"))
                for cidx, v in enumerate(vals, start=1):
                    cel = ws2.cell(row=r, column=cidx, value=v)
                    cel.font = f_txt
            ultima = len(difs) + 1
            if difs:
                tot = ultima + 1
                ws2.cell(row=tot, column=1, value="TOTAL").font = f_neg
                for cidx, nombre in enumerate(cols, start=1):
                    if nombre in ("Físico", "WMS", "Dif. WMS", "NetSuite", "Dif. NetSuite", "Valor dif. NS ($)"):
                        letra = get_column_letter(cidx)
                        cel = ws2.cell(row=tot, column=cidx, value=f"=SUM({letra}2:{letra}{ultima})")
                        cel.font = f_neg
                        cel.fill = PatternFill("solid", fgColor=GRIS)
            for cidx, nombre in enumerate(cols, start=1):
                letra = get_column_letter(cidx)
                fmt = {"Físico": n_entero, "WMS": n_entero, "NetSuite": n_entero, "Dif. WMS": n_dif,
                       "Dif. NetSuite": n_dif, "Valor dif. NS ($)": n_peso}.get(nombre)
                if fmt:
                    for fila in ws2.iter_rows(min_row=2, min_col=cidx, max_col=cidx):
                        fila[0].number_format = fmt
                ws2.column_dimensions[letra].width = {"Descripción": 42, "Acción sugerida": 26, "SKU": 16}.get(nombre, 13)
            ws2.freeze_panes = "B2"
            if not difs:
                ws2.cell(row=2, column=1, value="Sin diferencias por SKU-lote.").font = f_txt

            # --- Ubicaciones con diferencia
            ws3 = wb.create_sheet("Ubicaciones con diferencia")
            cols3 = ["Ubicación", "Tipo", "ID conteo final", "Rondas", "Sistema UN", "Físico UN", "Diferencia UN"]
            encabezado(ws3, 1, cols3)
            for r, u in enumerate(ubics, start=2):
                vals = [u.get("ubicacion"), str(u.get("tipo") or "").title(), u.get("conteo"), u.get("rondas"),
                        int(u.get("sistema_un") or 0), int(u.get("fisico_un") or 0), None]
                for cidx, v in enumerate(vals, start=1):
                    ws3.cell(row=r, column=cidx, value=v).font = f_txt
                ws3.cell(row=r, column=7, value=f"=F{r}-E{r}").font = f_neg
                for cidx in (5, 6):
                    ws3.cell(row=r, column=cidx).number_format = n_entero
                ws3.cell(row=r, column=7).number_format = n_dif
            if not ubics:
                ws3.cell(row=2, column=1, value="Sin ubicaciones con diferencia confirmada.").font = f_txt
            for cidx, ancho in enumerate([14, 12, 16, 9, 13, 13, 15], start=1):
                ws3.column_dimensions[get_column_letter(cidx)].width = ancho
            ws3.freeze_panes = "A2"

            os.makedirs("reportes_recepcion", exist_ok=True)
            ruta = os.path.join("reportes_recepcion", f"Diferencias_{ev.get('codigo')}_{datetime.now():%Y%m%d_%H%M}.xlsx")
            wb.save(ruta)
            self._notificar(f"Reporte de diferencias listo: {len(difs)} SKU-lote y {len(ubics)} ubicaciones.", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"Error generando el reporte de diferencias: {_error(ex)}", "#B91C1C")

    # ------------------------------------------------------------------
    # ¿Listo para fotografiar? (solo lectura)
    # ------------------------------------------------------------------
    def _revisar_previo(self, actualizar: bool = True):
        bod = self._bodega()
        d = {"andén": [], "fuera": [], "negativos": [], "oc": [], "kpis": {}, "error": ""}
        try:
            dash = dict(self._rpc("wms_dashboard_resumen", {"p_bodega": bod, "p_dias": 1}) or {})
            d["kpis"] = dash.get("kpis") or {}
            d["oc"] = list(dash.get("oc_abiertas") or [])
        except Exception as ex:
            d["error"] = f"panel: {_error(ex)}"
        try:
            d["andén"] = [str(x.get("lpn") if isinstance(x, dict) else x) for x in (self._rpc("wms_lpns_en_anden", {"p_bodega": bod}) or [])]
        except Exception:
            d["andén"] = None
        try:
            registradas = {str(u.get("codigo_ubicacion") or "").strip().upper()
                           for u in self._todo("bodega_ubicaciones", "codigo_ubicacion", bodega=bod)}
            stock = self._todo("bodega_inventario_ubicacion", "codigo_ubicacion,sku,lote,lpn,cantidad_unidades", bodega=bod)
            for r in stock:
                q = int(r.get("cantidad_unidades") or 0)
                if q < 0:
                    d["negativos"].append(r)
                elif q > 0 and str(r.get("codigo_ubicacion") or "").strip().upper() not in registradas:
                    d["fuera"].append(r)
        except Exception as ex:
            d["error"] = (d["error"] + " · " if d["error"] else "") + f"stock: {_error(ex)}"
        self._previo = d
        k = d["kpis"]
        n_anden = len(d["andén"]) if d["andén"] is not None else int(k.get("anden") or 0)
        un_fuera = sum(int(r.get("cantidad_unidades") or 0) for r in d["fuera"])
        ub_fuera = len({str(r.get("codigo_ubicacion") or "").strip().upper() for r in d["fuera"]})
        en_proceso = int(k.get("ov_picking") or 0) + int(k.get("ov_packing") or 0) + int(k.get("ov_por_facturar") or 0)
        items = [
            ("critico" if n_anden else "ok", "Pallets en andén sin ubicar", _n(n_anden),
             "No entran en la foto así como están. El día de la toma, el script 114 los pasa a ZONA-ANDEN y así entran."),
            ("critico" if d["fuera"] else "ok", "Stock en ubicaciones que no existen en el maestro de ubicaciones",
             f"{_n(un_fuera)} UN" if d["fuera"] else "0",
             (f"{_n(len(d['fuera']))} registros en {_n(ub_fuera)} ubicaciones. No entran en la foto: crear la ubicación o mover el stock."
              if d["fuera"] else "Todo el stock está en ubicaciones registradas.")),
            ("critico" if d["negativos"] else "ok", "Registros de stock negativo", _n(len(d["negativos"])),
             "Un negativo es un error del WMS: revisarlo antes del conteo." if d["negativos"] else "Sin negativos."),
            ("aviso" if d["oc"] else "ok", "Recepciones abiertas", _n(len(d["oc"])),
             "Terminar y cerrar, o dejar su mercadería separada y fuera del conteo." if d["oc"] else "Sin recepciones abiertas."),
            ("aviso" if en_proceso else "ok", "Pedidos en picking, packing o por facturar", _n(en_proceso),
             (f"{_n(k.get('ov_picking'))} en picking · {_n(k.get('ov_packing'))} en packing · {_n(k.get('ov_por_facturar'))} por facturar. "
              "Terminar o pausar: si salen después de la foto, generan diferencias.") if en_proceso else "Sin pedidos en proceso."),
            ("aviso" if int(k.get("ov_en_transito") or 0) else "ok", "Traslados en tránsito", _n(k.get("ov_en_transito")),
             "Mercadería que salió y aún no se recibe en destino: no está en ninguna de las dos bodegas."
             if int(k.get("ov_en_transito") or 0) else "Sin traslados en tránsito."),
        ]
        colores = {"ok": UI["exito"], "aviso": UI["alerta"], "critico": UI["peligro"]}
        iconos = {"ok": ft.Icons.CHECK_CIRCLE_ROUNDED, "aviso": ft.Icons.WARNING_AMBER_ROUNDED, "critico": ft.Icons.REPORT_ROUNDED}
        # Lo pendiente va completo (con su explicación); lo que ya está bien queda en una sola fila de chips
        pendientes = [it for it in items if it[0] != "ok"]
        en_orden = [it for it in items if it[0] == "ok"]
        self.col_previo.controls = [ft.Container(
            padding=ft.Padding.symmetric(horizontal=10, vertical=8), border_radius=8, bgcolor=UI["card_alt"],
            content=ft.Row([
                ft.Icon(iconos[nv], size=18, color=colores[nv]),
                ft.Column([ft.Text(t, size=12.5, weight=ft.FontWeight.W_600, color=UI["texto"]),
                           ft.Text(det, size=11, color=UI["texto_2"])], spacing=1, tight=True, expand=True),
                ft.Text(v, size=14, weight=ft.FontWeight.W_700, color=colores[nv]),
            ], spacing=10, vertical_alignment=ft.CrossAxisAlignment.CENTER)) for nv, t, v, det in pendientes]
        if en_orden:
            self.col_previo.controls.append(ft.Row([
                ft.Text("En orden:", size=11.5, color=UI["texto_2"]),
                *[ft.Container(
                    padding=ft.Padding.symmetric(horizontal=8, vertical=4), border_radius=12, bgcolor=UI["card_alt"],
                    tooltip=det,
                    content=ft.Row([ft.Icon(iconos["ok"], size=14, color=colores["ok"]),
                                    ft.Text(t, size=11.5, color=UI["texto"])], spacing=5, tight=True))
                  for _nv, t, _v, det in en_orden],
            ], spacing=6, wrap=True, run_spacing=6, vertical_alignment=ft.CrossAxisAlignment.CENTER))
        n_crit = sum(1 for it in items if it[0] == "critico")
        self.lbl_previo.value = (f"Revisado {datetime.now():%H:%M} · " +
                                 (f"{n_crit} punto(s) a resolver antes de la foto" if n_crit else "listo para fotografiar") +
                                 (f" · aviso: {d['error']}" if d["error"] else ""))
        if actualizar:
            self._update()

    def _excel_previo(self):
        d = self._previo or {}
        if not d:
            self._revisar_previo()
            d = self._previo or {}
        try:
            hojas = [
                ("Pallets en andén", pd.DataFrame({"LPN": d.get("andén") or []})),
                ("Fuera de ubicaciones", pd.DataFrame([{"Ubicación": r.get("codigo_ubicacion"), "SKU": r.get("sku"), "Lote": r.get("lote"),
                                                        "LPN": r.get("lpn"), "Unidades": r.get("cantidad_unidades")}
                                                       for r in d.get("fuera") or []])),
                ("Stock negativo", pd.DataFrame([{"Ubicación": r.get("codigo_ubicacion"), "SKU": r.get("sku"), "Lote": r.get("lote"),
                                                  "LPN": r.get("lpn"), "Unidades": r.get("cantidad_unidades")}
                                                 for r in d.get("negativos") or []])),
                ("Recepciones abiertas", pd.DataFrame([{"OC / recepción": o.get("codigo"), "Proveedor": o.get("proveedor"),
                                                        "Pallets": o.get("lpns"), "Unidades": o.get("unidades"), "Estado": o.get("estado")}
                                                       for o in d.get("oc") or []])),
            ]
            os.makedirs("reportes_recepcion", exist_ok=True)
            ruta = os.path.join("reportes_recepcion", f"Previo_inventario_{self._bodega().replace(' ', '_')}_{datetime.now():%Y%m%d_%H%M}.xlsx")
            from openpyxl.styles import Font, PatternFill
            from openpyxl.utils import get_column_letter
            with pd.ExcelWriter(ruta, engine="openpyxl") as xw:
                for hoja, df in hojas:
                    (df if not df.empty else pd.DataFrame({"Sin registros": []})).to_excel(xw, sheet_name=hoja, index=False)
                    ws = xw.sheets[hoja]
                    for cel in ws[1]:
                        cel.font = Font(name="Arial", bold=True, color="FFFFFF")
                        cel.fill = PatternFill("solid", fgColor="1F3864")
                    for i in range(1, ws.max_column + 1):
                        ws.column_dimensions[get_column_letter(i)].width = 22
                    ws.freeze_panes = "A2"
            self._notificar(f"Excel generado: {os.path.basename(ruta)}", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"Error generando el Excel: {_error(ex)}", "#B91C1C")

    # ------------------------------------------------------------------
    # Desempeño por contador (solo lectura)
    # ------------------------------------------------------------------
    def _desempeno(self) -> list:
        """Por contador: ubicaciones contadas y cuántas veces su conteo coincidió con el resultado final de la ubicación.
        La comparación usa la misma firma que el WMS (LPN + SKU + lote en altura/otras; SKU + lote en picking)."""
        if not self._ev_id:
            return []
        tareas = [t for t in self._todo("wms_invgen_tareas", "id,ubicacion,tipo,ronda,contado_por,contado_en,estado",
                                        evento_id=self._ev_id) if t.get("contado_en") and t.get("estado") != "ANULADA"]
        conteos = self._todo("wms_invgen_conteos", "tarea_id,lpn,sku,lote,unidades,hallazgo", evento_id=self._ev_id)
        finales = {u.get("ubicacion"): u.get("tarea_final")
                   for u in self._todo("wms_invgen_ubicaciones", "ubicacion,estado,tarea_final", evento_id=self._ev_id)
                   if u.get("estado") in ("OK", "DIFERENCIA") and u.get("tarea_final")}
        tipo = {t["id"]: t.get("tipo") for t in tareas}
        firma, hallazgos = {}, {}
        for c in conteos:
            tid = c.get("tarea_id")
            clave = ("" if tipo.get(tid) == "PICKING" else str(c.get("lpn") or "").upper() + "|") + f"{c.get('sku')}|{c.get('lote')}"
            f = firma.setdefault(tid, {})
            f[clave] = f.get(clave, 0) + int(c.get("unidades") or 0)
            if c.get("hallazgo"):
                hallazgos[tid] = True
        norma = lambda tid: tuple(sorted((k, v) for k, v in (firma.get(tid) or {}).items() if v))
        por = {}
        for t in tareas:
            u = str(t.get("contado_por") or "—").upper()
            r = por.setdefault(u, {"contador": u, "contadas": 0, "reconteos": 0, "evaluadas": 0, "coinciden": 0,
                                   "a_reconteo": 0, "hallazgos": 0, "horas": []})
            r["contadas"] += 1
            r["reconteos"] += 1 if int(t.get("ronda") or 1) > 1 else 0
            r["a_reconteo"] += 1 if t.get("estado") == "DIFERENCIA" else 0
            r["hallazgos"] += 1 if hallazgos.get(t["id"]) else 0
            r["horas"].append(str(t.get("contado_en")))
            fin = finales.get(t.get("ubicacion"))
            if fin:
                r["evaluadas"] += 1
                r["coinciden"] += 1 if (fin == t["id"] or norma(fin) == norma(t["id"])) else 0
        salida = []
        for r in por.values():
            hs = sorted(r.pop("horas"))
            ritmo = None
            try:
                a = datetime.fromisoformat(hs[0].replace("Z", "+00:00"))
                b = datetime.fromisoformat(hs[-1].replace("Z", "+00:00"))
                if len(hs) > 1 and b > a:
                    ritmo = round(r["contadas"] / max((b - a).total_seconds() / 3600, 0.25), 1)
            except Exception:
                pass
            r.update(ritmo=ritmo, primero=hs[0] if hs else None, ultimo=hs[-1] if hs else None,
                     exactitud=(r["coinciden"] / r["evaluadas"]) if r["evaluadas"] else None)
            salida.append(r)
        return sorted(salida, key=lambda x: (-(x["contadas"]), x["contador"]))

    def _pintar_desempeno(self):
        try:
            filas = self._desempeno()
        except Exception as ex:
            self._notificar(f"No se pudo calcular el desempeño: {_error(ex)}", "#B91C1C")
            return
        self.t_desemp.rows = []
        for r in filas:
            ex = r.get("exactitud")
            col = UI["texto_2"] if ex is None else (UI["exito"] if ex >= 0.98 else UI["alerta"] if ex >= 0.95 else UI["peligro"])
            self.t_desemp.rows.append(ft.DataRow(cells=[ft.DataCell(ft.Text(str(v), size=12, color=c)) for v, c in [
                (r["contador"], UI["texto"]), (_n(r["contadas"]), UI["texto"]), (_n(r["reconteos"]), UI["texto"]),
                (_n(r["evaluadas"]), UI["texto"]), (_n(r["coinciden"]), UI["texto"]),
                (_pct(ex) if ex is not None else "—", col), (_n(r["a_reconteo"]), UI["texto"]), (_n(r["hallazgos"]), UI["texto"]),
                (str(r["ritmo"]).replace(".", ",") if r["ritmo"] is not None else "—", UI["texto"]),
                (formatear_fecha_hora_chile(r["primero"]) if r["primero"] else "—", UI["texto_2"]),
                (formatear_fecha_hora_chile(r["ultimo"]) if r["ultimo"] else "—", UI["texto_2"])]]))
        if not self.t_desemp.rows:
            self.t_desemp.rows = [ft.DataRow(cells=[ft.DataCell(ft.Text("Todavía no hay conteos.", size=12, color=UI["texto_2"]))]
                                             + [ft.DataCell(ft.Text("")) for _ in range(10)])]
        self.lbl_desemp.value = (f"Calculado {datetime.now():%H:%M} · verde ≥ 98 % · amarillo 95–98 % · rojo < 95 %. "
                                 "Una exactitud baja indica a quién reforzar o reasignar.")
        self._update()

    # ------------------------------------------------------------------
    # Acta de cierre en PDF (informativa, sin firmas)
    # ------------------------------------------------------------------
    def _acta_pdf(self, e=None):
        ev = self.evento or {}
        if not self._ev_id:
            return
        self._notificar("Preparando el acta en PDF...", "#0284C7")
        try:
            from reportlab.lib import colors
            from reportlab.lib.pagesizes import A4
            from reportlab.lib.styles import ParagraphStyle
            from reportlab.lib.units import mm
            from reportlab.platypus import Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle

            if not self.conciliacion:
                self._cargar_conciliacion()
            c = self.conciliacion or {}
            k, ks = c.get("kpi") or {}, c.get("kpi_sku") or {}
            tb = dict(self._rpc("wms_invgen_tablero", {"p_evento": self._ev_id}) or {})
            res = tb.get("resumen") or {}
            equipo = self._desempeno()
            hay_ns = bool(ev.get("foto_ns_en"))
            fh = lambda v: formatear_fecha_hora_chile(v) if v else "—"
            pct = lambda v: _pct(v) if v is not None else "—"
            pesos = lambda v: "—" if v is None else ("-" if float(v) < 0 else "") + "$" + _n(abs(float(v)))

            AZ = colors.HexColor("#1F3864")
            st_t = ParagraphStyle("t", fontName="Helvetica-Bold", fontSize=16, leading=20, textColor=AZ)
            st_s = ParagraphStyle("s", fontName="Helvetica", fontSize=9, leading=12, textColor=colors.HexColor("#475569"))
            st_h = ParagraphStyle("h", fontName="Helvetica-Bold", fontSize=11, leading=14, textColor=AZ, spaceBefore=10, spaceAfter=4,
                                  keepWithNext=1)
            st_p = ParagraphStyle("p", fontName="Helvetica", fontSize=8.5, leading=11)
            st_c = ParagraphStyle("c", fontName="Helvetica", fontSize=7.5, leading=9)

            def tabla(datos, anchos, num_desde=None, cabecera=True, num_hasta=-1):
                filas = [[Paragraph(str(x), st_c) if isinstance(x, str) and len(x) > 45 else x for x in f] for f in datos]
                t = Table(filas, colWidths=anchos, repeatRows=1 if cabecera else 0)
                estilo = [("FONT", (0, 0), (-1, -1), "Helvetica", 7.5), ("GRID", (0, 0), (-1, -1), 0.25, colors.HexColor("#CBD5E1")),
                          ("VALIGN", (0, 0), (-1, -1), "MIDDLE"), ("TOPPADDING", (0, 0), (-1, -1), 2), ("BOTTOMPADDING", (0, 0), (-1, -1), 2)]
                if cabecera:
                    estilo += [("BACKGROUND", (0, 0), (-1, 0), AZ), ("TEXTCOLOR", (0, 0), (-1, 0), colors.white),
                               ("FONT", (0, 0), (-1, 0), "Helvetica-Bold", 7.5)]
                else:
                    estilo += [("FONT", (0, 0), (0, -1), "Helvetica-Bold", 8), ("FONT", (1, 0), (-1, -1), "Helvetica", 8),
                               ("BACKGROUND", (0, 0), (0, -1), colors.HexColor("#F1F5F9"))]
                if num_desde is not None:
                    estilo.append(("ALIGN", (num_desde, 1 if cabecera else 0), (num_hasta, -1), "RIGHT"))
                t.setStyle(TableStyle(estilo))
                return t

            mov = int(tb.get("movimientos_post_foto") or 0)
            hist = [
                ["Inventario", f"{ev.get('codigo')} · {ev.get('nombre') or ''}"], ["Bodega", ev.get("bodega")],
                ["Estado", ev.get("estado")], ["Creado", f"{fh(ev.get('creado_en'))} por {ev.get('creado_por') or '—'}"],
                ["Foto WMS (corte)", f"{fh(ev.get('foto_wms_en'))} por {ev.get('foto_wms_por') or '—'}"],
                ["Foto NetSuite", f"{fh(ev.get('foto_ns_en'))} por {ev.get('foto_ns_por') or '—'}" if hay_ns else "No se tomó"],
                ["Ubicaciones NetSuite", ", ".join(ev.get("ns_ubicaciones") or []) or "—"],
                ["Ajustes aplicados", f"{fh(ev.get('ajustado_en'))} por {ev.get('ajustado_por') or '—'}" if ev.get("ajustado_en") else "No"],
                ["Cierre", f"{fh(ev.get('cerrado_en'))} por {ev.get('cerrado_por') or '—'}" if ev.get("cerrado_en") else "No cerrado"],
                ["Movimientos después de la foto", "Ninguno: la bodega estuvo detenida" if not mov else
                 f"{_n(mov)} movimiento(s) en el kardex después de la foto (revisar)"],
            ]
            avance = [
                ["Ubicaciones del inventario", _n(res.get("ubicaciones"))], ["Cerradas sin diferencia (OK)", _n(res.get("ok"))],
                ["Con diferencia confirmada", _n(res.get("diferencia"))], ["Vacías confirmadas", _n(res.get("vacias"))],
                ["Pendientes", _n(res.get("pendientes"))], ["En reconteo", _n(res.get("en_reconteo"))],
            ]
            ind = [
                ["Indicador", "Resultado", "Detalle"],
                ["Exactitud de ubicaciones (IRA)", pct(k.get("exactitud_ubicaciones")),
                 f"{_n(k.get('cerradas'))} de {_n(k.get('ubicaciones'))} ubicaciones cerradas"],
                ["Exactitud SKU-lote WMS", pct(ks.get("exactitud_wms")),
                 f"{_n(ks.get('ok_wms'))} de {_n(ks.get('skus_lote'))} SKU-lote sin diferencia"],
                ["Exactitud SKU-lote NetSuite", pct(ks.get("exactitud_ns")) if hay_ns else "—",
                 f"{_n(ks.get('ok_ns'))} de {_n(ks.get('skus_lote'))} SKU-lote sin diferencia" if hay_ns else "Sin foto de NetSuite"],
                ["Unidades físico / WMS / NetSuite", _n(ks.get("unidades_fisico")),
                 f"WMS {_n(ks.get('unidades_wms'))} · NetSuite {_n(ks.get('unidades_ns')) if hay_ns else '—'}"],
                ["Diferencia vs WMS (UN)", _s(ks.get("dif_wms_neta")), f"absoluta {_n(ks.get('dif_wms_abs'))} UN"],
                ["Diferencia vs NetSuite (UN)", _s(ks.get("dif_ns_neta")) if hay_ns else "—",
                 f"absoluta {_n(ks.get('dif_ns_abs'))} UN" if hay_ns else ""],
                ["Diferencia NetSuite valorizada", pesos(ks.get("valor_ns_neto")) if hay_ns else "—",
                 f"absoluta {pesos(ks.get('valor_ns_abs'))} · costo promedio NetSuite" if hay_ns else ""],
            ]
            eq = [["Contador", "Contadas", "Reconteos", "Evaluadas", "Coinciden", "Exactitud", "A reconteo", "Hallazgos", "Ritmo/h"]]
            for r in equipo:
                eq.append([r["contador"], _n(r["contadas"]), _n(r["reconteos"]), _n(r["evaluadas"]), _n(r["coinciden"]),
                           pct(r["exactitud"]), _n(r["a_reconteo"]), _n(r["hallazgos"]),
                           str(r["ritmo"]).replace(".", ",") if r["ritmo"] is not None else "—"])
            difs = [f for f in c.get("filas") or [] if f.get("clasificacion") != "OK"]
            difs.sort(key=lambda f: -abs(float(f.get("valor_dif_ns") or 0)) if hay_ns else -abs(float(f.get("dif_wms") or 0)))
            MAX = 60
            df = [["SKU", "Descripción", "Lote", "Físico", "WMS", "NetSuite", "Dif. NS", "Valor dif. NS", "Clasificación"]]
            for f in difs[:MAX]:
                df.append([f.get("sku"), (f.get("descripcion") or "")[:30], f.get("lote"), _n(f.get("fisico")), _n(f.get("wms")),
                           _n(f.get("ns")) if f.get("ns") is not None else "—",
                           _s(f.get("dif_ns")) if f.get("dif_ns") is not None else "—",
                           pesos(f.get("valor_dif_ns")) if f.get("valor_dif_ns") is not None else "—",
                           str(f.get("clasificacion") or "").replace("AJUSTAR ", "").capitalize()])
            ub = [["Ubicación", "Tipo", "ID conteo final", "Rondas", "Sistema UN", "Físico UN", "Dif."]]
            for u in (c.get("ubicaciones_dif") or [])[:MAX]:
                dif = int(u.get("fisico_un") or 0) - int(u.get("sistema_un") or 0)
                ub.append([u.get("ubicacion"), str(u.get("tipo") or "").title(), u.get("conteo"), u.get("rondas"),
                           _n(u.get("sistema_un")), _n(u.get("fisico_un")), _s(dif)])

            os.makedirs("reportes_recepcion", exist_ok=True)
            ruta = os.path.join("reportes_recepcion", f"Acta_Inventario_{ev.get('codigo')}_{datetime.now():%Y%m%d_%H%M}.pdf")
            generado = f"Generado el {datetime.now():%d/%m/%Y %H:%M} por {self._usuario()} · Ludipek WMS"

            def pie(cv, doc):
                cv.saveState()
                cv.setFont("Helvetica", 7)
                cv.setFillColor(colors.HexColor("#64748B"))
                cv.drawString(15 * mm, 10 * mm, f"Acta de inventario general {ev.get('codigo')} · documento informativo · {generado}")
                cv.drawRightString(A4[0] - 15 * mm, 10 * mm, f"Página {doc.page}")
                cv.restoreState()

            ancho = A4[0] - 30 * mm
            h = [Paragraph("Acta de inventario general", st_t),
                 Paragraph(f"{ev.get('codigo')} · {ev.get('bodega')} · documento informativo", st_s), Spacer(1, 6),
                 Paragraph("1. Datos del inventario", st_h), tabla(hist, [55 * mm, ancho - 55 * mm], cabecera=False),
                 Paragraph("2. Avance", st_h), tabla(avance, [70 * mm, 30 * mm], num_desde=1, cabecera=False),
                 Paragraph("3. Indicadores", st_h), tabla(ind, [58 * mm, 30 * mm, ancho - 88 * mm], num_desde=1, num_hasta=1),
                 Paragraph("Exactitud de ubicaciones: ubicaciones sin diferencia sobre las contadas. Exactitud SKU-lote: SKU-lote donde "
                           "el físico coincide con el sistema. Diferencia valorizada: (físico − NetSuite) × costo promedio de NetSuite.", st_p),
                 Paragraph("4. Equipo de conteo", st_h)]
            h.append(tabla(eq, [34 * mm] + [(ancho - 34 * mm) / 8] * 8, num_desde=1) if len(eq) > 1
                     else Paragraph("Sin conteos registrados.", st_p))
            h.append(Paragraph("Exactitud del contador: de sus ubicaciones ya cerradas, en cuántas su conteo coincidió con el resultado final.", st_p))
            h.append(Paragraph(f"5. Diferencias por SKU y lote ({_n(len(difs))})", st_h))
            if len(df) > 1:
                h.append(tabla(df, [22 * mm, 38 * mm, 18 * mm, 14 * mm, 14 * mm, 15 * mm, 12 * mm, 19 * mm, ancho - 152 * mm], num_desde=3, num_hasta=7))
                h.append(Paragraph(("Ordenadas por valor absoluto de la diferencia con NetSuite. " if hay_ns else "Ordenadas por diferencia con el WMS. ")
                                   + (f"Se muestran las {MAX} mayores; el detalle completo está en el Excel completo." if len(difs) > MAX else ""), st_p))
            else:
                h.append(Paragraph("Sin diferencias por SKU y lote.", st_p))
            n_ub = len(c.get("ubicaciones_dif") or [])
            h.append(Paragraph(f"6. Ubicaciones con diferencia confirmada ({_n(n_ub)})", st_h))
            if len(ub) > 1:
                h.append(tabla(ub, [28 * mm, 22 * mm, 30 * mm, 16 * mm, 24 * mm, 24 * mm, ancho - 144 * mm], num_desde=3))
                if n_ub > MAX:
                    h.append(Paragraph(f"Se muestran {MAX} de {_n(n_ub)}; el detalle completo está en el Excel completo.", st_p))
            else:
                h.append(Paragraph("Ninguna.", st_p))
            SimpleDocTemplate(ruta, pagesize=A4, leftMargin=15 * mm, rightMargin=15 * mm, topMargin=14 * mm, bottomMargin=16 * mm,
                              title=f"Acta inventario {ev.get('codigo')}").build(h, onFirstPage=pie, onLaterPages=pie)
            self._notificar(f"Acta generada: {os.path.basename(ruta)}", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"Error generando el acta: {_error(ex)}", "#B91C1C")

    def _excel_foto(self, cual: str):
        """Descarga la foto del WMS o de NetSuite tal como quedó al corte, en un Excel propio:
        hoja Portada (evento, bodega, hora de la foto, quién la sacó, totales), hoja Detalle y hoja Por SKU y lote."""
        ev = self.evento or {}
        if not self._ev_id:
            return
        es_wms = cual == "WMS"
        tomada_en = ev.get("foto_wms_en") if es_wms else ev.get("foto_ns_en")
        if not tomada_en:
            self._notificar("Esa foto todavía no se ha sacado.", "#D97706")
            return
        self._notificar("Preparando el Excel de la foto...", "#0284C7")
        try:
            maestra = {}
            for m in self._todo("maestra_sku", "sku,descripcion,marca,multiplo"):
                k = str(m.get("sku") or "").strip().upper()
                if k and (k not in maestra or int(m.get("multiplo") or 0) == 1):
                    maestra[k] = m
            desc = lambda s: (maestra.get(str(s or "").strip().upper()) or {}).get("descripcion") or ""
            marca = lambda s: str((maestra.get(str(s or "").strip().upper()) or {}).get("marca") or "").upper()
            venc = lambda v: str(v or "")[:10]

            if es_wms:
                filas = self._todo("wms_invgen_foto_wms", "ubicacion,lpn,sku,lote,vencimiento,cajas,unidades", evento_id=self._ev_id)
                ubic = {u.get("ubicacion"): u for u in self._todo("wms_invgen_ubicaciones", "ubicacion,tipo,pasillo",
                                                                   evento_id=self._ev_id)}
                det = pd.DataFrame([{
                    "Ubicación": f.get("ubicacion"), "Tipo": (ubic.get(f.get("ubicacion")) or {}).get("tipo"),
                    "Pasillo": (ubic.get(f.get("ubicacion")) or {}).get("pasillo"), "LPN": f.get("lpn") or "",
                    "SKU": f.get("sku"), "Descripción": desc(f.get("sku")), "Marca": marca(f.get("sku")),
                    "Lote": f.get("lote"), "Vencimiento": venc(f.get("vencimiento")),
                    "Cajas": int(f.get("cajas") or 0), "Unidades": int(f.get("unidades") or 0)}
                    for f in sorted(filas, key=lambda x: (x.get("ubicacion") or "", x.get("sku") or "", x.get("lote") or ""))])
                col_cant = "Unidades"
                base = det
            else:
                try:
                    filas = self._todo("wms_invgen_foto_ns", "ubicacion_ns,sku,lote,lote_ns,vencimiento,cantidad,costo_unit",
                                       evento_id=self._ev_id)
                except Exception:
                    filas = self._todo("wms_invgen_foto_ns", "ubicacion_ns,sku,lote,vencimiento,cantidad,costo_unit", evento_id=self._ev_id)
                de_bodega = {str(x).strip().upper() for x in (ev.get("ns_ubicaciones") or [])}
                det = pd.DataFrame([{
                    "Ubicación NetSuite": f.get("ubicacion_ns"),
                    "De esta bodega": "Sí" if not de_bodega or str(f.get("ubicacion_ns") or "").strip().upper() in de_bodega else "No",
                    "SKU": f.get("sku"), "Descripción": desc(f.get("sku")), "Marca": marca(f.get("sku")),
                    "Lote": f.get("lote"), "Lote en NetSuite": f.get("lote_ns") or f.get("lote"),
                    "Vencimiento": venc(f.get("vencimiento")),
                    "Cantidad": float(f.get("cantidad") or 0),
                    "Costo unit.": float(f.get("costo_unit")) if f.get("costo_unit") is not None else None,
                    "Valor": (float(f.get("cantidad") or 0) * float(f.get("costo_unit"))) if f.get("costo_unit") is not None else None}
                    for f in sorted(filas, key=lambda x: (x.get("ubicacion_ns") or "", x.get("sku") or "", x.get("lote") or ""))])
                col_cant = "Cantidad"
                # Solo las ubicaciones NetSuite de la bodega del inventario (el resto de bodegas no va en el Excel)
                if not det.empty:
                    det = det[det["De esta bodega"] == "Sí"].drop(columns=["De esta bodega"])
                base = det

            if base.empty:
                por_sku = pd.DataFrame()
            else:
                aggs = {col_cant: "sum"}
                if not es_wms:
                    aggs["Valor"] = "sum"
                por_sku = (base.groupby(["SKU", "Descripción", "Marca", "Lote", "Vencimiento"], dropna=False, as_index=False)
                           .agg(aggs).sort_values(["SKU", "Lote"]))

            total_un = float(base[col_cant].sum()) if not base.empty else 0
            portada = [
                ("Documento", "Foto del WMS al corte" if es_wms else "Foto de NetSuite al corte"),
                ("Inventario", ev.get("codigo")), ("Nombre", ev.get("nombre") or ""), ("Bodega", ev.get("bodega")),
                ("Estado del inventario", ev.get("estado")),
                ("Foto tomada el", formatear_fecha_hora_chile(tomada_en)),
                ("Foto tomada por", (ev.get("foto_wms_por") if es_wms else ev.get("foto_ns_por")) or ""),
            ]
            if es_wms:
                portada += [("Ubicaciones con stock", int(det["Ubicación"].nunique()) if not det.empty else 0),
                            ("Pallets (LPN)", int(det.loc[det["LPN"] != "", "LPN"].nunique()) if not det.empty else 0)]
            else:
                portada += [("Ubicaciones NetSuite de la bodega", ", ".join(ev.get("ns_ubicaciones") or []) or "Todas"),
                            ("Valor total de la bodega ($)", float(base["Valor"].sum()) if not base.empty else 0)]
            portada += [("SKU distintos", int(base["SKU"].nunique()) if not base.empty else 0),
                        ("SKU-lote distintos", len(por_sku)),
                        ("Unidades totales", total_un),
                        ("Filas del detalle", len(det)),
                        ("Excel generado el", datetime.now().strftime("%d/%m/%Y %H:%M")),
                        ("Generado por", self._usuario()),
                        ("Nota", "Es la foto congelada al momento del corte: no cambia aunque el stock se mueva después.")]

            os.makedirs("reportes_recepcion", exist_ok=True)
            nombre = "Foto_WMS" if es_wms else "Foto_NetSuite"
            ruta = os.path.join("reportes_recepcion", f"{nombre}_{ev.get('codigo')}_{datetime.now():%Y%m%d_%H%M}.xlsx")
            from openpyxl.styles import Font, PatternFill, Alignment
            from openpyxl.utils import get_column_letter
            hojas = [("Portada", pd.DataFrame(portada, columns=["Dato", "Valor"])),
                     ("Detalle", det), ("Por SKU y lote", por_sku)]
            fmt_num = {"Cajas": "#,##0", "Unidades": "#,##0", "Cantidad": "#,##0", "Costo unit.": "#,##0.00", "Valor": "$ #,##0"}
            with pd.ExcelWriter(ruta, engine="openpyxl") as xw:
                for hoja, df in hojas:
                    (df if not df.empty else pd.DataFrame({"Sin datos": []})).to_excel(xw, sheet_name=hoja, index=False)
                    ws = xw.sheets[hoja]
                    for cel in ws[1]:
                        cel.font = Font(name="Arial", bold=True, color="FFFFFF")
                        cel.fill = PatternFill("solid", fgColor="1F3864")
                        cel.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)
                    for i, col in enumerate(ws.columns, start=1):
                        encab = str(col[0].value or "")
                        largo = max((len(str(x.value)) for x in list(col)[:300] if x.value is not None), default=8)
                        ws.column_dimensions[get_column_letter(i)].width = min(max(10, largo + 2), 60 if hoja == "Portada" else 45)
                        if encab in fmt_num:
                            for x in list(col)[1:]:
                                x.number_format = fmt_num[encab]
                    if hoja == "Portada":
                        for fila in ws.iter_rows(min_row=2):
                            fila[0].font = Font(name="Arial", bold=True)
                            if isinstance(fila[1].value, (int, float)):
                                fila[1].number_format = "$ #,##0" if "($)" in str(fila[0].value) else "#,##0"
                    else:
                        ws.freeze_panes = "A2"
                        ws.auto_filter.ref = ws.dimensions
            self._notificar(f"Excel generado: {os.path.basename(ruta)}", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"Error generando el Excel de la foto: {_error(ex)}", "#B91C1C")

    def _excel_fisico_vs_ns(self, e=None):
        """Físico contra NetSuite por SKU, lote y vencimiento, con alerta si la diferencia supera 3/4 de pallet."""
        ev = self.evento or {}
        if not self._ev_id:
            return
        if not ev.get("foto_ns_en"):
            self._notificar("Falta la foto de NetSuite.", "#D97706")
            return
        self._notificar("Preparando físico vs NetSuite...", "#0284C7")
        try:
            tareas = self._todo("wms_invgen_tareas", "id,ubicacion,ronda,estado,contado_en", evento_id=self._ev_id)
            conteos = self._todo("wms_invgen_conteos", "tarea_id,ubicacion,lpn,sku,lote,vencimiento,unidades", evento_id=self._ev_id)
            ubic = self._todo("wms_invgen_ubicaciones", "ubicacion,estado", evento_id=self._ev_id)
            foto_wms = self._todo("wms_invgen_foto_wms", "ubicacion,lpn,sku,lote,unidades", evento_id=self._ev_id)
            try:
                foto_ns = self._todo("wms_invgen_foto_ns", "ubicacion_ns,sku,lote,lote_ns,vencimiento,cantidad,costo_unit",
                                     evento_id=self._ev_id)
            except Exception:
                foto_ns = self._todo("wms_invgen_foto_ns", "ubicacion_ns,sku,lote,vencimiento,cantidad,costo_unit", evento_id=self._ev_id)
            maestra = self._todo("maestra_sku", "sku,descripcion,marca,multiplo,unidad_medida,activo,cajas_por_pallet")
            try:
                logistica = self._todo("wms_sku_logistica", "sku,pallet_unidades")
            except Exception:
                logistica = []
            por_lote, por_sku, info = armar_fisico_vs_ns(tareas, conteos, ubic, foto_wms, foto_ns,
                                                         ev.get("ns_ubicaciones") or [], maestra, logistica)
            from openpyxl import Workbook
            from openpyxl.styles import Font, PatternFill, Alignment, Border, Side
            from openpyxl.utils import get_column_letter
            from openpyxl.formatting.rule import FormulaRule
            F = "Arial"
            fh, fn, fb = Font(name=F, bold=True, color="FFFFFF", size=10), Font(name=F, size=10), Font(name=F, size=10, bold=True)
            fill_h = PatternFill("solid", fgColor="1F3864")
            lado = Side(style="thin", color="D9D9D9")
            borde = Border(left=lado, right=lado, top=lado, bottom=lado)
            NUM, NUMS = "#,##0;(#,##0);-", "+#,##0;-#,##0;0"
            wb = Workbook()

            def hoja(ws, titulo, sub, cols, anchos, filas, fmt):
                ws["A1"], ws["A2"] = titulo, sub
                ws["A1"].font = Font(name=F, size=14, bold=True, color="1F3864")
                ws["A2"].font = Font(name=F, size=9, italic=True, color="595959")
                for i, (c, w) in enumerate(zip(cols, anchos), 1):
                    x = ws.cell(4, i, c)
                    x.font, x.fill, x.border = fh, fill_h, borde
                    x.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)
                    ws.column_dimensions[get_column_letter(i)].width = w
                ws.row_dimensions[4].height = 32
                for r, fila in enumerate(filas, 5):
                    for i, v in enumerate(fila(r), 1):
                        x = ws.cell(r, i, v)
                        x.font, x.border = fn, borde
                        if cols[i - 1] in fmt:
                            x.number_format = fmt[cols[i - 1]]
                ult = 4 + len(filas)
                ws.freeze_panes = "B5"
                ws.auto_filter.ref = f"A4:{get_column_letter(len(cols))}{max(ult, 5)}"
                ws.sheet_view.showGridLines = False
                return ult

            umbral = FRACCION_PALLET_ALERTA
            sub = (f"{ev.get('codigo')} · {ev.get('bodega')} · NetSuite: {', '.join(info['ns_ubicaciones']) or 'todas'} · "
                   f"foto NetSuite {formatear_fecha_hora_chile(ev.get('foto_ns_en'))} · generado {datetime.now():%d-%m-%Y %H:%M}")
            # --- por SKU
            ws = wb.active
            ws.title = "Por SKU"
            cols = ["SKU", "Descripción", "Marca", "Lotes", "Físico UN", "NetSuite UN", "Diferencia UN", "WMS sin contar UN",
                    "UN por pallet", "Diferencia en pallets", "Alerta", "Fuente pallet", "Valor diferencia ($)"]
            filas = sorted(por_sku, key=lambda x: -abs(x["Físico UN"] - x["NetSuite UN"]))
            ult_s = hoja(ws, "Físico vs NetSuite por SKU", sub, cols, [14, 40, 14, 7, 12, 12, 12, 12, 10, 11, 22, 18, 14],
                         [(lambda r, x=x: [x["SKU"], x["Descripción"], x["Marca"], x["Lotes"], x["Físico UN"], x["NetSuite UN"],
                                           f"=E{r}-F{r}", x["WMS sin contar UN"], x["UN por pallet"] or None,
                                           f'=IF(I{r}>0,G{r}/I{r},"")',
                                           f'=IF(AND(I{r}>0,ABS(G{r})>{umbral}*I{r}),"ALERTA > 3/4 pallet","")',
                                           x["Fuente pallet"],
                                           (f"=G{r}*{x['Costo unit.']}" if x["Costo unit."] is not None else None)]) for x in filas],
                         {"Físico UN": NUM, "NetSuite UN": NUM, "Diferencia UN": NUMS, "WMS sin contar UN": NUM,
                          "UN por pallet": NUM, "Diferencia en pallets": "+0.00;-0.00;0", "Valor diferencia ($)": "$#,##0;-$#,##0;-"})
            # --- por SKU, lote y vencimiento
            wl = wb.create_sheet("Por SKU, lote y venc.")
            cols = ["SKU", "Descripción", "Lote", "Lote en NetSuite", "Venc. físico", "Venc. NetSuite", "Venc. distinto", "Físico UN",
                    "NetSuite UN", "Diferencia UN", "WMS sin contar UN", "UN por pallet", "Diferencia en pallets", "Alerta",
                    "Contado en (ubicación y LPN)", "WMS sin contar en (ubicación y LPN)"]
            filas_l = sorted(por_lote, key=lambda x: (x["SKU"], x["Lote"]))
            ult_l = hoja(wl, "Físico vs NetSuite por SKU, lote y vencimiento", sub, cols,
                         [14, 36, 12, 24, 12, 12, 9, 11, 11, 11, 12, 10, 11, 22, 60, 60],
                         [(lambda r, x=x: [x["SKU"], x["Descripción"], x["Lote"], x["Lote en NetSuite"], x["Venc. físico"],
                                           x["Venc. NetSuite"], x["Venc. distinto"], x["Físico UN"], x["NetSuite UN"], f"=H{r}-I{r}",
                                           x["WMS sin contar UN"], x["UN por pallet"] or None, f'=IF(L{r}>0,J{r}/L{r},"")',
                                           f'=IF(AND(L{r}>0,ABS(J{r})>{umbral}*L{r}),"ALERTA > 3/4 pallet","")',
                                           x["Contado en"], x["Sin contar en"]]) for x in filas_l],
                         {"Físico UN": NUM, "NetSuite UN": NUM, "Diferencia UN": NUMS, "WMS sin contar UN": NUM,
                          "UN por pallet": NUM, "Diferencia en pallets": "+0.00;-0.00;0"})
            rojo = PatternFill("solid", fgColor="FDE9E7")
            ws.conditional_formatting.add(f"A5:M{max(ult_s, 5)}", FormulaRule(formula=['$K5<>""'], fill=rojo))
            wl.conditional_formatting.add(f"A5:P{max(ult_l, 5)}", FormulaRule(formula=['$N5<>""'], fill=rojo))
            # --- resumen
            wr = wb.create_sheet("Resumen", 0)
            wr.sheet_view.showGridLines = False
            wr.column_dimensions["A"].width, wr.column_dimensions["B"].width, wr.column_dimensions["C"].width = 48, 16, 70
            wr["A1"] = "Físico vs NetSuite"
            wr["A1"].font = Font(name=F, size=14, bold=True, color="1F3864")
            wr["A2"] = sub
            wr["A2"].font = Font(name=F, size=9, italic=True, color="595959")
            datos = [
                ("SKU comparados", f"=COUNTA('Por SKU'!A5:A{ult_s})", NUM, ""),
                ("SKU con alerta (> 3/4 de pallet)", f"=COUNTIF('Por SKU'!K5:K{ult_s},\"ALERTA*\")", NUM, "Filas en rojo en la hoja Por SKU"),
                ("SKU-lote con alerta", f"=COUNTIF('Por SKU, lote y venc.'!N5:N{ult_l},\"ALERTA*\")", NUM, "Puede ser solo cambio de lote: mirar primero Por SKU"),
                ("SKU-lote con vencimiento distinto", f"=COUNTIF('Por SKU, lote y venc.'!G5:G{ult_l},\"SÍ\")", NUM, ""),
                ("Físico UN", f"=SUM('Por SKU'!E5:E{ult_s})", NUM, ""),
                ("NetSuite UN", f"=SUM('Por SKU'!F5:F{ult_s})", NUM, ""),
                ("Diferencia neta UN", f"=SUM('Por SKU'!G5:G{ult_s})", NUMS, "Positivo = sobra físico; negativo = falta"),
                ("WMS en ubicaciones sin contar UN", f"=SUM('Por SKU'!H5:H{ult_s})", NUM,
                 "Mientras haya ubicaciones sin contar, una parte de la diferencia es solo conteo pendiente"),
                ("Valor neto de la diferencia ($)", f"=SUM('Por SKU'!M5:M{ult_s})", "$#,##0;-$#,##0;-", "Costo promedio de NetSuite"),
                ("Ubicaciones contadas", info["contadas"], NUM, f"de {info['ubicaciones']} del inventario"),
                ("Ubicaciones sin contar", info["sin_contar"], NUM, ""),
                ("LPN contados en más de una ubicación", len(info["lpn_repetidos"]), NUM,
                 "Revisar en la hoja «LPN repetidos»: o la etiqueta está duplicada o el pallet se contó dos veces" if info["lpn_repetidos"] else ""),
                ("Regla de alerta", "3/4 de pallet", None,
                 "UN por pallet: logística > maestra (cajas por pallet × UN por caja) > LPN más grande del SKU en el WMS"),
            ]
            for i, (et, v, fmt, nota) in enumerate(datos, 4):
                a, b, c = wr.cell(i, 1, et), wr.cell(i, 2, v), wr.cell(i, 3, nota)
                a.font, b.font, c.font = fn, fb, Font(name=F, size=9, color="595959")
                if fmt:
                    b.number_format = fmt
                for x in (a, b, c):
                    x.border = borde
            fila_n = 4 + len(datos) + 1
            wr.cell(fila_n, 1, "Ubicaciones de NetSuite incluidas").font = Font(name=F, bold=True, size=11, color="1F3864")
            for j, u in enumerate(info["ns_ubicaciones"] or ["(todas)"], fila_n + 1):
                wr.cell(j, 1, u).font = fn
            if info["lpn_repetidos"]:
                wd = wb.create_sheet("LPN repetidos")
                hoja(wd, "LPN contados en más de una ubicación", sub + " · se suman todas las ubicaciones en el físico",
                     ["SKU", "LPN", "Ubicaciones", "UN contadas"], [14, 16, 60, 13],
                     [(lambda r, x=x: [x["SKU"], x["LPN"], x["Ubicaciones"], x["UN contadas"]]) for x in info["lpn_repetidos"]],
                     {"UN contadas": NUM})
            os.makedirs("reportes_inventario", exist_ok=True)
            ruta = os.path.join("reportes_inventario", f"Fisico_vs_NetSuite_{ev.get('codigo')}_{datetime.now():%Y%m%d_%H%M}.xlsx")
            wb.save(ruta)
            self._notificar(f"Físico vs NetSuite listo: {len(por_sku)} SKU.", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"No se pudo armar físico vs NetSuite: {_error(ex)}", "#B91C1C")

    def _excel(self, e=None):
        if not self._ev_id:
            return
        try:
            if not self.conciliacion:
                self._cargar_conciliacion()
            ev = self.evento or {}
            tb = dict(self._rpc("wms_invgen_tablero", {"p_evento": self._ev_id}) or {})
            tareas = self._todo("wms_invgen_tareas", "id,ubicacion,tipo,pasillo,ronda,asignado_a,estado,resultado,contado_por,contado_en",
                                evento_id=self._ev_id)
            conteos = self._todo("wms_invgen_conteos", "tarea_id,ubicacion,lpn,sku,lote,vencimiento,cajas,sueltas,unidades,hallazgo,motivo,usuario,creado_en",
                                 evento_id=self._ev_id)
            foto_wms = self._todo("wms_invgen_foto_wms", "ubicacion,lpn,sku,lote,vencimiento,cajas,unidades", evento_id=self._ev_id)
            foto_ns = self._todo("wms_invgen_foto_ns", "ubicacion_ns,sku,lote,vencimiento,cantidad,costo_unit", evento_id=self._ev_id)
            _de_bod = {str(x).strip().upper() for x in (ev.get("ns_ubicaciones") or [])}
            if _de_bod:  # solo las ubicaciones NetSuite de esta bodega
                foto_ns = [f for f in foto_ns if str(f.get("ubicacion_ns") or "").strip().upper() in _de_bod]
            ubic = self._todo("wms_invgen_ubicaciones", "ubicacion,tipo,pasillo,estado,tarea_final", evento_id=self._ev_id)
            c = self.conciliacion or {}
            k, ks, res = c.get("kpi") or {}, c.get("kpi_sku") or {}, tb.get("resumen") or {}
            cnt = lambda i: f"CNT-{int(i):06d}" if i else ""
            resumen = pd.DataFrame([
                ("Inventario", ev.get("codigo")), ("Nombre", ev.get("nombre")), ("Bodega", ev.get("bodega")),
                ("Estado", ev.get("estado")), ("Foto WMS", _fh(ev.get("foto_wms_en"))),
                ("Foto NetSuite", _fh(ev.get("foto_ns_en"))),
                ("Ubicaciones NetSuite", ", ".join(ev.get("ns_ubicaciones") or [])),
                ("Ubicaciones", res.get("ubicaciones")), ("OK", res.get("ok")), ("Con diferencia confirmada", res.get("diferencia")),
                ("Pendientes", res.get("pendientes")), ("En reconteo", res.get("en_reconteo")), ("Vacías confirmadas", res.get("vacias")),
                ("Exactitud de ubicaciones (IRA)", k.get("exactitud_ubicaciones")),
                ("Exactitud SKU-lote WMS", ks.get("exactitud_wms")), ("Exactitud SKU-lote NetSuite", ks.get("exactitud_ns")),
                ("Unidades físico", ks.get("unidades_fisico")), ("Unidades WMS", ks.get("unidades_wms")),
                ("Unidades NetSuite", ks.get("unidades_ns")), ("Dif. WMS neta (UN)", ks.get("dif_wms_neta")),
                ("Dif. WMS absoluta (UN)", ks.get("dif_wms_abs")), ("Dif. NetSuite neta (UN)", ks.get("dif_ns_neta")),
                ("Dif. NetSuite absoluta (UN)", ks.get("dif_ns_abs")), ("Dif. NetSuite valorizada neta ($)", ks.get("valor_ns_neto")),
                ("Dif. NetSuite valorizada absoluta ($)", ks.get("valor_ns_abs")),
                ("Generado", datetime.now().strftime("%d/%m/%Y %H:%M")), ("Generado por", self._usuario()),
            ], columns=["Indicador", "Valor"])
            conc = pd.DataFrame([{
                "SKU": f.get("sku"), "Descripción": f.get("descripcion"), "Marca": f.get("marca"), "Lote": f.get("lote"),
                "Vencimiento": str(f.get("vencimiento") or "")[:10], "Físico": f.get("fisico"), "WMS": f.get("wms"),
                "NetSuite": f.get("ns"), "Dif. WMS": f.get("dif_wms"), "Dif. NetSuite": f.get("dif_ns"),
                "Costo unit. NS": f.get("costo_unit"), "Valor dif. NS": f.get("valor_dif_ns"), "Clasificación": f.get("clasificacion"),
            } for f in c.get("filas") or []])
            usuarios = pd.DataFrame([{
                "Usuario": u.get("usuario"), "Pasillos": u.get("pasillos"), "Asignadas": u.get("total"), "Contadas": u.get("contadas"),
                "Faltan": u.get("pendientes"), "Con diferencia": u.get("con_diferencia"), "Vacías": u.get("vacias"),
                "Primer conteo": _fh(u.get("primero")), "Último conteo": _fh(u.get("ultimo")),
                "Ritmo (ubic/h)": u.get("ritmo_hora")} for u in tb.get("usuarios") or []])
            t_por_id = {t["id"]: t for t in tareas}
            df_conteos = pd.DataFrame([{
                "ID conteo": cnt(x.get("tarea_id")), "Ronda": t_por_id.get(x.get("tarea_id"), {}).get("ronda"),
                "Ubicación": x.get("ubicacion"), "LPN": x.get("lpn"), "SKU": x.get("sku"), "Lote": x.get("lote"),
                "Vencimiento": x.get("vencimiento"), "Cajas": x.get("cajas"), "Sueltas": x.get("sueltas"), "Unidades": x.get("unidades"),
                "Hallazgo": "SÍ" if x.get("hallazgo") else "", "Motivo": x.get("motivo"), "Usuario": x.get("usuario"),
                "Hora": _fh(x.get("creado_en"))} for x in conteos])
            df_tareas = pd.DataFrame([{
                "ID conteo": cnt(t.get("id")), "Ubicación": t.get("ubicacion"), "Tipo": t.get("tipo"), "Pasillo": t.get("pasillo"),
                "Ronda": t.get("ronda"), "Asignado a": t.get("asignado_a"), "Contado por": t.get("contado_por"),
                "Hora": _fh(t.get("contado_en")), "Estado": t.get("estado"), "Resultado": t.get("resultado")}
                for t in sorted(tareas, key=lambda x: (x.get("ubicacion") or "", x.get("ronda") or 0))])
            df_ubic = pd.DataFrame([{"Ubicación": u.get("ubicacion"), "Tipo": u.get("tipo"), "Pasillo": u.get("pasillo"),
                                     "Estado final": u.get("estado"), "ID conteo final": cnt(u.get("tarea_final"))}
                                    for u in sorted(ubic, key=lambda x: x.get("ubicacion") or "")])
            df_aj = pd.DataFrame(self._filas_ajuste_ns()) if ev.get("foto_ns_en") else pd.DataFrame()

            os.makedirs("reportes_recepcion", exist_ok=True)
            ruta = os.path.join("reportes_recepcion", f"Inventario_General_{ev.get('codigo')}_{datetime.now():%Y%m%d_%H%M}.xlsx")
            from openpyxl.styles import Font, PatternFill, Alignment
            from openpyxl.utils import get_column_letter
            hojas = [("Resumen", resumen), ("Conciliación SKU-lote", conc), ("Por usuario", usuarios),
                     ("Ubicaciones", df_ubic), ("Conteos (tareas)", df_tareas), ("Conteos (detalle)", df_conteos),
                     ("Foto WMS", pd.DataFrame(foto_wms)), ("Foto NetSuite", pd.DataFrame(foto_ns)),
                     ("Ajuste NetSuite", df_aj)]
            with pd.ExcelWriter(ruta, engine="openpyxl") as xw:
                for nombre, df in hojas:
                    (df if not df.empty else pd.DataFrame({"Sin datos": []})).to_excel(xw, sheet_name=nombre[:31], index=False)
                    ws = xw.sheets[nombre[:31]]
                    for cel in ws[1]:
                        cel.font = Font(name="Arial", bold=True, color="FFFFFF")
                        cel.fill = PatternFill("solid", fgColor="1F3864")
                        cel.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)
                    for i, col in enumerate(ws.columns, start=1):
                        largo = max((len(str(x.value)) for x in list(col)[:300] if x.value is not None), default=8)
                        ws.column_dimensions[get_column_letter(i)].width = min(max(10, largo + 2), 45)
                    ws.freeze_panes = "A2"
                    if nombre == "Resumen":
                        for fila in ws.iter_rows(min_row=2):
                            if isinstance(fila[1].value, float) and fila[0].value and "Exactitud" in fila[0].value:
                                fila[1].number_format = "0.0%"
            self._notificar(f"Excel generado: {os.path.basename(ruta)}", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            self._notificar(f"Error generando el Excel: {_error(ex)}", "#B91C1C")
