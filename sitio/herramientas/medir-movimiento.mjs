/**
 * ALMA — Medición del costo del movimiento.
 *
 * Abre el sitio en Chrome/Edge sin interfaz (protocolo DevTools), simula a una
 * persona que entra y recorre la página con la rueda del ratón, y mide:
 *   - cuadros por segundo y percentil 95 del tiempo de cuadro,
 *   - porcentaje de cuadros lentos (> 33,3 ms, es decir, por debajo de 30 FPS),
 *   - tareas largas (> 50 ms) y tiempo total de bloqueo (TBT),
 *   - desplazamiento acumulado del diseño (CLS) y LCP.
 * Repite cada escenario en tres modos —primera visita (con intro), visita
 * recurrente (sin intro) y movimiento reducido— y opcionalmente con la CPU
 * ralentizada (equipo modesto).
 *
 * Uso:  node herramientas/medir-movimiento.mjs [url] [--repeticiones=3] [--cpu=1,4] [--json=salida.json]
 *       (con el sitio servido, p. ej. `npm run serve`). NAVEGADOR=ruta para otro navegador.
 */

import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const args = process.argv.slice(2);
const opcion = (nombre, defecto) => (args.find(a => a.startsWith(`--${nombre}=`)) || '').split('=')[1] || defecto;
const URL_SITIO = args.find(a => !a.startsWith('--')) || 'http://localhost:8000/';
const REPETICIONES = Number(opcion('repeticiones', '3'));
const FACTORES_CPU = opcion('cpu', '1,4').split(',').map(Number);
const SALIDA_JSON = opcion('json', '');
const NAVEGADOR = process.env.NAVEGADOR || [
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
  '/usr/bin/google-chrome',
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
].find(r => fs.existsSync(r));
if (!NAVEGADOR) throw new Error('No encontré Chrome ni Edge; define NAVEGADOR con su ruta.');

const dormir = ms => new Promise(r => setTimeout(r, ms));

// Se inyecta antes de que cargue la página: registra cada cuadro y las entradas de rendimiento.
const SONDA = `
  window.__medicion = { cuadros: [], largas: [], cls: 0, lcp: 0, fase: 'carga' };
  (function cuadro(t) { window.__medicion.cuadros.push([t, window.__medicion.fase]); requestAnimationFrame(cuadro); })(performance.now());
  new PerformanceObserver(l => l.getEntries().forEach(e => window.__medicion.largas.push([e.startTime, e.duration, window.__medicion.fase]))).observe({ type: 'longtask', buffered: true });
  new PerformanceObserver(l => l.getEntries().forEach(e => { if (!e.hadRecentInput) window.__medicion.cls += e.value; })).observe({ type: 'layout-shift', buffered: true });
  new PerformanceObserver(l => { const e = l.getEntries().at(-1); if (e) window.__medicion.lcp = e.startTime; }).observe({ type: 'largest-contentful-paint', buffered: true });
`;

async function abrirNavegador() {
  const puerto = 9400 + Math.floor(Math.random() * 400);
  const perfil = fs.mkdtempSync(path.join(os.tmpdir(), 'alma-medicion-'));
  const proc = spawn(NAVEGADOR, [`--remote-debugging-port=${puerto}`, '--headless=new', `--user-data-dir=${perfil}`,
    '--no-first-run', '--no-default-browser-check', '--window-size=1440,900', 'about:blank'], { stdio: 'ignore' });
  let ws;
  for (let i = 0; i < 60 && !ws; i++) {
    try {
      const pagina = (await (await fetch(`http://127.0.0.1:${puerto}/json/list`)).json()).find(t => t.type === 'page');
      if (pagina) ws = new WebSocket(pagina.webSocketDebuggerUrl);
    } catch (e) { /* todavía arrancando */ }
    if (!ws) await dormir(200);
  }
  await new Promise((ok, mal) => { ws.onopen = ok; ws.onerror = mal; });
  let id = 0;
  const pendientes = new Map();
  ws.onmessage = m => {
    const d = JSON.parse(m.data);
    if (d.id && pendientes.has(d.id)) { pendientes.get(d.id)(d.result || {}); pendientes.delete(d.id); }
  };
  const cdp = (method, params = {}) => new Promise(ok => { const n = ++id; pendientes.set(n, ok); ws.send(JSON.stringify({ id: n, method, params })); });
  const evaluar = async expr => (await cdp('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })).result?.value;
  const cerrar = () => { ws.close(); proc.kill(); try { fs.rmSync(perfil, { recursive: true, force: true }); } catch (e) { /* bloqueado */ } };
  return { cdp, evaluar, cerrar };
}

async function escenario({ reducido, recurrente, cpu }) {
  const { cdp, evaluar, cerrar } = await abrirNavegador();
  try {
    await cdp('Page.enable');
    await cdp('Emulation.setDeviceMetricsOverride', { width: 1440, height: 900, deviceScaleFactor: 1, mobile: false });
    await cdp('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-reduced-motion', value: reducido ? 'reduce' : 'no-preference' }] });
    await cdp('Emulation.setCPUThrottlingRate', { rate: cpu });
    await cdp('Page.addScriptToEvaluateOnNewDocument', { source: SONDA });
    if (recurrente) await cdp('Page.addScriptToEvaluateOnNewDocument', { source: "sessionStorage.setItem('alma-intro', '1')" });
    await cdp('Page.navigate', { url: URL_SITIO });

    const fase = nombre => evaluar(`window.__medicion.fase = ${JSON.stringify(nombre)}`);
    const rueda = (y, delta) => cdp('Input.dispatchMouseEvent', { type: 'mouseWheel', x: 720, y, deltaX: 0, deltaY: delta });
    const mover = (x, y) => cdp('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });

    // 1. Entrada (intro completa en la primera visita).
    await dormir(4500);

    // 2. Hero en reposo con el cursor recorriendo el campo léxico.
    await fase('hero');
    for (let k = 0; k < 60; k++) { await mover(700 + 500 * Math.sin(k / 9), 380 + 200 * Math.cos(k / 7)); await dormir(33); }

    // 3. Recorrido de «Del código a la máquina» con la rueda, como lo haría una persona.
    await fase('cadena');
    const fin = await evaluar(`(() => { const st = window.ScrollTrigger && ScrollTrigger.getAll().find(s => s.pin); return st ? st.end : document.getElementById('cadena').offsetTop + 3000; })()`);
    for (let k = 0; k < 400; k++) {
      await rueda(450, 120);
      await dormir(k % 6 === 5 ? 700 : 45);
      if (await evaluar('scrollY') > fin + 200) break;
    }

    // 4. Diagramas de memoria.
    await fase('memoria');
    await evaluar(`document.querySelector('.comparison-grid').scrollIntoView({ block: 'center' })`);
    await dormir(6000);
    await fase('fin');

    const m = await evaluar(`(() => { const m = window.__medicion; return { cuadros: m.cuadros, largas: m.largas, cls: m.cls, lcp: m.lcp, mov: document.documentElement.classList.contains('mov') }; })()`);
    return m;
  } finally {
    cerrar();
  }
}

