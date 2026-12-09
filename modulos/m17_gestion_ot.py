import os
from datetime import datetime
import pandas as pd
import flet as ft
from dependencias import *
from modulos.m16_avance_ot import AvanceOtPanel, _tabla, _celda, _miles, _n, _error, _ic


# =====================================================================
# GESTIÓN DE OT (traslados Santiago → Concepción) · módulo propio del PC
#   1. Crear OT: subir el Excel de traslado SCL → CCP (antes era un botón en Olas y packing).
#   2. Últimas OT: lista con estado y avance.
#   3-7. Avance de una OT, cada cosa en su pantalla: avance, pallets LPN, fotos de la fecha, operadores y ritmo,
#        SKU (antes todo junto en Cargas de camión). La fila de arriba (OT, Sumar Excel) es común.
#   8. Revisión de packing: pallets contados a ciegas en el celular antes de enviar (script 101).
# La creación de la OT es la misma de siempre (hoja "Traslado", columna "SCL a CCP (Un)"), con una
# vista previa antes de grabar.
# =====================================================================


def leer_excel_traslado(ruta: str) -> list:
    """Mismo formato de siempre: hoja "Traslado", encabezado en la fila 3, columnas Artículo,
    Descripción y "SCL a CCP (Un)". SKU repetidos se suman en una sola línea."""
    df = pd.read_excel(ruta, sheet_name="Traslado", header=2)
    por_sku = {}
    for _, row in df.iterrows():
        sku_raw = row.get("Artículo")
        if pd.isna(sku_raw):
            continue
        sku = str(sku_raw).strip().upper()
        if not sku or sku == "NAN" or "TOTAL" in sku:
            continue
        try:
            cant = int(float(row.get("SCL a CCP (Un)", 0) or 0))
        except (TypeError, ValueError):
            cant = 0
        if cant <= 0:
            continue
        desc = str(row.get("Descripción") or "TRASLADO SCL-CCP").strip().upper()
        x = por_sku.setdefault(sku, {"sku": sku, "descripcion": desc, "cantidad": 0})
        x["cantidad"] += cant
    return list(por_sku.values())


