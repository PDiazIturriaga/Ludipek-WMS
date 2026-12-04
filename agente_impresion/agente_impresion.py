"""
LUDIPEK WMS · Agente de impresión directa (Zebra ZT231 y similares)

Corre en el PC de packing. Cada 2 segundos pregunta a Supabase si hay etiquetas para SU estación
(script 86: wms_impresion_tomar) y las manda crudas en ZPL a la Zebra, por USB (cola de Windows, modo RAW)
o por red (puerto 9100). Luego confirma IMPRESO o ERROR (wms_impresion_resultado).

Solo usa la biblioteca estándar de Python (no hay que instalar nada más).

Uso:
  pythonw agente_impresion.py              → queda trabajando (sin ventana)
  python  agente_impresion.py --prueba     → imprime una etiqueta de prueba directo a la Zebra (sin Supabase)
  python  agente_impresion.py --impresoras → lista las impresoras instaladas en Windows (para nombre_usb)
  python  agente_impresion.py --una-vez    → revisa la cola una sola vez y termina (para probar la conexión)
"""
from __future__ import annotations

import configparser
import json
import logging
import logging.handlers
import os
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime

CARPETA = os.path.dirname(os.path.abspath(sys.argv[0] if getattr(sys, "frozen", False) else __file__))
RUTA_CONFIG = os.path.join(CARPETA, "config.ini")
RUTA_LOG = os.path.join(CARPETA, "agente_impresion.log")
VERSION = "2026.12.03"

log = logging.getLogger("agente")


# ---------------------------------------------------------------- configuración
def leer_config() -> dict:
    if not os.path.exists(RUTA_CONFIG):
        raise SystemExit(f"Falta {RUTA_CONFIG}. Copie config.ejemplo.ini como config.ini y complételo.")
    cp = configparser.ConfigParser()
    cp.read(RUTA_CONFIG, encoding="utf-8")
    cfg = {
        "url": cp.get("supabase", "url", fallback="").strip().rstrip("/"),
        "anon_key": cp.get("supabase", "anon_key", fallback="").strip(),
        "estacion": cp.get("estacion", "nombre", fallback="PACKING-1").strip().upper(),
        "token": cp.get("estacion", "token", fallback="").strip(),
        "modo": cp.get("impresora", "modo", fallback="usb").strip().lower(),
        "nombre_usb": cp.get("impresora", "nombre_usb", fallback="").strip(),
        "ip": cp.get("impresora", "ip", fallback="").strip(),
        "puerto": cp.getint("impresora", "puerto", fallback=9100),
        "intervalo": max(1.0, cp.getfloat("agente", "intervalo_seg", fallback=2.0)),
    }
    if cfg["modo"] not in ("usb", "red"):
        raise SystemExit("En [impresora] modo debe ser 'usb' o 'red'.")
    if cfg["modo"] == "usb" and not cfg["nombre_usb"]:
        raise SystemExit("Modo usb: complete nombre_usb (use --impresoras para ver el nombre exacto).")
    if cfg["modo"] == "red" and not cfg["ip"]:
        raise SystemExit("Modo red: complete ip de la Zebra.")
    return cfg


def descripcion_impresora(cfg: dict) -> str:
    return f"USB: {cfg['nombre_usb']}" if cfg["modo"] == "usb" else f"RED: {cfg['ip']}:{cfg['puerto']}"


# ---------------------------------------------------------------- envío a la Zebra
def imprimir_red(zpl: bytes, ip: str, puerto: int = 9100, timeout: float = 10.0) -> None:
    with socket.create_connection((ip, puerto), timeout=timeout) as s:
        s.sendall(zpl)


