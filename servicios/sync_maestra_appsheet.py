"""Sincroniza la maestra de Supabase con el Excel «Maestra de Picking - AppSheet» (SharePoint / OneDrive).

Supabase manda: cada SYNC_APPSHEET_MINUTOS (15 por defecto) el servidor del WMS lee la maestra y escribe en el Excel
lo que cambió. Se respeta el formato de cada pestaña (una por marca, con sus propias columnas):
  · Solo se escribe una celda si el dato de Supabase existe y es distinto del que tiene el Excel. Si Supabase no
    tiene el dato (por ejemplo medidas de pallet), se deja lo que hay en el Excel (no se borra nada).
  · Las columnas que el WMS no conoce (Ubicacion, Marca, Fecha_Captura, marcas S/STOCK…) no se tocan.
  · Los SKU activos de la marca que no están en la pestaña se agregan al final.
  · Las medidas se escriben como las escribe la planilla ("21 CM", "508 GR", "4,45 kg"); los códigos como texto
    (sin notación científica).

Conexión (variables de entorno en Render, nunca van al código). Dos formas:
  a) Con la cuenta del dueño del Excel (permiso delegado Files.ReadWrite, sin administrador):
     MS_TENANT_ID, MS_CLIENT_ID, MS_REFRESH_TOKEN  — el token se obtiene una vez con  python main.py --login-microsoft
  b) App de empresa (permiso de aplicación Files.ReadWrite.All, requiere TI): MS_TENANT_ID, MS_CLIENT_ID, MS_CLIENT_SECRET
  SYNC_APPSHEET_URL                             enlace del Excel (el de "Compartir")
  SYNC_APPSHEET_MODO                            "prueba" (por defecto: solo informa en el log qué cambiaría) o "escribir"
  SYNC_APPSHEET_MINUTOS                         cada cuántos minutos (15)
  SYNC_APPSHEET_USUARIO / SYNC_APPSHEET_CLAVE   solo si Render usa la llave pública (modo SESION): usuario del WMS
                                                de solo lectura con el que el servidor abre su propia sesión
Prueba manual en el PC:  python main.py --sync-appsheet        (usa SYNC_APPSHEET_MODO)
"""
import base64
import os
import re
import threading
import time
import unicodedata
from datetime import datetime

import requests

GRAPH = "https://graph.microsoft.com/v1.0"
HOJA_REVISION = "Revision sync WMS"

