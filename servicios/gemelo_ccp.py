"""Gemelo digital de la Bodega Concepción: plano de planta.

Concepción no tiene racks: guarda en piso. Este plano reproduce el layout de la bodega
(LAYOUT_BODEGA_CCP_03_11_26) con las ubicaciones del WMS:
  · Posiciones de piso A-01 … M-04 (letras A a M, sin L; columnas 1 a 4).
  · Columnas del playón 05 … 15 (una ubicación por columna, de fondo).
  · Zonas: Bodega fecha corta (ZONA-FECHA-CORTA), Bodega mermas (ZONA-MERMA),
    Bodega mermas a litter (ZONA-MERMA-LITTER) y áreas de apoyo sin ubicación (Gigwi, 6882, Pesa…).
Página HTML autónoma (sin internet): zoom, mover, buscar SKU / LPN / ubicación, detalle por posición
e imprimir. Si hay stock lo muestra; si no, queda el armazón con cada posición libre.
"""
import json
from datetime import datetime


def generar_html_layout_ccp(bodega: str, ubicaciones: list, stock: list, anden: list) -> str:
    """ubicaciones: códigos de bodega_ubicaciones. stock: ítems ubicados. anden: LPN sin ubicar."""
    datos = {
        "bodega": "Bodega Concepción" if "CONCEP" in str(bodega or "").upper() else str(bodega or ""),
        "generado": datetime.now().strftime("%d-%m-%Y %H:%M"),
        "ubicaciones": sorted({str(u or "").strip().upper() for u in ubicaciones if u}),
        "stock": [
            {
                "u": str(x.get("ubicacion") or "").strip().upper(),
                "lpn": str(x.get("lpn") or ""),
                "sku": str(x.get("sku") or ""),
                "d": str(x.get("descripcion") or "")[:70],
                "un": int(x.get("unidades") or 0),
                "cj": int(x.get("cajas") or 0),
                "lote": str(x.get("lote") or "S/L"),
                "v": str(x.get("vencimiento") or "S/F"),
            }
            for x in stock
        ],
        "anden": [
            {"lpn": str(x.get("lpn") or ""), "sku": str(x.get("sku") or ""), "un": int(x.get("unidades") or 0),
             "d": str(x.get("descripcion") or "")[:70]}
            for x in anden
        ],
    }
    return PLANTILLA.replace("__DATOS__", json.dumps(datos, ensure_ascii=False).replace("</", "<\\/"))


