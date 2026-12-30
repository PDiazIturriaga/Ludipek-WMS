"""Gemelo digital 3D de la bodega.

Genera una página HTML autónoma (sin librerías externas ni internet) que dibuja
los racks, niveles y pallets en 3D con un motor propio en Canvas:
rotar (arrastrar), mover (clic derecho o Shift + arrastrar), zoom (rueda),
buscar SKU / LPN / ubicación, colorear por SKU, zona, vencimiento o calidad y ver
el detalle de cada posición.
"""
import json
from datetime import datetime


def generar_html_gemelo(bodega: str, ubicaciones: list, stock: list, anden: list, pallet_un: dict = None) -> str:
    """ubicaciones: códigos de bodega_ubicaciones. stock: ítems en racks/zonas. anden: LPN sin ubicar."""
    datos = {
        "bodega": bodega,
        "generado": datetime.now().strftime("%d-%m-%Y %H:%M"),
        "ubicaciones": sorted({str(u or "").strip().upper() for u in ubicaciones if u}),
        "stock": [
            {
                "u": str(x.get("ubicacion") or "").upper(),
                "lpn": str(x.get("lpn") or ""),
                "sku": str(x.get("sku") or ""),
                "d": str(x.get("descripcion") or "")[:70],
                "un": int(x.get("unidades") or 0),
                "cj": int(x.get("cajas") or 0),
                "lote": str(x.get("lote") or "S/L"),
                "v": str(x.get("vencimiento") or "S/F"),
                "qa": str(x.get("qa") or "APROBADO"),
            }
            for x in stock
        ],
        # unidades por pallet de cada SKU sin LPN (script 172): {"SKU": {"pu": 600, "fuente": "..."}}
        "pallet_un": pallet_un or {},
        "anden": [
            {"lpn": str(x.get("lpn") or ""), "sku": str(x.get("sku") or ""), "un": int(x.get("unidades") or 0),
             "d": str(x.get("descripcion") or "")[:70]}
            for x in anden
        ],
    }
    basico = PLANTILLA.replace("__DATOS__", json.dumps(datos, ensure_ascii=False).replace("</", "<\\/"))
    if "CENTRICA" in str(bodega or "").upper().replace("É", "E"):
        # Perú Céntrica: gemelo profesional con el layout de la nave A1 (script 148); respaldo: el básico
        try:
            from servicios.gemelo_peru import envolver_con_respaldo as envolver_peru
            return envolver_peru(datos, basico)
        except Exception as ex:
            print(f"[WARN] Gemelo Perú: {ex}")
    if "SANTIAGO" in str(bodega or "").upper():
        # Santiago: gemelo profesional (Three.js) con su layout; si no carga, abre este mismo gemelo básico
        try:
            from servicios.gemelo_pro import envolver_con_respaldo
            return envolver_con_respaldo(datos, basico)
        except Exception as ex:
            print(f"[WARN] Gemelo profesional: {ex}")
    return basico