# ---------------------------------------------------------------------------------------------------------------
# Pestañas: marca de la maestra y qué columna (por posición, con una palabra que su encabezado debe tener, para
# no escribir en la columna equivocada si alguien mueve columnas) corresponde a qué dato del WMS.
# Empaques del WMS: UNIDAD, DISPLAY, PACK, CAJA_MASTER. Campos: codigo, alto, ancho, largo, peso, multiplo,
# cajas_pallet, pallet_alto/ancho/largo/peso, nombre.
# Ojo Inaba: en la planilla el bloque "Producto" (D-H) es el DISPLAY del WMS (caja de 6) y el bloque "Display" (I-M)
# es la UNIDAD del WMS; así están cargados hoy, se respeta.
# ---------------------------------------------------------------------------------------------------------------
PESTANAS = {
    "Inaba": {"marcas": ["INABA"], "cols": {
        "C": ("nombre", None, "nombre"),
        "D": ("codigo", "DISPLAY", "codigo"), "E": ("alto", "DISPLAY", "alto"), "F": ("ancho", "DISPLAY", "ancho"),
        "G": ("largo", "DISPLAY", "largo"), "H": ("peso", "DISPLAY", "peso"),
        "I": ("codigo", "UNIDAD", "codigo"), "J": ("alto", "UNIDAD", "alto"), "K": ("ancho", "UNIDAD", "ancho"),
        "L": ("largo", "UNIDAD", "largo"), "M": ("peso", "UNIDAD", "peso"),
        "N": ("multiplo", "DISPLAY", "cantidad"),
        "O": ("codigo", "CAJA_MASTER", "codigo"), "P": ("alto", "CAJA_MASTER", "alto"), "Q": ("ancho", "CAJA_MASTER", "ancho"),
        "R": ("largo", "CAJA_MASTER", "largo"), "S": ("peso", "CAJA_MASTER", "peso"),
        "T": ("multiplo", "CAJA_MASTER", "cantidad"), "U": ("cajas_pallet", None, "cantidad"),
        "V": ("pallet_alto", None, "alto"), "W": ("pallet_ancho", None, "ancho"), "X": ("pallet_largo", None, "largo"),
        "Y": ("pallet_peso", None, "peso"),
    }, "nuevas": {"Z": "fecha"}},
    "American Littler": {"marcas": ["AMERICA LITTER", "AMERICAN LITTER"], "cols": {
        "C": ("nombre", None, "nombre"), "D": ("cajas_pallet", None, "pallet"),
        "F": ("multiplo", "PACK", "pack"), "G": ("alto", "PACK", "altura"), "H": ("ancho", "PACK", "ancho"),
        "I": ("largo", "PACK", "largo"), "J": ("peso", "PACK", "peso"),
        "K": ("codigo", "UNIDAD", "codigo"), "L": ("peso", "UNIDAD", "peso"), "M": ("alto", "UNIDAD", "altura"),
        "N": ("ancho", "UNIDAD", "ancho"), "O": ("largo", "UNIDAD", "largo"),
        "P": ("pallet_alto", None, "altura"), "Q": ("pallet_ancho", None, "ancho"), "R": ("pallet_largo", None, "largo"),
        "S": ("pallet_peso", None, "peso"),
    }, "nuevas": {"T": "fecha"}},
    "Gigwi": {"marcas": ["GIGWI"], "cols": {
        "C": ("nombre", None, "nombre"),
        "D": ("codigo", "UNIDAD", "codigo"), "E": ("ancho", "UNIDAD", "ancho"), "F": ("alto", "UNIDAD", "alto"),
        "G": ("largo", "UNIDAD", "largo"), "H": ("peso", "UNIDAD", "peso"),
        "I": ("multiplo", "CAJA_MASTER", "cantidad"), "J": ("ancho", "CAJA_MASTER", "ancho"),
        "K": ("alto", "CAJA_MASTER", "altura"), "L": ("largo", "CAJA_MASTER", "largo"), "M": ("peso", "CAJA_MASTER", "peso"),
    }, "nuevas": {"N": "fecha"}},
    "Feral": {"marcas": ["FERAL"], "sku_por_numero": True, "cols": {
        "C": ("nombre", None, "nombre"),
        "D": ("codigo", "DISPLAY", "codigo"), "E": ("multiplo", "DISPLAY", "cantidad"), "F": ("cajas_pallet", None, "pallet"),
    }, "nuevas": {"H": "fecha"}},
}
# Unidad por defecto al escribir en una celda vacía (si la celda ya tiene unidad, se usa la suya)
UNIDAD_DEF = {"alto": "CM", "ancho": "CM", "largo": "CM", "peso": "GR", "pallet_alto": "CM", "pallet_ancho": "CM",
              "pallet_largo": "CM", "pallet_peso": "KG"}
NUMERICOS = {"alto", "ancho", "largo", "peso", "multiplo", "cajas_pallet", "pallet_alto", "pallet_ancho", "pallet_largo",
             "pallet_peso"}


def _norm(t) -> str:
    t = unicodedata.normalize("NFKD", str(t or "")).encode("ascii", "ignore").decode().lower()
    return " ".join(t.replace("_", " ").split())


def _col_idx(letra: str) -> int:
    n = 0
    for ch in letra:
        n = n * 26 + (ord(ch) - 64)
    return n - 1


def _letra(idx: int) -> str:
    s, idx = "", idx + 1
    while idx:
        idx, r = divmod(idx - 1, 26)
        s = chr(65 + r) + s
    return s


def _num(v):
    """'10,9 CM' → 10.9 · '4500 GR' → 4500 · '4,45 kg' → 4.45 · '-' / 'S/STOCK' → None."""
    if v is None:
        return None
    if isinstance(v, (int, float)):
        return float(v)
    m = re.search(r"-?\d+(?:[.,]\d+)?", str(v))
    return float(m.group(0).replace(",", ".")) if m else None


