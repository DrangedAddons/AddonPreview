'use strict';
const $ = id => document.getElementById(id);
const post = (path, body) => fetch(path, { method: 'POST', body: JSON.stringify(body) }).then(r => r.json());
const canvas = $('gl'), over = $('over'), view = $('view');
const gl = canvas.getContext('webgl2', { alpha: true, antialias: false, premultipliedAlpha: true, preserveDrawingBuffer: true });
const o2 = over.getContext('2d');
let info = null, scene = [], gen = 0, dirty = true, full = true, events = [], editing = false, sel = null, hover = null;
let GP = 1.875;                         // game pixels per virtual unit
const cam = { x: 0, y: 0, z: 1 };       // x,y: game pixel at the canvas centre; z: device px per game px
const H = () => info.screen[1];

// ---------------------------------------------------------------- GL
function program(vs, fs) {
  const p = gl.createProgram();
  for (const [t, s] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) {
    const o = gl.createShader(t); gl.shaderSource(o, s); gl.compileShader(o);
    if (!gl.getShaderParameter(o, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(o));
    gl.attachShader(p, o);
  }
  gl.linkProgram(p); return p;
}
const prog = program(`#version 300 es
in vec2 p; in vec2 uv; in vec4 c; in vec2 g; uniform vec2 size; out vec2 vuv; out vec4 vc; out vec2 vg;
void main(){ vuv=uv; vc=c; vg=g; gl_Position=vec4(p.x/size.x*2.-1., 1.-p.y/size.y*2., 0, 1); }`, `#version 300 es
precision highp float; in vec2 vuv; in vec4 vc; in vec2 vg; uniform sampler2D t, m; uniform float ds; uniform bool hasMask, add; out vec4 o;
void main(){ vec4 x=texture(t,vuv); x.rgb=mix(x.rgb, vec3(dot(x.rgb,vec3(.3,.59,.11))), ds); x*=vc;
 if(hasMask){ if(vg.x<0.||vg.x>1.||vg.y<0.||vg.y>1.) discard; x.a*=texture(m,vg).a; }
 o=vec4(x.rgb*x.a, add?0.:x.a); }`);
gl.useProgram(prog);
const U = {}; for (const n of ['size', 't', 'm', 'ds', 'hasMask', 'add']) U[n] = gl.getUniformLocation(prog, n);
gl.uniform1i(U.t, 0); gl.uniform1i(U.m, 1);
gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
[['p', 2, 0], ['uv', 2, 8], ['c', 4, 16], ['g', 2, 32]].forEach(([n, k, off]) => {
  const l = gl.getAttribLocation(prog, n); gl.enableVertexAttribArray(l); gl.vertexAttribPointer(l, k, gl.FLOAT, false, 40, off);
});
gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);

function upload(src, mip) {
  const t = gl.createTexture();
  gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, t);
  gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, src);
  if (mip) gl.generateMipmap(gl.TEXTURE_2D);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, mip ? gl.LINEAR_MIPMAP_LINEAR : gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
  return t;
}
const white = (() => { const c = document.createElement('canvas'); c.width = c.height = 1; const x = c.getContext('2d'); x.fillStyle = '#fff'; x.fillRect(0, 0, 1, 1); return { tex: upload(c), w: 1, h: 1 }; })();
let textures = new Map();
function texture(key) {
  if (key === 'white') return white;
  if (key === 'missing') return null;
  let t = textures.get(key);
  if (!t) {
    t = { tex: null }; textures.set(key, t);
    fetch('/tex?g=' + gen + '&k=' + encodeURIComponent(key)).then(async r => {
      if (!r.ok) throw 0;
      const u = (r.headers.get('X-Size') || '').split(',').map(Number);
      const b = await createImageBitmap(await r.blob(), { premultiplyAlpha: 'none', colorSpaceConversion: 'none' });
      t.tex = upload(b, true); t.w = b.width; t.h = b.height; t.uw = u[0] || b.width; t.uh = u[1] || b.height; dirty = true;
    }).catch(() => { t.bad = true; });
  }
  return t.tex ? t : null;
}
const fonts = new Map();
function font(path) {
  let f = fonts.get(path);
  if (!f) {
    f = { name: 'wow' + fonts.size, ready: false }; fonts.set(path, f);
    new FontFace(f.name, 'url(/font?p=' + encodeURIComponent(path) + ')').load().then(x => { document.fonts.add(x); f.ready = true; dirty = true; }, () => { f.name = 'sans-serif'; f.ready = true; dirty = true; });
  }
  return f.ready ? f : null;
}
const PAD = 4;
let words = new Map();
const pen = document.createElement('canvas').getContext('2d', { willReadFrequently: true });
const advances = new Map();
function advance(f, ch) {       // of a letter in a 1000 px font
  const key = f.name + ch; let a = advances.get(key);
  if (a === undefined) { pen.font = '1000px "' + f.name + '"'; pen.fontKerning = 'none'; a = pen.measureText(ch).width; advances.set(key, a); }
  return a;
}
// One run of text as a white texture. px: the font's size in game pixels, always whole;
// each letter moves the pen a whole game pixel count, as in the client.
function word(f, px, z, text, outline) {
  const key = f.name + '|' + px + '|' + z.toFixed(3) + '|' + outline + '|' + text;
  let w = words.get(key);
  if (!w) {
    const at = []; let x = 0;
    for (const ch of text) { at.push([ch, x]); x += Math.ceil(advance(f, ch) * px / 1000 - 1e-6); }
    const spec = px * z + 'px "' + f.name + '"', c = pen.canvas;
    pen.font = spec; const m = pen.measureText('x'), asc = m.fontBoundingBoxAscent, desc = m.fontBoundingBoxDescent;
    c.width = Math.ceil(x * z + px * z * .4) + PAD * 2; c.height = Math.ceil(asc + desc) + PAD * 2;
    pen.font = spec; pen.fontKerning = 'none'; pen.fillStyle = pen.strokeStyle = '#fff'; pen.lineJoin = 'round';
    const base = PAD + Math.round(asc);
    if (outline) { pen.lineWidth = outline * 2; for (const [ch, cx] of at) pen.strokeText(ch, PAD + cx * z, base); }
    for (const [ch, cx] of at) pen.fillText(ch, PAD + cx * z, base);
    // Baseline: the client centres the font's own line box on the size it was asked for.
    w = { tex: upload(c), w: c.width, h: c.height, top: PAD + (asc + desc - px * z) / 2 };
    if (words.size > 6000) { for (const v of words.values()) gl.deleteTexture(v.tex); words = new Map(); }
    words.set(key, w);
  }
  return w;
}

