/**
 * ALMA — Generador de datos para la animación «Del código a la máquina».
 *
 * Ejecuta el compilador real sobre un programa de ejemplo y guarda cada etapa
 * (tokens, AST, IR, bytes x86-64 y salida) en js/cadena-datos.js. Así la web
 * nunca muestra datos inventados: si el compilador cambia, se vuelve a generar.
 *
 * Uso:   node herramientas/generar-cadena.mjs [ruta/a/alma]
 * También acepta la variable de entorno ALMA. Sin ruta, busca `alma` en PATH.
 */

import { execFileSync, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

export const PROGRAMA = 'funcion principal()\n    imprimir("Hola, Alma")\nfin\n';

// -----------------------------------------------------------------------------
// Léxico: «línea:columna<TAB>tipo<TAB>lexema»
// -----------------------------------------------------------------------------
export function parsearTokens(salida) {
  return salida
    .split(/\r?\n/)
    .filter(l => /^\d+:\d+\t/.test(l))
    .map(l => {
      const [pos, tipo, ...resto] = l.split('\t');
      const [linea, columna] = pos.split(':').map(Number);
      return { linea, columna, tipo, lexema: resto.join('\t') };
    });
}

// -----------------------------------------------------------------------------
// Sintaxis: s-expresión «(programa (funcion principal (params) ...))»
// -----------------------------------------------------------------------------
function leerSExpr(texto) {
  let i = 0;
  function saltarEspacios() { while (i < texto.length && /\s/.test(texto[i])) i++; }
  function leer() {
    saltarEspacios();
    if (texto[i] === '(') {
      i++;
      const lista = [];
      saltarEspacios();
      while (texto[i] !== ')') {
        if (i >= texto.length) throw new Error('AST incompleto: falta «)»');
        lista.push(leer());
        saltarEspacios();
      }
      i++;
      return lista;
    }
    if (texto[i] === '"') {
      let fin = i + 1;
      while (fin < texto.length && texto[fin] !== '"') fin += texto[fin] === '\\' ? 2 : 1;
      const atomo = { texto: texto.slice(i, fin + 1) };
      i = fin + 1;
      return atomo;
    }
    const ini = i;
    while (i < texto.length && !/[\s()]/.test(texto[i])) i++;
    return texto.slice(ini, i);
  }
  return leer();
}

/** Convierte la s-expresión en nodos { etiqueta, hijos }. Los identificadores que
 *  siguen a la cabeza forman parte de la etiqueta («funcion principal»); los
 *  literales y las sublistas son hijos. */
export function parsearAST(salida) {
  function nodo(x) {
    if (typeof x === 'string') return { etiqueta: x, hijos: [] };
    if (x.texto) return { etiqueta: x.texto, hijos: [], literal: true };
    const [cabeza, ...resto] = x;
    const partes = [cabeza];
    let k = 0;
    while (k < resto.length && typeof resto[k] === 'string') partes.push(resto[k++]);
    return { etiqueta: partes.join(' '), hijos: resto.slice(k).map(nodo) };
  }
  return nodo(leerSExpr(salida.trim()));
}

// -----------------------------------------------------------------------------
// IR: JSON de `alma ir`, reducido a líneas legibles (sin rutas de archivo)
// -----------------------------------------------------------------------------
function valorIR(v) {
  if ('texto' in v) return JSON.stringify(v.texto);
  if ('entero' in v) return String(v.entero);
  if ('decimal' in v) return String(v.decimal);
  if ('logico' in v) return v.logico ? 'verdadero' : 'falso';
  if ('nulo' in v) return 'nulo';
  return JSON.stringify(v);
}

export function instruccionesIR(ir) {
  return ir.funciones.map(f => ({
    nombre: f.nombre,
    registros: f.registros,
    instrucciones: f.instrucciones.map(({ dato }) => {
      const [op, d] = Object.entries(dato)[0];
      switch (op) {
        case 'literal':
          return { op, texto: `r${d.dst} = literal ${valorIR(d.valor)}`, clave: 'texto' in d.valor ? `texto:${d.valor.texto}` : null };
        case 'llamar': {
          const destino = Object.keys(d.destino)[0];
          const nombre = destino === 'funcion' ? `f${d.destino.funcion}` : destino;
          return { op, texto: `r${d.dst} = llamar ${nombre}(${d.args.map(a => 'r' + a).join(', ')})`, clave: `llamar:${nombre}` };
        }
        case 'liberar':
          return { op, texto: `liberar r${d}`, clave: null };
        case 'retornar':
          return { op, texto: `retornar r${d}`, clave: null };
        default:
          return { op, texto: `${op} ${JSON.stringify(d)}`, clave: null };
      }
    })
  }));
}

// -----------------------------------------------------------------------------
// PE/COFF: cabeceras, secciones, importaciones y bytes del punto de entrada
// -----------------------------------------------------------------------------
export function analizarPE(b) {
  if (b.toString('latin1', 0, 2) !== 'MZ') throw new Error('No es un ejecutable MZ');
  const pe = b.readUInt32LE(0x3c);
  if (b.toString('latin1', pe, pe + 4) !== 'PE\0\0') throw new Error('Falta la firma PE');
  const maquina = b.readUInt16LE(pe + 4);
  const nsec = b.readUInt16LE(pe + 6);
  const tamOpc = b.readUInt16LE(pe + 20);
  const opc = pe + 24;
  const formato = { 0x10b: 'PE32', 0x20b: 'PE32+' }[b.readUInt16LE(opc)];
  if (formato !== 'PE32+') throw new Error(`Formato no admitido: ${formato || 'desconocido'}`);
  const entrada = b.readUInt32LE(opc + 16);
  const secciones = [];
  for (let i = 0, off = opc + tamOpc; i < nsec; i++, off += 40) {
    secciones.push({
      nombre: b.toString('latin1', off, off + 8).replace(/\0+$/, ''),
      tamanoVirtual: b.readUInt32LE(off + 8),
      rva: b.readUInt32LE(off + 12),
      tamanoCrudo: b.readUInt32LE(off + 16),
      crudo: b.readUInt32LE(off + 20)
    });
  }
  const aArchivo = rva => {
    const s = secciones.find(s => rva >= s.rva && rva < s.rva + Math.max(s.tamanoVirtual, s.tamanoCrudo));
    if (!s) throw new Error(`RVA fuera de secciones: 0x${rva.toString(16)}`);
    return s.crudo + (rva - s.rva);
  };

  // Directorio de importaciones (PE32+: directorios desde opc + 112; el 1 es importaciones).
  const importaciones = [];
  const iat = new Map();
  const dirImp = b.readUInt32LE(opc + 112 + 8);
  if (dirImp) {
    for (let d = aArchivo(dirImp); b.readUInt32LE(d + 12); d += 20) {
      const dll = b.toString('latin1', aArchivo(b.readUInt32LE(d + 12))).split('\0')[0];
      const primerThunk = b.readUInt32LE(d + 16);
      const original = b.readUInt32LE(d) || primerThunk;
      for (let k = 0; ; k++) {
        const thunk = Number(b.readBigUInt64LE(aArchivo(original + k * 8)));
        if (!thunk) break;
        const nombre = b.toString('latin1', aArchivo(thunk) + 2).split('\0')[0];
        importaciones.push({ dll, nombre });
        iat.set(primerThunk + k * 8, nombre);
      }
    }
  }

  const text = secciones.find(s => s.rva <= entrada && entrada < s.rva + s.tamanoVirtual);
  const codigo = b.subarray(aArchivo(entrada), text.crudo + text.tamanoVirtual);
  return { formato, maquina, entrada, secciones, importaciones, iat, codigo, tamano: b.length };
}

// -----------------------------------------------------------------------------
// Decodificador x86-64 mínimo: solo las instrucciones que emite el punto de
// entrada de codegen_pe.zig. Ante un código desconocido se detiene.
// -----------------------------------------------------------------------------
export function decodificarX86(bytes, { base = 0, iat = new Map(), maximo = 16 } = {}) {
  const u32 = i => (bytes[i] | bytes[i + 1] << 8 | bytes[i + 2] << 16 | bytes[i + 3] << 24) >>> 0;
  const i32 = i => u32(i) | 0;
  const hex = n => '0x' + n.toString(16).toUpperCase();
  const patrones = [
    { m: [0x55], t: () => 'push rbp' },
    { m: [0x5d], t: () => 'pop rbp' },
    { m: [0xc3], t: () => 'ret' },
    { m: [0x48, 0x89, 0xe5], t: () => 'mov rbp, rsp' },
    { m: [0x48, 0x81, 0xec], imm: 4, t: i => `sub rsp, ${hex(u32(i))}` },
    { m: [0x48, 0x81, 0xc4], imm: 4, t: i => `add rsp, ${hex(u32(i))}` },
    { m: [0x31, 0xc0], t: () => 'xor eax, eax' },
    { m: [0x31, 0xc9], t: () => 'xor ecx, ecx' },
    { m: [0xb9], imm: 4, t: i => `mov ecx, ${hex(u32(i))}` },
    { m: [0xba], imm: 4, t: i => `mov edx, ${hex(u32(i))}` },
    { m: [0x0f, 0x0b], t: () => 'ud2' },
    { m: [0xe8], imm: 4, t: (i, fin) => ({ texto: 'call', destino: base + fin + i32(i) }) },
    { m: [0xff, 0x15], imm: 4, t: (i, fin) => {
      const rva = base + fin + i32(i);
      return { texto: `call [${iat.get(rva) || hex(rva)}]`, importacion: iat.get(rva) || null };
    } }
  ];
  const salida = [];
  let pos = 0;
  while (pos < bytes.length && salida.length < maximo) {
    const p = patrones.find(p => p.m.every((x, k) => bytes[pos + k] === x));
    if (!p) break;
    const fin = pos + p.m.length + (p.imm || 0);
    const r = p.t(pos + p.m.length, fin);
    const inst = typeof r === 'string' ? { texto: r } : r;
    salida.push({ desplazamiento: pos, bytes: [...bytes.slice(pos, fin)].map(x => x.toString(16).padStart(2, '0').toUpperCase()), ...inst });
    pos = fin;
  }
  return salida;
}

// -----------------------------------------------------------------------------
// Programa principal
// -----------------------------------------------------------------------------
function generar(alma) {
  // Las herramientas de desarrollo (tokens, ast) escriben en stderr; se leen ambos flujos.
  const ejecutar = (args, opciones = {}) => {
    const r = spawnSync(alma, args, { encoding: 'utf8', ...opciones });
    if (r.error) throw r.error;
    if (r.status !== 0) throw new Error(`alma ${args[0]} falló (${r.status}): ${r.stderr}`);
    return r.stdout || r.stderr;
  };
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'alma-cadena-'));
  try {
    const fuente = path.join(tmp, 'hola.alma');
    fs.writeFileSync(fuente, PROGRAMA);

    const version = ejecutar(['version']).trim();
    const tokens = parsearTokens(ejecutar(['tokens', fuente]));
    const ast = parsearAST(ejecutar(['ast', fuente]));
    const irJson = JSON.parse(ejecutar(['ir', fuente]));
    const ir = instruccionesIR(irJson);

    ejecutar(['compilar', fuente, '--backend=propio'], { cwd: tmp });
    const exe = path.join(tmp, 'hola.exe');
    const pe = analizarPE(fs.readFileSync(exe));

    // Estructura del punto de entrada (codegen_pe.zig, `generar`): prólogo,
    // call a la función de entrada, call a `vaciar` (vuelca el búfer de salida),
    // xor ecx, ecx; call [ExitProcess]; ud2. Luego vienen las funciones del programa.
    const stub = decodificarX86(pe.codigo, { base: pe.entrada, iat: pe.iat });
    const finStub = stub.findIndex(x => x.texto === 'ud2');
    if (finStub < 0) throw new Error('No se reconoció el punto de entrada (falta ud2)');
    const inicioPrincipal = stub[finStub].desplazamiento + 2;
    const llamadas = stub.filter(x => x.texto === 'call');
    llamadas.forEach((x, k) => {
      const nombre = x.destino === pe.entrada + inicioPrincipal ? ir[irJson.entrada].nombre.replace(/^m\d+\./, '') : k === 1 ? 'vaciar' : null;
      x.texto = `call ${nombre || '0x' + x.destino.toString(16).toUpperCase()}`;
      delete x.destino;
    });
    const principal = decodificarX86(pe.codigo.subarray(inicioPrincipal), { maximo: 3 })
      .map(x => ({ ...x, desplazamiento: x.desplazamiento + inicioPrincipal }));

    const salida = process.platform === 'win32'
      ? execFileSync(exe, { encoding: 'utf8' }).trim()
      : ejecutar(['ejecutar', fuente]).trim();

    return {
      version,
      programa: PROGRAMA,
      tokens,
      ast,
      ir: ir[irJson.entrada],
      maquina: {
        formato: pe.formato,
        arquitectura: pe.maquina === 0x8664 ? 'x86-64 (AMD64, 0x8664)' : '0x' + pe.maquina.toString(16),
        tamano: pe.tamano,
        secciones: pe.secciones.map(s => ({ nombre: s.nombre, tamano: s.tamanoVirtual })),
        importaciones: pe.importaciones,
        entrada: stub.slice(0, finStub + 1),
        principal
      },
      salida
    };
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const indicada = process.argv[2] || process.env.ALMA;
  const alma = indicada ? path.resolve(indicada) : 'alma';
  const datos = generar(alma);
  const destino = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'js', 'cadena-datos.js');
  const cuerpo = '/**\n * ALMA — Datos reales de la cadena de compilación.\n' +
    ' * Generado por herramientas/generar-cadena.mjs con ' + datos.version + '. No editar a mano.\n */\n\n' +
    'window.CADENA_ALMA = ' + JSON.stringify(datos, null, 2) + ';\n';
  fs.writeFileSync(destino, cuerpo);
  console.log(`Escrito ${path.relative(process.cwd(), destino)}: ${datos.tokens.length} tokens, ` +
    `${datos.ir.instrucciones.length} instrucciones IR, ejecutable de ${datos.maquina.tamano} bytes.`);
}