def _unidad_celda(v):
    m = re.search(r"[a-zA-Z]+\s*$", str(v or "").strip())
    return m.group(0).strip() if m else None


def _fmt_num(x: float) -> str:
    s = f"{x:.2f}".rstrip("0").rstrip(".")
    return s.replace(".", ",")


def _codigo_txt(v) -> str:
    if v is None:
        return ""
    if isinstance(v, float) and v.is_integer():
        v = int(v)
    s = str(v).strip()
    if re.match(r"^\d+(\.0+)?$", s):
        s = s.split(".")[0]
    return s.upper()


# ---------------------------------------------------------------------------------------------------------------
# Supabase: maestra por SKU y empaque
# ---------------------------------------------------------------------------------------------------------------
def leer_maestra(cliente) -> dict:
    """{SKU: {"marca", "nombre", "UNIDAD": {...}, "DISPLAY": {...}, "PACK": {...}, "CAJA_MASTER": {...}, pallet…}}"""
    filas, desde = [], 0
    while True:
        lote = (cliente.table("maestra_sku")
                .select("sku,codigo_barras,descripcion,multiplo,unidad_medida,marca,activo,alto_cm,ancho_cm,largo_cm,"
                        "peso_gr,peso_kg,cajas_por_pallet")
                .eq("activo", True).order("sku").order("codigo_barras").order("unidad_medida")
                .range(desde, desde + 999).execute().data or [])
        filas += lote
        if len(lote) < 1000:
            break
        desde += 1000
    logi = {}
    try:
        for x in cliente.table("wms_sku_logistica").select(
                "sku,pallet_alto_cm,pallet_ancho_cm,pallet_largo_cm,pallet_peso_kg,pallet_unidades").execute().data or []:
            logi[str(x.get("sku") or "").strip().upper()] = x
    except Exception:
        pass
    m = {}
    for f in filas:
        sku = str(f.get("sku") or "").strip().upper()
        um = str(f.get("unidad_medida") or "").strip().upper().replace(" ", "_")
        um = "CAJA_MASTER" if um in ("CAJA", "CAJA_MASTER", "MASTER") else um
        d = m.setdefault(sku, {"marca": str(f.get("marca") or "").strip().upper(), "nombre": None})
        if um == "UNIDAD" and f.get("descripcion"):
            d["nombre"] = str(f["descripcion"]).strip()
        d["nombre"] = d["nombre"] or (str(f.get("descripcion")).strip() if f.get("descripcion") else None)
        cod = _codigo_txt(f.get("codigo_barras"))
        prev = d.get(um)
        # Si hay varias filas del mismo empaque, se prefiere la que tiene un código de barras real (no el SKU)
        if prev is None or (prev.get("codigo") == sku and cod != sku):
            peso = f.get("peso_gr")
            if peso in (None, 0) and f.get("peso_kg"):
                peso = float(f["peso_kg"]) * 1000
            d[um] = {"codigo": cod if cod and cod != sku else None, "alto": f.get("alto_cm"), "ancho": f.get("ancho_cm"),
                     "largo": f.get("largo_cm"), "peso": peso, "multiplo": f.get("multiplo")}
        if f.get("cajas_por_pallet"):
            d["cajas_pallet"] = f.get("cajas_por_pallet")
    for sku, x in logi.items():
        if sku in m:
            m[sku].update({"pallet_alto": x.get("pallet_alto_cm"), "pallet_ancho": x.get("pallet_ancho_cm"),
                           "pallet_largo": x.get("pallet_largo_cm"),
                           "pallet_peso": (float(x["pallet_peso_kg"]) * 1000 if x.get("pallet_peso_kg") else None)})
    return m


def valor_wms(info: dict, campo: str, um):
    if campo == "nombre":
        return info.get("nombre")
    if um:
        e = info.get(um) or {}
        v = e.get(campo)
    else:
        v = info.get(campo)
    if campo in NUMERICOS:
        try:
            v = float(v)
        except (TypeError, ValueError):
            return None
        return v if v > 0 else None
    return v or None