const snap = v => Math.round(v);
const X = v => (v - cam.x) * cam.z + canvas.width / 2;     // game px -> device px
const Y = v => (v - cam.y) * cam.z + canvas.height / 2;
const buf = new Float32Array(60);
function quad(t, pts, uv, cols, st, clip) {     // pts/uv/cols in UL, LL, UR, LR order
  const order = [0, 1, 2, 2, 1, 3];
  for (let i = 0; i < 6; i++) {
    const k = order[i], o = i * 10, c = cols[k];
    buf[o] = pts[k][0]; buf[o + 1] = pts[k][1]; buf[o + 2] = uv[k * 2]; buf[o + 3] = uv[k * 2 + 1];
    buf[o + 4] = c[0]; buf[o + 5] = c[1]; buf[o + 6] = c[2]; buf[o + 7] = c[3];
    const mr = st.mr; buf[o + 8] = mr ? (pts[k][0] - mr[0]) / (mr[2] - mr[0]) : 0; buf[o + 9] = mr ? (pts[k][1] - mr[1]) / (mr[3] - mr[1]) : 0;
  }
  if (clip) {
    const l = Math.round(X(clip[0] * GP)), r = Math.round(X(clip[2] * GP)), tp = Math.round(Y((H() - clip[1]) * GP)), b = Math.round(Y((H() - clip[3]) * GP));
    if (r <= l || b <= tp) return;
    gl.enable(gl.SCISSOR_TEST); gl.scissor(l, canvas.height - b, r - l, b - tp);
  } else gl.disable(gl.SCISSOR_TEST);
  if (st.mask) { gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, st.mask.tex); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE); }
  gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, t.tex);
  const w = st.rep ? gl.REPEAT : gl.CLAMP_TO_EDGE;
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, st.rep || st.th ? gl.REPEAT : w); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, st.rep || st.tv ? gl.REPEAT : w);
  gl.uniform1f(U.ds, st.ds || 0); gl.uniform1i(U.hasMask, st.mask ? 1 : 0); gl.uniform1i(U.add, st.add ? 1 : 0);
  gl.bufferData(gl.ARRAY_BUFFER, buf, gl.STREAM_DRAW); gl.drawArrays(gl.TRIANGLES, 0, 6);
}
const box = (l, t, r, b) => [[l, t], [l, b], [r, t], [r, b]];

function drawTexture(e) {
  const t = texture(e.t); if (!t) return;
  let l = snap(e.r[0] * GP), tp = snap((H() - e.r[1]) * GP), r = snap(e.r[2] * GP), b = snap((H() - e.r[3]) * GP);
  if (r <= l) r = l + 1; if (b <= tp) b = tp + 1;       // a hairline never vanishes
  const c = e.c, cols = [c, c, c, c], st = { ds: e.ds, add: e.add, rep: e.rep, th: e.th, tv: e.tv };
  if (e.g) {
    const mul = g => [g[0] * c[0], g[1] * c[1], g[2] * c[2], g[3] * c[3]], a = mul(e.g[1]), z = mul(e.g[2]);
    if (e.g[0].toUpperCase() === 'VERTICAL') { cols[0] = cols[2] = z; cols[1] = cols[3] = a; } else { cols[0] = cols[1] = a; cols[2] = cols[3] = z; }
  }
  if (e.m) { st.mask = texture(e.m); if (!st.mask) return; st.mr = [X(e.mr[0] * GP), Y((H() - e.mr[1]) * GP), X(e.mr[2] * GP), Y((H() - e.mr[3]) * GP)]; }
  let uv = e.uv;
  if (e.th || e.tv) {       // repeats at its own size
    uv = uv.slice();
    if (e.th) { const n = (e.r[2] - e.r[0]) / e.s / (t.uw || t.w); uv[4] = uv[0] + n; uv[6] = uv[2] + n; }
    if (e.tv) { const n = (e.r[1] - e.r[3]) / e.s / (t.uh || t.h); uv[3] = uv[1] + n; uv[7] = uv[5] + n; }
  }
  if (e.slice) {
    const [ml, mt, mr, mb] = e.slice, k = e.s * GP, xs = [l, l + ml * k, r - mr * k, r], ys = [tp, tp + mt * k, b - mb * k, b];
    const us = [0, ml / t.uw, 1 - mr / t.uw, 1], vs = [0, mt / t.uh, 1 - mb / t.uh, 1];
    for (let i = 0; i < 3; i++) for (let j = 0; j < 3; j++)
      quad(t, box(X(xs[i]), Y(ys[j]), X(xs[i + 1]), Y(ys[j + 1])), [us[i], vs[j], us[i], vs[j + 1], us[i + 1], vs[j], us[i + 1], vs[j + 1]], cols, st, e.clip);
    return;
  }
  let pts = box(X(l), Y(tp), X(r), Y(b));
  if (e.rot) {
    const cx = X((l + r) / 2), cy = Y((tp + b) / 2), s = Math.sin(-e.rot), k = Math.cos(e.rot);
    pts = pts.map(([x, y]) => [cx + (x - cx) * k - (y - cy) * s, cy + (x - cx) * s + (y - cy) * k]);
  }
  quad(t, pts, uv, cols, st, e.clip);
}
function drawLine(e) {
  const t = texture(e.t); if (!t) return;
  const [x1, y1, x2, y2] = [X(e.p[0] * GP), Y((H() - e.p[1]) * GP), X(e.p[2] * GP), Y((H() - e.p[3]) * GP)];
  const d = Math.hypot(x2 - x1, y2 - y1) || 1, w = Math.max(1, e.w * GP * cam.z) / 2, nx = -(y2 - y1) / d * w, ny = (x2 - x1) / d * w;
  quad(t, [[x1 - nx, y1 - ny], [x1 + nx, y1 + ny], [x2 - nx, y2 - ny], [x2 + nx, y2 + ny]], [0, 0, 0, 1, 1, 0, 1, 1], [e.c, e.c, e.c, e.c], {}, e.clip);
}
const hex = new Map();
const rgb = h => hex.get(h) || (hex.set(h, [0, 2, 4].map(i => parseInt(h.substr(i, 2), 16) / 255)), hex.get(h));
function drawText(e) {
  const f = font(e.f); if (!f) return;
  const k = e.s * GP, px = Math.max(1, Math.floor(e.z * k + .5)), fl = e.fl.toUpperCase();
  const out = fl.includes('THICK') ? 2 : fl.includes('OUTLINE') ? 1 : 0;
  const x0 = e.x * GP, y0 = (H() - e.y) * GP;
  const put = (w, x, y, c) => { const l = Math.round(x) - PAD, t = Math.round(y - w.top); quad(w, box(l, t, l + w.w, t + w.h), [0, 0, 0, 1, 1, 0, 1, 1], [c, c, c, c], {}, e.clip); };
  const passes = e.sh ? [1, 0] : [0];
  for (const shadow of passes) for (const r of e.runs) {
    const x = X(snap(x0 + r[0] * k)), y = Y(snap(y0 + r[1] * k));
    if (r[2] === null) {
      if (shadow) continue;
      const t = texture(r[6]); if (!t) continue;
      const tint = r[3] ? rgb(r[3]) : [1, 1, 1], c = [tint[0], tint[1], tint[2], e.c[3]], u = r[7];
      quad(t, box(x, y, x + r[4] * k * cam.z, y + r[5] * k * cam.z), u.length === 8 ? u : [u[0], u[2], u[0], u[3], u[1], u[2], u[1], u[3]], [c, c, c, c], {}, e.clip);
      continue;
    }
    if (shadow) { const s = e.sh; put(word(f, px, cam.z, r[2], 0), x + s[1] * k * cam.z, y - s[2] * k * cam.z, [s[0][0], s[0][1], s[0][2], s[0][3] * e.c[3]]); continue; }
    if (out) put(word(f, px, cam.z, r[2], Math.max(1, out * cam.z)), x, y, [0, 0, 0, e.c[3]]);
    const c = r[3] ? rgb(r[3]) : e.c;
    put(word(f, px, cam.z, r[2], 0), x, y, [c[0], c[1], c[2], e.c[3]]);
  }
}
function draw() {
  gl.viewport(0, 0, canvas.width, canvas.height); gl.disable(gl.SCISSOR_TEST);
  gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT); gl.uniform2f(U.size, canvas.width, canvas.height);
  for (const e of scene) e.k === 't' ? drawTexture(e) : e.k === 's' ? drawText(e) : drawLine(e);
  o2.clearRect(0, 0, over.width, over.height);
  o2.strokeStyle = '#ffffff30'; o2.strokeRect(X(0), Y(0), info.physical[0] * cam.z, info.physical[1] * cam.z);
  if (!editing) return;
  o2.lineWidth = devicePixelRatio;
  if (hover && hover.rect && !drag && !(sel && sel.id === hover.id)) outline(hover.rect, '#ffd24a');
  if (!sel || !sel.rect) return;
  if (scopeAll) { o2.setLineDash([3, 3]); sel.others.forEach(r => outline(r, '#4aa3ff99')); o2.setLineDash([]); }
  if (drag && drag.moved) guides();
  outline(sel.rect, sel.locked ? '#8b8f98' : '#4aa3ff');
  if (sel.locked) return;
  o2.fillStyle = '#fff'; o2.strokeStyle = '#4aa3ff'; const k = 3 * devicePixelRatio;
  for (const [x, y] of handles()) { o2.fillRect(x - k, y - k, k * 2, k * 2); o2.strokeRect(x - k, y - k, k * 2, k * 2); }
  if (drag && drag.moved) {
    const s = sel.scale, r = sel.rect, m = drag.moved;
    const text = drag.edges ? Math.round((r[2] - r[0]) / s) + ' x ' + Math.round((r[1] - r[3]) / s) : Math.round(m[0] / s) + ', ' + Math.round(m[1] / s);
    const q = screen(r); o2.font = 12 * devicePixelRatio + 'px Segoe UI'; const w = o2.measureText(text).width + 10 * devicePixelRatio, h = 18 * devicePixelRatio;
    o2.fillStyle = '#4aa3ff'; o2.fillRect((q[0] + q[2] - w) / 2, q[3] + 8 * devicePixelRatio, w, h);
    o2.fillStyle = '#fff'; o2.fillText(text, (q[0] + q[2] - w) / 2 + 5 * devicePixelRatio, q[3] + 21 * devicePixelRatio);
  }
}
const screen = ([l, t, r, b]) => [X(l * GP), Y((H() - t) * GP), X(r * GP), Y((H() - b) * GP)];     // device px: left, top, right, bottom
function outline(rect, col) { const [l, t, r, b] = screen(rect); o2.strokeStyle = col; o2.strokeRect(l, t, r - l, b - t); }
// The eight handles: corners and edge middles. EDGES says which of left, top, right, bottom each one pulls.
const EDGES = [[1, 1, 0, 0], [0, 1, 0, 0], [0, 1, 1, 0], [0, 0, 1, 0], [0, 0, 1, 1], [0, 0, 0, 1], [1, 0, 0, 1], [1, 0, 0, 0]];
const CURSORS = ['nwse-resize', 'ns-resize', 'nesw-resize', 'ew-resize', 'nwse-resize', 'ns-resize', 'nesw-resize', 'ew-resize'];
function handles() {
  const [l, t, r, b] = screen(sel.rect), x = (l + r) / 2, y = (t + b) / 2;
  return [[l, t], [x, t], [r, t], [r, y], [r, b], [x, b], [l, b], [l, y]];
}
function handleAt(e) {
  if (!sel || !sel.rect || sel.locked) return -1;
  const r = canvas.getBoundingClientRect(), d = devicePixelRatio, x = (e.clientX - r.left) * d, y = (e.clientY - r.top) * d;
  const [l, t, rr, b] = screen(sel.rect), small = rr - l < 30 * d || b - t < 24 * d;      // on a small piece only the outer half of a handle counts, so it can still be dragged
  let best = -1, at = 7 * d;
  handles().forEach(([hx, hy], i) => {
    const far = Math.max(Math.abs(x - hx), Math.abs(y - hy));
    if (far < at && !(small && x > l && x < rr && y > t && y < b)) { best = i; at = far; }
  });
  return best;
}
// Lines where the piece's edges and middle meet its neighbours'.
function guides() {
  const [l, t, r, b] = sel.rect, near = .5 / GP, xs = [l, (l + r) / 2, r], ys = [t, (t + b) / 2, b];
  o2.strokeStyle = '#ff5fc4';
  const line = (a, b, c, d) => { o2.beginPath(); o2.moveTo(X(a * GP), Y((H() - b) * GP)); o2.lineTo(X(c * GP), Y((H() - d) * GP)); o2.stroke(); };
  for (const n of sel.near) {
    for (const x of xs) for (const v of [n[0], (n[0] + n[2]) / 2, n[2]]) if (Math.abs(x - v) < near) line(v, Math.max(t, n[1]), v, Math.min(b, n[3]));
    for (const y of ys) for (const v of [n[1], (n[1] + n[3]) / 2, n[3]]) if (Math.abs(y - v) < near) line(Math.min(l, n[0]), v, Math.max(r, n[2]), v);
  }
}

