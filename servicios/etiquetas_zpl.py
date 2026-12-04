"""
Etiquetas en ZPL para las Zebra del CD (ZT231, 203 dpi = 8 puntos por mm).

Se mandan crudas a la impresora (cola de impresión + agente del PC de packing, script 86):
sin PDF, sin driver y sin cuadro de impresión.
"""
from __future__ import annotations

import re
from datetime import datetime

try:
    from zoneinfo import ZoneInfo
    _TZ = ZoneInfo("America/Santiago")
except Exception:  # pragma: no cover
    _TZ = None

# Rollo 10 x 15 cm de la ZT231 (Anch. etiq. 799 puntos, Long. etiq. 1209 puntos)
ANCHO = 799
LARGO = 1209


def _txt(valor, largo: int = 60) -> str:
    """Texto seguro para ^FD: sin ^ ni ~ (comandos ZPL), sin saltos, en mayúsculas."""
    s = re.sub(r"[\^~\\]", " ", str(valor if valor is not None else ""))
    s = re.sub(r"\s+", " ", s).strip().upper()
    return s[:largo]


def _alto_que_cabe(texto: str, ancho: int, alturas: tuple, factor: float = 0.56) -> int:
    """Mayor alto de letra (A0) que deja el texto en una línea dentro de 'ancho' puntos."""
    n = max(1, len(texto))
    for h in alturas:
        if n * h * 0.88 * factor <= ancho:
            return h
    return alturas[-1]


def _fecha_chile() -> str:
    ahora = datetime.now(_TZ) if _TZ else datetime.now()
    return ahora.strftime("%d-%m-%Y %H:%M")


def zpl_packing_bultos(lpn: str, numero_ov: str, cliente: str, comuna: str,
                       tipo_empaque: str = "BULTO", total_bultos: int = 1, fecha: str | None = None) -> str:
    """Mismo contenido que la etiqueta PDF 15x10 de packing: una por bulto/pallet, LPN correlativo y QR."""
    lpn_base = _txt(str(lpn or "S/LPN").split(" (")[0], 40) or "S/LPN"
    ov = _txt(numero_ov or "S/OV", 30) or "S/OV"
    cli = _txt(cliente or "SIN CLIENTE", 70) or "SIN CLIENTE"
    com = _txt(comuna or "POR CONFIRMAR", 32) or "POR CONFIRMAR"
    tipo = _txt(tipo_empaque or "BULTO", 12) or "BULTO"
    total = max(1, min(int(total_bultos or 1), 200))
    fecha = _txt(fecha or _fecha_chile(), 20)
    ov_txt = ov if ov.startswith(("OV", "OT")) else f"OV {ov}"

    partes = []
    for n in range(1, total + 1):
        lpn_b = f"{lpn_base}-B{n}" if total > 1 else lpn_base
        qr = f"{lpn_b}|OV:{ov}|{tipo}:{n}/{total}"
        h_lpn = _alto_que_cabe(lpn_b, 739, (72, 62, 54, 46, 40))
        h_ov = _alto_que_cabe(ov_txt, 700, (100, 88, 76, 64))
        h_cli = 52 if len(cli) <= 24 else 42
        h_com = _alto_que_cabe(com, 707, (64, 56, 48, 40))
        pie = f"{tipo} {n} DE {total}"
        h_pie = _alto_que_cabe(pie, 690, (112, 100, 88, 76))
        partes.append("\n".join([
            "^XA", "^CI28", f"^PW{ANCHO}", f"^LL{LARGO}", "^LH0,0", "^PON", "^MMT",
            "^FO10,10^GB779,1189,4^FS",
            # 1. LPN del bulto + fecha de packing
            f"^FO30,30^A0N,{h_lpn},{int(h_lpn * .88)}^FB739,1,0,L^FD{lpn_b}^FS",
            f"^FO30,118^A0N,28,26^FDFECHA PACKING: {fecha}^FS",
            "^FO10,160^GB779,0,3^FS",
            # 2. OV en grande
            "^FO30,180^GB739,130,3^FS",
            f"^FO30,{245 - h_ov // 2 + 6}^A0N,{h_ov},{int(h_ov * .88)}^FB739,1,0,C^FD{ov_txt}^FS",
            # 3. Cliente
            "^FO30,328^GB739,174,3^FS",
            "^FO48,342^A0N,26,24^FDCLIENTE / DESTINO:^FS",
            f"^FO48,382^A0N,{h_cli},{int(h_cli * .88)}^FB703,2,4,L^FD{cli}^FS",
            # 4. Comuna
            "^FO30,520^GB739,132,3^FS",
            "^FO48,534^A0N,26,24^FDCOMUNA DE DESPACHO:^FS",
            f"^FO48,572^A0N,{h_com},{int(h_com * .88)}^FB703,1,0,L^FD{com}^FS",
            # 5. QR (LPN | OV | bulto n/N), centrado
            f"^FO264,676^BQN,2,9^FDMA,{qr}^FS",
            # 6. Bulto / pallet n de N, blanco sobre negro
            "^FO24,975^GB751,210,210^FS",
            f"^FO24,{1080 - h_pie // 2 + 8}^A0N,{h_pie},{int(h_pie * .88)}^FB751,1,0,C^FR^FD{pie}^FS",
            "^PQ1,0,1,Y",
            "^XZ",
        ]))
    return "\n".join(partes) + "\n"


def zpl_prueba(estacion: str = "") -> str:
    """Etiqueta corta para probar que el agente y la impresora responden."""
    return "\n".join([
        "^XA", "^CI28", f"^PW{ANCHO}", f"^LL{LARGO}", "^LH0,0",
        "^FO10,10^GB779,1189,4^FS",
        "^FO30,60^A0N,80,70^FB739,1,0,C^FDLUDIPEK WMS^FS",
        "^FO30,180^A0N,48,42^FB739,1,0,C^FDPRUEBA DE IMPRESIÓN^FS",
        f"^FO30,260^A0N,40,36^FB739,1,0,C^FD{_txt(estacion, 30)}^FS",
        f"^FO30,320^A0N,34,30^FB739,1,0,C^FD{_fecha_chile()}^FS",
        "^FO264,420^BQN,2,9^FDMA,LUDIPEK-PRUEBA^FS",
        "^XZ",
    ]) + "\n"
