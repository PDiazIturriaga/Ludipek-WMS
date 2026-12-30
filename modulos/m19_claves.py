"""
Claves de usuarios (script 168).
  1. Solicitudes y reseteo: lo que pidieron con "¿Olvidó su clave?" (celular o PC) y la lista de usuarios.
     «Resetear» genera una clave temporal de 6 dígitos que se muestra UNA vez para dictarla; al entrar con
     ella, el celular o el PC obligan a crear una clave personal. Cierra las sesiones abiertas del usuario.
  2. Historial: quién reseteó o cambió qué clave y cuándo.
Pueden resetear: administradores (todos) y supervisores / jefes (usuarios de su bodega, no administradores).
"""
from datetime import datetime

import flet as ft
from dependencias import *


def _ic(*nombres):
    for n in nombres:
        v = getattr(ft.Icons, n, None)
        if v is not None:
            return v
    return ft.Icons.CIRCLE_OUTLINED


def _error(ex) -> str:
    t = str(getattr(ex, "message", None) or ex)
    if "wms_claves_panel" in t or "wms_resetear_clave" in t:
        if "Could not find" in t or "does not exist" in t:
            return "falta ejecutar 168_claves_usuarios.sql en Supabase"
    return t.split("WMS:", 1)[1].strip() if "WMS:" in t else t


def _fecha(v) -> str:
    if not v:
        return "—"
    try:
        d = datetime.fromisoformat(str(v).replace("Z", "+00:00"))
        try:
            from zoneinfo import ZoneInfo
            d = d.astimezone(ZoneInfo("America/Santiago"))
        except Exception:
            pass
        return d.strftime("%d-%m-%Y %H:%M")
    except ValueError:
        return str(v)[:16]


TEXTO_ACCION = {"RESETEO": "Reseteo (clave temporal)", "CAMBIO_PROPIO": "Cambió su clave", "SOLICITUD": "Pidió reseteo",
                "SOLICITUD_DESCARTADA": "Solicitud descartada"}