// ---------------------------------------------------------------- view
function resize() {
  const r = view.getBoundingClientRect(), d = devicePixelRatio;
  for (const c of [canvas, over]) { c.width = Math.max(1, Math.round(r.width * d)); c.height = Math.max(1, Math.round(r.height * d)); }
  dirty = true;
}
new ResizeObserver(resize).observe(view);
let main = null;
function bounds() {
  if (main) return main;
  let b = null;
  for (const e of scene) if (e.k === 't') { const r = e.r; b = b ? [Math.min(b[0], r[0]), Math.max(b[1], r[1]), Math.max(b[2], r[2]), Math.min(b[3], r[3])] : r.slice(); }
  return b;
}
function look(z) {
  const b = bounds();
  const [cx, cy, w, h] = b ? [(b[0] + b[2]) / 2 * GP, (H() - (b[1] + b[3]) / 2) * GP, (b[2] - b[0]) * GP, (b[1] - b[3]) * GP] : [info.physical[0] / 2, info.physical[1] / 2, info.physical[0], info.physical[1]];
  cam.z = z || Math.min(4, (canvas.width - 30) / w, (canvas.height - 30) / h); cam.x = Math.round(cx); cam.y = Math.round(cy); dirty = true;
}
$('fit').onclick = () => look(); $('z1').onclick = () => look(1); $('z2').onclick = () => look(2);
$('back').onchange = e => { view.style.background = e.target.value; };
document.querySelectorAll('.split').forEach(s => s.onpointerdown = e => {
  s.setPointerCapture(e.pointerId); const v = s.dataset.v;
  s.onpointermove = m => $('app').style.setProperty('--' + v, Math.max(60, v === 'left' ? m.clientX : v === 'right' ? innerWidth - m.clientX : innerHeight - m.clientY) + 'px');
  s.onpointerup = () => { s.onpointermove = null; };
});

