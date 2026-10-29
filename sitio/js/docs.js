/**
 * ALMA — Gestor de Documentación y Búsqueda en Vivo
 */

class GestorDocumentacion {
  constructor() {
    this.articulos = [];
    this.iniciar();
  }

  iniciar() {
    this.configurarNavegacionSidebar();
    this.configurarBuscador();
    this.configurarBotonesCopiar();
    this.resaltarSintaxisEnDocs();
  }

  configurarNavegacionSidebar() {
    const items = document.querySelectorAll('.docs-menu-item');
    items.forEach(item => {
      item.addEventListener('click', () => {
        const docId = item.getAttribute('data-doc');
        this.mostrarArticulo(docId);
      });
    });
  }

  mostrarArticulo(docId) {
    // Actualizar sidebar
    document.querySelectorAll('.docs-menu-item').forEach(el => {
      el.classList.toggle('active', el.getAttribute('data-doc') === docId);
    });

    // Mostrar contenido
    document.querySelectorAll('.doc-article').forEach(art => {
      const visible = art.id === `doc-${docId}`;
      art.classList.toggle('active', visible);
      if (visible && window.motorMovimiento) window.motorMovimiento.revelarArticulo(art);
    });

    // Scroll arriba en el panel de lectura
    const panel = document.querySelector('.docs-content');
    if (panel) panel.scrollTop = 0;
  }

  configurarBuscador() {
    const input = document.getElementById('docsSearchInput');
    if (!input) return;

    input.addEventListener('input', (e) => {
      const termino = e.target.value.toLowerCase().trim();
      const items = document.querySelectorAll('.docs-menu-item');

      items.forEach(item => {
        const texto = item.textContent.toLowerCase();
        const coincide = texto.includes(termino);
        item.style.display = coincide ? 'block' : 'none';
      });

      // Si hay término y el activo se oculta, seleccionar el primero visible
      if (termino) {
        const primerVisible = Array.from(items).find(i => i.style.display !== 'none');
        if (primerVisible) {
          const docId = primerVisible.getAttribute('data-doc');
          this.mostrarArticulo(docId);
        }
      }
    });
  }

  configurarBotonesCopiar() {
    document.addEventListener('click', (e) => {
      if (e.target.matches('.btn-copy') || e.target.closest('.btn-copy')) {
        const btn = e.target.matches('.btn-copy') ? e.target : e.target.closest('.btn-copy');
        const targetId = btn.getAttribute('data-copy-target');
        const targetEl = document.getElementById(targetId);
        if (targetEl) {
          const texto = targetEl.textContent || targetEl.innerText;
          navigator.clipboard.writeText(texto.trim()).then(() => {
            const original = btn.innerHTML;
            btn.innerHTML = '<span>COPIADO</span>';
            btn.style.borderColor = 'var(--status-success)';
            btn.style.color = 'var(--status-success)';
            setTimeout(() => {
              btn.innerHTML = original;
              btn.style.borderColor = '';
              btn.style.color = '';
            }, 1800);
          });
        }
      }
    });
  }

  resaltarSintaxisEnDocs() {
    const bloques = document.querySelectorAll('pre code.language-alma, pre.code-pre code');
    bloques.forEach(bloque => {
      const html = this.resaltarCodigoAlma(bloque.textContent);
      // data-lineas: cada línea queda en su propio span para poder señalarla (diagramas de memoria).
      bloque.innerHTML = bloque.hasAttribute('data-lineas')
        ? html.split('\n').map(l => `<span class="linea">${l}</span>`).join('\n')
        : html;
    });
  }

  resaltarCodigoAlma(codigo) {
    return window.resaltarAlma(codigo);
  }
}

window.gestorDocs = new GestorDocumentacion();