class ClavesModulo:
    def __init__(self, page: ft.Page, tarjetas_adaptables=None, kpis_adaptables=None):
        self.page = page
        self._sub = 0
        self.datos = {"solicitudes": [], "usuarios": [], "historial": []}

        def tabla(cols):
            return ft.DataTable(columns=[ft.DataColumn(ft.Text(c, size=11.5, weight=ft.FontWeight.W_600, color=UI["texto_2"]))
                                         for c in cols], rows=[])

        self.txt_buscar = ft.TextField(label="Buscar usuario", dense=True, width=320, bgcolor=UI["input"], border_color=UI["borde"],
                                       text_style=ft.TextStyle(size=12, color=UI["texto"]), prefix_icon=ft.Icons.SEARCH_ROUNDED,
                                       hint_text="Usuario, nombre o bodega")
        self.txt_buscar.on_change = lambda e: self._pintar()
        self.k_sol, self.k_temp, self.k_total = (ft.Text("—") for _ in range(3))
        self.d_sol, self.d_temp, self.d_total = (ft.Text("", size=11, color=UI["texto_2"]) for _ in range(3))
        self.t_sol = tabla(["Usuario", "Nombre", "Bodega", "Pedida", "Desde", ""])
        self.t_usr = tabla(["Usuario", "Nombre", "Rol", "Bodega", "Estado de la clave", "Último cambio", ""])
        self.t_hist = tabla(["Fecha", "Usuario", "Acción", "Por", "Origen"])
        self.lbl_sin_sol = ft.Text("No hay solicitudes pendientes.", size=12, color=UI["texto_2"])

        self.vista_principal = ft.Column([
            ui_tarjeta(ft.Text("Cuando alguien olvida su clave, «Resetear» le da una clave temporal de 6 dígitos para dictarle. "
                               "Al entrar con ella (celular o PC) el sistema le pide crear su clave personal. Los usuarios nuevos "
                               "y las claves que se escriben en Maestra → Usuarios también quedan como temporales.",
                               size=12, color=UI["texto_2"]),
                       titulo="Claves de usuarios", icono=_ic("KEY_ROUNDED", "LOCK_RESET_ROUNDED", "LOCK_OUTLINE"),
                       acciones=[ui_boton("Cambiar mi clave", _ic("KEY_ROUNDED", "LOCK_OUTLINE"),
                                          lambda e: dialogo_cambiar_clave(self.page, self._usuario(),
                                                                          al_terminar=lambda ok: self.refrescar()), "secundario"),
                                 ui_boton("Actualizar", ft.Icons.REFRESH_ROUNDED, lambda e: self.refrescar(), "secundario")]),
            ft.ResponsiveRow([
                ui_kpi(self.k_sol, "Solicitudes pendientes", _ic("NOTIFICATION_IMPORTANT_ROUNDED", "NOTIFICATIONS_ROUNDED"),
                       UI["alerta"], self.d_sol),
                ui_kpi(self.k_temp, "Con clave temporal", _ic("LOCK_CLOCK_ROUNDED", "LOCK_OUTLINE"), UI["acento"], self.d_temp),
                ui_kpi(self.k_total, "Usuarios a su cargo", _ic("PEOPLE_ALT_OUTLINED", "GROUPS_OUTLINED"), UI["exito"], self.d_total),
            ], spacing=12, run_spacing=12),
            ui_tarjeta(ft.Column([self.lbl_sin_sol, ui_tabla(self.t_sol, 220)], spacing=6),
                       titulo="Solicitudes «¿Olvidó su clave?»", icono=_ic("HELP_OUTLINE_ROUNDED", "CONTACT_SUPPORT_OUTLINED")),
            ui_tarjeta(ft.Column([self.txt_buscar, ui_tabla(self.t_usr, 420)], spacing=8),
                       titulo="Usuarios", icono=_ic("PEOPLE_ALT_OUTLINED", "GROUPS_OUTLINED")),
        ], spacing=12)
        self.vista_historial = ft.Column([
            ui_tarjeta(ui_tabla(self.t_hist, 560), titulo="Historial de claves (últimos 80)",
                       icono=_ic("HISTORY_ROUNDED", "LIST_ROUNDED"),
                       subtitulo="Las claves no se guardan en el historial: solo quién, qué y cuándo."),
        ], spacing=12)

        self.contenedor = ft.Container(content=self.vista_principal)
        self.vista = ft.Container(
            padding=ft.Padding.only(left=16, top=14, right=16, bottom=16), bgcolor=UI["bg"], expand=True,
            content=ft.Column([self.contenedor], spacing=12, scroll=ft.ScrollMode.AUTO, expand=True))

    # ------------------------------------------------------------------
    def _usuario(self):
        return str(getattr(self.page, "usuario_login", None) or getattr(self.page, "usuario_actual", None) or "PC").strip().upper()

    def _rpc(self, nombre, params):
        return supabase.rpc(nombre, params).execute().data

    def _notificar(self, texto, color="#0284C7"):
        notificar_global(self.page, texto, color)

    def _update(self):
        try:
            self.page.update()
        except Exception:
            pass

    def _cerrar_dialogo(self, e=None):
        try:
            self.page.pop_dialog()
        except Exception:
            pass

    def sel_sub(self, idx: int):
        self._sub = idx if idx in (0, 1) else 0
        self.contenedor.content = [self.vista_principal, self.vista_historial][self._sub]
        self.refrescar()

    def refrescar(self, e=None):
        try:
            self.datos = dict(self._rpc("wms_claves_panel", {"p_por": self._usuario()}) or {})
        except Exception as ex:
            self._notificar(f"No se pudieron leer las claves: {_error(ex)}", "#B91C1C")
            return
        self._pintar()

    # ------------------------------------------------------------------
    def _chip(self, texto, color):
        return ft.Container(
            padding=ft.Padding.symmetric(horizontal=8, vertical=3), border_radius=12,
            bgcolor=ft.Colors.with_opacity(0.14, color), border=ft.Border.all(1, ft.Colors.with_opacity(0.5, color)),
            content=ft.Text(texto, size=11, weight=ft.FontWeight.W_600, color=color))

    def _celda(self, v, negrita=False, color=None):
        return ft.DataCell(ft.Text(str(v or ""), size=12, color=color or UI["texto"],
                                   weight=ft.FontWeight.W_700 if negrita else None))

    def _pintar(self):
        sol = list(self.datos.get("solicitudes") or [])
        usr = list(self.datos.get("usuarios") or [])
        hist = list(self.datos.get("historial") or [])
        yo = self._usuario()
        a_cargo = [u for u in usr if u.get("puede")]
        temp = [u for u in a_cargo if u.get("debe_cambiar_clave") and u.get("activo")]
        self.k_sol.value = str(len(sol))
        self.d_sol.value = "Toque «Resetear» y dicte la clave temporal" if sol else "Sin pendientes"
        self.k_temp.value = str(len(temp))
        self.d_temp.value = "Deben crear su clave al entrar"
        self.k_total.value = str(len(a_cargo))
        self.d_total.value = f"{sum(1 for u in a_cargo if u.get('activo'))} activos"

        self.lbl_sin_sol.visible = not sol
        self.t_sol.visible = bool(sol)
        self.t_sol.rows = [ft.DataRow(cells=[
            self._celda(s.get("usuario"), True), self._celda(s.get("nombre")), self._celda(s.get("bodega")),
            self._celda(_fecha(s.get("creada_en")), color=UI["texto_2"]), self._celda(s.get("origen"), color=UI["texto_2"]),
            ft.DataCell(ft.Row([
                ui_boton("Resetear", _ic("LOCK_RESET_ROUNDED", "KEY_ROUNDED"), lambda e, x=s: self._confirmar_reseteo(x)),
                ui_boton("Descartar", None, lambda e, x=s: self._descartar(x), "texto"),
            ], spacing=6, tight=True)),
        ]) for s in sol]

        q = str(self.txt_buscar.value or "").strip().upper()
        filas = []
        for u in usr:
            if q and q not in " ".join(str(u.get(k) or "") for k in ("usuario", "nombre", "bodega", "rol")).upper():
                continue
            if not u.get("activo"):
                estado = self._chip("Inactivo", UI["texto_3"])
            elif u.get("debe_cambiar_clave"):
                estado = self._chip("Temporal: debe cambiarla", UI["alerta"])
            else:
                estado = self._chip("Personal", UI["exito"])
            if u.get("usuario") == yo:
                accion = ft.Text("Su usuario: use «Cambiar mi clave»", size=11, color=UI["texto_2"])
            elif u.get("puede") and u.get("activo"):
                accion = ui_boton("Resetear", _ic("LOCK_RESET_ROUNDED", "KEY_ROUNDED"), lambda e, x=u: self._confirmar_reseteo(x),
                                  "secundario")
            else:
                accion = ft.Text("")
            filas.append(ft.DataRow(cells=[
                self._celda(u.get("usuario"), True), self._celda(u.get("nombre")), self._celda(u.get("rol"), color=UI["texto_2"]),
                self._celda(u.get("bodega"), color=UI["texto_2"]), ft.DataCell(estado),
                self._celda(_fecha(u.get("clave_cambiada_en")), color=UI["texto_2"]), ft.DataCell(accion)]))
        self.t_usr.rows = filas

        self.t_hist.rows = [ft.DataRow(cells=[
            self._celda(_fecha(h.get("en")), color=UI["texto_2"]), self._celda(h.get("usuario"), True),
            self._celda(TEXTO_ACCION.get(str(h.get("accion")), h.get("accion"))), self._celda(h.get("por")),
            self._celda(h.get("origen"), color=UI["texto_2"])]) for h in hist]
        self._update()

    # ------------------------------------------------------------------
    def _confirmar_reseteo(self, u: dict):
        usuario = str(u.get("usuario") or "")
        nombre = str(u.get("nombre") or "")

        def ok(e=None):
            self._cerrar_dialogo()
            try:
                r = dict(self._rpc("wms_resetear_clave", {"p_usuario": usuario, "p_por": self._usuario()}) or {})
            except Exception as ex:
                self._notificar(f"No se pudo resetear: {_error(ex)}", "#B91C1C")
                return
            self._mostrar_temporal(r)
            self.refrescar()

        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], modal=True,
            title=ft.Text(f"Resetear la clave de {usuario}", color=UI["texto"]),
            content=ft.Container(width=440, content=ft.Text(
                f"{nombre}\n\nSe generará una clave temporal de 6 dígitos y se cerrarán sus sesiones abiertas "
                "(celular y PC). Confirme primero que es la persona correcta.", size=13, color=UI["texto"])),
            actions=[ui_boton("Cancelar", None, self._cerrar_dialogo, "texto"),
                     ui_boton("Resetear clave", _ic("LOCK_RESET_ROUNDED", "KEY_ROUNDED"), ok)],
            actions_alignment=ft.MainAxisAlignment.END))

    def _mostrar_temporal(self, r: dict):
        clave = str(r.get("clave_temporal") or "")
        bonita = f"{clave[:3]} {clave[3:]}" if len(clave) == 6 else clave
        self.page.show_dialog(ft.AlertDialog(
            bgcolor=UI["card"], modal=True,
            title=ft.Text(f"Clave temporal de {r.get('usuario')}", color=UI["texto"]),
            content=ft.Column([
                ft.Text(str(r.get("nombre") or ""), size=13, color=UI["texto_2"]),
                ft.Container(
                    padding=ft.Padding.symmetric(horizontal=24, vertical=14), border_radius=10, bgcolor=UI["card_alt"],
                    border=ft.Border.all(1, UI["acento"]), alignment=ft.Alignment.CENTER,
                    content=ft.Text(bonita, size=40, weight=ft.FontWeight.W_900, color=UI["acento"], selectable=True)),
                ft.Text("Díctela en persona o por teléfono. Al entrar con ella, el sistema le pedirá crear su clave personal. "
                        "Esta clave no se vuelve a mostrar ni queda guardada.", size=12.5, color=UI["texto"]),
                ft.Text(f"Sesiones cerradas: {r.get('sesiones_cerradas') or 0}", size=11.5, color=UI["texto_2"]),
            ], tight=True, spacing=10, width=440, horizontal_alignment=ft.CrossAxisAlignment.CENTER),
            actions=[ui_boton("Listo", ft.Icons.CHECK_ROUNDED, self._cerrar_dialogo)],
            actions_alignment=ft.MainAxisAlignment.END))

    def _descartar(self, s: dict):
        try:
            self._rpc("wms_descartar_solicitud_clave", {"p_id": s.get("id"), "p_por": self._usuario()})
        except Exception as ex:
            self._notificar(f"No se pudo descartar: {_error(ex)}", "#B91C1C")
            return
        self._notificar(f"Solicitud de {s.get('usuario')} descartada.", "#047857")
        self.refrescar()