// ---------------------------------------------------------------- input
function game(e) {
  const r = canvas.getBoundingClientRect(), d = devicePixelRatio;
  const x = ((e.clientX - r.left) * d - canvas.width / 2) / cam.z + cam.x, y = ((e.clientY - r.top) * d - canvas.height / 2) / cam.z + cam.y;
  return [x / GP, H() - y / GP];
}
const BTN = { 0: 'LeftButton', 2: 'RightButton', 1: 'MiddleButton' };
let pan = null, picking = false;
const move = e => { const [x, y] = game(e); if (events.length && events[events.length - 1][0] === 'm') events.pop(); events.push(['m', x, y, e.shiftKey, e.ctrlKey, e.altKey]); };
canvas.onpointermove = e => {
  if (pan) { cam.x = pan.cx - (e.clientX - pan.x) * devicePixelRatio / cam.z; cam.y = pan.cy - (e.clientY - pan.y) * devicePixelRatio / cam.z; dirty = true; return; }
  if (!editing) return move(e);
  if (drag) return dragTo(e);
  const h = handleAt(e); canvas.style.cursor = h < 0 ? 'default' : CURSORS[h];
  if (picking) return; picking = true;
  const [x, y] = game(e); post('/pick', { x, y, whole: true }).then(d => { hover = d; picking = false; dirty = true; }, () => { picking = false; });
};
canvas.onpointerdown = async e => {
  canvas.focus(); canvas.setPointerCapture(e.pointerId);
  if (e.button === 1) { pan = { x: e.clientX, y: e.clientY, cx: cam.x, cy: cam.y }; e.preventDefault(); return; }
  if (!editing) { move(e); events.push(['d', BTN[e.button]]); return; }
  if (e.button !== 0) return;
  const h = handleAt(e), [x, y] = game(e), my = drag = { from: [x, y], at: [e.clientX, e.clientY], stroke: ++strokes, edges: h < 0 ? null : EDGES[h] };
  if (h >= 0) return;
  const d = await post('/pick', { x, y, whole: true });
  const inside = sel && sel.rect && x >= sel.rect[0] && x <= sel.rect[2] && y <= sel.rect[1] && y >= sel.rect[3];
  if (pinned && inside && !(d && d.id === sel.id)) my.pick = d;       // picked in the tree or with Esc: drag that, and only a plain click changes it
  else if (!d || !sel || d.id !== sel.id) select(d);
  my.ready = true;
  if (my.last && drag === my) dragTo(my.last); else if (my.up && my.pick) select(my.pick);
};
let drag = null, strokes = Date.now(), pinned = false, scopeAll = false;
function dragTo(e) {
  drag.last = e;
  if (!drag.edges && !drag.ready || !sel || sel.locked) return;
  if (!drag.moved && Math.hypot(e.clientX - drag.at[0], e.clientY - drag.at[1]) < 3) return;
  let [x, y] = game(e); x -= drag.from[0]; y -= drag.from[1];
  if (e.shiftKey && !drag.edges) Math.abs(x) > Math.abs(y) ? y = 0 : x = 0;
  drag.moved = [x, y]; const g = drag.edges || [1, 1, 1, 1];
  edit({ op: 'rect', id: sel.id, all: scopeAll, dl: g[0] * x, dt: g[1] * y, dr: g[2] * x, db: g[3] * y, stroke: drag.stroke });
}
canvas.onpointerup = e => {
  if (e.button === 1) { pan = null; return; }
  if (!editing) { move(e); events.push(['u', BTN[e.button]]); return; }
  if (e.button !== 0 || !drag) return;
  const d = drag; drag = null; d.up = true; dirty = true;
  if (d.moved) edit({ op: 'end' }); else if (d.ready && d.pick) select(d.pick);
};
canvas.onpointercancel = () => { drag = pan = null; };
canvas.ondblclick = async e => { if (editing) { const [x, y] = game(e); select(await post('/pick', { x, y })); } };
canvas.onpointerleave = () => { hover = null; dirty = true; if (!editing) events.push(['m', -1, -1, false, false, false]); };
canvas.oncontextmenu = e => e.preventDefault();
canvas.addEventListener('wheel', e => {
  e.preventDefault();
  if (e.ctrlKey || editing) {
    const r = canvas.getBoundingClientRect(), d = devicePixelRatio, mx = (e.clientX - r.left) * d - canvas.width / 2, my = (e.clientY - r.top) * d - canvas.height / 2;
    const z = Math.min(8, Math.max(.1, cam.z * (e.deltaY < 0 ? 1.15 : 1 / 1.15)));
    cam.x += mx / cam.z - mx / z; cam.y += my / cam.z - my / z; cam.z = z; dirty = true;
  } else { move(e); events.push(['w', e.deltaY < 0 ? 1 : -1]); }
}, { passive: false });
const KEYS = { Escape: 'ESCAPE', Enter: 'ENTER', Tab: 'TAB', Backspace: 'BACKSPACE', Delete: 'DELETE', ArrowLeft: 'LEFT', ArrowRight: 'RIGHT', ArrowUp: 'UP', ArrowDown: 'DOWN', Home: 'HOME', End: 'END' };
canvas.onkeydown = e => {
  if (e.key === 'F2' || e.ctrlKey && /^[zy]$/i.test(e.key)) return;
  if (editing) {
    const n = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, 1], ArrowDown: [0, -1] }[e.key];
    if (n && sel && !sel.locked) nudge(n[0] * (e.shiftKey ? 10 : 1), n[1] * (e.shiftKey ? 10 : 1));
    else if (e.key === 'Escape') { const p = sel && sel.parents[sel.parents.length - 2]; p ? choose(p[0]) : select(null); }
    else return;
    return e.preventDefault();
  }
  if (KEYS[e.key]) { events.push(['k', KEYS[e.key], e.ctrlKey, e.shiftKey]); e.preventDefault(); }
  else if (e.ctrlKey && e.key.toLowerCase() === 'a') { events.push(['k', 'A', true, false]); e.preventDefault(); }
  else if (e.key.length === 1 && !e.ctrlKey && !e.altKey) { events.push(['c', e.key]); e.preventDefault(); }
};
document.addEventListener('paste', e => { if (document.activeElement === canvas) { events.push(['c', e.clipboardData.getData('text')]); e.preventDefault(); } });
document.addEventListener('keydown', e => {
  if (e.ctrlKey && e.key.toLowerCase() === 's') { e.preventDefault(); if (!document.querySelector('dialog[open]')) save(); }
  else if (document.querySelector('dialog[open]')) return;
  else if (e.key === 'F2') { mode(!editing); e.preventDefault(); }
  else if (e.ctrlKey && /^[zy]$/i.test(e.key)) { e.preventDefault(); if (document.activeElement !== canvas) canvas.focus(); edit({ op: e.key.toLowerCase() === 'y' || e.shiftKey ? 'redo' : 'undo' }); }
});
// Going into Edit leaves the mouse where the addon last saw it, so an open tooltip or menu stays open to look at.
function mode(on) { editing = on; hover = drag = null; $('use').classList.toggle('on', !on); $('edit').classList.toggle('on', on); canvas.style.cursor = ''; props(); dirty = true; }
let nudging = null;
function nudge(x, y) {        // presses in quick succession are one step
  const now = performance.now();
  if (!nudging || nudging.id !== sel.id || now - nudging.t > 900) nudging = { id: sel.id, x: 0, y: 0, stroke: ++strokes };
  nudging.t = now; nudging.x += x * sel.scale; nudging.y += y * sel.scale;
  edit({ op: 'rect', id: sel.id, all: scopeAll, dl: nudging.x, dr: nudging.x, dt: nudging.y, db: nudging.y, stroke: nudging.stroke });
}

// ---------------------------------------------------------------- edits
let state = { undo: 0, redo: 0, changes: [], original: false }, queue = [], sending = false;
async function edit(b) {
  if (b.op !== 'end') {      // of one stroke only the newest message matters: it carries the whole distance
    const last = queue[queue.length - 1];
    if (last && b.stroke !== undefined && last.stroke === b.stroke && last.key === b.key) queue.pop();
    queue.push(b);
  }
  if (sending) return; sending = true;
  try {
    while (queue.length) {
      const m = queue.shift(), r = await post('/edit', { ...m, sel: sel && sel.id });
      if (r.error) { addLog('error', r.error); continue; }
      const { sel: d, ...rest } = r; state = rest;
      if (d && sel && d.id === sel.id) sel = d;
      dirty = true; if (!drag) props();
    }
  } finally { sending = false; }
  props(); paintState();
}
function paintState() {
  $('undo').disabled = !state.undo; $('redo').disabled = !state.redo; $('orig').disabled = $('save').disabled = !state.changes.length;
  $('orig').classList.toggle('on', state.original); if (tab === 'changes') paintLogs(); else paintTabs();
}
$('undo').onclick = () => edit({ op: 'undo' }); $('redo').onclick = () => edit({ op: 'redo' }); $('orig').onclick = () => edit({ op: 'original', on: !state.original });
$('use').onclick = () => mode(false); $('edit').onclick = () => mode(true);

