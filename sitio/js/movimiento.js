/**
 * ALMA — Motor de movimiento (GSAP 3 + ScrollTrigger).
 *
 * Principios:
 *  1. Cada animación explica algo real del lenguaje; ninguna es decorado gratuito.
 *  2. Mejora progresiva: sin GSAP, con movimiento reducido o por elección del
 *     usuario, la página queda completa y en su estado final.
 *  3. Solo se animan transform, opacity, clip-path y variables CSS (sin reflujo).
 *  4. Todo vive en un gsap.context: se puede desmontar y reconstruir en vivo.
 */

(function () {
  'use strict';

  const raiz = document.documentElement;
  const consultaReducida = window.matchMedia('(prefers-reduced-motion: reduce)');
  const punteroFino = window.matchMedia('(hover: hover) and (pointer: fine)');
  const consultaMovil = window.matchMedia('(max-width: 860px)');

  // Tokens de movimiento (espejo de css/movimiento.css)
  const DUR = { micro: 0.16, corta: 0.32, media: 0.6, larga: 1.2 };
  // Tiempo desde la navegación a partir del cual ya no se muestra la intro.
  const LIMITE_INTRO_MS = 1500;
  const CURVA = { salida: 'expo.out', cruce: 'expo.inOut', suave: 'power2.inOut', rebote: 'back.out(1.7)' };

  let ctx = null;
  let activo = false;
  let limpiezas = [];
  let disparadoresInicio = [];
  let tlCadena = null;
  let vistaActual = 'inicio';
  let campo = null;
  let generaciones = 0;

  const $ = (sel, base = document) => base.querySelector(sel);
  const $$ = (sel, base = document) => Array.from(base.querySelectorAll(sel));

  function leerPreferencia() {
    try { return localStorage.getItem('alma-movimiento'); } catch (e) { return null; }
  }

  function guardarPreferencia(valor) {
    try { localStorage.setItem('alma-movimiento', valor); } catch (e) { /* almacenamiento bloqueado */ }
  }

  function debeAnimar() {
    if (!window.gsap || !window.ScrollTrigger) return false;
    const pref = leerPreferencia();
    if (pref === 'reducido') return false;
    if (pref === 'completo') return true;
    return !consultaReducida.matches;
  }

  /** Posición de un elemento respecto de un ancestro posicionado. Usa offsets
   *  de maquetación, así que las transformaciones en curso no la alteran. */
  function posRel(el, ancestro) {
    let x = 0;
    let y = 0;
    for (let n = el; n && n !== ancestro; n = n.offsetParent) {
      x += n.offsetLeft;
      y += n.offsetTop;
    }
    return { x, y, w: el.offsetWidth, h: el.offsetHeight };
  }

  /** Desplazamiento que lleva el centro de `b` al centro de `a`. */
  function deltaCentros(a, b, ancestro) {
    const pa = posRel(a, ancestro);
    const pb = posRel(b, ancestro);
    return { x: pa.x + pa.w / 2 - (pb.x + pb.w / 2), y: pa.y + pa.h / 2 - (pb.y + pb.h / 2) };
  }

  function altoCabecera() {
    const cab = $('.header-nav');
    const alto = cab ? cab.offsetHeight : 0;
    raiz.style.setProperty('--alto-cabecera', alto + 'px');
    return alto;
  }

  /** Envuelve cada letra en un span (agrupadas por palabra para no romper el
   *  ajuste de línea). El texto original queda disponible para lectores de pantalla. */
  function dividirLetras(el) {
    const original = el.innerHTML;
    const texto = el.textContent.trim();
    const palabras = texto.split(/\s+/).map(p =>
      '<span style="display:inline-block;white-space:nowrap">' +
      Array.from(p).map(c => `<span class="letra">${c}</span>`).join('') + '</span>');
    el.innerHTML = `<span class="sr-only">${texto}</span><span aria-hidden="true">${palabras.join(' ')}</span>`;
    limpiezas.push(() => { el.innerHTML = original; });
    return $$('.letra', el);
  }

  // ===========================================================================
  // Campo léxico del hero (Canvas 2D): el vocabulario de Alma como textura que
  // se enciende de violeta a ámbar alrededor del cursor.
  // ===========================================================================
  function crearCampo(canvas) {
    const c2d = canvas && canvas.getContext('2d');
    if (!c2d) return null;

    const VOCAB = 'funcion principal() imprimir("Hola, Alma") fin si sino mientras para en rango retornar ' +
      'estructura modelo fijo intentar capturar lanzar importar desde entero decimal texto logico ' +
      'verdadero falso nulo yo 55 48 89 E5 48 81 EC 20 E8 0F 31 C9 FF 15 0F 0B ';
    const HEX = '0123456789ABCDEF';
    const VIOLETA = [155, 133, 255];
    const AMBAR = [255, 181, 71];
    const RADIO = 170;
    const PASO_Y = 22;
    const FUENTE = '500 13px "JetBrains Mono", Consolas, monospace';

    let ancho = 0;
    let alto = 0;
    let pasoX = 9;
    let filas = [];
    let base = null;
    let animando = false;
    let visible = true;
    let raf = 0;
    const t0 = performance.now();
    const puntero = { x: -1e4, y: -1e4 };
    const suave = { x: -1e4, y: -1e4 };

    function preparar() {
      const r = canvas.getBoundingClientRect();
      if (!r.width || !r.height) return false;
      const dpr = Math.min(window.devicePixelRatio || 1, 1.5);
      ancho = r.width;
      alto = r.height;
      canvas.width = Math.round(ancho * dpr);
      canvas.height = Math.round(alto * dpr);
      c2d.setTransform(dpr, 0, 0, dpr, 0, 0);
      c2d.font = FUENTE;
      c2d.textBaseline = 'middle';
      pasoX = Math.ceil(c2d.measureText('M').width + 2);
      const columnas = Math.ceil(ancho / pasoX) + 1;
      const nFilas = Math.ceil(alto / PASO_Y) + 1;
      const largo = VOCAB.repeat(Math.ceil(columnas / VOCAB.length) + 2);
      filas = Array.from({ length: nFilas }, (_, f) => largo.substr((f * 53) % VOCAB.length, columnas));

      base = document.createElement('canvas');
      base.width = canvas.width;
      base.height = canvas.height;
      const b = base.getContext('2d');
      b.setTransform(dpr, 0, 0, dpr, 0, 0);
      b.font = FUENTE;
      b.textBaseline = 'middle';
      b.fillStyle = 'rgba(155, 133, 255, 0.075)';
      filas.forEach((fila, f) => {
        for (let k = 0; k < fila.length; k++) {
          if (fila[k] !== ' ') b.fillText(fila[k], k * pasoX, f * PASO_Y + PASO_Y / 2);
        }
      });
      return true;
    }

    function pintarBase() {
      c2d.clearRect(0, 0, ancho, alto);
      if (base) c2d.drawImage(base, 0, 0, ancho, alto);
    }

    // Presupuesto adaptativo: si dibujar un cuadro cuesta más de lo previsto, el
    // campo baja de calidad (nivel 1: sin onda ni destellos) o queda estático (nivel 2).
    const PRESUPUESTO_MS = 4;
    let nivel = 0;
    let costoMedio = 0;
    let muestras = 0;

    function cuadro(ahora) {
      raf = 0;
      if (!animando || !visible || document.hidden) return;
      const inicio = performance.now();
      const t = (ahora - t0) / 1000;
      suave.x += (puntero.x - suave.x) * 0.12;
      suave.y += (puntero.y - suave.y) * 0.12;
      pintarBase();
      dibujarDinamico(t);

      costoMedio = costoMedio * 0.9 + (performance.now() - inicio) * 0.1;
      if (++muestras > 45 && costoMedio > PRESUPUESTO_MS) {
        nivel++;
        muestras = 0;
        costoMedio = 0;
        canvas.dataset.nivel = String(nivel);
        if (nivel >= 2) { pintarBase(); return; }
      }
      raf = requestAnimationFrame(cuadro);
    }

    function dibujarDinamico(t) {
      // Onda ambiental en diagonal: el campo está vivo aunque no haya cursor (táctil).
      const periodo = ancho + alto + 400;
      const frente = ((t * 90) % periodo) - 200;
      for (let f = 0; nivel === 0 && f < filas.length; f++) {
        const y = f * PASO_Y + PASO_Y / 2;
        const xc = frente - y * 0.6;
        const k0 = Math.max(0, Math.floor((xc - 80) / pasoX));
        const k1 = Math.min(filas[f].length - 1, Math.ceil((xc + 80) / pasoX));
        for (let k = k0; k <= k1; k++) {
          const ch = filas[f][k];
          const d = Math.abs(k * pasoX - xc) / 80;
          if (ch === ' ' || d >= 1) continue;
          c2d.fillStyle = `rgba(155, 133, 255, ${(0.16 * (1 - d)).toFixed(3)})`;
          c2d.fillText(ch, k * pasoX, y);
        }
      }

      // Zona caliente alrededor del cursor: violeta (forma) a ámbar (energía).
      if (suave.x > -RADIO && suave.x < ancho + RADIO && suave.y > -RADIO && suave.y < alto + RADIO) {
        const f0 = Math.max(0, Math.floor((suave.y - RADIO) / PASO_Y));
        const f1 = Math.min(filas.length - 1, Math.ceil((suave.y + RADIO) / PASO_Y));
        for (let f = f0; f <= f1; f++) {
          const y = f * PASO_Y + PASO_Y / 2;
          const dy = y - suave.y;
          const k0 = Math.max(0, Math.floor((suave.x - RADIO) / pasoX));
          const k1 = Math.min(filas[f].length - 1, Math.ceil((suave.x + RADIO) / pasoX));
          for (let k = k0; k <= k1; k++) {
            let ch = filas[f][k];
            if (ch === ' ') continue;
            const dx = k * pasoX - suave.x;
            const d = Math.sqrt(dx * dx + dy * dy) / RADIO;
            if (d >= 1) continue;
            const i = (1 - d) * (1 - d);
            if (nivel === 0 && i > 0.55 && Math.random() < 0.04) {
              // Destello de «decodificación»: el carácter se vuelve un byte un instante.
              ch = HEX[(Math.random() * 16) | 0];
              c2d.clearRect(k * pasoX, y - PASO_Y / 2, pasoX, PASO_Y);
            }
            const r = Math.round(VIOLETA[0] + (AMBAR[0] - VIOLETA[0]) * i);
            const g = Math.round(VIOLETA[1] + (AMBAR[1] - VIOLETA[1]) * i);
            const bl = Math.round(VIOLETA[2] + (AMBAR[2] - VIOLETA[2]) * i);
            c2d.fillStyle = `rgba(${r}, ${g}, ${bl}, ${(0.08 + i * 0.62).toFixed(3)})`;
            c2d.fillText(ch, k * pasoX, y);
          }
        }
      }
    }

    function arrancar() {
      if (animando && nivel < 2 && visible && !document.hidden && !raf) raf = requestAnimationFrame(cuadro);
    }

    window.addEventListener('pointermove', e => {
      const r = canvas.getBoundingClientRect();
      puntero.x = e.clientX - r.left;
      puntero.y = e.clientY - r.top;
      if (suave.x < -1e3) { suave.x = puntero.x; suave.y = puntero.y; }
    }, { passive: true });
    document.addEventListener('pointerleave', () => { puntero.x = -1e4; puntero.y = -1e4; });
    document.addEventListener('visibilitychange', arrancar);

    new IntersectionObserver(entradas => {
      visible = entradas[0].isIntersecting;
      arrancar();
    }).observe(canvas);

    new ResizeObserver(() => {
      if (preparar() && !animando) pintarBase();
    }).observe(canvas);

    const listo = document.fonts ? document.fonts.load(FUENTE).catch(() => null) : Promise.resolve();
    listo.then(() => { if (preparar()) pintarBase(); });

    return {
      animar(si) {
        animando = si;
        if (si) arrancar();
        else {
          if (raf) cancelAnimationFrame(raf);
          raf = 0;
          pintarBase();
        }
      }
    };
  }

  // ===========================================================================
  // Entrada: la llama se dibuja, se enciende el núcleo y aterriza en la cabecera
  // ===========================================================================
  function intro() {
    const capa = $('#intro');
    if (!raiz.classList.contains('mov-intro') || !capa) return null;

    // Si la red o la CPU ya hicieron esperar, la intro no agrega más espera.
    if (performance.now() > LIMITE_INTRO_MS) {
      raiz.classList.remove('mov-intro');
      try { sessionStorage.setItem('alma-intro', '1'); } catch (e) { /* sin almacenamiento */ }
      return null;
    }

    const llama = $('#introLlama');
    const trazo = $('.intro-llama-trazo', llama);
    const cuerpo = $('.intro-llama-cuerpo', llama);
    const nucleo = $('.intro-llama-nucleo', llama);
    const palabra = $('#introPalabra');
    const logo = $('#brandLogo');
    const largo = trazo.getTotalLength();
    // La intro termina con la llama en la cabecera: se parte desde arriba de la página.
    if ('scrollRestoration' in history) history.scrollRestoration = 'manual';
    window.scrollTo(0, 0);
    const textoPalabra = palabra.textContent;
    palabra.innerHTML = Array.from(textoPalabra).map(c => `<span class="letra">${c}</span>`).join('');
    limpiezas.push(() => { palabra.textContent = textoPalabra; });

    function aterrizaje() {
      const a = logo.getBoundingClientRect();
      const b = llama.getBoundingClientRect();
      return { x: a.left + a.width / 2 - (b.left + b.width / 2), y: a.top + a.height / 2 - (b.top + b.height / 2), s: a.width / b.width };
    }

    function terminar() {
      saltos.forEach(([evento, fn, objetivo]) => objetivo.removeEventListener(evento, fn));
      raiz.classList.remove('mov-intro');
      if ('scrollRestoration' in history) history.scrollRestoration = 'auto';
      try { sessionStorage.setItem('alma-intro', '1'); } catch (e) { /* sin almacenamiento */ }
      ScrollTrigger.refresh();
    }

    let destino = null;
    const tl = gsap.timeline({ defaults: { ease: CURVA.salida }, onComplete: terminar });
    tl.set(trazo, { opacity: 1, strokeDasharray: largo, strokeDashoffset: largo })
      .to(trazo, { strokeDashoffset: 0, duration: 0.75, ease: CURVA.suave })
      .fromTo(cuerpo, { opacity: 0, scale: 0.55, svgOrigin: '32 58' }, { opacity: 1, scale: 1, duration: 0.55 }, '-=0.3')
      .fromTo(nucleo, { opacity: 0, scale: 0, svgOrigin: '32 40' }, { opacity: 1, scale: 1, duration: 0.5, ease: 'back.out(2.4)' }, '-=0.3')
      .to(nucleo, { scale: 1.14, svgOrigin: '32 40', duration: 0.14, yoyo: true, repeat: 1, ease: 'sine.inOut' })
      .set(palabra, { opacity: 1 }, '-=0.5')
      .from($$('.letra', palabra), { yPercent: 110, opacity: 0, stagger: 0.045, duration: 0.45 }, '<')
      .addLabel('aterrizaje', '+=0.05')
      .add(() => { destino = aterrizaje(); }, 'aterrizaje')
      .to(palabra, { opacity: 0, y: -10, duration: 0.3, ease: 'power2.in' }, 'aterrizaje')
      .to(trazo, { opacity: 0, duration: 0.3 }, 'aterrizaje')
      .to(llama, { x: () => destino.x, y: () => destino.y, scale: () => destino.s, duration: 0.8, ease: CURVA.cruce }, 'aterrizaje')
      .to(capa, { backgroundColor: 'rgba(10, 8, 16, 0)', duration: 0.6, ease: 'power2.out' }, 'aterrizaje+=0.25')
      .to('.intro-pista', { opacity: 0, duration: 0.2 }, 'aterrizaje')
      .set(logo, { opacity: 1 })
      .set(llama, { opacity: 0 });

    // Saltar: clic, tecla, rueda o toque llevan la intro a su final.
    const saltar = () => tl.progress(1);
    const saltos = [['click', saltar, capa], ['keydown', saltar, window], ['wheel', saltar, window], ['touchstart', saltar, window]];
    saltos.forEach(([evento, fn, objetivo]) => objetivo.addEventListener(evento, fn, { passive: true }));
    limpiezas.push(() => saltos.forEach(([evento, fn, objetivo]) => objetivo.removeEventListener(evento, fn)));
    return tl;
  }

  // ===========================================================================
  // Hero: el título se escribe, el traductor cambia inglés por español y un
  // pulso recorre el pipeline del compilador.
  // ===========================================================================
  function entradaHero() {
    const titulo = $('.hero-title');
    if (!titulo) return gsap.timeline();
    const [linea1, linea2] = $$('.hero-linea', titulo);
    const letras = dividirLetras(linea1);

    // Segunda línea (degradado): se escribe con un cursor ámbar recortando el texto.
    titulo.style.position = 'relative';
    const cursor = document.createElement('span');
    cursor.className = 'hero-cursor';
    cursor.setAttribute('aria-hidden', 'true');
    titulo.appendChild(cursor);
    limpiezas.push(() => { cursor.remove(); titulo.style.position = ''; linea2.style.clipPath = ''; });

    const rango = document.createRange();
    rango.selectNodeContents(linea2);
    const escritura = { p: 0 };
    const medir = () => ({ texto: rango.getBoundingClientRect().width, bloque: linea2.offsetWidth });
    let medida = null;

    const tl = gsap.timeline({ defaults: { ease: CURVA.salida } });
    tl.set(titulo, { opacity: 1 })
      .fromTo('.hero-tag', { opacity: 0, y: 10 }, { opacity: 1, y: 0, duration: 0.5 })
      .fromTo(letras, { yPercent: 90, opacity: 0, rotate: 6 }, { yPercent: 0, opacity: 1, rotate: 0, duration: 0.7, stagger: 0.022 }, '<0.1')
      .add(() => {
        medida = medir();
        gsap.set(cursor, { top: linea2.offsetTop + linea2.offsetHeight * 0.12, left: linea2.offsetLeft, height: linea2.offsetHeight * 0.76, opacity: 1 });
      }, '-=0.4')
      .fromTo(escritura, { p: 0 }, {
        p: 1,
        duration: 0.9,
        ease: `steps(${linea2.textContent.length})`,
        onUpdate() {
          medida = medida || medir();
          const px = escritura.p * medida.texto;
          linea2.style.clipPath = `inset(-0.2em ${Math.max(0, medida.bloque - px)}px -0.25em -0.1em)`;
          gsap.set(cursor, { x: px + 2 });
        },
        onComplete() { linea2.style.clipPath = ''; }
      }, '<')
      .to(cursor, { opacity: 0, duration: 0.12, repeat: 3, yoyo: true, ease: 'steps(1)' })
      .to(cursor, { opacity: 0, duration: 0.2 })
      .fromTo(['.traductor', '.hero-description', '.hero-actions', '.terminal-installer'],
        { opacity: 0, y: 16 }, { opacity: 1, y: 0, duration: 0.6, stagger: 0.08 }, 0.35)
      .fromTo('.architecture-schematic', { opacity: 0, x: 24 }, { opacity: 1, x: 0, duration: 0.8 }, '<')
      .fromTo('.pipeline-node', { opacity: 0, x: 16 }, { opacity: 1, x: 0, duration: 0.5, stagger: 0.08 }, '<0.2')
      .fromTo('#heroCampo', { opacity: 0 }, { opacity: 1, duration: 1.4, ease: 'power1.out' }, 0);
    linea2.style.clipPath = 'inset(0 100% 0 0)';
    return tl;
  }

  const PARES_TRADUCTOR = [
    ['while', 'mientras'], ['function', 'funcion'], ['return', 'retornar'], ['struct', 'estructura'],
    ['print', 'imprimir'], ['if', 'si'], ['else', 'sino'], ['for', 'para'], ['true', 'verdadero'],
    ['import', 'importar'], ['try', 'intentar'], ['catch', 'capturar']
  ];

  function traductor() {
    const en = $('#tradEn');
    const es = $('#tradEs');
    if (!en || !es) return;
    const original = [en.textContent, es.textContent];
    limpiezas.push(() => { en.textContent = original[0]; es.textContent = original[1]; });
    const LETRAS = 'abcdefghijklmnñopqrstuvwxyz';
    let k = 0;

    function revolver(objetivo) {
      const estado = { p: 0 };
      return gsap.to(estado, {
        p: 1,
        duration: 0.6,
        ease: 'none',
        onUpdate() {
          const fijas = Math.floor(estado.p * objetivo.length);
          let s = objetivo.slice(0, fijas);
          for (let i = fijas; i < objetivo.length; i++) s += LETRAS[(Math.random() * LETRAS.length) | 0];
          es.textContent = s;
        },
        onComplete() { es.textContent = objetivo; }
      });
    }

    // Las llamadas se crean fuera de la ejecución síncrona del contexto, así que
    // se guardan para poder detenerlas al reconstruir.
    let llamada = null;
    let cambio = null;
    function ciclo() {
      k = (k + 1) % PARES_TRADUCTOR.length;
      const [ingles, espanol] = PARES_TRADUCTOR[k];
      cambio = gsap.timeline()
        .to(en, { opacity: 0, y: -6, duration: 0.2, ease: 'power2.in' })
        .add(() => { en.textContent = ingles; })
        .fromTo(en, { opacity: 0, y: 6 }, { opacity: 1, y: 0, duration: 0.3 })
        .add(revolver(espanol), '<');
      llamada = gsap.delayedCall(2.6, ciclo);
    }
    llamada = gsap.delayedCall(2.6, ciclo);
    limpiezas.push(() => {
      if (llamada) llamada.kill();
      if (cambio) cambio.kill();
      gsap.set(en, { clearProps: 'opacity,transform' });
    });
  }

  function pipeline() {
    const flujo = $('.pipeline-flow');
    const pulso = $('.pipeline-pulso');
    if (!flujo || !pulso) return;
    const nodos = $$('.pipeline-node', flujo);
    const encender = n => {
      n.classList.add('encendido');
      gsap.delayedCall(0.7, () => n.classList.remove('encendido'));
    };
    limpiezas.push(() => nodos.forEach(n => n.classList.remove('encendido')));

    const tl = gsap.timeline({ repeat: -1, repeatDelay: 1.4, paused: true });
    tl.set(pulso, { opacity: 0, y: () => nodos[0].offsetTop })
      .to(pulso, { opacity: 1, duration: 0.2 });
    nodos.forEach((n, i) => {
      tl.to(pulso, { y: () => n.offsetTop + n.offsetHeight / 2 - 3, duration: i ? 0.55 : 0.3, ease: 'power1.inOut' })
        .call(encender, [n]);
    });
    tl.to(pulso, { opacity: 0, duration: 0.3 });

    disparadoresInicio.push(ScrollTrigger.create({
      trigger: flujo,
      start: 'top bottom',
      end: 'bottom top',
      onToggle: s => (s.isActive ? tl.play() : tl.pause())
    }));
  }

  function magneticos() {
    if (!punteroFino.matches) return;
    $$('.hero-actions button').forEach(b => {
      const qx = gsap.quickTo(b, 'x', { duration: 0.4, ease: 'power3.out' });
      const qy = gsap.quickTo(b, 'y', { duration: 0.4, ease: 'power3.out' });
      const mover = e => {
        const r = b.getBoundingClientRect();
        qx((e.clientX - r.left - r.width / 2) * 0.18);
        qy((e.clientY - r.top - r.height / 2) * 0.28);
      };
      const salir = () => { qx(0); qy(0); };
      b.addEventListener('pointermove', mover);
      b.addEventListener('pointerleave', salir);
      limpiezas.push(() => { b.removeEventListener('pointermove', mover); b.removeEventListener('pointerleave', salir); });
    });
  }

  // ===========================================================================
  // Del código a la máquina: una línea de tiempo guiada por el scroll
  // ===========================================================================
  function cadena() {
    const sec = $('#cadena');
    const escenario = $('#cadenaEscenario');
    const lienzo = $('#cadenaLienzo');
    const riel = $('#cadenaRiel');
    if (!sec || !lienzo || !lienzo.children.length) return;

    sec.classList.add('cadena-animada');
    limpiezas.push(() => sec.classList.remove('cadena-animada'));

    const E = $$('.etapa', lienzo).map(el => ({ el, cab: $('.etapa-cab', el), texto: $('.etapa-texto', el) }));
    const botones = $$('.riel-btn', riel);
    const relleno = $('.riel-relleno span', riel);

    // Elementos de cada etapa
    const pre = $('.cad-codigo', E[0].el);
    const srcToks = $$('.tok-src', E[0].el);
    const chips = $$('.chip', E[1].el);
    const chipsDestino = chips.filter(c => c.dataset.destino);
    const chipsResto = chips.filter(c => !c.dataset.destino);
    const nodos = $$('.nodo', E[2].el);
    const trazos = [...$$('.cad-arbol li', E[2].el), ...$$('.cad-arbol ul ul', E[2].el)];
    const irCaja = $('.cad-ir', E[3].el);
    const irCab = $('.ir-cab', E[3].el);
    const irLineas = $$('.ir-linea', E[3].el);
    const irLiberar = irLineas.filter(l => l.classList.contains('ir-liberar'));
    const x86Grupos = $$('.x86-grupo', E[4].el);
    const x86Titulos = $$('.x86-titulo', E[4].el);
    const x86Filas = $$('.x86-fila', E[4].el);
    const x86Texto = [...$$('.x86-asm', E[4].el), ...$$('.x86-nota', E[4].el)];
    const bytes = $$('.byte', E[4].el);
    const exeArchivo = $('.exe-archivo', E[5].el);
    const exeFilas = $$('.exe-datos > div', E[5].el);
    const exeTam = $('.exe-tam', E[5].el);
    const exeTerminal = $('.exe-terminal', E[5].el);
    const exeCmd = $('.exe-cmd', E[5].el);
    const exeSalida = $('.exe-salida', E[5].el);

    const fuente = c => srcToks.find(s => s.dataset.i === c.dataset.i);
    const nodoDe = clave => nodos.find(n => n.dataset.clave === clave);
    const irDe = clave => [irCab, ...irLineas].find(l => l.dataset.clave === clave);
    const nodosConIR = nodos.filter(n => n.dataset.clave && irDe(n.dataset.clave));
    const nodosSinIR = nodos.filter(n => !nodosConIR.includes(n));

    // Todas las distancias de los vuelos se leen juntas (una sola fase de lectura
    // de layout) y se vuelven a medir antes de cada refresco de ScrollTrigger.
    const medidas = new Map();
    function medirCadena() {
      chips.forEach(c => medidas.set(c, {
        desdeFuente: deltaCentros(fuente(c), c, lienzo),
        alNodo: c.dataset.destino ? deltaCentros(nodoDe(c.dataset.destino), c, lienzo) : null
      }));
      nodosConIR.forEach(n => medidas.set(n, { alIR: deltaCentros(irDe(n.dataset.clave), n, lienzo) }));
    }
    medirCadena();
    ScrollTrigger.addEventListener('refreshInit', medirCadena);
    limpiezas.push(() => ScrollTrigger.removeEventListener('refreshInit', medirCadena));

    // Bytes: «··» → hexadecimal aleatorio → valor real, en función del progreso.
    const HEX = '0123456789ABCDEF';
    const descifrado = { p: 0 };
    const descifrar = () => {
      const n = bytes.length;
      bytes.forEach((b, k) => {
        const umbral = (k / n) * 0.75;
        b.textContent = descifrado.p >= umbral + 0.25 ? b.dataset.real
          : descifrado.p >= umbral ? HEX[(Math.random() * 16) | 0] + HEX[(Math.random() * 16) | 0]
          : '··';
      });
    };
    limpiezas.push(() => bytes.forEach(b => { b.textContent = b.dataset.real; }));

    const tamano = Number(exeTam.dataset.numero) || 0;
    const textoTam = exeTam.textContent;
    const contador = { n: 0 };
    limpiezas.push(() => { exeTam.textContent = textoTam; });

    const inicios = [0];
    const pausa = d => tl.to({}, { duration: d });

    const tl = gsap.timeline({
      defaults: { ease: CURVA.suave, duration: DUR.media },
      onUpdate: actualizarRiel,
      scrollTrigger: {
        trigger: escenario,
        start: () => `top ${altoCabecera() + 16}px`,
        end: () => `+=${Math.round(window.innerHeight * 4.5)}`,
        pin: true,
        scrub: 0.7,
        anticipatePin: 1,
        invalidateOnRefresh: true,
        // Sin inercia: un gesto rápido avanza una etapa, no varias de golpe.
        snap: { snapTo: 'labelsDirectional', inertia: false, duration: { min: 0.25, max: 0.9 }, delay: 0.08, ease: 'power1.inOut' }
      }
    });
    tlCadena = tl;
    disparadoresInicio.push(tl.scrollTrigger);

    function rotulos(de, a, t) {
      tl.to([E[de].cab, E[de].texto], { autoAlpha: 0, y: -14, duration: 0.35, stagger: 0.04, ease: 'power2.in' }, t)
        .fromTo([E[a].cab, E[a].texto], { autoAlpha: 0, y: 14 }, { autoAlpha: 1, y: 0, duration: 0.45, stagger: 0.06, ease: 'power2.out' }, t + 0.45);
    }

    // Etapa 0 → 1: el texto se parte en tokens que vuelan a su ficha.
    tl.addLabel('e0');
    pausa(0.35);
    let t = tl.duration();
    inicios.push(t);
    rotulos(0, 1, t);
    tl.fromTo(srcToks, { '--luz': 0 }, { '--luz': 1, duration: 0.25, stagger: 0.035, ease: 'none' }, t)
      .to(pre, { autoAlpha: 0, duration: 0.4 }, t + 0.75)
      .fromTo(chips, {
        x: (i, c) => medidas.get(c).desdeFuente.x,
        y: (i, c) => medidas.get(c).desdeFuente.y,
        autoAlpha: 0,
        scale: 0.55
      }, { x: 0, y: 0, autoAlpha: 1, scale: 1, duration: 0.8, stagger: 0.03, ease: CURVA.cruce }, t + 0.6);
    tl.addLabel('e1');
    pausa(0.35);

    // Etapa 1 → 2: lo que no aporta significado cae; el resto forma el árbol.
    t = tl.duration();
    inicios.push(t);
    rotulos(1, 2, t);
    tl.to(chipsResto, { autoAlpha: 0, scale: 0.4, y: '+=18', duration: 0.45, stagger: { each: 0.02, from: 'random' }, ease: 'power2.in' }, t)
      .to(chipsDestino, {
        x: (i, c) => medidas.get(c).alNodo.x,
        y: (i, c) => medidas.get(c).alNodo.y,
        duration: 0.7,
        stagger: 0.05,
        ease: CURVA.cruce
      }, t + 0.2)
      .to(chipsDestino, { autoAlpha: 0, duration: 0.25 }, t + 0.8)
      .fromTo(nodos, { autoAlpha: 0, scale: 0.85 }, { autoAlpha: 1, scale: 1, duration: 0.4, stagger: 0.06, ease: CURVA.rebote }, t + 0.55)
      .fromTo(trazos, { '--trazo': 0 }, { '--trazo': 1, duration: 0.3, stagger: 0.05, ease: 'none' }, t + 0.6);
    tl.addLabel('e2');
    pausa(0.35);

    // Etapa 2 → 3: el árbol se aplana en instrucciones lineales.
    t = tl.duration();
    inicios.push(t);
    rotulos(2, 3, t);
    tl.to(trazos, { '--trazo': 0, duration: 0.3, stagger: { each: 0.03, from: 'end' }, ease: 'none' }, t)
      .to(nodosSinIR, { autoAlpha: 0, scale: 0.8, duration: 0.35, stagger: 0.03 }, t)
      .to(nodosConIR, {
        x: (i, n) => medidas.get(n).alIR.x,
        y: (i, n) => medidas.get(n).alIR.y,
        duration: 0.7,
        ease: CURVA.cruce
      }, t + 0.15)
      .to(nodosConIR, { autoAlpha: 0, duration: 0.2 }, t + 0.75)
      .fromTo(irCaja, { autoAlpha: 0 }, { autoAlpha: 1, duration: 0.4 }, t + 0.45)
      .fromTo(irCab, { autoAlpha: 0 }, { autoAlpha: 1, duration: 0.3 }, t + 0.75)
      .fromTo(irLineas, { autoAlpha: 0, clipPath: 'inset(0% 100% 0% 0%)' },
        { autoAlpha: 1, clipPath: 'inset(0% 0% 0% 0%)', duration: 0.35, stagger: 0.08, ease: 'power1.out' }, t + 0.8)
      .fromTo(irLiberar, { backgroundColor: 'rgba(255, 181, 71, 0)' },
        { backgroundColor: 'rgba(255, 181, 71, 0.13)', duration: 0.35, ease: 'power1.out' }, t + 1.3);
    tl.addLabel('e3');
    pausa(0.35);

    // Etapa 3 → 4: la IR se convierte en bytes reales del ejecutable.
    t = tl.duration();
    inicios.push(t);
    rotulos(3, 4, t);
    tl.to(irCaja, { autoAlpha: 0, y: -20, duration: 0.45, ease: 'power2.in' }, t)
      .fromTo(x86Titulos, { autoAlpha: 0 }, { autoAlpha: 1, duration: 0.3, stagger: 0.25 }, t + 0.35)
      .fromTo(x86Filas, { autoAlpha: 0, x: -10 }, { autoAlpha: 1, x: 0, duration: 0.3, stagger: 0.05 }, t + 0.35)
      .fromTo(descifrado, { p: 0 }, { p: 1, duration: 1, ease: 'none', onUpdate: descifrar }, t + 0.35)
      .fromTo(x86Texto, { autoAlpha: 0 }, { autoAlpha: 1, duration: 0.3, stagger: 0.03 }, t + 0.9);
    tl.addLabel('e4');
    pausa(0.35);

    // Etapa 4 → 5: los bytes se empaquetan en un ejecutable que corre.
    t = tl.duration();
    inicios.push(t);
    rotulos(4, 5, t);
    tl.to(x86Grupos, { autoAlpha: 0, scale: 0.94, duration: 0.45, stagger: 0.08, ease: 'power2.in' }, t)
      .fromTo(exeArchivo, { autoAlpha: 0, y: 24 }, { autoAlpha: 1, y: 0, duration: 0.55, ease: CURVA.salida }, t + 0.35)
      .fromTo(exeFilas, { autoAlpha: 0, x: -8 }, { autoAlpha: 1, x: 0, duration: 0.3, stagger: 0.06 }, t + 0.5)
      .fromTo(contador, { n: 0 }, {
        n: tamano,
        duration: 0.6,
        ease: 'power2.out',
        onUpdate() { exeTam.textContent = Math.round(contador.n).toLocaleString('es-ES') + ' bytes'; }
      }, t + 0.45)
      .fromTo(exeTerminal, { autoAlpha: 0, y: 24 }, { autoAlpha: 1, y: 0, duration: 0.55, ease: CURVA.salida }, t + 0.5)
      .fromTo(exeCmd, { clipPath: 'inset(0% 100% 0% 0%)' }, { clipPath: 'inset(0% 0% 0% 0%)', duration: 0.4, ease: 'steps(10)' }, t + 0.8)
      .fromTo(exeSalida, { autoAlpha: 0, scale: 0.9 }, { autoAlpha: 1, scale: 1, duration: 0.45, ease: 'back.out(2)' }, t + 1.2);
    tl.addLabel('e5');
    pausa(0.25);

    descifrar();

    function actualizarRiel() {
      const prog = tl.progress();
      gsap.set(relleno, consultaMovil.matches ? { scaleX: prog, scaleY: 1 } : { scaleY: prog, scaleX: 1 });
      const tiempo = tl.time();
      let actual = 0;
      for (let k = 1; k < inicios.length; k++) if (tiempo >= inicios[k] + 0.6) actual = k;
      botones.forEach((b, k) => {
        b.classList.toggle('activa', k === actual);
        if (k === actual) b.setAttribute('aria-current', 'step');
        else b.removeAttribute('aria-current');
      });
      E.forEach((e, k) => e.el.classList.toggle('activa', k === actual));
    }
    limpiezas.push(() => {
      botones.forEach((b, k) => { b.classList.toggle('activa', k === 0); b.removeAttribute('aria-current'); });
      E.forEach(e => e.el.classList.remove('activa'));
    });
    actualizarRiel();
  }

  function irAEtapa(k) {
    if (tlCadena && tlCadena.scrollTrigger && vistaActual === 'inicio') {
      const y = tlCadena.scrollTrigger.labelToScroll('e' + k);
      window.scrollTo({ top: Math.ceil(y) + 1, behavior: 'smooth' });
      return;
    }
    const etapa = $(`#cadenaLienzo .etapa[data-etapa="${k}"]`);
    if (etapa) etapa.scrollIntoView({ behavior: activo ? 'smooth' : 'auto', block: 'start' });
  }

  // ===========================================================================
  // Valor frente a referencia: la memoria cambia línea a línea
  // ===========================================================================
  function memoria() {
    $$('.mem-diagrama').forEach(diag => {
      const tarjeta = diag.closest('.code-spec-card');
      const lineas = $$('.linea', tarjeta);
      const linea = texto => lineas.find(l => l.textContent.includes(texto)) || null;
      const marcar = el => lineas.forEach(l => l.classList.toggle('activa', l === el));
      const salida = $('[data-salida]', diag);
      const valorSalida = salida.textContent;
      const q = sel => $(sel, diag);
      let tl;

      if (diag.dataset.mem === 'valor') {
        const a = q('[data-caja="a"]');
        const b = q('[data-caja="b"]');
        const copia = q('[data-copia]');
        const ax = q('[data-campo="a.x"]');
        const bx = q('[data-campo="b.x"]');
        const final = bx.textContent;
        const vacio = () => { bx.textContent = ax.textContent; salida.textContent = ''; gsap.set([a, b, copia, salida], { autoAlpha: 0 }); };
        limpiezas.push(() => { bx.textContent = final; salida.textContent = valorSalida; });
        vacio();
        tl = gsap.timeline({ paused: true, defaults: { ease: CURVA.salida } })
          .call(vacio)
          .call(marcar, [linea('a = Vector3D')])
          .fromTo(a, { autoAlpha: 0, y: 12 }, { autoAlpha: 1, y: 0, duration: 0.6, immediateRender: false })
          .call(marcar, [linea('b = a')], '+=0.4')
          .fromTo(b, { autoAlpha: 0.4, x: -164 }, { autoAlpha: 1, x: 0, duration: 0.85, ease: CURVA.cruce, immediateRender: false })
          .fromTo(copia, { autoAlpha: 0 }, { autoAlpha: 1, duration: 0.3, immediateRender: false }, '-=0.25')
          .call(marcar, [linea('b.x = 99')], '+=0.45')
          .to(bx, { autoAlpha: 0, duration: 0.15 })
          .call(() => { bx.textContent = final; })
          .to(bx, { autoAlpha: 1, duration: 0.25 })
          .fromTo($('rect', b), { stroke: 'rgba(255, 181, 71, 0.95)' }, { stroke: 'rgba(155, 133, 255, 0.45)', duration: 0.9, immediateRender: false }, '<')
          .call(marcar, [linea('imprimir(a.x)')], '+=0.45')
          .fromTo(ax, { fill: '#FFB547' }, { fill: '#FFFFFF', duration: 0.9, immediateRender: false })
          .call(() => { salida.textContent = valorSalida; }, null, '<')
          .fromTo(salida, { autoAlpha: 0, y: 4 }, { autoAlpha: 1, y: 0, duration: 0.3, immediateRender: false }, '<')
          .call(marcar, [null], '+=1.4');
      } else {
        const c = q('[data-var="c"]');
        const d = q('[data-var="d"]');
        const inst = q('[data-caja="instancia"]');
        const fc = q('[data-flecha="c"]');
        const fd = q('[data-flecha="d"]');
        const puerto = q('.mem-puerto');
        const total = q('[data-campo="total"]');
        const final = total.textContent;
        const lc = fc.getTotalLength();
        const ld = fd.getTotalLength();
        const vacio = () => {
          total.textContent = '0';
          salida.textContent = '';
          gsap.set([c, d, inst, puerto, salida], { autoAlpha: 0 });
          gsap.set(fc, { strokeDasharray: lc, strokeDashoffset: lc });
          gsap.set(fd, { strokeDasharray: ld, strokeDashoffset: ld });
        };
        limpiezas.push(() => { total.textContent = final; salida.textContent = valorSalida; });
        vacio();
        tl = gsap.timeline({ paused: true, defaults: { ease: CURVA.salida } })
          .call(vacio)
          .call(marcar, [linea('c = Contador(0)')])
          .fromTo(inst, { autoAlpha: 0, scale: 0.9, svgOrigin: '242 80' }, { autoAlpha: 1, scale: 1, duration: 0.55, immediateRender: false })
          .fromTo(c, { autoAlpha: 0, x: -8 }, { autoAlpha: 1, x: 0, duration: 0.4, immediateRender: false }, '<0.1')
          .to(fc, { strokeDashoffset: 0, duration: 0.6, ease: CURVA.suave })
          .to(puerto, { autoAlpha: 1, duration: 0.2 }, '-=0.15')
          .call(marcar, [linea('d = c')], '+=0.4')
          .fromTo(d, { autoAlpha: 0, x: -8 }, { autoAlpha: 1, x: 0, duration: 0.4, immediateRender: false })
          .to(fd, { strokeDashoffset: 0, duration: 0.6, ease: CURVA.suave })
          .to(puerto, { scale: 1.9, svgOrigin: '178 80', duration: 0.18, yoyo: true, repeat: 1, ease: 'sine.inOut' })
          .call(marcar, [linea('d.incrementar()')], '+=0.45')
          .to(total, { autoAlpha: 0, duration: 0.15 })
          .call(() => { total.textContent = final; })
          .to(total, { autoAlpha: 1, duration: 0.25 })
          .fromTo([fc, fd], { stroke: '#FFFFFF' }, { stroke: '#FFB547', duration: 0.9, immediateRender: false }, '<')
          .call(marcar, [linea('imprimir(c.total)')], '+=0.45')
          .call(() => { salida.textContent = valorSalida; })
          .fromTo(salida, { autoAlpha: 0, y: 4 }, { autoAlpha: 1, y: 0, duration: 0.3, immediateRender: false })
          .call(marcar, [null], '+=1.4');
      }

      limpiezas.push(() => marcar(null));
      const repetir = $('.mem-repetir', diag);
      const reproducir = () => tl.restart();
      repetir.addEventListener('click', reproducir);
      limpiezas.push(() => repetir.removeEventListener('click', reproducir));
      // Sin `once`: la vista de inicio se desactiva y reactiva al cambiar de pestaña.
      let reproducido = false;
      disparadoresInicio.push(ScrollTrigger.create({
        trigger: diag,
        start: 'top 82%',
        onEnter: () => { if (!reproducido) { reproducido = true; tl.play(0); } }
      }));
    });
  }

  // ===========================================================================
  // Revelado de secciones, cabecera y transiciones entre vistas
  // ===========================================================================
  function revelados() {
    const items = $$('#view-inicio [data-revelar]');
    gsap.set(items, { autoAlpha: 0, y: 28 });
    disparadoresInicio.push(...ScrollTrigger.batch(items, {
      start: 'top 88%',
      onEnter: lote => gsap.to(lote, { autoAlpha: 1, y: 0, duration: 0.8, stagger: 0.09, ease: CURVA.salida, overwrite: true })
    }));
  }

  function cabecera() {
    const barra = $('#progresoScroll');
    if (barra) {
      ScrollTrigger.create({ start: 0, end: 'max', onUpdate: s => gsap.set(barra, { scaleX: s.progress }) });
    }
  }

  function moverIndicador(animar) {
    const indicador = $('#navIndicador');
    const btn = $('.nav-tab-btn.active');
    if (!activo || !indicador || !btn) return;
    const destino = { x: btn.offsetLeft, y: btn.offsetTop, width: btn.offsetWidth, height: btn.offsetHeight };
    if (animar) gsap.to(indicador, { ...destino, duration: 0.5, ease: CURVA.salida, overwrite: true });
    else gsap.set(indicador, destino);
  }

  function entrarVista(id) {
    vistaActual = id;
    if (!activo) return;
    moverIndicador(true);
    const sec = document.getElementById('view-' + id);
    if (id === 'inicio') {
      disparadoresInicio.forEach(t => t.enable());
      ScrollTrigger.refresh();
      gsap.fromTo(sec, { autoAlpha: 0 }, { autoAlpha: 1, duration: 0.35, ease: 'power1.out', clearProps: 'opacity,visibility' });
      return;
    }
    disparadoresInicio.forEach(t => t.disable());
    ScrollTrigger.refresh();
    if (!sec) return;
    const bloques = $$(':scope > *', sec).flatMap(b => (b.classList.contains('docs-layout') ? $$(':scope > *', b) : [b]));
    gsap.fromTo(bloques, { autoAlpha: 0, y: 14 }, {
      autoAlpha: 1, y: 0, duration: 0.5, stagger: 0.05, ease: CURVA.salida, clearProps: 'opacity,visibility,transform'
    });
  }

  function revelarBloque(el) {
    if (!activo || !el) return;
    gsap.fromTo(el, { autoAlpha: 0, y: 12 }, { autoAlpha: 1, y: 0, duration: 0.45, ease: CURVA.salida, clearProps: 'opacity,visibility,transform' });
  }

  function revelarArticulo(art) {
    if (!activo || !art) return;
    gsap.fromTo($$(':scope > *', art), { autoAlpha: 0, y: 10 }, {
      autoAlpha: 1, y: 0, duration: 0.4, stagger: 0.035, ease: CURVA.salida, clearProps: 'opacity,visibility,transform'
    });
  }

  function revelarSalida(terminal) {
    if (!activo || !terminal) return;
    const lineas = $$('.linea-salida', terminal);
    if (!lineas.length) return;
    gsap.fromTo(lineas, { autoAlpha: 0, x: -6 }, {
      autoAlpha: 1, x: 0, duration: 0.25, stagger: Math.min(0.045, 0.6 / lineas.length), ease: CURVA.salida, clearProps: 'all'
    });
  }

  function contar(el, valor, sufijo) {
    if (!el) return;
    if (!activo) { el.textContent = valor + sufijo; return; }
    const estado = { n: 0 };
    gsap.to(estado, {
      n: valor,
      duration: DUR.media,
      ease: 'power2.out',
      onUpdate() { el.textContent = Math.round(estado.n) + sufijo; },
      onComplete() { el.textContent = valor + sufijo; }
    });
  }

  // ===========================================================================
  // Construcción y reconstrucción
  // ===========================================================================
  function construir() {
    // Primero se revierte GSAP (que puede volver a ejecutar onUpdate) y después
    // se restaura el contenido original.
    if (ctx) { ctx.revert(); ctx = null; }
    limpiezas.splice(0).reverse().forEach(fn => fn());
    disparadoresInicio = [];
    tlCadena = null;

    activo = debeAnimar();
    raiz.classList.toggle('mov', activo);
    if (!activo) raiz.classList.remove('mov-intro');
    const boton = $('#btnMovimiento');
    if (boton) boton.setAttribute('aria-pressed', String(activo));
    if (campo) campo.animar(activo);
    altoCabecera();
    if (!activo) return;

    gsap.registerPlugin(ScrollTrigger);
    ScrollTrigger.config({ ignoreMobileResize: true });
    const generacion = ++generaciones;

    // Primero lo que se ve al entrar; la entrada del hero solo acompaña a la intro.
    ctx = gsap.context(() => {
      cabecera();
      const tlIntro = intro();
      // El hero entra mientras la llama aterriza: menos espera hasta el contenido (LCP).
      if (tlIntro) tlIntro.add(entradaHero(), 'aterrizaje+=0.1');
      traductor();
    });
    moverIndicador(false);

    // Lo que está bajo el pliegue se arma en tareas cortas, cuando el hilo
    // principal está libre, en orden de aparición en la página (lo exige el pin).
    const pasos = [pipeline, magneticos, cadena, memoria, revelados];
    (async () => {
      for (const paso of pasos) {
        await enReposo();
        if (generacion !== generaciones || !ctx) return;
        ctx.add(paso);
      }
      if (vistaActual !== 'inicio') disparadoresInicio.forEach(t => t.disable());
      ScrollTrigger.refresh();
    })();
  }

  function enReposo() {
    return new Promise(listo => {
      if ('requestIdleCallback' in window) requestIdleCallback(() => listo(), { timeout: 400 });
      else setTimeout(listo, 16);
    });
  }

  function iniciar() {
    campo = crearCampo($('#heroCampo'));

    // Foco que sigue al cursor (no es movimiento: funciona en cualquier modo).
    document.addEventListener('pointermove', e => {
      const el = e.target.closest && e.target.closest('[data-foco]');
      if (!el) return;
      const r = el.getBoundingClientRect();
      el.style.setProperty('--mx', `${e.clientX - r.left}px`);
      el.style.setProperty('--my', `${e.clientY - r.top}px`);
    }, { passive: true });

    // Riel y nodos del pipeline: saltar a una etapa concreta.
    document.addEventListener('click', e => {
      const btn = e.target.closest('.riel-btn, a.pipeline-node[data-etapa]');
      if (!btn) return;
      e.preventDefault();
      irAEtapa(Number(btn.dataset.etapa));
    });

    const boton = $('#btnMovimiento');
    if (boton) {
      boton.addEventListener('click', () => {
        guardarPreferencia(activo ? 'reducido' : 'completo');
        construir();
      });
    }
    consultaReducida.addEventListener('change', () => { if (!leerPreferencia()) construir(); });
    window.addEventListener('resize', () => { altoCabecera(); moverIndicador(false); });
    if (document.fonts) document.fonts.ready.then(() => { if (activo) { ScrollTrigger.refresh(); moverIndicador(false); } });

    construir();
  }

  window.motorMovimiento = {
    get activo() { return activo; },
    entrarVista,
    revelarBloque,
    revelarArticulo,
    revelarSalida,
    contar,
    irAEtapa
  };

  iniciar();
})();