# ---------------------------------------------------------------------- diálogos del login (PC)
def problema_clave_nueva(usuario: str, clave: str):
    """Misma regla que el servidor (wms_clave_problema)."""
    import re
    if len(clave) < 6:
        return "La clave debe tener al menos 6 caracteres."
    if len(clave) > 30:
        return "La clave puede tener como máximo 30 caracteres."
    if not re.fullmatch(r"[A-Za-z0-9ñÑ]+", clave):
        return "Use solo números y letras (sin espacios ni símbolos)."
    if re.fullmatch(r"(.)\1+", clave):
        return "La clave no puede ser el mismo carácter repetido."
    if clave in "01234567890" or clave in "09876543210":
        return "La clave no puede ser una secuencia como 123456."
    if clave.upper() == str(usuario or "").strip().upper():
        return "La clave no puede ser igual a su usuario."
    return None


def dialogo_cambiar_clave(page: ft.Page, usuario: str, clave_actual: str = None, obligatorio: bool = False,
                          al_terminar=None):
    """Pide la clave nueva dos veces y la guarda. al_terminar(True/False) se llama al guardar o al salir."""
    def campo(label):
        return ft.TextField(label=label, password=True, can_reveal_password=True, width=320, prefix_icon=ft.Icons.LOCK_OUTLINE,
                            bgcolor=UI["input"], border_color=UI["borde"], text_style=ft.TextStyle(size=13, color=UI["texto"]))

    txt_actual = campo("Clave actual")
    txt_nueva = campo("Clave nueva")
    txt_rep = campo("Repita la clave nueva")
    lbl = ft.Text("", size=12, color="#F87171", weight=ft.FontWeight.BOLD)

    def cerrar(resultado: bool):
        try:
            page.pop_dialog()
        except Exception:
            pass
        if al_terminar:
            al_terminar(resultado)

    def guardar(e=None):
        actual = clave_actual if clave_actual is not None else (txt_actual.value or "").strip()
        nueva = (txt_nueva.value or "").strip()
        problema = "Escriba su clave actual." if not actual else problema_clave_nueva(usuario, nueva)
        if not problema and nueva != (txt_rep.value or "").strip():
            problema = "Las dos claves nuevas no coinciden."
        if not problema and nueva == actual:
            problema = "La clave nueva debe ser distinta de la actual."
        if problema:
            lbl.value = problema
            page.update()
            return
        try:
            r = supabase.rpc("wms_cambiar_mi_clave", {"p_usuario": usuario, "p_actual": actual, "p_nueva": nueva}).execute().data
        except Exception as ex:
            lbl.value = f"No se pudo cambiar la clave: {_error(ex)}"
            page.update()
            return
        r = r if isinstance(r, dict) else {}
        if not r.get("ok"):
            lbl.value = str(r.get("mensaje") or "No se pudo cambiar la clave.")
            page.update()
            return
        cerrar(True)
        notificar_global(page, "Clave actualizada. Úsela desde ahora en el PC y en el celular.", "#047857")

    txt_rep.on_submit = guardar
    controles = []
    if obligatorio:
        controles.append(ft.Text("Entró con una clave temporal. Para seguir, elija una clave propia que solo usted conozca.",
                                 size=13, color=UI["texto"]))
    if clave_actual is None:
        controles.append(txt_actual)
    controles += [txt_nueva, txt_rep,
                  ft.Text("Mínimo 6 caracteres: números, letras o ambos. No use 123456, 111111 ni su usuario.",
                          size=11.5, color=UI["texto_2"]), lbl]
    page.show_dialog(ft.AlertDialog(
        modal=True, bgcolor=UI["card"],
        title=ft.Text("Cree su clave personal" if obligatorio else "Cambiar mi clave", color=UI["texto"], weight=ft.FontWeight.BOLD),
        content=ft.Column(controles, tight=True, spacing=10, width=340),
        actions=[ui_boton("Salir" if obligatorio else "Cancelar", None, lambda e: cerrar(False), "texto"),
                 ui_boton("Guardar clave", _ic("KEY_ROUNDED", "LOCK_OUTLINE"), guardar)],
        actions_alignment=ft.MainAxisAlignment.END))