// ---------------------------------------------------------------- panels
const el = (t, p, ...k) => { const e = Object.assign(document.createElement(t), p); e.append(...k); return e; };
const shut = new Set();
let treeText = '', nodes = [];
async function tree() {
  const r = await fetch('/tree', { method: 'POST', body: '{}' }), t = await r.text();
  if (t !== treeText) { treeText = t; nodes = JSON.parse(t) || []; paintTree(); }
}
function paintTree() {
  const out = []; let skip = 99;
  nodes.forEach(([id, depth, kind, label, on, mine], i) => {
    if (depth > skip) return; skip = 99;
    const kids = nodes[i + 1] && nodes[i + 1][1] > depth, closed = shut.has(id) !== (depth >= 1 && mine && kids && !shut.has('o' + id));
    if (kids && closed) skip = depth;
    const b = el('b', { textContent: kids ? (closed ? '+' : '-') : '' });
    b.onclick = e => { e.stopPropagation(); const k = depth >= 1 ? 'o' + id : id; shut.has(k) ? shut.delete(k) : shut.add(k); paintTree(); };
    const row = el('div', { className: 'row' + (on ? '' : ' off') + (mine ? '' : ' theirs') + (sel && sel.id === id ? ' sel' : ''), title: [on ? '' : 'Hidden right now', mine ? '' : 'Not part of your addon'].filter(Boolean).join('. ') }, b, label || kind, el('i', { textContent: label ? kind : '' }));
    row.style.paddingLeft = 6 + depth * 12 + 'px'; row.dataset.id = id;
    row.onclick = () => choose(id);
    out.push(row);
  });
  $('tree').replaceChildren(...out);
}
const choose = id => post('/describe', { id }).then(d => select(d, true));
function select(d, pin) {
  if (d && (!sel || sel.id !== d.id)) scopeAll = d.twins > 1 && !d.one;
  sel = d; pinned = !!pin; dirty = true;
  if (d) {       // open the branch it sits in
    let i = nodes.findIndex(n => n[0] === d.id), depth = i < 0 ? 0 : nodes[i][1];
    for (; i >= 0 && depth > 0; i--) if (nodes[i][1] < depth) { depth = nodes[i][1]; if (depth >= 1) shut.add('o' + nodes[i][0]); else shut.delete(nodes[i][0]); }
  }
  paintTree(); props();
  const row = d && document.querySelector('.row[data-id="' + d.id + '"]'); if (row) row.scrollIntoView({ block: 'nearest' });
}
const toHex = c => '#' + c.slice(0, 3).map(v => Math.round(Math.max(0, Math.min(1, v)) * 255).toString(16).padStart(2, '0')).join('');
const fileName = p => p.split(/[\\/]/).pop();
let shape = '', inputs = [];
// The panel is only rebuilt when it shows different fields, so typing never loses its place.
function props() {
  const p = $('props');
  if (!sel) { shape = ''; return p.replaceChildren(el('div', { className: 'hint', textContent: 'Choose Edit, then click a piece of the window. Drag it to move it, or drag a handle to resize it.' })); }
  const now = JSON.stringify([sel.id, sel.twins, sel.locked, sel.parents, sel.fields.map(f => [f.id, f.key, f.sec])]);
  if (now !== shape) { shape = now; build(p); }
  inputs.forEach((set, i) => set(sel.fields[i]));
  const rows = [...sel.rows, ...sel.src.map((s, i) => [i ? '  called from' : 'Made at', s])];
  p.querySelector('tbody').replaceChildren(...rows.map(([k, v]) => el('tr', {}, el('td', { textContent: k }), el('td', { textContent: v }))));
  const c = p.querySelector('#scope'); if (c) c.checked = scopeAll;
}
function build(p) {
  inputs = [];
  const crumbs = el('div', { className: 'crumbs' }, ...sel.parents.map(([id, n], i) => el('button', { textContent: n, className: i === sel.parents.length - 1 ? 'on' : '', onclick: () => choose(id) })));
  const out = [crumbs];
  if (sel.locked) out.push(el('div', { className: 'hint', textContent: sel.locked }));
  if (sel.twins > 1) {
    const c = el('input', { type: 'checkbox', id: 'scope', onchange: e => { scopeAll = e.target.checked; dirty = true; } });
    out.push(el('label', { className: 'scope', title: 'One line of the addon makes all of these, so changing them together is the simple change to its code.' }, c, 'Change all ' + sel.twins + ' of these'));
  }
  let sec = null, group = null;
  for (const f of sel.fields) {
    if (f.sec !== sec) { sec = f.sec; group = el('div', { className: 'group' }); out.push(el('div', { className: 'sec', textContent: sec }), group); }
    group.append(field(f));
  }
  out.push(el('details', { open: !!sel.locked }, el('summary', { textContent: 'Details' }), el('table', {}, el('tbody'))));
  p.replaceChildren(...out);
}
function field(f) {
  const id = f.id, key = f.key; let stroke = null, controls;
  const put = value => edit({ op: 'set', id, all: scopeAll, key, value, stroke: stroke = stroke || ++strokes });
  const done = () => { stroke = null; };
  const number = (o, read) => el('input', { type: 'number', step: 1, 'ariaLabel': f.label, ...o, onfocus: done, onblur: () => { done(); props(); }, oninput: e => { if (e.target.value !== '' && e.target.validity.valid) read(+e.target.value); },
    onkeydown: e => { if (e.key === 'Enter') e.target.blur(); } });
  const pickOne = list => el('select', { ariaLabel: f.label, onchange: e => { put(e.target.value); done(); } }, ...list.map(([v, n]) => el('option', { value: v, textContent: n })));
  let set;
  const free = (c, v) => { if (document.activeElement !== c) c.value = v; };
  if (f.type === 'number') { const c = number(key === 'size' ? { min: 1, step: 'any' } : key === 'w' || key === 'h' ? { min: 1, step: 'any' } : { step: 'any' }, put); controls = [c]; set = g => free(c, +g.value.toFixed(2)); }
  else if (f.type === 'percent') { const c = number({ min: 0, max: 100, step: 5 }, v => put(v / 100)); controls = [c, '%']; set = g => free(c, Math.round(g.value * 100)); }
  else if (f.type === 'text') { const c = el('textarea', { rows: 1, ariaLabel: f.label, onfocus: done, onblur: () => { done(); props(); }, oninput: e => put(e.target.value) }); controls = [c]; set = g => free(c, g.value); }
  else if (f.type === 'check') { const c = el('input', { type: 'checkbox', ariaLabel: f.label, onchange: e => { put(e.target.checked); done(); } }); controls = [c]; set = g => { c.checked = g.value; }; }
  else if (f.type === 'colour') {
    let v = f.value;
    const c = el('input', { type: 'color', ariaLabel: f.label, oninput: e => put(v = [1, 3, 5].map(i => +(parseInt(e.target.value.substr(i, 2), 16) / 255).toFixed(3)).concat(v[3])), onchange: done });
    const a = number({ min: 0, max: 100, step: 5, title: 'Opacity' }, n => put(v = v.slice(0, 3).concat(n / 100)));
    controls = [c, a, '%']; set = g => { v = g.value; c.value = toHex(v); free(a, Math.round(v[3] * 100)); };
  } else {
    const fonts = info.fonts.some(p => p.toUpperCase() === String(f.value).toUpperCase()) || f.type !== 'font' ? info.fonts : [f.value, ...info.fonts];
    const c = pickOne(f.type === 'font' ? fonts.map(p => [p, fileName(p).replace(/\.\w+$/, '')]) : f.type === 'outline' ? [['', 'None'], ['OUTLINE', 'Thin'], ['THICKOUTLINE', 'Thick']] : [['LEFT', 'Left'], ['CENTER', 'Centre'], ['RIGHT', 'Right']]);
    controls = [c];
    set = g => { const o = [...c.options].find(o => o.value.toUpperCase() === g.value.toUpperCase()); if (o) c.value = o.value; else { c.append(el('option', { value: g.value, textContent: g.value })); c.value = g.value; } };
  }
  const undo = el('button', { className: 'reset', textContent: '\u21ba', title: 'Back to what the addon sets', ariaLabel: 'Reset ' + f.label, onclick: () => edit({ op: 'reset', id, key }) });
  const row = el('div', { className: 'field ' + f.type }, el('span', { textContent: f.label }), ...controls, undo);
  inputs.push(g => { if (!g) return; row.classList.toggle('edited', g.edited); row.title = g.src.length ? 'Set at ' + g.src.join(', from ') : ''; set(g); });
  return row;
}
const TABS = [['changes', 'Changes'], ['chat', 'Chat'], ['error', 'Errors'], ['missing', 'Missing'], ['faked', 'Not simulated']];
let logs = {}, tab = 'chat';
const plain = s => s.replace(/\|c[0-9a-fA-F]{8}|\|cn\w+:|\|r|\|H.*?\|h|\|h/g, '').replace(/\|T.*?\|t|\|A.*?\|a/g, '');
function addLog(k, m) { const l = logs[k] = logs[k] || new Map(); l.set(m, (l.get(m) || 0) + 1); }
function paintTabs() {
  $('tabs').replaceChildren(...TABS.map(([k, n]) => { const c = k === 'changes' ? state.changes.length : (logs[k] || new Map()).size, b = el('button', { textContent: n + (c ? ' (' + c + ')' : ''), className: tab === k ? 'on' : '' }); b.onclick = () => { tab = k; paintLogs(); }; return b; }));
}
function paintLogs() {
  paintTabs();
  if (tab === 'changes') return paintChanges();
  $('lines').replaceChildren(...[...(logs[tab] || new Map())].map(([m, n]) => el('div', { className: tab }, plain(m), n > 1 ? el('span', { className: 'n', textContent: '  x' + n }) : '')));
  $('lines').scrollTop = 1e9;
}
const lastSave = () => state.saved ? [el('div', { className: 'acts saved' }, el('span', { textContent: 'Last save: ' + many(state.saved.changes, 'change') + ' to ' + state.saved.files.join(', ') + '. Type /reload in the game to see it.' }),
  el('button', { textContent: 'Undo last save', title: 'Put the files back as they were and the changes back in the preview', onclick: async e => { e.target.disabled = true; const r = await post('/save', { op: 'undo' }); if (r.error) { addLog('error', r.error); tab = 'error'; paintLogs(); } } }))] : [];
