"""Gemelo digital profesional de la Bodega Santiago (motor Three.js / WebGL).

Dibuja la nave según el layout de Planificación (Bodega 1 y Bodega 2, racks muro derecho,
centrales, junto a Bodega 2 y en filas, picking, carga y descarga, andenes, oficinas, puertas)
con sombras y perspectiva real, y pone encima los datos vivos del WMS: cada pallet en su
posición, coloreado por SKU, zona, vencimiento o calidad, buscador, detalle y ocupación.

Three.js se descarga de internet (jsDelivr) al abrir la página. Si no carga (sin internet,
bloqueo o PC sin WebGL), la misma página abre el gemelo básico (motor Canvas, sin internet).

El acomodo de cada rack está en LAYOUT (dentro de la plantilla): cambiar ahí si un rack
cambia de lugar.
"""
import base64
import json


def envolver_con_respaldo(datos: dict, html_basico: str) -> str:
    """Página profesional con el gemelo básico incrustado como respaldo."""
    respaldo = base64.b64encode(html_basico.encode("utf-8")).decode("ascii")
    return (PLANTILLA_PRO
            .replace("__DATOS__", json.dumps(datos, ensure_ascii=False).replace("</", "<\\/"))
            .replace("__RESPALDO__", respaldo))


PLANTILLA_PRO = r"""<!doctype html>
<html lang="es">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Gemelo digital · LUDIPEK WMS</title>
<script type="importmap">
{ "imports": { "three": "https://cdn.jsdelivr.net/npm/three@0.160.0/build/three.module.js",
               "three/addons/": "https://cdn.jsdelivr.net/npm/three@0.160.0/examples/jsm/" } }
</script>
<style>
  :root { --tinta:#0f172a; --t2:#475569; --t3:#94a3b8; --borde:rgba(15,23,42,.10); --acento:#0f766e; --acento2:#ccfbf1;
          --serif: "Iowan Old Style","Palatino Linotype",Palatino,Georgia,serif; }
  * { box-sizing:border-box; }
  html,body { margin:0; height:100%; overflow:hidden; color:var(--tinta);
              font:13px/1.4 "Segoe UI",Roboto,Arial,sans-serif; background:#4a5161; }
  #lienzo { position:fixed; inset:0; }
  #lienzo canvas { display:block; width:100%; height:100%; outline:none; }
  #cargando { position:fixed; inset:0; display:flex; align-items:center; justify-content:center; color:#e2e8f0;
              font-size:14px; letter-spacing:.3px; background:radial-gradient(circle at 50% 40%, #5a6273, #3c4250); z-index:9; }
  #cargando i { width:18px; height:18px; border:2px solid rgba(255,255,255,.25); border-top-color:#fff; border-radius:50%;
                margin-right:10px; animation:g 1s linear infinite; }
  @keyframes g { to { transform:rotate(360deg); } }
  .vidrio { background:rgba(255,255,255,.93); border:1px solid rgba(255,255,255,.6); border-radius:14px;
            box-shadow:0 12px 40px rgba(2,6,23,.28); backdrop-filter:blur(8px); }
  #titulo { position:fixed; top:16px; left:16px; padding:12px 16px; z-index:3; }
  #titulo h1 { margin:0; font:italic 600 22px/1.15 var(--serif); }
  #titulo .sub { color:var(--t2); font-size:12px; margin-top:3px; }
  #panel { position:fixed; top:16px; right:16px; bottom:16px; width:330px; overflow:auto; padding:16px; z-index:3; }
  #panel h2 { font-size:11px; text-transform:uppercase; letter-spacing:.8px; color:var(--t3); margin:18px 0 8px; font-weight:600; }
  #panel h2:first-child { margin-top:0; }
  .kpis { display:grid; grid-template-columns:1fr 1fr; gap:8px; }
  .kpi { border:1px solid var(--borde); border-radius:10px; padding:8px 10px; background:#fff; }
  .kpi b { display:block; font-size:19px; font-weight:700; }
  .kpi span { color:var(--t2); font-size:11px; }
  input { width:100%; background:#f8fafc; color:var(--tinta); border:1px solid #dbe1e8; border-radius:9px; padding:8px 10px; font:inherit; }
  input:focus { outline:none; border-color:var(--acento); }
  .chip { border:1px solid #dbe1e8; border-radius:8px; padding:5px 10px; font-size:12px; cursor:pointer; display:inline-block; margin:0 4px 5px 0; background:#fff; user-select:none; }
  .chip.on { background:var(--acento2); color:#115e59; border-color:var(--acento); }
  #resultados { margin-top:6px; color:var(--t2); font-size:12px; }
  #resultados div, .lista div { padding:4px 6px; border-radius:6px; cursor:pointer; color:var(--tinta); }
  #resultados div:hover, .lista div:hover { background:#f1f5f9; }
  .ley { display:flex; align-items:center; gap:8px; margin:5px 0; color:var(--t2); font-size:12px; }
  .ley i { width:22px; height:14px; border-radius:3px; display:inline-block; flex:none; }
  .rack { display:flex; align-items:center; gap:8px; padding:5px 6px; border-radius:8px; cursor:pointer; }
  .rack:hover, .rack.on { background:#f0fdfa; }
  .rack .l { width:30px; font-weight:700; }
  .rack .n { flex:1.3; font-size:11.5px; color:var(--t2); white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
  .rack .barra { flex:1; height:6px; border-radius:3px; background:#e2e8f0; overflow:hidden; }
  .rack .barra i { display:block; height:100%; background:var(--acento); }
  .rack .p { width:64px; text-align:right; color:var(--t2); font-size:11.5px; }
  #detalle { border:1px solid var(--borde); border-radius:10px; padding:12px; display:none; margin-top:12px; background:#fff; }
  #detalle h3 { margin:0 0 2px; font-size:17px; }
  #detalle .item { border-top:1px solid #eef2f6; padding:9px 0; }
  #detalle .item:first-of-type { border-top:none; }
  #detalle .fila { display:flex; justify-content:space-between; gap:10px; font-size:12px; }
  #detalle .fila span:first-child { color:var(--t2); }
  .vacio { color:var(--t3); font-size:12px; }
  .x { float:right; cursor:pointer; color:var(--t3); }
  #barra { position:fixed; left:calc(50% - 165px); transform:translateX(-50%); bottom:18px; display:flex; align-items:center; gap:14px; z-index:3; }
  .pildora { display:flex; background:rgba(15,23,42,.88); border-radius:999px; padding:4px; }
  .pildora button { background:transparent; color:#e2e8f0; border:none; border-radius:999px; padding:8px 16px; font:600 13px "Segoe UI",Arial; cursor:pointer; }
  .pildora button.on { background:#fff; color:#0f172a; }
  #ayuda { color:#e2e8f0; font-size:12px; text-shadow:0 1px 2px rgba(0,0,0,.4); white-space:nowrap; }
  #tip { position:fixed; pointer-events:none; background:rgba(15,23,42,.95); color:#f8fafc; border-radius:9px; padding:8px 11px;
         font-size:12px; display:none; max-width:300px; z-index:6; box-shadow:0 8px 24px rgba(0,0,0,.3); }
  #etqs { position:fixed; inset:0; pointer-events:none; z-index:2; overflow:hidden; }
  .e { position:absolute; transform:translate(-50%,-50%); white-space:nowrap; }
  .e.grupo { font:italic 500 14px var(--serif); background:rgba(255,255,255,.95); color:#1e293b; padding:4px 10px; border-radius:7px;
             box-shadow:0 2px 8px rgba(0,0,0,.18); }
  .e.titulo { font:italic 400 30px var(--serif); color:#1e293b; text-shadow:0 1px 0 rgba(255,255,255,.7); }
  .e.verde { font:700 11.5px "Segoe UI",Arial; background:#16a34a; color:#fff; padding:3px 9px; border-radius:5px; box-shadow:0 2px 6px rgba(0,0,0,.2); }
  .e.oscuro { font:700 11.5px "Segoe UI",Arial; background:#1e293b; color:#fff; padding:3px 9px; border-radius:5px; }
  .e.rack { font:700 12px "Segoe UI",Arial; background:#0f766e; color:#fff; padding:2px 9px; border-radius:999px; box-shadow:0 2px 6px rgba(0,0,0,.25); }
  .e.col { font:600 10px "Segoe UI",Arial; background:rgba(255,255,255,.92); color:#0f172a; padding:1px 5px; border-radius:4px; border:1px solid #cbd5e1; }
  .e.zona { font:600 11.5px "Segoe UI",Arial; background:rgba(15,23,42,.86); color:#fff; padding:3px 9px; border-radius:6px; }
  @media (max-width: 900px) {
    #panel { top:auto; height:42%; left:8px; right:8px; bottom:8px; width:auto; }
    #barra { left:50%; bottom:calc(42% + 18px); } #ayuda { display:none; }
    #titulo h1 { font-size:18px; }
  }
</style>
</head>
<body>
<div id="cargando"><i></i>Cargando el gemelo digital…</div>
<div id="lienzo"></div>
<div id="etqs"></div>
<div id="titulo" class="vidrio"><h1>Gemelo digital · <span id="bod"></span></h1><div class="sub" id="gen"></div></div>
<div id="panel" class="vidrio">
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
  <h2>Color de la carga</h2>
  <div id="modos"><span class="chip on" data-modo="real">Realista</span><span class="chip" data-modo="sku">Por SKU</span><span class="chip" data-modo="zona">Zona</span><span class="chip" data-modo="venc">Vencimiento</span><span class="chip" data-modo="qa">Calidad</span></div>
  <span class="chip" id="libres">Resaltar posiciones libres</span>
  <div id="leyenda"></div>
  <h2>Racks y zonas</h2>
  <div id="racks"></div>
  <div id="fuera"></div>
</div>
<div id="barra"><div class="pildora"><button data-cam="iso" class="on">3D</button><button data-cam="planta">Planta</button><button data-cam="anden">Desde el andén</button></div>
  <span id="ayuda">Arrastra para girar · rueda para acercar · clic derecho para mover · clic: detalle</span></div>
<div id="tip"></div>

<script>
// ------------------------------------------------------------ respaldo: gemelo básico sin internet
window.__RESPALDO = "__RESPALDO__";
window.abrirRespaldo = function (motivo) {
  if (window.__gemeloListo || window.__respaldoAbierto) return;
  window.__respaldoAbierto = true;
  try { console.warn('Gemelo: se abre el modo básico.', motivo || ''); } catch (e) {}
  const b = atob(window.__RESPALDO), u = new Uint8Array(b.length);
  for (let i = 0; i < b.length; i++) u[i] = b.charCodeAt(i);
  const html = new TextDecoder('utf-8').decode(u);
  document.open(); document.write(html); document.close();
};
(function () {
  try { const c = document.createElement('canvas'); if (!(c.getContext('webgl2') || c.getContext('webgl'))) return window.abrirRespaldo('sin WebGL'); }
  catch (e) { return window.abrirRespaldo('sin WebGL'); }
  setTimeout(() => window.abrirRespaldo('Three.js no cargó a tiempo'), 20000);
})();
</script>

<script type="module">
let THREE, OrbitControls;
try {
  THREE = await import('three');
  ({ OrbitControls } = await import('three/addons/controls/OrbitControls.js'));
} catch (e) { window.abrirRespaldo(e); throw e; }
try { iniciar(); window.__gemeloListo = true; document.getElementById('cargando').remove(); }
catch (e) { console.error(e); window.__gemeloListo = false; window.abrirRespaldo(e); }

function iniciar() {
const D = __DATOS__;
const $ = s => document.querySelector(s);
$('#bod').textContent = D.bodega;
$('#gen').textContent = 'Actualizado ' + D.generado + ' · ubicaciones y stock del WMS';

// ================================================================ datos del WMS
const W = 1.3, PROF = 1.1, H = 1.7, PAS = 3.3;         // columna, fondo del rack, alto de nivel, pasillo
const ALTO_PAL = 1.25;
function diasVence(v) { const m = /^(\d{2})[-\/](\d{2})[-\/](\d{4})/.exec(v || ''); return m ? Math.round((new Date(+m[3], +m[2] - 1, +m[1]) - new Date()) / 864e5) : null; }
const posiciones = new Map();   // A-01-02 -> {cod, rack, col, niv, items}
const arenas = new Map();       // MK-01-03 -> {cod, arena, fila, posn, items}
const zonasStock = { 'ZONA-PICKING': [], 'ZONA-MERMA': [], 'FARMACIA': [], 'ESTANTE-GIWI': [] };
const fuera = new Map();
function pos(cod) {
  if (posiciones.has(cod)) return posiciones.get(cod);
  if (/^(MK|ME|BE)-/.test(cod)) return null;
  const m = /^([A-Z]+)-?(\d{1,3})-(\d{1,2})/.exec(cod); if (!m) return null;
  const p = { cod, rack: m[1], col: +m[2], niv: +m[3], items: [], tipo: 'rack' }; posiciones.set(cod, p); return p;
}
function arena(cod) {
  if (arenas.has(cod)) return arenas.get(cod);
  const m = /^(MK|ME|BE)-(\d{2})-(\d{2})$/.exec(cod); if (!m) return null;
  const a = { cod, arena: m[1], fila: +m[2], posn: +m[3], items: [], tipo: 'arena' }; arenas.set(cod, a); return a;
}
D.ubicaciones.forEach(u => { if (!arena(u) && !pos(u) && !/^ZONA|^FARMACIA|^ESTANTE/.test(u)) fuera.set(u, []); });
D.stock.forEach(it => {
  const u = it.u;
  for (const z in zonasStock) if (u.startsWith(z)) return zonasStock[z].push(it);
  const a = arena(u); if (a) return a.items.push(it);
  const p = pos(u); if (p) return p.items.push(it);
  if (!fuera.has(u)) fuera.set(u, []); fuera.get(u).push(it);
});
const letras = [...new Set([...posiciones.values()].map(p => p.rack))].sort();
const infoRack = {};
letras.forEach(l => {
  const ps = [...posiciones.values()].filter(p => p.rack === l);
  infoRack[l] = { l, cols: Math.max(1, ...ps.map(p => p.col)), nivs: Math.max(1, ...ps.map(p => p.niv)), total: ps.length, ocup: ps.filter(p => p.items.length).length };
});

// ================================================================ LAYOUT de Santiago (según foto de Planificación)
// x = largo de la nave (Bodega 2 a la izquierda, andenes a la derecha) · z = fondo (muro derecho atrás, z = 0)
// Cada rack: origen (esquina), u = sentido de las columnas (01 → n), n = hacia su pasillo.
const GRUPO = { A: 'Racks muro derecho', B: 'Racks centrales', C: 'Racks centrales', D: 'Racks junto a Bodega 2' };
const nomGrupo = l => GRUPO[l] || 'Racks en filas';
const largo = l => (infoRack[l] ? infoRack[l].cols : 0) * W;
const CEL = 1.3;
const BLOQ = { MK: { nom: 'Arena Marketing', fondo: 8, corte: 6 }, BE: { nom: 'Arena Bodega E', fondo: 10, corte: 11 }, ME: { nom: 'Mermas arena', fondo: 1 } };
const nCols = k => Math.max(0, ...[...arenas.values()].filter(a => a.arena === k).map(a => a.posn));
const nFilas = k => Math.max(0, ...[...arenas.values()].filter(a => a.arena === k).map(a => a.fila));
const anchoBE = nCols('BE') * CEL + (nCols('BE') >= BLOQ.BE.corte ? 1.5 : 0);
const ANCHO_B2 = Math.max(20, anchoBE + 5);           // Bodega 2 (arena Bodega E)
const XR0 = ANCHO_B2 + 4;                              // inicio de Bodega 1
const RACKS = {};
function ponerRack(l, ox, oz, eje, frente) {           // eje 'x' o 'z'; frente +1 / -1 (lado del pasillo)
  const u = eje === 'x' ? [1, 0] : [0, 1], n = eje === 'x' ? [0, frente] : [frente, 0];
  RACKS[l] = { l, ox, oz, u, n, eje, frente };
}
const zA = 0.6, zB = zA + PROF + PAS, zC = zB + PROF + 0.15, zFrente = zC + PROF + 5.5;
if (infoRack.A) ponerRack('A', XR0, zA, 'x', 1);
const xD = XR0 + 1.5;
if (infoRack.D) ponerRack('D', xD, zB, 'x', -1);
const xBC = infoRack.D ? xD + largo('D') + 3.5 : XR0 + 3;
if (infoRack.B) ponerRack('B', xBC, zB, 'x', -1);
if (infoRack.C) ponerRack('C', xBC, zC, 'x', 1);
// Arena Marketing y sus mermas: al inicio de Bodega 1, frente a los racks centrales
BLOQ.MK.x0 = XR0 + 1; BLOQ.MK.z0 = zFrente;
BLOQ.ME.x0 = XR0 + 1; BLOQ.ME.z0 = zFrente + (nCols('MK') ? BLOQ.MK.fondo * CEL + 3 : 0);
BLOQ.BE.x0 = 2; BLOQ.BE.z0 = 7.5;
const anchoMK = Math.max(nCols('MK') * CEL + (nCols('MK') >= 6 ? 1.5 : 0), nCols('ME') * CEL);
// Racks en filas (perpendiculares) en la Bodega 1: de a pares espalda con espalda
const enFilas = letras.filter(l => !['A', 'B', 'C', 'D'].includes(l));
let xF = XR0 + 1 + (anchoMK ? anchoMK + 5 : 0);
enFilas.forEach((l, i) => {
  if (i % 2 === 0) { ponerRack(l, xF, zFrente, 'z', -1); xF += PROF + 0.15; }
  else { ponerRack(l, xF, zFrente, 'z', 1); xF += PROF + PAS; }
});
if (enFilas.length % 2) xF += PAS;
const largoFilas = Math.max(0, ...enFilas.map(largo));
const finRacks = Math.max(XR0 + largo('A'), xBC + Math.max(largo('B'), largo('C')), xF);
const XPK = finRacks + 4;                              // picking, carga y descarga
const LX = XPK + 26;                                   // largo total de la nave
const fondoMK = nCols('MK') ? BLOQ.MK.fondo * CEL + (nCols('ME') ? 3 + nFilas('ME') * CEL : 0) : 0;
const LZ = Math.max(zFrente + Math.max(largoFilas, fondoMK, 16) + 5, 34, BLOQ.BE.z0 + BLOQ.BE.fondo * CEL * (nCols('BE') ? 1 : 0) + 8);
// Áreas de piso
const AREAS = {
  picking1: { x0: XPK, z0: LZ - 15, x1: XPK + 9, z1: LZ - 3, nom: 'Picking' },
  picking2: { x0: XPK, z0: LZ - 29, x1: XPK + 9, z1: LZ - 17, nom: 'Picking farmacia y Giwi' },
  carga: { x0: XPK + 11, z0: 10, x1: LX - 1.5, z1: LZ - 9, nom: 'Carga y descarga' },
  residuos: { x0: XPK + 11, z0: 2, x1: XPK + 18, z1: 7.5, nom: 'Residuos · mermas' },
};

// ================================================================ escena
const cont = $('#lienzo');
const renderer = new THREE.WebGLRenderer({ antialias: true, powerPreference: 'high-performance' });
renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
renderer.setSize(innerWidth, innerHeight);
renderer.outputColorSpace = THREE.SRGBColorSpace;
renderer.toneMapping = THREE.ACESFilmicToneMapping; renderer.toneMappingExposure = 1.05;
renderer.shadowMap.enabled = true; renderer.shadowMap.type = THREE.PCFSoftShadowMap;
cont.appendChild(renderer.domElement);
const scene = new THREE.Scene();
scene.background = new THREE.Color('#4a5161');
scene.fog = new THREE.Fog('#4a5161', 320, 800);
const camera = new THREE.PerspectiveCamera(38, innerWidth / innerHeight, 0.5, 900);
const controls = new OrbitControls(camera, renderer.domElement);
controls.enableDamping = true; controls.dampingFactor = 0.08; controls.maxPolarAngle = Math.PI * 0.495;
controls.minDistance = 6; controls.maxDistance = 320; controls.screenSpacePanning = true;

scene.add(new THREE.HemisphereLight('#ffffff', '#b8c0cc', 1.25));
const sol = new THREE.DirectionalLight('#ffffff', 2.1);
sol.position.set(LX * 0.35, 70, LZ + 45); sol.target.position.set(LX / 2, 0, LZ / 2);
sol.castShadow = true; sol.shadow.mapSize.set(4096, 4096); sol.shadow.bias = -0.0004; sol.shadow.normalBias = 0.03;
const sc = sol.shadow.camera; const R = Math.max(LX, LZ) * 0.75;
sc.left = -R; sc.right = R; sc.top = R; sc.bottom = -R; sc.near = 10; sc.far = 260;
scene.add(sol, sol.target);

const caja = new THREE.BoxGeometry(1, 1, 1);
const mat = (c, o) => new THREE.MeshStandardMaterial(Object.assign({ color: c, roughness: .85, metalness: 0 }, o || {}));
function bloque(x0, y0, z0, x1, y1, z1, m, sombra = true) {
  const me = new THREE.Mesh(caja, m); me.scale.set(x1 - x0, y1 - y0, z1 - z0);
  me.position.set((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2); me.castShadow = sombra; me.receiveShadow = true; scene.add(me); return me;
}
function plano(x0, z0, x1, z1, color, y = 0.012, o) {
  const me = new THREE.Mesh(new THREE.PlaneGeometry(x1 - x0, z1 - z0), new THREE.MeshStandardMaterial(Object.assign({ color, roughness: 1 }, o || {})));
  me.rotation.x = -Math.PI / 2; me.position.set((x0 + x1) / 2, y, (z0 + z1) / 2); me.receiveShadow = true; scene.add(me); return me;
}
function marco(x0, z0, x1, z1, color, ancho = 0.12, y = 0.02) {   // líneas pintadas en el piso
  plano(x0, z0, x1, z0 + ancho, color, y); plano(x0, z1 - ancho, x1, z1, color, y);
  plano(x0, z0, x0 + ancho, z1, color, y); plano(x1 - ancho, z0, x1, z1, color, y);
}
// Lote instanciado (muchas cajas iguales en una sola llamada de dibujo)
class Lote {
  constructor(m, sombra = true) { this.m = m; this.l = []; this.sombra = sombra; }
  add(x0, y0, z0, x1, y1, z1, ref, color) { this.l.push({ x0, y0, z0, x1, y1, z1, ref, color }); return this.l.length - 1; }
  armar() {
    const n = Math.max(1, this.l.length), me = new THREE.InstancedMesh(caja, this.m, n);
    const M = new THREE.Matrix4(), q = new THREE.Quaternion(), p = new THREE.Vector3(), s = new THREE.Vector3(), c = new THREE.Color();
    this.l.forEach((b, i) => {
      p.set((b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2, (b.z0 + b.z1) / 2); s.set(b.x1 - b.x0, b.y1 - b.y0, b.z1 - b.z0);
      M.compose(p, q, s); me.setMatrixAt(i, M); if (b.color) me.setColorAt(i, c.set(b.color));
    });
    if (!this.l.length) { M.makeScale(0, 0, 0); me.setMatrixAt(0, M); }
    me.count = this.l.length; me.castShadow = this.sombra; me.receiveShadow = true; me.instanceMatrix.needsUpdate = true;
    if (me.instanceColor) me.instanceColor.needsUpdate = true;
    this.mesh = me; scene.add(me); return me;
  }
  color(i, col) { this.mesh.setColorAt(i, new THREE.Color(col)); }
}
// Textura de caja de cartón con cinta (se tiñe con el color del modo)
function texturaCarton() {
  const cv = document.createElement('canvas'); cv.width = cv.height = 128; const g = cv.getContext('2d');
  g.fillStyle = '#ffffff'; g.fillRect(0, 0, 128, 128);
  g.strokeStyle = 'rgba(0,0,0,.10)'; g.lineWidth = 2;
  for (let i = 0; i <= 128; i += 43) { g.beginPath(); g.moveTo(i, 0); g.lineTo(i, 128); g.stroke(); g.beginPath(); g.moveTo(0, i); g.lineTo(128, i); g.stroke(); }
  g.fillStyle = 'rgba(255,255,255,.55)'; g.fillRect(0, 58, 128, 12);
  const t = new THREE.CanvasTexture(cv); t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = 4; return t;
}
const matCarga = new THREE.MeshStandardMaterial({ color: '#ffffff', map: texturaCarton(), roughness: .9 });

// --- nave: losa, borde, líneas y zonas de seguridad
bloque(-1.5, -0.5, -1.5, LX + 1.5, 0, LZ + 1.5, mat('#f4f5f7', { roughness: .95 }), false);
bloque(-1.5, 0, -1.5, LX + 1.5, 0.35, -1.2, mat('#e6e8ec'));
bloque(-1.5, 0, LZ + 1.2, LX + 1.5, 0.35, LZ + 1.5, mat('#e6e8ec'));
bloque(-1.5, 0, -1.2, -1.2, 0.35, LZ + 1.2, mat('#e6e8ec'));
bloque(LX + 1.2, 0, -1.2, LX + 1.5, 0.35, LZ + 1.2, mat('#e6e8ec'));
// patio exterior de andenes y estacionamientos
plano(LX + 1.5, -6, LX + 34, LZ + 8, '#d7dadf', -0.02);
// separación Bodega 2 / Bodega 1
bloque(ANCHO_B2 + 1, 0, -1.2, ANCHO_B2 + 1.25, 2.6, LZ * 0.42, mat('#e2e5ea'));
bloque(ANCHO_B2 + 1, 0, LZ * 0.62, ANCHO_B2 + 1.25, 2.6, LZ + 1.2, mat('#e2e5ea'));
plano(XR0 - 2, zFrente - 3.2, finRacks + 1, zFrente - 3.05, '#facc15');     // pasillo principal
plano(-0.5, LZ - 1.6, LX - 0.5, LZ - 1.45, '#facc15');
plano(XPK - 1.6, 1, XPK - 1.45, LZ - 1.6, '#facc15');
marco(AREAS.picking1.x0, AREAS.picking1.z0, AREAS.picking1.x1, AREAS.picking1.z1, '#fde047', .16);
marco(AREAS.picking2.x0, AREAS.picking2.z0, AREAS.picking2.x1, AREAS.picking2.z1, '#fde047', .16);
marco(AREAS.carga.x0, AREAS.carga.z0, AREAS.carga.x1, AREAS.carga.z1, '#60a5fa', .16);
marco(AREAS.residuos.x0, AREAS.residuos.z0, AREAS.residuos.x1, AREAS.residuos.z1, '#60a5fa', .14);
// columnas de la estructura
const matCol = mat('#6b7280');
for (let x = XR0 + 12; x < XPK - 2; x += 18) bloque(x - .25, 0, zFrente - 4.6, x + .25, 7.5, zFrente - 4.1, matCol);
bloque(XPK - 2.4, 0, LZ * .5 - .25, XPK - 1.9, 7.5, LZ * .5 + .25, matCol);
// edificios: A · Oficinas (frente), B · Entrada (fondo), C · Comedores (fondo de Bodega 2)
const matEdif = mat('#f8fafc'), matVidrio = new THREE.MeshStandardMaterial({ color: '#bfdbfe', roughness: .1, metalness: .1, transparent: true, opacity: .55 });
function edificio(x0, z0, x1, z1, alto, nom, etqPuerta) {
  bloque(x0, 0, z0, x1, alto, z1, matEdif);
  bloque(x0 + .4, alto * .45, z1, x1 - .4, alto * .8, z1 + .05, matVidrio, false);
  etiqueta(nom, (x0 + x1) / 2, alto + 1.2, (z0 + z1) / 2, 'grupo');
  if (etqPuerta) etiqueta(etqPuerta, x0 - .6, 1.2, (z0 + z1) / 2, 'verde');
}
// ================================================================ etiquetas HTML sobre la escena
const etiquetas = [];
function etiqueta(txt, x, y, z, tipo, extra) {
  const el = document.createElement('div'); el.className = 'e ' + tipo; el.textContent = txt; $('#etqs').appendChild(el);
  const e = Object.assign({ el, p: new THREE.Vector3(x, y, z), tipo }, extra || {}); etiquetas.push(e); return e;
}
edificio(XPK + 18, LZ - 7.5, LX - 1.2, LZ - 1.2, 4.2, 'A · Oficinas', null);
edificio(XPK + 20, -1.2, LX - 1.2, 5, 4.2, 'B · Entrada', null);
edificio(1, -1.2, 9, 4.5, 4.6, 'C · Comedores', null);
etiqueta('Puerta A', LX + 1.5, 1.2, LZ - 4, 'verde');
etiqueta('Entrada principal', LX + 1.5, 1.2, 7, 'verde');
etiqueta('Puerta', -1.5, 1.2, LZ * .52, 'verde');
etiqueta('Puerta', 5, 1.2, 4.8, 'verde');
etiqueta('Estacionamientos', LX + 22, .5, LZ + 4, 'oscuro');
etiqueta('Bodega 2', ANCHO_B2 / 2, 3.2, LZ * .78, 'titulo');
etiqueta('Bodega 1', (XR0 + XPK) / 2, 3.2, LZ - 3.5, 'titulo');
// andenes con camión atracado
const matCamion = mat('#f1f5f9'), matCabina = mat('#cbd5e1'), matRueda = mat('#1f2937');
function anden(z, nom) {
  bloque(LX + 1.2, 0, z - 2, LX + 2.6, 1.1, z + 2, mat('#9ca3af'));
  bloque(LX + 2.8, 1.1, z - 1.3, LX + 15, 4, z + 1.3, matCamion);
  bloque(LX + 15.2, .6, z - 1.25, LX + 18, 3.4, z + 1.25, matCabina);
  bloque(LX + 17.9, 2, z - 1.1, LX + 18.05, 3, z + 1.1, matVidrio, false);
  [[LX + 5, z - 1.3], [LX + 5, z + 1.1], [LX + 12.5, z - 1.3], [LX + 12.5, z + 1.1], [LX + 16.5, z - 1.3], [LX + 16.5, z + 1.1]]
    .forEach(([x, zz]) => bloque(x - .5, 0, zz, x + .5, 1.05, zz + .2, matRueda));
  etiqueta(nom, LX + 1.5, 4.8, z, 'verde');
}
anden(LZ * .38, 'Andén 1'); anden(LZ * .62, 'Andén 2');
// grúa horquilla
(function grua(x, z) {
  const am = mat('#facc15'), ng = mat('#1f2937');
  bloque(x, .25, z, x + 1.2, 1.35, z + 2.2, am); bloque(x + .1, 1.35, z + .9, x + 1.1, 2.3, z + 1.9, mat('#fde68a', { transparent: true, opacity: .5 }));
  bloque(x + .15, .1, z - .1, x + .3, 3.2, z + .05, ng); bloque(x + .9, .1, z - .1, x + 1.05, 3.2, z + .05, ng);
  bloque(x + .2, .08, z - 1.3, x + .35, .16, z, ng); bloque(x + .85, .08, z - 1.3, x + 1, .16, z, ng);
  marco(x - .8, z - 2, x + 2, z + 3, '#fde047', .1);
  etiqueta('Montacargas', x + .6, 3.6, z + 1, 'grupo');
})(XR0 - 3.2, zFrente + 2);

// ================================================================ racks y pallets
const loteParante = new Lote(mat('#6d8fd8', { roughness: .6, metalness: .2 }));
const loteViga = new Lote(mat('#f2a35a', { roughness: .6, metalness: .1 }));
const loteMadera = new Lote(mat('#b7834f'));
const loteCarga = new Lote(matCarga);
const loteLibre = new Lote(new THREE.MeshStandardMaterial({ color: '#22c55e', transparent: true, opacity: .28, roughness: 1, depthWrite: false }), false);
const loteHit = new Lote(new THREE.MeshBasicMaterial({ visible: false }), false);
const cargas = [];   // {i, it, ref}
const libres = [];   // {i, ref}
// El rack ocupa [0, largo] a lo largo y [0, PROF] de fondo desde su origen (hacia +x o +z); el frente es el lado del pasillo.
function rr(r, a0, a1, b0, b1) {
  if (r.eje === 'x') return { x0: r.ox + a0, x1: r.ox + a1, z0: r.oz + b0, z1: r.oz + b1 };
  return { x0: r.ox + b0, x1: r.ox + b1, z0: r.oz + a0, z1: r.oz + a1 };
}
const rosado = [];
letras.forEach(l => {
  const r = RACKS[l]; if (!r) return;
  const info = infoRack[l], L = info.cols * W, alto = info.nivs * H + .25;
  r.L = L; r.alto = alto;
  const piso = rr(r, -.2, L + .2, -.25, PROF + .25); rosado.push(piso);
  for (let c = 0; c <= info.cols; c++) {
    [[0, .09], [PROF - .09, PROF]].forEach(([b0, b1]) => { const q = rr(r, c * W - .045, c * W + .045, b0, b1); loteParante.add(q.x0, 0, q.z0, q.x1, alto, q.z1); });
  }
  for (let n = 2; n <= info.nivs + 1; n++) {
    const y = (n - 1) * H;
    for (let c = 0; c < info.cols; c++) [[0, .07], [PROF - .07, PROF]].forEach(([b0, b1]) => {
      const q = rr(r, c * W, (c + 1) * W, b0, b1); loteViga.add(q.x0, y - .13, q.z0, q.x1, y, q.z1);
    });
  }
  // rótulos: letra del rack en su cabecera y nombre del grupo
  const cab = rr(r, -.8, -.8, PROF / 2, PROF / 2);
  r.etq = etiqueta(l, cab.x0, alto + .5, cab.z0, 'rack');
  r.cols = [];
  for (let c = 1; c <= info.cols; c++) { const q = rr(r, (c - .5) * W, (c - .5) * W, r.frente > 0 ? PROF + .7 : -.7, r.frente > 0 ? PROF + .7 : -.7); r.cols.push(etiqueta(String(c).padStart(2, '0'), q.x0, .05, q.z0, 'col', { soloRack: l })); }
});
rosado.forEach(q => plano(q.x0, q.z0, q.x1, q.z1, '#f9c9cf', .008));
// etiquetas de grupo (una por grupo, sobre el más largo)
const grupos = {};
letras.forEach(l => { const r = RACKS[l]; if (!r) return; const g = nomGrupo(l); if (!grupos[g] || r.L > grupos[g].L) grupos[g] = r; });
Object.entries(grupos).forEach(([g, r]) => { const q = rr(r, r.L * .55, r.L * .55, PROF / 2, PROF / 2); etiqueta(g, q.x0, r.alto + 1.4, q.z0, 'grupo'); });
// pallets en racks
posiciones.forEach(p => {
  const r = RACKS[p.rack]; if (!r) return;
  const q = rr(r, (p.col - 1) * W + .14, p.col * W - .14, .1, PROF - .1), y0 = (p.niv - 1) * H + .02;
  p.centro = new THREE.Vector3((q.x0 + q.x1) / 2, y0 + .7, (q.z0 + q.z1) / 2);
  p.hit = loteHit.add(q.x0, y0, q.z0, q.x1, y0 + ALTO_PAL + .1, q.z1, p);
  if (p.items.length) {
    loteMadera.add(q.x0, y0, q.z0, q.x1, y0 + .14, q.z1, p);
    cargas.push({ i: loteCarga.add(q.x0 + .04, y0 + .14, q.z0 + .04, q.x1 - .04, y0 + ALTO_PAL, q.z1 - .04, p, '#ead9c0'), it: p.items[0], ref: p });
  } else libres.push({ i: loteLibre.add(q.x0 + .05, y0 + .02, q.z0 + .05, q.x1 - .05, y0 + ALTO_PAL, q.z1 - .05, p), ref: p });
});
// arenas: columnas de piso de 2 pallets de alto
const bloquesArena = {};
arenas.forEach(a => {
  const b = BLOQ[a.arena], esCol = a.arena !== 'ME';
  const x = b.x0 + (a.posn - 1) * CEL + (esCol && a.posn >= b.corte ? 1.5 : 0), z = b.z0 + (esCol ? 0 : (a.fila - 1) * CEL);
  const fondo = esCol ? b.fondo : 1, cap = fondo * 2;
  plano(x + .06, z + .06, x + CEL - .06, z + fondo * CEL - .06, a.arena === 'ME' ? '#fecaca' : '#f3e6d3', .01);
  a.centro = new THREE.Vector3(x + CEL / 2, .8, z + fondo * CEL / 2); a.cap = cap; a.fondo = fondo;
  a.hit = loteHit.add(x, 0, z, x + CEL, 2.6, z + fondo * CEL, a);
  const lp = [...new Map(a.items.map(i => [i.lpn || i.sku, i])).values()].slice(0, cap);
  lp.forEach((it, k) => {
    const y0 = (k % 2) * (ALTO_PAL + .04), zz = z + Math.floor(k / 2) * CEL;
    loteMadera.add(x + .1, y0, zz + .1, x + CEL - .1, y0 + .14, zz + CEL - .1, a);
    cargas.push({ i: loteCarga.add(x + .14, y0 + .14, zz + .14, x + CEL - .14, y0 + ALTO_PAL, zz + CEL - .14, a, '#ead9c0'), it, ref: a });
  });
  for (let f = Math.ceil(lp.length / 2); f < fondo; f++) libres.push({ i: loteLibre.add(x + .12, .02, z + f * CEL + .12, x + CEL - .12, ALTO_PAL, z + (f + 1) * CEL - .12, a), ref: a });
  const bb = bloquesArena[a.arena] || (bloquesArena[a.arena] = { x0: 1e9, z0: 1e9, x1: -1e9, z1: -1e9, pos: 0, ocup: 0, pallets: 0 });
  bb.x0 = Math.min(bb.x0, x); bb.z0 = Math.min(bb.z0, z); bb.x1 = Math.max(bb.x1, x + CEL); bb.z1 = Math.max(bb.z1, z + fondo * CEL);
  bb.pos++; if (a.items.length) bb.ocup++; bb.pallets += lp.length;
});
Object.entries(bloquesArena).forEach(([k, bb]) => {
  marco(bb.x0 - .3, bb.z0 - .3, bb.x1 + .3, bb.z1 + .3, k === 'ME' ? '#f87171' : '#fbbf24', .1);
  bb.etq = etiqueta(`${BLOQ[k].nom} · ${bb.pallets} pallets`, (bb.x0 + bb.x1) / 2, 3.3, (bb.z0 + bb.z1) / 2, 'grupo');
});
// zonas de piso con LPN: andén (carga y descarga), picking, mermas, farmacia y estante Giwi
const zonasPiso = [];
function zonaPallets(nom, lista, area, color) {
  const z = { nom, lista, color, tipo: 'zona', cod: nom }; zonasPiso.push(z);
  const porFila = Math.max(1, Math.floor((area.x1 - area.x0 - .6) / 1.35)), maxF = Math.max(1, Math.floor((area.z1 - area.z0 - .6) / 1.35));
  const n = Math.min(lista.length, porFila * maxF * 2);
  for (let k = 0; k < n; k++) {
    const i = k % (porFila * maxF), y0 = k >= porFila * maxF ? ALTO_PAL + .04 : 0;
    const x = area.x0 + .4 + (i % porFila) * 1.35, zz = area.z0 + .4 + Math.floor(i / porFila) * 1.35;
    loteMadera.add(x, y0, zz, x + 1.15, y0 + .14, zz + 1.15, z);
    cargas.push({ i: loteCarga.add(x + .04, y0 + .14, zz + .04, x + 1.11, y0 + 1.1, zz + 1.11, z, '#ead9c0'), it: lista[k], ref: z, zcol: color });
    loteHit.add(x, y0, zz, x + 1.15, y0 + 1.1, zz + 1.15, z);
  }
  z.centro = new THREE.Vector3((area.x0 + area.x1) / 2, 1, (area.z0 + area.z1) / 2);
  z.etq = etiqueta(`${area.nom} · ${lista.length} LPN`, z.centro.x, 2.6, z.centro.z, 'grupo');
  loteHit.add(area.x0, 0, area.z0, area.x1, .05, area.z1, z);
  return z;
}
zonaPallets('Andén · carga y descarga', D.anden, AREAS.carga, '#f59e0b');
zonaPallets('Zona picking', zonasStock['ZONA-PICKING'], AREAS.picking1, '#10b981');
zonaPallets('Zona merma', zonasStock['ZONA-MERMA'], AREAS.residuos, '#dc2626');
// estanterías de picking: Farmacia y Estante Giwi
function estante(nom, lista, x0, z0) {
  const z = { nom, lista, color: '#ec4899', tipo: 'zona', cod: nom }; zonasPiso.push(z);
  const L = 4, F = .6, Hh = 2.2, m = mat('#94a3b8', { metalness: .3, roughness: .5 });
  [[x0, z0], [x0 + L, z0], [x0, z0 + F], [x0 + L, z0 + F]].forEach(([x, zz]) => bloque(x - .04, 0, zz - .04, x + .04, Hh, zz + .04, m));
  for (let k = 0; k < 4; k++) bloque(x0, .3 + k * .6, z0, x0 + L, .34 + k * .6, z0 + F, m);
  const n = Math.min(lista.length, 32);
  for (let k = 0; k < n; k++) {
    const x = x0 + .1 + (k % 8) * .48, y = .34 + Math.floor(k / 8) * .6;
    cargas.push({ i: loteCarga.add(x, y, z0 + .08, x + .4, y + .34, z0 + F - .08, z, '#ead9c0'), it: lista[k], ref: z, zcol: '#ec4899' });
  }
  loteHit.add(x0, 0, z0, x0 + L, Hh, z0 + F, z);
  z.centro = new THREE.Vector3(x0 + L / 2, 1.2, z0 + F / 2);
  z.etq = etiqueta(`${nom} · ${lista.length} LPN`, z.centro.x, Hh + .8, z.centro.z, 'grupo');
}
estante('Farmacia', zonasStock['FARMACIA'], AREAS.picking2.x0 + .8, AREAS.picking2.z0 + 2);
estante('Estante Giwi', zonasStock['ESTANTE-GIWI'], AREAS.picking2.x0 + .8, AREAS.picking2.z0 + 7);
etiqueta('Residuos', (AREAS.residuos.x0 + AREAS.residuos.x1) / 2, .8, AREAS.residuos.z1 + .9, 'grupo');

[loteParante, loteViga, loteMadera, loteCarga, loteLibre, loteHit].forEach(l => l.armar());
loteLibre.mesh.visible = false; loteHit.mesh.visible = false;

// marcador de selección
const sel = new THREE.LineSegments(new THREE.EdgesGeometry(caja), new THREE.LineBasicMaterial({ color: '#0d9488' }));
sel.visible = false; scene.add(sel);
const pin = new THREE.Mesh(new THREE.ConeGeometry(.35, .9, 18), new THREE.MeshStandardMaterial({ color: '#0d9488', emissive: '#0d9488', emissiveIntensity: .4 }));
pin.rotation.x = Math.PI; pin.visible = false; scene.add(pin);

// ================================================================ colores
let modo = 'real', busqueda = '', seleccion = null, verLibres = false, rackFoco = null;
const PALETA = ['#2563eb', '#0891b2', '#7c3aed', '#db2777', '#ea580c', '#65a30d', '#0d9488', '#9333ea', '#c2410c', '#4f46e5', '#059669', '#b45309'];
const ORDEN_SKU = [...new Set([...D.stock, ...D.anden].map(i => i.sku))].sort();
const colorSku = s => PALETA[Math.max(0, ORDEN_SKU.indexOf(s)) % PALETA.length];
const coincide = (it, ref) => !busqueda || (it && (it.sku + ' ' + it.lpn + ' ' + (it.lote || '') + ' ' + (it.u || '') + ' ' + (it.d || '')).toUpperCase().includes(busqueda)) || (ref && ref.cod && ref.cod.toUpperCase().includes(busqueda));
function colorDe(c) {
  const it = c.it, ref = c.ref;
  if (busqueda) return coincide(it, ref) ? '#f59e0b' : '#e2e8f0';
  if (modo === 'real') return '#ead9c0';
  if (modo === 'sku') return colorSku(it.sku);
  if (modo === 'zona') return c.zcol || (ref.tipo === 'arena' ? (ref.arena === 'ME' ? '#dc2626' : '#c08a4a') : (ref.niv <= 1 ? '#10b981' : '#3b82f6'));
  if (modo === 'qa') return it.qa === 'RECHAZADO' ? '#dc2626' : it.qa === 'CUARENTENA' ? '#f59e0b' : '#16a34a';
  const d = diasVence(it.v); return d === null ? '#94a3b8' : d < 0 ? '#dc2626' : d <= 90 ? '#f59e0b' : d <= 180 ? '#eab308' : '#16a34a';
}
function pintar() {
  cargas.forEach(c => loteCarga.color(c.i, colorDe(c)));
  loteCarga.mesh.instanceColor.needsUpdate = true;
  const LEY = {
    real: [['#ead9c0', 'Carga (cajas)'], ['#b7834f', 'Pallet de madera']],
    zona: [['#10b981', 'Picking (nivel 1)'], ['#3b82f6', 'Reserva (nivel 2+)'], ['#c08a4a', 'Arena (piso)'], ['#dc2626', 'Mermas'], ['#f59e0b', 'Andén'], ['#ec4899', 'Farmacia / Giwi']],
    venc: [['#dc2626', 'Vencido'], ['#f59e0b', '≤ 90 días'], ['#eab308', '≤ 180 días'], ['#16a34a', '> 180 días'], ['#94a3b8', 'Sin fecha']],
    qa: [['#16a34a', 'Aprobado'], ['#f59e0b', 'Cuarentena'], ['#dc2626', 'Rechazado']],
    sku: ORDEN_SKU.slice(0, 12).map(s => [colorSku(s), s]).concat(ORDEN_SKU.length > 12 ? [['#e2e8f0', `… y ${ORDEN_SKU.length - 12} SKU más`]] : []),
  };
  const l = busqueda ? [['#f59e0b', 'Coincide con la búsqueda'], ['#e2e8f0', 'Resto']] : LEY[modo];
  $('#leyenda').innerHTML = l.map(([c, t]) => `<div class="ley"><i style="background:${c}"></i>${t}</div>`).join('') +
    (verLibres ? '<div class="ley"><i style="background:rgba(34,197,94,.35)"></i>Posición libre</div>' : '');
}

// ================================================================ cámara
// distancia para que un ancho × fondo dado quepa en la zona libre de la pantalla (sin el panel)
function distEncuadre(ancho, fondo) {
  const t = Math.tan(THREE.MathUtils.degToRad(camera.fov / 2)), libre = Math.max(300, innerWidth - (innerWidth > 900 ? 346 : 0));
  return Math.max((ancho / 2) / (t * libre / innerHeight), (fondo / 2) / t);
}
const VISTAS = {
  iso: () => { const t = new THREE.Vector3(LX * .5, 0, LZ * .45), d = new THREE.Vector3(-.1, .56, 1).normalize();
                return [t.clone().add(d.multiplyScalar(distEncuadre(LX + 30, LZ) * 1.12)), t]; },
  planta: () => [new THREE.Vector3(LX * .5 + 8, distEncuadre(LX + 36, LZ + 8), LZ * .5 + .01), new THREE.Vector3(LX * .5 + 8, 0, LZ * .5)],
  anden: () => [new THREE.Vector3(LX + 26, 9, LZ * .5), new THREE.Vector3(LX * .45, 2, LZ * .5)],
};
let vuelo = null;
function volar(p, t, ms = 900) { vuelo = { p0: camera.position.clone(), t0: controls.target.clone(), p1: p, t1: t, ini: performance.now(), ms }; }
function vista(k, inmediato) { const [p, t] = VISTAS[k](); if (inmediato) { camera.position.copy(p); controls.target.copy(t); } else volar(p, t); }
vista('iso', true);
document.querySelectorAll('[data-cam]').forEach(b => b.onclick = () => {
  document.querySelectorAll('[data-cam]').forEach(x => x.classList.toggle('on', x === b)); enfocarRack(null, true); vista(b.dataset.cam);
});
function enfocarRack(l, sinVuelo) {
  rackFoco = l; pintarRacks();
  if (!l || sinVuelo) return;
  const r = RACKS[l]; if (!r) return;
  const c = rr(r, r.L / 2, r.L / 2, PROF / 2, PROF / 2), cen = new THREE.Vector3(c.x0, r.alto / 2, c.z0);
  const dirN = new THREE.Vector3(r.n[0], 0, r.n[1]), dirU = new THREE.Vector3(r.u[0], 0, r.u[1]);
  volar(cen.clone().add(dirN.multiplyScalar(Math.max(8, r.L * .55))).add(dirU.multiplyScalar(-r.L * .15)).add(new THREE.Vector3(0, Math.max(5, r.L * .22), 0)), cen);
}
function irA(ref) {
  const c = ref.centro; if (!c) return;
  const dir = camera.position.clone().sub(controls.target).normalize();
  volar(c.clone().add(dir.multiplyScalar(14)).add(new THREE.Vector3(0, 2, 0)), c.clone());
  seleccionar(ref);
}

// ================================================================ interacción
const ray = new THREE.Raycaster(), mouse = new THREE.Vector2();
function tocar(e) {
  const r = renderer.domElement.getBoundingClientRect();
  mouse.set(((e.clientX - r.left) / r.width) * 2 - 1, -((e.clientY - r.top) / r.height) * 2 + 1);
  ray.setFromCamera(mouse, camera);
  const h = ray.intersectObject(loteHit.mesh, false)[0];
  return h ? loteHit.l[h.instanceId].ref : null;
}
const nombre = p => p.tipo === 'arena' ? `${BLOQ[p.arena].nom} · ${p.arena === 'ME' ? 'fila ' + p.fila + ' · posición ' + p.posn : 'sector ' + p.fila + ' · columna ' + p.posn}`
  : p.tipo === 'zona' ? `${p.lista.length} LPN` : `Rack ${p.rack} · ${nomGrupo(p.rack).toLowerCase()} · columna ${p.col} · nivel ${p.niv} (${p.niv <= 1 ? 'picking' : 'reserva'})`;
const fila = (a, b) => `<div class="fila"><span>${a}</span><span>${b}</span></div>`;
function seleccionar(ref) {
  seleccion = ref; const el = $('#detalle');
  if (!ref) { el.style.display = 'none'; sel.visible = pin.visible = false; return; }
  const items = ref.tipo === 'zona' ? ref.lista : ref.items;
  el.innerHTML = `<span class="x" id="cerrar">✕</span><h3>${ref.tipo === 'zona' ? ref.nom : ref.cod}</h3><div style="color:#475569;margin-bottom:8px">${nombre(ref)}${ref.tipo === 'arena' ? ` · ${new Set(ref.items.map(i => i.lpn || i.sku)).size} de ${ref.cap} pallets` : ''}</div>` +
    (items.length ? items.slice(0, 150).map(i => { const d = diasVence(i.v);
      return `<div class="item"><b>${i.sku}</b><div style="color:#475569;font-size:12px;margin-bottom:4px">${i.d || ''}</div>` + fila('LPN', i.lpn) +
        fila('Unidades', (i.un || 0).toLocaleString('es-CL') + (i.cj ? ` (${i.cj} cajas)` : '')) + (i.lote ? fila('Lote', i.lote) : '') +
        (i.v ? fila('Vencimiento', i.v + (d === null ? '' : ` · ${d < 0 ? 'vencido' : d + ' días'}`)) : '') + (i.qa ? fila('Calidad', i.qa) : '') + '</div>'; }).join('')
      : '<div class="vacio">Libre: sin LPN en el WMS.</div>');
  el.style.display = 'block'; $('#cerrar').onclick = () => seleccionar(null);
  const hi = loteHit.l[ref.hit !== undefined ? ref.hit : loteHit.l.findIndex(b => b.ref === ref)];
  if (hi) { sel.position.set((hi.x0 + hi.x1) / 2, (hi.y0 + hi.y1) / 2, (hi.z0 + hi.z1) / 2); sel.scale.set(hi.x1 - hi.x0 + .12, hi.y1 - hi.y0 + .12, hi.z1 - hi.z0 + .12); sel.visible = true;
            pin.position.set(sel.position.x, hi.y1 + .9, sel.position.z); pin.visible = true; }
}
let abajo = null;
renderer.domElement.addEventListener('pointerdown', e => { abajo = [e.clientX, e.clientY]; });
renderer.domElement.addEventListener('pointerup', e => {
  if (abajo && Math.hypot(e.clientX - abajo[0], e.clientY - abajo[1]) < 5 && e.button === 0) seleccionar(tocar(e));
  abajo = null;
});
let ultimoTip = 0;
renderer.domElement.addEventListener('pointermove', e => {
  const tip = $('#tip'); if (e.buttons) { tip.style.display = 'none'; return; }
  if (performance.now() - ultimoTip < 40) return; ultimoTip = performance.now();
  const ref = tocar(e); if (!ref) { tip.style.display = 'none'; renderer.domElement.style.cursor = ''; return; }
  renderer.domElement.style.cursor = 'pointer';
  const items = ref.tipo === 'zona' ? ref.lista : ref.items, un = items.reduce((a, i) => a + (i.un || 0), 0);
  tip.innerHTML = `<b>${ref.tipo === 'zona' ? ref.nom : ref.cod}</b><br>${nombre(ref)}<br>` +
    (items.length ? `${new Set(items.map(i => i.lpn)).size} LPN · ${un.toLocaleString('es-CL')} UN<br><span style="color:#94a3b8">${items[0].sku} · ${items[0].d || ''}</span>` : '<span style="color:#86efac">Libre</span>');
  tip.style.display = 'block'; tip.style.left = Math.min(e.clientX + 14, innerWidth - 310) + 'px'; tip.style.top = Math.min(e.clientY + 14, innerHeight - 110) + 'px';
});
renderer.domElement.addEventListener('pointerleave', () => $('#tip').style.display = 'none');
document.querySelectorAll('[data-modo]').forEach(b => b.onclick = () => {
  document.querySelectorAll('[data-modo]').forEach(x => x.classList.toggle('on', x === b)); modo = b.dataset.modo; pintar();
});
$('#libres').onclick = () => { verLibres = !verLibres; $('#libres').classList.toggle('on', verLibres); loteLibre.mesh.visible = verLibres; pintar(); };
$('#buscar').oninput = e => {
  busqueda = e.target.value.trim().toUpperCase(); pintar();
  const res = $('#resultados');
  if (!busqueda) { res.innerHTML = ''; return; }
  const hits = [...posiciones.values(), ...arenas.values()].filter(p => p.items.some(i => coincide(i)) || p.cod.includes(busqueda))
    .concat(zonasPiso.filter(z => z.lista.some(i => coincide(i))));
  res.innerHTML = `${hits.length} resultado(s)` + hits.slice(0, 14).map((p, k) =>
    `<div data-k="${k}">${p.tipo === 'zona' ? p.nom : p.cod} · ${(p.tipo === 'zona' ? p.lista : p.items)[0] ? (p.tipo === 'zona' ? p.lista : p.items)[0].sku : 'libre'}</div>`).join('');
  res.querySelectorAll('[data-k]').forEach(d => d.onclick = () => irA(hits[+d.dataset.k]));
};
function pintarRacks() {
  const el = $('#racks');
  el.innerHTML = `<div class="rack ${!rackFoco ? 'on' : ''}" data-r=""><span class="l">⌂</span><span class="n" style="color:#0f172a">Toda la bodega</span></div>` +
    letras.filter(l => RACKS[l]).map(l => { const r = infoRack[l], pc = r.total ? Math.round(r.ocup * 100 / r.total) : 0;
      return `<div class="rack ${rackFoco === l ? 'on' : ''}" data-r="${l}"><span class="l">${l}</span><span class="n">${nomGrupo(l)}</span><span class="barra"><i style="width:${pc}%"></i></span><span class="p">${r.ocup}/${r.total}</span></div>`; }).join('') +
    Object.entries(bloquesArena).map(([k, b]) => { const pc = b.pos ? Math.round(b.ocup * 100 / b.pos) : 0, col = k === 'ME' ? '#dc2626' : '#b45309';
      return `<div class="rack" data-a="${k}"><span class="l" style="color:${col}">${k}</span><span class="n">${BLOQ[k].nom}</span><span class="barra"><i style="width:${pc}%;background:${col}"></i></span><span class="p">${b.ocup}/${b.pos}</span></div>`; }).join('');
  el.querySelectorAll('[data-r]').forEach(d => d.onclick = () => { if (d.dataset.r) enfocarRack(d.dataset.r); else { enfocarRack(null, true); vista('iso'); } });
  el.querySelectorAll('[data-a]').forEach(d => d.onclick = () => { const b = bloquesArena[d.dataset.a]; const c = new THREE.Vector3((b.x0 + b.x1) / 2, 1, (b.z0 + b.z1) / 2);
    volar(c.clone().add(new THREE.Vector3(-4, 14, 16)), c); });
}
const fz = [...fuera.entries()];
$('#fuera').innerHTML = fz.length ? `<h2>Ubicaciones fuera del modelo</h2><div class="lista">${fz.slice(0, 40).map(([c, l]) => `<div><b>${c}</b> · ${l.length ? l.length + ' LPN' : 'libre'}</div>`).join('')}</div>` : '';

// KPIs
const total = posiciones.size, ocup = [...posiciones.values()].filter(p => p.items.length).length;
$('#k_ocup').textContent = total ? Math.round(ocup * 100 / total) + '%' : '–';
$('#k_pos').textContent = `${ocup} / ${total}`;
$('#k_lpn').textContent = D.stock.length.toLocaleString('es-CL');
$('#k_and').textContent = D.anden.length.toLocaleString('es-CL');
pintar(); pintarRacks();

// ================================================================ bucle
const v = new THREE.Vector3();
function actualizarEtiquetas() {
  const w = innerWidth, h = innerHeight, dist = camera.position.distanceTo(controls.target);
  const puestas = [], PRIO = { verde: 0, rack: 1, grupo: 2, oscuro: 3, zona: 3, col: 4, titulo: 5 };
  if (!etiquetas.ordenadas) { etiquetas.sort((a, b) => (PRIO[a.tipo] ?? 3) - (PRIO[b.tipo] ?? 3)); etiquetas.ordenadas = true; }
  for (const e of etiquetas) {
    let ver = true;
    if (e.tipo === 'col') ver = rackFoco === e.soloRack;
    if (e.tipo === 'rack') ver = dist < 75 || rackFoco === e.txt;
    if (ver) { v.copy(e.p).project(camera); ver = v.z < 1 && v.x > -1.1 && v.x < 1.1 && v.y > -1.1 && v.y < 1.1; }
    if (!ver) { if (e.vis !== false) { e.el.style.display = 'none'; e.vis = false; } continue; }
    const sx = (v.x + 1) / 2 * w, sy = (1 - v.y) / 2 * h;
    if (e.vis === false) { e.el.style.display = ''; e.vis = true; }
    if (!e.ancho) { e.ancho = e.el.offsetWidth || e.el.textContent.length * 7; e.alto = e.el.offsetHeight || 20; }
    const caja = [sx - e.ancho / 2 - 3, sy - e.alto / 2 - 2, sx + e.ancho / 2 + 3, sy + e.alto / 2 + 2];
    if (e.tipo !== 'titulo' && puestas.some(r => caja[0] < r[2] && caja[2] > r[0] && caja[1] < r[3] && caja[3] > r[1])) { e.el.style.display = 'none'; e.vis = false; continue; }
    if (e.tipo !== 'titulo') puestas.push(caja);
    e.el.style.left = sx.toFixed(1) + 'px'; e.el.style.top = sy.toFixed(1) + 'px';
  }
}
// el panel de la derecha tapa parte de la vista: se corre el centro de la imagen hacia la izquierda
function encuadre() {
  const panel = innerWidth > 900 ? 346 : 0;
  camera.aspect = innerWidth / innerHeight;
  if (panel) camera.setViewOffset(innerWidth + panel, innerHeight, panel, 0, innerWidth, innerHeight); else camera.clearViewOffset();
  camera.updateProjectionMatrix(); renderer.setSize(innerWidth, innerHeight);
}
encuadre();
function bucle(t) {
  if (vuelo) {
    const k = Math.min(1, (t - vuelo.ini) / vuelo.ms), s = k < .5 ? 4 * k * k * k : 1 - Math.pow(-2 * k + 2, 3) / 2;
    camera.position.lerpVectors(vuelo.p0, vuelo.p1, s); controls.target.lerpVectors(vuelo.t0, vuelo.t1, s); if (k >= 1) vuelo = null;
  }
  if (pin.visible) pin.position.y += Math.sin(t / 250) * .004;
  controls.update(); renderer.render(scene, camera); actualizarEtiquetas();
  requestAnimationFrame(bucle);
}
requestAnimationFrame(bucle);
addEventListener('resize', encuadre);
window.__gemelo = { scene, camera, controls, RACKS, LX, LZ };
}
</script>
</body>
</html>
"""