def texto_para_celda(campo: str, v, actual):
    """Valor a escribir con el formato de la planilla. Pesos: el WMS los tiene en gramos."""
    if campo in ("codigo",):
        return "'" + str(v)   # texto: sin notación científica
    if campo == "nombre":
        return str(v)
    if campo in ("multiplo", "cajas_pallet"):
        return int(round(v))
    unidad = _unidad_celda(actual) if actual not in (None, "", "-") and _num(actual) is not None else None
    unidad = unidad or UNIDAD_DEF.get(campo, "")
    x = v
    if campo in ("peso", "pallet_peso") and unidad.upper() == "KG":
        x = v / 1000.0
    return f"{_fmt_num(x)} {unidad}".strip()


def iguales(campo: str, v_wms, actual) -> bool:
    if campo == "codigo":
        return _codigo_txt(actual) == _codigo_txt(v_wms)
    if campo == "nombre":
        return _norm(actual) == _norm(v_wms)
    a = _num(actual)
    if a is None:
        return False
    if campo in ("peso", "pallet_peso") and str(_unidad_celda(actual) or "").upper() == "KG":
        a = a * 1000
    return abs(a - float(v_wms)) < 0.051


# ---------------------------------------------------------------------------------------------------------------
# Microsoft Graph
# ---------------------------------------------------------------------------------------------------------------
ESCOPOS_DELEGADOS = "https://graph.microsoft.com/Files.ReadWrite offline_access"
_RT_VIGENTE = None
_RT_ARCHIVO = os.path.join(os.getenv("TMPDIR", "/tmp"), "wms_sync_appsheet.rt")


def _guardar_rt(rt):
    try:
        with open(_RT_ARCHIVO, "w") as f:
            f.write(rt)
        os.chmod(_RT_ARCHIVO, 0o600)
    except Exception:
        pass


def _refresh_token():
    """El más reciente que entregó Microsoft (memoria → archivo local del servidor → variable de Render)."""
    if _RT_VIGENTE:
        return _RT_VIGENTE
    try:
        with open(_RT_ARCHIVO) as f:
            t = f.read().strip()
            if t:
                return t
    except Exception:
        pass
    return _limpiar(os.getenv("MS_REFRESH_TOKEN", ""))


def _limpiar(t: str) -> str:
    """Quita espacios, saltos de línea y comillas que se cuelan al copiar y pegar."""
    return "".join(str(t or "").split()).strip("'\"")


def huella(t: str) -> str:
    """Para comparar el token del PC con el de Render sin mostrarlo: largo y últimos 6 caracteres."""
    t = _limpiar(t)
    return f"largo {len(t)}, termina en ...{t[-6:]}" if t else "vacío"


def login_microsoft() -> int:
    """python main.py --login-microsoft  · Se corre UNA vez en el PC: el dueño del Excel inicia sesión en la página de
    Microsoft con un código (la contraseña se escribe solo allá) y el programa muestra el valor para MS_REFRESH_TOKEN."""
    tenant = os.getenv("MS_TENANT_ID", "").strip() or input("Id. de directorio (inquilino): ").strip()
    client = os.getenv("MS_CLIENT_ID", "").strip() or input("Id. de aplicación (cliente): ").strip()
    base = f"https://login.microsoftonline.com/{tenant}/oauth2/v2.0"
    r = requests.post(f"{base}/devicecode", data={"client_id": client, "scope": ESCOPOS_DELEGADOS}, timeout=30)
    if r.status_code >= 400:
        print("No se pudo iniciar:", r.text[:400])
        return 1
    d = r.json()
    print("\n" + d.get("message", ""))
    print("(Abra la página, escriba el código y entre con la cuenta dueña del Excel.)\n")
    fin = time.time() + int(d.get("expires_in", 900))
    while time.time() < fin:
        time.sleep(int(d.get("interval", 5)))
        t = requests.post(f"{base}/token", data={"client_id": client, "device_code": d["device_code"],
                                                 "grant_type": "urn:ietf:params:oauth:grant-type:device_code"}, timeout=30)
        j = t.json()
        if t.status_code == 200 and j.get("refresh_token"):
            rt = j["refresh_token"]
            # Prueba inmediata: el token debe servir para renovar el acceso (lo mismo que hará Render)
            p = requests.post(f"{base}/token", data={"client_id": client, "grant_type": "refresh_token",
                                                     "refresh_token": rt, "scope": ESCOPOS_DELEGADOS}, timeout=30)
            if p.status_code != 200:
                print("Microsoft entregó el token pero no permite renovarlo:", p.text[:400])
                return 1
            rt = p.json().get("refresh_token") or rt
            archivo = os.path.abspath("ms_refresh_token.txt")
            with open(archivo, "w") as f:
                f.write(rt)
            print("Listo, el token funciona. Se guardó en:", archivo)
            print("Huella para comparar con Render:", huella(rt))
            print("Cópielo completo a Render como MS_REFRESH_TOKEN y después BORRE ese archivo (no lo suba a git).")
            return 0
        if j.get("error") not in ("authorization_pending", "slow_down"):
            print("No se completó:", j.get("error_description", j)[:400] if isinstance(j.get("error_description"), str) else j)
            return 1
    print("Se acabó el tiempo; vuelva a intentarlo.")
    return 1