class GestionOtModulo:
    def __init__(self, page: ft.Page, tarjetas_adaptables: list, kpis_adaptables: list):
        self.page = page
        self.tarjetas_adaptables = tarjetas_adaptables
        self.kpis_adaptables = kpis_adaptables
        self.sub = 0
        self.avance = AvanceOtPanel(page)

        # ---------------- 1. Crear OT ----------------
        self.lbl_resultado = ft.Text("", size=12, color=UI["texto_2"])
        self.tabla_ots = _tabla([("OT", False), ("Estado", False), ("Pedido (UN)", True), ("Pickeado (UN)", True),
                                 ("Avance", False), ("Creada", False)])
        pasos = ft.Column([
            ft.Text("Formato del Excel (el mismo de siempre):", size=12, weight=ft.FontWeight.W_600, color=UI["texto"]),
            ft.Text("· Hoja \"Traslado\", encabezados en la fila 3.", size=12, color=UI["texto_2"]),
            ft.Text("· Columnas \"Artículo\" (SKU), \"Descripción\" y \"SCL a CCP (Un)\" (unidades a trasladar).", size=12,
                    color=UI["texto_2"]),
            ft.Text("· Antes de grabar se muestra el resumen (SKU y unidades) para confirmar.", size=12, color=UI["texto_2"]),
            ft.Text("· La OT queda en PICKING RF con el número OT-CCP-0001, 0002… Para agregar cajas a una OT que ya "
                    "está en picking use \"Sumar Excel a esta OT\" (arriba, en Avance).", size=12, color=UI["texto_2"]),
        ], spacing=4, tight=True)
        self.sub_crear = ui_tarjeta(
            ft.Column([
                pasos,
                ft.Row([ui_boton("Subir Excel traslado SCL → CCP", _ic("UPLOAD_FILE_ROUNDED"), self._subir_excel)],
                       spacing=10, wrap=True),
                self.lbl_resultado,
            ], spacing=12, tight=True),
            titulo="Crear OT de traslado a Concepción", icono=_ic("NOTE_ADD_OUTLINED", "UPLOAD_FILE_ROUNDED"),
        )
        self.sub_lista = ui_tarjeta(ui_tabla(self.tabla_ots, 520), titulo="Últimas OT de traslado",
                                    subtitulo="Clic en una OT para ver su avance (pallets, fotos, operadores y SKU en las pestañas siguientes)",
                                    icono=_ic("LIST_ALT_ROUNDED"))

        self.contenedor = ft.Container(content=self.sub_crear)
        self.vista = ft.Container(
            padding=16, bgcolor=UI["bg"], expand=True,
            content=ft.Column([
                ui_encabezado(
                    "Gestión de OT",
                    "Traslados Santiago → Concepción: crear la OT desde Excel y seguir su avance",
                    _ic("MOVE_UP_ROUNDED", "LOCAL_SHIPPING_OUTLINED"),
                    [ui_boton("Actualizar", _ic("REFRESH_ROUNDED"), lambda e: self.refrescar(), "secundario")],
                ),
                self.contenedor,
            ], spacing=14, scroll=ft.ScrollMode.AUTO, expand=True),
        )

    # ==================================================================
    def _rpc(self, nombre, params):
        return self.avance._rpc(nombre, params)

    def _notificar(self, texto, color="#1E3A8A"):
        notificar_global(self.page, texto, color)

    def _update(self):
        try:
            self.page.update()
        except Exception:
            pass

    # ==================================================================
    # Navegación (submenú del portal)
    # ==================================================================
    SECCIONES = {2: "resumen", 3: "pallets", 4: "fotos", 5: "operadores", 6: "skus", 7: "revision"}

    def sel_sub(self, idx: int):
        self.sub = idx if 0 <= idx <= 7 else 0
        self.avance.activo = self.sub >= 2
        if self.sub >= 2:
            self.avance.mostrar(self.SECCIONES[self.sub])
            self.contenedor.content = self.avance.vista
        else:
            self.contenedor.content = self.sub_crear if self.sub == 0 else self.sub_lista
        self.refrescar()

    def refrescar(self, e=None):
        if self.sub >= 2:
            self.avance.refrescar()
        elif self.sub == 1:
            self._cargar_lista()
        self._update()

    # ==================================================================
    # 1. Crear OT
    # ==================================================================
    def _cargar_lista(self):
        try:
            lista = list(self._rpc("wms_ot_avance_lista", {"p_bodega": obtener_bodega_activa(self.page)}) or [])
        except Exception as ex:
            lista = []
            self._notificar(f"No se pudo leer las OT: {_error(ex)}", "#B91C1C")
        filas = []
        for x in lista:
            ped, pk = _n(x.get("pedido")), _n(x.get("pickeado"))
            pct = min(pk / ped, 1) if ped else 0
            filas.append(ft.DataRow(on_select_change=lambda e, oid=x.get("id"): self._ver_avance(oid), cells=[
                _celda(x.get("numero_ov"), UI["acento"], ft.FontWeight.W_700),
                _celda(x.get("estado_ns") or "", UI["alerta"] if x.get("en_picking") else UI["texto_2"]),
                _celda(_miles(ped)),
                _celda(_miles(pk)),
                ft.DataCell(ft.Row([
                    ft.ProgressBar(value=pct, width=90, height=6, color=UI["exito"] if pct >= 1 else UI["acento"],
                                   bgcolor=UI["card_alt"]),
                    ft.Text(f"{pct * 100:.0f}%", size=10.5, color=UI["texto_2"]),
                ], spacing=6, tight=True)),
                _celda(formatear_fecha_hora_chile(x.get("fecha_emision_ns")) if x.get("fecha_emision_ns") else "—",
                       UI["texto_3"]),
            ]))
        self.tabla_ots.rows = filas

    def _ver_avance(self, orden_id):
        """Clic en una OT de la lista: abre su avance (pestaña 3) con esa OT elegida."""
        if not orden_id:
            return
        self.avance.orden_id = orden_id
        ir = getattr(self.page, "_wms_ir_sub", None)
        if ir:
            ir(2)
        else:
            self.sel_sub(2)

    def _subir_excel(self, e=None):
        self.page.run_task(self.avance._elegir_archivo, ["xlsx", "xls"], self._previsualizar)

    def _previsualizar(self, ruta: str):
        try:
            lineas = leer_excel_traslado(ruta)
        except Exception as ex:
            self._notificar(f"No se pudo leer el Excel (hoja \"Traslado\"): {ex}", "#B91C1C")
            return
        if not lineas:
            self._notificar("El Excel no contiene cantidades SCL a CCP mayores que cero.", "#D97706")
            return
        total = sum(l["cantidad"] for l in lineas)
        tabla = _tabla([("SKU", False), ("Descripción", False), ("Unidades", True)])
        for l in sorted(lineas, key=lambda x: x["sku"]):
            tabla.rows.append(ft.DataRow(cells=[
                _celda(l["sku"], UI["acento"], ft.FontWeight.W_600),
                _celda(str(l["descripcion"])[:48], UI["texto_2"]),
                _celda(_miles(l["cantidad"]), peso=ft.FontWeight.W_700),
            ]))

        def confirmar(ev=None):
            try:
                self.page.pop_dialog()
            except Exception:
                pass
            self._crear_ot(lineas, os.path.basename(ruta))

        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"],
            title=ft.Text("Crear OT de traslado a Concepción", size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=680, content=ft.Column([
                ft.Text(f"Archivo {os.path.basename(ruta)} · {len(lineas)} SKU · {_miles(total)} UN en total",
                        size=12, color=UI["texto_2"]),
                ui_tabla(tabla, 360),
                ft.Text("Se crea una OT nueva (OT-CCP-…) lista para el picking en el celular.", size=11, color=UI["texto_3"]),
            ], spacing=10, tight=True)),
            actions=[ui_boton("Cancelar", None, lambda ev: self.page.pop_dialog(), "texto"),
                     ui_boton(f"Crear OT ({_miles(total)} UN)", _ic("CHECK_ROUNDED"), confirmar)],
            actions_alignment=ft.MainAxisAlignment.END,
        ))

    def _crear_ot(self, lineas: list, archivo: str):
        """Igual que antes en Olas y packing: cabecera en netsuite_ordenes_venta y líneas en netsuite_detalle_ov.
        Si fallan las líneas, se borra la cabecera para no dejar una OT vacía."""
        id_ot = None
        try:
            bodega = obtener_bodega_activa(self.page)
            prefijo = "OT-CCP-"
            ultimo = 0
            existentes = (supabase.table("netsuite_ordenes_venta").select("numero_ov")
                          .ilike("numero_ov", f"{prefijo}%").order("id", desc=True).limit(500).execute())
            for fila in (existentes.data or []):
                valor = str(fila.get("numero_ov") or "").strip().upper()
                sufijo = valor[len(prefijo):] if valor.startswith(prefijo) else ""
                if sufijo.isdigit():
                    ultimo = max(ultimo, int(sufijo))
            num_ot = f"{prefijo}{ultimo + 1:04d}"
            res = supabase.table("netsuite_ordenes_venta").insert({
                "bodega": bodega,
                "id_externo_ns": num_ot,
                "numero_ov": num_ot,
                "cliente_nombre": "BODEGA CONCEPCION (TRASLADO SCL-CCP)",
                "canal_venta": "TRASLADO SCL-CCP",
                "fecha_emision_ns": datetime.now().isoformat(),
                "estado_ns": "PENDIENTE_PICKING",
                "operador_asignado": None,
            }).execute()
            if not res.data or res.data[0].get("id") is None:
                raise RuntimeError("Supabase no devolvió la OT creada")
            id_ot = res.data[0]["id"]
            det = supabase.table("netsuite_detalle_ov").insert([{
                "orden_id": int(id_ot),
                "linea_ns": i,
                "sku": l["sku"],
                "cantidad_pedida": int(l["cantidad"]),
                "cantidad_comprometida": int(l["cantidad"]),
                "cantidad_pickeada": 0,
                "lote_asignado": "",
                "estado_linea": "PENDIENTE",
                "lotes_pickeados": "",
            } for i, l in enumerate(lineas, start=1)]).execute()
            if not det.data:
                raise RuntimeError("no se pudieron registrar las líneas de la OT")
        except Exception as ex:
            if id_ot is not None:
                try:
                    supabase.table("netsuite_detalle_ov").delete().eq("orden_id", id_ot).execute()
                    supabase.table("netsuite_ordenes_venta").delete().eq("id", id_ot).execute()
                except Exception:
                    pass
            self._notificar(f"Error creando la OT de traslado: {_error(ex)}", "#B91C1C")
            return
        total = sum(l["cantidad"] for l in lineas)
        texto = (f"OT {num_ot} creada desde {archivo}: {len(lineas)} SKU, {_miles(total)} UN. "
                 "Ya está disponible en el celular (Picking OT).")
        self.lbl_resultado.value = texto
        self.lbl_resultado.color = UI["exito"]
        self._notificar(texto, "#047857")
        self._update()
