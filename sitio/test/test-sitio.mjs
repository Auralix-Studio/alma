/**
 * ALMA — Suite de Pruebas Automatizadas de Integración Continua (CI)
 * Ejecuta validaciones de sintaxis, integridad de enlaces, ausencia de emojis
 * y pruebas unitarias de alta cobertura sobre el intérprete de Alma en JS.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const SITIO_DIR = path.resolve(__dirname, '..');

// -----------------------------------------------------------------------------
// 1. Integridad de Archivos y Assets
// -----------------------------------------------------------------------------
test('CI: Integridad estructural de archivos requeridos', () => {
  const archivosRequeridos = [
    'index.html',
    'css/styles.css',
    'css/movimiento.css',
    'js/interprete-alma.js',
    'js/juegos.js',
    'js/resaltado.js',
    'js/docs.js',
    'js/cadena-datos.js',
    'js/cadena.js',
    'js/movimiento.js',
    'js/app.js',
    'herramientas/generar-cadena.mjs',
    'assets/marca/alma-logo.svg',
    'assets/marca/alma-logo-oscuro.svg',
    'assets/marca/alma-icono-app.svg'
  ];

  for (const rel of archivosRequeridos) {
    const full = path.join(SITIO_DIR, rel);
    assert.ok(fs.existsSync(full), `Falta el archivo esencial: ${rel}`);
  }
});

// -----------------------------------------------------------------------------
// 2. Verificación de Enlaces y Referencias en index.html
// -----------------------------------------------------------------------------
test('CI: Verificación de referencias y enlaces locales en index.html', () => {
  const htmlPath = path.join(SITIO_DIR, 'index.html');
  const html = fs.readFileSync(htmlPath, 'utf8');

  // Verificar scripts src="..."
  const scriptRegex = /<script\s+src="([^"]+)"/g;
  let match;
  while ((match = scriptRegex.exec(html)) !== null) {
    const src = match[1];
    if (!src.startsWith('http')) {
      const full = path.join(SITIO_DIR, src);
      assert.ok(fs.existsSync(full), `Script referenciado no encontrado: ${src}`);
    }
  }

  // Verificar link href="..."
  const linkRegex = /<link[^>]+href="([^"]+)"/g;
  while ((match = linkRegex.exec(html)) !== null) {
    const href = match[1];
    if (!href.startsWith('http')) {
      const full = path.join(SITIO_DIR, href);
      assert.ok(fs.existsSync(full), `Recurso link no encontrado: ${href}`);
    }
  }

  // Verificar img src="..."
  const imgRegex = /<img[^>]+src="([^"]+)"/g;
  while ((match = imgRegex.exec(html)) !== null) {
    const src = match[1];
    if (!src.startsWith('http')) {
      const full = path.join(SITIO_DIR, src);
      assert.ok(fs.existsSync(full), `Imagen referenciada no encontrada: ${src}`);
    }
  }
});

// -----------------------------------------------------------------------------
// 3. Regla Estricta: Cero Emojis en Código Fuente Web
// -----------------------------------------------------------------------------
test('CI: Regla de diseño técnico: ausencia total de emojis', () => {
  const emojiRegex = /[\uD83C-\uDBFF\uDC00-\uDFFF\u2600-\u27BF]/;
  const archivosTexto = [
    'index.html',
    'css/styles.css',
    'css/movimiento.css',
    'js/interprete-alma.js',
    'js/juegos.js',
    'js/resaltado.js',
    'js/docs.js',
    'js/cadena-datos.js',
    'js/cadena.js',
    'js/movimiento.js',
    'js/app.js',
    'herramientas/generar-cadena.mjs'
  ];

  for (const rel of archivosTexto) {
    const full = path.join(SITIO_DIR, rel);
    const contenido = fs.readFileSync(full, 'utf8');
    const match = contenido.match(emojiRegex);
    assert.strictEqual(
      match,
      null,
      `Violación de diseño: Se encontró un emoji en ${rel} (${match?.[0]})`
    );
  }
});

// -----------------------------------------------------------------------------
// 4. Pruebas Funcionales del Motor Intérprete de Alma
// -----------------------------------------------------------------------------
test('CI: Motor de Ejecución de Alma en JS', async (t) => {
  // Cargar InterpreteAlma simulando entorno global
  const jsPath = path.join(SITIO_DIR, 'js', 'interprete-alma.js');
  const jsCode = fs.readFileSync(jsPath, 'utf8');
  
  global.window = {};
  const evalFn = new Function('window', jsCode);
  evalFn(global.window);

  const InterpreteAlma = global.window.InterpreteAlma;
  assert.ok(InterpreteAlma, 'InterpreteAlma debe estar definido en window');

  await t.test('Hola Mundo e impresión', () => {
    const interp = new InterpreteAlma();
    const res = interp.ejecutar('imprimir("Hola Alma")');
    assert.strictEqual(res.exito, true);
    assert.strictEqual(res.salida, 'Hola Alma');
  });

  await t.test('Semántica de memoria: estructura (valor) vs modelo (referencia)', () => {
    const interp = new InterpreteAlma();
    const codigo = `
estructura Vector
    x: entero
fin

modelo Contador
    total: entero
fin

funcion principal()
    v1 = Vector(10)
    v2 = v1
    v2.x = 99
    imprimir(v1.x) // debe ser 10 (copia)

    c1 = Contador(10)
    c2 = c1
    c2.total = 99
    imprimir(c1.total) // debe ser 99 (referencia)
fin
    `;
    const res = interp.ejecutar(codigo);
    assert.strictEqual(res.exito, true);
    assert.strictEqual(res.salida, '10\n99');
  });

  await t.test('Aritmética y operadores lógicos', () => {
    const interp = new InterpreteAlma();
    const codigo = `
funcion principal()
    a = 10 + 5 * 2
    b = 20 - 4
    c = 10 > 5 && 3 < 4
    imprimir(a)
    imprimir(b)
    imprimir(c)
fin
    `;
    const res = interp.ejecutar(codigo);
    assert.strictEqual(res.exito, true);
    assert.strictEqual(res.salida, '20\n16\nverdadero');
  });

  await t.test('Recursión: Factorial', () => {
    const interp = new InterpreteAlma();
    const codigo = `
funcion factorial(n: entero) -> entero
    si n <= 1
        retornar 1
    sino
        retornar n * factorial(n - 1)
    fin
fin

funcion principal()
    imprimir(factorial(5))
fin
    `;
    const res = interp.ejecutar(codigo);
    assert.strictEqual(res.exito, true);
    assert.strictEqual(res.salida, '120');
  });

  await t.test('Colecciones: listas y diccionarios', () => {
    const interp = new InterpreteAlma();
    const codigo = `
funcion principal()
    l = [10, 20]
    agregar(l, 30)
    imprimir(longitud(l))
    imprimir(l[0])

    d = {"modulo": "sistema"}
    imprimir(d["modulo"])
    imprimir(tiene(d, "modulo"))
fin
    `;
    const res = interp.ejecutar(codigo);
    assert.strictEqual(res.exito, true);
    assert.strictEqual(res.salida, '3\n10\nsistema\nverdadero');
  });

  await t.test('Constantes inmutables con "fijo"', () => {
    const interp = new InterpreteAlma();
    const codigo = `
funcion principal()
    fijo MAX = 100
    MAX = 200
fin
    `;
    const res = interp.ejecutar(codigo);
    assert.strictEqual(res.exito, false);
    assert.match(res.error, /No se puede reasignar la constante 'fijo MAX'/);
  });

  await t.test('Manejo de excepciones: intentar / capturar / lanzar', () => {
    const interp = new InterpreteAlma();
    const codigo = `
funcion principal()
    intentar
        lanzar error("Fallo crítico simulado")
    capturar (e)
        imprimir(e.mensaje)
    fin
fin
    `;
    const res = interp.ejecutar(codigo);
    assert.strictEqual(res.exito, true);
    assert.strictEqual(res.salida, 'Fallo crítico simulado');
  });

  await t.test('Un "=" dentro de un texto no convierte la línea en asignación', () => {
    const interp = new InterpreteAlma();
    const res = interp.ejecutar(`
funcion principal()
    i = 3
    imprimir("Factorial de " + texto(i) + " = " + texto(6))
    imprimir("a == b")
    x = "p = q"
    imprimir(x)
fin
    `);
    assert.strictEqual(res.exito, true);
    assert.strictEqual(res.salida, 'Factorial de 3 = 6\na == b\np = q');
  });

  await t.test('Concatenar literales de texto no se confunde con un único literal', () => {
    const interp = new InterpreteAlma();
    const res = interp.ejecutar('imprimir("x" + " = " + "y")');
    assert.strictEqual(res.exito, true);
    assert.strictEqual(res.salida, 'x = y');
  });

  await t.test('Presupuesto de pasos contra bucles infinitos', () => {
    const interp = new InterpreteAlma();
    interp.limitePasos = 500;
    const codigo = `
funcion principal()
    mientras verdadero
    fin
fin
    `;
    const res = interp.ejecutar(codigo);
    assert.strictEqual(res.exito, false);
    assert.match(res.error, /Límite de ejecución excedido/);
  });
});

// -----------------------------------------------------------------------------
// 5. Verificación de Módulos de Laboratorio y Juegos
// -----------------------------------------------------------------------------
test('CI: Validación de Instanciación de Juegos del Laboratorio', () => {
  const juegosPath = path.join(SITIO_DIR, 'js', 'juegos.js');
  const juegosCode = fs.readFileSync(juegosPath, 'utf8');

  global.window = {};
  global.localStorage = {
    getItem: () => null,
    setItem: () => {}
  };

  const evalFn = new Function('window', 'localStorage', juegosCode);
  evalFn(global.window, global.localStorage);

  assert.ok(global.window.juegoMemoria, 'juegoMemoria debe existir');
  assert.ok(global.window.juegoCazaBugs, 'juegoCazaBugs debe existir');
  assert.ok(global.window.juegoLaberinto, 'juegoLaberinto debe existir');
  assert.ok(global.window.juegoTDD, 'juegoTDD debe existir');
  assert.ok(global.window.juegoCPU, 'juegoCPU debe existir');

  assert.strictEqual(global.window.juegoCazaBugs.niveles.length, 5, 'Deben existir 5 casos de depuración');
  assert.strictEqual(global.window.juegoTDD.desafios.length, 3, 'Deben existir 3 retos TDD');
  assert.strictEqual(global.window.juegoCPU.casos.length, 2, 'Deben existir 2 simulaciones x86_64');
});

// -----------------------------------------------------------------------------
// 6. Scripts externos: versión exacta, integridad (SRI) y CORS
// -----------------------------------------------------------------------------
test('CI: Scripts externos fijados por versión y con integridad SRI', () => {
  const html = fs.readFileSync(path.join(SITIO_DIR, 'index.html'), 'utf8');
  const externos = [...html.matchAll(/<script\b[^>]*\bsrc="(https?:[^"]+)"[^>]*>/g)];
  assert.ok(externos.length > 0, 'Se esperaba al menos un script externo (GSAP)');
  for (const [etiqueta, src] of externos) {
    assert.match(src, /@\d+\.\d+\.\d+\//, `Versión no fijada: ${src}`);
    assert.match(etiqueta, /integrity="sha384-[A-Za-z0-9+/=]+"/, `Falta integrity en ${src}`);
    assert.match(etiqueta, /crossorigin="anonymous"/, `Falta crossorigin en ${src}`);
  }
});

// -----------------------------------------------------------------------------
// 7. Resaltado de sintaxis en una sola pasada
// -----------------------------------------------------------------------------
test('CI: Resaltador de Alma no rompe comentarios con comillas ni escapa mal', () => {
  const contexto = {};
  new Function('window', fs.readFileSync(path.join(SITIO_DIR, 'js', 'resaltado.js'), 'utf8'))(contexto);
  const resaltar = contexto.resaltarAlma;

  // Regresión: antes el resaltado de cadenas envolvía el atributo class="comm" ya
  // insertado, y en pantalla aparecía el texto «"comm">».
  const html = resaltar("b = a            // 'estructura' se copia (valor)");
  assert.ok(!html.includes('class=<span'), 'No debe resaltarse marcado ya generado');
  assert.match(html, /<span class="comm">\/\/ 'estructura' se copia \(valor\)<\/span>/);

  assert.match(resaltar('funcion principal()'), /<span class="kw">funcion<\/span> <span class="fn">principal<\/span>\(\)/);
  assert.match(resaltar('x: entero = texto(3)'), /<span class="typ">entero<\/span>.*<span class="fn">texto<\/span>/);
  assert.strictEqual(resaltar('a < b && c > "<i>"'), 'a &lt; b &amp;&amp; c &gt; <span class="str">&quot;&lt;i&gt;&quot;</span>');
});

// -----------------------------------------------------------------------------
// 8. Datos reales de la cadena de compilación
// -----------------------------------------------------------------------------
test('CI: Datos de «Del código a la máquina» coherentes y sin rutas locales', () => {
  const fuente = fs.readFileSync(path.join(SITIO_DIR, 'js', 'cadena-datos.js'), 'utf8');
  assert.doesNotMatch(fuente, /[A-Za-z]:\\|\/home\/|\/Users\/|AppData|\/tmp\//, 'Los datos no deben incluir rutas del equipo que los generó');

  const contexto = {};
  new Function('window', fuente)(contexto);
  const d = contexto.CADENA_ALMA;
  assert.ok(d, 'CADENA_ALMA debe existir');
  assert.match(d.version, /^Alma \d+\.\d+\.\d+$/);

  // Cada token con lexema aparece en el programa en su línea y columna.
  const lineas = d.programa.split('\n');
  for (const t of d.tokens.filter(t => t.lexema)) {
    assert.strictEqual(lineas[t.linea - 1].substr(t.columna - 1, t.lexema.length), t.lexema, `Token fuera de lugar: ${t.tipo} ${t.linea}:${t.columna}`);
  }
  assert.strictEqual(d.tokens.at(-1).tipo, 'fin_de_archivo');
  assert.strictEqual(d.ast.etiqueta, 'programa');
  assert.ok(d.ir.instrucciones.some(i => i.op === 'llamar'), 'La IR debe llamar a imprimir');

  const m = d.maquina;
  assert.strictEqual(m.formato, 'PE32+');
  assert.deepStrictEqual(m.entrada[0].bytes, ['55'], 'El punto de entrada empieza con push rbp');
  assert.strictEqual(m.entrada.at(-1).texto, 'ud2');
  assert.ok(m.entrada.some(i => i.texto === 'call [ExitProcess]'), 'La salida del proceso pasa por ExitProcess');
  assert.ok(m.importaciones.every(i => /kernel32\.dll/i.test(i.dll)), 'Solo importa de kernel32.dll');
  assert.strictEqual(d.salida, 'Hola, Alma');
});

test('CI: Generador de la cadena (léxico, AST, IR y decodificador x86-64)', async () => {
  const gen = await import(pathToFileURL(path.join(SITIO_DIR, 'herramientas', 'generar-cadena.mjs')).href);

  const tokens = gen.parsearTokens('== Tokens (2) ==\n1:1\tkw_funcion\tfuncion\n2:5\tsangria\t\n');
  assert.deepStrictEqual(tokens, [
    { linea: 1, columna: 1, tipo: 'kw_funcion', lexema: 'funcion' },
    { linea: 2, columna: 5, tipo: 'sangria', lexema: '' }
  ]);

  const ast = gen.parsearAST('(programa (funcion principal (params) (bloque (expr (llamar imprimir "Hola, (Alma)")))))');
  assert.strictEqual(ast.hijos[0].etiqueta, 'funcion principal');
  const literal = ast.hijos[0].hijos[1].hijos[0].hijos[0].hijos[0];
  assert.deepStrictEqual(literal, { etiqueta: '"Hola, (Alma)"', hijos: [], literal: true });

  const [f] = gen.instruccionesIR({ funciones: [{ nombre: 'm0.principal', registros: 2, instrucciones: [
    { dato: { literal: { dst: 0, valor: { texto: 'hola' } } } },
    { dato: { llamar: { dst: 1, destino: { imprimir: {} }, args: [0] } } },
    { dato: { liberar: 0 } }
  ] }] });
  assert.deepStrictEqual(f.instrucciones.map(i => i.texto), ['r0 = literal "hola"', 'r1 = llamar imprimir(r0)', 'liberar r0']);

  const iat = new Map([[0x2058, 'ExitProcess']]);
  const bytes = [0x55, 0x48, 0x89, 0xE5, 0x48, 0x81, 0xEC, 0x20, 0, 0, 0, 0x31, 0xC9, 0xFF, 0x15, 0x45, 0x10, 0, 0, 0x0F, 0x0B, 0xCC];
  const asm = gen.decodificarX86(bytes, { base: 0x1000, iat });
  assert.deepStrictEqual(asm.map(i => i.texto), ['push rbp', 'mov rbp, rsp', 'sub rsp, 0x20', 'xor ecx, ecx', 'call [ExitProcess]', 'ud2']);
  assert.strictEqual(asm.length, 6, 'Se detiene ante un código desconocido (0xCC)');
});

// -----------------------------------------------------------------------------
// 9. Movimiento: mejora progresiva y respeto a la preferencia del usuario
// -----------------------------------------------------------------------------
test('CI: El movimiento respeta prefers-reduced-motion y tiene control manual', () => {
  const html = fs.readFileSync(path.join(SITIO_DIR, 'index.html'), 'utf8');
  const motor = fs.readFileSync(path.join(SITIO_DIR, 'js', 'movimiento.js'), 'utf8');
  const css = fs.readFileSync(path.join(SITIO_DIR, 'css', 'movimiento.css'), 'utf8');

  assert.match(html, /prefers-reduced-motion: reduce/, 'El script de la cabecera debe consultar la preferencia del sistema');
  assert.match(html, /if \(!window\.gsap\) raiz\.classList\.remove/, 'Sin GSAP, la página debe volver al modo estático');
  assert.match(html, /id="btnMovimiento"[^>]*aria-pressed=/, 'Debe existir un control accesible para el movimiento');
  assert.match(motor, /prefers-reduced-motion: reduce/);
  assert.match(motor, /gsap\.context/, 'Las animaciones deben poder revertirse');
  // Los estados ocultos iniciales solo aplican con la clase .mov (si no, todo es visible).
  for (const regla of css.matchAll(/([^{}]+)\{[^}]*\bopacity:\s*0;/g)) {
    const selector = regla[1].trim();
    if (/data-entra|data-revelar/.test(selector)) assert.match(selector, /\.mov/, `Estado oculto sin .mov: ${selector}`);
  }
});
