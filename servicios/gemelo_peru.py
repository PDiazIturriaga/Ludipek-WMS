"""Gemelo digital profesional de la Bodega Perú Céntrica (motor Three.js / WebGL).

Dibuja la nave A1 de Céntrica según el layout revisado del 23-12 (85,5 × 9,8 m más la rampa):
racks reforzados A, B y C y rack D, estante E1, refrigeradoras R01-R07 (cadena de frío), pisos
P1-P5, fármacos, zonas de despacho, mesas de picking/packing y contenedores de oficina.
Encima pone los datos vivos del WMS (script 148): cada pallet o caja en su ubicación, coloreado por
SKU, zona, vencimiento o calidad, con buscador, detalle y ocupación.

Usa la misma página base que el gemelo de Santiago (gemelo_pro): si Three.js no carga, abre el
gemelo básico. Las medidas están en LAYOUT, en metros, tomadas del plano.
"""
import base64
import json

from servicios.gemelo_pro import PLANTILLA_PRO

_CABECERA = PLANTILLA_PRO[: PLANTILLA_PRO.index("function iniciar() {")].replace(
    '<button data-cam="anden">Desde el andén</button>', '<button data-cam="anden">Desde la rampa</button>')


def envolver_con_respaldo(datos: dict, html_basico: str) -> str:
    respaldo = base64.b64encode(html_basico.encode("utf-8")).decode("ascii")
    return (_CABECERA + CUERPO_PERU) \
        .replace("__DATOS__", json.dumps(datos, ensure_ascii=False).replace("</", "<\\/")) \
        .replace("__RESPALDO__", respaldo)