def imprimir_usb(zpl: bytes, nombre_impresora: str, documento: str = "Etiqueta WMS") -> None:
    """Manda bytes crudos (RAW) a una impresora de Windows con winspool, sin pywin32."""
    if os.name != "nt":
        raise RuntimeError("El modo USB solo funciona en Windows.")
    import ctypes
    from ctypes import wintypes

    winspool = ctypes.WinDLL("winspool.drv", use_last_error=True)

    class DOC_INFO_1(ctypes.Structure):
        _fields_ = [("pDocName", wintypes.LPWSTR), ("pOutputFile", wintypes.LPWSTR), ("pDatatype", wintypes.LPWSTR)]

    h = wintypes.HANDLE()
    if not winspool.OpenPrinterW(nombre_impresora, ctypes.byref(h), None):
        raise RuntimeError(f"No se encontró la impresora '{nombre_impresora}' (error {ctypes.get_last_error()}). "
                           f"Revise nombre_usb con --impresoras.")
    try:
        info = DOC_INFO_1(documento, None, "RAW")
        if not winspool.StartDocPrinterW(h, 1, ctypes.byref(info)):
            raise RuntimeError(f"StartDocPrinter falló (error {ctypes.get_last_error()})")
        try:
            winspool.StartPagePrinter(h)
            escritos = wintypes.DWORD(0)
            buf = ctypes.create_string_buffer(zpl, len(zpl))
            if not winspool.WritePrinter(h, buf, len(zpl), ctypes.byref(escritos)) or escritos.value != len(zpl):
                raise RuntimeError(f"WritePrinter escribió {escritos.value} de {len(zpl)} bytes "
                                   f"(error {ctypes.get_last_error()})")
            winspool.EndPagePrinter(h)
        finally:
            winspool.EndDocPrinter(h)
    finally:
        winspool.ClosePrinter(h)


def imprimir(cfg: dict, zpl: str, documento: str = "Etiqueta WMS") -> None:
    datos = zpl.encode("utf-8")   # las etiquetas traen ^CI28 (UTF-8): tildes y Ñ salen bien
    if cfg["modo"] == "red":
        imprimir_red(datos, cfg["ip"], cfg["puerto"])
    else:
        imprimir_usb(datos, cfg["nombre_usb"], documento)


def listar_impresoras() -> None:
    if os.name != "nt":
        print("Solo en Windows.")
        return
    try:
        salida = subprocess.run(["powershell", "-NoProfile", "-Command",
                                 "Get-Printer | Select-Object Name, DriverName, PortName | Format-Table -AutoSize"],
                                capture_output=True, text=True, timeout=30).stdout
    except Exception as ex:
        salida = f"No se pudo listar: {ex}"
    print(salida or "Sin impresoras.")
    print("Copie en config.ini → nombre_usb el valor exacto de la columna Name de la Zebra.")


