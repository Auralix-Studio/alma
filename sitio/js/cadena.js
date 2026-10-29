/**
 * ALMA — Render de «Del código a la máquina».
 *
 * Construye las seis etapas (fuente, léxico, sintaxis, IR, x86-64, ejecución)
 * a partir de window.CADENA_ALMA, que es salida real del compilador. Sin
 * animación, las etapas quedan apiladas y se leen como un artículo;
 * movimiento.js las convierte en una secuencia guiada por el scroll.
 */

(function () {
  const datos = window.CADENA_ALMA;
  const riel = document.getElementById('cadenaRiel');
  const lienzo = document.getElementById('cadenaLienzo');
  if (!datos || !riel || !lienzo) return;

  const esc = s => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  const hex2 = n => n.toString(16).toUpperCase().padStart(2, '0');

  // Tokens sin texto propio: se dibujan con un glifo para hacerlos visibles.
  const GLIFOS = { nueva_linea: '↵', sangria: '⇥', desangria: '⇤', fin_de_archivo: '∎' };

  function categoria(tipo) {
    if (GLIFOS[tipo]) return 'inv';
    if (tipo.startsWith('kw_')) return 'kw';
    if (tipo.startsWith('lit_')) return 'lit';
    if (tipo === 'identificador') return 'id';
    return 'pun';
  }

  const sinComillas = s => s.replace(/^"|"$/g, '');

  function claveNodo(etiqueta, literal) {
    if (literal) return 'texto:' + sinComillas(etiqueta);
    const m = etiqueta.match(/^(funcion|llamar) (\S+)/);
    return m ? `${m[1]}:${m[2]}` : null;
  }

  // ---------------------------------------------------------------------------
  // Datos derivados
  // ---------------------------------------------------------------------------
  const nodos = [];
  (function recorrer(n) { nodos.push(n); n.hijos.forEach(recorrer); })(datos.ast);

  /** Nodo del AST al que «viaja» cada token, o null si el parser lo descarta. */
  function destinoToken(t) {
    if (t.tipo.startsWith('lit_')) return 'texto:' + sinComillas(t.lexema);
    if (!t.lexema || categoria(t.tipo) === 'pun') return null;
    const n = nodos.find(n => !n.literal && n.etiqueta.split(' ').includes(t.lexema));
    return n ? claveNodo(n.etiqueta, false) : null;
  }

  const nombreFuncion = datos.ir.nombre.replace(/^m\d+\./, '');
  const m = datos.maquina;
  const formatoNumero = n => n.toLocaleString('es-ES');
  const dll = m.importaciones.length ? m.importaciones[0].dll : '';

  const ETAPAS = [
    {
      nombre: 'Fuente', titulo: 'Código fuente', cmd: 'hola.alma',
      texto: 'Tres líneas de Alma. El bloque empieza con sangría y se cierra con <code>fin</code>: no hay llaves ni punto y coma.'
    },
    {
      nombre: 'Léxico', titulo: 'Análisis léxico', cmd: 'alma tokens hola.alma',
      texto: `El analizador léxico convierte el texto en ${datos.tokens.length} tokens. La sangría también es un token: <code>sangria</code> y <code>desangria</code> marcan dónde empieza y dónde termina el bloque.`
    },
    {
      nombre: 'Sintaxis', titulo: 'Árbol de sintaxis (AST)', cmd: 'alma ast hola.alma',
      texto: 'El parser arma el árbol de sintaxis abstracta. Paréntesis, saltos de línea y sangrías desaparecen: lo que significaban ya está en la forma del árbol.'
    },
    {
      nombre: 'IR', titulo: 'Representación intermedia', cmd: 'alma ir hola.alma',
      texto: `El árbol se aplana en ${datos.ir.instrucciones.length} instrucciones sobre ${datos.ir.registros} registros virtuales. La IR dice lo que el código calla: cuándo se libera cada valor.`
    },
    {
      nombre: 'x86-64', titulo: 'Código máquina', cmd: 'alma compilar hola.alma --backend=propio',
      texto: 'El backend propio emite bytes x86-64 sin ensamblador ni enlazador externos. Estos son los primeros bytes del punto de entrada y de <code>principal</code>.'
    },
    {
      nombre: 'Ejecución', titulo: 'Ejecutable nativo', cmd: '.\\hola.exe',
      texto: `Un ejecutable ${esc(m.formato)} de ${formatoNumero(m.tamano)} bytes que solo importa ${m.importaciones.length} funciones de ${esc(dll)}. Generado con ${esc(datos.version)}.`
    }
  ];

  // ---------------------------------------------------------------------------
  // Etapa 0: fuente, con cada token envuelto en su posición real (línea:columna)
  // ---------------------------------------------------------------------------
  function htmlFuente() {
    const lineas = datos.programa.split('\n');
    const marcas = lineas.map(() => []);
    datos.tokens.forEach((t, i) => {
      const fila = t.linea - 1;
      if (t.tipo === 'nueva_linea') {
        // El lexer informa el salto al inicio de la línea siguiente; se dibuja al final de la anterior.
        if (fila > 0) marcas[fila - 1].push({ col: Infinity, largo: 0, i, t });
      } else if (t.tipo === 'sangria') {
        marcas[fila].push({ col: 0, largo: t.columna - 1, i, t });
      } else {
        marcas[fila].push({ col: t.columna - 1, largo: t.lexema.length, i, t });
      }
    });
    return lineas.map((linea, fila) => {
      let html = '';
      let cursor = 0;
      marcas[fila].sort((a, b) => a.col - b.col || a.largo - b.largo).forEach(mk => {
        const col = Math.min(mk.col, linea.length);
        html += esc(linea.slice(cursor, col));
        const glifo = GLIFOS[mk.t.tipo] ? ` data-glifo="${GLIFOS[mk.t.tipo]}"` : '';
        html += `<span class="tok-src tok-${categoria(mk.t.tipo)}" data-i="${mk.i}"${glifo}>${esc(linea.substr(col, mk.largo))}</span>`;
        cursor = col + mk.largo;
      });
      return html + esc(linea.slice(cursor));
    }).join('\n');
  }

  // ---------------------------------------------------------------------------
  // Etapa 1: tokens
  // ---------------------------------------------------------------------------
  function htmlTokens() {
    return '<ol class="cad-tokens">' + datos.tokens.map((t, i) => {
      const cat = categoria(t.tipo);
      const lex = GLIFOS[t.tipo] || t.lexema;
      const destino = destinoToken(t);
      return `<li class="chip chip-${cat}" data-i="${i}"${destino ? ` data-destino="${esc(destino)}"` : ''}>` +
        `<span class="chip-lex">${esc(lex)}</span>` +
        `<span class="chip-tipo">${esc(t.tipo)}</span>` +
        `<span class="chip-pos">${t.linea}:${t.columna}</span></li>`;
    }).join('') + '</ol>';
  }

  // ---------------------------------------------------------------------------
  // Etapa 2: AST como árbol anidado
  // ---------------------------------------------------------------------------
  function htmlNodo(n) {
    const clave = claveNodo(n.etiqueta, n.literal);
    const hijos = n.hijos.length ? `<ul>${n.hijos.map(htmlNodo).join('')}</ul>` : '';
    return `<li><span class="nodo${n.literal ? ' nodo-lit' : ''}"${clave ? ` data-clave="${esc(clave)}"` : ''}>${esc(n.etiqueta)}</span>${hijos}</li>`;
  }

  // ---------------------------------------------------------------------------
  // Etapa 3: IR
  // ---------------------------------------------------------------------------
  function htmlIR() {
    const filas = datos.ir.instrucciones.map((ins, k) =>
      `<li class="ir-linea ir-${esc(ins.op)}"${ins.clave ? ` data-clave="${esc(ins.clave)}"` : ''}>` +
      `<span class="ir-num">${k}</span><code>${esc(ins.texto)}</code></li>`).join('');
    return `<div class="cad-ir"><div class="ir-cab" data-clave="funcion:${esc(nombreFuncion)}">` +
      `<span class="kw">funcion</span> ${esc(datos.ir.nombre)} <span class="ir-meta">&middot; ${datos.ir.registros} registros</span></div>` +
      `<ol class="ir-lista">${filas}</ol></div>`;
  }

  // ---------------------------------------------------------------------------
  // Etapa 4: x86-64 (bytes reales y su lectura)
  // ---------------------------------------------------------------------------
  function notaX86(texto) {
    const reglas = [
      [/^push rbp$/, 'guarda el marco del llamador'],
      [/^mov rbp, rsp$/, 'abre un marco de pila nuevo'],
      [/^sub rsp, 0x20$/, 'reserva 32 bytes: espacio de sombra de Windows x64'],
      [/^sub rsp, (0x[0-9A-F]+)$/, (_, n) => `reserva ${parseInt(n, 16)} bytes para el marco`],
      [new RegExp(`^call ${nombreFuncion}$`), `llama a tu ${nombreFuncion}()`],
      [/^call vaciar$/, 'vuelca el búfer de salida'],
      [/^xor ecx, ecx$/, 'código de salida 0'],
      [/^call \[ExitProcess\]$/, 'termina el proceso (kernel32.dll)'],
      [/^ud2$/, 'trampa: nunca debería ejecutarse']
    ];
    for (const [re, nota] of reglas) {
      const r = texto.match(re);
      if (r) return typeof nota === 'function' ? nota(...r) : nota;
    }
    return '';
  }

  function htmlGrupoX86(titulo, instrucciones) {
    return `<div class="x86-grupo"><div class="x86-titulo">${titulo}</div>` + instrucciones.map(ins =>
      `<div class="x86-fila"><span class="x86-dir">+${hex2(ins.desplazamiento)}</span>` +
      `<span class="x86-bytes">${ins.bytes.map(b => `<span class="byte" data-real="${b}">${b}</span>`).join('')}</span>` +
      `<code class="x86-asm">${esc(ins.texto)}</code><span class="x86-nota">${esc(notaX86(ins.texto))}</span></div>`).join('') + '</div>';
  }

  // ---------------------------------------------------------------------------
  // Etapa 5: ejecutable y su salida
  // ---------------------------------------------------------------------------
  function htmlEjecutable() {
    const secciones = m.secciones.map(s => `${esc(s.nombre)} ${formatoNumero(s.tamano)} B`).join(' &middot; ');
    const imps = m.importaciones.map(i => esc(i.nombre)).join(', ');
    return `<div class="cad-exe"><div class="exe-archivo">` +
      `<div class="exe-cab"><svg class="icon" viewBox="0 0 24 24"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"></path><polyline points="14 2 14 8 20 8"></polyline></svg>` +
      `<strong>hola.exe</strong><span class="exe-tam" data-numero="${m.tamano}">${formatoNumero(m.tamano)} bytes</span></div>` +
      `<dl class="exe-datos">` +
      `<div><dt>Formato</dt><dd>${esc(m.formato)} (cabeceras MZ + PE)</dd></div>` +
      `<div><dt>Arquitectura</dt><dd>${esc(m.arquitectura)}</dd></div>` +
      `<div><dt>Secciones</dt><dd>${secciones}</dd></div>` +
      `<div><dt>Importa</dt><dd>${esc(dll)}: ${imps}</dd></div>` +
      `</dl></div>` +
      `<div class="exe-terminal"><div class="exe-orden"><span class="exe-prompt">&gt;</span> <span class="exe-cmd">.\\hola.exe</span></div>` +
      `<div class="exe-salida">${esc(datos.salida)}</div></div></div>`;
  }

  const cuerpos = [
    `<pre class="cad-codigo"><code>${htmlFuente()}</code></pre>`,
    htmlTokens(),
    `<div class="cad-arbol"><ul>${htmlNodo(datos.ast)}</ul></div>`,
    htmlIR(),
    `<div class="cad-x86">${htmlGrupoX86('punto de entrada', m.entrada)}${htmlGrupoX86(nombreFuncion + ' (inicio)', m.principal)}</div>`,
    htmlEjecutable()
  ];

  riel.innerHTML = '<li class="riel-relleno" aria-hidden="true"><span></span></li>' + ETAPAS.map((e, i) =>
    `<li><button type="button" class="riel-btn${i === 0 ? ' activa' : ''}" data-etapa="${i}">` +
    `<span class="riel-num">0${i}</span><span class="riel-nombre">${e.nombre}</span></button></li>`).join('');

  lienzo.innerHTML = ETAPAS.map((e, i) =>
    `<article class="etapa etapa-${i}" data-etapa="${i}" aria-label="Etapa ${i}: ${esc(e.titulo)}">` +
    `<header class="etapa-cab"><span class="etapa-num">0${i}</span><h3>${e.titulo}</h3><code class="etapa-cmd">${esc(e.cmd)}</code></header>` +
    `<div class="etapa-cuerpo">${cuerpos[i]}</div>` +
    `<p class="etapa-texto">${e.texto}</p></article>`).join('');
})();