const changeText = () => info.addon + ' window changes\n' + state.changes.map(c => '\n' + c.label + (c.all ? ' (all ' + c.n + ')' : c.of > 1 ? ' (only this one of ' + c.of + ')' : '') + (c.made.length ? ', made at ' + c.made.slice(0, 2).join(' from ') : '') + '\n' + c.rows.map(r => '  ' + r.name + ': ' + r.from + ' -> ' + r.to + (r.src.length ? '   set at ' + r.src.slice(0, 2).join(' from ') : '')).join('\n')).join('\n') + '\n';
function paintChanges() {
  if (!state.changes.length) return $('lines').replaceChildren(el('div', { className: 'n', textContent: 'No changes yet. They stay in the preview until you press Save.' }), ...lastSave());
  const copy = el('button', { textContent: 'Copy list', onclick: () => navigator.clipboard.writeText(changeText()).then(() => { copy.textContent = 'Copied'; setTimeout(() => { copy.textContent = 'Copy list'; }, 1500); }) });
  $('lines').replaceChildren(...lastSave(), el('div', { className: 'acts' }, copy, el('button', { textContent: 'Undo all changes', onclick: () => edit({ op: 'clear' }) })), ...state.changes.map(c => {
    const name = el('button', { className: 'link', textContent: c.label, disabled: !c.n, onclick: () => { if (!editing) mode(true); choose(c.id); } });
    const drop = (key, what) => el('button', { className: 'reset', textContent: '\u21ba', title: 'Undo this change', ariaLabel: 'Undo ' + what, onclick: () => edit({ op: 'revert', path: c.path, all: c.all, key }) });
    return el('div', { className: 'change' }, el('div', {}, name, el('span', { className: 'n', textContent: !c.n ? '  not in the window right now' : c.all ? '  all ' + c.n : c.of > 1 ? '  one of ' + c.of : '' }), drop(undefined, c.label)),
      ...c.rows.map(r => el('div', { className: 'sub' }, r.name + ': ' + plain(r.from) + ' \u2192 ' + plain(r.to), el('span', { className: 'n', textContent: r.src.length ? '   set at ' + r.src[0] : '' }), drop(r.key, r.name))));
  }));
}