function resumir(m, fase) {
  const t = m.cuadros.filter(c => c[1] === fase).map(c => c[0]);
  const dt = t.slice(1).map((v, i) => v - t[i]).filter(d => d > 0 && d < 1000);
  const largas = m.largas.filter(l => l[2] === fase);
  if (!dt.length) return null;
  const orden = [...dt].sort((a, b) => a - b);
  const media = dt.reduce((a, b) => a + b, 0) / dt.length;
  return {
    fps: +(1000 / media).toFixed(1),
    p95ms: +orden[Math.floor(orden.length * 0.95)].toFixed(1),
    lentos: +((dt.filter(d => d > 33.4).length / dt.length) * 100).toFixed(1),
    tareasLargas: largas.length,
    tbt: Math.round(largas.reduce((s, l) => s + Math.max(0, l[1] - 50), 0))
  };
}

const mediana = v => { const o = [...v].sort((a, b) => a - b); return o.length % 2 ? o[(o.length - 1) / 2] : (o[o.length / 2 - 1] + o[o.length / 2]) / 2; };

const resultados = [];
for (const cpu of FACTORES_CPU) {
  for (const modo of ['primera visita', 'recurrente', 'reducido']) {
    const corridas = [];
    for (let r = 0; r < REPETICIONES; r++) {
      process.stdout.write(`CPU x${cpu} · ${modo} · corrida ${r + 1}/${REPETICIONES}        \r`);
      corridas.push(await escenario({ reducido: modo === 'reducido', recurrente: modo === 'recurrente', cpu }));
    }
    for (const fase of ['hero', 'cadena', 'memoria']) {
      const filas = corridas.map(c => resumir(c, fase)).filter(Boolean);
      if (!filas.length) continue;
      const fila = { cpu, modo, fase };
      for (const k of Object.keys(filas[0])) fila[k] = mediana(filas.map(f => f[k]));
      resultados.push(fila);
    }
    resultados.push({ cpu, modo, fase: 'página',
      cls: +mediana(corridas.map(c => c.cls)).toFixed(4), lcpMs: Math.round(mediana(corridas.map(c => c.lcp))),
      movimientoActivo: corridas.every(c => c.mov) });
  }
}

console.log(`\nMedianas de ${REPETICIONES} corridas · ${URL_SITIO} · ${os.cpus()[0].model.trim()} · ${new Date().toISOString().slice(0, 10)}`);
console.table(resultados);
if (SALIDA_JSON) {
  fs.writeFileSync(SALIDA_JSON, JSON.stringify({ fecha: new Date().toISOString(), url: URL_SITIO, cpu: os.cpus()[0].model.trim(),
    nucleos: os.cpus().length, memoriaGB: Math.round(os.totalmem() / 2 ** 30), sistema: `${os.type()} ${os.release()}`,
    navegador: NAVEGADOR, repeticiones: REPETICIONES, resultados }, null, 2));
  console.log(`Guardado en ${SALIDA_JSON}`);
}
process.exit(0);
