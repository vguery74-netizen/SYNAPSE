// Le cerveau neural : un nuage de neurones et de synapses en WebGL 2.
// Tout le mouvement est calculé par la carte graphique ; ici on ne règle que quelques nombres par image.
import type { LobeId } from "./config";

export const ORDER: LobeId[] = ["code", "design", "knowledge", "comms", "ai"];
type V3 = [number, number, number];
const CENTER: Record<LobeId, V3> = {
  code: [-0.4, 0.3, 0.5], design: [0.4, 0.3, 0.5], knowledge: [-0.46, -0.02, -0.3], ai: [0.46, -0.02, -0.18], comms: [0.06, -0.34, -0.6],
};

function rng(seed: number) {
  return () => { seed = (seed + 0x6d2b79f5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}
/** Plis du cortex : 1 sur une crête, 0 au fond d'un sillon. */
function fold(x: number, y: number, z: number) {
  const a = Math.sin(6.2 * z + 2.6 * Math.sin(3.1 * y + 1.3) + 1.7 * Math.sin(5.3 * Math.abs(x)));
  const b = Math.sin(6.8 * y + 2.4 * Math.sin(3.7 * z) + 2.1 * Math.abs(x));
  return 1 - Math.abs(a * 0.62 + b * 0.38);
}

export interface Net { points: Float32Array; edges: Float32Array; nPoints: number; nEdges: number }
/** Neurones et synapses, toujours les mêmes d'un lancement à l'autre. */
export function buildNet(count = 7200): Net {
  const r = rng(20261227), P: { p: V3; lobe: number; b: number }[] = [];
  const lobeOf = (p: V3) => { let best = 0, d = 1e9; ORDER.forEach((id, i) => { const c = CENTER[id], e = (p[0] - c[0]) ** 2 + (p[1] - c[1]) ** 2 + (p[2] - c[2]) ** 2 + r() * 0.05; if (e < d) { d = e; best = i; } }); return best; };
  const dir = (): V3 => { const u = r() * 2 - 1, a = r() * 6.2832, s = Math.sqrt(1 - u * u); return [s * Math.cos(a), u, s * Math.sin(a)]; };
  let guard = 0;
  while (P.length < count * 0.8 && guard++ < 200000) {
    const [x, y, z] = dir(), f = fold(x, y, z);
    if (r() > 0.1 + f * f) continue;
    const k = 0.9 + 0.1 * f;
    const px = Math.sign(x) * (Math.abs(x) * 0.7 * k + 0.035);
    let py = y * 0.72 * k, pz = z * 0.98 * k;
    if (Math.abs(x) < 0.16 && y > -0.2) py -= 0.09 * (1 - Math.abs(x) / 0.16);
    if (py < -0.2) py = -0.2 + (py + 0.2) * 0.55;
    pz *= 1 - 0.1 * Math.max(0, py);
    const p: V3 = [px, py + 0.1, pz];
    P.push({ p, lobe: lobeOf(p), b: 0.35 + 0.65 * f });
  }
  while (P.length < count * 0.93) { // cervelet, à fines stries
    const [x, y, z] = dir(), s = 0.5 + 0.5 * Math.sin(y * 26);
    if (r() > 0.25 + s) continue;
    const p: V3 = [x * 0.42, y * 0.2 - 0.36, z * 0.27 - 0.62];
    P.push({ p, lobe: ORDER.indexOf("comms"), b: 0.4 + 0.5 * s });
  }
  while (P.length < count) { // tronc cérébral
    const h = r(), a = r() * 6.2832, w = 0.12 - h * 0.045, p: V3 = [Math.cos(a) * w, -0.28 - h * 0.55, Math.sin(a) * w - 0.24 - h * 0.1];
    P.push({ p, lobe: ORDER.indexOf("comms"), b: 0.5 * (1 - h) });
  }
  const pts = new Float32Array(P.length * 6);
  P.forEach((q, i) => pts.set([...q.p, q.lobe, r(), q.b], i * 6));
  // Voisins proches, par cases.
  const S = 0.12, grid = new Map<string, number[]>(), key = (x: number, y: number, z: number) => `${x},${y},${z}`, cell = (p: V3) => p.map((v) => Math.floor(v / S));
  P.forEach((q, i) => { const [a, b, c] = cell(q.p), k = key(a, b, c); const l = grid.get(k); if (l) l.push(i); else grid.set(k, [i]); });
  const E: number[] = [], done = new Set<number>();
  P.forEach((q, i) => {
    const [a, b, c] = cell(q.p), near: [number, number][] = [];
    for (let x = -1; x < 2; x++) for (let y = -1; y < 2; y++) for (let z = -1; z < 2; z++) for (const j of grid.get(key(a + x, b + y, c + z)) ?? []) {
      if (j === i) continue;
      const o = P[j].p, d = (o[0] - q.p[0]) ** 2 + (o[1] - q.p[1]) ** 2 + (o[2] - q.p[2]) ** 2;
      if (d < 0.0115) near.push([d, j]);
    }
    near.sort((m, n) => m[0] - n[0]);
    for (const [, j] of near.slice(0, 3)) {
      const k = Math.min(i, j) * 1e5 + Math.max(i, j);
      if (done.has(k)) continue;
      done.add(k);
      const s = r();
      E.push(...q.p, q.lobe, s, q.b, 0, ...P[j].p, P[j].lobe, s, P[j].b, 1);
    }
  });
  // Longues fibres internes, d'un lobe à l'autre.
  for (let n = 0; n < 420; n++) {
    const i = Math.floor(r() * count * 0.8), j = Math.floor(r() * count * 0.8);
    if (P[i].lobe === P[j].lobe) continue;
    const s = r();
    E.push(...P[i].p, P[i].lobe, s, 0.22, 0, ...P[j].p, P[j].lobe, s, 0.22, 1);
  }
  return { points: pts, edges: new Float32Array(E), nPoints: P.length, nEdges: E.length / 7 };
}

// Chaque couleur sort avec une opacité au moins égale à sa composante la plus forte : sans cela, WebKit (l'app
// Mac) n'affiche rien, alors que Chrome tolère l'écart.
const COMMON = `#version 300 es
precision highp float;
uniform mat3 uRot; uniform vec4 uView; uniform float uAspect, uTime, uDpr; uniform float uAct[5], uPhase[5], uDim[5]; uniform vec3 uCol[5]; uniform vec4 uShock[4];
vec4 place(vec3 p, out float depth){ vec3 q=uRot*p; float s=uView.z/(3.4-q.z); depth=clamp((q.z+1.05)/2.1,0.,1.); return vec4((uView.xy+vec2(q.x*s/uAspect,q.y*s)),0.,1.); }
float shock(vec3 p){ float v=0.; for(int i=0;i<4;i++){ float a=uShock[i].w; if(a>=0.&&a<2.){ float d=distance(p,uShock[i].xyz)-a*1.7; v+=exp(-d*d*70.)*(1.-a*.5);} } return v; }
`;
const POINT_V = COMMON + `
layout(location=0) in vec3 p; layout(location=1) in float lobe; layout(location=2) in float seed; layout(location=3) in float b; out vec4 c;
void main(){ int l=int(lobe+.5); float z; gl_Position=place(p,z); float a=uAct[l], w=shock(p), tw=.72+.28*sin(uTime*(.6+seed)+seed*40.);
 float e=(b*tw*(.2+.8*z*z)*(1.+a*1.5)+w*1.7)*uDim[l]; gl_PointSize=uDpr*(1.3+b*1.5+z*1.3+a*1.1+w*3.2)*(.65+uView.z*.12);
 vec3 k=mix(uCol[l],vec3(1.),min(.75,b*.18+a*.12+w*.6)); c=vec4(k*e*.95,1.); }`;
const POINT_F = `#version 300 es
precision mediump float; in vec4 c; out vec4 o; void main(){ float d=length(gl_PointCoord-.5)*2.; float g=smoothstep(1.,0.,d); vec3 v=c.rgb*g*g; o=vec4(v,max(v.r,max(v.g,v.b))); }`;
const EDGE_V = COMMON + `
layout(location=0) in vec3 p; layout(location=1) in float lobe; layout(location=2) in float seed; layout(location=3) in float b; layout(location=4) in float t; out vec3 k; out vec4 e; out float s;
void main(){ int l=int(lobe+.5); float z; gl_Position=place(p,z); float a=uAct[l]; k=uCol[l]; s=seed; e=vec4(t,b*(.06+.3*z*z)*(1.+a*1.7)*uDim[l],shock(p)*uDim[l],fract(seed*13.)+uPhase[l]*(.5+seed)); e.w=uPhase[l]; }`;
const EDGE_F = `#version 300 es
precision highp float; in vec3 k; in vec4 e; in float s; out vec4 o;
void main(){ float q=fract(e.w*(.5+s)+s*13.)*3.-1.; float d=e.x-q; float pulse=exp(-d*d*90.); vec3 v=k*(e.y+e.z*.8)+mix(k,vec3(1.),.6)*pulse*(e.y*3.2+e.z); o=vec4(v,max(v.r,max(v.g,v.b))); }`;
const GLOW_V = COMMON + `
layout(location=0) in vec3 p; layout(location=1) in float lobe; out vec3 c;
void main(){ int l=int(lobe+.5); float z; gl_Position=place(p,z); gl_PointSize=min(500.,uDpr*uView.z*95.); c=uCol[l]*(.06+.16*uAct[l])*uDim[l]*(.5+.5*z); }`;
const GLOW_F = `#version 300 es
precision mediump float; in vec3 c; out vec4 o; void main(){ float d=length(gl_PointCoord-.5)*2.; float g=max(0.,1.-d); vec3 v=c*g*g; o=vec4(v,max(v.r,max(v.g,v.b))); }`;
const ARC_V = COMMON + `
layout(location=0) in vec3 p; layout(location=1) in float a; layout(location=2) in float lobe; out vec4 c;
void main(){ float z; gl_Position=place(p,z); c=vec4(mix(uCol[int(lobe+.5)],vec3(1.),.45)*a,1.); }`;
const ARC_F = `#version 300 es
precision mediump float; in vec4 c; out vec4 o; void main(){ o=vec4(c.rgb,max(c.r,max(c.g,c.b))); }`;

const hex = (h: string): V3 => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16) / 255) as V3;
export interface Projected { x: number; y: number; depth: number }