class ExcelGraph:
    def __init__(self):
        self.tenant = os.getenv("MS_TENANT_ID", "").strip()
        self.client = os.getenv("MS_CLIENT_ID", "").strip()
        self.secret = os.getenv("MS_CLIENT_SECRET", "").strip()
        self.url = os.getenv("SYNC_APPSHEET_URL", "").strip().split("?")[0]
        self._token, self._exp, self.base, self.sesion = None, 0, None, None

    def configurado(self) -> bool:
        return all([self.tenant, self.client, self.url]) and bool(self.secret or _refresh_token())

    def _tok(self):
        global _RT_VIGENTE
        if self._token and time.time() < self._exp - 60:
            return self._token
        if self.secret:
            datos = {"client_id": self.client, "client_secret": self.secret, "grant_type": "client_credentials",
                     "scope": "https://graph.microsoft.com/.default"}
        else:
            datos = {"client_id": self.client, "grant_type": "refresh_token", "refresh_token": _refresh_token(),
                     "scope": ESCOPOS_DELEGADOS}
        r = requests.post(f"https://login.microsoftonline.com/{self.tenant}/oauth2/v2.0/token", data=datos, timeout=30)
        if r.status_code >= 400:
            raise RuntimeError(f"Microsoft no entregó acceso ({r.status_code}): {r.text[:160]} · token usado: "
                               f"{huella(datos.get('refresh_token', '')) if not self.secret else 'secreto'}. "
                               "Si venció la sesión, repita: python main.py --login-microsoft")
        j = r.json()
        if j.get("refresh_token"):     # Microsoft entrega uno nuevo en cada renovación: se usa el más reciente
            _RT_VIGENTE = j["refresh_token"]
            _guardar_rt(_RT_VIGENTE)
        self._token, self._exp = j["access_token"], time.time() + int(j.get("expires_in", 3600))
        return self._token

    def _h(self):
        h = {"Authorization": f"Bearer {self._tok()}", "Content-Type": "application/json"}
        if self.sesion:
            h["workbook-session-id"] = self.sesion
        return h

    def req(self, metodo, ruta, **kw):
        url = ruta if ruta.startswith("http") else f"{self.base}{ruta}"
        for intento in range(4):
            r = requests.request(metodo, url, headers=self._h(), timeout=60, **kw)
            if r.status_code in (429, 503, 504) and intento < 3:
                time.sleep(int(r.headers.get("Retry-After", "5")))
                continue
            if r.status_code >= 400:
                raise RuntimeError(f"Graph {metodo} {ruta[:80]}: {r.status_code} {r.text[:300]}")
            return r.json() if r.text else {}

    def abrir(self):
        cod = "u!" + base64.urlsafe_b64encode(self.url.encode()).decode().rstrip("=")
        item = self.req("GET", f"{GRAPH}/shares/{cod}/driveItem?$select=id,name,parentReference")
        self.base = f"{GRAPH}/drives/{item['parentReference']['driveId']}/items/{item['id']}/workbook"
        self.sesion = self.req("POST", "/createSession", json={"persistChanges": True}).get("id")
        return item.get("name")

    def cerrar(self):
        try:
            if self.sesion:
                self.req("POST", "/closeSession")
        except Exception:
            pass
        self.sesion = None

    def hojas(self):
        return [w["name"] for w in self.req("GET", "/worksheets?$select=name").get("value", [])]

    def leer(self, hoja):
        r = self.req("GET", f"/worksheets('{hoja}')/usedRange(valuesOnly=false)?$select=address,values")
        return r.get("address", ""), r.get("values") or []

    def tablas(self, hoja):
        return self.req("GET", f"/worksheets('{hoja}')/tables?$select=id,name").get("value", [])

    def escribir(self, hoja, direccion, valores):
        self.req("PATCH", f"/worksheets('{hoja}')/range(address='{direccion}')", json={"values": valores})

    def escribir_revision(self, filas):
        """Pestaña «Revision sync WMS»: solo informa (AppSheet no la usa). Se reescribe en cada vuelta en modo prueba."""
        if HOJA_REVISION not in self.hojas():
            self.req("POST", "/worksheets/add", json={"name": HOJA_REVISION})
        self.req("POST", f"/worksheets('{HOJA_REVISION}')/range(address='A1:I20000')/clear", json={"applyTo": "Contents"})
        self.escribir(HOJA_REVISION, f"A1:I{len(filas)}", filas)

    def agregar_filas_tabla(self, tabla_id, valores):
        self.req("POST", f"/tables('{tabla_id}')/rows/add", json={"values": valores})