PLANTILLA = r"""<!doctype html>
<html lang="es">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Layout Bodega Concepción · LUDIPEK WMS</title>
<style>
  :root { --bg:#eef1f4; --papel:#ffffff; --tinta:#1f2937; --t2:#5b6676; --t3:#8a94a3; --borde:#d5dbe3;
          --linea:#334155; --acento:#0f766e; --acento2:#ccfbf1; --busca:#f59e0b; }
  * { box-sizing:border-box; }
  html,body { margin:0; height:100%; background:var(--bg); color:var(--tinta);
              font:13px/1.4 "Segoe UI",Roboto,Arial,sans-serif; overflow:hidden; }
  header { position:fixed; top:0; left:0; right:0; height:60px; background:var(--papel); border-bottom:1px solid var(--borde);
           display:flex; align-items:center; justify-content:space-between; padding:0 18px; gap:12px; z-index:3; }
  header h1 { font-size:17px; margin:0; font-weight:700; }
  header .sub { color:var(--t2); font-size:12px; }
  .grupo { display:flex; gap:6px; align-items:center; flex-wrap:wrap; }
  button { background:var(--papel); color:var(--tinta); border:1px solid var(--borde); border-radius:8px; padding:6px 11px;
           font:inherit; font-size:12px; cursor:pointer; }
  button:hover { border-color:var(--acento); color:var(--acento); }
  #plano { position:fixed; top:60px; left:0; right:330px; bottom:0; }
  #plano svg { width:100%; height:100%; display:block; cursor:grab; user-select:none; }
  #plano svg.arrastrando { cursor:grabbing; }
  #vista3d { position:fixed; top:60px; left:0; right:330px; bottom:0; }
  #cv { width:100%; height:100%; display:block; cursor:grab; touch-action:none; }
  #cv.arrastrando { cursor:grabbing; }
  .seg { display:inline-flex; border:1px solid var(--borde); border-radius:9px; overflow:hidden; }
  .seg button { border:none; border-radius:0; border-right:1px solid var(--borde); }
  .seg button:last-child { border-right:none; }
  button.on, .chip.on { background:var(--acento2); color:#115e59; border-color:var(--acento); }
  .chip { border:1px solid var(--borde); border-radius:8px; padding:5px 10px; font-size:12px; cursor:pointer; display:inline-block; }
  #ayuda3d { position:absolute; left:14px; bottom:12px; background:rgba(255,255,255,.9); border:1px solid var(--borde); border-radius:8px;
             padding:6px 10px; font-size:11.5px; color:var(--t2); }
  .solo3d, .solo2d { display:none; }
  body.v3d .solo3d, body.v2d .solo2d { display:inline-flex; }
  body.v3d aside .solo3d, body.v2d aside .solo2d { display:block; }
  body.v3d #plano, body.v2d #vista3d { display:none; }
  aside { position:fixed; top:60px; right:0; width:330px; bottom:0; background:var(--papel); border-left:1px solid var(--borde);
          overflow:auto; padding:16px; z-index:2; }
  aside h2 { font-size:11px; text-transform:uppercase; letter-spacing:.8px; color:var(--t3); margin:18px 0 8px; font-weight:600; }
  aside h2:first-child { margin-top:0; }
  .kpis { display:grid; grid-template-columns:1fr 1fr; gap:8px; }
  .kpi { border:1px solid var(--borde); border-radius:10px; padding:8px 10px; }
  .kpi b { display:block; font-size:19px; font-weight:700; }
  .kpi span { color:var(--t2); font-size:11px; }
  input { width:100%; background:#f8fafc; color:var(--tinta); border:1px solid var(--borde); border-radius:8px;
          padding:8px 10px; font:inherit; }
  input:focus { outline:none; border-color:var(--acento); }
  #resultados { margin-top:6px; color:var(--t2); font-size:12px; }
  #resultados div, .lista div { padding:4px 6px; border-radius:6px; cursor:pointer; }
  #resultados div:hover, .lista div:hover { background:#f1f5f9; }
  .ley { display:flex; align-items:center; gap:8px; margin:5px 0; color:var(--t2); font-size:12px; }
  .ley i { width:22px; height:14px; border-radius:3px; border:1.5px solid var(--linea); display:inline-block; flex:none; }
  #detalle { border:1px solid var(--borde); border-radius:10px; padding:12px; display:none; }
  #detalle h3 { margin:0; font-size:17px; }
  #detalle .tipo { color:var(--t2); font-size:12px; margin-bottom:6px; }
  #detalle .item { border-top:1px solid var(--borde); padding:8px 0; }
  #detalle .fila { display:flex; justify-content:space-between; gap:10px; font-size:12px; }
  #detalle .fila span:first-child { color:var(--t2); }
  .vacio { color:var(--t3); font-size:12px; }
  .aviso { background:#fff7ed; border:1px solid #fed7aa; color:#9a3412; border-radius:8px; padding:8px 10px; font-size:12px; }
  #tip { position:fixed; pointer-events:none; background:rgba(17,24,39,.94); color:#f8fafc; border-radius:8px; padding:7px 10px;
         font-size:12px; display:none; max-width:280px; z-index:5; }
  .x { float:right; cursor:pointer; color:var(--t3); }
  svg text { font-family:"Segoe UI",Roboto,Arial,sans-serif; }
  @media (max-width: 900px) { #plano, #vista3d { right:0; bottom:42%; } aside { top:auto; height:42%; width:auto; left:0; border-left:none; border-top:1px solid var(--borde); } }
  @media print {
    @page { size: A4 landscape; margin: 8mm; }
    html,body { background:#fff; overflow:visible; height:auto; }
    header { position:static; border:none; height:auto; padding:0 0 6px; }
    header .grupo, aside, #tip, #vista3d { display:none !important; }
    body #plano { display:block !important; }
    #plano { position:static; width:100%; height:180mm; }
  }
</style>
</head>
<body class="v3d">
<header>
  <div><h1>Layout · <span id="bod"></span></h1><div class="sub" id="gen"></div></div>
  <div class="grupo">
    <span class="seg"><button data-v="3d" class="on">Vista 3D</button><button data-v="2d">Plano 2D</button></span>
    <span class="seg solo3d"><button data-cam="iso" class="on">Perspectiva</button><button data-cam="planta">Desde arriba</button><button data-cam="frente">Frente</button></span>
    <span class="solo2d" style="gap:6px"><button id="zmas" title="Acercar">＋</button><button id="zmenos" title="Alejar">－</button></span>
    <button id="ajustar">Centrar</button>
    <button id="imprimir">Imprimir plano</button>
  </div>
</header>
<div id="plano"><svg id="svg" xmlns="http://www.w3.org/2000/svg"></svg></div>
<div id="vista3d"><canvas id="cv"></canvas><div id="ayuda3d">Arrastre: girar · Clic derecho o Shift + arrastre: mover · Rueda: zoom · Clic: detalle</div></div>
<aside>
  <h2>Resumen</h2>
  <div class="kpis">
    <div class="kpi"><b id="k_piso">–</b><span>Posiciones de piso ocupadas</span></div>
    <div class="kpi"><b id="k_col">–</b><span>Columnas del playón con stock</span></div>
    <div class="kpi"><b id="k_lpn">–</b><span>LPN ubicados</span></div>
    <div class="kpi"><b id="k_and">–</b><span>LPN en andén (sin ubicar)</span></div>
  </div>
  <div id="avisos"></div>
  <h2>Buscar</h2>
  <input id="buscar" placeholder="Ubicación, SKU, LPN o lote">
  <div id="resultados"></div>
  <div id="detalle" style="margin-top:12px"></div>
  <div class="solo3d"><h2>Color de los pallets</h2>
    <span class="chip on" data-modo="sku">Por SKU</span> <span class="chip" data-modo="venc">Por vencimiento</span>
    <div id="ley3d" style="margin-top:8px"></div></div>
  <h2>Cómo leer el plano</h2>
  <div class="ley"><i style="background:#fff"></i>Posición de piso libre (A-01 … M-04)</div>
  <div class="ley"><i style="background:#f8fafc"></i>Columna del playón libre (05 … 15)</div>
  <div class="ley"><i style="background:#99f6e4;border-color:#0f766e"></i>Con stock en el WMS</div>
  <div class="ley"><i style="background:#fef3c7;border-color:#d97706"></i>Coincide con la búsqueda</div>
  <div class="ley"><i style="background:#fff;border-style:dashed;border-color:#b91c1c"></i>Está en el layout pero no en el WMS</div>
  <div class="ley"><i style="background:#e0e7ff;border-color:#4338ca"></i>Zona del WMS (fecha corta, mermas)</div>
  <div class="ley"><i style="background:#f1f5f9;border-color:#94a3b8"></i>Área de apoyo, sin ubicación en el WMS</div>
  <div class="ley"><i style="background:#facc15;border-color:#facc15;height:5px"></i>Línea amarilla de seguridad</div>
  <h2>Ubicaciones del WMS fuera del plano</h2>
  <div id="fuera" class="lista"></div>
  <h2>Andén</h2>
  <div id="anden" class="lista"></div>
</aside>
<div id="tip"></div>
<script>
const D = __DATOS__;
const $ = s => document.querySelector(s);
const NS = 'http://www.w3.org/2000/svg';
$('#bod').textContent = D.bodega || 'Bodega Concepción';
$('#gen').textContent = 'Actualizado ' + D.generado + ' · ubicaciones y stock del WMS · plano según layout del 03-11-2026';

// ------------------------------------------------------------------ geometría (unidades = celdas del Excel)
// Columnas X (borde izquierdo y ancho); letras de arriba (M, fondo) a abajo (A, frente)
const CW = 71, RH = 56, Y0 = 63;
const XC = {1:48, 2:192, 3:263, 4:366, 5:453, 6:524, 7:594, 8:665, 9:735, 10:806, 11:877, 12:947, 13:1018, 14:1089, 15:1160};
const LETRAS = ['M','K','J','I','H','G','F','E','D','C','B','A'];      // la bodega no tiene letra L
const yL = l => Y0 + LETRAS.indexOf(l) * RH;
const pad = n => String(n).padStart(2, '0');

// Posiciones de piso (etiquetas impresas): A-01, A-02 y B..M 01..04
const PISO = [];
LETRAS.forEach(l => [1, 2, 3, 4].forEach(c => { if (l !== 'A' || c <= 2) PISO.push({ cod: `${l}-${pad(c)}`, l, c }); }));
// Columnas del playón: tramos (desde la letra hasta la letra) que ocupa cada una en el plano
const LINEA_Y = Y0 + 12 * RH + 1;            // línea amarilla bajo la fila A
const EXT = [LINEA_Y + 11, LINEA_Y + 68];     // tramo de las columnas 14 y 15 bajo la línea
const PLAYON = {};
[5, 6, 7, 8].forEach(c => PLAYON[c] = [['M', 'E']]);
[9, 10, 11, 12, 13].forEach(c => PLAYON[c] = [['M', 'F']]);
PLAYON[14] = [['M', 'E'], ['B', 'A'], 'EXT'];
PLAYON[15] = [['M', 'A'], 'EXT'];
// Zonas y áreas de la parte baja (coordenadas del Excel)
const Yb = py => py + 680;                    // filas bajo la línea (medidas del plano original)
const ZONAS = [
  { cod: 'ZONA-FECHA-CORTA', nom: 'Bodega fecha corta', x: 1160, y: Yb(142), w: 71, h: 56, wms: true },
  { cod: 'ZONA-MERMA', nom: 'Bodega mermas', x: 1160, y: Yb(366), w: 71, h: 112, wms: true },
  { cod: 'ZONA-MERMA-LITTER', nom: 'Bodega mermas a litter', x: 1160, y: Yb(590), w: 71, h: 56, wms: true },
];
const AREAS = [   // apoyo, sin ubicación en el WMS
  { nom: 'Gigwi', x: 48, y: Yb(86), w: 72, h: 56 },
  { nom: 'NN', x: 48, y: Yb(142), w: 72, h: 56 },
  { nom: 'NN', x: 48, y: Yb(198), w: 72, h: 56 },
  { nom: 'Pesa', x: 192, y: Yb(198), w: 71, h: 56, fill: '#cbd5e1', txt: 'Pesa (balanza)' },
  { nom: '', x: 1160, y: Yb(217), w: 71, h: 130, fill: '#e2e8f0', txt: 'Área sin uso definido' },
  { nom: '', x: 1160, y: Yb(478), w: 71, h: 112, txt: 'Bodega (sin uso definido)' },
];
const BLOQUES = [ // áreas grandes de color del layout
  { nom: 'Zona 6882', x: 6, y: Yb(273), w: 257, h: 205, fill: '#dcfce7', borde: '#16a34a', etq: [[48, 292], [192, 292], [48, 348], [192, 348], [48, 404], [192, 404]], tetq: '6882' },
  { nom: 'Zona Gigwi', x: 6, y: Yb(478), w: 447, h: 168, fill: '#dbeafe', borde: '#2563eb',
    etq: [[192, 497], [366, 497], [366, 534], [366, 572], [48, 609], [120, 609, 143], [366, 609]], tetq: 'Gigwi' },
];

// ------------------------------------------------------------------ datos
function norm(u) {
  u = String(u || '').trim().toUpperCase();
  let m = /^([A-Z])-?0?(\d{1,2})(?:-\d{1,2})?$/.exec(u);
  if (m) return `${m[1]}-${pad(+m[2])}`;
  m = /^(?:COL(?:UMNA)?|PLAYON|PLAYÓN)?[- ]?0*(\d{1,2})$/.exec(u);
  if (m && +m[1] >= 5 && +m[1] <= 15) return pad(+m[1]);
  return u;
}
const enWms = new Set(D.ubicaciones.map(norm));
const hayMaestra = enWms.size > 0;
const porUbic = new Map();
D.stock.forEach(it => { const k = norm(it.u); if (!porUbic.has(k)) porUbic.set(k, []); porUbic.get(k).push(it); });
const items = k => porUbic.get(k) || [];
const pallets = lst => new Set(lst.map(i => i.lpn || i.sku)).size;
const enPlano = new Set([...PISO.map(p => p.cod), ...Object.keys(PLAYON).map(c => pad(c)), ...ZONAS.map(z => z.cod)]);

// ------------------------------------------------------------------ dibujo
const svg = $('#svg');
function el(tag, at, padre) {
  const e = document.createElementNS(NS, tag);
  for (const k in at) e.setAttribute(k, at[k]);
  (padre || capa).appendChild(e); return e;
}
function txt(x, y, t, at, padre) { const e = el('text', Object.assign({ x, y, 'text-anchor': 'middle' }, at || {}), padre); e.textContent = t; return e; }
const capa = document.createElementNS(NS, 'g'); svg.appendChild(capa);
let busqueda = '', seleccion = null;
const celdas = [];   // {cod, nodos:[rect], tipo}

function coincide(cod) {
  if (!busqueda) return false;
  if (cod.includes(busqueda)) return true;
  return items(cod).some(i => (i.sku + ' ' + i.lpn + ' ' + i.lote + ' ' + i.d).toUpperCase().includes(busqueda));
}
function estilo(cod, tipo) {
  const lst = items(cod), falta = hayMaestra && tipo !== 'zona' && !enWms.has(cod);
  let fill = tipo === 'col' ? '#f8fafc' : tipo === 'zona' ? '#e0e7ff' : '#ffffff', stroke = tipo === 'zona' ? '#4338ca' : '#334155', dash = '';
  if (lst.length) { fill = '#99f6e4'; stroke = '#0f766e'; }
  if (falta) { stroke = '#b91c1c'; dash = '5 4'; }
  if (coincide(cod)) { fill = '#fef3c7'; stroke = '#d97706'; dash = ''; }
  return { fill, stroke, dash, sw: seleccion === cod ? 4 : (tipo === 'col' ? 2 : 1.8) };
}

function dibujar() {
  capa.innerHTML = ''; celdas.length = 0;
  // fondo del papel
  el('rect', { x: -20, y: -20, width: 1290, height: 1370, fill: '#ffffff', rx: 6 });
  // encabezado de columnas
  Object.entries(XC).forEach(([c, x]) => txt(x + CW / 2, 44, c, { 'font-size': 22, 'font-weight': 700, fill: '#111827' }));
  txt(900, 14, 'PLAYÓN · una ubicación por columna (05 … 15)', { 'font-size': 13, fill: '#64748b', 'font-weight': 600 });
  txt(242, 14, 'PISO · posiciones A-01 … M-04', { 'font-size': 13, fill: '#64748b', 'font-weight': 600 });
  // letras
  LETRAS.forEach(l => {
    el('rect', { x: 6, y: yL(l), width: 42, height: RH, fill: '#f1f5f9', stroke: '#334155', 'stroke-width': 1.8 });
    txt(27, yL(l) + RH / 2 + 8, l, { 'font-size': 22, 'font-weight': 700, fill: '#111827' });
  });
  // pasillos entre bloques de piso
  [[120, 192], [334, 366], [437, 453]].forEach(([a, b]) =>
    el('rect', { x: a + 2, y: Y0, width: b - a - 4, height: 12 * RH, fill: '#f8fafc' }));
  // posiciones de piso
  PISO.forEach(p => {
    const x = XC[p.c], y = yL(p.l), s = estilo(p.cod, 'piso'), lst = items(p.cod);
    const r = el('rect', { x, y, width: CW, height: RH, fill: s.fill, stroke: s.stroke, 'stroke-width': s.sw, 'stroke-dasharray': s.dash, 'data-cod': p.cod });
    txt(x + 5, y + 14, p.cod, { 'text-anchor': 'start', 'font-size': 10.5, fill: '#64748b', 'font-weight': 600, 'pointer-events': 'none' });
    if (lst.length) {
      txt(x + CW / 2, y + 34, lst[0].sku.slice(0, 11), { 'font-size': 11.5, 'font-weight': 700, fill: '#0f172a', 'pointer-events': 'none' });
      txt(x + CW / 2, y + 49, pallets(lst) + (pallets(lst) === 1 ? ' LPN' : ' LPN') + (new Set(lst.map(i => i.sku)).size > 1 ? ' · mixto' : ''),
          { 'font-size': 10, fill: '#0f766e', 'pointer-events': 'none' });
    }
    celdas.push({ cod: p.cod, tipo: 'piso', nodos: [r] });
  });
  // columnas del playón
  Object.entries(PLAYON).forEach(([c, tramos]) => {
    const cod = pad(c), x = XC[c], s = estilo(cod, 'col'), lst = items(cod), nodos = [];
    const lpns = [...new Map(lst.map(i => [i.lpn || i.sku, i])).values()];
    let k = 0, total = 0;
    tramos.forEach(t => {
      const y0 = t === 'EXT' ? EXT[0] : yL(t[0]), y1 = t === 'EXT' ? EXT[1] : yL(t[1]) + RH;
      const r = el('rect', { x, y: y0, width: CW, height: y1 - y0, fill: s.fill, stroke: s.stroke, 'stroke-width': s.sw, 'stroke-dasharray': s.dash, 'data-cod': cod });
      nodos.push(r);
      // tramos de fondo (una fila de letra = un tramo)
      for (let y = y0 + RH; y < y1 - 2; y += RH)
        el('line', { x1: x + 6, x2: x + CW - 6, y1: y, y2: y, stroke: '#cbd5e1', 'stroke-width': 1, 'pointer-events': 'none' });
      for (let y = y0; y < y1 - 2; y += RH, total++) {
        const it = lpns[k++];
        if (it) {
          el('rect', { x: x + 6, y: y + 6, width: CW - 12, height: Math.min(RH, y1 - y) - 12, rx: 4, fill: '#5eead4', stroke: '#0f766e', 'stroke-width': 1, 'pointer-events': 'none' });
          txt(x + CW / 2, y + RH / 2 + 4, it.sku.slice(0, 10), { 'font-size': 10.5, 'font-weight': 700, fill: '#0f172a', 'pointer-events': 'none' });
        }
      }
    });
    if (lpns.length > total) txt(x + CW / 2, yL(tramos[0][0]) + RH - 4, `+${lpns.length - total} LPN`, { 'font-size': 10, fill: '#0f766e', 'font-weight': 700 });
    // cartel de la columna (sobre su primer tramo)
    const yc = yL(tramos[0][0]);
    el('rect', { x: x + CW / 2 - 17, y: yc - 9, width: 34, height: 17, rx: 8, fill: lst.length ? '#0f766e' : '#334155', 'pointer-events': 'none' });
    txt(x + CW / 2, yc + 4, cod, { 'font-size': 11, 'font-weight': 700, fill: '#fff', 'pointer-events': 'none' });
    celdas.push({ cod, tipo: 'col', nodos });
  });
  // línea amarilla de seguridad
  el('rect', { x: 6, y: LINEA_Y, width: 1255, height: 10, fill: '#facc15' });
  txt(640, LINEA_Y + 28, 'LÍNEA AMARILLA · PASILLO PRINCIPAL', { 'font-size': 11, fill: '#a16207', 'font-weight': 700, 'letter-spacing': 1 });
  // bloques de color y áreas de apoyo
  BLOQUES.forEach(b => {
    const g = el('rect', { x: b.x, y: b.y, width: b.w, height: b.h, fill: b.fill, stroke: b.borde, 'stroke-width': 1.5, 'data-area': b.nom });
    b.etq.forEach(([ex, ey, ew]) => {
      el('rect', { x: ex, y: Yb(ey), width: ew || 71, height: 37 + (b.tetq === '6882' ? 19 : 0), fill: '#ffffff', 'fill-opacity': .7, stroke: b.borde, 'stroke-width': 1.5, 'data-area': b.nom });
      txt(ex + (ew || 71) / 2, Yb(ey) + (b.tetq === '6882' ? 33 : 23), b.tetq, { 'font-size': 11, 'font-weight': 700, fill: '#1e293b', 'pointer-events': 'none' });
    });
    txt(b.x + 10, b.y + 15, b.nom.toUpperCase(), { 'text-anchor': 'start', 'font-size': 11, 'font-weight': 700, fill: b.borde, 'pointer-events': 'none' });
  });
  el('rect', { x: 263, y: Yb(460), width: 174, height: 18, fill: '#334155', 'data-area': 'Muro / separación' });
  el('rect', { x: 437, y: Yb(273), width: 16, height: 167, fill: '#fbbf24', 'data-area': 'Inaba (franja)' });
  'INABA'.split('').forEach((ch, i) => txt(445, Yb(300) + i * 19, ch, { 'font-size': 11, 'font-weight': 700, fill: '#78350f', 'pointer-events': 'none' }));
  // área demarcada amarilla y negra
  el('rect', { x: 806, y: Yb(291), width: 212, height: 355, fill: '#fde047', 'data-area': 'Área demarcada (amarillo/negro)' });
  for (let i = 0; i < 9; i++) {
    el('rect', { x: 806, y: Yb(310) + i * 37.5, width: 71, height: 18, fill: '#111827', 'pointer-events': 'none' });
    el('rect', { x: 947, y: Yb(310) + i * 37.5, width: 71, height: 18, fill: '#111827', 'pointer-events': 'none' });
  }
  txt(912, Yb(282), 'ÁREA DEMARCADA', { 'font-size': 11, 'font-weight': 700, fill: '#854d0e' });
  AREAS.forEach(a => {
    el('rect', { x: a.x, y: a.y, width: a.w, height: a.h, fill: a.fill || '#f1f5f9', stroke: '#94a3b8', 'stroke-width': 1.5, 'data-area': a.txt || a.nom });
    if (a.nom) txt(a.x + a.w / 2, a.y + a.h / 2 + 4, a.nom.toUpperCase(), { 'font-size': 11, 'font-weight': 700, fill: '#475569', 'pointer-events': 'none' });
  });
  // zonas del WMS
  ZONAS.forEach(z => {
    const s = estilo(z.cod, 'zona'), lst = items(z.cod);
    const r = el('rect', { x: z.x, y: z.y, width: z.w, height: z.h, fill: s.fill, stroke: s.stroke, 'stroke-width': s.sw, 'data-cod': z.cod });
    const lineas = z.cod === 'ZONA-MERMA-LITTER' ? ['BODEGA', 'MERMAS', 'A LITTER'] : z.cod === 'ZONA-FECHA-CORTA' ? ['BODEGA', 'FECHA', 'CORTA'] : ['BODEGA', 'MERMAS'];
    const yt = z.y + z.h / 2 - (lineas.length - 1) * 7 + (lst.length ? -6 : 4);
    lineas.forEach((t, i) => txt(z.x + z.w / 2, yt + i * 14, t, { 'font-size': 10.5, 'font-weight': 700, fill: '#312e81', 'pointer-events': 'none' }));
    if (lst.length) txt(z.x + z.w / 2, z.y + z.h - 8, pallets(lst) + ' LPN', { 'font-size': 10, 'font-weight': 700, fill: '#0f766e', 'pointer-events': 'none' });
    celdas.push({ cod: z.cod, tipo: 'zona', nodos: [r] });
  });
}

// ------------------------------------------------------------------ zoom y mover (viewBox)
const MUNDO = { x: -30, y: -30, w: 1310, h: 1390 };
let vb = { ...MUNDO };
function aplicar() { svg.setAttribute('viewBox', `${vb.x} ${vb.y} ${vb.w} ${vb.h}`); }
function ajustar() { vb = { ...MUNDO }; aplicar(); }
function zoom(f, cx, cy) {
  const r = svg.getBoundingClientRect();
  const px = cx === undefined ? .5 : (cx - r.left) / r.width, py = cy === undefined ? .5 : (cy - r.top) / r.height;
  // con preserveAspectRatio el mundo visible puede ser más ancho/alto que vb: trabajamos sobre vb
  const nw = Math.min(MUNDO.w * 2, Math.max(150, vb.w * f)), nh = nw * vb.h / vb.w;
  vb.x += (vb.w - nw) * px; vb.y += (vb.h - nh) * py; vb.w = nw; vb.h = nh; aplicar();
}
svg.addEventListener('wheel', e => { e.preventDefault(); zoom(e.deltaY > 0 ? 1.15 : 1 / 1.15, e.clientX, e.clientY); }, { passive: false });
let arr = null, movio = false;
svg.addEventListener('pointerdown', e => { arr = { x: e.clientX, y: e.clientY, vx: vb.x, vy: vb.y }; movio = false; svg.classList.add('arrastrando'); });
addEventListener('pointerup', () => { arr = null; svg.classList.remove('arrastrando'); });
addEventListener('pointermove', e => {
  if (arr) {
    const r = svg.getBoundingClientRect(), esc = Math.max(vb.w / r.width, vb.h / r.height);
    const dx = e.clientX - arr.x, dy = e.clientY - arr.y;
    if (Math.abs(dx) + Math.abs(dy) > 4) movio = true;
    vb.x = arr.vx - dx * esc; vb.y = arr.vy - dy * esc; aplicar(); $('#tip').style.display = 'none'; return;
  }
  const t = e.target, cod = t.getAttribute && t.getAttribute('data-cod'), area = t.getAttribute && t.getAttribute('data-area');
  const tip = $('#tip');
  if (cod) {
    const lst = items(cod), falta = hayMaestra && !cod.startsWith('ZONA') && !enWms.has(cod);
    tip.innerHTML = `<b>${nombre(cod)}</b><br>` + (lst.length ? `${pallets(lst)} LPN · ${lst.reduce((a, i) => a + i.un, 0)} un.<br>` +
      [...new Set(lst.map(i => i.sku))].slice(0, 4).join(', ') : 'Libre') + (falta ? '<br><span style="color:#fca5a5">No está en la maestra de ubicaciones</span>' : '');
  } else if (area) { tip.innerHTML = `<b>${area}</b><br>Área sin ubicación en el WMS`; }
  else { tip.style.display = 'none'; return; }
  tip.style.display = 'block'; tip.style.left = (e.clientX + 14) + 'px'; tip.style.top = (e.clientY + 14) + 'px';
});
svg.addEventListener('mouseleave', () => $('#tip').style.display = 'none');
svg.addEventListener('click', e => { if (movio) return; const cod = e.target.getAttribute('data-cod'); if (cod) seleccionar(cod); });
$('#zmas').onclick = () => zoom(1 / 1.3); $('#zmenos').onclick = () => zoom(1.3);
$('#ajustar').onclick = () => vista === '3d' ? (centrar3d(), pedir3d()) : ajustar();
$('#imprimir').onclick = () => { ajustar(); setTimeout(() => print(), 80); };

// ------------------------------------------------------------------ panel
function nombre(cod) {
  if (/^\d{2}$/.test(cod)) return `Columna ${cod} · playón`;
  if (cod.startsWith('ZONA')) { const z = ZONAS.find(x => x.cod === cod); return z ? `${z.nom} · ${cod}` : cod; }
  return enPlano.has(cod) ? `Posición ${cod} · piso` : 'Ubicación del WMS fuera del plano';
}
function seleccionar(cod) {
  seleccion = cod; dibujar(); if (window.pedir3d) { construir3d(); pedir3d(); }
  const lst = items(cod), d = $('#detalle'), falta = hayMaestra && !cod.startsWith('ZONA') && !enWms.has(cod);
  d.style.display = 'block';
  d.innerHTML = `<span class="x" onclick="cerrar()">✕</span><h3>${cod}</h3><div class="tipo">${nombre(cod)}</div>` +
    (falta ? '<div class="aviso">Esta posición está en el layout pero no en la maestra de ubicaciones del WMS: no se puede ubicar stock en ella hasta crearla.</div>' : '') +
    (lst.length ? lst.map(i => `<div class="item"><div class="fila"><span>LPN</span><b>${i.lpn}</b></div>
       <div class="fila"><span>SKU</span><b>${i.sku}</b></div><div class="fila"><span></span><span>${i.d}</span></div>
       <div class="fila"><span>Unidades</span><b>${i.un}</b></div><div class="fila"><span>Lote · vence</span><span>${i.lote} · ${i.v}</span></div></div>`).join('')
      : '<div class="vacio">Libre: sin LPN en el WMS.</div>');
}
window.cerrar = () => { seleccion = null; $('#detalle').style.display = 'none'; dibujar(); construir3d(); pedir3d(); };
$('#buscar').addEventListener('input', e => {
  busqueda = e.target.value.trim().toUpperCase(); dibujar(); construir3d(); pedir3d();
  const res = $('#resultados');
  if (!busqueda) { res.innerHTML = ''; return; }
  const cods = celdas.map(c => c.cod).filter(coincide);
  res.innerHTML = cods.length ? cods.slice(0, 40).map(c => `<div onclick="seleccionar('${c}')"><b>${c}</b> · ${items(c).length ? pallets(items(c)) + ' LPN' : 'libre'}</div>`).join('')
                              : 'Sin coincidencias en el plano.';
});
window.seleccionar = seleccionar;

function resumen() {
  const pisoOc = PISO.filter(p => items(p.cod).length).length;
  const cols = Object.keys(PLAYON).map(c => pad(c)), colOc = cols.filter(c => items(c).length).length;
  $('#k_piso').textContent = `${pisoOc} / ${PISO.length}`;
  $('#k_col').textContent = `${colOc} / ${cols.length}`;
  $('#k_lpn').textContent = pallets(D.stock);
  $('#k_and').textContent = D.anden.length;
  const av = [];
  if (!D.stock.length) av.push('Sin stock ubicado en el WMS: se muestra el armazón de la bodega con todas sus posiciones libres.');
  if (hayMaestra) {
    const faltan = [...PISO.map(p => p.cod), ...cols].filter(c => !enWms.has(c));
    if (faltan.length) av.push(`${faltan.length} posición(es) del layout no están en la maestra de ubicaciones (borde rojo punteado): ${faltan.slice(0, 12).join(', ')}${faltan.length > 12 ? '…' : ''}`);
  } else av.push('No se pudo leer la maestra de ubicaciones: el plano se dibuja según el layout.');
  $('#avisos').innerHTML = av.map(a => `<div class="aviso" style="margin-top:10px">${a}</div>`).join('');
  // ubicaciones del WMS o con stock que no están en el plano
  const fuera = new Map();
  enWms.forEach(c => { if (!enPlano.has(c)) fuera.set(c, items(c)); });
  porUbic.forEach((l, c) => { if (!enPlano.has(c)) fuera.set(c, l); });
  $('#fuera').innerHTML = fuera.size ? [...fuera].sort().map(([c, l]) => `<div onclick="seleccionar('${c}')"><b>${c}</b> · ${l.length ? pallets(l) + ' LPN' : 'libre'}</div>`).join('')
                                     : '<span class="vacio">Ninguna: todo lo del WMS está en el plano.</span>';
  $('#anden').innerHTML = D.anden.length ? D.anden.slice(0, 60).map(a => `<div><b>${a.lpn}</b> · ${a.sku} · ${a.un} un.</div>`).join('')
                                         : '<span class="vacio">Sin LPN pendientes de ubicar.</span>';
}
// ================================================================== VISTA 3D (motor propio en Canvas, sin librerías)
let vista = '3d', modo3 = 'sku';
const S3 = 1.25 / 71, X = px => px * S3, Z = py => py * S3;   // 1 celda del layout ≈ 1,25 m
const ALTO_PAL = 1.34;                                         // pallet de madera + carga
const cv = $('#cv'), g3 = cv.getContext('2d');
const cam = { yaw: -0.62, pitch: 0.82, zoom: 30, px: 0, py: 0, cx: 0, cy: 0, cz: 0 };
let A3 = 0, H3 = 0, dpr = 1, decals = [], solidos = [], etiquetas3 = [], pintados = [];
const PALETA = ['#2563eb', '#0891b2', '#7c3aed', '#db2777', '#ea580c', '#65a30d', '#0d9488', '#9333ea', '#c2410c', '#4f46e5', '#059669', '#b45309'];
const ORDEN_SKU = [...new Set(D.stock.map(i => i.sku))].sort();
function colorSku(s) { const k = ORDEN_SKU.indexOf(s); return PALETA[(k < 0 ? 0 : k) % PALETA.length]; }
function diasVence(v) {
  const m = /^(\d{2})[-\/](\d{2})[-\/](\d{4})/.exec(v || ''); if (!m) return null;
  return Math.round((new Date(+m[3], +m[2] - 1, +m[1]) - new Date()) / 86400000);
}
function colorItem(it) {
  if (busqueda) return '#f59e0b';
  if (modo3 === 'venc') { const d = diasVence(it.v); return d === null ? '#94a3b8' : d < 0 ? '#dc2626' : d <= 90 ? '#f59e0b' : d <= 180 ? '#eab308' : '#16a34a'; }
  return colorSku(it.sku);
}
function sombra(hex, f) {
  const n = parseInt(hex.slice(1), 16);
  return `rgb(${Math.min(255, ((n >> 16) & 255) * f) | 0},${Math.min(255, ((n >> 8) & 255) * f) | 0},${Math.min(255, (n & 255) * f) | 0})`;
}
// --- primitivas
function decal(x0, z0, x1, z1, color, o) { decals.push(Object.assign({ x0, z0, x1, z1, color, y: 0.005, alpha: 1 }, o || {})); }
function solido(x0, y0, z0, x1, y1, z1, color, o) { solidos.push(Object.assign({ x0, y0, z0, x1, y1, z1, color, alpha: 1 }, o || {})); }
function alambre(x0, y0, z0, x1, y1, z1, color, o) { solidos.push(Object.assign({ x0, y0, z0, x1, y1, z1, color, alambre: true, alpha: .55 }, o || {})); }
function etq(txt, x, y, z, tipo) { etiquetas3.push({ txt, x, y, z, tipo: tipo || 'n' }); }
// Pallets (madera + carga) apilados en una celda del piso
function pallet(x0, z0, x1, z1, nivel, it, cod) {
  const y0 = nivel * (ALTO_PAL + 0.04), m = 0.06;
  solido(x0 + m, y0, z0 + m, x1 - m, y0 + 0.14, z1 - m, '#a16207', { cod, tipo: 'b' });
  solido(x0 + m + .04, y0 + 0.14, z0 + m + .04, x1 - m - .04, y0 + ALTO_PAL, z1 - m - .04, colorItem(it), { cod, tipo: 'p', it });
}
function estado3(cod, tipo) {
  const falta = hayMaestra && tipo !== 'zona' && !enWms.has(cod);
  if (coincide(cod)) return { piso: '#fde68a', borde: '#d97706' };
  if (seleccion === cod) return { piso: '#ccfbf1', borde: '#0f766e' };
  if (falta) return { piso: '#fee2e2', borde: '#b91c1c' };
  return tipo === 'col' ? { piso: '#f8fafc', borde: '#475569' } : { piso: '#ffffff', borde: '#475569' };
}
const lpnsDe = cod => [...new Map(items(cod).map(i => [i.lpn || i.sku, i])).values()];

function construir3d() {
  decals = []; solidos = []; etiquetas3 = [];
  // losa y muros perimetrales bajos (vista de corte)
  const BX0 = X(0), BX1 = X(1265), BZ0 = Z(20), BZ1 = Z(1340);
  decal(BX0, BZ0, BX1, BZ1, '#d7dce2', { y: 0 });
  [[BX0 - .2, BZ0 - .2, BX1 + .2, BZ0], [BX0 - .2, BZ1, BX1 + .2, BZ1 + .2], [BX0 - .2, BZ0, BX0, BZ1], [BX1, BZ0, BX1 + .2, BZ1]]
    .forEach(([a, b, c, d]) => solido(a, 0, b, c, 0.35, d, '#94a3b8', { tipo: 'f' }));
  // muros de la nave en tramos de 2 m: se dibujan solo los del fondo según desde dónde se mire (corte)
  const HM = 3.4, P = 2;
  for (let x = BX0; x < BX1; x += P) {
    solido(x, .35, BZ0 - .2, Math.min(x + P, BX1), HM, BZ0, '#cbd5e1', { muro: [0, 0, -1], alpha: .55 });
    solido(x, .35, BZ1, Math.min(x + P, BX1), HM, BZ1 + .2, '#cbd5e1', { muro: [0, 0, 1], alpha: .55 });
  }
  for (let z = BZ0; z < BZ1; z += P) {
    solido(BX0 - .2, .35, z, BX0, HM, Math.min(z + P, BZ1), '#cbd5e1', { muro: [-1, 0, 0], alpha: .55 });
    solido(BX1, .35, z, BX1 + .2, HM, Math.min(z + P, BZ1), '#cbd5e1', { muro: [1, 0, 0], alpha: .55 });
  }
  // pasillos de circulación entre bloques de piso
  [[120, 192], [334, 366], [437, 453]].forEach(([a, b]) => decal(X(a + 4), Z(Y0), X(b - 4), Z(Y0 + 12 * RH), '#e8ebef'));
  // posiciones de piso
  PISO.forEach(p => {
    const x0 = X(XC[p.c]), x1 = X(XC[p.c] + CW), z0 = Z(yL(p.l)), z1 = Z(yL(p.l) + RH), e = estado3(p.cod, 'piso'), lst = lpnsDe(p.cod);
    decal(x0 + .03, z0 + .03, x1 - .03, z1 - .03, e.piso, { borde: e.borde, cod: p.cod });
    if (lst.length) lst.slice(0, 2).forEach((it, k) => pallet(x0, z0, x1, z1, k, it, p.cod));
    else alambre(x0 + .1, 0, z0 + .1, x1 - .1, ALTO_PAL, z1 - .1, e.borde === '#475569' ? '#64748b' : e.borde, { alpha: .5 });
    if (lst.length > 2) etq(`+${lst.length - 2}`, (x0 + x1) / 2, 2 * ALTO_PAL + .4, (z0 + z1) / 2, 'n');
    etq(p.cod, (x0 + x1) / 2, 0.02, (z0 + z1) / 2, 'cod');
  });
  // columnas del playón: tramos de fondo; se llenan desde el fondo (M) hacia el pasillo, luego 2.º nivel
  Object.entries(PLAYON).forEach(([c, tramos]) => {
    const cod = pad(c), x0 = X(XC[c]), x1 = X(XC[c] + CW), e = estado3(cod, 'col'), slots = [];
    tramos.forEach(t => {
      const py0 = t === 'EXT' ? EXT[0] : yL(t[0]), py1 = t === 'EXT' ? EXT[1] : yL(t[1]) + RH;
      decal(x0 + .03, Z(py0) + .03, x1 - .03, Z(py1) - .03, e.piso, { borde: e.borde, cod, ancho: 2 });
      for (let y = py0; y < py1 - 2; y += RH) {
        slots.push([Z(y), Z(Math.min(y + RH, py1))]);
        if (y > py0) decal(x0 + .12, Z(y) - .012, x1 - .12, Z(y) + .012, '#cbd5e1');
      }
    });
    const lst = lpnsDe(cod);
    lst.slice(0, slots.length * 2).forEach((it, k) => { const s = slots[k % slots.length]; pallet(x0, s[0], x1, s[1], Math.floor(k / slots.length), it, cod); });
    if (!lst.length) slots.forEach(s => alambre(x0 + .1, 0, s[0] + .08, x1 - .1, ALTO_PAL, s[1] - .08, e.borde === '#475569' ? '#94a3b8' : e.borde, { alpha: .42 }));
    etq(cod, (x0 + x1) / 2, 0.02, Z(yL(tramos[0][0])) - .45, 'col');
  });
  // línea amarilla y pasillo principal
  decal(X(6), Z(LINEA_Y), X(1261), Z(LINEA_Y + 10), '#facc15', { y: .008 });
  etq('Pasillo principal', X(640), 0.02, Z(LINEA_Y + 34), 'zona');
  // encabezados: columnas y letras pintadas en el piso
  Object.entries(XC).forEach(([c, x]) => etq(String(c), X(x + CW / 2), 0.02, Z(Y0) - 1.25, 'eje'));
  LETRAS.forEach(l => etq(l, X(18), 0.02, Z(yL(l) + RH / 2), 'eje'));
  // áreas de apoyo (sin ubicación en el WMS)
  BLOQUES.forEach(b => {
    decal(X(b.x), Z(b.y), X(b.x + b.w), Z(b.y + b.h), b.fill, { borde: b.borde, area: b.nom });
    b.etq.forEach(([ex, ey, ew]) => {
      const h = b.tetq === '6882' ? 56 : 37;
      decal(X(ex) + .05, Z(Yb(ey)) + .05, X(ex + (ew || 71)) - .05, Z(Yb(ey) + h) - .05, '#ffffff', { borde: b.borde, area: b.nom, alpha: .8 });
      alambre(X(ex) + .12, 0, Z(Yb(ey)) + .1, X(ex + (ew || 71)) - .12, ALTO_PAL, Z(Yb(ey) + h) - .1, b.borde, { alpha: .45 });
    });
    etq(b.nom, X(b.x + b.w / 2), 0.02, Z(b.y + b.h / 2), 'zona');
  });
  solido(X(263), 0, Z(Yb(460)), X(437), 2.4, Z(Yb(478)), '#475569', { area: 'Muro / separación' });
  decal(X(437), Z(Yb(273)), X(453), Z(Yb(440)), '#fbbf24', { area: 'Franja Inaba' });
  etq('Inaba', X(445), 0.02, Z(Yb(356)), 'n');
  decal(X(806), Z(Yb(291)), X(1018), Z(Yb(646)), '#fde047', { area: 'Área demarcada (amarillo/negro)' });
  for (let i = 0; i < 9; i++) {
    decal(X(806), Z(Yb(310) + i * 37.5), X(877), Z(Yb(328) + i * 37.5), '#111827', { y: .008 });
    decal(X(947), Z(Yb(310) + i * 37.5), X(1018), Z(Yb(328) + i * 37.5), '#111827', { y: .008 });
  }
  etq('Área demarcada', X(912), 0.02, Z(Yb(470)), 'zona');
  AREAS.forEach(a => {
    decal(X(a.x) + .03, Z(a.y) + .03, X(a.x + a.w) - .03, Z(a.y + a.h) - .03, a.fill || '#eef2f6', { borde: '#94a3b8', area: a.txt || a.nom });
    if (a.nom === 'Pesa') solido(X(a.x) + .15, 0, Z(a.y) + .15, X(a.x + a.w) - .15, .22, Z(a.y + a.h) - .15, '#64748b', { area: 'Pesa (balanza)' });
    else if (a.nom) alambre(X(a.x) + .12, 0, Z(a.y) + .1, X(a.x + a.w) - .12, ALTO_PAL, Z(a.y + a.h) - .1, '#94a3b8', { alpha: .4 });
    if (a.nom) etq(a.nom, X(a.x + a.w / 2), a.nom === 'Pesa' ? .25 : .02, Z(a.y + a.h / 2), 'n');
  });
  // zonas del WMS: recintos (fecha corta, mermas, mermas a litter)
  ZONAS.forEach(z => {
    const x0 = X(z.x), x1 = X(z.x + z.w), z0 = Z(z.y), z1 = Z(z.y + z.h), e = estado3(z.cod, 'zona');
    decal(x0 + .03, z0 + .03, x1 - .03, z1 - .03, coincide(z.cod) ? '#fde68a' : '#e0e7ff', { borde: '#4338ca', cod: z.cod, ancho: 2 });
    const t = .05, hm = 1.9, col = '#818cf8';
    solido(x0, 0, z0, x1, hm, z0 + t, col, { alpha: .28, cod: z.cod, tipo: 'm' });
    solido(x0, 0, z1 - t, x1, hm, z1, col, { alpha: .28, cod: z.cod, tipo: 'm' });
    solido(x0, 0, z0, x0 + t, hm, z1, col, { alpha: .28, cod: z.cod, tipo: 'm' });
    solido(x1 - t, 0, z0, x1, hm, z1, col, { alpha: .28, cod: z.cod, tipo: 'm' });
    const lst = lpnsDe(z.cod), filas = Math.max(1, Math.floor((z1 - z0) / 0.99));
    lst.slice(0, filas * 2).forEach((it, k) => { const f = k % filas, zz = z0 + f * (z1 - z0) / filas; pallet(x0, zz, x1, zz + (z1 - z0) / filas, Math.floor(k / filas), it, z.cod); });
    etq(z.nom + (lst.length ? ` · ${lst.length} LPN` : ''), (x0 + x1) / 2, hm + .35, (z0 + z1) / 2, 'zona');
  });
}

// --- cámara y proyección
let cyw, syw, cp, sp;
function prep() { cyw = Math.cos(cam.yaw); syw = Math.sin(cam.yaw); cp = Math.cos(cam.pitch); sp = Math.sin(cam.pitch); }
function proy(x, y, z) {
  x -= cam.cx; y -= cam.cy; z -= cam.cz;
  const xr = x * cyw - z * syw, zr = x * syw + z * cyw;
  // 3.er valor: distancia a la cámara (mayor = más lejos); la cámara mira desde arriba y desde +z
  return [A3 / 2 + cam.px + xr * cam.zoom, H3 / 2 + cam.py + (zr * sp - y * cp) * cam.zoom, -(zr * cp + y * sp)];
}
function encuadrar3(x0, x1, z0, z1, ymax) {
  cam.cx = (x0 + x1) / 2; cam.cy = 0; cam.cz = (z0 + z1) / 2; prep();
  cam.zoom = 1; cam.px = 0; cam.py = 0;
  const pts = []; for (const x of [x0, x1]) for (const y of [0, ymax]) for (const z of [z0, z1]) pts.push(proy(x, y, z));
  const xs = pts.map(p => p[0]), ys = pts.map(p => p[1]);
  const w = Math.max(...xs) - Math.min(...xs), h = Math.max(...ys) - Math.min(...ys);
  cam.zoom = Math.max(4, Math.min(140, Math.min((A3 - 40) / w, (H3 - 60) / h) * .95));
  cam.px = -((Math.max(...xs) + Math.min(...xs)) / 2 - A3 / 2) * cam.zoom;
  cam.py = -((Math.max(...ys) + Math.min(...ys)) / 2 - H3 / 2) * cam.zoom - 10;
}
function centrar3d() { encuadrar3(X(0), X(1265), Z(20), Z(1340), 2.2); }
function redim3d() {
  const r = $('#vista3d').getBoundingClientRect(); dpr = devicePixelRatio || 1; A3 = r.width; H3 = r.height;
  cv.width = A3 * dpr; cv.height = H3 * dpr; g3.setTransform(dpr, 0, 0, dpr, 0, 0);
}
const CARAS = [[[4, 5, 6, 7], [0, 1, 0]], [[0, 3, 2, 1], [0, -1, 0]], [[0, 1, 5, 4], [0, 0, -1]], [[3, 7, 6, 2], [0, 0, 1]], [[0, 4, 7, 3], [-1, 0, 0]], [[1, 2, 6, 5], [1, 0, 0]]];
const ARISTAS = [[0, 1], [1, 2], [2, 3], [3, 0], [4, 5], [5, 6], [6, 7], [7, 4], [0, 4], [1, 5], [2, 6], [3, 7]];
const LUZ = (() => { const v = [-0.4, 1, 0.55]; const n = Math.hypot(...v); return v.map(a => a / n); })();
let pend = false;
function pedir3d() { if (vista === '3d' && !pend) { pend = true; requestAnimationFrame(pintar3d); } }
function poligono(pts) { g3.beginPath(); pts.forEach((p, i) => i ? g3.lineTo(p[0], p[1]) : g3.moveTo(p[0], p[1])); g3.closePath(); }
function pintar3d() {
  pend = false; if (!A3) return; prep();
  const gr = g3.createLinearGradient(0, 0, 0, H3); gr.addColorStop(0, '#f8fafc'); gr.addColorStop(1, '#e2e8f0');
  g3.fillStyle = gr; g3.fillRect(0, 0, A3, H3);
  pintados = [];
  // 1) pintura de piso, en orden
  for (const d of decals) {
    const pts = [[d.x0, d.z0], [d.x1, d.z0], [d.x1, d.z1], [d.x0, d.z1]].map(([x, z]) => proy(x, d.y, z));
    poligono(pts); g3.globalAlpha = d.alpha; g3.fillStyle = d.color; g3.fill();
    if (d.borde) { g3.globalAlpha = 1; g3.strokeStyle = d.borde; g3.lineWidth = d.ancho || 1.2; g3.stroke(); }
    g3.globalAlpha = 1;
    if (d.cod || d.area) pintados.push({ pts: [pts], o: d });
  }
  // 2) volúmenes de atrás hacia adelante
  const lista = solidos.map(c => {
    const esq = [[c.x0, c.y0, c.z0], [c.x1, c.y0, c.z0], [c.x1, c.y0, c.z1], [c.x0, c.y0, c.z1],
                 [c.x0, c.y1, c.z0], [c.x1, c.y1, c.z0], [c.x1, c.y1, c.z1], [c.x0, c.y1, c.z1]].map(p => proy(...p));
    return { c, esq, prof: esq.reduce((a, p) => a + p[2], 0) / 8 };
  }).sort((a, b) => b.prof - a.prof);
  for (const { c, esq } of lista) {
    if (c.muro && (c.muro[0] * syw + c.muro[2] * cyw) * cp > 0.05) continue;   // muro del frente: no tapa la vista
    if (c.alambre) {
      g3.globalAlpha = c.alpha; g3.strokeStyle = c.color; g3.lineWidth = .9; g3.setLineDash(cam.zoom > 26 ? [5, 3] : []);
      g3.beginPath(); ARISTAS.forEach(([a, b]) => { g3.moveTo(esq[a][0], esq[a][1]); g3.lineTo(esq[b][0], esq[b][1]); }); g3.stroke();
      g3.setLineDash([]); g3.globalAlpha = 1; continue;
    }
    const polis = [];
    for (const [idx, n] of CARAS) {
      const nzr = n[0] * syw + n[2] * cyw;
      if (nzr * cp + n[1] * sp <= 0) continue;          // cara de espaldas a la cámara
      const luz = 0.55 + 0.5 * Math.max(0, n[0] * LUZ[0] + n[1] * LUZ[1] + n[2] * LUZ[2]);
      const pts = idx.map(i => esq[i]); poligono(pts);
      g3.globalAlpha = c.alpha; g3.fillStyle = sombra(c.color, luz); g3.fill();
      if (c.tipo === 'p' || c.tipo === 'b') { g3.strokeStyle = 'rgba(15,23,42,.28)'; g3.lineWidth = .6; g3.stroke(); }
      g3.globalAlpha = 1; polis.push(pts);
    }
    // film stretch: banda clara en la carga
    if (c.tipo === 'p' && cam.zoom > 22) {
      const yb = c.y0 + (c.y1 - c.y0) * .55;
      const a = proy(c.x0, yb, c.z1), b = proy(c.x1, yb, c.z1);
      g3.strokeStyle = 'rgba(255,255,255,.35)'; g3.lineWidth = Math.max(1, cam.zoom * .06);
      g3.beginPath(); g3.moveTo(a[0], a[1]); g3.lineTo(b[0], b[1]); g3.stroke();
    }
    if (c.cod || c.area) pintados.push({ pts: polis, o: c });
  }
  // 3) etiquetas
  const ocup = [];
  const orden = { zona: 0, col: 1, eje: 2, n: 3, cod: 4 };
  [...etiquetas3].sort((a, b) => orden[a.tipo] - orden[b.tipo]).forEach(e => {
    if (e.tipo === 'cod' && cam.zoom < 34) return;
    const [sx, sy] = proy(e.x, e.y, e.z);
    if (sx < -50 || sy < -30 || sx > A3 + 50 || sy > H3 + 30) return;
    const f = { zona: '700 12px', col: '700 11px', eje: '800 13px', n: '700 10.5px', cod: '600 10px' }[e.tipo];
    g3.font = f + ' Segoe UI, Arial'; const w = g3.measureText(e.txt).width + (e.tipo === 'eje' ? 10 : 12), h = e.tipo === 'eje' ? 19 : 18;
    if (ocup.some(r => sx - w / 2 < r[2] && sx + w / 2 > r[0] && sy - h / 2 < r[3] && sy + h / 2 > r[1])) return;
    ocup.push([sx - w / 2, sy - h / 2, sx + w / 2, sy + h / 2]);
    g3.fillStyle = { zona: 'rgba(30,41,59,.88)', col: 'rgba(15,118,110,.95)', eje: 'rgba(255,255,255,.95)', n: 'rgba(255,255,255,.9)', cod: 'rgba(255,255,255,.85)' }[e.tipo];
    g3.beginPath(); g3.roundRect(sx - w / 2, sy - h / 2, w, h, e.tipo === 'col' ? 9 : 5); g3.fill();
    if (e.tipo === 'eje' || e.tipo === 'n' || e.tipo === 'cod') { g3.strokeStyle = '#cbd5e1'; g3.lineWidth = 1; g3.stroke(); }
    g3.fillStyle = (e.tipo === 'zona' || e.tipo === 'col') ? '#ffffff' : '#0f172a';
    g3.textAlign = 'center'; g3.textBaseline = 'middle'; g3.fillText(e.txt, sx, sy + 1);
  });
}
function dentro(pt, poli) {
  let d = false;
  for (let i = 0, j = poli.length - 1; i < poli.length; j = i++) {
    const [xi, yi] = poli[i], [xj, yj] = poli[j];
    if (((yi > pt[1]) !== (yj > pt[1])) && (pt[0] < (xj - xi) * (pt[1] - yi) / (yj - yi) + xi)) d = !d;
  }
  return d;
}
function tocar3(x, y) {
  for (let i = pintados.length - 1; i >= 0; i--) if (pintados[i].pts.some(p => dentro([x, y], p))) return pintados[i].o;
  return null;
}
let arr3 = null;
cv.addEventListener('contextmenu', e => e.preventDefault());
cv.addEventListener('pointerdown', e => { arr3 = { x: e.clientX, y: e.clientY, mover: e.button === 2 || e.shiftKey, movido: false }; cv.setPointerCapture(e.pointerId); cv.classList.add('arrastrando'); });
cv.addEventListener('pointermove', e => {
  const r = cv.getBoundingClientRect();
  if (arr3) {
    const dx = e.clientX - arr3.x, dy = e.clientY - arr3.y;
    if (Math.abs(dx) + Math.abs(dy) > 2) arr3.movido = true;
    if (arr3.mover) { cam.px += dx; cam.py += dy; }
    else { cam.yaw += dx * 0.006; cam.pitch = Math.max(0.12, Math.min(1.55, cam.pitch + dy * 0.005)); }
    arr3.x = e.clientX; arr3.y = e.clientY; $('#tip').style.display = 'none'; pedir3d(); return;
  }
  const o = tocar3(e.clientX - r.left, e.clientY - r.top), tip = $('#tip');
  if (!o) { tip.style.display = 'none'; return; }
  if (o.cod) {
    const lst = items(o.cod), falta = hayMaestra && !o.cod.startsWith('ZONA') && !enWms.has(o.cod);
    tip.innerHTML = `<b>${nombre(o.cod)}</b><br>` + (o.it ? `<b>${o.it.sku}</b> · ${o.it.lpn}<br>${o.it.d}<br>${o.it.un} un. · vence ${o.it.v}` :
      lst.length ? `${pallets(lst)} LPN · ${lst.reduce((a, i) => a + i.un, 0)} un.` : 'Libre') +
      (falta ? '<br><span style="color:#fca5a5">No está en la maestra de ubicaciones</span>' : '');
  } else tip.innerHTML = `<b>${o.area}</b><br>Área sin ubicación en el WMS`;
  tip.style.display = 'block';
  tip.style.left = Math.min(e.clientX + 14, innerWidth - 290) + 'px'; tip.style.top = Math.min(e.clientY + 14, innerHeight - 110) + 'px';
});
cv.addEventListener('pointerup', e => {
  cv.classList.remove('arrastrando');
  if (arr3 && !arr3.movido) { const r = cv.getBoundingClientRect(), o = tocar3(e.clientX - r.left, e.clientY - r.top); if (o && o.cod) seleccionar(o.cod); }
  arr3 = null;
});
cv.addEventListener('mouseleave', () => $('#tip').style.display = 'none');
cv.addEventListener('wheel', e => {
  e.preventDefault();
  const r = cv.getBoundingClientRect(), z0 = cam.zoom;
  cam.zoom = Math.max(4, Math.min(160, cam.zoom * Math.exp(-e.deltaY * 0.0012)));
  const k = cam.zoom / z0, mx = e.clientX - r.left - A3 / 2, my = e.clientY - r.top - H3 / 2;
  cam.px = mx - (mx - cam.px) * k; cam.py = my - (my - cam.py) * k; pedir3d();
}, { passive: false });
const CAMS = { iso: [-0.62, 0.82], planta: [0, 1.55], frente: [0, 0.32] };
document.querySelectorAll('[data-cam]').forEach(b => b.onclick = () => {
  document.querySelectorAll('[data-cam]').forEach(x => x.classList.toggle('on', x === b));
  [cam.yaw, cam.pitch] = CAMS[b.dataset.cam]; centrar3d(); pedir3d();
});
function leyenda3() {
  $('#ley3d').innerHTML = modo3 === 'venc'
    ? [['#dc2626', 'Vencido'], ['#f59e0b', '≤ 90 días'], ['#eab308', '≤ 180 días'], ['#16a34a', '> 180 días'], ['#94a3b8', 'Sin fecha']]
        .map(([c, t]) => `<div class="ley"><i style="background:${c};border-color:${c}"></i>${t}</div>`).join('')
    : (D.stock.length ? [...new Set(D.stock.map(i => i.sku))].slice(0, 12).map(s => `<div class="ley"><i style="background:${colorSku(s)};border-color:${colorSku(s)}"></i>${s}</div>`).join('')
                      : '<span class="vacio">Sin pallets en el WMS: se ven las posiciones libres en línea punteada.</span>');
}
document.querySelectorAll('[data-modo]').forEach(b => b.onclick = () => {
  document.querySelectorAll('[data-modo]').forEach(x => x.classList.toggle('on', x === b));
  modo3 = b.dataset.modo; leyenda3(); construir3d(); pedir3d();
});
function cambiarVista(v) {
  vista = v; document.body.className = v === '3d' ? 'v3d' : 'v2d';
  document.querySelectorAll('[data-v]').forEach(x => x.classList.toggle('on', x.dataset.v === v));
  if (v === '3d') { redim3d(); centrar3d(); pedir3d(); } else ajustar();
}
document.querySelectorAll('[data-v]').forEach(b => b.onclick = () => cambiarVista(b.dataset.v));
window.pedir3d = pedir3d;
addEventListener('resize', () => { if (vista === '3d') { redim3d(); centrar3d(); pedir3d(); } });
addEventListener('beforeprint', () => { if (vista === '3d') { document.body.className = 'v2d'; ajustar(); } });
addEventListener('afterprint', () => { if (vista === '3d') document.body.className = 'v3d'; });

dibujar(); ajustar(); resumen(); construir3d(); leyenda3(); cambiarVista('3d');
</script>
</body>
</html>
"""