export class Brain {
  /** Vrai quand la carte graphique ne permet pas le rendu 3D. */
  unavailable = false;
  onFrame: (() => void) | null = null;
  private gl: WebGL2RenderingContext | null = null;
  private canvas!: HTMLCanvasElement; private revivals = 0;
  private prog: Record<string, { p: WebGLProgram; u: Record<string, WebGLUniformLocation | null> }> = {};
  private vao: Record<string, WebGLVertexArrayObject> = {};
  private arcBuf!: WebGLBuffer;
  private net!: Net;
  private act = new Float32Array(5); private actTo = new Float32Array(5); private kick = new Float32Array(5);
  private phase = new Float32Array(5); private dim = new Float32Array(5).fill(1); private dimTo = new Float32Array(5).fill(1);
  private col = new Float32Array(15); private shocks = new Float32Array(16).fill(-1); private nextShock = 0;
  private arcs: { a: V3; b: V3; from: number; to: number; at: number }[] = [];
  private yaw = 0.62; private pitch = 0.16; private vyaw = 0; private parX = 0; private parY = 0; private parTX = 0; private parTY = 0;
  private zoom = 1; private zoomTo = 1; private offY = 0; private offTo = 0; private scale = 2.3; private scaleTo = 2.3;
  private time = 0; private last = 0; private raf = 0; private free = false;
  private rot = new Float32Array(9); private w = 1; private h = 1;
  private still = matchMedia("(prefers-reduced-motion: reduce)").matches;