PLANTILLA = r"""<!doctype html>
<html lang="es">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Gemelo digital 3D · LUDIPEK WMS</title>
<style>
  :root { --bg:#eef1f4; --papel:#ffffff; --tinta:#1f2937; --t2:#5b6676; --t3:#8a94a3; --borde:#d5dbe3; --acento:#0f766e; --acento2:#ccfbf1; }
  * { box-sizing:border-box; }
  html,body { margin:0; height:100%; background:var(--bg); color:var(--tinta); font:13px/1.4 "Segoe UI",Roboto,Arial,sans-serif; overflow:hidden; }
  header { position:fixed; top:0; left:0; right:0; height:60px; background:var(--papel); border-bottom:1px solid var(--borde);
           display:flex; align-items:center; justify-content:space-between; padding:0 18px; gap:12px; z-index:3; }
  header h1 { font-size:17px; margin:0; font-weight:700; }
  header .sub { color:var(--t2); font-size:12px; }
  .grupo { display:flex; gap:6px; align-items:center; flex-wrap:wrap; }
  button { background:var(--papel); color:var(--tinta); border:1px solid var(--borde); border-radius:8px; padding:6px 11px; font:inherit; font-size:12px; cursor:pointer; }
  button:hover { border-color:var(--acento); color:var(--acento); }
  .seg { display:inline-flex; border:1px solid var(--borde); border-radius:9px; overflow:hidden; }
  .seg button { border:none; border-radius:0; border-right:1px solid var(--borde); }
  .seg button:last-child { border-right:none; }
  button.on, .chip.on { background:var(--acento2); color:#115e59; border-color:var(--acento); }
  .chip { border:1px solid var(--borde); border-radius:8px; padding:5px 10px; font-size:12px; cursor:pointer; display:inline-block; margin:0 4px 4px 0; }
  #vista3d { position:fixed; top:60px; left:0; right:330px; bottom:0; }
  #c { width:100%; height:100%; display:block; cursor:grab; touch-action:none; }
  #c.arrastrando { cursor:grabbing; }
  #ayuda { position:absolute; left:14px; bottom:12px; background:rgba(255,255,255,.9); border:1px solid var(--borde); border-radius:8px; padding:6px 10px; font-size:11.5px; color:var(--t2); }
  aside { position:fixed; top:60px; right:0; width:330px; bottom:0; background:var(--papel); border-left:1px solid var(--borde); overflow:auto; padding:16px; z-index:2; }
  aside h2 { font-size:11px; text-transform:uppercase; letter-spacing:.8px; color:var(--t3); margin:18px 0 8px; font-weight:600; }
  aside h2:first-child { margin-top:0; }
  .kpis { display:grid; grid-template-columns:1fr 1fr; gap:8px; }
  .kpi { border:1px solid var(--borde); border-radius:10px; padding:8px 10px; }
  .kpi b { display:block; font-size:19px; font-weight:700; }
  .kpi span { color:var(--t2); font-size:11px; }
  input { width:100%; background:#f8fafc; color:var(--tinta); border:1px solid var(--borde); border-radius:8px; padding:8px 10px; font:inherit; }
  input:focus { outline:none; border-color:var(--acento); }
  #resultados { margin-top:6px; color:var(--t2); font-size:12px; }
  #resultados div { padding:4px 6px; border-radius:6px; cursor:pointer; color:var(--tinta); }
  #resultados div:hover { background:#f1f5f9; }
  .ley { display:flex; align-items:center; gap:8px; margin:5px 0; color:var(--t2); font-size:12px; }
  .ley i { width:22px; height:14px; border-radius:3px; display:inline-block; flex:none; }
  .rack { display:flex; align-items:center; gap:8px; padding:5px 6px; border-radius:8px; cursor:pointer; }
  .rack:hover, .rack.on { background:#f0fdfa; }
  .rack .l { width:26px; font-weight:700; }
  .rack .barra { flex:1; height:6px; border-radius:3px; background:#e2e8f0; overflow:hidden; }
  .rack .barra i { display:block; height:100%; background:var(--acento); }
  .rack .p { width:84px; text-align:right; color:var(--t2); font-size:11.5px; }
  #detalle { border:1px solid var(--borde); border-radius:10px; padding:12px; display:none; margin-top:12px; }
  #detalle h3 { margin:0 0 2px; font-size:17px; }
  #detalle .item { border-top:1px solid var(--borde); padding:9px 0; }
  #detalle .item:first-of-type { border-top:none; }
  #detalle .fila { display:flex; justify-content:space-between; gap:10px; font-size:12px; }
  #detalle .fila span:first-child { color:var(--t2); }
  .vacio { color:var(--t3); font-size:12px; }
  #tip { position:fixed; pointer-events:none; background:rgba(17,24,39,.94); color:#f8fafc; border-radius:8px; padding:7px 10px; font-size:12px; display:none; max-width:280px; z-index:5; }
  .x { float:right; cursor:pointer; color:var(--t3); }
  @media (max-width: 900px) {
    #vista3d { right:0; bottom:42%; }
    aside { top:auto; height:42%; width:auto; left:0; border-left:none; border-top:1px solid var(--borde); }
    header .sub, #ayuda { display:none; }
  }
</style>
</head>
<body>
<header>
  <div><h1>Gemelo digital · <span id="bod"></span></h1><div class="sub" id="gen"></div></div>
  <div class="grupo">
    <span class="seg"><button data-vista="iso" class="on">Perspectiva</button><button data-vista="planta">Desde arriba</button><button data-vista="frente">Frente</button></span>
    <button id="reset" title="Centrar">Centrar</button>
  </div>
</header>
<div id="vista3d"><canvas id="c"></canvas><div id="ayuda">Arrastre: girar · Clic derecho o Shift + arrastre: mover · Rueda: zoom · Clic: detalle</div></div>
<aside>
  <h2>Resumen</h2>
  <div class="kpis">
    <div class="kpi"><b id="k_ocup">–</b><span>Ocupación de racks</span></div>
    <div class="kpi"><b id="k_pos">–</b><span>Posiciones con stock</span></div>
    <div class="kpi"><b id="k_lpn">–</b><span>LPN ubicados</span></div>
    <div class="kpi"><b id="k_and">–</b><span>LPN en andén (sin ubicar)</span></div>
  </div>
  <h2>Buscar</h2>
  <input id="buscar" placeholder="SKU, LPN, lote o ubicación">
  <div id="resultados"></div>
  <div id="detalle"></div>
  <h2>Color de los pallets</h2>
  <div id="modos">
    <span class="chip on" data-modo="sku">Por SKU</span><span class="chip" data-modo="zona">Zona</span><span class="chip" data-modo="venc">Vencimiento</span><span class="chip" data-modo="qa">Calidad</span>
  </div>
  <div id="leyenda"></div>
  <div class="ley" style="margin-top:8px"><i style="border:1.5px dashed #64748b"></i>Posición libre</div>
  <h2>Racks y zonas</h2>
  <div id="racks"></div>
</aside>
<div id="tip"></div>
<script>
const D = __DATOS__;
// ---------------------------------------------------------------- geometría
const W = 1.3, PROF = 1.1, H = 1.7, PASILLO = 3.3, PASO_Z = PROF + PASILLO;
const $ = s => document.querySelector(s);
document.getElementById('bod').textContent = D.bodega;
document.getElementById('gen').textContent = 'Actualizado ' + D.generado + ' · ubicaciones y stock del WMS';

function parsear(cod) {
  if (/^(MK|ME|BE)-/.test(cod)) return null;   // arena: se dibuja como piso, no como rack
  const m = /^([A-Z]+)-?(\d{1,3})-(\d{1,2})/.exec(cod);
  if (!m) return null;
  return { rack: m[1], col: parseInt(m[2], 10), niv: parseInt(m[3], 10) };
}
function diasVence(v) {
  const m = /^(\d{2})[-\/](\d{2})[-\/](\d{4})/.exec(v || '');
  if (!m) return null;
  const f = new Date(+m[3], +m[2] - 1, +m[1]);
  return Math.round((f - new Date()) / 86400000);
}

// Posiciones: maestra de ubicaciones + cualquier ubicación con stock
const posiciones = new Map();      // "A-01-02" -> {rack,col,niv,items:[]}
const zonas = { 'ZONA-PICKING': [], 'ZONA-MERMA': [] };
function pos(cod) {
  if (!posiciones.has(cod)) { const p = parsear(cod); if (!p) return null; posiciones.set(cod, { cod, ...p, items: [] }); }
  return posiciones.get(cod);
}
// Zonas de arena: posiciones de piso con hasta 2 pallets apilados (MK/BE arena, ME mermas)
const CEL = 1.3;
const arenas = new Map();   // "MK-03-05" -> {cod, arena, fila, posn, items, x, z}
function posArena(cod) {
  const m = /^(MK|ME|BE)-(\d{2})-(\d{2})$/.exec(cod);
  if (!m) return null;
  // Columnas de piso: MK-01-01..05 / MK-02-06..11 = 8 pallets de fondo x 2 de alto
  //                   BE-01-01..10 / BE-02-11..20 = 10 pallets de fondo x 2 de alto
  const esCol = m[1] === 'MK' || m[1] === 'BE';
  const fondo = m[1] === 'MK' ? 8 : (m[1] === 'BE' ? 10 : 1);
  if (!arenas.has(cod)) arenas.set(cod, { cod, arena: m[1], fila: +m[2], posn: +m[3], items: [], esArena: true,
                                          esCol, cap: fondo * 2, fondo,
                                          corte: m[1] === 'MK' ? 6 : 11 });
  return arenas.get(cod);
}
D.ubicaciones.forEach(u => { if (!posArena(u)) pos(u); });
D.stock.forEach(it => {
  if (it.u.startsWith('ZONA-PICKING')) return zonas['ZONA-PICKING'].push(it);
  if (it.u.startsWith('ZONA-MERMA')) return zonas['ZONA-MERMA'].push(it);
  const a = posArena(it.u); if (a) return a.items.push(it);
  const p = pos(it.u); if (p) p.items.push(it);
});
const letras = [...new Set([...posiciones.values()].map(p => p.rack))].sort();
const infoRack = {};
letras.forEach((l, i) => {
  const ps = [...posiciones.values()].filter(p => p.rack === l);
  infoRack[l] = { idx: i, cols: Math.max(...ps.map(p => p.col)), nivs: Math.max(...ps.map(p => p.niv)),
                  total: ps.length, ocup: ps.filter(p => p.items.length).length };
});
const largoMax = Math.max(8, ...letras.map(l => infoRack[l].cols)) * W;
const anchoTotal = Math.max(1, letras.length) * PASO_Z;

// Ubicación de los bloques de arena en el site: Marketing detrás de los pasillos H a E
// (al fondo de los racks), sus mermas al lado, y Bodega E en otra sección.
const idxE = infoRack['E'] ? infoRack['E'].idx : Math.max(0, letras.length - 4);
const BLOQUES = {
  MK: { nom: 'Arena Marketing', x0: largoMax + 6, z0: idxE * PASO_Z },
  ME: { nom: 'Mermas arena', x0: largoMax + 6, z0: idxE * PASO_Z + 8 * CEL + 4 },
  BE: { nom: 'Arena Bodega E', x0: 0, z0: anchoTotal + 9 },
};
Object.values(BLOQUES).forEach(b => { b.pos = 0; b.ocup = 0; b.pallets = 0; b.x1 = b.x0; b.z1 = b.z0; });
arenas.forEach(a => {
  const b = BLOQUES[a.arena];
  if (a.esCol) {   // columna: una calle de pallets de fondo; 1,5 m de pasillo entre el sector 1 y el 2
    a.x = b.x0 + (a.posn - 1) * CEL + (a.posn >= a.corte ? 1.5 : 0); a.z = b.z0;
  } else {
    a.x = b.x0 + (a.posn - 1) * CEL; a.z = b.z0 + (a.fila - 1) * CEL;
  }
  b.pos++; if (a.items.length) b.ocup++;
  b.pallets += Math.min(a.cap, new Set(a.items.map(i => i.lpn || i.sku)).size);
  b.x1 = Math.max(b.x1, a.x + CEL); b.z1 = Math.max(b.z1, a.z + a.fondo * CEL);
});
const hayArena = arenas.size > 0;
const MUNDO = { x0: -15, x1: largoMax + 4, z0: -4, z1: anchoTotal + 2 };
Object.values(BLOQUES).forEach(b => { if (b.pos) { MUNDO.x1 = Math.max(MUNDO.x1, b.x1 + 3); MUNDO.z1 = Math.max(MUNDO.z1, b.z1 + 3); } });

// ---------------------------------------------------------------- colores
let modo = 'sku', busqueda = '', filtroRack = null, seleccion = null;
const PALETA = ['#2563eb', '#0891b2', '#7c3aed', '#db2777', '#ea580c', '#65a30d', '#0d9488', '#9333ea', '#c2410c', '#4f46e5', '#059669', '#b45309'];
const ORDEN_SKU = [...new Set(D.stock.map(i => i.sku))].sort();
function colorSku(s) { const k = ORDEN_SKU.indexOf(s); return PALETA[(k < 0 ? 0 : k) % PALETA.length]; }
function coincide(it) {
  if (!busqueda) return true;
  return (it.sku + ' ' + it.lpn + ' ' + it.lote + ' ' + it.u + ' ' + it.d).toUpperCase().includes(busqueda);
}
function colorItem(it, p) {
  if (busqueda) return (coincide(it) || (p && p.cod && p.cod.includes(busqueda))) ? '#f59e0b' : '#cbd5e1';
  if (modo === 'sku') return colorSku(it.sku);
  if (modo === 'zona') return p && p.esArena ? (p.arena === 'ME' ? '#dc2626' : '#c08a4a') : (p && p.niv <= 1 ? '#10b981' : '#3b82f6');
  if (modo === 'qa') return it.qa === 'RECHAZADO' ? '#dc2626' : it.qa === 'CUARENTENA' ? '#f59e0b' : '#16a34a';
  const d = diasVence(it.v);
  return d === null ? '#94a3b8' : d < 0 ? '#dc2626' : d <= 90 ? '#f59e0b' : d <= 180 ? '#eab308' : '#16a34a';
}
const LEYENDAS = {
  zona: [['#10b981', 'Picking (nivel 1)'], ['#3b82f6', 'Reserva (nivel 2+)'], ['#c08a4a', 'Arena (piso)'], ['#dc2626', 'Mermas'], ['#f59e0b', 'Andén']],
  venc: [['#dc2626', 'Vencido'], ['#f59e0b', '≤ 90 días'], ['#eab308', '≤ 180 días'], ['#16a34a', '> 180 días'], ['#94a3b8', 'Sin fecha']],
  qa: [['#16a34a', 'Aprobado'], ['#f59e0b', 'Cuarentena'], ['#dc2626', 'Rechazado']],
};
function pintarLeyenda() {
  let l = busqueda ? [['#f59e0b', 'Coincide con la búsqueda'], ['#cbd5e1', 'Resto']] : LEYENDAS[modo];
  if (!busqueda && modo === 'sku') {
    l = ORDEN_SKU.slice(0, 12).map(s => [colorSku(s), s]);
    if (ORDEN_SKU.length > 12) l.push(['#e2e8f0', `… y ${ORDEN_SKU.length - 12} SKU más (los colores se repiten)`]);
    if (!l.length) l = [['#e2e8f0', 'Sin stock ubicado']];
  }
  $('#leyenda').innerHTML = l.map(([c, t]) => `<div class="ley"><i style="background:${c}"></i>${t}</div>`).join('');
}
function sombra(hex, f) {
  const n = parseInt(hex.slice(1), 16);
  return `rgb(${Math.min(255, ((n >> 16) & 255) * f) | 0},${Math.min(255, ((n >> 8) & 255) * f) | 0},${Math.min(255, (n & 255) * f) | 0})`;
}

// ---------------------------------------------------------------- escena
// decals: pintura de piso · solidos: volúmenes (racks, pallets, muros) · alambre: posición libre
let decals = [], solidos = [], etiquetas = [];
const ALTO_PAL = 1.25;
const AZUL = '#1d4ed8', NARANJA = '#ea580c', MADERA = '#a16207';
function decal(x0, z0, x1, z1, color, o) { decals.push(Object.assign({ x0, z0, x1, z1, color, y: 0.005, alpha: 1 }, o || {})); }
function solido(x0, y0, z0, x1, y1, z1, color, o) { solidos.push(Object.assign({ x0, y0, z0, x1, y1, z1, color, alpha: 1 }, o || {})); }
function alambre(x0, y0, z0, x1, y1, z1, color, o) { solidos.push(Object.assign({ x0, y0, z0, x1, y1, z1, color, alambre: true, alpha: .45 }, o || {})); }
function etq(txt, x, y, z, tipo) { etiquetas.push({ txt, x, y, z, tipo: tipo || 'n' }); }
function pallet(x0, x1, z0, z1, y0, it, ref) {
  const sel = seleccion && ref.pos && ref.pos === seleccion;
  solido(x0, y0, z0, x1, y0 + .14, z1, MADERA, Object.assign({ tipo: 'b' }, ref));
  solido(x0 + .04, y0 + .14, z0 + .04, x1 - .04, y0 + ALTO_PAL, z1 - .04, sel ? '#f8fafc' : colorItem(it, ref.pos), Object.assign({ tipo: 'p', it }, ref));
}
function construir() {
  decals = []; solidos = []; etiquetas = [];
  const M = MUNDO;
  // losa, cuadrícula suave y muros (los del frente se ocultan al girar)
  decal(M.x0, M.z0, M.x1, M.z1, '#d7dce2', { y: 0 });
  [[M.x0 - .2, M.z0 - .2, M.x1 + .2, M.z0], [M.x0 - .2, M.z1, M.x1 + .2, M.z1 + .2], [M.x0 - .2, M.z0, M.x0, M.z1], [M.x1, M.z0, M.x1 + .2, M.z1]]
    .forEach(([a, b, c, d]) => solido(a, 0, b, c, 0.35, d, '#94a3b8', { tipo: 'f' }));
  const HM = 4.2, P = 3;
  if (!filtroRack) for (let x = M.x0; x < M.x1; x += P) {
    solido(x, .35, M.z0 - .2, Math.min(x + P, M.x1), HM, M.z0, '#cbd5e1', { muro: [0, 0, -1], alpha: .55 });
    solido(x, .35, M.z1, Math.min(x + P, M.x1), HM, M.z1 + .2, '#cbd5e1', { muro: [0, 0, 1], alpha: .55 });
  }
  if (!filtroRack) for (let z = M.z0; z < M.z1; z += P) {
    solido(M.x0 - .2, .35, z, M.x0, HM, Math.min(z + P, M.z1), '#cbd5e1', { muro: [-1, 0, 0], alpha: .55 });
    solido(M.x1, .35, z, M.x1 + .2, HM, Math.min(z + P, M.z1), '#cbd5e1', { muro: [1, 0, 0], alpha: .55 });
  }
  letras.forEach(l => {
    const r = infoRack[l], z0 = r.idx * PASO_Z, alto = r.nivs * H + 0.25;
    if (filtroRack && filtroRack !== l) return;
    decal(-.2, z0 - .15, r.cols * W + .2, z0 + PROF + .15, '#c9ced6');                 // huella del rack
    decal(0, z0 + PROF + .22, r.cols * W, z0 + PROF + .3, '#facc15', { y: .008 });    // línea amarilla del pasillo
    for (let c = 0; c <= r.cols; c++) {            // parantes
      const x = c * W;
      solido(x - .04, 0, z0, x + .04, alto, z0 + .08, AZUL, { tipo: 'f' });
      solido(x - .04, 0, z0 + PROF - .08, x + .04, alto, z0 + PROF, AZUL, { tipo: 'f' });
    }
    for (let n = 2; n <= r.nivs + 1; n++) {        // vigas, por vano (ordena mejor con los pallets)
      const y = (n - 1) * H;
      for (let c = 0; c < r.cols; c++) {
        solido(c * W, y - .12, z0, (c + 1) * W, y, z0 + .07, NARANJA, { tipo: 'f' });
        solido(c * W, y - .12, z0 + PROF - .07, (c + 1) * W, y, z0 + PROF, NARANJA, { tipo: 'f' });
      }
    }
    etq('Rack ' + l, -0.9, alto + 0.6, z0 + PROF / 2, 'rack');
    for (let c = 1; c <= r.cols; c++) etq(String(c).padStart(2, '0'), (c - 0.5) * W, 0.02, z0 + PROF + 0.75, 'col');
  });
  posiciones.forEach(p => {
    if (filtroRack && filtroRack !== p.rack) return;
    const r = infoRack[p.rack], z0 = r.idx * PASO_Z, x0 = (p.col - 1) * W, y0 = (p.niv - 1) * H;
    if (!p.items.length) {
      alambre(x0 + .16, y0 + .02, z0 + .12, x0 + W - .16, y0 + ALTO_PAL, z0 + PROF - .12, busqueda && p.cod.includes(busqueda) ? '#f59e0b' : '#64748b', { pos: p });
      return;
    }
    pallet(x0 + .12, x0 + W - .12, z0 + .08, z0 + PROF - .08, y0, p.items[0], { pos: p });
  });
  // Arena: baldosa de piso por posición y hasta 2 pallets apilados
  if (!filtroRack) {
    arenas.forEach(a => {
      const x = a.x, z = a.z;
      decal(x + .05, z + .05, x + CEL - .05, z + a.fondo * CEL - .05, a.arena === 'ME' ? '#fee2e2' : '#f5ecdf', { borde: a.arena === 'ME' ? '#dc2626' : '#a16207', pos: a });
      const lp = [...new Map(a.items.map(i => [i.lpn || i.sku, i])).values()].slice(0, a.cap);
      // Se llena de adelante hacia atrás: piso y encima, luego la siguiente posición de fondo
      lp.forEach((it, k) => {
        const y0 = (k % 2) * (ALTO_PAL + .04), zz = z + Math.floor(k / 2) * CEL;
        pallet(x + .1, x + CEL - .1, zz + .1, zz + CEL - .1, y0, it, { pos: a });
      });
      for (let f = Math.ceil(lp.length / 2); f < a.fondo; f++)
        alambre(x + .12, .02, z + f * CEL + .12, x + CEL - .12, ALTO_PAL, z + (f + 1) * CEL - .12, '#94a3b8', { pos: a, alpha: .35 });
    });
    Object.values(BLOQUES).forEach(b => {
      if (b.pos) etq(`${b.nom} · ${b.pallets} pallets · ${b.ocup}/${b.pos} posiciones`, (b.x0 + b.x1) / 2, 2.9, b.z0 - 0.8, 'zona');
    });
  }
  // Andén y zonas de piso (frente a los racks)
  const zonasPiso = [['ANDÉN', D.anden, '#f59e0b'], ['ZONA PICKING', zonas['ZONA-PICKING'], '#10b981'], ['ZONA MERMA', zonas['ZONA-MERMA'], '#dc2626']];
  let zOff = 0;
  zonasPiso.forEach(([nom, lista, col]) => {
    if (!lista.length || filtroRack) return;
    const n = Math.min(lista.length, 96), porFila = 8, zona = { nom, lista, color: col };
    decal(-4.5 - porFila * 1.25 - .1, zOff - .15, -4.5 + .15, zOff + Math.ceil(n / porFila) * 1.25 + .05, '#ffffff', { borde: col, zona, alpha: .7 });
    for (let i = 0; i < n; i++) {
      const fx = -4.5 - (i % porFila) * 1.25, fz = zOff + Math.floor(i / porFila) * 1.25;
      solido(fx - 1.05, 0, fz, fx, .14, fz + 1.05, MADERA, { tipo: 'b', zona });
      solido(fx - 1.01, .14, fz + .04, fx - .04, 1.0, fz + 1.01, busqueda ? (coincide(lista[i]) ? '#f59e0b' : '#cbd5e1') : (modo === 'sku' ? colorSku(lista[i].sku) : col), { tipo: 'p', zona, it: lista[i] });
    }
    etq(`${nom} · ${lista.length} LPN`, -4.5 - porFila * 0.62, 1.7, zOff - 0.6, 'zona');
    zOff += Math.ceil(n / porFila) * 1.25 + 2.2;
  });
}

// ---------------------------------------------------------------- cámara
const cv = $('#c'), ctx = cv.getContext('2d');
let dpr = 1, ancho = 0, alto = 0;
const cam = { yaw: -0.72, pitch: 0.7, zoom: 18, px: 0, py: 0, cx: 0, cy: 0, cz: 0 };
let cyw, syw, cp, sp;
function prep() { cyw = Math.cos(cam.yaw); syw = Math.sin(cam.yaw); cp = Math.cos(cam.pitch); sp = Math.sin(cam.pitch); }
function proyectar(x, y, z) {
  x -= cam.cx; y -= cam.cy; z -= cam.cz;
  const xr = x * cyw - z * syw, zr = x * syw + z * cyw;
  // 3.er valor: distancia a la cámara (mayor = más lejos); la cámara mira desde arriba y desde +z
  return [ancho / 2 + cam.px + xr * cam.zoom, alto / 2 + cam.py + (zr * sp - y * cp) * cam.zoom, -(zr * cp + y * sp)];
}
// Encuadra una caja del mundo [x0,x1]x[y0,y1]x[z0,z1] en el lienzo
function encuadrar(x0, x1, y0, y1, z0, z1) {
  cam.cx = (x0 + x1) / 2; cam.cy = (y0 + y1) / 2; cam.cz = (z0 + z1) / 2;
  prep(); cam.zoom = 1; cam.px = 0; cam.py = 0;
  const pts = [];
  for (const x of [x0, x1]) for (const y of [y0, y1]) for (const z of [z0, z1]) pts.push(proyectar(x, y, z));
  const xs = pts.map(p => p[0]), ys = pts.map(p => p[1]);
  const w = Math.max(...xs) - Math.min(...xs), h = Math.max(...ys) - Math.min(...ys);
  cam.zoom = Math.max(2, Math.min(120, Math.min((ancho - 40) / Math.max(w, 1), (alto - 60) / Math.max(h, 1)) * 0.95));
  cam.px = -((Math.max(...xs) + Math.min(...xs)) / 2 - ancho / 2) * cam.zoom;
  cam.py = -((Math.max(...ys) + Math.min(...ys)) / 2 - alto / 2) * cam.zoom - 10;
}
function centrar() {
  if (filtroRack) {
    const r = infoRack[filtroRack];
    return encuadrar(-1.5, r.cols * W + 0.5, 0, r.nivs * H + 1, r.idx * PASO_Z - 0.5, r.idx * PASO_Z + PROF + 1);
  }
  const nivMax = Math.max(1, ...letras.map(l => infoRack[l].nivs));
  encuadrar(MUNDO.x0, MUNDO.x1, 0, nivMax * H + 1, MUNDO.z0, MUNDO.z1);
}
function redimensionar() {
  const r = $('#vista3d').getBoundingClientRect();
  dpr = window.devicePixelRatio || 1; ancho = r.width; alto = r.height;
  cv.width = ancho * dpr; cv.height = alto * dpr; ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
}
const CARAS = [
  [[4, 5, 6, 7], [0, 1, 0]], [[0, 3, 2, 1], [0, -1, 0]],
  [[0, 1, 5, 4], [0, 0, -1]], [[3, 7, 6, 2], [0, 0, 1]],
  [[0, 4, 7, 3], [-1, 0, 0]], [[1, 2, 6, 5], [1, 0, 0]],
];
const ARISTAS = [[0, 1], [1, 2], [2, 3], [3, 0], [4, 5], [5, 6], [6, 7], [7, 4], [0, 4], [1, 5], [2, 6], [3, 7]];
const LUZ = (() => { const v = [-0.4, 1, 0.55]; const n = Math.hypot(...v); return v.map(a => a / n); })();

// ---------------------------------------------------------------- dibujo
let dibujados = [];   // lo que se puede tocar con el puntero, en orden de dibujo
let pendiente = false;
function pedirDibujo() { if (!pendiente) { pendiente = true; requestAnimationFrame(dibujar); } }
function poligono(pts) { ctx.beginPath(); pts.forEach((p, i) => i ? ctx.lineTo(p[0], p[1]) : ctx.moveTo(p[0], p[1])); ctx.closePath(); }
function dibujar() {
  pendiente = false; if (!ancho) return; prep();
  const g = ctx.createLinearGradient(0, 0, 0, alto); g.addColorStop(0, '#f8fafc'); g.addColorStop(1, '#e2e8f0');
  ctx.fillStyle = g; ctx.fillRect(0, 0, ancho, alto);
  dibujados = [];
  // 1) pintura de piso, en orden
  for (const d of decals) {
    const pts = [[d.x0, d.z0], [d.x1, d.z0], [d.x1, d.z1], [d.x0, d.z1]].map(([x, z]) => proyectar(x, d.y, z));
    poligono(pts); ctx.globalAlpha = d.alpha; ctx.fillStyle = d.color; ctx.fill();
    if (d.borde) { ctx.globalAlpha = 1; ctx.strokeStyle = d.borde; ctx.lineWidth = 1.2; ctx.stroke(); }
    ctx.globalAlpha = 1;
    if (d.pos || d.zona) dibujados.push({ polis: [pts], c: d });
  }
  // 2) volúmenes de atrás hacia adelante
  const lista = solidos.map(c => {
    const esq = [[c.x0, c.y0, c.z0], [c.x1, c.y0, c.z0], [c.x1, c.y0, c.z1], [c.x0, c.y0, c.z1],
                 [c.x0, c.y1, c.z0], [c.x1, c.y1, c.z0], [c.x1, c.y1, c.z1], [c.x0, c.y1, c.z1]].map(p => proyectar(...p));
    return { c, esq, prof: esq.reduce((a, p) => a + p[2], 0) / 8 };
  }).sort((a, b) => b.prof - a.prof);
  for (const { c, esq } of lista) {
    if (c.muro && (c.muro[0] * syw + c.muro[2] * cyw) * cp > 0.05) continue;   // muro del frente: no tapa la vista
    if (c.alambre) {
      ctx.globalAlpha = c.alpha; ctx.strokeStyle = c.color; ctx.lineWidth = .9; ctx.setLineDash(cam.zoom > 26 ? [5, 3] : []);
      ctx.beginPath(); ARISTAS.forEach(([a, b]) => { ctx.moveTo(esq[a][0], esq[a][1]); ctx.lineTo(esq[b][0], esq[b][1]); }); ctx.stroke();
      ctx.setLineDash([]); ctx.globalAlpha = 1;
      if (c.pos) dibujados.push({ polis: [[0, 1, 2, 3, 7, 6, 5, 4].map(i => esq[i])], c, libre: true });
      continue;
    }
    const polis = [];
    for (const [idx, n] of CARAS) {
      const nzr = n[0] * syw + n[2] * cyw;
      if (nzr * cp + n[1] * sp <= 0) continue;          // cara de espaldas a la cámara
      const luz = 0.55 + 0.5 * Math.max(0, n[0] * LUZ[0] + n[1] * LUZ[1] + n[2] * LUZ[2]);
      const pts = idx.map(i => esq[i]); poligono(pts);
      ctx.globalAlpha = c.alpha; ctx.fillStyle = sombra(c.color, luz); ctx.fill();
      if (c.tipo === 'p' || c.tipo === 'b') { ctx.strokeStyle = 'rgba(15,23,42,.28)'; ctx.lineWidth = .6; ctx.stroke(); }
      ctx.globalAlpha = 1; polis.push(pts);
    }
    if (c.tipo === 'p' && cam.zoom > 22) {             // film stretch
      const yb = c.y0 + (c.y1 - c.y0) * .55, a = proyectar(c.x0, yb, c.z1), b = proyectar(c.x1, yb, c.z1);
      ctx.strokeStyle = 'rgba(255,255,255,.35)'; ctx.lineWidth = Math.max(1, cam.zoom * .06);
      ctx.beginPath(); ctx.moveTo(a[0], a[1]); ctx.lineTo(b[0], b[1]); ctx.stroke();
    }
    if (c.pos || c.zona) dibujados.push({ polis, c });
  }
  // 3) etiquetas
  const ocup = [], orden = { rack: 0, zona: 1, col: 2, n: 3 };
  [...etiquetas].sort((a, b) => orden[a.tipo] - orden[b.tipo]).forEach(e => {
    if (e.tipo === 'col' && cam.zoom < (filtroRack ? 14 : 30)) return;
    const [sx, sy] = proyectar(e.x, e.y, e.z);
    if (sx < -60 || sy < -30 || sx > ancho + 60 || sy > alto + 30) return;
    ctx.font = { rack: '700 13px', zona: '700 12px', col: '600 10px', n: '700 10.5px' }[e.tipo] + ' Segoe UI, Arial';
    const w = ctx.measureText(e.txt).width + 14, h = e.tipo === 'col' ? 17 : 22;
    if (ocup.some(r => sx - w / 2 < r[2] && sx + w / 2 > r[0] && sy - h / 2 < r[3] && sy + h / 2 > r[1])) return;
    ocup.push([sx - w / 2, sy - h / 2, sx + w / 2, sy + h / 2]);
    ctx.fillStyle = { rack: 'rgba(15,118,110,.95)', zona: 'rgba(30,41,59,.88)', col: 'rgba(255,255,255,.92)', n: 'rgba(255,255,255,.9)' }[e.tipo];
    ctx.beginPath(); ctx.roundRect(sx - w / 2, sy - h / 2, w, h, e.tipo === 'rack' ? 11 : 5); ctx.fill();
    if (e.tipo === 'col' || e.tipo === 'n') { ctx.strokeStyle = '#cbd5e1'; ctx.lineWidth = 1; ctx.stroke(); }
    ctx.fillStyle = (e.tipo === 'rack' || e.tipo === 'zona') ? '#ffffff' : '#0f172a';
    ctx.textAlign = 'center'; ctx.textBaseline = 'middle'; ctx.fillText(e.txt, sx, sy + 1);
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
function tocar(x, y) {
  // primero lo sólido (pallets); una posición libre solo si no hay nada delante
  let libre = null;
  for (let i = dibujados.length - 1; i >= 0; i--) {
    if (!dibujados[i].polis.some(p => dentro([x, y], p))) continue;
    if (!dibujados[i].libre) return dibujados[i].c;
    if (!libre) libre = dibujados[i].c;
  }
  return libre;
}

// ---------------------------------------------------------------- interacción
let arr = null;
const local = e => { const r = cv.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
cv.addEventListener('contextmenu', e => e.preventDefault());
cv.addEventListener('pointerdown', e => {
  arr = { x: e.clientX, y: e.clientY, mover: e.button === 2 || e.shiftKey, movido: false };
  cv.setPointerCapture(e.pointerId); cv.classList.add('arrastrando');
});
cv.addEventListener('pointermove', e => {
  if (arr) {
    const dx = e.clientX - arr.x, dy = e.clientY - arr.y;
    if (Math.abs(dx) + Math.abs(dy) > 2) arr.movido = true;
    if (arr.mover) { cam.px += dx; cam.py += dy; }
    else { cam.yaw += dx * 0.006; cam.pitch = Math.max(0.08, Math.min(1.55, cam.pitch + dy * 0.005)); }
    arr.x = e.clientX; arr.y = e.clientY; $('#tip').style.display = 'none'; pedirDibujo(); return;
  }
  const c = tocar(...local(e)), tip = $('#tip');
  if (!c) { tip.style.display = 'none'; return; }
  tip.innerHTML = resumenCaja(c);
  tip.style.display = 'block';
  tip.style.left = Math.min(e.clientX + 14, innerWidth - 290) + 'px';
  tip.style.top = Math.min(e.clientY + 14, innerHeight - 120) + 'px';
});
cv.addEventListener('pointerup', e => {
  cv.classList.remove('arrastrando');
  if (arr && !arr.movido) {
    const c = tocar(...local(e));
    if (c && c.pos) mostrarDetalle(c.pos); else if (c && c.zona) mostrarZona(c.zona); else cerrarDetalle();
  }
  arr = null;
});
cv.addEventListener('mouseleave', () => $('#tip').style.display = 'none');
cv.addEventListener('wheel', e => {
  e.preventDefault();
  const f = Math.exp(-e.deltaY * 0.0012), z0 = cam.zoom, [lx, ly] = local(e);
  cam.zoom = Math.max(2, Math.min(160, cam.zoom * f));
  const k = cam.zoom / z0, mx = lx - ancho / 2, my = ly - alto / 2;
  cam.px = mx - (mx - cam.px) * k; cam.py = my - (my - cam.py) * k;
  pedirDibujo();
}, { passive: false });
function nombrePos(p) {
  return p.esArena ? (p.esCol ? `${BLOQUES[p.arena].nom} · sector ${p.fila} · columna ${p.posn}` : `${BLOQUES[p.arena].nom} · fila ${p.fila} · posición ${p.posn}`)
                   : `Rack ${p.rack} · columna ${p.col} · nivel ${p.niv} (${p.niv <= 1 ? 'picking' : 'reserva'})`;
}
function resumenCaja(c) {
  if (c.zona) return `<b>${c.zona.nom}</b><br>${c.zona.lista.length} LPN` + (c.it ? `<br>${c.it.lpn} · ${c.it.sku}` : '');
  const p = c.pos;
  if (!p.items.length) return `<b>${p.cod}</b><br>${nombrePos(p)}<br><span style="color:#94a3b8">Libre</span>`;
  const it = c.it || p.items[0], un = p.items.reduce((a, i) => a + i.un, 0);
  return `<b>${p.cod}</b> · ${nombrePos(p)}<br>${p.items.length > 1 ? p.items.length + ' LPN · ' : ''}${it.sku} · ${un.toLocaleString('es-CL')} UN<br><span style="color:#94a3b8">${it.d}</span>`;
}
function fila(a, b) { return `<div class="fila"><span>${a}</span><span>${b}</span></div>`; }
function mostrarDetalle(p) {
  seleccion = p; construir(); pedirDibujo();
  const el = $('#detalle');
  el.innerHTML = `<span class="x" onclick="cerrarDetalle()">✕</span><h3>${p.cod}</h3>
    <div style="color:#5b6676;margin-bottom:8px">${nombrePos(p)}${p.esArena ? ` · ${new Set(p.items.map(i => i.lpn || i.sku)).size} de ${p.cap} pallets` : ''}</div>` +
    (p.items.length ? p.items.map(i => {
      const d = diasVence(i.v);
      return `<div class="item"><b>${i.sku}</b><div style="color:#5b6676;font-size:12px;margin-bottom:4px">${i.d}</div>` +
        fila('LPN', i.lpn) + fila('Unidades', i.un.toLocaleString('es-CL') + (i.cj ? ` (${i.cj} cajas)` : '')) +
        fila('Lote', i.lote) + fila('Vencimiento', i.v + (d === null ? '' : ` · ${d < 0 ? 'vencido' : d + ' días'}`)) +
        fila('Calidad', i.qa) + '</div>';
    }).join('') : '<div class="vacio">Libre: sin LPN en el WMS.</div>');
  el.style.display = 'block';
}
function mostrarZona(z) {
  seleccion = null; construir(); pedirDibujo();
  const el = $('#detalle');
  el.innerHTML = `<span class="x" onclick="cerrarDetalle()">✕</span><h3>${z.nom}</h3><div style="color:#5b6676;margin-bottom:8px">${z.lista.length} LPN</div>` +
    z.lista.slice(0, 150).map(i => `<div class="item">${fila(i.lpn, (i.un || 0).toLocaleString('es-CL') + ' UN')}<div style="font-size:12px">${i.sku} · <span style="color:#5b6676">${i.d || ''}</span></div></div>`).join('');
  el.style.display = 'block';
}
function cerrarDetalle() { seleccion = null; $('#detalle').style.display = 'none'; construir(); pedirDibujo(); }
window.cerrarDetalle = cerrarDetalle;

const VISTAS = { iso: [-0.72, 0.7], planta: [0, 1.55], frente: [0, 0.2] };
document.querySelectorAll('[data-vista]').forEach(b => b.onclick = () => {
  document.querySelectorAll('[data-vista]').forEach(x => x.classList.toggle('on', x === b));
  [cam.yaw, cam.pitch] = VISTAS[b.dataset.vista];
  centrar(); pedirDibujo();
});
$('#reset').onclick = () => { centrar(); pedirDibujo(); };
document.querySelectorAll('[data-modo]').forEach(b => b.onclick = () => {
  document.querySelectorAll('[data-modo]').forEach(x => x.classList.toggle('on', x === b));
  modo = b.dataset.modo; construir(); pintarLeyenda(); pedirDibujo();
});
$('#buscar').oninput = e => {
  busqueda = e.target.value.trim().toUpperCase();
  const res = $('#resultados');
  if (!busqueda) { res.innerHTML = ''; } else {
    const hits = [...posiciones.values(), ...arenas.values()].filter(p => (p.items.length && p.items.some(coincide)) || p.cod.includes(busqueda));
    res.innerHTML = `${hits.length} posición(es)` + hits.slice(0, 12).map(p =>
      `<div data-cod="${p.cod}">${p.cod} · ${p.items[0] ? p.items[0].sku + ' · ' + p.items.reduce((a, i) => a + i.un, 0) + ' UN' : 'libre'}</div>`).join('');
    res.querySelectorAll('[data-cod]').forEach(d => d.onclick = () => irA(posiciones.get(d.dataset.cod) || arenas.get(d.dataset.cod)));
  }
  construir(); pintarLeyenda(); pedirDibujo();
};
function irA(p) {
  if (p.esArena) {
    if (filtroRack) { filtroRack = null; pintarRacks(); construir(); }
    cam.cx = p.x + CEL / 2; cam.cy = 0.8; cam.cz = p.z + p.fondo * CEL / 2;
    cam.px = 0; cam.py = 0; cam.zoom = Math.max(cam.zoom, 42);
    return mostrarDetalle(p);
  }
  const r = infoRack[p.rack];
  if (filtroRack && filtroRack !== p.rack) { filtroRack = null; pintarRacks(); }
  cam.cx = (p.col - 0.5) * W; cam.cy = (p.niv - 0.5) * H; cam.cz = r.idx * PASO_Z + PROF / 2;
  cam.px = 0; cam.py = 0; cam.zoom = Math.max(cam.zoom, 42);
  mostrarDetalle(p);
}
function pintarRacks() {
  const el = $('#racks');
  el.innerHTML = `<div class="rack ${!filtroRack ? 'on' : ''}" data-r=""><span class="l">⌂</span><span style="flex:1">Toda la bodega</span></div>` +
    letras.map(l => {
      const r = infoRack[l], pc = r.total ? Math.round(r.ocup * 100 / r.total) : 0;
      return `<div class="rack ${filtroRack === l ? 'on' : ''}" data-r="${l}"><span class="l">${l}</span><span class="barra"><i style="width:${pc}%"></i></span><span class="p">${r.ocup}/${r.total} · ${pc}%</span></div>`;
    }).join('') +
    Object.entries(BLOQUES).filter(([k, b]) => b.pos).map(([k, b]) => {
      const pc = Math.round(b.ocup * 100 / b.pos), col = k === 'ME' ? '#dc2626' : '#a16207';
      return `<div class="rack" title="${b.nom}"><span class="l" style="color:${col}">${k}</span><span class="barra"><i style="width:${pc}%;background:${col}"></i></span><span class="p">${b.ocup}/${b.pos} · ${pc}%</span></div>`;
    }).join('');
  el.querySelectorAll('[data-r]').forEach(d => d.onclick = () => {
    filtroRack = d.dataset.r || null; pintarRacks(); construir(); centrar();
    pedirDibujo();
  });
}
// ---------------------------------------------------------------- inicio
const total = posiciones.size, ocup = [...posiciones.values()].filter(p => p.items.length).length;
$('#k_ocup').textContent = total ? Math.round(ocup * 100 / total) + '%' : '–';
$('#k_pos').textContent = ocup + ' / ' + total;
$('#k_lpn').textContent = D.stock.filter(i => !i.u.startsWith('ZONA')).length.toLocaleString('es-CL');
$('#k_and').textContent = D.anden.length.toLocaleString('es-CL');
redimensionar(); centrar(); construir(); pintarRacks(); pintarLeyenda(); pedirDibujo();
addEventListener('resize', () => { redimensionar(); centrar(); pedirDibujo(); });
</script>
</body>
</html>
"""