# ---------------------------------------------------------------------------------------------------------------
# Sincronización
# ---------------------------------------------------------------------------------------------------------------
def _buscar_sku(info_m: dict, sku_excel: str, por_numero: bool, marcas: list):
    s = str(sku_excel or "").strip().upper()
    if s in info_m:
        return s
    if por_numero:   # Feral: la planilla usa otro prefijo (DAFC136586 ↔ FEWTD136586): se cruza por el número
        num = re.sub(r"\D", "", s)[-6:]
        cands = [k for k, v in info_m.items() if v.get("marca") in marcas and re.sub(r"\D", "", k)[-6:] == num and num]
        if len(cands) == 1:
            return cands[0]
    return None


def sincronizar(cliente, escribir: bool = False, log=print) -> dict:
    gx = ExcelGraph()
    if not gx.configurado():
        log("[SYNC APPSHEET] Falta configurar MS_TENANT_ID, MS_CLIENT_ID, MS_REFRESH_TOKEN y SYNC_APPSHEET_URL.")
        return {"ok": False, "motivo": "sin configurar"}
    info_m = leer_maestra(cliente)
    if len(info_m) < 50:      # sin permisos o Supabase caído: no se toca el Excel
        log(f"[SYNC APPSHEET] La maestra vino con {len(info_m)} SKU; no se sincroniza esta vez.")
        return {"ok": False, "motivo": "maestra vacía"}
    resumen = {"ok": True, "modo": "escribir" if escribir else "prueba", "hojas": {}}
    nombre = gx.abrir()
    revision = [["Pestaña", "Fila", "SKU Excel", "SKU WMS", "Columna", "Encabezado", "Valor hoy en Excel",
                 "Valor que pondría el WMS", "Tipo"]]
    try:
        existentes = gx.hojas()
        hoy = datetime.now().strftime("%d-%m-%Y %H:%M")
        for hoja, cfg in PESTANAS.items():
            if hoja not in existentes:
                log(f"[SYNC APPSHEET] {nombre}: no existe la pestaña {hoja}")
                continue
            direccion, valores = gx.leer(hoja)
            if not valores:
                continue
            enc = [_norm(x) for x in valores[0]]
            # Verificación de columnas: la palabra esperada debe estar en el encabezado
            cols_ok, cols_mal = {}, []
            for letra, (campo, um, palabra) in cfg["cols"].items():
                i = _col_idx(letra)
                if i < len(enc) and palabra in enc[i]:
                    cols_ok[i] = (campo, um)
                else:
                    cols_mal.append(f"{letra}={enc[i] if i < len(enc) else '(no existe)'}")
            if "sku" not in (enc[1] if len(enc) > 1 else ""):
                log(f"[SYNC APPSHEET] {hoja}: la columna B no es SKU; no se toca la pestaña")
                continue
            cambios, celdas, sin_match = [], 0, []
            vistos = set()
            for r, fila in enumerate(valores[1:], start=2):
                sku_x = fila[1] if len(fila) > 1 else ""
                if not str(sku_x or "").strip():
                    continue
                sku = _buscar_sku(info_m, sku_x, cfg.get("sku_por_numero", False), cfg["marcas"])
                if not sku:
                    sin_match.append(str(sku_x))
                    continue
                vistos.add(sku)
                nueva = list(fila)
                cambio = False
                for i, (campo, um) in cols_ok.items():
                    v = valor_wms(info_m[sku], campo, um)
                    if v is None:
                        continue     # Supabase no tiene el dato: se deja el del Excel
                    actual = fila[i] if i < len(fila) else ""
                    if str(actual).strip().upper() == "S/STOCK":
                        continue     # marca manual de la planilla
                    if not iguales(campo, v, actual):
                        nueva[i] = texto_para_celda(campo, v, actual)
                        cambio = True
                        celdas += 1
                        revision.append([hoja, r, str(sku_x), sku, _letra(i), str(valores[0][i]),
                                         "(vacío)" if actual in (None, "") else "'" + _codigo_txt(actual) if campo == "codigo" else str(actual),
                                         "'" + str(nueva[i]).lstrip("'"),
                                         "vacío → dato" if actual in (None, "") else "cambia"])
                if cambio:
                    cambios.append((r, nueva))
            # SKU de la marca que no están en la pestaña
            nuevos = sorted(k for k, v in info_m.items() if v.get("marca") in cfg["marcas"] and k not in vistos
                            and v.get("UNIDAD"))
            ancho = len(valores[0])
            filas_nuevas = []
            ult_ubic = 0
            for fila in valores[1:]:
                n = _num(fila[0]) if fila else None
                if n is not None:
                    ult_ubic = max(ult_ubic, int(n))
            for k in nuevos:
                f = [""] * ancho
                ult_ubic += 1
                f[0] = f"{ult_ubic:02d}"
                f[1] = k
                for i, (campo, um) in cols_ok.items():
                    v = valor_wms(info_m[k], campo, um)
                    if v is not None:
                        f[i] = texto_para_celda(campo, v, "")
                for letra, que in cfg.get("nuevas", {}).items():
                    i = _col_idx(letra)
                    if i < ancho and que == "fecha":
                        f[i] = hoy
                filas_nuevas.append(f)
                revision.append([hoja, "(al final)", "", k, "", "", "", info_m[k].get("nombre") or "", "SKU nuevo"])
            resumen["hojas"][hoja] = {"filas_cambiadas": len(cambios), "celdas": celdas, "skus_nuevos": [x[1] for x in filas_nuevas],
                                      "sin_cruce": sin_match[:30], "columnas_no_verificadas": cols_mal}
            log(f"[SYNC APPSHEET] {hoja}: {len(cambios)} fila(s) / {celdas} celda(s) a actualizar, {len(filas_nuevas)} SKU nuevo(s), "
                f"{len(sin_match)} SKU sin cruce" + (f", columnas no verificadas: {', '.join(cols_mal)}" if cols_mal else ""))
            if not escribir:
                for r, nueva in cambios[:5]:
                    prev = valores[r - 1]
                    log(f"    fila {r}: {nueva[1]} → " + ", ".join(
                        f"{_letra(i)}: {prev[i] if i < len(prev) else ''!r} → {nueva[i]!r}"
                        for i in sorted(cols_ok) if i < len(nueva) and nueva[i] != (prev[i] if i < len(prev) else None)))
                continue
            ult_col = _letra(ancho - 1)
            for r, nueva in cambios:
                # Solo las celdas que cambian (no se reescriben fórmulas ni el resto de la fila)
                previa = valores[r - 1]
                for i in sorted(cols_ok):
                    if i < len(nueva) and nueva[i] != (previa[i] if i < len(previa) else None):
                        gx.escribir(hoja, f"{_letra(i)}{r}", [[nueva[i]]])
            if filas_nuevas:
                tablas = gx.tablas(hoja)
                if tablas:
                    gx.agregar_filas_tabla(tablas[0]["id"], filas_nuevas)
                else:
                    ini = len(valores) + 1
                    gx.escribir(hoja, f"A{ini}:{ult_col}{ini + len(filas_nuevas) - 1}", filas_nuevas)
        if not escribir:
            try:
                gx.escribir_revision(revision)
                log(f"[SYNC APPSHEET] Detalle de {len(revision) - 1} cambio(s) en la pestaña «{HOJA_REVISION}» del Excel")
            except Exception as ex:
                log(f"[SYNC APPSHEET] No se pudo escribir la pestaña de revisión: {ex}")
    finally:
        gx.cerrar()
    return resumen