# ---------------------------------------------------------------- Supabase
def rpc(cfg: dict, funcion: str, params: dict, timeout: float = 15.0):
    req = urllib.request.Request(
        f"{cfg['url']}/rest/v1/rpc/{funcion}",
        data=json.dumps(params).encode("utf-8"),
        headers={"apikey": cfg["anon_key"], "Authorization": f"Bearer {cfg['anon_key']}",
                 "Content-Type": "application/json", "Accept": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            cuerpo = r.read().decode("utf-8") or "null"
            return json.loads(cuerpo)
    except urllib.error.HTTPError as ex:
        detalle = ex.read().decode("utf-8", "replace")[:300]
        raise RuntimeError(f"Supabase {ex.code} en {funcion}: {detalle}") from None


def ciclo(cfg: dict) -> int:
    trabajos = rpc(cfg, "wms_impresion_tomar", {
        "p_estacion": cfg["estacion"], "p_token": cfg["token"],
        "p_agente": f"{socket.gethostname()} · agente {VERSION}", "p_impresora": descripcion_impresora(cfg),
    }) or []
    for t in trabajos:
        ok, error = True, None
        try:
            imprimir(cfg, t["zpl"], f"WMS {t.get('referencia') or t['id']}")
            log.info("Impreso #%s %s (%s etiqueta/s)", t["id"], t.get("referencia") or "", t.get("etiquetas"))
        except Exception as ex:
            ok, error = False, str(ex)
            log.error("Falló #%s %s: %s", t["id"], t.get("referencia") or "", ex)
        try:
            rpc(cfg, "wms_impresion_resultado", {"p_estacion": cfg["estacion"], "p_token": cfg["token"],
                                                  "p_id": t["id"], "p_ok": ok, "p_error": error})
        except Exception as ex:   # si no se pudo confirmar, la cola lo reintenta a los 2 minutos
            log.error("No se pudo confirmar #%s: %s", t["id"], ex)
    return len(trabajos)


def configurar_log() -> None:
    log.setLevel(logging.INFO)
    fh = logging.handlers.RotatingFileHandler(RUTA_LOG, maxBytes=1_000_000, backupCount=3, encoding="utf-8")
    fh.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(message)s"))
    log.addHandler(fh)
    if sys.stdout and not sys.executable.lower().endswith("pythonw.exe"):
        sh = logging.StreamHandler(sys.stdout)
        sh.setFormatter(logging.Formatter("%(asctime)s %(message)s", "%H:%M:%S"))
        log.addHandler(sh)


def etiqueta_prueba(estacion: str) -> str:
    ahora = datetime.now().strftime("%d-%m-%Y %H:%M")
    return ("^XA^CI28^PW799^LL1209^LH0,0^FO10,10^GB779,1189,4^FS"
            "^FO30,60^A0N,80,70^FB739,1,0,C^FDLUDIPEK WMS^FS"
            "^FO30,180^A0N,48,42^FB739,1,0,C^FDPRUEBA DE IMPRESIÓN^FS"
            f"^FO30,260^A0N,40,36^FB739,1,0,C^FD{estacion}^FS"
            f"^FO30,320^A0N,34,30^FB739,1,0,C^FD{ahora}^FS"
            "^FO264,420^BQN,2,9^FDMA,LUDIPEK-PRUEBA^FS^XZ")


def main() -> None:
    args = set(sys.argv[1:])
    if "--impresoras" in args:
        listar_impresoras()
        return
    configurar_log()
    cfg = leer_config()
    if "--prueba" in args:
        try:
            imprimir(cfg, etiqueta_prueba(cfg["estacion"]), "Prueba WMS")
        except Exception as ex:
            raise SystemExit(f"No se pudo imprimir en {descripcion_impresora(cfg)}: {ex}")
        print(f"Etiqueta de prueba enviada a {descripcion_impresora(cfg)}.")
        return
    if not (cfg["url"] and cfg["anon_key"] and cfg["token"]):
        raise SystemExit("Complete url, anon_key y token en config.ini.")
    if "--una-vez" in args:
        try:
            n = ciclo(cfg)
        except Exception as ex:
            raise SystemExit(f"No se pudo conectar con el WMS: {ex}")
        print(f"Conexión OK con Supabase. Trabajos impresos: {n}.")
        return

    # Un solo agente por PC: dos agentes tomarían la misma cola y podrían imprimir doble
    candado = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        candado.bind(("127.0.0.1", 47910))
    except OSError:
        log.error("Ya hay un agente corriendo en este PC; este se cierra.")
        return
    with open(os.path.join(CARPETA, "agente_impresion.pid"), "w") as f:
        f.write(str(os.getpid()))
    log.info("Agente %s iniciado · estación %s · %s", VERSION, cfg["estacion"], descripcion_impresora(cfg))
    espera, fallos = cfg["intervalo"], 0
    while True:
        try:
            ciclo(cfg)
            if fallos:
                log.info("Conexión recuperada.")
            fallos, espera = 0, cfg["intervalo"]
        except Exception as ex:
            fallos += 1
            espera = min(30.0, cfg["intervalo"] * (2 ** min(fallos, 4)))
            if fallos in (1, 5) or fallos % 50 == 0:
                log.error("Sin conexión (%s): %s. Reintento en %.0fs", fallos, ex, espera)
        time.sleep(espera)


if __name__ == "__main__":
    main()
