/**
 * ALMA — Resaltado de sintaxis en una sola pasada.
 *
 * Recorre el código una vez y clasifica cada fragmento (comentario, cadena,
 * número, palabra). Al no aplicar expresiones regulares sobre HTML ya generado,
 * un comentario que contiene comillas o palabras clave no se rompe.
 */

(function (global) {
  const PALABRAS_CLAVE = new Set([
    'funcion', 'estructura', 'modelo', 'si', 'sino', 'mientras', 'para', 'en', 'fin',
    'retornar', 'fijo', 'intentar', 'capturar', 'lanzar', 'importar', 'desde',
    'asincrona', 'esperar', 'hilo', 'yo', 'verdadero', 'falso', 'nulo', 'no'
  ]);
  const TIPOS = new Set(['entero', 'decimal', 'texto', 'logico', 'lista', 'diccionario']);

  function escaparHTML(s) {
    return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  }

  function envolver(clase, s) {
    return `<span class="${clase}">${escaparHTML(s)}</span>`;
  }

  const PATRON = /(\/\/[^\n]*)|("(?:[^"\\\n]|\\.)*"?|'(?:[^'\\\n]|\\.)*'?)|(\b\d+(?:\.\d+)?\b)|([A-Za-zÁÉÍÓÚÜÑáéíóúüñ_][\wÁÉÍÓÚÜÑáéíóúüñ]*)/g;

  function resaltarAlma(codigo) {
    let salida = '';
    let ultimo = 0;
    PATRON.lastIndex = 0;
    for (let m; (m = PATRON.exec(codigo)) !== null;) {
      salida += escaparHTML(codigo.slice(ultimo, m.index));
      const [texto, comentario, cadena, numero, palabra] = m;
      if (comentario) salida += envolver('comm', comentario);
      else if (cadena) salida += envolver('str', cadena);
      else if (numero) salida += envolver('num', numero);
      else if (PALABRAS_CLAVE.has(palabra)) salida += envolver('kw', palabra);
      else if (TIPOS.has(palabra) && codigo[m.index + palabra.length] !== '(') salida += envolver('typ', palabra);
      else if (codigo[m.index + palabra.length] === '(') salida += envolver('fn', palabra);
      else salida += escaparHTML(texto);
      ultimo = m.index + texto.length;
    }
    return salida + escaparHTML(codigo.slice(ultimo));
  }

  global.resaltarAlma = resaltarAlma;
})(typeof window !== 'undefined' ? window : globalThis);