_hilo = None


class _SesionPropia:
    """Modo SESION (llave pública): el hilo abre su propia sesión del WMS en cada vuelta y la cierra al terminar,
    sin mezclarse con las sesiones de las personas conectadas."""

    def __enter__(self):
        import dependencias as d
        from supabase import create_client
        self.c = None
        if d.MODO_CONEXION_PC != "SESION":
            return d._cliente_base
        usuario = os.getenv("SYNC_APPSHEET_USUARIO", "").strip().upper()
        clave = os.getenv("SYNC_APPSHEET_CLAVE", "").strip()
        if not usuario or not clave:
            raise RuntimeError("Render usa la llave pública: defina SYNC_APPSHEET_USUARIO y SYNC_APPSHEET_CLAVE")
        self.c = create_client(d.SUPABASE_URL, d.SUPABASE_KEY)
        self.c.auth.sign_in_anonymously()
        r = self.c.rpc("wms_iniciar_sesion_pc", {"p_usuario": usuario, "p_password": clave,
                                                 "p_equipo": "SERVIDOR · SYNC APPSHEET"}).execute()
        if not isinstance(r.data, dict) or r.data.get("error"):
            raise RuntimeError("Usuario o clave de SYNC_APPSHEET incorrectos")
        return self.c

    def __exit__(self, *a):
        if self.c is not None:
            for f in (lambda: self.c.rpc("wms_cerrar_sesion", {}).execute(), lambda: self.c.auth.sign_out()):
                try:
                    f()
                except Exception:
                    pass
        return False