  constructor(private host: HTMLElement, colors: Record<LobeId, string>) {
    this.setColors(colors); this.attach(); this.matrix(); this.start();
  }
  /** Pose une toile neuve et prépare le rendu. Une panne de la carte graphique ne doit jamais empêcher le reste de l'écran de s'afficher. */
  private attach() {
    const c = document.createElement("canvas");
    c.style.cssText = "position:absolute;inset:0;width:100%;height:100%;pointer-events:none"; c.setAttribute("aria-hidden", "true");
    this.host.replaceChildren(c); this.canvas = c; this.resize();
    if (Brain.trial === "couche") c.style.transform = "translateZ(0)";
    const fail = () => { this.lost = true; setTimeout(() => { if (this.canvas === c && this.lost) this.revive(); }, 3000); };
    this.lost = false;
    this.gl = c.getContext("webgl2", { alpha: Brain.trial !== "opaque", antialias: true, premultipliedAlpha: true, powerPreference: "low-power", preserveDrawingBuffer: Brain.trial === "garde" });
    this.unavailable = !this.gl;
    if (!this.gl) return;
    c.addEventListener("webglcontextlost", (e) => { e.preventDefault(); fail(); });
    c.addEventListener("webglcontextrestored", () => { try { this.setup(); this.lost = false; } catch { fail(); } });
    try { this.setup(); } catch { fail(); }
  }
  /** Repart d'une toile neuve quand l'ancienne n'est pas revenue. Après cinq essais, le rendu est déclaré indisponible. */
  revive() { if (++this.revivals > 5) { this.unavailable = true; this.host.replaceChildren(); this.onUnavailable?.(); return; } this.attach(); }
  onUnavailable: (() => void) | null = null;
  /** Variante d'affichage, pour les essais automatiques seulement. */
  static trial = "";
  private lost = false;
  private frames = 0; private rescues = 0; private seenAt = performance.now();
  /** WebKit peut oublier de rappeler une page chargée fenêtre masquée : si plus rien n'avance à l'écran, l'animation repart. */
  watch() {
    if (document.hidden || !this.raf || performance.now() - this.seenAt < 1500) return;
    this.rescues++; this.stop(); this.start();
    this.tick(performance.now());
  }
  /** L'état du rendu, pour les essais automatiques : images dessinées, et points éclairés au centre de l'écran. */
  report() {
    const base = { frames: this.frames, rescues: this.rescues, revivals: this.revivals, running: !!this.raf, hidden: document.hidden, lost: this.lost, unavailable: this.unavailable, size: [this.canvas.width, this.canvas.height, this.canvas.clientWidth, this.canvas.clientHeight], scale: +this.viewScale().toFixed(2) };
    if (this.unavailable || this.lost) return { ...base, lit: 0 };
    const gl = this.gl!, n = Math.min(400, this.canvas.width, this.canvas.height), px = new Uint8Array(n * n * 4);
    this.draw(); gl.readPixels((this.canvas.width - n) >> 1, (this.canvas.height - n) >> 1, n, n, gl.RGBA, gl.UNSIGNED_BYTE, px);
    let lit = 0; for (let i = 3; i < px.length; i += 4) if (px[i] > 24) lit++;
    const info = gl.getExtension("WEBGL_debug_renderer_info");
    return { ...base, lit, error: gl.getError(), contextLost: gl.isContextLost(), gpu: String(gl.getParameter(info ? info.UNMASKED_RENDERER_WEBGL : gl.RENDERER)) };
  }
  private setup() {
    const gl = this.gl!;
    const make = (v: string, f: string) => {
      const p = gl.createProgram()!;
      for (const [type, src] of [[gl.VERTEX_SHADER, v], [gl.FRAGMENT_SHADER, f]] as const) {
        const s = gl.createShader(type); if (!s) throw new Error("carte graphique indisponible"); gl.shaderSource(s, src); gl.compileShader(s);
        if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s) ?? "shader");
        gl.attachShader(p, s);
      }
      gl.linkProgram(p);
      const u: Record<string, WebGLUniformLocation | null> = {};
      for (const n of ["uRot", "uView", "uAspect", "uTime", "uDpr", "uAct", "uPhase", "uDim", "uCol", "uShock"]) u[n] = gl.getUniformLocation(p, n);
      return { p, u };
    };
    this.prog = { point: make(POINT_V, POINT_F), edge: make(EDGE_V, EDGE_F), glow: make(GLOW_V, GLOW_F), arc: make(ARC_V, ARC_F) };
    this.net ??= buildNet();
    const vao = (data: Float32Array, sizes: number[], usage: number = gl.STATIC_DRAW) => {
      const v = gl.createVertexArray()!, b = gl.createBuffer()!, stride = sizes.reduce((x, y) => x + y, 0) * 4;
      gl.bindVertexArray(v); gl.bindBuffer(gl.ARRAY_BUFFER, b); gl.bufferData(gl.ARRAY_BUFFER, data, usage);
      let off = 0;
      sizes.forEach((n, i) => { gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, n, gl.FLOAT, false, stride, off); off += n * 4; });
      return [v, b] as const;
    };
    this.vao.point = vao(this.net.points, [3, 1, 1, 1])[0];
    this.vao.edge = vao(this.net.edges, [3, 1, 1, 1, 1])[0];
    this.vao.glow = vao(new Float32Array(ORDER.flatMap((id, i) => [...CENTER[id], i])), [3, 1])[0];
    const [v, b] = vao(new Float32Array(5 * 4000), [3, 1, 1], gl.DYNAMIC_DRAW); this.vao.arc = v; this.arcBuf = b;
    gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE); gl.disable(gl.DEPTH_TEST);
  }

  setColors(c: Record<LobeId, string>) { ORDER.forEach((id, i) => this.col.set(hex(c[id]), i * 3)); }
  /** Lobes allumés. `others` : luminosité des autres. */
  focus(ids: LobeId[], others = 1) {
    ORDER.forEach((id, i) => { const on = ids.includes(id); this.actTo[i] = on ? 1 : 0; this.dimTo[i] = !ids.length || on ? 1 : others; });
  }
  shock(id: LobeId) {
    const i = ORDER.indexOf(id);
    this.shocks.set([...CENTER[id], 0], this.nextShock * 4); this.nextShock = (this.nextShock + 1) % 4; this.kick[i] = 1.6;
  }
  arc(a: LobeId, b: LobeId) { if (a !== b) this.arcs.push({ a: CENTER[a], b: CENTER[b], from: ORDER.indexOf(a), to: ORDER.indexOf(b), at: this.time }); }
  pointer(x: number, y: number) { this.parTX = (x / this.w - 0.5) * 0.2; this.parTY = (y / this.h - 0.5) * 0.14; }
  setFree(on: boolean) { this.free = on; if (!on) this.zoomTo = 1; }
  frame(offsetY: number, scale: number) { this.offTo = offsetY; this.scaleTo = scale; }
  drag(dx: number, dy: number) { this.yaw += dx * 0.006; this.vyaw = dx * 0.006; this.pitch = Math.max(-1.2, Math.min(1.2, this.pitch + dy * 0.006)); }
  zoomBy(delta: number) { this.zoomTo = Math.max(0.55, Math.min(3, this.zoomTo * Math.exp(-delta * 0.0015))); }
  resize() {
    const dpr = Math.min(2, devicePixelRatio || 1); this.w = this.host.clientWidth || innerWidth; this.h = this.host.clientHeight || innerHeight;
    this.canvas.width = Math.round(this.w * dpr); this.canvas.height = Math.round(this.h * dpr);
  }
  /** Position à l'écran du centre d'un lobe, avec la même projection que la carte graphique. */
  project(id: LobeId): Projected {
    const p = CENTER[id], m = this.rot, q = [0, 1, 2].map((r) => m[r] * p[0] + m[r + 3] * p[1] + m[r + 6] * p[2]), s = this.viewScale() / (3.4 - q[2]);
    return { x: (0.5 + (q[0] * s * this.h) / this.w / 2) * this.w, y: (0.5 - (this.offY + q[1] * s) / 2) * this.h, depth: (q[2] + 1) / 2 };
  }
  start() { if (!this.raf) { this.seenAt = performance.now(); this.last = performance.now(); this.raf = requestAnimationFrame(this.tick); } }
  /** Plus aucun calcul tant que la fenêtre est masquée. */
  stop() { cancelAnimationFrame(this.raf); this.raf = 0; }

  private viewScale() { return this.scale * this.zoom * Math.min(1, (this.w / this.h) * 0.95); }
  private matrix() {
    const y = this.yaw + this.parX, x = this.pitch + this.parY + (this.free || this.still ? 0 : Math.sin(this.time * 0.17) * 0.09), cy = Math.cos(y), sy = Math.sin(y), cx = Math.cos(x), sx = Math.sin(x);
    this.rot.set([cy, sx * sy, -cx * sy, 0, cx, sx, sy, -sx * cy, cx * cy]);
  }
  private tick = (now: number) => {
    cancelAnimationFrame(this.raf); this.raf = requestAnimationFrame(this.tick); this.frames++; this.seenAt = performance.now();
    const dt = Math.min(0.05, (now - this.last) / 1000); this.last = now; this.time += dt;
    const ease = (k: number) => 1 - Math.exp(-dt * k);
    this.vyaw *= Math.exp(-dt * 3); this.yaw += this.free ? this.vyaw * dt * 20 : this.still ? 0 : dt * 0.085;
    this.parX += (this.parTX - this.parX) * ease(3); this.parY += (this.parTY - this.parY) * ease(3);
    this.zoom += (this.zoomTo - this.zoom) * ease(7); this.offY += (this.offTo - this.offY) * ease(4); this.scale += (this.scaleTo - this.scale) * ease(4);
    for (let i = 0; i < 5; i++) {
      this.kick[i] *= Math.exp(-dt * 2.2);
      this.act[i] += (this.actTo[i] + this.kick[i] - this.act[i]) * ease(9); this.dim[i] += (this.dimTo[i] - this.dim[i]) * ease(7);
      this.phase[i] += dt * (this.still ? 0.04 : 0.16 + this.act[i] * 0.85);
    }
    for (let i = 0; i < 4; i++) { const k = i * 4 + 3; if (this.shocks[k] >= 0) { this.shocks[k] += dt; if (this.shocks[k] > 2) this.shocks[k] = -1; } }
    this.matrix();
    if (!this.unavailable && !this.lost) this.draw();
    this.onFrame?.();
  };
  private draw() {
    const gl = this.gl!, dpr = this.canvas.width / this.w;
    gl.viewport(0, 0, this.canvas.width, this.canvas.height); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT);
    const use = (n: string) => {
      const { p, u } = this.prog[n]; gl.useProgram(p); gl.bindVertexArray(this.vao[n]);
      gl.uniformMatrix3fv(u.uRot, false, this.rot); gl.uniform4f(u.uView, 0, this.offY, this.viewScale(), 0); gl.uniform1f(u.uAspect, this.w / this.h);
      gl.uniform1f(u.uTime, this.time); gl.uniform1f(u.uDpr, dpr); gl.uniform1fv(u.uAct, this.act); gl.uniform1fv(u.uPhase, this.phase); gl.uniform1fv(u.uDim, this.dim);
      gl.uniform3fv(u.uCol, this.col); gl.uniform4fv(u.uShock, this.shocks);
    };
    use("glow"); gl.drawArrays(gl.POINTS, 0, 5);
    use("edge"); gl.drawArrays(gl.LINES, 0, this.net.nEdges);
    use("point"); gl.drawArrays(gl.POINTS, 0, this.net.nPoints);
    this.arcs = this.arcs.filter((a) => this.time - a.at < 0.95);
    if (this.arcs.length) {
      const d: number[] = [];
      for (const a of this.arcs) {
        const age = this.time - a.at, head = Math.min(1, age / 0.32), fade = Math.max(0, 1 - Math.max(0, age - 0.32) / 0.6);
        for (let k = 0; k < 5; k++) {
          const at = (s: number): V3 => { const j = (k ? 0.05 : 0.018) * Math.sin(s * Math.PI); return [0, 1, 2].map((i) => a.a[i] + (a.b[i] - a.a[i]) * s + (i === 1 ? 0.3 * Math.sin(s * Math.PI) : 0) + (Math.random() - 0.5) * 2 * j) as V3; };
          let prev = at(0);
          for (let s = 1; s <= 36 && s / 36 <= head; s++) { const n = at(s / 36), l = s < 18 ? a.from : a.to, v = fade * (k ? 0.35 : 1); d.push(...prev, v, l, ...n, v, l); prev = n; }
        }
      }
      if (d.length) { use("arc"); gl.bindBuffer(gl.ARRAY_BUFFER, this.arcBuf); gl.bufferSubData(gl.ARRAY_BUFFER, 0, new Float32Array(d.slice(0, 20000))); gl.drawArrays(gl.LINES, 0, Math.min(d.length, 20000) / 5); }
    }
  }
}
