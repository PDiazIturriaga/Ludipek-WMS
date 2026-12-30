import os
import time
import inspect
import re
from datetime import datetime
import pandas as pd
import flet as ft
from dependencias import *
from modulos.m2_ocupacion import OcupacionCD


class PutawayModulo:
    def __init__(self, page: ft.Page, tarjetas_adaptables: list, kpis_adaptables: list):
        self.page = page
        self.tarjetas_adaptables = tarjetas_adaptables
        self.kpis_adaptables = kpis_adaptables

        # --- 1. PALETA OSCURA (ESTILO MONITOR INDUSTRIAL) ---
        BG_MODULO = "#1B2122"
        BG_CARD = "#262E30"
        BG_INPUT = "#1D2426"
        BG_DIGITAL = "#121718"
        BORDER_COLOR = "#3B484B"
        ACCENT_TEAL = "#527976"
        ACCENT_CYAN = "#38BDF8"
        ACCENT_BLUE = "#0284C7"
        ACCENT_PURPLE = "#8B5CF6"
        ACCENT_AMBER = "#F59E0B"
        ACCENT_GREEN = "#10B981"
        TEXT_WHITE = "#FFFFFF"
        TEXT_MUTED = "#94A3B8"

        # --- 2. VARIABLES DE ESTADO ---
        lpns_en_anden = []
        stock_en_racks = []
        mapa_descripciones_sku = {}
        mapa_multiplos_sku = {}
        mapa_picking_fijo = {}   # sku -> ubicación de picking asignada (wms_ubicacion_picking_sku)
        zona_seleccionada = "TODOS_RACKS"
        ubicaciones_bodega = []          # códigos de bodega_ubicaciones (para ocupación y gemelo 3D)
        capacidad_ubic = {}              # código -> capacidad en pallets (arena por sector, script 156)
        ultima_bodega_sincronizada = None

        # --- HELPERS DE AISLAMIENTO MULTI-BODEGA CON RESPALDO SEGURO ---
        def obtener_bodega_actual() -> str:
            bod = str(getattr(self.page, "bodega_actual", "") or "").strip()
            return bod if bod in BODEGAS_WMS else "Bodega Santiago"

        def coincide_bodega_fila(fila: dict, bodega_objetivo: str = None) -> bool:
            if not isinstance(fila, dict):
                return False
            bod_obj = (bodega_objetivo or obtener_bodega_actual()).strip()
            bod_fila = str(fila.get("bodega") or "").strip()
            if not bod_fila or bod_fila.upper() in ("NONE", "NULL"):
                return bod_obj.upper() == "BODEGA SANTIAGO"
            return bod_fila.upper() == bod_obj.upper()

        # --- 3. FUNCIONES AUXILIARES DE UI ---
        def notificar(texto: str, color: str = "#0284C7"):
            from dependencias import notificar_global
            notificar_global(self.page, texto, color)

        def reimprimir_desde_fila(lpn_cod: str):
            from dependencias import reimprimir_desde_fila_global
            reimprimir_desde_fila_global(self.page, lpn_cod)

        def tarjeta_dark(contenido, padding=14, expand_val=None, height_val=None, width_val=None):
            t = ft.Container(
                content=contenido,
                padding=padding,
                height=height_val,
                width=width_val,
                expand=expand_val,
                bgcolor=BG_CARD,
                border_radius=8,
                border=ft.Border.all(1, BORDER_COLOR),
                shadow=ft.BoxShadow(blur_radius=10, color="#40000000", offset=ft.Offset(0, 3)),
            )
            if isinstance(self.tarjetas_adaptables, list):
                self.tarjetas_adaptables.append(t)
            return t

        def texto_dark(label: str, width: int = None, expand=None, value: str = "", on_change=None):
            return ft.TextField(
                label=label,
                width=width,
                expand=expand,
                value=value,
                dense=True,
                text_size=12,
                color=TEXT_WHITE,
                bgcolor=BG_INPUT,
                border_color=BORDER_COLOR,
                focused_border_color=ACCENT_CYAN,
                label_style=ft.TextStyle(size=11, color=TEXT_MUTED),
                content_padding=ft.Padding.symmetric(horizontal=12, vertical=10),
                on_change=on_change,
                border_radius=6,
            )

        def opt_w(key, text):
            return ft.DropdownOption(
                key=key,
                text=text,
                content=ft.Container(
                    content=ft.Text(text, color=TEXT_WHITE, size=12),
                    alignment=ft.Alignment.CENTER_LEFT,
                ),
            )

        def dropdown_dark(label: str, width: int = None, expand=None, value: str = None, options: list = None):
            opts = []
            for o in (options or []):
                if isinstance(o, ft.DropdownOption) and not o.content:
                    opts.append(opt_w(o.key, o.text))
                else:
                    opts.append(o)
            return ft.Dropdown(
                label=label, width=width, expand=expand, value=value, options=opts,
                dense=True, color=TEXT_WHITE, bgcolor=BG_INPUT, border_color=BORDER_COLOR,
                focused_border_color=ACCENT_CYAN, text_style=ft.TextStyle(size=12, color=TEXT_WHITE),
                label_style=ft.TextStyle(size=11, color=TEXT_MUTED),
                content_padding=ft.Padding.symmetric(horizontal=12, vertical=8), border_radius=6,
            )

        def crear_caja_digital(txt_control: ft.Text, etiqueta_inf: str, color_borde: str = "#6366F1", ancho: int = 88):
            return ft.Column(
                [
                    ft.Container(
                        width=ancho,
                        height=58,
                        bgcolor=BG_DIGITAL,
                        border_radius=6,
                        border=ft.Border.all(1.5, color_borde),
                        alignment=ft.Alignment.CENTER,
                        shadow=ft.BoxShadow(blur_radius=6, color="#33000000"),
                        content=txt_control,
                    ),
                    ft.Text(etiqueta_inf, size=10, color=TEXT_MUTED, weight=ft.FontWeight.W_600),
                ],
                horizontal_alignment=ft.CrossAxisAlignment.CENTER,
                spacing=4,
            )

        # --- 4. PAGINACIÓN SUPABASE Y CLASIFICADOR DE RACKS ---
        def cargar_tabla_paginada(tabla: str, max_filas: int = 4000, filtrar_bodega: bool = False) -> list:
            acumulado = []
            paso = 1000
            bodega_act = obtener_bodega_actual()
            for offset in range(0, max_filas, paso):
                res = supabase.table(tabla).select("*").range(offset, offset + paso - 1).execute()
                lote = res.data or []
                if filtrar_bodega:
                    acumulado.extend([f for f in lote if coincide_bodega_fila(f, bodega_act)])
                else:
                    acumulado.extend(lote)
                if len(lote) < paso:
                    break
            return acumulado

        ZONAS_ARENA = {"MK": "ARENA MARKETING", "BE": "ARENA BODEGA E", "ME": "MERMA ARENA"}
        # Bodega Temuco (script 155): pisos y estantes por prefijo. Se muestran como "racks" (tarjetas con ocupación).
        ZONAS_TEMUCO = {"AL": ("RACK AL", "America Litter", 0), "GW": ("RACK GW", "Gigwi", 0), "IN": ("RACK IN", "Inaba", 0),
                        "GC": ("RACK GC", "Gigwi camas (piso 2)", 0), "MT": ("RACK MT", "Marketing", 0),
                        "FC": ("RACK FC", "Fecha corta", 0), "ZP": ("RACK ZP", "Zona picking", 1),
                        "EI": ("RACK EI", "Estante Inaba", 1), "ET": ("RACK ET", "Estante Trixie", 1),
                        "EM": ("RACK EM", "Estante Marketing", 1), "EF": ("RACK EF", "Estante Feral", 1),
                        "EV": ("RACK EV", "Estante Vetplus", 1), "EB": ("RACK EB", "Estante Boehringer (piso 2)", 1)}
        NOMBRE_ZONA_TEMUCO = {v[0]: v[1] for v in ZONAS_TEMUCO.values()}

        def es_bodega_temuco() -> bool:
            return "TEMUCO" in obtener_bodega_actual().upper()
        COLOR_ARENA = "#D4A373"

        def clasificar_rack_y_nivel(codigo_ubicacion: str) -> tuple:
            ubi = str(codigo_ubicacion or "").strip().upper()
            if not ubi or ubi in ("ANDEN", "RECEPCION", "PENDIENTE", "SIN UBICACION", "NONE", "NULL") \
                    or ubi.startswith(("ANDÉN", "ANDEN")):
                return ("RECEPCION", "ANDÉN RECEPCIÓN", 0)
            # Zonas de arena: MK/BE = columnas de piso (arena), ME = posiciones de 2 pallets (mermas de arena)
            if ubi == "FARMACIA":
                return ("FARMACIA", "PICKING FARMACIA", 1)
            if ubi == "ESTANTE-GIWI":          # estante provisorio de picking Giwi (script 41)
                return ("ESTANTE GIWI", "PICKING GIWI", 1)
            if ubi == "ZONA-DEV":              # devoluciones en cuarentena / aptas por ubicar (script 154)
                return ("DEVOLUCIONES", "DEVOLUCIÓN", 0)
            if ubi == "ZONA-REACOND":          # devoluciones clase B a reacondicionar (script 154)
                return ("REACONDICIONAMIENTO", "REACONDICIONAMIENTO", 0)
            # Perú Céntrica (scripts 148 y 149): refrigeradoras R-01-01, estante E1-01-01 y pisos P1-01 … P5-05
            if "PERU" in obtener_bodega_actual().upper():
                if re.match(r"^R-\d{2}-\d{2}$", ubi):
                    return ("REFRIGERADORAS", "CADENA DE FRÍO", 1)
                if re.match(r"^E(1|A)-\d{2}-\d{2}$", ubi):
                    return ("ESTANTE E1", "PICKING ESTANTE", 1)
                m_piso = re.match(r"^(P[1-9])-\d{2}$", ubi)
                if m_piso:
                    es_p1 = m_piso.group(1) == "P1"
                    return (f"PISO {m_piso.group(1)}", "PICKING PISO" if es_p1 else "PISO", 1 if es_p1 else 0)
            if es_bodega_temuco():
                m_tco = re.match(r"^([A-Z]{2})-\d{2}-\d{2}$", ubi)
                if m_tco and m_tco.group(1) in ZONAS_TEMUCO:
                    clave_t, _nom_t, niv_t = ZONAS_TEMUCO[m_tco.group(1)]
                    return (clave_t, "PICKING" if niv_t == 1 else "PISO", niv_t)
            m_arena = re.match(r"^(MK|ME|BE)-\d{2}-\d{2}$", ubi)
            if m_arena:
                return (ZONAS_ARENA[m_arena.group(1)], "ARENA (PISO)", 0)
            partes = ubi.replace("_", "-").split("-")
            prefijo = partes[0].strip() if partes else "A"
            letra = prefijo[0] if prefijo else "A"
            rack_nombre = f"RACK {letra}"

            nivel_num = 2
            if len(partes) >= 3:
                ult = partes[-1].replace("N", "").replace("P", "").strip()
                try:
                    nivel_num = int(ult)
                except Exception:
                    nivel_num = 2
            elif "N1" in ubi or ubi.endswith("-01") or ubi.endswith("-1"):
                nivel_num = 1

            zona_nivel_str = "PICKING NIVEL 1" if nivel_num <= 1 else "RESERVA ALTURA"
            return (rack_nombre, zona_nivel_str, nivel_num)

        def formatear_fecha_vista(valor_f) -> str:
            s = str(valor_f or "").strip()
            if not s or s in ("None", "null", "S/F", "-"):
                return "S/F"
            for fmt in ("%Y-%m-%d", "%d-%m-%Y", "%Y/%m/%d", "%d/%m/%Y"):
                try:
                    return datetime.strptime(s[:10], fmt).strftime("%d-%m-%Y")
                except ValueError:
                    continue
            return s[:10]

        def parsear_fecha_fefo(valor_f) -> datetime:
            """Convierte una fecha de vencimiento en datetime para ordenar candidatos FEFO (primero en vencer, primero en bajar)."""
            s = str(valor_f or "").strip()
            if not s or s.upper() in ("NONE", "NULL", "S/F", "-"):
                return datetime(2099, 12, 31)
            for fmt in ("%d-%m-%Y", "%d/%m/%Y", "%Y-%m-%d", "%Y/%m/%d"):
                try:
                    return datetime.strptime(s[:10], fmt)
                except ValueError:
                    continue
            return datetime(2099, 12, 31)

        # --- 5. CONTROLES Y CONTADORES DIGITALES ---
        lbl_dig_anden = ft.Text("0", size=22, weight=ft.FontWeight.W_900, color=ACCENT_AMBER, font_family="Consolas")
        lbl_dig_racks = ft.Text("0", size=22, weight=ft.FontWeight.W_900, color=ACCENT_CYAN, font_family="Consolas")
        lbl_dig_picking_n1 = ft.Text("0", size=22, weight=ft.FontWeight.W_900, color=ACCENT_GREEN, font_family="Consolas")
        lbl_dig_reserva_alt = ft.Text("0", size=22, weight=ft.FontWeight.W_900, color=ACCENT_PURPLE, font_family="Consolas")

        lbl_dig_unid_zona = ft.Text("0", size=17, weight=ft.FontWeight.W_900, color=TEXT_WHITE, font_family="Consolas")
        lbl_dig_skus_zona = ft.Text("0", size=17, weight=ft.FontWeight.W_900, color=ACCENT_CYAN, font_family="Consolas")
        lbl_dig_pos_ocup = ft.Text("0", size=17, weight=ft.FontWeight.W_900, color="#34D399", font_family="Consolas")
        lbl_dig_alertas_reapro = ft.Text("0", size=17, weight=ft.FontWeight.W_900, color="#F87171", font_family="Consolas")

        fila_botones_zonas = ft.Row(spacing=12, wrap=True, alignment=ft.MainAxisAlignment.START)
        fila_barras_racks = ft.Row(
            spacing=18,
            alignment=ft.MainAxisAlignment.SPACE_AROUND,
            vertical_alignment=ft.CrossAxisAlignment.END,
            scroll=ft.ScrollMode.AUTO,
        )

        lbl_titulo_tabla_monitor = ft.Text(
            "MAPA EN VIVO DE STOCK EN RACKS (APP MÓVIL RF)",
            size=13,
            weight=ft.FontWeight.BOLD,
            color=ACCENT_CYAN,
        )
        lbl_subtitulo_tabla_monitor = ft.Text(
            "Haz clic en los botones superiores (Recepción, Rack A, Rack B...) para filtrar por zona.",
            size=11,
            color=TEXT_MUTED,
        )

        # Controles de la Zona Consultador (Separada)
        txt_cons_buscar = texto_dark(
            label="Buscar por SKU, LPN, Lote, Descripción o Ubicación (Ej: A-01-02)...",
            expand=True,
        )
        dd_cons_zona = dropdown_dark(
            label="Zona / Rack",
            width=205,
            value="TODOS",
            options=[
                opt_w("TODOS", "TODO EL CD (RACKS + ANDÉN)"),
                opt_w("SOLO_RACKS", "SOLO EN RACKS"),
                opt_w("RECEPCION", "SOLO EN RECEPCIÓN"),
                opt_w("RACK A", "RACK A"),
                opt_w("RACK B", "RACK B"),
                opt_w("RACK C", "RACK C"),
                opt_w("RACK D", "RACK D"),
            ],
        )
        dd_cons_nivel = dropdown_dark(
            label="Nivel Operativo",
            width=190,
            value="TODOS",
            options=[
                opt_w("TODOS", "TODOS LOS NIVELES"),
                opt_w("PICKING NIVEL 1", "NIVEL 1 (PICKING)"),
                opt_w("RESERVA ALTURA", "NIVEL 2+ (RESERVA)"),
                opt_w("ARENA (PISO)", "ARENA (PISO)"),
                opt_w("ANDÉN RECEPCIÓN", "ANDÉN RECEPCIÓN"),
            ],
        )
        dd_cons_qa = dropdown_dark(
            label="Estado QA",
            width=155,
            value="TODOS",
            options=[
                opt_w("TODOS", "TODOS"),
                opt_w("APROBADO", "APROBADO"),
                opt_w("CUARENTENA", "CUARENTENA"),
                opt_w("RECHAZADO", "RECHAZADO"),
            ],
        )

        lbl_cons_res_lpns = ft.Text("0 LPNs", size=17, weight=ft.FontWeight.W_900, color=ACCENT_CYAN, font_family="Consolas")
        lbl_cons_res_unid = ft.Text("0 UN", size=17, weight=ft.FontWeight.W_900, color="#34D399", font_family="Consolas")
        lbl_cons_res_skus = ft.Text("0 SKUs", size=17, weight=ft.FontWeight.W_900, color=TEXT_WHITE, font_family="Consolas")
        lbl_cons_res_ubic = ft.Text("0 Ubic.", size=17, weight=ft.FontWeight.W_900, color=ACCENT_AMBER, font_family="Consolas")

        # --- 6. TABLAS ---
        cols_stock = [
            ("UBICACIÓN", ACCENT_CYAN),
            ("RACK / ZONA", TEXT_WHITE),
            ("NIVEL OPERATIVO", TEXT_MUTED),
            ("LPN PALLET", ACCENT_CYAN),
            ("SKU", TEXT_WHITE),
            ("DESCRIPCIÓN", TEXT_MUTED),
            ("UNIDADES", "#34D399"),
            ("LOTE", TEXT_WHITE),
            ("VENCIMIENTO", TEXT_WHITE),
            ("CALIDAD (QA)", TEXT_WHITE),
            ("ETIQUETA", TEXT_WHITE),
        ]
        # Mover pallets masivos: casilla para elegir varios LPN (la del encabezado marca los visibles)
        seleccion_mover = {}                       # lpn -> item
        visibles_tabla = {"monitor": [], "cons": []}
        chk_todos_monitor = ft.Checkbox(value=False, tooltip="Marcar o desmarcar los pallets visibles")
        chk_todos_cons = ft.Checkbox(value=False, tooltip="Marcar o desmarcar los pallets visibles")
        tabla_monitor_zona = ft.DataTable(
            heading_row_color=UI["card_alt"], heading_row_height=38, data_row_min_height=40, data_row_max_height=48,
            column_spacing=20, horizontal_margin=14, divider_thickness=0.5,
            columns=[ft.DataColumn(chk_todos_monitor)] + [ft.DataColumn(ft.Text(c, size=11.5, weight=ft.FontWeight.W_600, color=UI["texto_2"])) for c in ["Ubicación", "Zona", "Nivel", "LPN", "SKU", "Descripción", "Unidades", "Lote", "Vencimiento", "Calidad", ""]],
            rows=[],
        )
        tabla_consultador_avanzado = ft.DataTable(
            heading_row_color=UI["card_alt"], heading_row_height=38, data_row_min_height=40, data_row_max_height=48,
            column_spacing=20, horizontal_margin=14, divider_thickness=0.5,
            columns=[ft.DataColumn(chk_todos_cons)] + [ft.DataColumn(ft.Text(c, size=11.5, weight=ft.FontWeight.W_600, color=UI["texto_2"])) for c in ["Ubicación", "Zona", "Nivel", "LPN", "SKU", "Descripción", "Unidades", "Lote", "Vencimiento", "Calidad", ""]],
            rows=[],
        )
        tabla_reabastecimiento = ft.DataTable(
            heading_row_color=UI["card_alt"], heading_row_height=38, data_row_min_height=40, data_row_max_height=48,
            column_spacing=20, horizontal_margin=14, divider_thickness=0.5,
            columns=[ft.DataColumn(ft.Text(c, size=11.5, weight=ft.FontWeight.W_600, color=UI["texto_2"])) for c in ["Prioridad", "SKU", "Descripción", "Stock nivel 1", "Stock reserva", "Bajar este LPN (FEFO)", "Desde", ""]],
            rows=[],
        )

        cont_tabla_monitor = ui_tabla(tabla_monitor_zona, 640)
        cont_tabla_consultador = ui_tabla(tabla_consultador_avanzado, 520)
        cont_tabla_reapro = ui_tabla(tabla_reabastecimiento, 520)
        fila_racks = ft.ResponsiveRow(spacing=8, run_spacing=8)
        fila_zonas = ft.ResponsiveRow(spacing=8, run_spacing=8)
        col_ocupacion_gemelo = ft.Column(spacing=10, tight=True)
        txt_buscar_zona = ft.TextField(
            label="Filtrar esta zona (SKU, LPN, lote, ubicación)", prefix_icon=ft.Icons.SEARCH_ROUNDED, width=360, dense=True,
            text_size=12.5, color=UI["texto"], bgcolor=UI["input"], border_color=UI["borde"], focused_border_color=UI["acento"],
            label_style=ft.TextStyle(size=11.5, color=UI["texto_2"]), border_radius=8,
        )

        # --- 7. SINCRONIZACIÓN DE DATOS CON SUPABASE ---
        def construir_item_stock(
            ubi_cod: str,
            lpn_u: str,
            sku_u: str,
            unid_u: int,
            cajas_u: int,
            lote_raw: str,
            venc_raw,
            desc_extra: str = "",
        ) -> dict:
            lote_limpio, qa_est = extraer_estado_qa(lote_raw or "S/L")
            venc_str = formatear_fecha_vista(venc_raw)
            rack_nom, zona_niv_str, niv_num = clasificar_rack_y_nivel(ubi_cod)
            return {
                "ubicacion": ubi_cod,
                "rack": rack_nom,
                "zona_nivel": zona_niv_str,
                "nivel_num": niv_num,
                "lpn": lpn_u or "S/LPN",
                "sku": sku_u or "-",
                "descripcion": mapa_descripciones_sku.get(sku_u, desc_extra or "Producto Almacenado"),
                "unidades": unid_u,
                "cajas": cajas_u,
                "lote": lote_limpio,
                "vencimiento": venc_str,
                "qa": qa_est,
                "bodega": obtener_bodega_actual(),
            }

        def sincronizar_datos_supabase():
            nonlocal lpns_en_anden, stock_en_racks, mapa_descripciones_sku, mapa_multiplos_sku, ultima_bodega_sincronizada, ubicaciones_bodega, mapa_picking_fijo
            bodega_act = obtener_bodega_actual()
            try:
                filas_ubic = leer_tabla_paginada(lambda: supabase.table("bodega_ubicaciones")
                                                 .select("codigo_ubicacion, bodega, capacidad_pallets").eq("bodega", bodega_act))
                ubicaciones_bodega = sorted({
                    str(u.get("codigo_ubicacion") or "").strip().upper()
                    for u in filas_ubic
                    if u.get("codigo_ubicacion") and not str(u.get("codigo_ubicacion")).upper().startswith("ZONA")
                })
                capacidad_ubic.clear()
                for u in filas_ubic:
                    try:
                        if u.get("codigo_ubicacion") and u.get("capacidad_pallets"):
                            capacidad_ubic[str(u["codigo_ubicacion"]).strip().upper()] = int(u["capacidad_pallets"])
                    except (TypeError, ValueError):
                        pass
            except Exception as ex_u:
                print(f"[WARN] Ubicaciones de {bodega_act}: {ex_u}")
                ubicaciones_bodega = []
            try:
                filas_mae = maestra_cacheada()          # en memoria 5 min (antes se leía entera en cada apertura)
                mapa_descripciones_sku = {}
                mapa_multiplos_sku = {}
                for m in filas_mae:
                    s_k = str(m.get("sku", "")).strip().upper()
                    if s_k:
                        if m.get("descripcion"):
                            mapa_descripciones_sku[s_k] = str(m.get("descripcion") or "")
                        try:
                            mult_m = max(1, int(float(m.get("multiplo") or 1)))
                            if mult_m > mapa_multiplos_sku.get(s_k, 1):
                                mapa_multiplos_sku[s_k] = mult_m
                        except Exception:
                            pass
            except Exception:
                mapa_descripciones_sku = {}
            try:
                filas_pf = supabase.table("wms_ubicacion_picking_sku").select("sku, ubicacion").eq(
                    "bodega", obtener_bodega_activa(self.page)).execute().data or []
                mapa_picking_fijo = {str(f.get("sku") or "").upper(): str(f.get("ubicacion") or "").upper() for f in filas_pf}
            except Exception:
                mapa_picking_fijo = {}       # (antes además borraba los múltiplos de caja recién leídos)

            mapa_rec_por_lpn = {}
            filas_recepcion = []
            lpns_anden_rpc = None
            try:
                # Script 77: una sola consulta con la recepción de lo que hoy está en stock o en el andén.
                # Antes se descargaba todo el historial de recepciones (cortado en 4.000 filas).
                info_rec = supabase.rpc("wms_info_recepcion_stock", {"p_bodega": bodega_act}).execute().data or {}
                filas_recepcion = list(info_rec.get("rec") or [])
                lpns_anden_rpc = {str(x or "").strip().upper() for x in (info_rec.get("anden") or [])}
            except Exception:
                filas_recepcion = []
                lpns_anden_rpc = None
            try:
                if lpns_anden_rpc is None:
                    filas_recepcion = cargar_tabla_paginada("registro_recepcion", 100000, filtrar_bodega=True)
                for r in filas_recepcion:
                    lpn_k = str(r.get("lpn") or "").strip().upper()
                    if lpn_k:
                        mapa_rec_por_lpn[lpn_k] = r
            except Exception:
                filas_recepcion = []

            ubicados_map = {}
            lpns_ubicados_set = set()

            for nom_tabla in ("bodega_inventario_ubicacion",):
                # Si la tabla principal ya cargó el inventario de los racks, evitamos llamadas HTTP innecesarias a las tablas secundarias
                if nom_tabla != "bodega_inventario_ubicacion" and ubicados_map:
                    continue
                try:
                    filas_u = cargar_tabla_paginada(nom_tabla, 100000, filtrar_bodega=True)
                    for row_u in filas_u:
                        ubi_cod = str(
                            row_u.get("ubicacion")
                            or row_u.get("codigo_ubicacion")
                            or row_u.get("posicion")
                            or ""
                        ).strip().upper()
                        lpn_u = str(
                            row_u.get("lpn")
                            or row_u.get("codigo_lpn")
                            or row_u.get("pallet")
                            or ""
                        ).strip().upper()
                        sku_u = str(row_u.get("sku") or "").strip().upper()
                        if not ubi_cod or (not lpn_u and not sku_u):
                            continue
                        if ubi_cod in ("ANDEN", "RECEPCION", "PENDIENTE", "SIN UBICACION", "NONE", "NULL"):
                            continue

                        info_rec = mapa_rec_por_lpn.get(lpn_u, {})
                        sku_f = sku_u or str(info_rec.get("sku") or "-").strip().upper()
                        unid_f = int(
                            row_u.get("cantidad_unidades")
                            or row_u.get("unidades")
                            or row_u.get("unidades_totales")
                            or row_u.get("cantidad")
                            or info_rec.get("unidades_totales")
                            or 0
                        )
                        if unid_f <= 0 and not lpn_u:
                            continue

                        cajas_f = int(row_u.get("cajas") or info_rec.get("cajas") or 1)
                        lote_f = str(row_u.get("lote") or info_rec.get("lote") or "S/L")
                        venc_f = (
                            row_u.get("fecha_vencimiento_cl")
                            or row_u.get("vencimiento")
                            or info_rec.get("fecha_vencimiento_cl")
                        )
                        clave_u = (ubi_cod, lpn_u or f"{sku_f}_{row_u.get('id')}")
                        if clave_u not in ubicados_map:
                            ubicados_map[clave_u] = construir_item_stock(
                                ubi_cod,
                                lpn_u,
                                sku_f,
                                unid_f,
                                cajas_f,
                                lote_f,
                                venc_f,
                                str(row_u.get("descripcion") or ""),
                            )
                            if lpn_u:
                                lpns_ubicados_set.add(lpn_u)
                except Exception:
                    continue

            for r in filas_recepcion:
                lpn_r = str(r.get("lpn") or "").strip().upper()
                ubi_r = str(
                    r.get("ubicacion")
                    or r.get("codigo_ubicacion")
                    or r.get("ubicacion_actual")
                    or ""
                ).strip().upper()
                if ubi_r and ubi_r not in ("ANDEN", "RECEPCION", "PENDIENTE", "SIN UBICACION", "NONE", "NULL"):
                    sku_r = str(r.get("sku") or "-").strip().upper()
                    clave_u = (ubi_r, lpn_r or sku_r)
                    if clave_u not in ubicados_map:
                        ubicados_map[clave_u] = construir_item_stock(
                            ubi_r,
                            lpn_r,
                            sku_r,
                            int(r.get("unidades_totales") or 0),
                            int(r.get("cajas") or 1),
                            str(r.get("lote") or "S/L"),
                            r.get("fecha_vencimiento_cl"),
                        )
                    if lpn_r:
                        lpns_ubicados_set.add(lpn_r)

            stock_en_racks = sorted(ubicados_map.values(), key=lambda x: (x["ubicacion"], x["lpn"]))

            # Pendientes de ubicar según el servidor (excluye recepciones cerradas/dadas de baja
            # y pallets ya almacenados que después se consumieron). Sin el script 21: regla local.
            lpns_anden_srv = lpns_anden_rpc
            if lpns_anden_srv is None:
                try:
                    lpns_anden_srv = {str(x.get("lpn") or "").strip().upper()
                                      for x in (supabase.rpc("wms_lpns_en_anden", {"p_bodega": bodega_act}).execute().data or [])}
                except Exception:
                    lpns_anden_srv = None

            anden_temp = []
            vistos_anden = set()
            for r in filas_recepcion:
                lpn_r = str(r.get("lpn") or "").strip().upper()
                if not lpn_r or lpn_r in lpns_ubicados_set or lpn_r in vistos_anden:
                    continue
                if lpns_anden_srv is not None and lpn_r not in lpns_anden_srv:
                    continue
                vistos_anden.add(lpn_r)
                sku_r = str(r.get("sku") or "-").strip().upper()
                anden_temp.append(
                    construir_item_stock(
                        "ANDÉN RECEPCIÓN",
                        lpn_r,
                        sku_r,
                        int(r.get("unidades_totales") or 0),
                        int(r.get("cajas") or 1),
                        str(r.get("lote") or "S/L"),
                        r.get("fecha_vencimiento_cl"),
                        "En Andén Recepción",
                    )
                )
            lpns_en_anden = anden_temp
            ultima_bodega_sincronizada = bodega_act

        # --- 8. COMPONENTES DINÁMICOS (BOTONES DE RACKS Y FILAS DE TABLA) ---
        def chip(texto: str, color: str):
            return ft.Container(
                padding=ft.Padding.symmetric(horizontal=8, vertical=3), border_radius=12,
                bgcolor=ft.Colors.with_opacity(0.14, color), border=ft.Border.all(1, ft.Colors.with_opacity(0.5, color)),
                content=ft.Text(texto, size=11, weight=ft.FontWeight.W_600, color=color),
            )

        # --- BAJA DE PALLET (solo administradores) ---
        def es_administrador() -> bool:
            return "ADMIN" in str(getattr(self.page, "rol_actual", "") or "").upper()

        MOTIVOS_BAJA = ["Despachado directo a cliente", "Pallet no existe en bodega", "Recepción duplicada", "Otro"]

        def abrir_baja_pallet(it: dict):
            if not es_administrador():
                notificar("Solo un administrador puede dar de baja un pallet.", "#B91C1C")
                return
            es_anden = it["rack"] == "RECEPCION"
            donde = "el andén" if es_anden else it["ubicacion"]
            dd_motivo = dropdown_dark("Motivo", width=420, value=MOTIVOS_BAJA[0],
                                      options=[ft.DropdownOption(key=m, text=m) for m in MOTIVOS_BAJA])
            txt_detalle = texto_dark("Detalle (N° de OV, guía, cliente…)", width=420)
            lbl_error = ft.Text("", size=12, color="#F87171")

            def cerrar(e=None):
                try:
                    self.page.pop_dialog()
                except Exception:
                    pass

            def confirmar(e=None):
                motivo = str(dd_motivo.value or "").strip()
                detalle = (txt_detalle.value or "").strip()
                if motivo == "Otro" and len(detalle) < 4:
                    lbl_error.value = "Escriba el detalle del motivo."
                    self.page.update()
                    return
                texto_motivo = motivo + (f" · {detalle}" if detalle else "")
                try:
                    r = supabase.rpc("wms_eliminar_pallet", {
                        "p_bodega": obtener_bodega_actual(), "p_lpn": it["lpn"],
                        "p_ubicacion": "ANDEN" if es_anden else it["ubicacion"],
                        "p_motivo": texto_motivo,
                        "p_usuario": str(getattr(self.page, "usuario_actual", "") or ""),
                    }).execute().data or {}
                except Exception as ex:
                    msg = str(getattr(ex, "message", None) or ex)
                    if "wms_eliminar_pallet" in msg and ("not find" in msg or "does not exist" in msg):
                        msg = "falta ejecutar 21_baja_pallet.sql en Supabase"
                    lbl_error.value = f"No se dio de baja: {msg.replace('WMS: ', '')}"
                    self.page.update()
                    return
                cerrar()
                un = int(r.get("unidades") or 0)
                notificar(f"Pallet {it['lpn']} dado de baja de {donde} ({un:,} UN).".replace(",", "."), "#047857")
                cargar_inventario_ubicaciones()

            dlg = ft.AlertDialog(
                bgcolor=UI["card"], title_text_style=ft.TextStyle(color=UI["texto"], size=18, weight=ft.FontWeight.BOLD),
                content_text_style=ft.TextStyle(color=UI["texto"], size=13),   # textos legibles sobre el fondo oscuro
                modal=True,
                title=ft.Text(f"Dar de baja {it['lpn']}", weight=ft.FontWeight.BOLD),
                content=ft.Container(width=440, content=ft.Column([
                    ft.Text(f"{it['sku']} · {it['descripcion'][:40]}", size=12.5),
                    ft.Text(f"{it['unidades']:,} UN · lote {it['lote']} · en {donde}".replace(",", "."), size=12.5),
                    ft.Text("El pallet sale del stock" + (" pendiente del andén" if es_anden else " de esa ubicación")
                            + ". Queda registrado en el kardex (BAJA_PALLET) con su motivo y su usuario.",
                            size=11.5, color=UI["texto_2"]),
                    dd_motivo, txt_detalle, lbl_error,
                ], spacing=10, tight=True)),
                actions=[
                    ui_boton("Cancelar", None, cerrar, "texto"),
                    ui_boton("Dar de baja", ft.Icons.DELETE_FOREVER_OUTLINED, confirmar, "peligro"),
                ],
                actions_alignment=ft.MainAxisAlignment.END,
            )
            self.page.show_dialog(dlg)

        # ---------- MOVER PALLETS MASIVOS (misma bodega) ----------
        # Cada LPN se mueve con wms_almacenar_lpn: su propia transacción, kardex y control de capacidad.
        lbl_sel_monitor = ft.Text("", size=12.5, weight=ft.FontWeight.W_600, color=UI["texto"])
        lbl_sel_cons = ft.Text("", size=12.5, weight=ft.FontWeight.W_600, color=UI["texto"])

        botones_baja_masiva = []

        def crear_barra_seleccion(lbl):
            btn_baja = ui_boton("Dar de baja", ft.Icons.DELETE_FOREVER_OUTLINED, lambda e: abrir_baja_masiva(), "peligro",
                                tooltip="Solo administradores: los pallets salen del stock con su motivo en el kardex")
            botones_baja_masiva.append(btn_baja)
            return ft.Container(
                visible=False, padding=ft.Padding.symmetric(horizontal=12, vertical=6), border_radius=8,
                bgcolor=ft.Colors.with_opacity(0.12, UI["acento"]), border=ft.Border.all(1, ft.Colors.with_opacity(0.5, UI["acento"])),
                content=ft.Row([
                    ft.Row([ft.Icon(ft.Icons.CHECK_BOX_ROUNDED, size=18, color=UI["acento"]), lbl], spacing=8, tight=True),
                    ft.Row([
                        ui_boton("Quitar selección", None, lambda e: limpiar_seleccion(), "texto"),
                        btn_baja,
                        ui_boton("Mover seleccionados", ft.Icons.MOVE_UP_ROUNDED, lambda e: abrir_mover_masivo()),
                    ], spacing=6, tight=True),
                ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN, vertical_alignment=ft.CrossAxisAlignment.CENTER, wrap=True),
            )

        barra_sel_monitor = crear_barra_seleccion(lbl_sel_monitor)
        barra_sel_cons = crear_barra_seleccion(lbl_sel_cons)

        def pintar_seleccion():
            n = len(seleccion_mover)
            un = sum(int(x.get("unidades") or 0) for x in seleccion_mover.values())
            txt = f"{n} pallet(s) seleccionados · {un:,} UN".replace(",", ".")
            for lbl, barra in ((lbl_sel_monitor, barra_sel_monitor), (lbl_sel_cons, barra_sel_cons)):
                lbl.value = txt
                barra.visible = n > 0
            for b in botones_baja_masiva:
                b.visible = es_administrador()
            for clave, chk_t in (("monitor", chk_todos_monitor), ("cons", chk_todos_cons)):
                vis = [x for x in visibles_tabla[clave] if x["lpn"] and x["lpn"] != "S/LPN"]
                chk_t.value = bool(vis) and all(x["lpn"] in seleccion_mover for x in vis)

        def alternar_seleccion(item: dict, marcar: bool):
            if marcar:
                seleccion_mover[item["lpn"]] = item
            else:
                seleccion_mover.pop(item["lpn"], None)
            pintar_seleccion()
            page.update()

        def repintar_filas():
            tabla_monitor_zona.rows = [crear_fila_tabla_stock(it) for it in visibles_tabla["monitor"]]
            tabla_consultador_avanzado.rows = [crear_fila_tabla_stock(it) for it in visibles_tabla["cons"]]
            pintar_seleccion()
            page.update()

        def marcar_visibles(clave: str, marcar: bool):
            for x in visibles_tabla[clave]:
                if x["lpn"] and x["lpn"] != "S/LPN":
                    if marcar:
                        seleccion_mover[x["lpn"]] = x
                    else:
                        seleccion_mover.pop(x["lpn"], None)
            repintar_filas()

        chk_todos_monitor.on_change = lambda e: marcar_visibles("monitor", bool(e.control.value))
        chk_todos_cons.on_change = lambda e: marcar_visibles("cons", bool(e.control.value))

        def limpiar_seleccion():
            seleccion_mover.clear()
            repintar_filas()

        def nombre_grupo_ubicacion(rk: str) -> str:
            return rk.replace("RACK ", "Rack ") if rk.startswith("RACK ") else rk.title()

        def abrir_mover_masivo():
            items = list(seleccion_mover.values())
            if not items:
                notificar("Marque al menos un pallet.", "#B45309")
                return
            # Pallets por ubicación hoy (para ver cuánto cabe)
            ocup = {}
            for x in stock_en_racks:
                if x["lpn"] and x["lpn"] != "S/LPN":
                    ocup.setdefault(x["ubicacion"], set()).add(x["lpn"])
            grupos = {}
            for cod in ubicaciones_bodega:
                grupos.setdefault(clasificar_rack_y_nivel(cod)[0], []).append(cod)
            orden_grupos = sorted(grupos, key=lambda g: (0 if g.startswith("RACK ") else 1, g))
            un_total = sum(int(x.get("unidades") or 0) for x in items)
            origenes = sorted({("Andén" if x["rack"] == "RECEPCION" else x["ubicacion"]) for x in items})

            dd_zona = ft.Dropdown(label="Zona destino", width=230, dense=True, bgcolor=UI["input"], border_color=UI["borde"],
                                  text_style=ft.TextStyle(size=12.5, color=UI["texto"]),
                                  options=[ft.DropdownOption(key=g, text=f"{nombre_grupo_ubicacion(g)} ({len(grupos[g])})")
                                           for g in orden_grupos])
            dd_ubi = ft.Dropdown(label="Ubicación destino", width=300, dense=True, bgcolor=UI["input"], border_color=UI["borde"],
                                 text_style=ft.TextStyle(size=12.5, color=UI["texto"]),
                                 editable=True, enable_filter=True, options=[])
            txt_ubi = ft.TextField(label="o escriba la ubicación", hint_text="BE-01-03", width=230, dense=True,
                                   bgcolor=UI["input"], border_color=UI["borde"], text_style=ft.TextStyle(size=12.5, color=UI["texto"]))
            chk_confirma_rack = ft.Checkbox(label="Sí, van todos a esa posición de rack", value=False, visible=False,
                                            label_style=ft.TextStyle(size=12, color=UI["texto"]))
            lbl_aviso = ft.Text("", size=12, color=UI["alerta"])
            lbl_estado = ft.Text("", size=12, color=UI["texto_2"])
            col_resultado = ft.Column(spacing=4, tight=True, scroll=ft.ScrollMode.AUTO, height=0)

            def destino() -> str:
                return (txt_ubi.value or "").strip().upper() or str(dd_ubi.value or "").strip().upper()

            def revisar_destino(e=None):
                d = destino()
                chk_confirma_rack.visible = False
                if not d:
                    lbl_aviso.value = ""
                elif d not in ubicaciones_bodega and not d.startswith("ZONA-"):
                    lbl_aviso.value = f"{d} no está en la maestra de ubicaciones de esta bodega."
                else:
                    ya = len(ocup.get(d, set()))
                    es_rack = bool(re.match(r"^[A-Z]-\d{2}-\d{2}$", d))
                    lbl_aviso.value = (f"{d} tiene hoy {ya} pallet(s)." +
                                       (f" Es una posición de rack: normalmente recibe 1 pallet." if es_rack and len(items) > 1 else ""))
                    chk_confirma_rack.visible = es_rack and len(items) > 1
                    lbl_aviso.color = UI["alerta"] if chk_confirma_rack.visible else UI["texto_2"]
                    self.page.update()
                    return
                lbl_aviso.color = UI["alerta"]
                self.page.update()

            def al_elegir_zona(e=None):
                g = dd_zona.value
                dd_ubi.options = [ft.DropdownOption(key=c, text=f"{c} · {len(ocup.get(c, set()))} pallet(s)")
                                  for c in sorted(grupos.get(g, []))]
                dd_ubi.menu_height = 360 if len(dd_ubi.options) > 8 else None
                dd_ubi.value = None
                revisar_destino()

            dd_zona.on_select = al_elegir_zona
            dd_ubi.on_select = revisar_destino
            txt_ubi.on_change = revisar_destino

            def cerrar(e=None):
                try:
                    self.page.pop_dialog()
                except Exception:
                    pass

            def confirmar(e=None):
                d = destino()
                lbl_aviso.color = UI["alerta"]
                if not d:
                    lbl_aviso.value = "Elija o escriba la ubicación destino."
                    self.page.update()
                    return
                if d not in ubicaciones_bodega and not d.startswith("ZONA-"):
                    lbl_aviso.value = f"{d} no está en la maestra de ubicaciones de esta bodega."
                    self.page.update()
                    return
                if chk_confirma_rack.visible and not chk_confirma_rack.value:
                    lbl_aviso.value = f"Confirme que los {len(items)} pallets van a {d}, o elija una columna o zona."
                    self.page.update()
                    return
                btn_ok.disabled = True
                btn_cancel.disabled = True
                usuario = str(getattr(self.page, "usuario_actual", "") or "PC")
                bodega = obtener_bodega_actual()
                ok, fallos, omitidos, un_ok = [], [], [], 0
                for i, it in enumerate(items, 1):
                    lbl_estado.value = f"Moviendo {i} de {len(items)} · {it['lpn']}…"
                    self.page.update()
                    if it["ubicacion"] == d:
                        omitidos.append(it["lpn"])
                        continue
                    try:
                        r = supabase.rpc("wms_almacenar_lpn", {
                            "p_bodega": bodega, "p_lpn": it["lpn"], "p_ubicacion_destino": d, "p_usuario": usuario,
                        }).execute().data or {}
                        ok.append(it["lpn"])
                        un_ok += int((r or {}).get("unidades") or 0)
                    except Exception as ex:
                        msg = str(getattr(ex, "message", None) or ex).replace("WMS: ", "")
                        fallos.append((it["lpn"], msg[:160]))
                for lpn_ok in ok + omitidos:
                    seleccion_mover.pop(lpn_ok, None)
                lbl_estado.value = (f"{len(ok)} de {len(items)} pallet(s) movidos a {d} · {un_ok:,} UN".replace(",", ".")
                                    + (f" · {len(omitidos)} ya estaban ahí" if omitidos else ""))
                lbl_estado.color = UI["exito"] if ok and not fallos else (UI["alerta"] if ok else UI["peligro"])
                col_resultado.controls = [ft.Text(f"No se movió {l}: {m}", size=11.5, color=UI["peligro"]) for l, m in fallos]
                col_resultado.height = min(180, 22 * len(fallos)) if fallos else 0
                lbl_aviso.value = "Los que no se movieron quedan marcados para intentarlo en otra ubicación." if fallos else ""
                btn_ok.visible = False
                btn_cancel.disabled = False
                btn_cancel.content = ft.Text("Cerrar")
                self.page.update()
                if ok:
                    cargar_inventario_ubicaciones()

            btn_cancel = ui_boton("Cancelar", None, cerrar, "texto")
            btn_ok = ui_boton(f"Mover {len(items)} pallet(s)", ft.Icons.MOVE_UP_ROUNDED, confirmar)
            dlg = ft.AlertDialog(
                bgcolor=UI["card"], modal=True,
                title_text_style=ft.TextStyle(color=UI["texto"], size=18, weight=ft.FontWeight.BOLD),
                content_text_style=ft.TextStyle(color=UI["texto"], size=13),
                title=ft.Text("Mover pallets seleccionados"),
                content=ft.Container(width=560, content=ft.Column([
                    ft.Text(f"{len(items)} pallet(s) · {un_total:,} UN".replace(",", "."), size=14, weight=ft.FontWeight.W_700,
                            color=UI["texto"]),
                    ft.Text("Desde: " + ", ".join(origenes[:6]) + (f" y {len(origenes) - 6} más" if len(origenes) > 6 else ""),
                            size=11.5, color=UI["texto_2"]),
                    ft.Row([dd_zona, dd_ubi], spacing=10, wrap=True),
                    txt_ubi,
                    lbl_aviso, chk_confirma_rack,
                    ft.Text("Mueve dentro de esta bodega y queda en el kardex con su usuario. "
                            "Para mandar a otra bodega se usa el traslado (OT).", size=11, color=UI["texto_3"]),
                    lbl_estado, col_resultado,
                ], spacing=10, tight=True)),
                actions=[btn_cancel, btn_ok],
                actions_alignment=ft.MainAxisAlignment.END,
            )
            self.page.show_dialog(dlg)

        def abrir_baja_masiva():
            """Baja de varios pallets a la vez (solo administradores), con el mismo motivo para todos.
            Cada uno pasa por wms_eliminar_pallet: kardex BAJA_PALLET con motivo y usuario."""
            if not es_administrador():
                notificar("Solo un administrador puede dar de baja pallets.", "#B91C1C")
                return
            items = list(seleccion_mover.values())
            if not items:
                notificar("Marque al menos un pallet.", "#B45309")
                return
            un_total = sum(int(x.get("unidades") or 0) for x in items)
            n_anden = sum(1 for x in items if x["rack"] == "RECEPCION")
            dd_motivo = dropdown_dark("Motivo (para todos)", width=480, value=MOTIVOS_BAJA[0],
                                      options=[ft.DropdownOption(key=m, text=m) for m in MOTIVOS_BAJA])
            txt_detalle = texto_dark("Detalle (N° de OV, guía, cliente…)", width=480)
            chk_confirma = ft.Checkbox(label=f"Confirmo la baja de {len(items)} pallet(s) · {un_total:,} UN".replace(",", "."),
                                       value=False, label_style=ft.TextStyle(size=12.5, color=UI["texto"]))
            lbl_error = ft.Text("", size=12, color=UI["peligro"])
            lbl_estado = ft.Text("", size=12, color=UI["texto_2"])
            col_resultado = ft.Column(spacing=4, tight=True, scroll=ft.ScrollMode.AUTO, height=0)
            muestra = ", ".join(x["lpn"] for x in items[:8]) + (f" y {len(items) - 8} más" if len(items) > 8 else "")

            def cerrar(e=None):
                try:
                    self.page.pop_dialog()
                except Exception:
                    pass

            def confirmar(e=None):
                motivo = str(dd_motivo.value or "").strip()
                detalle = (txt_detalle.value or "").strip()
                if motivo == "Otro" and len(detalle) < 4:
                    lbl_error.value = "Escriba el detalle del motivo."
                    self.page.update()
                    return
                if not chk_confirma.value:
                    lbl_error.value = "Marque la confirmación: la baja saca los pallets del stock."
                    self.page.update()
                    return
                lbl_error.value = ""
                texto_motivo = motivo + (f" · {detalle}" if detalle else "")
                btn_ok.disabled = True
                btn_cancel.disabled = True
                usuario = str(getattr(self.page, "usuario_actual", "") or "")
                bodega = obtener_bodega_actual()
                ok, fallos, un_ok = [], [], 0
                for i, it in enumerate(items, 1):
                    lbl_estado.value = f"Dando de baja {i} de {len(items)} · {it['lpn']}…"
                    self.page.update()
                    try:
                        r = supabase.rpc("wms_eliminar_pallet", {
                            "p_bodega": bodega, "p_lpn": it["lpn"],
                            "p_ubicacion": "ANDEN" if it["rack"] == "RECEPCION" else it["ubicacion"],
                            "p_motivo": texto_motivo, "p_usuario": usuario,
                        }).execute().data or {}
                        ok.append(it["lpn"])
                        un_ok += int((r or {}).get("unidades") or 0)
                    except Exception as ex:
                        msg = str(getattr(ex, "message", None) or ex).replace("WMS: ", "")
                        fallos.append((it["lpn"], msg[:160]))
                for lpn_ok in ok:
                    seleccion_mover.pop(lpn_ok, None)
                lbl_estado.value = f"{len(ok)} de {len(items)} pallet(s) dados de baja · {un_ok:,} UN".replace(",", ".")
                lbl_estado.color = UI["exito"] if ok and not fallos else (UI["alerta"] if ok else UI["peligro"])
                col_resultado.controls = [ft.Text(f"No se dio de baja {l}: {m}", size=11.5, color=UI["peligro"]) for l, m in fallos]
                col_resultado.height = min(180, 22 * len(fallos)) if fallos else 0
                btn_ok.visible = False
                btn_cancel.disabled = False
                btn_cancel.content = ft.Text("Cerrar")
                self.page.update()
                if ok:
                    cargar_inventario_ubicaciones()

            btn_cancel = ui_boton("Cancelar", None, cerrar, "texto")
            btn_ok = ui_boton(f"Dar de baja {len(items)} pallet(s)", ft.Icons.DELETE_FOREVER_OUTLINED, confirmar, "peligro")
            dlg = ft.AlertDialog(
                bgcolor=UI["card"], modal=True,
                title_text_style=ft.TextStyle(color=UI["texto"], size=18, weight=ft.FontWeight.BOLD),
                content_text_style=ft.TextStyle(color=UI["texto"], size=13),
                title=ft.Text("Dar de baja pallets seleccionados"),
                content=ft.Container(width=520, content=ft.Column([
                    ft.Text(f"{len(items)} pallet(s) · {un_total:,} UN".replace(",", ".")
                            + (f" · {n_anden} en el andén" if n_anden else ""), size=14, weight=ft.FontWeight.W_700, color=UI["texto"]),
                    ft.Text(muestra, size=11.5, color=UI["texto_2"]),
                    ft.Text("Los pallets salen del stock y queda registrado en el kardex (BAJA_PALLET) con el motivo y su usuario.",
                            size=11.5, color=UI["texto_2"]),
                    dd_motivo, txt_detalle, chk_confirma, lbl_error, lbl_estado, col_resultado,
                ], spacing=10, tight=True)),
                actions=[btn_cancel, btn_ok],
                actions_alignment=ft.MainAxisAlignment.END,
            )
            self.page.show_dialog(dlg)

        def crear_fila_tabla_stock(it: dict) -> ft.DataRow:
            es_anden = it["rack"] == "RECEPCION"
            zona_txt = "Andén" if es_anden else NOMBRE_ZONA_TEMUCO.get(it["rack"], it["rack"].replace("RACK ", "Rack "))
            if es_anden:
                nivel = chip("Andén", UI["alerta"])
            elif it["rack"] == "MERMA ARENA":
                nivel = chip("Merma arena", UI["peligro"])
            elif it["nivel_num"] == 0:
                nivel = chip("Piso" if es_bodega_temuco() else "Arena piso", COLOR_ARENA)
            elif it["nivel_num"] == 1:
                nivel = chip("Picking N1", UI["exito"])
            else:
                nivel = chip(f"Reserva N{it['nivel_num']}", UI["acento"])
            qa_val = it["qa"]
            qa = chip("Aprobado", UI["exito"]) if qa_val == "APROBADO" else (chip("Cuarentena", UI["alerta"]) if qa_val == "CUARENTENA" else chip("Rechazado", UI["peligro"]))
            lpn_c = it["lpn"]
            se_mueve = bool(lpn_c) and lpn_c != "S/LPN"
            chk = ft.Checkbox(value=lpn_c in seleccion_mover, disabled=not se_mueve,
                              tooltip=None if se_mueve else "Stock sin LPN: no se mueve en forma masiva",
                              on_change=lambda e, item=it: alternar_seleccion(item, bool(e.control.value)))
            return ft.DataRow(cells=[
                ft.DataCell(chk),
                ft.DataCell(ft.Text(it["ubicacion"], weight=ft.FontWeight.W_700, size=12.5, color=UI["texto"])),
                ft.DataCell(ft.Text(zona_txt, size=12, color=UI["texto_2"])),
                ft.DataCell(nivel),
                ft.DataCell(ft.Text(lpn_c, size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(it["sku"], weight=ft.FontWeight.W_600, size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(it["descripcion"][:36], size=12, color=UI["texto_2"], tooltip=it["descripcion"])),
                ft.DataCell(ft.Text(f"{it['unidades']:,}".replace(",", "."), weight=ft.FontWeight.W_700, size=12.5, color=UI["texto"])),
                ft.DataCell(ft.Text(it["lote"], size=12, color=UI["texto"])),
                ft.DataCell(ft.Text(it["vencimiento"], size=12, color=UI["texto"])),
                ft.DataCell(qa),
                ft.DataCell(ft.Row([
                    ft.IconButton(icon=ft.Icons.PRINT_OUTLINED, icon_size=18, icon_color=UI["acento"],
                                  tooltip="Reimprimir etiqueta LPN 15x10",
                                  on_click=lambda ev, cod=lpn_c: reimprimir_desde_fila(cod)),
                    *([ft.IconButton(icon=ft.Icons.DELETE_FOREVER_OUTLINED, icon_size=18, icon_color=UI["peligro"],
                                     tooltip="Dar de baja este pallet (solo administradores)",
                                     on_click=lambda ev, item=it: abrir_baja_pallet(item))]
                      if es_administrador() and lpn_c else []),
                ], spacing=0, tight=True)),
            ])

        def crear_boton_zona_rack(
            clave_zona: str,
            titulo: str,
            icono,
            cant_lpns: int,
            cant_unidades: int,
            cant_skus: int,
            color_acento: str,
            fn_click,
        ):
            es_activo = zona_seleccionada == clave_zona
            return ft.Container(
                width=180,
                padding=ft.Padding.symmetric(horizontal=12, vertical=10),
                bgcolor="#232D30" if es_activo else "#181E20",
                border_radius=8,
                border=ft.Border.all(2 if es_activo else 1, color_acento if es_activo else BORDER_COLOR),
                ink=True,
                on_click=fn_click,
                content=ft.Column(
                    [
                        ft.Row(
                            [
                                ft.Icon(icono, color=color_acento, size=17),
                                ft.Text(titulo, size=11, weight=ft.FontWeight.W_900, color=TEXT_WHITE, expand=True),
                            ],
                            spacing=6,
                        ),
                        ft.Container(
                            padding=ft.Padding.symmetric(horizontal=8, vertical=5),
                            bgcolor=BG_DIGITAL,
                            border_radius=6,
                            border=ft.Border.all(1, color_acento if es_activo else "#2E383B"),
                            alignment=ft.Alignment.CENTER,
                            content=ft.Row(
                                [
                                    ft.Text(
                                        f"{cant_lpns}",
                                        size=21,
                                        weight=ft.FontWeight.W_900,
                                        color=color_acento if es_activo else TEXT_WHITE,
                                        font_family="Consolas",
                                    ),
                                    ft.Text("LPNs", size=11, weight=ft.FontWeight.BOLD, color=TEXT_MUTED),
                                ],
                                alignment=ft.MainAxisAlignment.CENTER,
                                spacing=6,
                            ),
                        ),
                        ft.Row(
                            [
                                ft.Text(f"{cant_unidades:,} UN".replace(",", "."), size=10, weight=ft.FontWeight.BOLD, color="#34D399"),
                                ft.Text(f"{cant_skus} SKUs", size=10, color=TEXT_MUTED),
                            ],
                            alignment=ft.MainAxisAlignment.SPACE_BETWEEN,
                        ),
                    ],
                    spacing=5,
                ),
            )

        def ejecutar_filtro_consultador(e=None):
            texto_b = (txt_cons_buscar.value or "").strip().upper()
            zona_f = dd_cons_zona.value or "TODOS"
            nivel_f = dd_cons_nivel.value or "TODOS"
            qa_f = dd_cons_qa.value or "TODOS"

            universo = list(stock_en_racks) + list(lpns_en_anden)
            filtrados = []
            for it in universo:
                if zona_f == "SOLO_RACKS" and it["rack"] == "RECEPCION":
                    continue
                elif zona_f == "RECEPCION" and it["rack"] != "RECEPCION":
                    continue
                elif zona_f not in ("TODOS", "SOLO_RACKS", "RECEPCION") and it["rack"] != zona_f:
                    continue
                if nivel_f != "TODOS" and it["zona_nivel"] != nivel_f:
                    continue
                if qa_f != "TODOS" and it["qa"] != qa_f:
                    continue
                if texto_b:
                    busq = f"{it['ubicacion']} {it['rack']} {it['lpn']} {it['sku']} {it['descripcion']} {it['lote']} {it['vencimiento']}".upper()
                    if texto_b not in busq:
                        continue
                filtrados.append(it)

            lbl_cons_res_lpns.value = f"{len({x['lpn'] for x in filtrados})} LPNs"
            lbl_cons_res_unid.value = f"{sum(x['unidades'] for x in filtrados):,} UN".replace(",", ".")
            lbl_cons_res_skus.value = f"{len({x['sku'] for x in filtrados})} SKUs"
            lbl_cons_res_ubic.value = f"{len({x['ubicacion'] for x in filtrados})} Ubic."

            visibles_tabla["cons"] = filtrados[:250]
            tabla_consultador_avanzado.rows = [crear_fila_tabla_stock(it) for it in filtrados[:250]]
            pintar_seleccion()
            page.update()

        def limpiar_filtros_consultador(e=None):
            txt_cons_buscar.value = ""
            dd_cons_zona.value = "TODOS"
            dd_cons_nivel.value = "TODOS"
            dd_cons_qa.value = "TODOS"
            ejecutar_filtro_consultador()

        def exportar_excel_consultador(e=None):
            universo = list(stock_en_racks) + list(lpns_en_anden)
            if not universo:
                notificar("No hay datos para exportar.", "#D97706")
                return
            try:
                bodega_act = obtener_bodega_actual()
                os.makedirs("reportes_recepcion", exist_ok=True)
                df_exp = pd.DataFrame(
                    [
                        {
                            "Bodega": bodega_act,
                            "Zona / Rack": x["rack"],
                            "Ubicacion": x["ubicacion"],
                            "Nivel": x["zona_nivel"],
                            "LPN": x["lpn"],
                            "SKU": x["sku"],
                            "Descripcion": x["descripcion"],
                            "Unidades": x["unidades"],
                            "Cajas": x["cajas"],
                            "Lote": x["lote"],
                            "Vencimiento": x["vencimiento"],
                            "QA": x["qa"],
                        }
                        for x in universo
                    ]
                )
                ruta_xlsx = os.path.join(
                    "reportes_recepcion",
                    f"Stock_Ubicaciones_{bodega_act.replace(' ', '_')}_{datetime.now().strftime('%Y%m%d_%H%M%S')}.xlsx",
                )
                df_exp.to_excel(ruta_xlsx, index=False)
                notificar(f"Excel exportado ({bodega_act}): {ruta_xlsx}", "#047857")
                descargar_o_abrir_archivo(self.page, ruta_xlsx)
            except Exception as ex:
                notificar(f"Error exportando Excel: {ex}", "#B91C1C")

        txt_cons_buscar.on_change = ejecutar_filtro_consultador
        # En Flet 0.70+ Dropdown solo dispara on_select (on_change ya no existe)
        dd_cons_zona.on_select = ejecutar_filtro_consultador
        dd_cons_nivel.on_select = ejecutar_filtro_consultador
        dd_cons_qa.on_select = ejecutar_filtro_consultador

        def renderizar_todo_el_modulo():
            bodega_act = obtener_bodega_actual()
            racks_base = [] if es_bodega_temuco() else ["RACK A", "RACK B", "RACK C", "RACK D"]
            for rk in sorted({x["rack"] for x in stock_en_racks if x["rack"].startswith("RACK ")}):
                if rk not in racks_base:
                    racks_base.append(rk)

            dd_cons_zona.options = [
                opt_w("TODOS", "TODO EL CD (RACKS + ANDÉN)"),
                opt_w("SOLO_RACKS", "SOLO EN RACKS"),
                opt_w("RECEPCION", "SOLO EN RECEPCIÓN"),
            ] + [opt_w(rk, rk) for rk in racks_base] + [opt_w(z, z) for z in ZONAS_ARENA.values()]

            def sel_zona(nueva_z: str):
                nonlocal zona_seleccionada
                zona_seleccionada = nueva_z
                renderizar_todo_el_modulo()

            # Ocupación por rack: posiciones de la maestra vs posiciones con stock
            pos_por_rack = {}
            for cod in ubicaciones_bodega:
                pos_por_rack.setdefault(clasificar_rack_y_nivel(cod)[0], set()).add(cod)
            ocup_por_rack = {}
            for x in stock_en_racks:
                ocup_por_rack.setdefault(x["rack"], set()).add(x["ubicacion"])
            for rk in pos_por_rack:
                if rk.startswith("RACK ") and rk not in racks_base:
                    racks_base.append(rk)
            racks_base.sort()

            def tarjeta_zona(clave, titulo, icono, color, items, ocupadas=None, total=None, col=None, unidad="pos."):
                """Tarjeta compacta: nombre, LPN, unidades y ocupación en poco alto."""
                activo = zona_seleccionada == clave
                pct = (ocupadas / total) if total else None
                return ft.Container(
                    col=col or {"xs": 6, "md": 4, "lg": 6},
                    padding=ft.Padding.symmetric(horizontal=10, vertical=8), border_radius=8, ink=True,
                    on_click=lambda e, c=clave: sel_zona(c),
                    bgcolor=ft.Colors.with_opacity(0.12, color) if activo else UI["card_alt"],
                    border=ft.Border.all(1.5 if activo else 1, color if activo else UI["borde"]),
                    tooltip=f"{sum(x['unidades'] for x in items):,} UN · {len({x['sku'] for x in items})} SKU".replace(",", "."),
                    content=ft.Column([
                        ft.Row([
                            ft.Icon(icono, size=14, color=color),
                            ft.Text(titulo, size=12, weight=ft.FontWeight.W_600, color=UI["texto"], expand=True,
                                    max_lines=1, overflow=ft.TextOverflow.ELLIPSIS),
                            ft.Text(str(len(items)), size=15, weight=ft.FontWeight.W_700, color=UI["texto"]),
                            ft.Text("LPN", size=10, color=UI["texto_3"]),
                        ], spacing=5, vertical_alignment=ft.CrossAxisAlignment.CENTER),
                        *([ft.ProgressBar(value=min(1.0, pct), height=4,
                                          color=(UI["peligro"] if pct >= 0.95 else UI["alerta"] if pct >= 0.85 else UI["acento"]),
                                          bgcolor="#2A3538", border_radius=2),
                           ft.Text(f"{ocupadas}/{total} {unidad} · {int(round(pct * 100))}%", size=10, color=UI["texto_3"])]
                          if pct is not None else
                          [ft.Text(f"{sum(x['unidades'] for x in items):,} UN".replace(",", "."), size=10, color=UI["texto_3"])]),
                    ], spacing=3, tight=True),
                )

            total_pos = sum(len(v) for k, v in pos_por_rack.items() if k.startswith("RACK "))
            total_ocup = sum(len(ocup_por_rack.get(k, set()) & v) for k, v in pos_por_rack.items() if k.startswith("RACK "))
            stock_solo_racks = [x for x in stock_en_racks if x["rack"].startswith("RACK ")]
            # Zonas (andén, todo, arena, merma) separadas de los racks
            zonas = [
                tarjeta_zona("RECEPCION", "Andén", ft.Icons.MOVE_TO_INBOX_ROUNDED, UI["alerta"], lpns_en_anden),
                tarjeta_zona("TODOS_RACKS", "En racks", ft.Icons.WAREHOUSE_OUTLINED, UI["acento"], stock_solo_racks,
                             total_ocup, total_pos),
            ]
            tarjetas = []
            for nom_rk in racks_base:
                items_r = [x for x in stock_en_racks if x["rack"] == nom_rk]
                pos_r = pos_por_rack.get(nom_rk, set())
                tarjetas.append(tarjeta_zona(nom_rk, NOMBRE_ZONA_TEMUCO.get(nom_rk, nom_rk.replace("RACK ", "Rack ")),
                                             ft.Icons.VIEW_COLUMN_OUTLINED, UI["acento"],
                                             items_r, len(ocup_por_rack.get(nom_rk, set()) & pos_r) if pos_r else None, len(pos_r) or None))
            # Zonas de arena: ocupación = posiciones con al menos un pallet
            for nom_ar in ZONAS_ARENA.values():
                pos_ar = pos_por_rack.get(nom_ar, set())
                items_ar = [x for x in stock_en_racks if x["rack"] == nom_ar]
                if not pos_ar and not items_ar:
                    continue
                # Marketing y Bodega E por sector (script 156): pallets contra la capacidad del sector
                cap_ar = sum(capacidad_ubic.get(c, 0) for c in pos_ar)
                por_pallets = nom_ar != "MERMA ARENA" and len(pos_ar) <= 4 and cap_ar > len(pos_ar)
                zonas.append(tarjeta_zona(
                    nom_ar, "Mermas" if (es_bodega_temuco() and nom_ar == "MERMA ARENA") else nom_ar.title(),
                    ft.Icons.GRASS_ROUNDED if nom_ar != "MERMA ARENA" else ft.Icons.DELETE_OUTLINE_ROUNDED,
                    COLOR_ARENA if nom_ar != "MERMA ARENA" else UI["peligro"], items_ar,
                    (len({x["lpn"] for x in items_ar if x["lpn"] != "S/LPN"}) if por_pallets
                     else (len(ocup_por_rack.get(nom_ar, set()) & pos_ar) if pos_ar else None)),
                    (cap_ar if por_pallets else (len(pos_ar) or None)),
                    unidad="pallets" if por_pallets else "pos."))
            # Zona única de farmacia (script 37)
            items_fa = [x for x in stock_en_racks if x["rack"] == "FARMACIA"]
            if pos_por_rack.get("FARMACIA") or items_fa:
                zonas.append(tarjeta_zona("FARMACIA", "Farmacia", ft.Icons.MEDICAL_SERVICES_OUTLINED, UI["acento"], items_fa))
            # Estante provisorio de Giwi (script 41)
            items_gw = [x for x in stock_en_racks if x["rack"] == "ESTANTE GIWI"]
            if pos_por_rack.get("ESTANTE GIWI") or items_gw:
                zonas.append(tarjeta_zona("ESTANTE GIWI", "Estante Giwi", ft.Icons.SHELVES, UI["acento"], items_gw))
            # Devoluciones (script 154): solo aparecen si tienen stock
            for clave_z, titulo_z, ico_z in (("DEVOLUCIONES", "Devoluciones", ft.Icons.ASSIGNMENT_RETURN_OUTLINED),
                                             ("REACONDICIONAMIENTO", "Reacondicionar", ft.Icons.BUILD_CIRCLE_OUTLINED)):
                items_z = [x for x in stock_en_racks if x["rack"] == clave_z]
                if items_z:
                    zonas.append(tarjeta_zona(clave_z, titulo_z, ico_z, UI["alerta"], items_z))
            fila_racks.controls = tarjetas
            fila_zonas.controls = zonas
            lbl_dig_ocupacion.value = f"{int(round(total_ocup * 100 / total_pos))}%" if total_pos else "—"
            lbl_det_ocupacion.value = f"{total_ocup} de {total_pos} posiciones con stock" if total_pos else "Sin maestra de ubicaciones"

            # Ocupación por rack para la pantalla del gemelo
            col_ocupacion_gemelo.controls = [
                ft.Row([
                    ft.Text(rk.replace("RACK ", "Rack "), size=12.5, weight=ft.FontWeight.W_600, color=UI["texto"], width=70),
                    ft.Container(content=ft.ProgressBar(value=(len(ocup_por_rack.get(rk, set()) & pos_por_rack.get(rk, set())) / len(pos_por_rack[rk])) if pos_por_rack.get(rk) else 0,
                                                        height=8, color=UI["acento"], bgcolor="#2A3538", border_radius=4), expand=True),
                    ft.Text(f"{len(ocup_por_rack.get(rk, set()) & pos_por_rack.get(rk, set()))}/{len(pos_por_rack.get(rk, set()))}",
                            size=12, color=UI["texto_2"], width=70, text_align=ft.TextAlign.RIGHT),
                ], spacing=12, vertical_alignment=ft.CrossAxisAlignment.CENTER)
                for rk in racks_base
            ]

            if zona_seleccionada == "RECEPCION":
                items_vista = lpns_en_anden
                lbl_titulo_tabla_monitor.value = f"Andén · {len(items_vista)} LPN pendientes de ubicar"
            elif zona_seleccionada == "TODOS_RACKS":
                items_vista = stock_solo_racks
                lbl_titulo_tabla_monitor.value = f"Todos los racks · {len(items_vista)} LPN"
            else:
                items_vista = [x for x in stock_en_racks if x["rack"] == zona_seleccionada]
                lbl_titulo_tabla_monitor.value = f"{zona_seleccionada.replace('RACK ', 'Rack ')} · {len(items_vista)} LPN"

            lbl_dig_anden.value = str(len(lpns_en_anden))
            lbl_dig_racks.value = str(len(stock_en_racks))
            lbl_dig_picking_n1.value = str(sum(1 for x in stock_en_racks if x["nivel_num"] == 1))
            lbl_dig_reserva_alt.value = str(sum(1 for x in stock_en_racks if x["nivel_num"] >= 2))

            lbl_dig_unid_zona.value = str(sum(x["unidades"] for x in items_vista))
            lbl_dig_skus_zona.value = str(len({x["sku"] for x in items_vista}))
            lbl_dig_pos_ocup.value = str(len({x["ubicacion"] for x in items_vista}))

            q_zona = (txt_buscar_zona.value or "").strip().upper()
            if q_zona:
                items_vista = [x for x in items_vista if q_zona in f"{x['ubicacion']} {x['lpn']} {x['sku']} {x['descripcion']} {x['lote']}".upper()]
            lbl_subtitulo_tabla_monitor.value = (f"{len(items_vista)} resultado(s) para «{q_zona}»" if q_zona else
                                                 "Elija un rack o una zona a la izquierda para ver solo sus pallets.")
            # Lo seleccionado que ya no existe (otro operador lo movió) sale de la selección
            vigentes = {x["lpn"] for x in stock_en_racks} | {x["lpn"] for x in lpns_en_anden}
            for lpn_s in [k for k in seleccion_mover if k not in vigentes]:
                seleccion_mover.pop(lpn_s, None)
            visibles_tabla["monitor"] = items_vista[:300]
            tabla_monitor_zona.rows = [crear_fila_tabla_stock(it) for it in items_vista[:300]]
            pintar_seleccion()

            # Alertas de Reabastecimiento (Reserva N2+ -> Picking N1) con ordenamiento FEFO real y umbral inteligente
            por_sku = {}
            for x in stock_en_racks:
                sk = x["sku"]
                if sk not in por_sku:
                    por_sku[sk] = {"n1": 0, "cajas_n1": 0, "res": 0, "cands": []}
                if x["nivel_num"] == 0:
                    continue  # arena: se despacha directo desde el piso, no se reabastece
                if x["nivel_num"] == 1:
                    por_sku[sk]["n1"] += x["unidades"]
                    por_sku[sk]["cajas_n1"] += int(x.get("cajas") or 1)
                else:
                    por_sku[sk]["res"] += x["unidades"]
                    por_sku[sk]["cands"].append(x)

            tabla_reabastecimiento.rows.clear()
            alertas_cnt = 0
            for sk, d_n in sorted(por_sku.items(), key=lambda i: (i[1]["n1"], i[0])):
                mult_sku = mapa_multiplos_sku.get(sk, 1)
                umbral_unid = max(2 * mult_sku, min(200, mult_sku * 4)) if mult_sku > 1 else 50
                requiere_reapro = d_n["res"] > 0 and (d_n["n1"] == 0 or d_n["cajas_n1"] <= 2 or d_n["n1"] < umbral_unid)

                if requiere_reapro:
                    alertas_cnt += 1
                    # Ordenar candidatos de Reserva por FEFO (vencimiento más próximo primero)
                    cands_fefo = sorted(
                        d_n["cands"],
                        key=lambda item_c: (parsear_fecha_fefo(item_c.get("vencimiento")), item_c.get("ubicacion", "")),
                    )
                    cand = cands_fefo[0]
                    crit = d_n["n1"] == 0
                    venc_cand_txt = f" ({cand['vencimiento']})" if cand.get("vencimiento") and cand["vencimiento"] != "S/F" else ""
                    tabla_reabastecimiento.rows.append(
                        ft.DataRow(
                            cells=[
                                ft.DataCell(chip("Sin stock en N1" if crit else "Reabastecer", UI["peligro"] if crit else UI["alerta"])),
                                ft.DataCell(ft.Text(sk, weight=ft.FontWeight.BOLD, size=11, color=ACCENT_CYAN)),
                                ft.DataCell(ft.Text(mapa_descripciones_sku.get(sk, "-")[:30], size=11, color=TEXT_WHITE)),
                                ft.DataCell(ft.Text(f"{d_n['n1']} UN ({d_n['cajas_n1']} Cj)", weight=ft.FontWeight.BOLD, size=11, color="#F87171" if crit else ACCENT_AMBER)),
                                ft.DataCell(ft.Text(f"{d_n['res']} UN", weight=ft.FontWeight.BOLD, size=11, color="#34D399")),
                                ft.DataCell(ft.Text(f"{cand['lpn']}{venc_cand_txt}", weight=ft.FontWeight.BOLD, size=11, color=ACCENT_CYAN)),
                                ft.DataCell(ft.Text(cand["ubicacion"], weight=ft.FontWeight.BOLD, size=11, color=TEXT_WHITE)),
                                ft.DataCell(ft.Text(f"Bajar a {mapa_picking_fijo[sk]}" if mapa_picking_fijo.get(sk) else "Sin picking asignado",
                                                    size=11.5, weight=ft.FontWeight.BOLD if mapa_picking_fijo.get(sk) else None,
                                                    color="#34D399" if mapa_picking_fijo.get(sk) else UI["texto_3"])),
                            ]
                        )
                    )
            lbl_dig_alertas_reapro.value = str(alertas_cnt)

            ejecutar_filtro_consultador()

        def cargar_inventario_ubicaciones(e=None):
            sincronizar_datos_supabase()
            renderizar_todo_el_modulo()
            actualizar_detalle_kpis()
            page.update()

        # --- 9. PANTALLAS DEL MÓDULO ---
        lbl_dig_ocupacion = ft.Text("—")
        lbl_det_ocupacion = ft.Text("", size=11, color=UI["texto_3"])
        lbl_det_racks = ft.Text("", size=11, color=UI["texto_3"])

        def actualizar_detalle_kpis():
            n1 = sum(1 for x in stock_en_racks if x["nivel_num"] == 1)
            res = sum(1 for x in stock_en_racks if x["nivel_num"] >= 2)
            ar = sum(1 for x in stock_en_racks if x["nivel_num"] == 0)
            lbl_det_racks.value = f"{n1} en picking N1 · {res} en reserva" + (
                (f" · {ar} en piso" if es_bodega_temuco() else f" · {ar} en arena") if ar else "")

        txt_buscar_zona.on_change = lambda e: renderizar_todo_el_modulo()

        def abrir_gemelo_3d(e=None):
            """Genera la página 3D con los datos actuales y la abre en una pestaña nueva."""
            from servicios.gemelo_3d import generar_html_gemelo
            bodega_act = obtener_bodega_actual()
            if (not stock_en_racks and not ubicaciones_bodega) or ultima_bodega_sincronizada != bodega_act:
                sincronizar_datos_supabase()
            if bodega_act == "Bodega Concepcion":
                # Concepción guarda en piso (A-01 … M-04 y columnas 05 … 15): plano de planta según su layout
                from servicios.gemelo_ccp import generar_html_layout_ccp
                html = generar_html_layout_ccp(bodega_act, ubicaciones_bodega, stock_en_racks, lpns_en_anden)
            else:
                # Stock sin LPN (p. ej. Perú Céntrica): cuántas unidades trae un pallet de cada SKU, para dibujar
                # los pallets que corresponden y no uno solo (script 172; sin él se dibuja uno por SKU como antes)
                pallet_un = {}
                try:
                    skus_sin_lpn = sorted({str(x.get("sku") or "").strip().upper() for x in stock_en_racks
                                           if not str(x.get("lpn") or "").strip()} - {""})
                    if skus_sin_lpn:
                        pallet_un = dict(supabase.rpc("wms_unidades_por_pallet", {"p_skus": skus_sin_lpn}).execute().data or {})
                except Exception as ex_pu:
                    print(f"[WARN] Unidades por pallet para el gemelo (ejecute 172): {ex_pu}")
                html = generar_html_gemelo(bodega_act, ubicaciones_bodega, stock_en_racks, lpns_en_anden, pallet_un=pallet_un)
            nombre = f"gemelo_3d_{bodega_act.replace(' ', '_').lower()}.html"
            raiz = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
            for carpeta in {os.path.join(os.getcwd(), "assets", "descargas"), os.path.join(raiz, "assets", "descargas")}:
                try:
                    os.makedirs(carpeta, exist_ok=True)
                    with open(os.path.join(carpeta, nombre), "w", encoding="utf-8") as fh:
                        fh.write(html)
                except Exception as ex:
                    print(f"[WARN] Gemelo 3D: {ex}")
            url = f"/descargas/{nombre}?v={int(time.time())}"
            btn_ver_gemelo.url = url
            btn_ver_gemelo.visible = True

            async def _abrir():
                try:
                    r = self.page.launch_url(url, web_popup_window_name="_blank")
                    if inspect.iscoroutine(r):
                        await r
                except Exception:
                    pass
            try:
                self.page.run_task(_abrir)
            except Exception:
                pass
            notificar("Gemelo 3D generado. Si no se abrió, use el botón «Ver en pestaña nueva».", "#047857")
            page.update()

        # ---------- 1. Mapa de racks ----------
        tarjeta_tabla_zona = ft.Container(
            padding=16, bgcolor=UI["card"], border_radius=10, border=ft.Border.all(1, UI["borde"]),
            content=ft.Column([
                ft.Row([
                    lbl_titulo_tabla_monitor,
                    ft.Row([txt_buscar_zona,
                            ui_menu("Exportar", ft.Icons.DOWNLOAD_ROUNDED, [
                                ("Todo el stock por ubicación (Excel)", ft.Icons.TABLE_VIEW_ROUNDED, exportar_excel_consultador),
                            ])], spacing=8, wrap=True),
                ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN, wrap=True, run_spacing=8),
                lbl_subtitulo_tabla_monitor,
                barra_sel_monitor,
                cont_tabla_monitor,
            ], spacing=10, tight=True),
        )
        vista_1_monitor_racks = ft.Column([
            ft.ResponsiveRow([
                ui_kpi(lbl_dig_anden, "Pendientes de ubicar", ft.Icons.MOVE_TO_INBOX_ROUNDED, UI["alerta"],
                       ft.Text("LPN recibidos sin almacenar", size=11, color=UI["texto_3"])),
                ui_kpi(lbl_dig_racks, "LPN en racks", ft.Icons.WAREHOUSE_OUTLINED, UI["acento"], lbl_det_racks),
                ui_kpi(lbl_dig_ocupacion, "Ocupación de racks", ft.Icons.GRID_VIEW_ROUNDED, UI["acento"], lbl_det_ocupacion),
                ui_kpi(lbl_dig_alertas_reapro, "Por reabastecer", ft.Icons.ARROW_DOWNWARD_ROUNDED, UI["peligro"],
                       ft.Text("SKU con poco stock en nivel 1", size=11, color=UI["texto_3"])),
            ], spacing=12, run_spacing=12),
            # Selector a la izquierda (zonas arriba, racks abajo) y la tabla a la derecha, a la vista sin bajar
            ft.ResponsiveRow([
                ft.Container(col={"xs": 12, "lg": 4, "xl": 3}, content=ft.Column([
                    ui_tarjeta(fila_zonas, titulo="Zonas", subtitulo="Andén, arena y merma.", icono=ft.Icons.LAYERS_OUTLINED),
                    ui_tarjeta(fila_racks, titulo="Racks", subtitulo="Ocupación por rack.",
                               icono=ft.Icons.VIEW_COLUMN_OUTLINED),
                ], spacing=12)),
                ft.Container(tarjeta_tabla_zona, col={"xs": 12, "lg": 8, "xl": 9}),
            ], spacing=12, run_spacing=12, vertical_alignment=ft.CrossAxisAlignment.START),
        ], spacing=12)
        lbl_titulo_tabla_monitor.size = 14
        lbl_titulo_tabla_monitor.weight = ft.FontWeight.W_600
        lbl_titulo_tabla_monitor.color = UI["texto"]
        lbl_subtitulo_tabla_monitor.color = UI["texto_2"]

        # ---------- 2. Reabastecimiento ----------
        vista_2_reabastecimiento = ft.Column([
            ui_tarjeta(cont_tabla_reapro, titulo="SKU a bajar de reserva a nivel 1",
                       subtitulo="Ordenado por menor stock en nivel 1. El LPN sugerido es el que vence primero (FEFO).",
                       icono=ft.Icons.ARROW_DOWNWARD_ROUNDED),
        ], spacing=12)

        # ---------- 3. Buscar pallet / ubicación ----------
        txt_cons_buscar.prefix_icon = ft.Icons.SEARCH_ROUNDED
        resumen_busqueda = ft.Row([
            ft.Row([ft.Icon(ft.Icons.QR_CODE_2_ROUNDED, size=16, color=UI["texto_2"]), lbl_cons_res_lpns], spacing=6, tight=True),
            ft.Row([ft.Icon(ft.Icons.INVENTORY_2_OUTLINED, size=16, color=UI["texto_2"]), lbl_cons_res_unid], spacing=6, tight=True),
            ft.Row([ft.Icon(ft.Icons.CATEGORY_OUTLINED, size=16, color=UI["texto_2"]), lbl_cons_res_skus], spacing=6, tight=True),
            ft.Row([ft.Icon(ft.Icons.PLACE_OUTLINED, size=16, color=UI["texto_2"]), lbl_cons_res_ubic], spacing=6, tight=True),
        ], spacing=22, wrap=True)
        for lbl in (lbl_cons_res_lpns, lbl_cons_res_unid, lbl_cons_res_skus, lbl_cons_res_ubic):
            lbl.size = 13
            lbl.weight = ft.FontWeight.W_600
            lbl.color = UI["texto"]
            lbl.font_family = None
        vista_3_consultador_aparte = ft.Column([
            ui_tarjeta(
                ft.Column([
                    ft.ResponsiveRow([
                        ft.Container(content=txt_cons_buscar, col={"xs": 12, "lg": 6}),
                        ft.Container(content=dd_cons_zona, col={"xs": 12, "sm": 4, "lg": 2}),
                        ft.Container(content=dd_cons_nivel, col={"xs": 12, "sm": 4, "lg": 2}),
                        ft.Container(content=dd_cons_qa, col={"xs": 12, "sm": 4, "lg": 2}),
                    ], spacing=10, run_spacing=10),
                    resumen_busqueda,
                    barra_sel_cons,
                    cont_tabla_consultador,
                ], spacing=12, tight=True),
                titulo="Buscar en racks y andén", icono=ft.Icons.MANAGE_SEARCH_ROUNDED,
                acciones=[
                    ui_boton("Limpiar", ft.Icons.FILTER_ALT_OFF_OUTLINED, limpiar_filtros_consultador, "texto"),
                    ui_boton("Exportar Excel", ft.Icons.DOWNLOAD_ROUNDED, exportar_excel_consultador, "secundario"),
                ],
            ),
        ], spacing=12)

        # ---------- 4. Gemelo digital 3D ----------
        btn_ver_gemelo = ft.Button(
            content=ft.Text("Ver en pestaña nueva", size=12, weight=ft.FontWeight.W_600),
            icon=ft.Icons.OPEN_IN_NEW_ROUNDED, height=36, visible=False, url="",
            bgcolor=UI["card_alt"], color=UI["texto"],
            style=ft.ButtonStyle(shape=ft.RoundedRectangleBorder(radius=6), side=ft.BorderSide(1, UI["borde"])),
        )
        vista_4_gemelo_digital = ft.Column([
            ft.Container(
                padding=24, border_radius=12,
                gradient=ft.LinearGradient(begin=ft.Alignment.TOP_LEFT, end=ft.Alignment.BOTTOM_RIGHT,
                                           colors=["#0E3A4A", "#1B2122"]),
                border=ft.Border.all(1, UI["borde"]),
                content=ft.Row([
                    ft.Container(width=64, height=64, border_radius=14, bgcolor=ft.Colors.with_opacity(0.18, UI["acento"]),
                                 alignment=ft.Alignment.CENTER, content=ft.Icon(ft.Icons.VIEW_IN_AR_ROUNDED, size=36, color=UI["acento"])),
                    ft.Column([
                        ft.Text("Gemelo digital 3D de la bodega", size=20, weight=ft.FontWeight.W_700, color=UI["texto"]),
                        ft.Text("Racks, niveles y pallets en tres dimensiones con los datos actuales del WMS. "
                                "Gire con el mouse, haga zoom, busque un SKU o LPN y coloree por zona, vencimiento o calidad.",
                                size=12.5, color=UI["texto_2"]),
                        ft.Row([ui_boton("Abrir gemelo 3D", ft.Icons.VIEW_IN_AR_ROUNDED, abrir_gemelo_3d), btn_ver_gemelo],
                               spacing=10, wrap=True),
                    ], spacing=8, expand=True, tight=True),
                ], spacing=20, vertical_alignment=ft.CrossAxisAlignment.CENTER),
            ),
            ui_tarjeta(col_ocupacion_gemelo, titulo="Ocupación por rack", subtitulo="Posiciones con stock / posiciones de la maestra de ubicaciones.",
                       icono=ft.Icons.GRID_VIEW_ROUNDED),
        ], spacing=12)

        # ---------- 5. Ocupación del CD (medición semanal) ----------
        ocupacion_cd = OcupacionCD(page)
        vista_5_ocupacion = ocupacion_cd.vista

        # ---------- Armado ----------
        vistas_put = [vista_1_monitor_racks, vista_2_reabastecimiento, vista_3_consultador_aparte, vista_4_gemelo_digital,
                      vista_5_ocupacion]
        titulos_put = [
            ("Mapa de racks", "Dónde están los pallets: andén, racks y niveles."),
            ("Reabastecimiento", "Qué bajar de reserva a nivel 1 para que picking no se quede sin stock."),
            ("Buscar pallet o ubicación", "Encuentre un LPN, SKU, lote o posición en toda la bodega."),
            ("Gemelo digital 3D", "La bodega en tres dimensiones con su stock actual."),
            ("Ocupación CD", "% de uso de racks y piso por semana y por marca."),
        ]
        contenedor_subvista_putaway = ft.Container(content=vista_1_monitor_racks)
        lbl_titulo_put = ft.Text(titulos_put[0][0], size=18, weight=ft.FontWeight.W_700, color=UI["texto"])
        lbl_sub_put = ft.Text(titulos_put[0][1], size=12, color=UI["texto_2"])

        def cambiar_subvista_interna(idx: int):
            idx = idx if 0 <= idx < len(vistas_put) else 0
            contenedor_subvista_putaway.content = vistas_put[idx]
            lbl_titulo_put.value, lbl_sub_put.value = titulos_put[idx]
            actualizar_detalle_kpis()
            page.update()
            if idx == 4:
                ocupacion_cd.cargar()

        lbl_sub_put.size = 12.5
        encabezado = ft.Row([
            lbl_sub_put,
            ui_boton("Actualizar", ft.Icons.SYNC_ROUNDED, cargar_inventario_ubicaciones, "secundario"),
        ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN, vertical_alignment=ft.CrossAxisAlignment.CENTER, wrap=True)

        col_putaway = ft.Column([encabezado, contenedor_subvista_putaway], spacing=16, scroll=ft.ScrollMode.AUTO, expand=True)

        self.vista = ft.Container(padding=ft.Padding.only(left=16, top=14, right=16, bottom=16), bgcolor=UI["bg"], content=col_putaway, expand=True)
        self.contenedor = contenedor_subvista_putaway
        self.cargar_inventario_ubicaciones_func = cargar_inventario_ubicaciones
        self.cambiar_subvista_interna_func = cambiar_subvista_interna
        self.obtener_ultima_bodega_func = lambda: ultima_bodega_sincronizada
        self.obtener_bodega_actual_func = obtener_bodega_actual

    def cargar_inventario_ubicaciones(self, e=None):
        self.cargar_inventario_ubicaciones_func(e)

    def sel_sub_put(self, idx: int):
        if self.obtener_ultima_bodega_func() != self.obtener_bodega_actual_func():
            self.cargar_inventario_ubicaciones_func()
        self.cambiar_subvista_interna_func(idx)
