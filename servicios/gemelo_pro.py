"""Gemelo digital profesional de la Bodega Santiago (motor Three.js / WebGL).

Dibuja la nave según el boceto de bodega (23-12): racks A a H a lo largo de la nave, rack C con su
continuación a piso (C2), rack D en dos tramos (D1 col. 1-8, D2 col. 9+), marketing, arena marketing,
merma arena, casilleros, casino, mesas de packing, estantes Giwi, pre-despacho, oficina, farmacia (P1: A1-A3, estante packing, mesa, aire y puerta)
con oficina arriba (P2), 4 andenes, y la Bodega E (otra nave del sitio) con su arena y mermas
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
const diasVence = v => { const m = /^(\d{2})[-\/](\d{2})[-\/](\d{4})/.exec(v || ''); return m ? Math.round((new Date(+m[3], +m[2] - 1, +m[1]) - new Date()) / 864e5) : null; };
const pad2 = n => String(n).padStart(2, '0');
const norm = u => String(u || '').trim().toUpperCase();

// ================================================================ datos del WMS
const W = 1.3, PROF = 1.1, NIVEL_H = 1.7, ALTO_PAL = 1.25;
const posiciones = new Map(), arenas = new Map(), fuera = new Map();
const zonasStock = { 'ZONA-PICKING': [], 'ZONA-MERMA': [], 'FARMACIA': [], 'ESTANTE-GIWI': [] };
function pos(cod) {
  if (posiciones.has(cod)) return posiciones.get(cod);
  if (/^(MK|ME|BE)-/.test(cod)) return null;
  const m = /^([A-H])-(\d{2})-(\d{2})$/.exec(cod); if (!m) return null;
  const p = { cod, tipo: 'rack', rack: m[1], col: +m[2], niv: +m[3], items: [] }; posiciones.set(cod, p); return p;
}
function arena(cod) {
  if (arenas.has(cod)) return arenas.get(cod);
  const m = /^(MK|ME|BE)-(\d{2})-(\d{2})$/.exec(cod); if (!m) return null;
  const a = { cod, tipo: 'arena', arena: m[1], fila: +m[2], posn: +m[3], items: [] }; arenas.set(cod, a); return a;
}
D.ubicaciones.forEach(u => { u = norm(u); if (!arena(u) && !pos(u) && !/^ZONA|^FARMACIA|^ESTANTE/.test(u)) fuera.set(u, []); });
D.stock.forEach(it => {
  const u = norm(it.u);
  for (const z in zonasStock) if (u.startsWith(z)) return zonasStock[z].push(it);
  const a = arena(u); if (a) return a.items.push(it);
  const p = pos(u); if (p) return p.items.push(it);
  if (!fuera.has(u)) fuera.set(u, []); fuera.get(u).push(it);
});
const letras = [...new Set([...posiciones.values()].map(p => p.rack))].sort();
const infoRack = {};
letras.forEach(l => { const ps = [...posiciones.values()].filter(p => p.rack === l);
  infoRack[l] = { cols: Math.max(1, ...ps.map(p => p.col)), nivs: Math.max(1, ...ps.map(p => p.niv)), total: ps.length, ocup: ps.filter(p => p.items.length).length }; });

// ================================================================ LAYOUT (boceto de bodega, en cuadros del cuaderno)
// x = ancho de la nave (cuadro 0 = muro izquierdo), z = largo (cuadro 0 = fondo, donde está el casino).
// Todos los racks van a lo largo; la columna 01 está abajo (lado de oficinas) y crece hacia el fondo.
// xb = línea del espaldar; lado +1 = el pasillo queda a la derecha, -1 = a la izquierda.
// tramos: [z donde parte, z donde termina, máximo de columnas, 'piso' si no hay rack]
const RQ = {
  H: { xb: 0.12, lado: 1, tramos: [[13.7, 8.4]], grupo: 'Racks en filas' },
  G: { xb: 4.15, lado: -1, tramos: [[13.6, 8.25]], grupo: 'Racks en filas' },
  F: { xb: 4.15, lado: 1, tramos: [[13.6, 8.25]], grupo: 'Racks en filas' },
  E: { xb: 8.53, lado: -1, tramos: [[13.6, 8.05, 8], [5.75, 0.35]], grupo: 'Racks en filas' },   // alineado con D1: no tapa el paso D1-D2
  D: { xb: 8.53, lado: 1, tramos: [[13.6, 8.05, 8], [5.75, 0.35]], grupo: 'Rack D (D1 y D2)' },
  C: { xb: 12.11, lado: -1, tramos: [[22.7, 6.9], [6.9, 3.15, 99, 'piso']], grupo: 'Rack C (C1 rack · C2 a piso)' },
  B: { xb: 12.11, lado: 1, tramos: [[22.6, 3.05]], grupo: 'Rack B' },
  A: { xb: 16.85, lado: -1, tramos: [[22.7, 12.1], [10.98, 2.96]], grupo: 'Rack A · muro' },
};
const NAVE = { x1: 17.8, z1: 29.7 };
// Escala (metros por cuadro): la menor que deja caber todas las columnas de cada rack del WMS
const capacidad = (r, s) => r.tramos.reduce((a, t) => a + Math.min(t[2] || 999, Math.floor(((t[0] - t[1]) * s + .15) / W)), 0);
let S = 1.9;
while (S < 3.6 && letras.some(l => RQ[l] && l !== 'B' && (l !== 'D' || infoRack[l].cols <= 8) && capacidad(RQ[l], S) < infoRack[l].cols)) S += .05;
// La zona de marketing (fondo izquierdo) tiene que contener la Arena Marketing y la Merma arena a tamaño real:
// si no caben, la nave crece (se corre el muro)
const nArena = (k, campo) => Math.max(0, ...D.ubicaciones.concat(D.stock.map(i => i.u)).map(norm)
  .map(u => /^(MK|ME|BE)-(\d{2})-(\d{2})$/.exec(u)).filter(m => m && m[1] === k).map(m => +m[campo]));
const MKcols = nArena('MK', 3), MEfil = nArena('ME', 2), MEpos = nArena('ME', 3);
const largoMkt = 5.6 + (MEfil ? MEfil * 1.3 + 1.5 : 0) + (MKcols ? 8 * 1.3 + 1.5 : 0);           // con holgura para circular
const anchoMkt = Math.max(MKcols * 1.3 + (MKcols >= 6 ? 1.2 : 0), MEpos * 1.3) + 3;
S = Math.max(S, largoMkt / 8.1, anchoMkt / 8.4);
const q = v => v * S;
const LX = q(NAVE.x1), LZ = q(NAVE.z1);
// tramo y posición de una columna
function zonaColumna(r, c) {
  let k = c - 1;
  for (let i = 0; i < r.tramos.length; i++) {
    const t = r.tramos[i], P = t[4] || r.paso || W, cap = Math.min(t[2] || 999, Math.floor(((t[0] - t[1]) * S + .15) / P));
    if (k < cap || i === r.tramos.length - 1) { const z1 = q(t[0]) - k * P; return { z0: z1 - P, z1, piso: t[3] === 'piso' }; }
    k -= cap;
  }
}
// El rack B mide lo mismo que el A: va del mismo inicio al mismo final, con su propio paso de columna
if (RQ.A && RQ.B && infoRack.A && infoRack.B) {
  const finA = zonaColumna(RQ.A, infoRack.A.cols).z0, iniA = q(RQ.A.tramos[0][0]);
  RQ.B.tramos = [[RQ.A.tramos[0][0], finA / S - .01]]; RQ.B.paso = (iniA - finA) / infoRack.B.cols;
}
// D2 (columnas 9 en adelante) sube desde el pasillo hacia el fondo; si no caben a 1,3 m se aprietan
// Entre D1 y D2 queda un paso del ancho de un andén (3,5 m); después del D2 siguen los casilleros (7 m)
const PASO_ANDEN = 3.5, LARGO_CAS = 7;
let finD2 = null;
if (RQ.D && infoRack.D) {
  const finD1 = zonaColumna(RQ.D, Math.min(8, infoRack.D.cols)).z0, t = RQ.D.tramos[1];
  t[0] = (finD1 - PASO_ANDEN) / S;
  if (RQ.E) RQ.E.tramos[1][0] = t[0];             // si E pasa de 8 columnas, sigue después del paso, igual que D2
  if (infoRack.D.cols > 8) {
    const n2 = infoRack.D.cols - 8, largo = Math.max(1, (finD1 - PASO_ANDEN) - (q(0.3) + LARGO_CAS + .3));
    t[4] = Math.min(W, largo / n2); finD2 = q(t[0]) - n2 * t[4];
  } else finD2 = finD1 - PASO_ANDEN;
}
const xRack = r => r.lado > 0 ? [q(r.xb), q(r.xb) + PROF] : [q(r.xb) - PROF, q(r.xb)];
// Bodega E: otra nave del sitio (a la izquierda de la principal). Almacenamiento A1 con 2 sectores y mermas.
const SE = 2.1, BE0 = { x: -(18.7 * SE) - 22, z: q(4) };
const qe = (x, z) => [BE0.x + x * SE, BE0.z + z * SE];

// ================================================================ escena
const cont = $('#lienzo');
const renderer = new THREE.WebGLRenderer({ antialias: true, powerPreference: 'high-performance' });
renderer.setPixelRatio(Math.min(devicePixelRatio, 2)); renderer.setSize(innerWidth, innerHeight);
renderer.outputColorSpace = THREE.SRGBColorSpace; renderer.toneMapping = THREE.ACESFilmicToneMapping; renderer.toneMappingExposure = 1.05;
renderer.shadowMap.enabled = true; renderer.shadowMap.type = THREE.PCFSoftShadowMap;
cont.appendChild(renderer.domElement);
const scene = new THREE.Scene();
scene.background = new THREE.Color('#4a5161'); scene.fog = new THREE.Fog('#4a5161', 320, 900);
const camera = new THREE.PerspectiveCamera(36, innerWidth / innerHeight, 0.3, 900);
const controls = new OrbitControls(camera, renderer.domElement);
controls.enableDamping = true; controls.dampingFactor = 0.08; controls.maxPolarAngle = Math.PI * 0.495;
controls.minDistance = 3; controls.maxDistance = 260; controls.screenSpacePanning = true;
scene.add(new THREE.HemisphereLight('#ffffff', '#b8c0cc', 1.25));
const sol = new THREE.DirectionalLight('#ffffff', 2.1);
sol.position.set(LX * .2, 80, LZ + 40); sol.target.position.set(LX / 2 - 20, 0, LZ / 2);
sol.castShadow = true; sol.shadow.mapSize.set(4096, 2048); sol.shadow.bias = -0.0004; sol.shadow.normalBias = 0.03;
Object.assign(sol.shadow.camera, { left: -75, right: 75, top: 75, bottom: -75, near: 5, far: 260 }); sol.shadow.mapSize.set(4096, 4096);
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
function marco(x0, z0, x1, z1, color, ancho = 0.08, y = 0.02) {
  plano(x0, z0, x1, z0 + ancho, color, y); plano(x0, z1 - ancho, x1, z1, color, y);
  plano(x0, z0, x0 + ancho, z1, color, y); plano(x1 - ancho, z0, x1, z1, color, y);
}
class Lote {
  constructor(m, sombra = true) { this.m = m; this.l = []; this.sombra = sombra; }
  add(x0, y0, z0, x1, y1, z1, ref, color) { this.l.push({ x0, y0, z0, x1, y1, z1, ref, color }); return this.l.length - 1; }
  armar() {
    const n = Math.max(1, this.l.length), me = new THREE.InstancedMesh(caja, this.m, n);
    const M = new THREE.Matrix4(), q = new THREE.Quaternion(), p = new THREE.Vector3(), s = new THREE.Vector3(), c = new THREE.Color();
    this.l.forEach((b, i) => { p.set((b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2, (b.z0 + b.z1) / 2); s.set(b.x1 - b.x0, b.y1 - b.y0, b.z1 - b.z0);
      M.compose(p, q, s); me.setMatrixAt(i, M); if (b.color) me.setColorAt(i, c.set(b.color)); });
    if (!this.l.length) { M.makeScale(0, 0, 0); me.setMatrixAt(0, M); }
    me.count = this.l.length; me.castShadow = this.sombra; me.receiveShadow = true; me.instanceMatrix.needsUpdate = true;
    if (me.instanceColor) me.instanceColor.needsUpdate = true; this.mesh = me; scene.add(me); return me;
  }
  color(i, col) { this.mesh.setColorAt(i, new THREE.Color(col)); }
}
function texturaCarton() {
  const cv = document.createElement('canvas'); cv.width = cv.height = 128; const g = cv.getContext('2d');
  g.fillStyle = '#ffffff'; g.fillRect(0, 0, 128, 128); g.strokeStyle = 'rgba(0,0,0,.10)'; g.lineWidth = 2;
  for (let i = 0; i <= 128; i += 43) { g.beginPath(); g.moveTo(i, 0); g.lineTo(i, 128); g.stroke(); g.beginPath(); g.moveTo(0, i); g.lineTo(128, i); g.stroke(); }
  g.fillStyle = 'rgba(255,255,255,.55)'; g.fillRect(0, 58, 128, 12);
  const t = new THREE.CanvasTexture(cv); t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = 4; return t;
}
function texturaContenedor() {
  const cv = document.createElement('canvas'); cv.width = 256; cv.height = 64; const g = cv.getContext('2d');
  g.fillStyle = '#ffffff'; g.fillRect(0, 0, 256, 64);
  for (let x = 0; x < 256; x += 8) { g.fillStyle = 'rgba(0,0,0,.10)'; g.fillRect(x, 0, 3, 64); }
  const t = new THREE.CanvasTexture(cv); t.colorSpace = THREE.SRGBColorSpace; t.wrapS = THREE.RepeatWrapping; return t;
}
const matCarga = new THREE.MeshStandardMaterial({ color: '#ffffff', map: texturaCarton(), roughness: .9 });
const etiquetas = [];
function etiqueta(txt, x, y, z, tipo, extra) {
  const el = document.createElement('div'); el.className = 'e ' + tipo; el.textContent = txt; $('#etqs').appendChild(el);
  const e = Object.assign({ el, p: new THREE.Vector3(x, y, z), tipo }, extra || {}); etiquetas.push(e); return e;
}

// --- nave principal: losa, borde y muros de fondo (corte)
bloque(-0.5, -0.4, -0.5, LX + 0.5, 0, LZ + 0.5, mat('#f4f5f7', { roughness: .95 }), false);
const matMuro = mat('#e6e8ec'), matMuroAlto = mat('#dfe3e8', { transparent: true, opacity: .55 });
bloque(-0.5, 0, -0.5, LX + 0.5, .3, -0.25, matMuro); bloque(-0.5, 0, LZ + .25, LX + .5, .3, LZ + .5, matMuro);
bloque(-0.5, 0, -0.25, -0.25, .3, LZ + .25, matMuro); bloque(LX + .25, 0, -0.25, LX + .5, .3, LZ + .25, matMuro);
bloque(-0.5, 0, -0.5, LX + 0.5, 6, -0.38, matMuroAlto, false);
bloque(LX + 0.38, 0, -0.5, LX + 0.5, 6, LZ + .5, matMuroAlto, false);
// zonas pintadas del boceto
function area(x0, z0, x1, z1, color, borde, nom, tipoE = 'grupo', y = .01) {
  plano(q(x0), q(z0), q(x1), q(z1), color, y); if (borde) marco(q(x0), q(z0), q(x1), q(z1), borde, .1, y + .01);
  if (nom) etiqueta(nom, q((x0 + x1) / 2), 1.2, q((z0 + z1) / 2), tipoE);
}
plano(.25, .3, q(8.4), 5.1, '#fef3c7', .01); marco(.25, .3, q(8.4), 5.1, '#f59e0b', .1, .02);
etiqueta('Marketing', q(4.2), 1.2, 2.7, 'grupo');
// casilleros del personal: a continuación del D2, en la misma línea
const casX = [q(8.53) + .15, q(8.53) + .95], casZ1 = finD2 !== null ? finD2 - .3 : q(2.9);
const texCas = (() => { const cv = document.createElement('canvas'); cv.width = 64; cv.height = 128; const g = cv.getContext('2d');
  g.fillStyle = '#e2e8f0'; g.fillRect(0, 0, 64, 128); g.strokeStyle = '#64748b'; g.lineWidth = 2; g.strokeRect(2, 2, 60, 60); g.strokeRect(2, 66, 60, 60);
  g.fillStyle = '#475569'; g.fillRect(50, 26, 6, 10); g.fillRect(50, 90, 6, 10); g.fillStyle = '#94a3b8'; for (let y = 10; y < 22; y += 4) g.fillRect(12, y, 30, 2);
  const t = new THREE.CanvasTexture(cv); t.colorSpace = THREE.SRGBColorSpace; t.wrapS = t.wrapT = THREE.RepeatWrapping; return t; })();
texCas.repeat.set(Math.max(1, Math.round((casZ1 - Math.max(q(0.3), casZ1 - LARGO_CAS)) / .45)), 1);
const casZ0 = Math.max(q(0.3), casZ1 - LARGO_CAS);
const mallaCas = bloque(casX[0], 0, casZ0, casX[1], 2.1, casZ1, new THREE.MeshStandardMaterial({ color: '#ffffff', map: texCas, metalness: .25, roughness: .5 }));
etiqueta('Casilleros del personal', (casX[0] + casX[1]) / 2, 2.8, (casZ0 + casZ1) / 2, 'grupo');
area(1.04, 22.7, 8.4, 25.5, '#e0f2fe', '#38bdf8', null);
etiqueta('Zona pre-despacho', q(4.7), 1.4, q(22.9), 'grupo');
// pasillos principales (amarillo)
plano(0.2, q(13.85), q(11.0) - PROF - .3, q(13.85) + .12, '#facc15');
plano(0.2, q(14.95), q(11.0) - PROF - .3, q(14.95) + .12, '#facc15');
plano(0.2, q(7.25), q(11.0) - PROF - .3, q(7.25) + .12, '#facc15');
// edificios: casino, oficina, P1 (fármacos) y P2 (oficina, 2.º piso)
const matEdif = mat('#f8fafc'), matVidrio = new THREE.MeshStandardMaterial({ color: '#bfdbfe', roughness: .1, metalness: .1, transparent: true, opacity: .5 });
function edificio(x0, z0, x1, z1, alto, nom) {
  bloque(q(x0), 0, q(z0), q(x1), alto, q(z1), matEdif);
  bloque(q(x0) + .4, alto * .45, q(z1), q(x1) - .4, alto * .82, q(z1) + .05, matVidrio, false);
  etiqueta(nom, q((x0 + x1) / 2), alto + 1, q((z0 + z1) / 2), 'grupo');
}
edificio(12.7, 0.04, 17.0, 1.64, 3, 'Casino');
edificio(0.94, 26.5, 8.2, 29.2, 3, 'Oficina');
// Farmacia (P1): módulo de oficina con piso azul, cajas apiladas y tarimas; P2 encima (oficina)
const FARM = { x0: q(13.5), z0: q(26.4), x1: LX - .3, z1: q(28.6), alto: 2.6 };
// distribución interior según el boceto de farmacia (u: izquierda→derecha, v: fondo→frente, de 0 a 1)
const farmRect = (u0, v0, u1, v1) => { const f = FARM, ix = f.x0 + .12, iz = f.z0 + .12, w = f.x1 - f.x0 - .24, d = f.z1 - f.z0 - .24;
  return [ix + u0 * w, iz + v0 * d, ix + u1 * w, iz + v1 * d]; };
// El boceto está dibujado con la puerta a la izquierda (hacia la bodega): girado 90°, su muro izquierdo
// es el muro del fondo de la farmacia (z0, que mira al pasillo de la bodega) y su parte de abajo queda a la izquierda (x0).
const FARM_SUB = {
  E:  { nom: 'E · Estante packing', r: farmRect(.61, 0, .92, .13) },
  A1: { nom: 'A1 · Almacenamiento', r: farmRect(.21, 0, .51, .24) },
  A2: { nom: 'A2 · Almacenamiento', r: farmRect(.21, .42, .89, .61) },
  A3: { nom: 'A3 · Almacenamiento', r: farmRect(.49, .78, .85, 1) },
  M:  { nom: 'M · Mesa packing', r: farmRect(0, .38, .08, .58) },
  F:  { nom: 'F · Aire acondicionado', r: farmRect(0, .74, .09, .92) },
};
const PUERTA_FARM = [FARM.x0 + .35, FARM.x0 + 1.35];   // puerta P en el muro que mira hacia la bodega
const farmP2 = [];
const matPataFarm = mat('#64748b');
(function () {
  const f = FARM, panel = mat('#f1f5f9', { roughness: .7 }), t = .1;
  plano(f.x0, f.z0, f.x1, f.z1, '#1e3a5f', .02);
  // muro hacia la bodega (z0) con la puerta P; muros laterales completos; frente bajo (corte para ver adentro)
  const [p0, p1] = PUERTA_FARM;
  bloque(f.x0, 0, f.z0, p0, f.alto, f.z0 + t, panel); bloque(p1, 0, f.z0, f.x1, f.alto, f.z0 + t, panel);
  bloque(p0, 2.1, f.z0, p1, f.alto, f.z0 + t, panel);
  bloque(f.x0, 0, f.z0, f.x0 + t, f.alto, f.z1, panel); bloque(f.x1 - t, 0, f.z0, f.x1, f.alto, f.z1, panel);
  bloque(f.x0, 0, f.z1 - t, f.x1, 1.0, f.z1, panel);
  const marco = mat('#64748b');
  bloque(p0 - .08, 0, f.z0 - .03, p0, 2.18, f.z0 + t + .03, marco); bloque(p1, 0, f.z0 - .03, p1 + .08, 2.18, f.z0 + t + .03, marco);
  bloque(p0 - .08, 2.1, f.z0 - .03, p1 + .08, 2.18, f.z0 + t + .03, marco);
  plano(p0, f.z0 - 1.2, p1, f.z0, '#facc15', .02, { transparent: true, opacity: .35 });   // acceso desde la bodega
  etiqueta('P · Puerta', (p0 + p1) / 2, 2.6, f.z0 - .2, 'zona');
  // pasillos (///): el piso azul libre; cada zona de guardado lleva borde amarillo
  [FARM_SUB.E, FARM_SUB.A1, FARM_SUB.A2, FARM_SUB.A3].forEach(z => { const [x0, z0, x1, z1] = z.r;
    plano(x0 - .06, z0 - .06, x1 + .06, z1 + .06, '#facc15', .022); plano(x0, z0, x1, z1, '#1e3a5f', .026); });
  // M · mesa de packing (rosada) y F · aire acondicionado
  { const [x0, z0, x1, z1] = FARM_SUB.M.r; bloque(x0, .76, z0, x1, .82, z1, mat('#f9a8d4'));
    [[x0 + .05, z0 + .05], [x1 - .1, z0 + .05], [x0 + .05, z1 - .1], [x1 - .1, z1 - .1]].forEach(([x, z]) => bloque(x, 0, z, x + .05, .76, z + .05, matPataFarm));
    etiqueta('M · Mesa packing', (x0 + x1) / 2, 1.4, (z0 + z1) / 2, 'zona'); }
  { const [x0, z0, x1, z1] = FARM_SUB.F.r; bloque(x0, 0, z0, x1, 1.8, z1, mat('#f8fafc', { roughness: .4 }));
    bloque(x1, 1.2, z0 + .08, x1 + .01, 1.65, z1 - .08, mat('#94a3b8'));
    etiqueta('F · Aire acondicionado', (x0 + x1) / 2, 2.3, (z0 + z1) / 2, 'zona'); }
  // P2: oficina del segundo piso, en vidrio para ver adentro de farmacia
  farmP2.push(bloque(f.x0, f.alto + .05, f.z0, f.x1, f.alto + 2.7, f.z1, new THREE.MeshStandardMaterial({ color: '#f8fafc', transparent: true, opacity: .32, roughness: .4, depthWrite: false }), false));
  farmP2.push(bloque(f.x0, f.alto, f.z0, f.x1, f.alto + .08, f.z1, new THREE.MeshStandardMaterial({ color: '#e2e8f0', transparent: true, opacity: .4, depthWrite: false }), false));
  etiqueta('P2 · Oficina (2.º piso)', (f.x0 + f.x1) / 2, f.alto + 3.3, (f.z0 + f.z1) / 2, 'grupo');
})();
// andenes con camión: 2 al fondo y 2 al frente
const matCamion = mat('#f1f5f9'), matCabina = mat('#cbd5e1'), matRueda = mat('#1f2937');
function anden(x0, x1, z, lado, nom) {
  const xc = q((x0 + x1) / 2);
  bloque(q(x0), 0, z, q(x1), 1.1, z + lado * 1.2, mat('#9ca3af'));
  const a = z + lado * 1.4, b = z + lado * 13.5;
  bloque(xc - 1.3, 1.1, Math.min(a, b), xc + 1.3, 4, Math.max(a, b), matCamion);
  const c0 = z + lado * 13.7, c1 = z + lado * 16.5;
  bloque(xc - 1.25, .6, Math.min(c0, c1), xc + 1.25, 3.4, Math.max(c0, c1), matCabina);
  [3, 11, 15].forEach(d => { const zz = z + lado * d; bloque(xc - 1.35, 0, zz - .5, xc - 1.15, 1.05, zz + .5, matRueda); bloque(xc + 1.15, 0, zz - .5, xc + 1.35, 1.05, zz + .5, matRueda); });
  etiqueta(nom, xc, 4.8, z + lado * .6, 'verde');
}
anden(6.0, 7.5, -0.5, -1, 'Andén 1'); anden(10.1, 12.2, -0.5, -1, 'Andén 2');
anden(8.6, 10.75, LZ + .5, 1, 'Andén 3'); anden(11.3, 13.0, LZ + .5, 1, 'Andén 4');
// grúa horquilla
(function grua(x, z) {
  const am = mat('#facc15'), ng = mat('#1f2937');
  bloque(x, .25, z, x + 1.2, 1.35, z + 2.2, am); bloque(x + .1, 1.35, z + .9, x + 1.1, 2.3, z + 1.9, mat('#fde68a', { transparent: true, opacity: .5 }));
  bloque(x + .15, .1, z - .1, x + .3, 3.2, z + .05, ng); bloque(x + .9, .1, z - .1, x + 1.05, 3.2, z + .05, ng);
  bloque(x + .2, .08, z - 1.3, x + .35, .16, z, ng); bloque(x + .85, .08, z - 1.3, x + 1, .16, z, ng);
  etiqueta('Grúa horquilla', x + .6, 3.6, z + 1, 'grupo');
})(q(8.8), q(20.6));
// mesas de packing P1-P6: 3 columnas de 2
const matMesa = mat('#e5e7eb'), matPata = mat('#64748b');
[[1.7, 'P1', 'P2'], [4.7, 'P3', 'P4'], [7.2, 'P5', 'P6']].forEach(([x, a, b]) => {
  [[15.0, a], [17.25, b]].forEach(([z, nom]) => {
    const x0 = q(x), x1 = x0 + 1.2, z0 = q(z), z1 = z0 + q(2.2) - .15;
    bloque(x0, .85, z0, x1, .92, z1, matMesa);
    [[x0 + .05, z0 + .05], [x1 - .1, z0 + .05], [x0 + .05, z1 - .1], [x1 - .1, z1 - .1]].forEach(([xx, zz]) => bloque(xx, 0, zz, xx + .05, .85, zz + .05, matPata));
    etiqueta(nom, (x0 + x1) / 2, 1.25, (z0 + z1) / 2, 'col', { siempre: true });
  });
});
etiqueta('Mesas de packing', q(4.7), 2.4, q(19.8), 'grupo');
// dos escritorios (café)
const matEsc = mat('#8b5a2b', { roughness: .6 }), matEscP = mat('#5b3a1a');
[-.8, 0].forEach(dz => {                                // 1,6 × 0,8 m cada uno, juntos y enfrentados
  const x0 = q(1.5), x1 = x0 + 1.6, z0 = q(21.15) + dz, z1 = z0 + .8; bloque(x0, .72, z0, x1, .77, z1, matEsc);
  bloque(x0 + .05, 0, z0 + .05, x0 + .45, .72, z1 - .05, matEscP); bloque(x1 - .08, 0, z0 + .05, x1 - .03, .72, z1 - .05, matEscP);
});
etiqueta('Escritorios', q(1.5) + .8, 1.5, q(21.15), 'grupo');

// ================================================================ racks y pallets
const loteParante = new Lote(mat('#6d8fd8', { roughness: .6, metalness: .2 }));
const loteViga = new Lote(mat('#f2a35a', { roughness: .6, metalness: .1 }));
const loteMadera = new Lote(mat('#b7834f'));
const loteCarga = new Lote(matCarga);
const loteLibre = new Lote(new THREE.MeshStandardMaterial({ color: '#22c55e', transparent: true, opacity: .28, roughness: 1, depthWrite: false }), false);
const loteHit = new Lote(new THREE.MeshBasicMaterial({ visible: false }), false);
const cargas = [], rosado = [];
function pallet(x0, z0, x1, z1, y0, it, ref, alto = ALTO_PAL) {
  loteMadera.add(x0, y0, z0, x1, y0 + .14, z1, ref);
  cargas.push({ i: loteCarga.add(x0 + .04, y0 + .14, z0 + .04, x1 - .04, y0 + alto, z1 - .04, ref, '#ead9c0'), it, ref });
}
const lpns = lst => [...new Map(lst.map(i => [i.lpn || i.sku, i])).values()];
const RACKS = {};
letras.forEach(l => {
  const r = RQ[l]; if (!r) return;
  const info = infoRack[l], [x0, x1] = xRack(r), alto = info.nivs * NIVEL_H + .25;
  RACKS[l] = Object.assign({ l, x0, x1, alto }, r);
  let zmin = 1e9, zmax = -1e9;
  for (let c = 1; c <= info.cols; c++) {
    const zc = zonaColumna(r, c); zmin = Math.min(zmin, zc.z0); zmax = Math.max(zmax, zc.z1);
    if (zc.piso) continue;
    [zc.z0, zc.z1].forEach(z => [[x0, x0 + .09], [x1 - .09, x1]].forEach(([a, b]) => loteParante.add(a, 0, z - .045, b, alto, z + .045)));
    for (let n = 2; n <= info.nivs + 1; n++) [[x0, x0 + .07], [x1 - .07, x1]].forEach(([a, b]) => loteViga.add(a, (n - 1) * NIVEL_H - .13, zc.z0, b, (n - 1) * NIVEL_H, zc.z1));
    rosado.push([x0 - .2, zc.z0, x1 + .2, zc.z1]);
  }
  RACKS[l].z0 = zmin; RACKS[l].z1 = zmax;
  const xf = r.lado > 0 ? x1 + .55 : x0 - .55;
  RACKS[l].etq = etiqueta(l, (x0 + x1) / 2, alto + .5, zmax + .7, 'rack');
  for (let c = 1; c <= info.cols; c++) { const zc = zonaColumna(r, c); etiqueta(pad2(c), xf, .05, (zc.z0 + zc.z1) / 2, 'col', { soloRack: l }); }
  plano(r.lado > 0 ? x1 + .25 : x0 - .37, zmin, r.lado > 0 ? x1 + .37 : x0 - .25, zmax, '#facc15', .015);   // línea amarilla frente al rack
});
rosado.forEach(([a, b, c, d]) => plano(a, b, c, d, '#f9c9cf', .008));
// red húmeda (gabinete rojo) en el corte del rack A: dentro de la huella del rack, sin pasar la línea amarilla
{ const xr0 = RACKS.A ? RACKS.A.x0 + .05 : q(15.6), xr1 = RACKS.A ? Math.min(RACKS.A.x1, xr0 + 1.0) : q(16.7);
  bloque(xr0, 0, q(11.25), xr1, 1.9, q(11.75), mat('#dc2626', { roughness: .5 }));
  etiqueta('Red húmeda', (xr0 + xr1) / 2, 2.5, q(11.5), 'grupo'); }
// letreros de grupo
const yaGrupo = {};
letras.forEach(l => { const r = RACKS[l]; if (!r || yaGrupo[r.grupo]) return; yaGrupo[r.grupo] = true;
  etiqueta(r.grupo, (r.x0 + r.x1) / 2, r.alto + 1.5, (r.z0 + r.z1) / 2, 'grupo'); });
etiqueta('C2 · pallets a piso', q(11.6), 1.6, q(5), 'grupo');
posiciones.forEach(p => {
  const r = RACKS[p.rack]; if (!r) return;
  const zc = zonaColumna(r, p.col), x0 = r.x0 + .1, x1 = r.x1 - .1, z0 = zc.z0 + .12, z1 = zc.z1 - .12;
  const y0 = zc.piso ? (p.niv - 1) * (ALTO_PAL + .04) : (p.niv - 1) * NIVEL_H + .02;
  p.centro = new THREE.Vector3((x0 + x1) / 2, y0 + .7, (z0 + z1) / 2); p.piso = zc.piso;
  p.hit = loteHit.add(x0, y0, z0, x1, y0 + ALTO_PAL + .1, z1, p);
  if (p.items.length) pallet(x0, z0, x1, z1, y0, p.items[0], p);
  else p.libre = loteLibre.add(x0 + .05, y0 + .02, z0 + .05, x1 - .05, y0 + ALTO_PAL, z1 - .05, p);
});
// arenas: cada columna = fondo × 2 de alto; la celda se ajusta al recuadro del boceto
const BLOQ = {
  // fondo izquierdo, a tamaño real: Merma arena bajo Marketing y la Arena Marketing junto a los racks en filas
  ME: { nom: 'Merma arena', rect: [.6, 6.2, .6 + MEpos * 1.3, 6.2 + MEfil * 1.3], fondo: 1, esCol: false, real: true },
  MK: { nom: 'Arena Marketing', rect: [.6, q(8.1) - 1.2 - 8 * 1.3, .6 + MKcols * 1.3 + 1.2, q(8.1) - 1.2], fondo: 8, corte: 6, esCol: true },
  BE: { nom: 'Arena Bodega E', rect: null, fondo: 10, corte: 11, esCol: true },
};
const bloquesArena = {};
Object.entries(BLOQ).forEach(([k, b]) => {
  const lista = [...arenas.values()].filter(a => a.arena === k); if (!lista.length) return;
  const ncol = Math.max(...lista.map(a => a.posn)), nfil = Math.max(...lista.map(a => a.fila));
  let x0, z0, x1, z1;
  if (k === 'BE') { [x0, z0] = qe(3.4, 1.3); [x1, z1] = qe(17.2, 9.2); } else [x0, z0, x1, z1] = b.rect;
  const pasillo = b.esCol && ncol >= b.corte ? 1.2 : 0;
  let cw, cd;
  if (b.esCol) { cw = Math.min(1.3, (x1 - x0 - pasillo) / ncol); cd = Math.min(1.3, (z1 - z0) / b.fondo); }
  else { cw = Math.min(1.3, (x1 - x0) / ncol); cd = Math.min(1.3, (z1 - z0) / nfil); }
  const bb = bloquesArena[k] = { x0: 1e9, z0: 1e9, x1: -1e9, z1: -1e9, pos: 0, ocup: 0, pallets: 0 };
  lista.forEach(a => {
    let x, z, fondo = b.fondo;
    if (b.esCol) { x = x0 + (a.posn - 1) * cw + (a.posn >= b.corte ? pasillo : 0); z = z0; }
    else { x = x0 + (a.posn - 1) * cw; z = z0 + (a.fila - 1) * cd; fondo = 1; }
    const cap = fondo * 2; a.cap = cap;
    plano(x + .04, z + .04, x + cw - .04, z + fondo * cd - .04, k === 'ME' ? '#fecaca' : '#f3e6d3', .012);
    a.centro = new THREE.Vector3(x + cw / 2, .8, z + fondo * cd / 2);
    a.hit = loteHit.add(x, 0, z, x + cw, 2.6, z + fondo * cd, a);
    const lp = lpns(a.items).slice(0, cap);
    lp.forEach((it, j) => { const y0 = (j % 2) * (ALTO_PAL + .04), zz = z + Math.floor(j / 2) * cd; pallet(x + .06, zz + .06, x + cw - .06, zz + cd - .06, y0, it, a); });
    for (let f = Math.ceil(lp.length / 2); f < fondo; f++) { const li = loteLibre.add(x + .08, .02, z + f * cd + .08, x + cw - .08, ALTO_PAL, z + (f + 1) * cd - .08, a); if (a.libre === undefined) a.libre = li; }
    bb.x0 = Math.min(bb.x0, x); bb.z0 = Math.min(bb.z0, z); bb.x1 = Math.max(bb.x1, x + cw); bb.z1 = Math.max(bb.z1, z + fondo * cd);
    bb.pos++; if (a.items.length) bb.ocup++; bb.pallets += lp.length;
  });
  marco(bb.x0 - .25, bb.z0 - .25, bb.x1 + .25, bb.z1 + .25, k === 'ME' ? '#f87171' : '#fbbf24', .1);
  bb.etq = etiqueta(`${b.nom} · ${bb.pallets} pallets`, (bb.x0 + bb.x1) / 2, 3.2, (bb.z0 + bb.z1) / 2, 'grupo');
});
// zonas con LPN
const zonasPiso = [];
function zonaPallets(nom, lista, area, color, max = 80) {
  const z = { nom, lista, color, tipo: 'zona', cod: nom }; zonasPiso.push(z);
  const [x0, z0, x1, z1] = area, porFila = Math.max(1, Math.floor((x1 - x0 - .3) / 1.25)), filas = Math.max(1, Math.floor((z1 - z0 - .3) / 1.25));
  const n = Math.min(lista.length, porFila * filas * 2, max);
  for (let k = 0; k < n; k++) {
    const i = k % (porFila * filas), y0 = k >= porFila * filas ? ALTO_PAL + .04 : 0;
    const x = x0 + .2 + (i % porFila) * 1.25, zz = z0 + .2 + Math.floor(i / porFila) * 1.25;
    loteMadera.add(x, y0, zz, x + 1.1, y0 + .14, zz + 1.1, z);
    cargas.push({ i: loteCarga.add(x + .04, y0 + .14, zz + .04, x + 1.06, y0 + 1.05, zz + 1.06, z, '#ead9c0'), it: lista[k], ref: z, zcol: color });
  }
  loteHit.add(x0, 0, z0, x1, .06, z1, z);
  z.centro = new THREE.Vector3((x0 + x1) / 2, 1, (z0 + z1) / 2);
  z.etq = etiqueta(`${nom} · ${lista.length} LPN`, z.centro.x, 2.4, z.centro.z, 'zona');
  return z;
}
zonaPallets('Andén · recepción', D.anden, [q(8.7), q(25.8), q(13.2), LZ - .4], '#f59e0b');
zonaPallets('Zona picking', zonasStock['ZONA-PICKING'], [q(1.1), q(23.2), q(8.3), q(25.4)], '#10b981');
// Estantes Giwi (dos, uno en el muro y otro junto a la grúa)
function estante(x0, z0, x1, z1, lista, desde, ref) {
  const m = mat('#94a3b8', { metalness: .3, roughness: .5 }), Hh = 2.2, L = z1 - z0;
  [[x0, z0], [x1, z0], [x0, z1], [x1, z1]].forEach(([x, z]) => bloque(x - .04, 0, z - .04, x + .04, Hh, z + .04, m));
  for (let k = 0; k < 4; k++) bloque(x0, .3 + k * .6, z0, x1, .34 + k * .6, z1, m);
  const porNivel = Math.max(1, Math.floor(L / .45)), cap = porNivel * 4;
  lista.slice(desde, desde + cap).forEach((it, k) => { const z = z0 + .05 + (k % porNivel) * .45, y = .34 + Math.floor(k / porNivel) * .6;
    cargas.push({ i: loteCarga.add(x0 + .06, y, z, x1 - .06, y + .36, z + .4, ref, '#ead9c0'), it, ref, zcol: '#ec4899' }); });
  loteHit.add(x0, 0, z0, x1, Hh, z1, ref);
  return cap;
}
const zGiwi = { nom: 'Estante Giwi', lista: zonasStock['ESTANTE-GIWI'], tipo: 'zona', cod: 'ESTANTE-GIWI', color: '#ec4899' }; zonasPiso.push(zGiwi);
const capG = estante(.2, q(14.9), .9, q(20.1), zGiwi.lista, 0, zGiwi);
estante(q(8.9), q(14.95), q(8.9) + .7, q(19.75), zGiwi.lista, capG, zGiwi);
zGiwi.centro = new THREE.Vector3(.6, 1.2, q(17.5));
etiqueta(`Estante Giwi · ${zGiwi.lista.length} LPN`, .6, 2.9, q(17.5), 'grupo'); etiqueta('Estante Giwi', q(8.9) + .35, 2.9, q(17.4), 'grupo');
// Farmacia: A1, A2, A3 (tarimas con cajas) y E (estante packing). Si el WMS ya tiene ubicaciones
// FARMACIA-A1/A2/A3/E, cada caja va a la suya; lo que está en la zona única FARMACIA se reparte A2→A1→A3→E.
const zFarm = { nom: 'Farmacia (P1)', lista: zonasStock['FARMACIA'], tipo: 'zona', cod: 'FARMACIA', color: '#ec4899' };
(function () {
  const f = FARM, ubis = new Set(D.ubicaciones.map(norm)), sub = {}, general = [];
  ['A1', 'A2', 'A3', 'E'].forEach(k => { sub[k] = { nom: 'Farmacia · ' + FARM_SUB[k].nom, lista: [], tipo: 'zona', cod: 'FARMACIA-' + k, color: '#ec4899' }; });
  zFarm.lista.forEach(it => { const m = /^FARMACIA[-\s]?(A[1-3]|EP?)$/.exec(norm(it.u)); if (m) sub[m[1].startsWith('E') ? 'E' : m[1]].lista.push(it); else general.push(it); });
  const hayGeneral = general.length > 0 || ubis.has('FARMACIA');
  const refDe = k => (sub[k].lista.length || ubis.has('FARMACIA-' + k) || ubis.has('FARMACIA-EP') && k === 'E') ? sub[k] : zFarm;
  const huecos = {};
  function tarima(k) {   // tarima de madera; cajas de 45 cm en grilla, hasta 4 capas
    const [x0, z0, x1, z1] = FARM_SUB[k].r;
    bloque(x0, 0, z0, x1, .14, z1, mat('#d6b98c'));
    const n1 = Math.max(1, Math.floor((x1 - x0 - .06) / .5)), n2 = Math.max(1, Math.floor((z1 - z0 - .06) / .5));
    huecos[k] = { cap: n1 * n2 * 4, usados: 0, pos: i => { const c = i % n1, fl = Math.floor(i / n1) % n2, y = .14 + Math.floor(i / (n1 * n2)) * .45;
      const x = x0 + .04 + c * .5, z = z0 + .04 + fl * .5; return [x, y, z, x + .45, y + .43, z + .45]; } };
  }
  function estanteFarm() {  // estante metálico de 4 niveles a lo largo del muro izquierdo
    const [x0, z0, x1, z1] = FARM_SUB.E.r, m = mat('#94a3b8', { metalness: .3, roughness: .5 });
    [[x0, z0], [x1, z0], [x0, z1], [x1, z1]].forEach(([x, z]) => bloque(x - .03, 0, z - .03, x + .03, 2.0, z + .03, m));
    for (let n = 0; n < 4; n++) bloque(x0, .3 + n * .55, z0, x1, .33 + n * .55, z1, m);
    const largoX = (x1 - x0) >= (z1 - z0), pn = Math.max(1, Math.floor((largoX ? x1 - x0 : z1 - z0) / .42));
    huecos.E = { cap: pn * 4, usados: 0, pos: i => { const a = (i % pn) * .42 + .03, y = .33 + Math.floor(i / pn) * .55;
      return largoX ? [x0 + a, y, z0 + .05, x0 + a + .38, y + .32, z1 - .05] : [x0 + .05, y, z0 + a, x1 - .05, y + .32, z0 + a + .38]; } };
  }
  ['A1', 'A2', 'A3'].forEach(tarima); estanteFarm();
  const poner = (k, it, ref) => { const h = huecos[k]; if (h.usados >= h.cap) return false;
    const b = h.pos(h.usados++); cargas.push({ i: loteCarga.add(...b, ref, '#ead9c0'), it, ref, zcol: '#ec4899' }); return true; };
  ['A1', 'A2', 'A3', 'E'].forEach(k => sub[k].lista.forEach(it => poner(k, it, sub[k])));
  const orden = ['A2', 'A1', 'A3'];   // la zona única se reparte en las tres tarimas (y si no cabe, al estante)
  general.forEach((it, n) => { for (const k of [...orden.slice(n % 3), ...orden.slice(0, n % 3), 'E']) if (poner(k, it, zFarm)) break; });
  ['A1', 'A2', 'A3', 'E'].forEach(k => {
    const [x0, z0, x1, z1] = FARM_SUB[k].r, ref = refDe(k), alto = k === 'E' ? 2.0 : 2.0;
    loteHit.add(x0, 0, z0, x1, alto, z1, ref);
    if (ref !== zFarm) { ref.centro = new THREE.Vector3((x0 + x1) / 2, 1, (z0 + z1) / 2); zonasPiso.push(ref); }
    const n = ref === zFarm ? '' : ` · ${ref.lista.length} LPN`;
    etiqueta(FARM_SUB[k].nom.split(' · ')[0] + (k === 'E' ? ' · Estante packing' : '') + n, (x0 + x1) / 2, k === 'E' ? 2.4 : 1.1, (z0 + z1) / 2, 'zona');
  });
  if (hayGeneral || !Object.values(sub).some(z => z !== zFarm && z.lista.length)) zonasPiso.push(zFarm);
  zFarm.centro = new THREE.Vector3((f.x0 + f.x1) / 2, 1, (f.z0 + f.z1) / 2);
  etiqueta(`P1 · Farmacia · ${zFarm.lista.length} LPN`, zFarm.centro.x, 2.9, zFarm.centro.z, 'grupo');
})();

// --- Bodega E (otra nave del sitio): almacenamiento A1, mermas y 2 andenes
(function () {
  const [ax, az] = qe(0, 0), [bx, bz] = qe(18.7, 12.6);
  bloque(ax - .5, -0.4, az - .5, bx + .5, 0, bz + .5, mat('#f4f5f7', { roughness: .95 }), false);
  bloque(ax - .5, 0, az - .5, bx + .5, 7, az - .3, mat('#f2d7b0', { roughness: .9 }));                     // muro de fondo (color de la foto)
  bloque(ax - .5, 0, az - .3, ax - .3, 7, bz + .5, mat('#f2d7b0', { roughness: .9, transparent: true, opacity: .6 }), false);
  bloque(bx + .3, 0, az - .3, bx + .5, .3, bz + .5, matMuro); bloque(ax - .3, 0, bz + .3, bx + .3, .3, bz + .5, matMuro);
  const [mx0, mz0] = qe(1.0, 1.1), [mx1, mz1] = qe(3.2, 9.3);
  plano(mx0, mz0, mx1, mz1, '#fee2e2', .01); marco(mx0, mz0, mx1, mz1, '#f87171', .1);
  const [nx0, nz0] = qe(0.9, 9.8), [nx1, nz1] = qe(4.8, 11.6);
  plano(nx0, nz0, nx1, nz1, '#fee2e2', .01); marco(nx0, nz0, nx1, nz1, '#f87171', .1);
  const [sx0, sz0] = qe(3.4, 1.0), [sx1, sz1] = qe(17.8, 9.4);
  marco(sx0, sz0, sx1, sz1, '#94a3b8', .08);
  etiqueta('Bodega E', (ax + bx) / 2, 7.5, (az + bz) / 2 - 3, 'titulo');
  etiqueta('A1 · Almacenamiento', (sx0 + sx1) / 2, .6, sz1 + 1.2, 'grupo');
  // andenes de Bodega E
  [[8.0, 9.8], [11.3, 13.1]].forEach(([a, b], i) => {
    const [x0] = qe(a, 0), [x1] = qe(b, 0), xc = (x0 + x1) / 2, z = bz + .5;
    bloque(x0, 0, z, x1, 1.1, z + 1.2, mat('#9ca3af'));
    bloque(xc - 1.3, 1.1, z + 1.4, xc + 1.3, 4, z + 13.5, matCamion); bloque(xc - 1.25, .6, z + 13.7, xc + 1.25, 3.4, z + 16.5, matCabina);
    etiqueta('Andén E' + (i + 1), xc, 4.8, z + .6, 'verde');
  });
  // mermas de Bodega E: ZONA-MERMA
  zonaPallets('Mermas (Bodega E)', zonasStock['ZONA-MERMA'], [mx0, mz0, mx1, mz1], '#dc2626');
  window.__bodegaE = { x0: ax, z0: az, x1: bx, z1: bz };
})();

[loteParante, loteViga, loteMadera, loteCarga, loteLibre, loteHit].forEach(l => l.armar());
loteLibre.mesh.visible = false; loteHit.mesh.visible = false;
const sel = new THREE.LineSegments(new THREE.EdgesGeometry(caja), new THREE.LineBasicMaterial({ color: '#0d9488' }));
sel.visible = false; scene.add(sel);
const pin = new THREE.Mesh(new THREE.ConeGeometry(.3, .8, 18), new THREE.MeshStandardMaterial({ color: '#0d9488', emissive: '#0d9488', emissiveIntensity: .4 }));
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
  if (modo === 'zona') return c.zcol || (ref.tipo === 'arena' ? (ref.arena === 'ME' ? '#dc2626' : '#c08a4a') : ref.piso ? '#f97316' : (ref.niv <= 1 ? '#10b981' : '#3b82f6'));
  if (modo === 'qa') return it.qa === 'RECHAZADO' ? '#dc2626' : it.qa === 'CUARENTENA' ? '#f59e0b' : '#16a34a';
  const d = diasVence(it.v); return d === null ? '#94a3b8' : d < 0 ? '#dc2626' : d <= 90 ? '#f59e0b' : d <= 180 ? '#eab308' : '#16a34a';
}
function pintar() {
  cargas.forEach(c => loteCarga.color(c.i, colorDe(c))); if (loteCarga.mesh.instanceColor) loteCarga.mesh.instanceColor.needsUpdate = true;
  const LEY = {
    real: [['#ead9c0', 'Carga (cajas)'], ['#b7834f', 'Pallet de madera']],
    zona: [['#10b981', 'Picking (nivel 1)'], ['#3b82f6', 'Reserva (nivel 2+)'], ['#f97316', 'Rack C a piso (C2)'], ['#c08a4a', 'Arena'], ['#dc2626', 'Mermas'], ['#f59e0b', 'Andén'], ['#ec4899', 'Farmacia / Giwi']],
    venc: [['#dc2626', 'Vencido'], ['#f59e0b', '≤ 90 días'], ['#eab308', '≤ 180 días'], ['#16a34a', '> 180 días'], ['#94a3b8', 'Sin fecha']],
    qa: [['#16a34a', 'Aprobado'], ['#f59e0b', 'Cuarentena'], ['#dc2626', 'Rechazado']],
    sku: ORDEN_SKU.slice(0, 12).map(s => [colorSku(s), s]).concat(ORDEN_SKU.length > 12 ? [['#e2e8f0', `… y ${ORDEN_SKU.length - 12} SKU más`]] : []),
  };
  const l = busqueda ? [['#f59e0b', 'Coincide con la búsqueda'], ['#e2e8f0', 'Resto']] : LEY[modo];
  $('#leyenda').innerHTML = l.map(([c, t]) => `<div class="ley"><i style="background:${c}"></i>${t}</div>`).join('') +
    (verLibres ? '<div class="ley"><i style="background:rgba(34,197,94,.35)"></i>Posición libre</div>' : '');
}

// ================================================================ cámara
function distEncuadre(ancho, fondo) {
  const t = Math.tan(THREE.MathUtils.degToRad(camera.fov / 2)), libre = Math.max(300, innerWidth - (innerWidth > 900 ? 346 : 0));
  return Math.max((ancho / 2) / (t * libre / innerHeight), (fondo / 2) / t);
}
const BE = window.__bodegaE;
const VISTAS = {
  iso: () => { const t = new THREE.Vector3(LX / 2, 0, LZ * .56), d = new THREE.Vector3(-.55, .95, 1).normalize(); return [t.clone().add(d.multiplyScalar(distEncuadre(LX + 14, LZ) * 1.05)), t]; },
  planta: () => { const x0 = BE.x0 - 4, x1 = LX + 4, t = new THREE.Vector3((x0 + x1) / 2, 0, LZ / 2); return [new THREE.Vector3(t.x, distEncuadre(x1 - x0, LZ + 40), t.z + .01), t]; },
  anden: () => [new THREE.Vector3(LX * .62, 7, LZ + 22), new THREE.Vector3(LX * .45, 1.5, LZ * .55)],
};
let vuelo = null;
function volar(p, t, ms = 900) { vuelo = { p0: camera.position.clone(), t0: controls.target.clone(), p1: p, t1: t, ini: performance.now(), ms }; }
function vista(k, inmediato) { const [p, t] = VISTAS[k](); if (inmediato) { camera.position.copy(p); controls.target.copy(t); } else volar(p, t); }
function encuadre() {
  const panel = innerWidth > 900 ? 346 : 0; camera.aspect = innerWidth / innerHeight;
  if (panel) camera.setViewOffset(innerWidth + panel, innerHeight, panel, 0, innerWidth, innerHeight); else camera.clearViewOffset();
  camera.updateProjectionMatrix(); renderer.setSize(innerWidth, innerHeight);
}
encuadre(); vista('iso', true);
document.querySelectorAll('[data-cam]').forEach(b => b.onclick = () => {
  document.querySelectorAll('[data-cam]').forEach(x => x.classList.toggle('on', x === b)); rackFoco = null; farmP2.forEach(m => m.visible = true); pintarRacks(); vista(b.dataset.cam);
});
function enfocarRack(l) {
  rackFoco = l; pintarRacks(); if (!l) return;
  const r = RACKS[l], L = r.z1 - r.z0, cen = new THREE.Vector3((r.x0 + r.x1) / 2, r.alto / 2, (r.z0 + r.z1) / 2);
  volar(new THREE.Vector3(cen.x + r.lado * Math.max(7, L * .5), Math.max(5, L * .25 + 2), cen.z + L * .2), cen);
}
function irA(ref) {
  const c = ref.centro; if (!c) return;
  const dir = camera.position.clone().sub(controls.target).normalize();
  volar(c.clone().add(dir.multiplyScalar(11)).add(new THREE.Vector3(0, 1.5, 0)), c.clone()); seleccionar(ref);
}

// ================================================================ interacción
const ray = new THREE.Raycaster(), mouse = new THREE.Vector2();
function tocar(e) {
  const r = renderer.domElement.getBoundingClientRect();
  mouse.set(((e.clientX - r.left) / r.width) * 2 - 1, -((e.clientY - r.top) / r.height) * 2 + 1); ray.setFromCamera(mouse, camera);
  const h = ray.intersectObject(loteHit.mesh, false)[0]; return h ? loteHit.l[h.instanceId].ref : null;
}
const nombre = p => p.tipo === 'zona' ? `${p.lista.length} LPN`
  : p.tipo === 'arena' ? `${BLOQ[p.arena].nom} · ${p.arena === 'ME' ? 'fila ' + pad2(p.fila) + ' · posición ' + pad2(p.posn) : 'sector ' + p.fila + ' · columna ' + pad2(p.posn)}`
  : `Rack ${p.rack} · columna ${pad2(p.col)} · nivel ${pad2(p.niv)}${p.piso ? ' (a piso, C2)' : p.niv <= 1 ? ' (picking)' : ' (reserva)'}`;
const fila = (a, b) => `<div class="fila"><span>${a}</span><span>${b}</span></div>`;
function seleccionar(ref) {
  seleccion = ref; const el = $('#detalle');
  if (!ref) { el.style.display = 'none'; sel.visible = pin.visible = false; return; }
  const items = ref.tipo === 'zona' ? ref.lista : ref.items;
  el.innerHTML = `<span class="x" id="cerrar">✕</span><h3>${ref.tipo === 'zona' ? ref.nom : ref.cod}</h3><div style="color:#475569;margin-bottom:8px">${nombre(ref)}${ref.tipo === 'arena' ? ` · ${lpns(ref.items).length} de ${ref.cap} pallets` : ''}</div>` +
    (items.length ? items.slice(0, 150).map(i => { const d = diasVence(i.v);
      return `<div class="item"><b>${i.sku}</b><div style="color:#475569;font-size:12px;margin-bottom:4px">${i.d || ''}</div>` + fila('LPN', i.lpn) +
        fila('Unidades', (i.un || 0).toLocaleString('es-CL') + (i.cj ? ` (${i.cj} cajas)` : '')) + (i.lote ? fila('Lote', i.lote) : '') +
        (i.v ? fila('Vencimiento', i.v + (d === null ? '' : ` · ${d < 0 ? 'vencido' : d + ' días'}`)) : '') + (i.qa ? fila('Calidad', i.qa) : '') + '</div>'; }).join('')
      : '<div class="vacio">Libre: sin LPN en el WMS.</div>');
  el.style.display = 'block'; $('#cerrar').onclick = () => seleccionar(null);
  const hi = loteHit.l[ref.hit !== undefined ? ref.hit : loteHit.l.findIndex(b => b.ref === ref)];
  if (hi) { sel.position.set((hi.x0 + hi.x1) / 2, (hi.y0 + hi.y1) / 2, (hi.z0 + hi.z1) / 2); sel.scale.set(hi.x1 - hi.x0 + .1, hi.y1 - hi.y0 + .1, hi.z1 - hi.z0 + .1);
            sel.visible = true; pin.position.set(sel.position.x, hi.y1 + .8, sel.position.z); pin.visible = true; }
}
let abajo = null;
renderer.domElement.addEventListener('pointerdown', e => { abajo = [e.clientX, e.clientY]; });
renderer.domElement.addEventListener('pointerup', e => { if (abajo && Math.hypot(e.clientX - abajo[0], e.clientY - abajo[1]) < 5 && e.button === 0) seleccionar(tocar(e)); abajo = null; });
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
document.querySelectorAll('[data-modo]').forEach(b => b.onclick = () => { document.querySelectorAll('[data-modo]').forEach(x => x.classList.toggle('on', x === b)); modo = b.dataset.modo; pintar(); });
$('#libres').onclick = () => { verLibres = !verLibres; $('#libres').classList.toggle('on', verLibres); loteLibre.mesh.visible = verLibres; pintar(); };
$('#buscar').oninput = e => {
  busqueda = e.target.value.trim().toUpperCase(); pintar();
  const res = $('#resultados'); if (!busqueda) { res.innerHTML = ''; return; }
  const hits = [...posiciones.values(), ...arenas.values()].filter(p => p.items.some(i => coincide(i)) || p.cod.includes(busqueda)).concat(zonasPiso.filter(z => z.lista.some(i => coincide(i))));
  res.innerHTML = `${hits.length} resultado(s)` + hits.slice(0, 14).map((p, k) => { const l = p.tipo === 'zona' ? p.lista : p.items;
    return `<div data-k="${k}">${p.tipo === 'zona' ? p.nom : p.cod} · ${l[0] ? l[0].sku : 'libre'}</div>`; }).join('');
  res.querySelectorAll('[data-k]').forEach(d => d.onclick = () => irA(hits[+d.dataset.k]));
};
function irFarmacia() {   // entra a farmacia: oculta la oficina del 2.º piso para ver adentro
  rackFoco = 'FARMACIA'; farmP2.forEach(m => m.visible = false); pintarRacks();
  const c = new THREE.Vector3((FARM.x0 + FARM.x1) / 2, 0, (FARM.z0 + FARM.z1) / 2);
  volar(new THREE.Vector3(c.x - 1.5, 13.5, c.z + 10.5), c);
}
function pintarRacks() {
  const el = $('#racks');
  el.innerHTML = `<div class="rack ${!rackFoco ? 'on' : ''}" data-r=""><span class="l">⌂</span><span class="n" style="color:#0f172a">Toda la bodega</span></div>` +
    letras.filter(l => RACKS[l]).map(l => { const r = infoRack[l], pc = r.total ? Math.round(r.ocup * 100 / r.total) : 0;
      return `<div class="rack ${rackFoco === l ? 'on' : ''}" data-r="${l}"><span class="l">${l}</span><span class="n">${RACKS[l].grupo}</span><span class="barra"><i style="width:${pc}%"></i></span><span class="p">${r.ocup}/${r.total}</span></div>`; }).join('') +
    Object.entries(bloquesArena).map(([k, b]) => { const pc = b.pos ? Math.round(b.ocup * 100 / b.pos) : 0, col = k === 'ME' ? '#dc2626' : '#b45309';
      return `<div class="rack" data-a="${k}"><span class="l" style="color:${col}">${k}</span><span class="n">${BLOQ[k].nom}</span><span class="barra"><i style="width:${pc}%;background:${col}"></i></span><span class="p">${b.ocup}/${b.pos}</span></div>`; }).join('') +
    `<div class="rack ${rackFoco === 'FARMACIA' ? 'on' : ''}" data-f="1"><span class="l" style="color:#db2777">FA</span><span class="n">Farmacia (P1)</span><span class="barra"><i style="width:0"></i></span><span class="p">${zFarm.lista.length} LPN</span></div>` +
    `<div class="rack" data-e="1"><span class="l">E</span><span class="n">Ir a Bodega E (otra nave)</span></div>`;
  el.querySelectorAll('[data-r]').forEach(d => d.onclick = () => { farmP2.forEach(m => m.visible = true); if (d.dataset.r) enfocarRack(d.dataset.r); else { rackFoco = null; pintarRacks(); vista('iso'); } });
  el.querySelectorAll('[data-f]').forEach(d => d.onclick = () => { irFarmacia(); });
  el.querySelectorAll('[data-a]').forEach(d => d.onclick = () => { const b = bloquesArena[d.dataset.a]; const c = new THREE.Vector3((b.x0 + b.x1) / 2, 1, (b.z0 + b.z1) / 2);
    volar(c.clone().add(new THREE.Vector3(-4, 14, 18)), c); });
  el.querySelectorAll('[data-e]').forEach(d => d.onclick = () => { const c = new THREE.Vector3((BE.x0 + BE.x1) / 2, 0, (BE.z0 + BE.z1) / 2);
    volar(c.clone().add(new THREE.Vector3(-8, 34, 44)), c); });
}
const fz = [...fuera.entries()];
$('#fuera').innerHTML = fz.length ? `<h2>Ubicaciones fuera del modelo</h2><div class="lista">${fz.slice(0, 40).map(([c, l]) => `<div><b>${c}</b> · ${l.length ? l.length + ' LPN' : 'libre'}</div>`).join('')}</div>` : '';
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
    if (e.tipo === 'col' && !e.siempre) ver = rackFoco === e.soloRack;
    if (e.tipo === 'col' && e.siempre) ver = dist < 30;
    if (e.tipo === 'rack' && !e.siempre) ver = dist < 75 || rackFoco === e.el.textContent;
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
function bucle(t) {
  if (vuelo) { const k = Math.min(1, (t - vuelo.ini) / vuelo.ms), s = k < .5 ? 4 * k * k * k : 1 - Math.pow(-2 * k + 2, 3) / 2;
    camera.position.lerpVectors(vuelo.p0, vuelo.p1, s); controls.target.lerpVectors(vuelo.t0, vuelo.t1, s); if (k >= 1) vuelo = null; }
  if (pin.visible) pin.position.y += Math.sin(t / 250) * .003;
  controls.update(); renderer.render(scene, camera); actualizarEtiquetas(); requestAnimationFrame(bucle);
}
requestAnimationFrame(bucle);
addEventListener('resize', encuadre);
window.__gemelo = { scene, camera, controls, LX, LZ, RACKS };
}
</script>
</body>
</html>
"""