CUERPO_PERU = r"""function iniciar() {
const D = __DATOS__;
const $ = s => document.querySelector(s);
$('#bod').textContent = 'Bodega Perú Céntrica';
$('#gen').textContent = 'Actualizado ' + D.generado + ' · ubicaciones y stock del WMS · nave A1';
const diasVence = v => { const m = /^(\d{2})[-\/](\d{2})[-\/](\d{4})/.exec(v || ''); return m ? Math.round((new Date(+m[3], +m[2] - 1, +m[1]) - new Date()) / 864e5) : null; };

// ================================================================ LAYOUT (metros; x = largo de la nave, z = fondo; z = 0 muro de atrás)
const LX = 85.5, LZ = 9.8;
const RACK = {   // letra: x inicial, z inicial, columnas, niveles, ancho de columna, fondo, frente (+1 hacia +z, -1 hacia -z)
  A: { x: 14.5, z: 8.5, cols: 12, nivs: 3, w: 1.257, prof: 1.2, frente: -1, grupo: 'Racks reforzados' },
  B: { x: 14.5 + 12 * 1.257, z: 8.5, cols: 20, nivs: 4, w: 1.257, prof: 1.2, frente: -1, grupo: 'Racks reforzados' },
  C: { x: 14.5 + 32 * 1.257, z: 8.5, cols: 24, nivs: 5, w: 1.257, prof: 1.2, frente: -1, grupo: 'Racks reforzados' },
  D: { x: 62.6, z: 0.37, cols: 20, nivs: 4, w: 1.115, prof: 1.05, frente: 1, grupo: 'Rack D' },
};
const NIVEL_H = 1.6, ALTO_PAL = 1.25;
// Pisos: posiciones a lo largo (x), y cuántos pallets caben en cada una: ancho × fondo × alto
const PISOS = {
  P1: { nom: 'Piso Inaba P1', x0: 31.0, x1: 50.3, z0: 0.3, z1: 2.6, pos: 21, filas: 1, celda: [1, 2, 3], picking: true },
  P2: { nom: 'Piso Inaba P2', x0: 54.9, x1: 60.7, z0: 0.2, z1: 2.6, pos: 5, filas: 2, celda: [1, 1, 4] },
  P3: { nom: 'Piso Inaba P3', x0: 73.3, x1: 84.9, z0: 2.7, z1: 4.9, pos: 10, filas: 1, celda: [1, 2, 3] },
  P4: { nom: 'Piso P4 · rampa', x0: -10.6, x1: -1.0, z0: 4.0, z1: 6.3, pos: 5, filas: 1, celda: [2, 2, 2] },
  P5: { nom: 'Piso Farmina P5', x0: 14.6, x1: 50.3, z0: 6.0, z1: 8.4, pos: 5, filas: 1, celda: [4, 2, 1] },
};
const FRIO = { x0: 14.6, z0: 0.12, ancho: 1.02, fondo: 0.78, alto: 2.05, n: 7, niveles: 5 };      // R-01 … R-07
const ESTANTE = { x0: 9.3, x1: 13.7, z0: 8.85, z1: 9.5, pos: 3, niveles: 4, alto: 2.2 };           // E1-01-01 …
const AREAS = {
  farmacos: { x0: 22.0, z0: 0.12, x1: 29.7, z1: 3.0, nom: 'Fármacos' },
  despacho: [{ x0: 1.1, z0: 4.0, x1: 7.9, z1: 5.5 }, { x0: 1.1, z0: 6.4, x1: 7.9, z1: 7.6 }, { x0: 1.1, z0: 8.2, x1: 7.9, z1: 9.5 }],
  mesas: { x0: 9.3, z0: 5.8, x1: 13.7, z1: 8.1 },
  rampa: { x0: -16.9, z0: 3.8, x1: -0.2, z1: 9.6 },
};

// ================================================================ datos del WMS
const posiciones = new Map();      // cada ubicación del layout: {cod, tipo, items, ...}
const fuera = new Map();
const norm = u => String(u || '').trim().toUpperCase();
function alta(cod, o) { if (!posiciones.has(cod)) posiciones.set(cod, Object.assign({ cod, items: [] }, o)); return posiciones.get(cod); }
Object.entries(RACK).forEach(([l, r]) => { for (let c = 1; c <= r.cols; c++) for (let n = 1; n <= r.nivs; n++)
  alta(`${l}-${String(c).padStart(2, '0')}-${String(n).padStart(2, '0')}`, { tipo: 'rack', rack: l, col: c, niv: n }); });
for (let c = 1; c <= ESTANTE.pos; c++) for (let n = 1; n <= ESTANTE.niveles; n++) alta(`E1-${String(c).padStart(2, '0')}-${String(n).padStart(2, '0')}`, { tipo: 'estante', col: c, niv: n });
for (let c = 1; c <= FRIO.n; c++) for (let n = 1; n <= FRIO.niveles; n++) alta(`R-${String(c).padStart(2, '0')}-${String(n).padStart(2, '0')}`, { tipo: 'frio', col: c, niv: n });
Object.entries(PISOS).forEach(([k, p]) => { for (let i = 1; i <= p.pos * p.filas; i++) alta(`${k}-${String(i).padStart(2, '0')}`, { tipo: 'piso', piso: k, i }); });
const zonaFarmacos = { cod: 'Fármacos', nom: 'Fármacos', tipo: 'zona', lista: [] };
const zonaDespacho = { cod: 'Andén / despacho', nom: 'Andén / despacho', tipo: 'zona', lista: D.anden };
const zonaPicking = { cod: 'Zona picking', nom: 'Zona picking', tipo: 'zona', lista: [] };
D.ubicaciones.forEach(u => { u = norm(u); if (!posiciones.has(u) && !/^ZONA|^FARMAC/.test(u)) fuera.set(u, []); });
D.stock.forEach(it => {
  const u = norm(it.u);
  if (posiciones.has(u)) return posiciones.get(u).items.push(it);
  if (/^FARMAC|FARMACOS/.test(u)) return zonaFarmacos.lista.push(it);
  if (u.startsWith('ZONA-PICKING')) return zonaPicking.lista.push(it);
  if (!fuera.has(u)) fuera.set(u, []); fuera.get(u).push(it);
});
const ubic = [...posiciones.values()];

// ================================================================ escena
const cont = $('#lienzo');
const renderer = new THREE.WebGLRenderer({ antialias: true, powerPreference: 'high-performance' });
renderer.setPixelRatio(Math.min(devicePixelRatio, 2)); renderer.setSize(innerWidth, innerHeight);
renderer.outputColorSpace = THREE.SRGBColorSpace; renderer.toneMapping = THREE.ACESFilmicToneMapping; renderer.toneMappingExposure = 1.05;
renderer.shadowMap.enabled = true; renderer.shadowMap.type = THREE.PCFSoftShadowMap;
cont.appendChild(renderer.domElement);
const scene = new THREE.Scene();
scene.background = new THREE.Color('#4a5161'); scene.fog = new THREE.Fog('#4a5161', 260, 700);
const camera = new THREE.PerspectiveCamera(36, innerWidth / innerHeight, 0.3, 900);
const controls = new OrbitControls(camera, renderer.domElement);
controls.enableDamping = true; controls.dampingFactor = 0.08; controls.maxPolarAngle = Math.PI * 0.495;
controls.minDistance = 3; controls.maxDistance = 260; controls.screenSpacePanning = true;
scene.add(new THREE.HemisphereLight('#ffffff', '#b8c0cc', 1.25));
const sol = new THREE.DirectionalLight('#ffffff', 2.1);
sol.position.set(LX * .35, 45, LZ + 30); sol.target.position.set(LX / 2, 0, LZ / 2);
sol.castShadow = true; sol.shadow.mapSize.set(4096, 2048); sol.shadow.bias = -0.0004; sol.shadow.normalBias = 0.03;
Object.assign(sol.shadow.camera, { left: -62, right: 62, top: 30, bottom: -30, near: 5, far: 160 });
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

// --- nave: losa, borde y muro del fondo
bloque(-0.6, -0.4, -0.6, LX + 0.6, 0, LZ + 0.6, mat('#f4f5f7', { roughness: .95 }), false);
const matMuro = mat('#e6e8ec');
bloque(-0.6, 0, -0.6, LX + 0.6, 0.3, -0.35, matMuro); bloque(-0.6, 0, LZ + 0.35, LX + 0.6, 0.3, LZ + 0.6, matMuro);
bloque(LX + 0.35, 0, -0.35, LX + 0.6, 0.3, LZ + 0.35, matMuro);
bloque(-0.6, 0, -0.35, -0.35, 0.3, 3.7, matMuro);                                           // muro izquierdo hasta las puertas
bloque(-0.6, 0, -0.6, LX + 0.6, 4.2, -0.45, mat('#dfe3e8', { transparent: true, opacity: .55 }), false);   // muro de fondo (corte)
// rampa exterior (más baja) con su piso P4
bloque(AREAS.rampa.x0, -0.6, AREAS.rampa.z0, AREAS.rampa.x1, -0.05, AREAS.rampa.z1, mat('#d8dbe0'), false);
marco(AREAS.rampa.x0, AREAS.rampa.z0, AREAS.rampa.x1, AREAS.rampa.z1, '#94a3b8', .08, -0.03);
etiqueta('Rampa A1', (AREAS.rampa.x0 + AREAS.rampa.x1) / 2 - 3, .4, 8.4, 'titulo');
// camión en la rampa
(function () {
  const z = 7.6, m1 = mat('#f1f5f9'), m2 = mat('#cbd5e1'), rueda = mat('#1f2937');
  bloque(-30, .55, z - 1.25, -18, 3.5, z + 1.25, m1); bloque(-33, .3, z - 1.2, -30.2, 3, z + 1.2, m2);
  [-29, -25, -20, -31.8].forEach(x => { bloque(x - .5, -.05, z - 1.3, x + .5, .95, z - 1.1, rueda); bloque(x - .5, -.05, z + 1.1, x + .5, .95, z + 1.3, rueda); });
})();
// líneas amarillas de pasillo y zonas
plano(14.4, 5.2, 84.9, 5.32, '#facc15');                         // pasillo central
plano(7.95, 3.4, 8.05, 9.8, '#facc15');                          // límite zona de despacho
AREAS.despacho.forEach((a, i) => { plano(a.x0, a.z0, a.x1, a.z1, '#e2e8f0', .01); marco(a.x0, a.z0, a.x1, a.z1, '#94a3b8', .06); });
etiqueta('Zonas de despacho', 4.5, .6, 3.4, 'grupo');
// contenedores de oficina (C1 vestidor / comedor, C2 oficinas)
const matCont = new THREE.MeshStandardMaterial({ color: '#9aa3ad', map: texturaContenedor(), roughness: .7, metalness: .2 });
bloque(2.2, 0, 0.2, 7.95, 2.6, 2.6, matCont); bloque(7.95, 0, 0.2, 13.7, 2.6, 2.6, matCont);
etiqueta('C1 · Vestidor / comedor', 5.1, 3.1, 1.4, 'grupo'); etiqueta('C2 · Oficinas', 10.8, 3.1, 1.4, 'grupo');
// mesas de picking / packing
const matMesa = mat('#e5e7eb'), matPata = mat('#64748b');
[[9.5, 5.95, 13.5, 6.85], [9.5, 7.1, 13.5, 8.0]].forEach(([x0, z0, x1, z1]) => {
  bloque(x0, .85, z0, x1, .92, z1, matMesa);
  [[x0 + .1, z0 + .1], [x1 - .15, z0 + .1], [x0 + .1, z1 - .15], [x1 - .15, z1 - .15]].forEach(([x, z]) => bloque(x, 0, z, x + .05, .85, z + .05, matPata));
});
etiqueta('Mesas picking / packing', 11.5, 1.6, 7, 'grupo');
// fármacos (zona)
plano(AREAS.farmacos.x0, AREAS.farmacos.z0, AREAS.farmacos.x1, AREAS.farmacos.z1, '#dbeafe', .01); marco(AREAS.farmacos.x0, AREAS.farmacos.z0, AREAS.farmacos.x1, AREAS.farmacos.z1, '#3b82f6', .08);
// columna y puertas
bloque(29.8, 0, 0.06, 30.2, 6, 0.45, mat('#475569'));
etiqueta('Puerta', 52.3, 1.4, -0.3, 'verde'); etiqueta('Puerta rampa', -0.3, 1.4, 5.3, 'verde'); etiqueta('Puerta rampa', -0.3, 1.4, 8.4, 'verde');
etiqueta('Nave A1 · Céntrica', 40, 0.1, LZ + 3.4, 'titulo');

// ================================================================ racks, estante, refrigeradoras, pisos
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
// Pallets de una posición: uno por LPN. El stock SIN LPN (carga por conteo) se estima con las unidades por pallet
// del SKU (script 172: ficha logística o mediana de las recepciones); sin ese dato queda un pallet por SKU.
const PU = D.pallet_un || {};
const lpns = lst => {
  const conLpn = new Map(), sinLpn = new Map();
  lst.forEach(i => {
    if (i.lpn) { if (!conLpn.has(i.lpn)) conLpn.set(i.lpn, i); return; }
    const g = sinLpn.get(i.sku);
    if (g) g.un += (i.un || 0); else sinLpn.set(i.sku, Object.assign({}, i, { un: i.un || 0 }));
  });
  const out = [...conLpn.values()];
  sinLpn.forEach(g => {
    const pu = (PU[String(g.sku).toUpperCase()] || {}).pu, n = pu > 0 ? Math.max(1, Math.ceil(g.un / pu)) : 1;
    for (let k = 0; k < n; k++) out.push(Object.assign({}, g, { est: pu > 0, sinDato: !(pu > 0) }));
  });
  return out;
};
const resumenPallets = items => {
  const nl = new Set(items.filter(i => i.lpn).map(i => i.lpn)).size, sin = lpns(items.filter(i => !i.lpn));
  if (!sin.length) return `${nl} LPN`;
  const aprox = sin.some(x => x.est) ? '≈' : '';
  return (nl ? `${nl} LPN + ` : '') + `${aprox}${sin.length} pallet${sin.length === 1 ? '' : 's'} sin LPN`;
};
const palletsItem = i => { const pu = (PU[String(i.sku).toUpperCase()] || {}).pu;
  return pu > 0 ? `≈ ${Math.max(1, Math.ceil((i.un || 0) / pu))} (${pu.toLocaleString('es-CL')} UN por pallet)` : 'sin dato de UN por pallet'; };
{ // aviso en el título: SKU sin LPN a los que les falta "unidades por pallet" (se dibujan como un solo pallet)
  const sinLpn = [...new Set(D.stock.filter(i => !i.lpn).map(i => String(i.sku).toUpperCase()))], faltan = sinLpn.filter(k => !((PU[k] || {}).pu > 0));
  if (sinLpn.length) $('#gen').textContent += faltan.length
    ? ` · ${faltan.length} de ${sinLpn.length} SKU sin LPN sin "cajas por pallet" (se ven como 1 pallet)` : ' · pallets sin LPN estimados por SKU';
}
// Racks A-D (script 149; antes B-E)
Object.entries(RACK).forEach(([l, r]) => {
  const L = r.cols * r.w, alto = r.nivs * NIVEL_H + .25, x0 = r.x, z0 = r.z, z1 = r.z + r.prof;
  rosado.push([x0 - .15, z0 - (r.frente < 0 ? .3 : 0), x0 + L + .15, z1 + (r.frente > 0 ? .3 : 0)]);
  for (let c = 0; c <= r.cols; c++) [[z0, z0 + .09], [z1 - .09, z1]].forEach(([a, b]) => loteParante.add(x0 + c * r.w - .045, 0, a, x0 + c * r.w + .045, alto, b));
  for (let n = 2; n <= r.nivs + 1; n++) for (let c = 0; c < r.cols; c++)
    [[z0, z0 + .07], [z1 - .07, z1]].forEach(([a, b]) => loteViga.add(x0 + c * r.w, (n - 1) * NIVEL_H - .13, a, x0 + (c + 1) * r.w, (n - 1) * NIVEL_H, b));
  r.L = L; r.alto = alto;
  r.etq = etiqueta(l, x0 - .6, alto + .5, (z0 + z1) / 2, 'rack');
  r.cols_e = [];
  for (let c = 1; c <= r.cols; c++) r.cols_e.push(etiqueta(String(c).padStart(2, '0'), x0 + (c - .5) * r.w, .05, r.frente > 0 ? z1 + .5 : z0 - .5, 'col', { soloRack: l }));
});
etiqueta('Racks reforzados A · B · C', 14.5 + 28 * 1.257, 8.6, 9.1, 'grupo');
etiqueta('Rack D', 62.6 + 11, 7.4, .9, 'grupo');
posiciones.forEach(p => {
  if (p.tipo !== 'rack') return;
  const r = RACK[p.rack], x0 = r.x + (p.col - 1) * r.w + .12, x1 = r.x + p.col * r.w - .12, z0 = r.z + .08, z1 = r.z + r.prof - .08, y0 = (p.niv - 1) * NIVEL_H + .02;
  p.centro = new THREE.Vector3((x0 + x1) / 2, y0 + .7, (z0 + z1) / 2);
  p.hit = loteHit.add(x0, y0, z0, x1, y0 + ALTO_PAL + .1, z1, p);
  if (p.items.length) pallet(x0, z0, x1, z1, y0, p.items[0], p);
  else p.libre = loteLibre.add(x0 + .05, y0 + .02, z0 + .05, x1 - .05, y0 + ALTO_PAL, z1 - .05, p);
});
rosado.forEach(([a, b, c, d]) => plano(a, b, c, d, '#f9c9cf', .008));
// Estante E1 (picking, todos sus niveles)
(function () {
  const e = ESTANTE, m = mat('#94a3b8', { metalness: .3, roughness: .5 }), w = (e.x1 - e.x0) / e.pos, hN = e.alto / e.niveles;
  for (let c = 0; c <= e.pos; c++) [[e.z0], [e.z1 - .05]].forEach(([z]) => bloque(e.x0 + c * w - .03, 0, z, e.x0 + c * w + .03, e.alto, z + .05, m));
  for (let n = 0; n <= e.niveles; n++) bloque(e.x0, .08 + n * hN - .03, e.z0, e.x1, .08 + n * hN, e.z1, m);
  posiciones.forEach(p => {
    if (p.tipo !== 'estante') return;
    const x0 = e.x0 + (p.col - 1) * w + .06, x1 = x0 + w - .12, y0 = .08 + (p.niv - 1) * hN;
    p.centro = new THREE.Vector3((x0 + x1) / 2, y0 + .2, (e.z0 + e.z1) / 2);
    p.hit = loteHit.add(x0, y0, e.z0, x1, y0 + hN - .05, e.z1, p);
    const lst = lpns(p.items).slice(0, 3);
    lst.forEach((it, k) => { const xx = x0 + k * (x1 - x0) / 3;
      cargas.push({ i: loteCarga.add(xx + .03, y0, e.z0 + .06, xx + (x1 - x0) / 3 - .03, y0 + hN * .62, e.z1 - .06, p, '#ead9c0'), it, ref: p }); });
    if (!lst.length) p.libre = loteLibre.add(x0, y0 + .01, e.z0 + .05, x1, y0 + hN * .62, e.z1 - .05, p);
  });
  etiqueta('Estante E1', (e.x0 + e.x1) / 2, e.alto + .6, (e.z0 + e.z1) / 2, 'rack', { siempre: true });
})();
// Refrigeradoras R01-R07 (cadena de frío)
(function () {
  const f = FRIO, cuerpo = mat('#1f2937', { roughness: .4, metalness: .3 }), interior = mat('#f8fafc', { emissive: '#e0f2fe', emissiveIntensity: .35 });
  const vidrio = new THREE.MeshStandardMaterial({ color: '#dbeafe', transparent: true, opacity: .22, roughness: .05, metalness: .1, depthWrite: false });
  const cartel = mat('#1e3a8a'), parrilla = mat('#e2e8f0', { metalness: .4, roughness: .4 });
  for (let k = 0; k < f.n; k++) {
    const x0 = f.x0 + k * f.ancho + .03, x1 = x0 + f.ancho - .06, z0 = f.z0, z1 = f.z0 + f.fondo;
    bloque(x0, 0, z0, x1, .28, z1, cuerpo);                                   // zócalo
    bloque(x0, .28, z0, x0 + .05, f.alto, z1, cuerpo); bloque(x1 - .05, .28, z0, x1, f.alto, z1, cuerpo);
    bloque(x0, .28, z0, x1, f.alto, z0 + .04, interior, false);               // fondo iluminado
    bloque(x0, f.alto, z0, x1, f.alto + .32, z1, cartel);                     // cabezal
    bloque(x0 + .05, .28, z1 - .03, x1 - .05, f.alto, z1, vidrio, false);     // puerta de vidrio
    etiqueta('R' + String(k + 1).padStart(2, '0'), (x0 + x1) / 2, f.alto + .16, z1 + .02, 'col', { siempre: true });
    const hN = (f.alto - .38) / f.niveles;
    for (let n = 0; n < f.niveles; n++) bloque(x0 + .05, .34 + n * hN, z0 + .04, x1 - .05, .36 + n * hN, z1 - .05, parrilla, false);
  }
  posiciones.forEach(p => {
    if (p.tipo !== 'frio') return;
    const x0 = f.x0 + (p.col - 1) * f.ancho + .1, x1 = x0 + f.ancho - .2, hN = (f.alto - .38) / f.niveles, y0 = .36 + (p.niv - 1) * hN;
    p.centro = new THREE.Vector3((x0 + x1) / 2, y0 + .15, f.z0 + f.fondo / 2);
    p.hit = loteHit.add(x0, y0, f.z0 + .06, x1, y0 + hN - .04, f.z0 + f.fondo - .06, p);
    const lst = lpns(p.items).slice(0, 4);
    lst.forEach((it, k) => { const xx = x0 + k * (x1 - x0) / 4;
      cargas.push({ i: loteCarga.add(xx + .02, y0, f.z0 + .12, xx + (x1 - x0) / 4 - .02, y0 + hN * .55, f.z0 + f.fondo - .12, p, '#ead9c0'), it, ref: p }); });
    if (!lst.length) p.libre = loteLibre.add(x0, y0 + .01, f.z0 + .1, x1, y0 + hN * .55, f.z0 + f.fondo - .1, p);
  });
  etiqueta('Biológicos · cadena de frío', f.x0 + f.n * f.ancho / 2, f.alto + 1.2, f.z0 + .4, 'grupo');
})();
// Pisos P1-P5: cada posición se llena por capas (ancho × fondo, luego hacia arriba)
const bloquesPiso = {};
Object.entries(PISOS).forEach(([k, P]) => {
  const y = k === 'P4' ? -0.05 : 0, anchoPos = (P.x1 - P.x0) / P.pos, fondoFila = (P.z1 - P.z0) / P.filas, [cx, cz, cy] = P.celda;
  plano(P.x0, P.z0, P.x1, P.z1, P.picking ? '#d1fae5' : '#ffedd5', y + .01); marco(P.x0, P.z0, P.x1, P.z1, P.picking ? '#10b981' : '#f97316', .08, y + .02);
  const bb = bloquesPiso[k] = { pos: 0, ocup: 0, pallets: 0, cap: 0 };
  posiciones.forEach(p => {
    if (p.tipo !== 'piso' || p.piso !== k) return;
    const fila = Math.floor((p.i - 1) / P.pos), col = (p.i - 1) % P.pos;
    const x0 = P.x0 + col * anchoPos, z0 = P.z0 + fila * fondoFila, w = anchoPos / cx, d = fondoFila / cz, cap = cx * cz * cy;
    if (col > 0) plano(x0 - .02, z0 + .1, x0 + .02, z0 + fondoFila - .1, '#fdba74', y + .015);
    p.cap = cap; p.centro = new THREE.Vector3(x0 + anchoPos / 2, y + .8, z0 + fondoFila / 2);
    p.hit = loteHit.add(x0 + .02, y, z0 + .02, x0 + anchoPos - .02, y + cy * (ALTO_PAL + .04) + .05, z0 + fondoFila - .02, p);
    const lst = lpns(p.items).slice(0, cap);
    for (let s = 0; s < cap; s++) {
      const capa = Math.floor(s / (cx * cz)), r = s % (cx * cz), ix = r % cx, iz = Math.floor(r / cx);
      const a0 = x0 + ix * w + .07, a1 = x0 + (ix + 1) * w - .07, b0 = z0 + iz * d + .07, b1 = z0 + (iz + 1) * d - .07, yy = y + capa * (ALTO_PAL + .04);
      if (lst[s]) pallet(a0, b0, a1, b1, yy, lst[s], p);
      else if (s < cx * cz || lst.length) { const li = loteLibre.add(a0 + .03, yy + .02, b0 + .03, a1 - .03, yy + ALTO_PAL, b1 - .03, p); if (p.libre === undefined) p.libre = li; }
    }
    bb.pos++; bb.cap += cap; bb.pallets += lst.length; if (lst.length) bb.ocup++;
  });
  bb.etq = etiqueta(`${P.nom} · ${bb.pallets}/${bb.cap} pallets`, (P.x0 + P.x1) / 2, y + (cy > 1 ? 3.6 : 2.2), (P.z0 + P.z1) / 2, 'grupo');
});
// zonas con LPN: andén / despacho, fármacos, zona picking
function zonaPallets(z, area, color, max = 60) {
  const porFila = Math.max(1, Math.floor((area.x1 - area.x0 - .3) / 1.15)), filas = Math.max(1, Math.floor((area.z1 - area.z0 - .3) / 1.15));
  const n = Math.min(z.lista.length, porFila * filas, max);
  for (let k = 0; k < n; k++) {
    const x = area.x0 + .2 + (k % porFila) * 1.15, zz = area.z0 + .2 + Math.floor(k / porFila) * 1.15;
    loteMadera.add(x, 0, zz, x + 1.0, .14, zz + 1.0, z);
    cargas.push({ i: loteCarga.add(x + .04, .14, zz + .04, x + .96, 1.05, zz + .96, z, '#ead9c0'), it: z.lista[k], ref: z, zcol: color });
  }
  loteHit.add(area.x0, 0, area.z0, area.x1, .06, area.z1, z);
  z.centro = new THREE.Vector3((area.x0 + area.x1) / 2, 1, (area.z0 + area.z1) / 2);
  z.etq = etiqueta(`${z.nom} · ${z.lista.length} LPN`, z.centro.x, 2.3, z.centro.z, 'grupo');
}
zonaPallets(zonaFarmacos, AREAS.farmacos, '#3b82f6');
let restoAnden = zonaDespacho.lista;
AREAS.despacho.forEach((a, i) => { const parte = { ...zonaDespacho, lista: restoAnden.slice(i * 6, i * 6 + 6) }; parte.lista.length && zonaPallets(Object.assign(parte, { nom: 'Andén / despacho' }), a, '#f59e0b', 6); });
zonaDespacho.centro = new THREE.Vector3(4.5, 1, 6.8);
loteHit.add(1.1, 0, 4.0, 7.9, .06, 9.5, zonaDespacho);
if (zonaPicking.lista.length) zonaPallets(zonaPicking, AREAS.mesas, '#10b981', 4);

[loteParante, loteViga, loteMadera, loteCarga, loteLibre, loteHit].forEach(l => l.armar());
loteLibre.mesh.visible = false; loteHit.mesh.visible = false;
const sel = new THREE.LineSegments(new THREE.EdgesGeometry(caja), new THREE.LineBasicMaterial({ color: '#0d9488' }));
sel.visible = false; scene.add(sel);
const pin = new THREE.Mesh(new THREE.ConeGeometry(.25, .7, 18), new THREE.MeshStandardMaterial({ color: '#0d9488', emissive: '#0d9488', emissiveIntensity: .4 }));
pin.rotation.x = Math.PI; pin.visible = false; scene.add(pin);

// ================================================================ colores
let modo = 'real', busqueda = '', seleccion = null, verLibres = false, rackFoco = null;
const PALETA = ['#2563eb', '#0891b2', '#7c3aed', '#db2777', '#ea580c', '#65a30d', '#0d9488', '#9333ea', '#c2410c', '#4f46e5', '#059669', '#b45309'];
const ORDEN_SKU = [...new Set([...D.stock, ...D.anden].map(i => i.sku))].sort();
const colorSku = s => PALETA[Math.max(0, ORDEN_SKU.indexOf(s)) % PALETA.length];
const coincide = (it, ref) => !busqueda || (it && (it.sku + ' ' + it.lpn + ' ' + (it.lote || '') + ' ' + (it.u || '') + ' ' + (it.d || '')).toUpperCase().includes(busqueda)) || (ref && ref.cod && ref.cod.toUpperCase().includes(busqueda));
const esPicking = p => p.tipo === 'estante' || p.tipo === 'frio' || (p.tipo === 'rack' && p.niv === 1) || (p.tipo === 'piso' && p.piso === 'P1');
function colorDe(c) {
  const it = c.it, ref = c.ref;
  if (busqueda) return coincide(it, ref) ? '#f59e0b' : '#e2e8f0';
  if (modo === 'real') return '#ead9c0';
  if (modo === 'sku') return colorSku(it.sku);
  if (modo === 'zona') return c.zcol || (ref.tipo === 'frio' ? '#0ea5e9' : ref.tipo === 'piso' && ref.piso !== 'P1' ? '#f97316' : esPicking(ref) ? '#10b981' : '#3b82f6');
  if (modo === 'qa') return it.qa === 'RECHAZADO' ? '#dc2626' : it.qa === 'CUARENTENA' ? '#f59e0b' : '#16a34a';
  const d = diasVence(it.v); return d === null ? '#94a3b8' : d < 0 ? '#dc2626' : d <= 90 ? '#f59e0b' : d <= 180 ? '#eab308' : '#16a34a';
}
function pintar() {
  cargas.forEach(c => loteCarga.color(c.i, colorDe(c))); if (loteCarga.mesh.instanceColor) loteCarga.mesh.instanceColor.needsUpdate = true;
  const LEY = {
    real: [['#ead9c0', 'Carga (cajas)'], ['#b7834f', 'Pallet de madera']],
    zona: [['#10b981', 'Picking (nivel 1, estante, P1)'], ['#3b82f6', 'Reserva (racks nivel 2+)'], ['#f97316', 'Pisos P2-P5'], ['#0ea5e9', 'Cadena de frío'], ['#f59e0b', 'Andén / despacho']],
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
const CX = (LX - 17) / 2;          // centro incluyendo la rampa
const VISTAS = {
  iso: () => { const t = new THREE.Vector3(CX, 0, LZ * .5), d = new THREE.Vector3(-.1, 1.05, 1).normalize(); return [t.clone().add(d.multiplyScalar(distEncuadre(LX + 24, LZ) * 1.12)), t]; },
  planta: () => [new THREE.Vector3(CX, distEncuadre(LX + 22, LZ + 6), LZ * .5 + .01), new THREE.Vector3(CX, 0, LZ * .5)],
  anden: () => [new THREE.Vector3(-22, 6.5, 6.5), new THREE.Vector3(30, 1.2, 4.9)],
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
  document.querySelectorAll('[data-cam]').forEach(x => x.classList.toggle('on', x === b)); rackFoco = null; pintarRacks(); vista(b.dataset.cam);
});
function enfocar(x0, x1, y1, zc, lado) {
  const cen = new THREE.Vector3((x0 + x1) / 2, y1 / 2, zc), L = x1 - x0;
  volar(new THREE.Vector3(cen.x - L * .12, Math.max(4, L * .25 + 2), zc + lado * Math.max(7, L * .55)), cen);
}
function enfocarRack(l) {
  rackFoco = l; pintarRacks(); if (!l) return;
  const r = RACK[l]; enfocar(r.x, r.x + r.L, r.alto, r.z + r.prof / 2, r.frente);
}
function irA(ref) {
  const c = ref.centro; if (!c) return;
  const dir = camera.position.clone().sub(controls.target).normalize();
  volar(c.clone().add(dir.multiplyScalar(9)).add(new THREE.Vector3(0, 1.5, 0)), c.clone()); seleccionar(ref);
}

// ================================================================ interacción
const ray = new THREE.Raycaster(), mouse = new THREE.Vector2();
function tocar(e) {
  const r = renderer.domElement.getBoundingClientRect();
  mouse.set(((e.clientX - r.left) / r.width) * 2 - 1, -((e.clientY - r.top) / r.height) * 2 + 1); ray.setFromCamera(mouse, camera);
  const h = ray.intersectObject(loteHit.mesh, false)[0]; return h ? loteHit.l[h.instanceId].ref : null;
}
const pad2 = n => String(n).padStart(2, '0');
const nombre = p => p.tipo === 'zona' ? `${p.lista.length} LPN`
  : p.tipo === 'rack' ? `Rack ${p.rack} · columna ${pad2(p.col)} · nivel ${pad2(p.niv)} (${p.niv === 1 ? 'picking' : 'reserva'})`
  : p.tipo === 'estante' ? `Estante E1 · posición ${pad2(p.col)} · nivel ${pad2(p.niv)} (picking)`
  : p.tipo === 'frio' ? `Refrigeradora R${pad2(p.col)} · nivel ${pad2(p.niv)} (cadena de frío · picking)`
  : `${PISOS[p.piso].nom} · posición ${pad2(p.i)} · ${p.cap} pallets${p.piso === 'P1' ? ' (picking)' : ''}`;
const fila = (a, b) => `<div class="fila"><span>${a}</span><span>${b}</span></div>`;
function seleccionar(ref) {
  seleccion = ref; const el = $('#detalle');
  if (!ref) { el.style.display = 'none'; sel.visible = pin.visible = false; return; }
  const items = ref.tipo === 'zona' ? ref.lista : ref.items;
  el.innerHTML = `<span class="x" id="cerrar">✕</span><h3>${ref.tipo === 'zona' ? ref.nom : ref.cod}</h3><div style="color:#475569;margin-bottom:8px">${nombre(ref)}${ref.tipo === 'piso' ? ` · ${lpns(ref.items).length} de ${ref.cap} pallets${ref.items.some(i => !i.lpn) ? ' (estimado)' : ''}` : ''}</div>` +
    (items.length ? items.slice(0, 150).map(i => { const d = diasVence(i.v);
      return `<div class="item"><b>${i.sku}</b><div style="color:#475569;font-size:12px;margin-bottom:4px">${i.d || ''}</div>` + fila('LPN', i.lpn || 'Sin LPN') + (!i.lpn ? fila('Pallets', palletsItem(i)) : '') +
        fila('Unidades', (i.un || 0).toLocaleString('es-CL') + (i.cj ? ` (${i.cj} cajas)` : '')) + (i.lote ? fila('Lote', i.lote) : '') +
        (i.v ? fila('Vencimiento', i.v + (d === null ? '' : ` · ${d < 0 ? 'vencido' : d + ' días'}`)) : '') + (i.qa ? fila('Calidad', i.qa) : '') + '</div>'; }).join('')
      : '<div class="vacio">Libre: sin LPN en el WMS.</div>');
  el.style.display = 'block'; $('#cerrar').onclick = () => seleccionar(null);
  const hi = loteHit.l[ref.hit !== undefined ? ref.hit : loteHit.l.findIndex(b => b.ref === ref)];
  if (hi) { sel.position.set((hi.x0 + hi.x1) / 2, (hi.y0 + hi.y1) / 2, (hi.z0 + hi.z1) / 2); sel.scale.set(hi.x1 - hi.x0 + .08, hi.y1 - hi.y0 + .08, hi.z1 - hi.z0 + .08);
            sel.visible = true; pin.position.set(sel.position.x, hi.y1 + .7, sel.position.z); pin.visible = true; }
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
    (items.length ? `${resumenPallets(items)} · ${un.toLocaleString('es-CL')} UN<br><span style="color:#94a3b8">${items[0].sku} · ${items[0].d || ''}</span>` : '<span style="color:#86efac">Libre</span>');
  tip.style.display = 'block'; tip.style.left = Math.min(e.clientX + 14, innerWidth - 310) + 'px'; tip.style.top = Math.min(e.clientY + 14, innerHeight - 110) + 'px';
});
renderer.domElement.addEventListener('pointerleave', () => $('#tip').style.display = 'none');
document.querySelectorAll('[data-modo]').forEach(b => b.onclick = () => { document.querySelectorAll('[data-modo]').forEach(x => x.classList.toggle('on', x === b)); modo = b.dataset.modo; pintar(); });
$('#libres').onclick = () => { verLibres = !verLibres; $('#libres').classList.toggle('on', verLibres); loteLibre.mesh.visible = verLibres; pintar(); };
const zonas = [zonaDespacho, zonaFarmacos, zonaPicking];
$('#buscar').oninput = e => {
  busqueda = e.target.value.trim().toUpperCase(); pintar();
  const res = $('#resultados'); if (!busqueda) { res.innerHTML = ''; return; }
  const hits = ubic.filter(p => p.items.some(i => coincide(i)) || p.cod.includes(busqueda)).concat(zonas.filter(z => z.lista.some(i => coincide(i))));
  res.innerHTML = `${hits.length} resultado(s)` + hits.slice(0, 14).map((p, k) => { const l = p.tipo === 'zona' ? p.lista : p.items;
    return `<div data-k="${k}">${p.tipo === 'zona' ? p.nom : p.cod} · ${l[0] ? l[0].sku : 'libre'}</div>`; }).join('');
  res.querySelectorAll('[data-k]').forEach(d => d.onclick = () => irA(hits[+d.dataset.k]));
};
function grupoLista() {
  const g = [];
  Object.keys(RACK).forEach(l => { const ps = ubic.filter(p => p.tipo === 'rack' && p.rack === l); g.push({ k: l, nom: l === 'D' ? 'Rack D' : 'Rack reforzado ' + l, ocup: ps.filter(p => p.items.length).length, total: ps.length, foco: () => enfocarRack(l) }); });
  const est = ubic.filter(p => p.tipo === 'estante'); g.push({ k: 'E1', nom: 'Estante E1', ocup: est.filter(p => p.items.length).length, total: est.length, foco: () => enfocar(ESTANTE.x0, ESTANTE.x1, ESTANTE.alto, ESTANTE.z0, -1) });
  const fr = ubic.filter(p => p.tipo === 'frio'); g.push({ k: 'R', nom: 'Refrigeradoras', ocup: fr.filter(p => p.items.length).length, total: fr.length, foco: () => enfocar(FRIO.x0, FRIO.x0 + FRIO.n * FRIO.ancho, FRIO.alto, FRIO.z0 + FRIO.fondo, 1) });
  Object.entries(PISOS).forEach(([k, P]) => { const b = bloquesPiso[k]; g.push({ k, nom: P.nom, ocup: b.pallets, total: b.cap, foco: () => enfocar(P.x0, P.x1, 3, (P.z0 + P.z1) / 2, P.z0 > 5 ? -1 : 1) }); });
  return g;
}
function pintarRacks() {
  const g = grupoLista(), el = $('#racks');
  el.innerHTML = `<div class="rack ${!rackFoco ? 'on' : ''}" data-g="-1"><span class="l">⌂</span><span class="n" style="color:#0f172a">Toda la bodega</span></div>` +
    g.map((x, i) => { const pc = x.total ? Math.round(x.ocup * 100 / x.total) : 0;
      return `<div class="rack ${rackFoco === x.k ? 'on' : ''}" data-g="${i}"><span class="l">${x.k}</span><span class="n">${x.nom}</span><span class="barra"><i style="width:${pc}%"></i></span><span class="p">${x.ocup}/${x.total}</span></div>`; }).join('');
  el.querySelectorAll('[data-g]').forEach(d => d.onclick = () => { const i = +d.dataset.g; if (i < 0) { rackFoco = null; pintarRacks(); vista('iso'); } else { rackFoco = g[i].k; g[i].foco(); pintarRacks(); } });
}
const fz = [...fuera.entries()];
$('#fuera').innerHTML = fz.length ? `<h2>Ubicaciones fuera del modelo</h2><div class="lista">${fz.slice(0, 40).map(([c, l]) => `<div><b>${c}</b> · ${l.length ? l.length + ' LPN' : 'libre'}</div>`).join('')}</div>` : '';
const conStock = ubic.filter(p => p.items.length).length;
$('#k_ocup').textContent = Math.round(conStock * 100 / ubic.length) + '%';
$('#k_pos').textContent = `${conStock} / ${ubic.length}`;
$('#k_lpn').textContent = D.stock.length.toLocaleString('es-CL');
$('#k_and').textContent = D.anden.length.toLocaleString('es-CL');
document.querySelector('#k_ocup + span').textContent = 'Ocupación de ubicaciones';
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
    if (e.tipo === 'rack' && !e.siempre) ver = dist < 60 || rackFoco === e.el.textContent;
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
window.__gemelo = { scene, camera, controls, LX, LZ };
}
</script>
</body>
</html>
"""