// ---------------------------------------------------------------- session
let fitted = false, opened = '';
function run(cmd) { opened = cmd; fitted = false; events.push(['slash', cmd]); canvas.focus(); }
function wait(msg) {      // the game's files are being read, or the settings are needed first
  info = null; scene = []; gen = 0;
  if (msg === 'setup') { $('fail').style.display = 'none'; if (!$('settings').open) settings(true); }
  else { $('fail').style.display = 'grid'; $('fail').textContent = msg; }
  setTimeout(() => fetch('/info').then(r => r.json()).then(show, () => wait(msg)), 400);
}
function show(i) {
  if (i.loading) return wait(i.loading);
  if (info && i.gen === gen) return;        // already on it: opening again would toggle the window shut
  info = i; gen = i.gen; GP = i.physical[1] / i.screen[1]; full = true; textures = new Map(); logs = {}; sel = hover = null; treeText = ''; scene = [];
  state = i.edits; shape = '';
  $('fail').style.display = i.error ? 'grid' : 'none'; $('fail').textContent = i.error || '';
  $('version').replaceChildren(...i.versions.map(v => el('option', { value: v.id, textContent: v.label + (v.ready ? '' : ' (not installed)'), disabled: !v.ready, selected: v.id === i.version })));
  $('addon').replaceChildren(...i.addons.map(a => el('option', { value: a, textContent: a, selected: a === i.addon }))); $('look').value = i.look;
  $('cmds').replaceChildren(...i.commands.map(([n, c]) => el('button', { textContent: n, title: c, onclick: () => run(c) })));
  $('slashes').replaceChildren(...i.slashes.map(s => el('option', { value: s })));
  withMenu();
  document.title = i.addon + ' - Addon Preview';
  if (i.opened) return void (paintLogs(), props(), paintState());
  if (opened) events.push(['slash', opened]); else if (i.commands[0]) run(i.commands[0][1]);
  paintLogs(); props(); paintState();
}
const load = b => { if (b.addon || b.with || b.version) { opened = ''; shut.clear(); } $('status').textContent = 'Loading...'; return post('/load', b).then(show); };
$('version').onchange = e => load({ version: e.target.value }); $('addon').onchange = e => load({ addon: e.target.value }); $('look').onchange = e => load({ look: e.target.value }); $('reload').onclick = () => load({});
$('slash').onkeydown = e => { if (e.key === 'Enter' && e.target.value) run(e.target.value.startsWith('/') ? e.target.value : '/' + e.target.value); };
// What the addon is shown with. Changing it loads the addon again.
function withMenu() {
  const w = info.with, has = x => w.chosen.includes(x), menu = $('withmenu'), others = w.chosen.filter(x => x[0] !== '@' && !w.works.includes(x));
  const put = (off, on) => load({ with: w.chosen.filter(x => !off.includes(x)).concat(on) });
  const box = (id, label, note, fixed) => el('label', {}, el('input', { type: 'checkbox', checked: fixed || has(id), disabled: !!fixed, onchange: e => put([id], e.target.checked ? [id] : []) }), label, el('span', { className: 'n', textContent: note || '' }));
  const part = (title, rows) => rows.length ? [el('h2', { textContent: title }), ...rows] : [];
  const group = el('select', { ariaLabel: 'Players around you', onchange: e => put(w.chosen.filter(x => x.startsWith('@group:')), e.target.value ? [e.target.value] : []) },
    ...[['', 'Alone'], ['@group:5', 'Party of 5'], ['@group:20', 'Raid of 20'], ['@group:40', 'Raid of 40']].map(([v, t]) => el('option', { value: v, textContent: t, selected: v ? has(v) : false })));
  const mine = el('select', { ariaLabel: 'Your professions', onchange: e => put(w.chosen.filter(x => x.startsWith('@trade:')), e.target.value ? [e.target.value] : []) },
    ...[['', 'Whatever suits your class'], ...w.professions].map(([v, t]) => el('option', { value: v, textContent: t, selected: v ? has(v) : false })));
  const listed = [info.addon, ...w.needs, ...w.works, ...others];
  const more = el('select', { ariaLabel: 'Another addon', onchange: e => e.target.value && put([], [e.target.value]) }, el('option', { value: '', textContent: 'Another addon...' }),
    ...info.addons.filter(a => !listed.includes(a)).map(a => el('option', { value: a, textContent: a })));
  menu.replaceChildren(...part('Required by ' + info.addon, w.needs.map(a => box(a, a, 'always on', true))), ...part("The game's windows", w.windows.map(x => box(x.id, x.label, x.uses ? 'used by this addon' : ''))),
    ...part('Addons it works with', [...w.works, ...others].map(a => box(a, a))), more, ...part('Your main profession', [mine]), ...part('Players around you', [group]));
  const n = w.needs.length + w.chosen.length;
  $('with').textContent = n ? 'Show with (' + n + ')' : 'Show with'; $('dim').hidden = !n; $('dim').classList.toggle('on', w.dim);
}
function openWith(on) { const b = $('with').getBoundingClientRect(), m = $('withmenu'); m.hidden = !on; $('with').setAttribute('aria-expanded', on); m.style.left = b.left + 'px'; m.style.top = b.bottom + 4 + 'px'; }
$('with').onclick = () => openWith($('withmenu').hidden);
addEventListener('pointerdown', e => { if (!$('withmenu').hidden && !$('withmenu').contains(e.target) && e.target !== $('with')) openWith(false); }, true);
addEventListener('keydown', e => { if (e.key === 'Escape' && !$('withmenu').hidden) { e.stopPropagation(); openWith(false); $('with').focus(); } }, true);
$('dim').onclick = () => { info.with.dim = !info.with.dim; $('dim').classList.toggle('on', info.with.dim); post('/dim', { on: info.with.dim }); };
let busy = false, lastTree = 0;
async function tick() {
  if (busy || !info) return; busy = true;
  try {
    const ev = events; events = [];
    const r = await post('/tick', { gen, events: ev, full }); 
    if (r.loading) return wait(r.loading);
    if (r.gen !== gen) { show(await (await fetch('/info')).json()); return; }
    full = false;
    if (r.scene) { scene = r.scene; main = r.main; dirty = true; if (!fitted && bounds()) { fitted = true; look(); } }
    if (r.logs) { r.logs.forEach(([k, m]) => addLog(k, m)); if (r.logs.some(l => l[0] === 'error')) tab = 'error'; paintLogs(); }
    const now = performance.now();
    if (now - lastTree > 1000) { lastTree = now; await tree(); if (sel && !drag && !sending) { const d = await post('/describe', { id: sel.id }); if (!d) select(null); else if (sel && d.id === sel.id && !drag && !sending && JSON.stringify(d) !== JSON.stringify(sel)) { sel = d; props(); dirty = true; } } }
    $('status').textContent = Math.round(cam.z * 100) + '%';
  } catch (e) { $('status').textContent = 'The preview server is not answering'; console.error(e); } finally { busy = false; }
}
setInterval(tick, 33);
(function paint() { if (dirty && info) { dirty = false; draw(); } requestAnimationFrame(paint); })();
fetch('/info').then(r => r.json()).then(show, () => wait('Starting...'));

// ---------------------------------------------------------------- settings
let found = null;
async function settings(first, game) {
  const f = $('settings').firstElementChild, r = await fetch('/settings' + (game ? '?game=' + encodeURIComponent(game) : '')).then(r => r.json()), n = r.now || {}, p = n.player || {};
  found = r.found; found.game_dir = n.game_dir || found.game_dir;
  const opts = (e, list, v) => { e.replaceChildren(...list.map(([a, b]) => el('option', { value: a, textContent: b }))); if (v !== undefined && [...e.options].some(o => o.value === v)) e.value = v; };
  f.game_dir.value = found.game_dir;
  opts(f.account, found.accounts.map(a => [a.name, a.name]), n.account);
  const chars = () => { const a = found.accounts.find(a => a.name === f.account.value); opts(f.character, (a ? a.characters : []).map(c => [c, c.replace('-', ' ')]), p.name && p.name + '-' + p.realm); };
  opts(f.class, found.classes, p.class);
  const cls = () => { const a = found.accounts.find(a => a.name === f.account.value), c = a && a.classes[f.character.value]; if (c) f.class.value = c; };
  f.account.onchange = () => { chars(); cls(); }; f.character.onchange = cls; chars(); if (!p.class) cls();
  if (!game) { const s = n.screen || found.screen; f.w.value = s[0]; f.h.value = s[1]; f.scale.value = n.ui_scale || found.ui_scale; }
  $('serror').textContent = found.game_dir ? '' : 'World of Warcraft wasn\u2019t found. Paste the folder it\u2019s installed in.';
  $('sversion').textContent = found.version ? 'Account, character and class are for ' + found.version + '.' : '';
  $('scancel').style.display = first ? 'none' : ''; $('settings').dataset.first = first ? '1' : '';
  if (!$('settings').open) $('settings').showModal();
}
$('gear').onclick = () => settings(false);
$('scancel').onclick = () => $('settings').close();
$('settings').oncancel = e => { if ($('settings').dataset.first) e.preventDefault(); };
$('settings').firstElementChild.game_dir.onchange = e => settings(!!$('settings').dataset.first, e.target.value);
$('settings').firstElementChild.onsubmit = async e => {
  e.preventDefault(); const f = e.target;
  const r = await post('/settings', { game_dir: f.game_dir.value, account: f.account.value, character: f.character.value, class: f.class.value, screen: [f.w.value, f.h.value], ui_scale: f.scale.value });
  if (r.error) { $('serror').textContent = r.error; return; }
  $('settings').close(); opened = ''; wait('Starting...');
};