def dialogo_olvide_clave(page: ft.Page, usuario: str = "", bodega: str = None):
    """«¿Olvidó su clave?» en el login del PC: deja la solicitud en el módulo Claves de usuarios."""
    txt = ft.TextField(label="Usuario / RUT", value=str(usuario or "").strip().upper(), width=320, prefix_icon=ft.Icons.PERSON,
                       bgcolor=UI["input"], border_color=UI["borde"], text_style=ft.TextStyle(size=13, color=UI["texto"]))
    lbl = ft.Text("", size=12.5, color=UI["exito"], weight=ft.FontWeight.W_600)

    def cerrar(e=None):
        try:
            page.pop_dialog()
        except Exception:
            pass

    def enviar(e=None):
        u = (txt.value or "").strip()
        if not u:
            return
        try:
            r = supabase.rpc("wms_solicitar_reseteo_clave",
                             {"p_usuario": u, "p_origen": "PC", "p_bodega": bodega}).execute().data
            r = r if isinstance(r, dict) else {}
            lbl.value = str(r.get("mensaje") or "Solicitud enviada.")
        except Exception:
            lbl.value = "No se pudo enviar la solicitud. Avise directamente a su supervisor."
            lbl.color = "#F87171"
        txt.disabled = True
        btn.visible = False
        page.update()

    btn = ui_boton("Pedir reseteo", _ic("LOCK_RESET_ROUNDED", "KEY_ROUNDED"), enviar)
    txt.on_submit = enviar
    page.show_dialog(ft.AlertDialog(
        modal=True, bgcolor=UI["card"],
        title=ft.Text("¿Olvidó su clave?", color=UI["texto"], weight=ft.FontWeight.BOLD),
        content=ft.Column([ft.Text("Escriba su usuario. Su supervisor verá la solicitud en el PC y le dará una clave temporal.",
                                   size=13, color=UI["texto"]), txt, lbl], tight=True, spacing=10, width=340),
        actions=[ui_boton("Cerrar", None, cerrar, "texto"), btn],
        actions_alignment=ft.MainAxisAlignment.END))
