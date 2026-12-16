"""Inicio del PC: tarjeta "Descarga de camiones" (script 119).

Muestra los contenedores en descarga y los descargados que esperan recepción ("Contenedor X descargado y
listo para recepcionar hace 1 h 20 min"). Si la espera pasa el límite (1 hora) sin motivo, queda en rojo
y se puede escribir el motivo aquí. Se actualiza sola cada minuto. Solo aparece cuando hay descargas activas.
"""
import threading
import time
from datetime import datetime, timezone

import flet as ft
from dependencias import supabase, notificar_global

ROJO, NARANJO, AZUL, VERDE = "#EF4444", "#F59E0B", "#38BDF8", "#10B981"


def _fecha(v):
    if not v:
        return None
    try:
        return datetime.fromisoformat(str(v).replace("Z", "+00:00"))
    except Exception:
        return None


def _dur(minutos) -> str:
    m = max(int(minutos or 0), 0)
    if m < 60:
        return f"{m} min"
    h, r = divmod(m, 60)
    return f"{h} h {r} min" if r else f"{h} h"


def _hora(f) -> str:
    return f.astimezone().strftime("%H:%M") if f else "—"


class TarjetaDescargasPortal:
    def __init__(self, page: ft.Page):
        self.page = page
        self.items = []
        self._bucle = False
        self.lbl_resumen = ft.Text("", size=12, color="#94A3B8")
        self.col = ft.Column(spacing=0, tight=True)
        self.vista = ft.Container(
            visible=False, padding=ft.Padding.only(left=16, right=16, top=14, bottom=10), border_radius=12,
            bgcolor="#232B2D", border=ft.Border.all(1, "#334044"),
            content=ft.Column([
                ft.Row([
                    ft.Row([ft.Icon(ft.Icons.LOCAL_SHIPPING_OUTLINED, size=18, color=AZUL),
                            ft.Text("Descarga de camiones", size=14, weight=ft.FontWeight.W_600, color="#F1F5F9"),
                            self.lbl_resumen], spacing=8, vertical_alignment=ft.CrossAxisAlignment.CENTER),
                    ft.IconButton(icon=ft.Icons.REFRESH_ROUNDED, icon_size=18, icon_color="#94A3B8", tooltip="Actualizar",
                                  on_click=lambda e: self.cargar(actualizar=True)),
                ], alignment=ft.MainAxisAlignment.SPACE_BETWEEN, vertical_alignment=ft.CrossAxisAlignment.CENTER),
                self.col,
            ], spacing=6, tight=True),
        )

    def _bodega(self):
        return str(getattr(self.page, "bodega_actual", "Bodega Santiago") or "Bodega Santiago")

    def _usuario(self):
        return str(getattr(self.page, "usuario_login", "") or getattr(self.page, "usuario_actual", "") or "PC")

    def cargar(self, actualizar=False):
        try:
            self.items = list(supabase.rpc("wms_descargas_activas", {"p_bodega": self._bodega()}).execute().data or [])
        except Exception as ex:
            print(f"[WARN] Descargas del portal: {ex}")      # sin el script 119 la tarjeta no aparece
            self.items = []
        self._pintar()
        if actualizar:
            self._update()
        if not self._bucle:
            self._bucle = True
            threading.Thread(target=self._refresco, daemon=True).start()

    def _refresco(self):
        while self._bucle:
            time.sleep(60)
            try:
                if self.vista.page is None:
                    continue
                self.cargar(actualizar=True)
            except Exception:
                pass

    def _update(self):
        try:
            self.page.update()
        except Exception:
            pass

    def _fila(self, d, ultima):
        ahora = datetime.now(timezone.utc)
        estado = d.get("estado_calc")
        nombre = " · ".join(x for x in [d.get("contenedor"), d.get("patente")] if x) or "Camión"
        ini, fin = _fecha(d.get("inicio_en")), _fecha(d.get("fin_en"))
        paletizado = d.get("tipo_carga") != "A_GRANEL"
        lim_desc = int(d.get("limite_descarga") or 60)
        lim_esp = int(d.get("limite_espera") or 60)
        boton = None
        if estado == "EN_DESCARGA":
            mins = (ahora - ini).total_seconds() / 60 if ini else 0
            excede = paletizado and mins > lim_desc
            color = ROJO if excede else NARANJO
            titulo = f"Contenedor {nombre} en descarga hace {_dur(mins)}"
            detalle = (f"Desde las {_hora(ini)} · {'paletizado, máx. ' + str(lim_desc) + ' min' if paletizado else 'a granel'}"
                       + (" · superó el tiempo de descarga" if excede else ""))
        elif estado == "DESCARGADO":
            mins = (ahora - fin).total_seconds() / 60 if fin else 0
            motivo = (d.get("motivo_espera") or "").strip()
            atrasado = mins > lim_esp
            color = ROJO if atrasado and not motivo else AZUL
            titulo = f"Contenedor {nombre} descargado y listo para recepcionar hace {_dur(mins)}"
            dur_desc = _dur((fin - ini).total_seconds() / 60) if (ini and fin) else "—"
            detalle = f"Descarga {_hora(ini)}–{_hora(fin)} ({dur_desc})"
            if d.get("pallets"):
                detalle += f" · {d.get('pallets')} {'pallets' if paletizado else 'bultos'}"
            if d.get("motivo_fuera_horario"):
                detalle += f" · fuera de horario: {d.get('motivo_fuera_horario')}"
            if motivo:
                detalle += f" · motivo espera: {motivo}"
            elif atrasado:
                detalle += f" · más de {lim_esp} min sin recepción: falta el motivo"
                boton = ft.TextButton("Escribir motivo", style=ft.ButtonStyle(color=ROJO),
                                      on_click=lambda e, x=d: self._dialogo_motivo(x))
        else:
            color = VERDE
            rec = _fecha(d.get("recepcion_inicio"))
            titulo = f"Contenedor {nombre} en recepción desde las {_hora(rec)}"
            detalle = f"{d.get('pallets_recibidos') or 0} pallet(s) recibidos"
            if d.get("minutos_espera") is not None:
                detalle += f" · esperó {_dur(d.get('minutos_espera'))} desde la descarga"
        extra = " · ".join(x for x in [f"OC {d.get('numero_oc')}" if d.get("numero_oc") else "",
                                        f"Guía {d.get('guia')}" if d.get("guia") else ""] if x)
        if extra:
            detalle += " · " + extra
        return ft.Container(
            padding=ft.Padding.symmetric(horizontal=10, vertical=9),
            border=None if ultima else ft.Border(bottom=ft.BorderSide(0.5, "#334044")),
            content=ft.Row([
                ft.Container(width=10, height=10, border_radius=5, bgcolor=color),
                ft.Column([
                    ft.Text(titulo, size=13, weight=ft.FontWeight.W_600, color="#F1F5F9"),
                    ft.Text(detalle, size=11.5, color="#94A3B8"),
                ], spacing=1, tight=True, expand=True),
            ] + ([boton] if boton else []), spacing=12, vertical_alignment=ft.CrossAxisAlignment.CENTER),
        )

    def _pintar(self):
        orden = {"DESCARGADO": 0, "EN_DESCARGA": 1, "EN_RECEPCION": 2}
        items = sorted(self.items, key=lambda d: orden.get(d.get("estado_calc"), 3))
        self.col.controls = [self._fila(d, i == len(items) - 1) for i, d in enumerate(items)]
        en_curso = sum(1 for d in items if d.get("estado_calc") == "EN_DESCARGA")
        listos = sum(1 for d in items if d.get("estado_calc") == "DESCARGADO")
        faltan = sum(1 for d in items if d.get("pide_motivo_espera"))
        partes = [f"{en_curso} en descarga" if en_curso else "", f"{listos} por recepcionar" if listos else "",
                  f"{faltan} sin motivo de espera" if faltan else ""]
        self.lbl_resumen.value = " · ".join(p for p in partes if p)
        self.vista.visible = bool(items)

    def _dialogo_motivo(self, d):
        txt = ft.TextField(label="¿Por qué no se ha recepcionado?", multiline=True, min_lines=2, max_lines=4, width=460,
                           autofocus=True)

        def guardar(e):
            motivo = (txt.value or "").strip()
            if not motivo:
                notificar_global(self.page, "Escriba el motivo de la espera.", "#D97706")
                return
            try:
                supabase.rpc("wms_descarga_motivo_espera", {"p_id": d.get("id"), "p_motivo": motivo,
                                                            "p_usuario": self._usuario()}).execute()
                self.page.pop_dialog()
                notificar_global(self.page, "Motivo de la espera guardado.", "#047857")
                self.cargar(actualizar=True)
            except Exception as ex:
                msg = str(getattr(ex, "message", None) or ex).replace("WMS: ", "", 1)
                notificar_global(self.page, f"No se pudo guardar: {msg}", "#B91C1C")

        nombre = d.get("contenedor") or d.get("patente") or ""
        self.page.show_dialog(ft.AlertDialog(
            title=ft.Text(f"Motivo de la espera · {nombre}", size=16, weight=ft.FontWeight.W_700),
            content=txt,
            actions=[ft.TextButton("Cancelar", on_click=lambda e: self.page.pop_dialog()),
                     ft.Button(content=ft.Text("Guardar"), on_click=guardar)],
        ))
