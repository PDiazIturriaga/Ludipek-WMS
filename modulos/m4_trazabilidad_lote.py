"""Mov. Stock > Trazabilidad > Por lote.

Historia de un lote en la bodega activa, con todo lo que el sistema sabe de él:
  · Recepciones (registro_recepcion): cuándo entró, de qué OC/contenedor, LPN, vencimiento y quién lo recibió.
  · Movimientos (kardex historial_movimientos): recepción, almacenamiento, reposición, ajustes.
  · Stock actual del WMS por ubicación y LPN.
  · Último inventario general: lo contado de ese lote.
  · NetSuite (última foto del inventario): cómo se llama el lote allá y cuánto tiene por ubicación.
Y alertas automáticas: el mismo lote con vencimientos distintos, vencimiento anterior a la recepción (año mal
digitado) y lotes de NetSuite con nombres distintos para el mismo código.
Se busca por el código del lote: "TGEH - 13-07-2020" busca TGEH. Solo lee: no cambia nada.
"""
import os
import re
from datetime import datetime

import flet as ft
import pandas as pd

from dependencias import (supabase, UI, ui_boton, ui_tarjeta, ui_tabla, notificar_global, obtener_bodega_activa,
                          descargar_o_abrir_archivo, formatear_fecha_hora_chile)


def _t(txt, peso=None, color=None, size=12):
    return ft.Text(str(txt if txt is not None else ""), size=size, weight=peso, color=color or UI["texto"], selectable=True)


def _miles(n) -> str:
    try:
        return f"{int(round(float(n))):,}".replace(",", ".")
    except Exception:
        return str(n or "")


def _fecha(v) -> str:
    """AAAA-MM-DD → DD-MM-AAAA (vacío si no hay)."""
    s = str(v or "")[:10]
    return f"{s[8:10]}-{s[5:7]}-{s[0:4]}" if re.match(r"^\d{4}-\d{2}-\d{2}$", s) else s


def codigo_lote(texto: str) -> str:
    """'TGEH - 13-07-2020' / 'TGEH 13/7/2028' / 'tgeh' → 'TGEH' (la parte antes del primer espacio o guion)."""
    t = str(texto or "").strip().upper()
    return re.split(r"[\s\-/]+", t)[0] if t else ""