// ---------------------------------------------------------------- saving into the addon
const many = (n, what) => n + ' ' + what + (n === 1 ? '' : 's');
let planning = 0;
async function save() {
  if (!state.changes.length || $('saving').open) return;
  while (sending) await new Promise(r => setTimeout(r, 30));       // let a drag land first
  const me = ++planning, d = $('saving');
  d.querySelector('h1').textContent = 'Save to ' + info.addon; $('slist').replaceChildren(); $('sfail').textContent = ''; $('snote').textContent = 'Finding the lines to change...';
  $('swrite').hidden = true; $('sclose').textContent = 'Cancel'; d.showModal();
  state.original = false; $('orig').classList.remove('on');        // checking shows your changes again
  let r = await post('/save', { op: 'plan' });
  while (me === planning && !r.error && !r.ready) {
    await new Promise(r => setTimeout(r, 200)); r = await fetch('/save').then(r => r.json());
    if (r.total) $('snote').textContent = 'Trying each change on a copy: ' + r.done + ' of ' + r.total;
  }
  if (me !== planning) return;
  if (r.error) { $('snote').textContent = ''; $('sfail').textContent = r.error; $('sclose').textContent = 'Close'; return; }
  const boxes = r.items.map((i, n) => el('input', { type: 'checkbox', checked: i.diff.length > 0 && !i.note, disabled: !i.diff.length, value: n, onchange: count }));
  function count() { const n = boxes.filter(b => b.checked).length; $('swrite').textContent = n ? 'Save ' + many(n, 'change') : 'Save'; $('swrite').disabled = !n; }
  $('slist').replaceChildren(...r.items.map((i, n) => el('label', { className: 'item' + (i.diff.length ? '' : ' no') }, boxes[n], el('div', {},
    el('b', { textContent: i.label }), (i.all ? ' (all ' + i.n + ')' : i.of > 1 ? ' (one of ' + i.of + ')' : '') + '  ' + i.name + ': ' + plain(i.from) + ' \u2192 ' + plain(i.to),
    i.note ? el('div', { className: 'warn', textContent: i.note }) : '', i.why ? el('div', { textContent: 'Can\u2019t be saved. ' + i.why }) : '',
    ...i.diff.map(f => el('div', { className: 'code' }, ...f.hunks.flatMap(([line, a, b]) => [el('div', { className: 'at', textContent: f.file + ':' + line }),
      ...a.map(t => el('div', { className: 'del', textContent: '- ' + t.trimStart() })), ...b.map(t => el('div', { className: 'add', textContent: '+ ' + t.trimStart() }))])))))));
  const can = r.items.some(i => i.diff.length);
  $('snote').textContent = can ? 'Checked in the look and window you have open now. The old files are kept, so you can undo this.' + (r.git ? '' : ' Updating this addon would overwrite these changes.') : 'None of these can be saved for you. Copy list on the Changes tab gives you the values and lines.';
  $('swrite').hidden = !can; $('sclose').textContent = can ? 'Cancel' : 'Close'; count();
  $('swrite').onclick = async () => {
    $('swrite').disabled = true; $('sfail').textContent = '';
    const w = await post('/save', { op: 'write', items: boxes.filter(b => b.checked).map(b => +b.value) });
    if (w.error) { $('sfail').textContent = w.error; count(); return; }
    d.close(); select(null); tab = 'changes'; paintLogs();
  };
}
$('save').onclick = save; $('sclose').onclick = () => $('saving').close();
$('saving').onclose = () => { planning++; post('/save', { op: 'stop' }); };

// Saves the canvas (over the chosen backdrop) into cache/shots.
window.shot = async (name, z = 1, w = 2100, h = 1100) => {
  const old = [canvas.width, canvas.height]; canvas.width = w; canvas.height = h;
  if (z) look(z); dirty = false; draw(); await new Promise(r => setTimeout(r, 600)); draw();
  const c = document.createElement('canvas'); c.width = w; c.height = h; const x = c.getContext('2d');
  x.fillStyle = $('back').value; x.fillRect(0, 0, w, h); x.drawImage(canvas, 0, 0);
  [canvas.width, canvas.height] = old; resize();
  return (await post('/shot', { name, png: c.toDataURL('image/png') })).file;
};

// ---------------------------------------------------------------- the app's window
const app = window.chrome && window.chrome.webview;
window.appUpdate = (text, busy) => { const b = $('update'); b.hidden = !text; b.textContent = text; b.disabled = !!busy; };      // called by the app
$('update').onclick = () => app && app.postMessage('update');

// ---------------------------------------------------------------- the menu bar
// An item is [label, action, shortcut, enabled, ticked]; null is a line. Built each time a menu opens, so it shows the current state.
// The app itself answers what is sent with tell().
const tell = what => () => app && app.postMessage(what), press = id => () => $(id).click();
const MENUS = {
  File: () => [['Save changes...', save, 'Ctrl+S', state.changes.length], ['Reload addon', press('reload'), '', info], null, ['App settings...', press('gear')], null, ['Exit', tell('exit'), 'Alt+F4', app]],
  Edit: () => [['Undo', press('undo'), 'Ctrl+Z', state.undo], ['Redo', press('redo'), 'Ctrl+Y', state.redo], ['Undo all changes', () => edit({ op: 'clear' }), '', state.changes.length], null, ['Edit mode', () => mode(!editing), 'F2', true, editing]],
  View: () => [['Fit', press('fit'), '', info], ['1:1', press('z1'), '', info], ['2x', press('z2'), '', info], null, ['Show with...', press('with'), '', info], ['Dim others', press('dim'), '', !$('dim').hidden, info && info.with.dim],
    ['Without your changes', press('orig'), '', state.changes.length, state.original]],
  Help: () => [['Check for updates...', tell('check'), '', app], ["What's new", tell('releases'), '', app], ['Addon Preview on GitHub', tell('github'), '', app], null, ['About Addon Preview', tell('about'), '', app]],
};
let openMenu = null;
function showMenu(name, focus) {
  const m = $('menu'); openMenu = name; m.hidden = !name;
  for (const b of $('menus').children) b.setAttribute('aria-expanded', b.textContent === name);
  if (!name) return;
  openWith(false);
  m.replaceChildren(...MENUS[name]().map(i => i ? el('button', { role: 'menuitem', disabled: i.length > 3 && !i[3], onclick: () => { showMenu(null); canvas.focus(); i[1](); } },
    el('span', { className: 'tick', textContent: i[4] ? '\u2713' : '' }), el('span', { textContent: i[0] }), el('span', { className: 'key', textContent: i[2] || '' })) : el('hr')));
  const b = [...$('menus').children].find(b => b.textContent === name), r = b.getBoundingClientRect();
  m.style.left = r.left + 'px'; m.style.top = r.bottom + 2 + 'px';
  if (focus) (m.querySelector('button:enabled') || b).focus();
}
$('menus').replaceChildren(...Object.keys(MENUS).map(n => el('button', { role: 'menuitem', textContent: n, ariaHasPopup: 'menu', ariaExpanded: 'false',
  onclick: e => showMenu(openMenu === n ? null : n, !e.detail), onpointerenter: () => { if (openMenu && openMenu !== n) showMenu(n); } })));
addEventListener('pointerdown', e => { if (openMenu && !$('menu').contains(e.target) && !$('menus').contains(e.target)) showMenu(null); }, true);
addEventListener('blur', () => showMenu(null));
addEventListener('keydown', e => {
  if (!openMenu) return;
  const names = Object.keys(MENUS), items = [...$('menu').querySelectorAll('button:enabled')], at = items.indexOf(document.activeElement);
  const step = { ArrowLeft: -1, ArrowRight: 1 }[e.key], move = { ArrowUp: at < 0 ? -1 : at - 1, ArrowDown: at + 1 }[e.key];
  if (step) showMenu(names[(names.indexOf(openMenu) + step + names.length) % names.length], true);
  else if (move !== undefined) { if (items.length) items[(move + items.length) % items.length].focus(); }
  else if (e.key === 'Escape') { const b = [...$('menus').children][names.indexOf(openMenu)]; showMenu(null); b.focus(); }
  else { if (e.key !== 'Enter' && e.key !== ' ') showMenu(null); return; }
  e.preventDefault(); e.stopPropagation();
}, true);
