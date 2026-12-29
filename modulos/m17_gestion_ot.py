import os
from datetime import datetime
import pandas as pd
import flet as ft
from dependencias import *
from modulos.m16_avance_ot import AvanceOtPanel, _tabla, _celda, _miles, _n, _error, _ic, _norm, sku_excel


# =====================================================================
# GESTIÓN DE OT (traslados desde Santiago a Concepción y a Temuco) · módulo propio del PC
#   1. Crear OT: subir el Excel de abastecimiento. Columna "SCL a CCP (Un)" → OT-CCP-…;
#      columna "SCL a ZCO (Un)" (si viene) → OT-ZCO-… (Temuco). Las dos se pickean en Santiago.
#      La OT-ZCO viaja en el mismo camión, pasa por Concepción sin entrar a su stock (script 129) y
#      Temuco la recibe en el WMS (Recepción de traslados, script 159). "Extraer de CCP a ZCO" no se carga: Concepción lo hace a mano.
#   2. Últimas OT: lista con estado y avance.
#   3-7. Avance de una OT, cada cosa en su pantalla: avance, pallets LPN, fotos de la fecha, operadores y ritmo,
#        SKU. La fila de arriba (OT, Sumar Excel) es común.
#   8. Revisión de packing: pallets contados a ciegas en el celular antes de enviar (script 101).
# =====================================================================

DESTINOS_OT = {
    "CCP": {"prefijo": "OT-CCP-", "columna": "scl a ccp (un)", "nombre": "Concepción",
            "cliente": "BODEGA CONCEPCION (TRASLADO SCL-CCP)", "canal": "TRASLADO SCL-CCP"},
    "ZCO": {"prefijo": "OT-ZCO-", "columna": "scl a zco (un)", "nombre": "Temuco",
            "cliente": "BODEGA TEMUCO VIA CONCEPCION (TRASLADO SCL-ZCO)", "canal": "TRASLADO SCL-ZCO"},
}