class PanelTrazabilidadLote:
    def __init__(self, page: ft.Page):
        self.page = page
        self.datos = {}
        self.txt_lote = ft.TextField(label="Lote", hint_text="Ej. TGEH o TGEH - 13-07-2020", width=260, dense=True,
                                     on_submit=self.buscar, text_size=13)
        self.txt_sku = ft.TextField(label="SKU (opcional)", width=170, dense=True, on_submit=self.buscar, text_size=13)
        self.lbl = ft.Text("Escriba un lote y presione Buscar.", size=12, color=UI["texto_2"])
        self.col_alertas = ft.Column(spacing=6)
        self.cuerpo = ft.Column(spacing=12)
        self.vista = ft.Column([
            ft.Row([self.txt_lote, self.txt_sku,
                    ui_boton("Buscar", ft.Icons.SEARCH_ROUNDED, self.buscar),
                    ui_boton("Excel", ft.Icons.DOWNLOAD_ROUNDED, self.excel, "texto")],
                   spacing=10, wrap=True, vertical_alignment=ft.CrossAxisAlignment.CENTER),
            self.lbl, self.col_alertas, self.cuerpo,
        ], spacing=12, visible=False)

    # ------------------------------------------------------------------ datos
    def _q(self, tabla, columnas, bodega=None, filtro_lote="lote", limite=2000, orden=None, **eq):
        q = supabase.table(tabla).select(columnas).ilike(filtro_lote, f"%{self._cod}%")
        if bodega:
            q = q.eq("bodega", bodega)
        for k, v in eq.items():
            q = q.eq(k, v)
        if self._sku:
            q = q.ilike("sku", self._sku)
        if orden:
            q = q.order(orden)
        return list(q.limit(limite).execute().data or [])

    def buscar(self, e=None):
        self._cod = codigo_lote(self.txt_lote.value)
        self._sku = str(self.txt_sku.value or "").strip().upper()
        if len(self._cod) < 3:
            notificar_global(self.page, "Escriba el código del lote (al menos 3 caracteres).", "#D97706")
            return
        bod = obtener_bodega_activa(self.page)
        self.lbl.value = f"Buscando el lote {self._cod} en {bod}..."
        self.lbl.color = UI["acento"]
        self._update()
        d, errores = {}, []

        def leer(nombre, fn):
            try:
                d[nombre] = fn()
            except Exception as ex:
                d[nombre] = []
                errores.append(f"{nombre}: {str(ex)[:80]}")

        leer("recepciones", lambda: self._q("registro_recepcion",
             "fecha_recepcion,created_at,contenedor,asn_id,lpn,sku,lote,fecha_vencimiento,cajas,unidades_totales,operador,estado_pallet,ubicacion_destino",
             bod, orden="created_at"))
        leer("movimientos", lambda: self._q("historial_movimientos",
             "fecha,usuario,tipo_movimiento,lpn,sku,lote,ubicacion_origen,ubicacion_destino,unidades_afectadas", bod, orden="fecha"))
        leer("stock", lambda: self._q("bodega_inventario_ubicacion",
             "codigo_ubicacion,lpn,sku,lote,fecha_vencimiento,cantidad_unidades", bod, orden="codigo_ubicacion"))
        ev = {}
        try:
            evs = (supabase.table("wms_invgen_eventos").select("id,codigo,estado,foto_ns_en,ns_ubicaciones")
                   .eq("bodega", bod).neq("estado", "ANULADO").order("id", desc=True).limit(1).execute().data or [])
            ev = evs[0] if evs else {}
        except Exception as ex:
            errores.append(f"inventario: {str(ex)[:80]}")
        d["evento"] = ev
        if ev:
            leer("conteo", lambda: self._q("wms_invgen_conteos", "ubicacion,lpn,sku,lote,vencimiento,unidades,usuario,creado_en",
                                           evento_id=ev["id"]))
            leer("netsuite", lambda: self._q("wms_invgen_foto_ns", "ubicacion_ns,sku,lote,vencimiento,cantidad", evento_id=ev["id"]))
        else:
            d["conteo"], d["netsuite"] = [], []
        # NetSuite: los nombres de lote allá traen el código al inicio ("TGEH 13/7/2028", "TGEH - 13-07-2020")
        d["netsuite"] = [n for n in d["netsuite"] if codigo_lote(n.get("lote")) == self._cod]
        self.datos = d
        self._pintar(bod, errores)

    # ------------------------------------------------------------------ alertas
    def _alertas(self):
        d, al = self.datos, []
        venc = {}   # sku -> {vencimiento: [fuentes]}

        def anotar(sku, v, fuente):
            v = str(v or "")[:10]
            if sku and v:
                venc.setdefault(str(sku).upper(), {}).setdefault(v, []).append(fuente)
        for r in d.get("recepciones", []):
            fr = str(r.get("fecha_recepcion") or r.get("created_at") or "")[:10]
            anotar(r.get("sku"), r.get("fecha_vencimiento"), f"recepción {_fecha(fr)} {r.get('lpn') or ''}".strip())
            if r.get("fecha_vencimiento") and fr and str(r["fecha_vencimiento"])[:10] < fr:
                al.append(("peligro", f"{r.get('sku')} {r.get('lpn') or ''}: se recibió el {_fecha(fr)} con vencimiento "
                                      f"{_fecha(r['fecha_vencimiento'])}, anterior a la recepción. Probable año mal digitado."))
        for r in d.get("stock", []):
            anotar(r.get("sku"), r.get("fecha_vencimiento"), f"stock {r.get('codigo_ubicacion')}")
        for r in d.get("conteo", []):
            anotar(r.get("sku"), r.get("vencimiento"), f"conteo {r.get('ubicacion')}")
        for r in d.get("netsuite", []):
            anotar(r.get("sku"), r.get("vencimiento"), f"NetSuite «{r.get('lote')}»")
        for sku, vs in sorted(venc.items()):
            if len(vs) > 1:
                det = "; ".join(f"{_fecha(v)} ({', '.join(sorted(set(f.split(' ')[0] if not f.startswith('NetSuite') else f for f in fs)))})"
                                for v, fs in sorted(vs.items()))
                al.append(("alerta", f"{sku}: el lote {self._cod} tiene vencimientos distintos → {det}"))
        ns_nombres = {}
        for r in d.get("netsuite", []):
            ns_nombres.setdefault(str(r.get("sku") or "").upper(), set()).add(str(r.get("lote") or ""))
        for sku, nombres in sorted(ns_nombres.items()):
            if len(nombres) > 1:
                al.append(("alerta", f"{sku}: NetSuite tiene {len(nombres)} lotes distintos para {self._cod}: "
                                     + ", ".join(f"«{n}»" for n in sorted(nombres))))
        return al

    # ------------------------------------------------------------------ pantalla
    def _tabla(self, titulo, cols, filas, sub=None):
        tabla = ft.DataTable(columns=[ft.DataColumn(ft.Text(c, size=11.5, weight=ft.FontWeight.W_600, color=UI["texto_2"]),
                                                    numeric=c.endswith("UN") or c == "Cajas") for c in cols],
                             rows=[ft.DataRow(cells=[ft.DataCell(_t(v, size=11.5)) for v in f]) for f in filas],
                             heading_row_height=34, data_row_min_height=32, data_row_max_height=40)
        contenido = ui_tabla(tabla, min(360, 60 + 36 * max(len(filas), 1))) if filas else \
            ft.Text("Sin registros.", size=12, color=UI["texto_3"])
        return ui_tarjeta(contenido, titulo=f"{titulo} ({len(filas)})", subtitulo=sub)

    def _pintar(self, bod, errores):
        d = self.datos
        tot_stock = sum(float(r.get("cantidad_unidades") or 0) for r in d["stock"])
        tot_ns = sum(float(r.get("cantidad") or 0) for r in d["netsuite"])
        self.lbl.value = (f"Lote {self._cod}{' · SKU ' + self._sku if self._sku else ''} en {bod}: "
                          f"{len(d['recepciones'])} recepción(es) · {len(d['movimientos'])} movimiento(s) · "
                          f"stock WMS {_miles(tot_stock)} UN · NetSuite {_miles(tot_ns)} UN"
                          + (f" · No se pudo leer: {'; '.join(errores)}" if errores else ""))
        self.lbl.color = UI["texto"] if not errores else UI["alerta"]
        al = self._alertas()
        colores = {"peligro": UI["peligro"], "alerta": UI["alerta"]}
        self.col_alertas.controls = [ft.Container(
            padding=10, border_radius=8, bgcolor=ft.Colors.with_opacity(0.12, colores[n]),
            border=ft.Border.all(1, colores[n]),
            content=ft.Row([ft.Icon(ft.Icons.WARNING_AMBER_ROUNDED, color=colores[n], size=18),
                            ft.Text(t, size=12.5, color=UI["texto"], expand=True, selectable=True)], spacing=8))
            for n, t in al] or [ft.Text("Sin alertas: el lote tiene un solo vencimiento en todas las fuentes.", size=12,
                                        color=UI["exito"])]
        ev = d.get("evento") or {}
        # Recepciones antiguas (app anterior al 18-11-2026) no guardaban quién recibió en registro_recepcion,
        # pero sí en el kardex: se completa desde ahí.
        quien = {}
        for m in d["movimientos"]:
            if str(m.get("tipo_movimiento") or "").upper().startswith("RECEPCION"):
                quien.setdefault((str(m.get("lpn") or "").upper(), str(m.get("sku") or "").upper(), str(m.get("lote") or "").upper()),
                                 m.get("usuario"))
        for r in d["recepciones"]:
            if not r.get("operador"):
                u = quien.get((str(r.get("lpn") or "").upper(), str(r.get("sku") or "").upper(), str(r.get("lote") or "").upper()))
                if u:
                    r["operador"] = f"{u} (según kardex)"
        self.cuerpo.controls = [
            self._tabla("NetSuite", ["Ubicación NetSuite", "SKU", "Lote en NetSuite", "Vencimiento", "UN"],
                        [[r.get("ubicacion_ns"), r.get("sku"), r.get("lote"), _fecha(r.get("vencimiento")), _miles(r.get("cantidad"))]
                         for r in sorted(d["netsuite"], key=lambda x: (x.get("sku") or "", x.get("lote") or ""))],
                        f"Foto de NetSuite del inventario {ev.get('codigo', '—')} "
                        f"({formatear_fecha_hora_chile(ev.get('foto_ns_en')) if ev.get('foto_ns_en') else 'sin foto'})"),
            self._tabla("Recepciones", ["Fecha", "Contenedor / OC", "LPN", "SKU", "Lote", "Vencimiento", "Cajas", "Total UN", "Recibió", "Estado"],
                        [[formatear_fecha_hora_chile(r.get("fecha_recepcion") or r.get("created_at")), r.get("contenedor") or f"ASN {r.get('asn_id')}",
                          r.get("lpn"), r.get("sku"), r.get("lote"), _fecha(r.get("fecha_vencimiento")), _miles(r.get("cajas")),
                          _miles(r.get("unidades_totales")), r.get("operador") or "—", r.get("estado_pallet")] for r in d["recepciones"]]),
            self._tabla("Stock actual en el WMS", ["Ubicación", "LPN", "SKU", "Lote", "Vencimiento", "UN"],
                        [[r.get("codigo_ubicacion"), r.get("lpn"), r.get("sku"), r.get("lote"), _fecha(r.get("fecha_vencimiento")),
                          _miles(r.get("cantidad_unidades"))] for r in d["stock"]]),
            self._tabla("Movimientos (kardex)", ["Fecha", "Usuario", "Movimiento", "LPN", "SKU", "Lote", "Origen", "Destino", "UN"],
                        [[formatear_fecha_hora_chile(r.get("fecha")), r.get("usuario"), r.get("tipo_movimiento"), r.get("lpn"), r.get("sku"),
                          r.get("lote"), r.get("ubicacion_origen"), r.get("ubicacion_destino"), _miles(r.get("unidades_afectadas"))]
                         for r in d["movimientos"]]),
            self._tabla("Último inventario general", ["Ubicación", "LPN", "SKU", "Lote", "Vencimiento", "UN", "Contó"],
                        [[r.get("ubicacion"), r.get("lpn"), r.get("sku"), r.get("lote"), _fecha(r.get("vencimiento")),
                          _miles(r.get("unidades")), r.get("usuario")] for r in d["conteo"]],
                        f"Inventario {ev.get('codigo', '—')}" if ev else None),
        ]
        self._update()

    def excel(self, e=None):
        if not self.datos:
            notificar_global(self.page, "Primero busque un lote.", "#D97706")
            return
        try:
            os.makedirs("reportes_inventario", exist_ok=True)
            ruta = os.path.join("reportes_inventario", f"Lote_{self._cod}_{datetime.now():%Y%m%d_%H%M}.xlsx")
            with pd.ExcelWriter(ruta, engine="openpyxl") as xw:
                pd.DataFrame([{"Nivel": n, "Alerta": t} for n, t in self._alertas()] or [{"Nivel": "", "Alerta": "Sin alertas"}]) \
                    .to_excel(xw, sheet_name="Alertas", index=False)
                for hoja, clave in (("NetSuite", "netsuite"), ("Recepciones", "recepciones"), ("Stock WMS", "stock"),
                                    ("Movimientos", "movimientos"), ("Inventario", "conteo")):
                    df = pd.DataFrame(self.datos.get(clave) or [])
                    (df if not df.empty else pd.DataFrame({"Sin registros": []})).to_excel(xw, sheet_name=hoja, index=False)
            notificar_global(self.page, f"Excel del lote {self._cod} listo.", "#047857")
            descargar_o_abrir_archivo(self.page, ruta)
        except Exception as ex:
            notificar_global(self.page, f"No se pudo generar el Excel: {ex}", "#B91C1C")

    def _update(self):
        try:
            self.page.update()
        except Exception:
            pass
