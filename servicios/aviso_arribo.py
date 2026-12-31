"""
LUDIPEK WMS · Lector del «Aviso de arribo» (correo .msg de Outlook con el BL, la factura y el packing list en PDF).

De ahí sale lo que el WMS necesita antes de que llegue el contenedor (Llegadas › Próximos arribos):
  PO, número SA (invoice / PL), HBL, ETA al puerto, nave, puerto, almacén y los contenedores del BL.
No usa librerías externas para el .msg (formato OLE de Outlook, leído aquí mismo). El texto de los PDF se lee con
pypdf si está instalado; si no, se usa solo el asunto y el cuerpo del correo.
"""
import io
import re
import struct
from datetime import date, timedelta

try:
    from pypdf import PdfReader
    PDF_OK = True
except Exception:          # sin pypdf: se sigue con el asunto y el cuerpo
    PdfReader = None
    PDF_OK = False

_FIN = 0xFFFFFFFA


class _Ole:
    """Lector mínimo de archivos OLE (Compound File Binary), el formato del .msg de Outlook."""

    def __init__(self, datos: bytes):
        d = self.d = datos
        if d[:8] != bytes.fromhex("D0CF11E0A1B11AE1"):
            raise ValueError("no es un correo .msg de Outlook")
        self.ss = 1 << struct.unpack_from("<H", d, 30)[0]
        self.mss = 1 << struct.unpack_from("<H", d, 32)[0]
        n_fat = struct.unpack_from("<I", d, 44)[0]
        dir0 = struct.unpack_from("<I", d, 48)[0]
        self.corte = struct.unpack_from("<I", d, 56)[0]
        mini0, n_mini = struct.unpack_from("<II", d, 60)
        difat0, n_difat = struct.unpack_from("<II", d, 68)
        difat = list(struct.unpack_from("<109I", d, 76))
        sec = difat0
        for _ in range(n_difat):
            v = struct.unpack_from("<%dI" % (self.ss // 4), d, self._off(sec))
            difat += v[:-1]
            sec = v[-1]
        self.fat = []
        for x in difat[:n_fat]:
            self.fat += struct.unpack_from("<%dI" % (self.ss // 4), d, self._off(x))
        dirs = self._cadena(dir0)
        self.ents = []
        for i in range(len(dirs) // 128):
            e = dirs[i * 128:(i + 1) * 128]
            nl = struct.unpack_from("<H", e, 64)[0]
            izq, der, hijo = struct.unpack_from("<III", e, 68)
            ini, tam = struct.unpack_from("<IQ", e, 116)
            self.ents.append({"nombre": e[:max(nl - 2, 0)].decode("utf-16-le", "ignore"), "tipo": e[66],
                              "izq": izq, "der": der, "hijo": hijo, "ini": ini, "tam": tam})
        raiz = self.ents[0]
        self.mini = self._cadena(raiz["ini"])[:raiz["tam"]]
        m = self._cadena(mini0) if n_mini else b""
        self.minifat = list(struct.unpack_from("<%dI" % (len(m) // 4), m)) if m else []

    def _off(self, sec):
        return (sec + 1) * self.ss

    def _cadena(self, sec):
        out, n = bytearray(), 0
        while sec < _FIN and n < 2_000_000 and sec < len(self.fat) + 1:
            out += self.d[self._off(sec):self._off(sec) + self.ss]
            sec = self.fat[sec] if sec < len(self.fat) else _FIN
            n += 1
        return bytes(out)

    def leer(self, e):
        if e["tam"] < self.corte and e["tipo"] == 2:
            out, sec, n = bytearray(), e["ini"], 0
            while sec < _FIN and sec < len(self.minifat) and n < 2_000_000:
                out += self.mini[sec * self.mss:(sec + 1) * self.mss]
                sec = self.minifat[sec]
                n += 1
            return bytes(out[:e["tam"]])
        return self._cadena(e["ini"])[:e["tam"]]

    def hijos(self, idx):
        res, pila, vistos = [], [self.ents[idx]["hijo"]], set()
        while pila:
            i = pila.pop()
            if i == 0xFFFFFFFF or i in vistos or i >= len(self.ents):
                continue
            vistos.add(i)
            e = self.ents[i]
            res.append(i)
            pila += [e["izq"], e["der"]]
        return res

    def buscar(self, idx, nombre):
        for i in self.hijos(idx):
            if self.ents[i]["nombre"].upper() == nombre.upper():
                return i
        return None

    def texto(self, idx, etiqueta):
        i = self.buscar(idx, "__substg1.0_" + etiqueta)
        return self.leer(self.ents[i]).decode("utf-16-le", "ignore") if i is not None else None

    def binario(self, idx, etiqueta):
        i = self.buscar(idx, "__substg1.0_" + etiqueta)
        return self.leer(self.ents[i]) if i is not None else None


def leer_msg(datos: bytes) -> dict:
    """{'asunto', 'de', 'cuerpo', 'adjuntos': [(nombre, bytes)]} de un correo .msg."""
    ole = _Ole(datos)
    cuerpo = ole.texto(0, "1000001F") or ""
    if not cuerpo.strip():           # correo solo en HTML
        html = ole.binario(0, "10130102") or b""
        cuerpo = re.sub(r"<[^>]+>", " ", html.decode("utf-8", "ignore"))
        cuerpo = re.sub(r"&nbsp;", " ", cuerpo)
    adjuntos = []
    for i in ole.hijos(0):
        if not ole.ents[i]["nombre"].startswith("__attach"):
            continue
        nombre = ole.texto(i, "3707001F") or ole.texto(i, "3704001F") or ole.ents[i]["nombre"]
        datos_adj = ole.binario(i, "37010102")
        if datos_adj:
            adjuntos.append((nombre.strip(), datos_adj))
    return {"asunto": ole.texto(0, "0037001F") or "", "de": ole.texto(0, "0C1A001F") or "", "cuerpo": cuerpo,
            "adjuntos": adjuntos}


def texto_pdf(datos: bytes) -> str:
    if not PDF_OK:
        return ""
    try:
        return "\n".join((p.extract_text() or "") for p in PdfReader(io.BytesIO(datos)).pages[:20])
    except Exception:
        return ""


def _digito_ok(cont: str) -> bool:
    """Dígito de control ISO 6346 de un contenedor (4 letras + 7 números)."""
    if not re.fullmatch(r"[A-Z]{4}\d{7}", cont or ""):
        return False
    valores, v = {}, 10
    for letra in "ABCDEFGHIJKLMNOPQRSTUVWXYZ":
        if v % 11 == 0:
            v += 1
        valores[letra] = v
        v += 1
    total = sum((valores[c] if c.isalpha() else int(c)) * (2 ** i) for i, c in enumerate(cont[:10]))
    return (total % 11) % 10 == int(cont[10])


def _fecha(txt: str):
    m = re.search(r"(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{2,4})", txt or "")
    if not m:
        return None
    a = int(m.group(3))
    a += 2000 if a < 100 else 0
    try:
        return date(a, int(m.group(2)), int(m.group(1)))
    except ValueError:
        return None


def analizar_aviso(asunto: str, cuerpo: str, textos_pdf: list) -> dict:
    """Datos del arribo desde el asunto, el cuerpo y el texto de los PDF (lo del asunto manda)."""
    asunto = re.sub(r"^\s*((RV|RE|FW|FWD|TR)\s*:\s*)+", "", asunto or "", flags=re.I).strip()
    todo_pdf = "\n".join(textos_pdf or [])
    fuentes = [asunto, cuerpo or "", todo_pdf]

    def primero(patron, flags=re.I):
        for f in fuentes:
            m = re.search(patron, f, flags)
            if m:
                return m
        return None

    m_po = primero(r"\bPO\s*-?\s*(\d{2,7})\b")
    m_sa = primero(r"\b(SA\d{6,})\b")
    m_hbl = primero(r"\bHBL\s*:?\s*(\d{6,})") or primero(r"B/L\s*NUMBER\D{0,40}?(\d{6,})") or primero(r"BL Number:\s*(\d{6,})")
    m_eta = re.search(r"\bETA\b\s*:?\s*(\d{1,2}[/\-.]\d{1,2}[/\-.]\d{2,4})", cuerpo or "", re.I)
    m_nave = re.search(r"\b(?:MN|M/N|NAVE|VESSEL)\s*:\s*([^\r\n]+)", cuerpo or "", re.I)
    m_puerto = re.search(r"\bPUERTO\s*:\s*([^\r\n]+)", cuerpo or "", re.I)
    m_alm = re.search(r"\bALMAC[EÉ]N(?:\s+MANIFIESTO)?\s*:\s*([^\r\n]+)", cuerpo or "", re.I)
    m_eq = re.search(r"\b(\d{1,2})\s*X\s*(20|40|45)\s*(HC|HQ|DV|GP|ST|RF|NOR)?\b", asunto, re.I)
    # contenedores: del BL (y de cualquier parte del correo), sin repetir, en el orden en que aparecen
    conts = []
    for f in [todo_pdf, cuerpo or "", asunto]:
        for c in re.findall(r"\b([A-Z]{4})\s?(\d{7})\b", f):
            cn = c[0] + c[1]
            if cn not in conts:
                conts.append(cn)
    m_plt = re.search(r"\b(\d{1,4})\s*PLT\b", todo_pdf)
    desc = ""
    if m_po:
        resto = asunto[asunto.upper().find(m_po.group(0).upper()) + len(m_po.group(0)):] if m_po.group(0).upper() in asunto.upper() else ""
        desc = re.sub(r"\s+", " ", resto.replace("|", " ")).strip(" -·")
    eta = _fecha(m_eta.group(1)) if m_eta else None
    return {
        "po": f"PO{m_po.group(1)}" if m_po else "",
        "sa": m_sa.group(1).upper() if m_sa else "",
        "hbl": m_hbl.group(1) if m_hbl else "",
        "eta_puerto": eta.isoformat() if eta else "",
        "nave": m_nave.group(1).strip() if m_nave else "",
        "puerto": m_puerto.group(1).strip() if m_puerto else "",
        "almacen": m_alm.group(1).strip() if m_alm else "",
        "equipos": f"{m_eq.group(1)}x{m_eq.group(2)}{(m_eq.group(3) or '').upper()}" if m_eq else "",
        "contenedores": [{"contenedor": c, "digito_ok": _digito_ok(c)} for c in conts],
        "pallets": int(m_plt.group(1)) if m_plt else None,
        "descripcion": desc,
    }


def leer_aviso(nombre: str, datos: bytes) -> dict:
    """Lee un .msg (con sus PDF adjuntos) o un PDF suelto y devuelve el análisis + qué se leyó."""
    textos, leidos, asunto, cuerpo = [], [], "", ""
    if nombre.lower().endswith(".msg"):
        msg = leer_msg(datos)
        asunto, cuerpo = msg["asunto"], msg["cuerpo"]
        for n, b in msg["adjuntos"]:
            if n.lower().endswith(".pdf"):
                t = texto_pdf(b)
                textos.append(t)
                leidos.append(n + ("" if t.strip() else " (sin texto)"))
    elif nombre.lower().endswith(".pdf"):
        t = texto_pdf(datos)
        textos.append(t)
        leidos.append(nombre + ("" if t.strip() else " (sin texto)"))
    else:
        raise ValueError("use el correo .msg (arrástrelo desde Outlook al escritorio) o un PDF del aviso")
    res = analizar_aviso(asunto, cuerpo, textos)
    res.update({"asunto": asunto, "pdf_leidos": leidos, "pdf_ok": PDF_OK})
    return res


def ventana_cd(eta_puerto: str, dias_desde: int = 2, dias_hasta: int = 7):
    """Llegada estimada al CD desde la ETA del puerto (liberación, retiro y traslado)."""
    try:
        d = date.fromisoformat(eta_puerto)
    except (TypeError, ValueError):
        return None
    return d + timedelta(days=dias_desde), d + timedelta(days=dias_hasta)