def leer_excel_traslado(ruta: str) -> dict:
    """Lee el Excel de abastecimiento. Sirve el formato de siempre (hoja "Traslado", encabezado en la fila 3)
    y el nuevo con Temuco (por ejemplo la hoja "Detalle Marco-Jorge-Ignacio"): busca la hoja con las columnas
    "Artículo" y "SCL a CCP (Un)" y, si viene, "SCL a ZCO (Un)". SKU repetidos se suman.
    "USA603 FC" o "LKD650 FC (PO184)" se cargan como USA603 / LKD650 (fecha corta: se avisa en la vista previa).
    Devuelve {"CCP": [...], "ZCO": [...], "hoja": str, "fecha_corta": [...], "desde_ccp_a_zco": int}."""
    hojas = pd.read_excel(ruta, sheet_name=None, header=None)
    orden = sorted(hojas.keys(), key=lambda h: 0 if _norm(h) == "traslado" else 1)
    for hoja in orden:
        df = hojas[hoja]
        for fila_enc in range(min(len(df), 15)):
            enc = [_norm(x) for x in df.iloc[fila_enc].tolist()]
            if "articulo" not in enc or DESTINOS_OT["CCP"]["columna"] not in enc:
                continue
            col_sku = enc.index("articulo")
            col_desc = next((i for i, c in enumerate(enc) if c.startswith("descrip")), None)
            cols = {d: enc.index(v["columna"]) for d, v in DESTINOS_OT.items() if v["columna"] in enc}
            col_extra = next((i for i, c in enumerate(enc) if c.startswith("extraer de ccp a zco")), None)
            res = {"CCP": {}, "ZCO": {}, "hoja": str(hoja), "fecha_corta": [], "desde_ccp_a_zco": 0}
            for _, fila in df.iloc[fila_enc + 1:].iterrows():
                crudo = "" if pd.isna(fila.iloc[col_sku]) else str(fila.iloc[col_sku]).strip().upper()
                if not crudo or crudo == "NAN" or "TOTAL" in crudo:
                    continue
                sku = sku_excel(crudo)
                if sku != crudo and crudo not in res["fecha_corta"]:
                    res["fecha_corta"].append(crudo)
                desc = ""
                if col_desc is not None and not pd.isna(fila.iloc[col_desc]):
                    desc = str(fila.iloc[col_desc]).strip().upper()
                for d, c in cols.items():
                    try:
                        cant = int(round(float(fila.iloc[c]))) if not pd.isna(fila.iloc[c]) else 0
                    except (TypeError, ValueError):
                        cant = 0
                    if cant > 0:
                        x = res[d].setdefault(sku, {"sku": sku, "descripcion": desc or "TRASLADO", "cantidad": 0})
                        x["cantidad"] += cant
                if col_extra is not None and not pd.isna(fila.iloc[col_extra]):
                    try:
                        res["desde_ccp_a_zco"] += max(int(round(float(fila.iloc[col_extra]))), 0)
                    except (TypeError, ValueError):
                        pass
            if res["CCP"] or res["ZCO"]:
                res["CCP"], res["ZCO"] = list(res["CCP"].values()), list(res["ZCO"].values())
                return res
    raise ValueError('no encontré una hoja con las columnas "Artículo" y "SCL a CCP (Un)" con cantidades mayores que cero')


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
            ft.Text("Formato del Excel de abastecimiento:", size=12, weight=ft.FontWeight.W_600, color=UI["texto"]),
            ft.Text("· La hoja con las columnas \"Artículo\", \"Descripción\" y \"SCL a CCP (Un)\" (la hoja \"Traslado\" de "
                    "siempre o \"Detalle Marco-Jorge-Ignacio\").", size=12, color=UI["texto_2"]),
            ft.Text("· Si trae \"SCL a ZCO (Un)\" se crea además la OT de Temuco (OT-ZCO-…): se pickea en Santiago, va en el "
                    "mismo camión y pasa por Concepción sin entrar a su stock.", size=12, color=UI["texto_2"]),
            ft.Text("· \"Extraer de CCP a ZCO\" no se carga: lo que sale del stock de Concepción a Temuco se hace a mano.",
                    size=12, color=UI["texto_2"]),
            ft.Text("· Antes de grabar se muestra el resumen por destino para confirmar.", size=12, color=UI["texto_2"]),
            ft.Text("· Las OT quedan en PICKING RF (OT-CCP-0001… y OT-ZCO-0001…). Para agregar cajas a una OT que ya "
                    "está en picking use \"Sumar Excel a esta OT\" (arriba, en Avance).", size=12, color=UI["texto_2"]),
        ], spacing=4, tight=True)
        self.sub_crear = ui_tarjeta(
            ft.Column([
                pasos,
                ft.Row([ui_boton("Subir Excel de abastecimiento", _ic("UPLOAD_FILE_ROUNDED"), self._subir_excel)],
                       spacing=10, wrap=True),
                self.lbl_resultado,
            ], spacing=12, tight=True),
            titulo="Crear OT de traslado (Concepción y Temuco)", icono=_ic("NOTE_ADD_OUTLINED", "UPLOAD_FILE_ROUNDED"),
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
                    "Traslados desde Santiago a Concepción y Temuco: crear la OT desde Excel y seguir su avance",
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
                _celda(self._estado_txt(x), UI["alerta"] if x.get("en_picking") else UI["texto_2"]),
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

    @staticmethod
    def _estado_txt(x) -> str:
        est = str(x.get("estado_ns") or "")
        if str(x.get("numero_ov") or "").upper().startswith("OT-ZCO-") and est.upper() == "EN_TRANSITO_CCP":
            return "EN CAMINO A TEMUCO (VÍA CONCE)"
        return est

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
            datos = leer_excel_traslado(ruta)
        except Exception as ex:
            self._notificar(f"No se pudo leer el Excel: {ex}", "#B91C1C")
            return
        destinos = [d for d in ("CCP", "ZCO") if datos[d]]
        tot = {d: sum(l["cantidad"] for l in datos[d]) for d in destinos}
        por_sku = {}
        for d in destinos:
            for l in datos[d]:
                x = por_sku.setdefault(l["sku"], {"descripcion": l["descripcion"], "CCP": 0, "ZCO": 0})
                x[d] += l["cantidad"]
        tabla = _tabla([("SKU", False), ("Descripción", False), ("A Concepción", True), ("A Temuco", True)])
        for sku in sorted(por_sku):
            x = por_sku[sku]
            tabla.rows.append(ft.DataRow(cells=[
                _celda(sku, UI["acento"], ft.FontWeight.W_600),
                _celda(str(x["descripcion"])[:44], UI["texto_2"]),
                _celda(_miles(x["CCP"]) if x["CCP"] else "—", peso=ft.FontWeight.W_700),
                _celda(_miles(x["ZCO"]) if x["ZCO"] else "—", peso=ft.FontWeight.W_700),
            ]))
        resumen = " · ".join(f"{DESTINOS_OT[d]['nombre']}: {len(datos[d])} SKU, {_miles(tot[d])} UN" for d in destinos)
        avisos = []
        if datos["fecha_corta"]:
            avisos.append(ft.Text("Fecha corta (se cargan con el SKU base; al pickear elegir el lote FC): "
                                  + ", ".join(datos["fecha_corta"]), size=11.5, color=UI["alerta"]))
        if datos["desde_ccp_a_zco"]:
            avisos.append(ft.Text(f"No se carga: {_miles(datos['desde_ccp_a_zco'])} UN que salen del stock de Concepción "
                                  "a Temuco (se hacen a mano en Conce).", size=11.5, color=UI["texto_3"]))
        crear = " y ".join(f"{DESTINOS_OT[d]['prefijo']}…" for d in destinos)

        def confirmar(ev=None):
            try:
                self.page.pop_dialog()
            except Exception:
                pass
            hechas = []
            for d in destinos:
                num = self._crear_ot(datos[d], os.path.basename(ruta), d)
                if not num:
                    break
                hechas.append(f"{num} ({DESTINOS_OT[d]['nombre']}: {len(datos[d])} SKU, {_miles(tot[d])} UN)")
            if hechas:
                texto = "Creada(s) " + " y ".join(hechas) + ". Ya están en el celular (Picking OT)."
                self.lbl_resultado.value = texto
                self.lbl_resultado.color = UI["exito"]
                self._notificar(texto, "#047857")
                self._update()

        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"],
            title=ft.Text("Crear OT de traslado", size=18, weight=ft.FontWeight.W_700, color=UI["texto"]),
            content=ft.Container(width=760, content=ft.Column([
                ft.Text(f"Archivo {os.path.basename(ruta)} · hoja \"{datos['hoja']}\"", size=12, color=UI["texto_2"]),
                ft.Text(resumen, size=13, weight=ft.FontWeight.W_700, color=UI["texto"]),
                ui_tabla(tabla, 340),
                *avisos,
                ft.Text(f"Se crea {crear} lista(s) para el picking en el celular. La de Temuco lleva en la etiqueta del pallet "
                        "\"BODEGA TEMUCO VIA CONCEPCION\" y no se recibe en el stock de Concepción.",
                        size=11, color=UI["texto_3"]),
            ], spacing=10, tight=True)),
            actions=[ui_boton("Cancelar", None, lambda ev: self.page.pop_dialog(), "texto"),
                     ui_boton(f"Crear {len(destinos)} OT", _ic("CHECK_ROUNDED"), confirmar)],
            actions_alignment=ft.MainAxisAlignment.END,
        ))

    def _crear_ot(self, lineas: list, archivo: str, destino: str = "CCP"):
        """Igual que antes en Olas y packing: cabecera en netsuite_ordenes_venta y líneas en netsuite_detalle_ov.
        Si fallan las líneas, se borra la cabecera para no dejar una OT vacía. Devuelve el número o None."""
        cfg = DESTINOS_OT[destino]
        id_ot = None
        try:
            bodega = obtener_bodega_activa(self.page)
            prefijo = cfg["prefijo"]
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
                "cliente_nombre": cfg["cliente"],
                "canal_venta": cfg["canal"],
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
            self._notificar(f"Error creando la OT de traslado a {cfg['nombre']}: {_error(ex)}", "#B91C1C")
            return None
        return num_ot