def ejecutar_una_vez(escribir=None) -> dict:
    if escribir is None:
        escribir = os.getenv("SYNC_APPSHEET_MODO", "prueba").strip().lower() == "escribir"
    with _SesionPropia() as cliente:
        return sincronizar(cliente, escribir=escribir)


def iniciar_en_segundo_plano():
    """Lo llama el servidor al arrancar. Sin la configuración de Microsoft no hace nada."""
    global _hilo
    if _hilo is not None or not ExcelGraph().configurado():
        if not ExcelGraph().configurado():
            print("[SYNC APPSHEET] Sin configurar (MS_TENANT_ID / MS_CLIENT_ID / MS_REFRESH_TOKEN / SYNC_APPSHEET_URL): no se sincroniza.")
        return
    minutos = max(5, int(os.getenv("SYNC_APPSHEET_MINUTOS", "15") or 15))
    escribir = os.getenv("SYNC_APPSHEET_MODO", "prueba").strip().lower() == "escribir"

    def bucle():
        time.sleep(60)   # que el servidor termine de arrancar
        while True:
            try:
                r = ejecutar_una_vez(escribir)
                print(f"[SYNC APPSHEET] {datetime.now():%d-%m %H:%M} listo ({r.get('modo')})", flush=True)
            except Exception as ex:
                print(f"[SYNC APPSHEET] Error: {ex}", flush=True)
            time.sleep(minutos * 60)

    _hilo = threading.Thread(target=bucle, daemon=True, name="sync_appsheet")
    _hilo.start()
    print(f"[SYNC APPSHEET] Activo cada {minutos} min, modo {'escribir' if escribir else 'prueba (solo informa)'}"
          + ("" if os.getenv("MS_CLIENT_SECRET") else f" · MS_REFRESH_TOKEN: {huella(_refresh_token())}"), flush=True)
