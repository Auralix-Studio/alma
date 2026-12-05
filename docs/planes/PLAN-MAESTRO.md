# Plan maestro: lenguaje, web y app de aprendizaje

Fecha: 2026-12-04. Estado: **plan, nada ejecutado**; revisado con una segunda opinión (Gemini 4 Neon). Une tres frentes que hoy se
pisan: el lenguaje (`compilador/`), la web (`sitio/`) y la app de aprendizaje
(`APP-APRENDIZAJE.md`, que este plan actualiza en dos decisiones: motor único y Flutter).

## Diagnóstico (resumen)

**Lenguaje.** Intérprete Zig 0.16 sólido (≈131 pruebas, 34 diferenciales, CI en 3 SO),
pero `ejecucion/interprete.zig` tiene 3 065 líneas y mezcla evaluador, GC,
stdlib (json, red, SQLite) y 62 pruebas. La semántica existe tres veces
(intérprete, IR→C, PE x64) y los backends solo cubren escalares. Diagnósticos sin
fragmento ni sugerencias, 114 `fallar(` con textos sueltos. Tipos débiles (colecciones
sin tipo de elemento, sin `enum` ni `coincidir`). Variables buscadas por nombre.
Tres decisiones semánticas abiertas (I11, I14, N7). Ejemplos no verificados en CI.

**Web.** SPA de un solo `index.html` (956 líneas) con **cuatro `<main>`**, vistas sin URL,
intro animada, hero con 3 CTA + instalador + canvas, dos secciones que repiten la
cadena de compilación, matriz de capacidades y 5 minijuegos con XP en la barra.
≈150 KB de JS propio sin `defer` + GSAP; la portada carga juegos e intérprete.
El playground usa un **intérprete JS escrito a mano** que puede divergir del real.
Sin og/canonical/sitemap. `.claude/launch.json` roto.

**App.** Plan escrito, nada implementado. El ecosistema Auralix ya es Flutter
(Flux, MediaKeep, Nexo), así que la app se hace en Flutter, no en TypeScript.

## Principio rector: un solo motor

El intérprete Zig se compila a dos destinos desde el mismo código:

- `alma.wasm`: playground web y app Flutter Web.
- `libalma` (C ABI, `.so`/`.dll`): app Flutter Android/Windows vía `dart:ffi`.

API común JSON: `ejecutar(codigo, opciones) → {salida, errores[{codigo,linea,col,msg,pista}], pasos, traza?}`
con presupuesto de pasos/memoria y sin `red`/`sistema`/`bd` en modo sandbox.
Así desaparece `sitio/js/interprete-alma.js` y la web, la app y la CLI no pueden divergir.

## Fase 0: orden y limpieza (1 semana)

| Tarea | Detalle |
|---|---|
| Mover la web | `sitio/` → `Webs/alma/` como repo propio (`Auralix-Studio/alma-web`), igual que aurix/flux. Copiar `pages.yml` de aurix con `npm test`. Borrar `paginas.yml` y `ci-sitio.yml` del repo del lenguaje. `generar-cadena.mjs` se queda en la web (`npm run cadena -- <ruta/a/alma>`). **Hecho 2026-12-04:** extraído con historial (`git subtree split`) a `Webs/alma`, sin PNG duplicados; falta crear el repo remoto y activar Pages. |
| Higiene | Quitar `sitio/assets/marca/png` duplicado (generar desde `marca/`). `docs/tesis/` (tesis del lenguaje) movida fuera del repo a `CodeX/Tesis-Alma-Lenguaje`; es distinta de `CodeX/Tesis-Alma` (tesis del sitio). Archivar `docs/informes/ESTADO-DEL-PROYECTO.md`. Alinear README (backend propio, nº de pruebas) y la cabecera del analizador. Arreglar `launch.json`. |
| **Spike del motor (2–3 días, lo primero)** | Validar el mayor riesgo antes de refactorizar: un stub Zig 0.16 a `wasm32-freestanding` y `libalma.so` para Android (arm64-v8a, armeabi-v7a, x86_64, páginas de 16 KB para Android 15+) llamado desde `dart:ffi` en un `Isolate`, con `alma_free` para el JSON devuelto. Hoy `build.zig` fuerza `link_libc` + `sqlite3.c` y el intérprete hace `@cImport("sqlite3.h")`: eso no puede entrar en el motor embebido. |
| CI de ejemplos | Cada `ejemplos/**/*.alma` con `.salida` esperada, ejecutado en CI. Retirar o aislar `descargador-tiktok`. Portar los `.ps1` de pruebas a `zig build` para que corran en Linux. |

## Fase 1: lenguaje, base sana (3–4 semanas)

1. **Partir el intérprete en un núcleo puro:** el evaluador no importa libc, SQLite, `std.Io`, `std.http` ni llama a `std.process.exit` (hoy `sisSalir` lo hace y mataría la app anfitriona). La E/S entra por una interfaz que solo la CLI implementa; WASM y `libalma` compilan solo el núcleo. Archivos: `eval.zig`, `gc.zig`, `stdlib/{matematicas,cadena,sistema,json,red,bd}.zig`, `pruebas_interprete.zig`. Sin cambios de comportamiento: los diferenciales deben pasar idénticos. Igual con `codegen_pe.zig` (`x64_emit` / `pe_writer`) y `main.zig` (CLI / ayuda).
2. **Errores con código:** catálogo `E0001…` en un solo archivo; formato con línea, columna, fragmento subrayado y «¿quisiste decir…?» (distancia de edición sobre nombres en ámbito). Pruebas snapshot de errores. Es la base de las pistas de la app.
3. **Cerrar I11, I14, N7** y fijarlos con diferenciales.
4. **Presupuesto de pasos y memoria** + modo sandbox (sin red/archivos/BD).
5. **Destinos `wasm32-wasi`/freestanding y biblioteca C** (`zig build wasm`, `zig build lib`) con la API JSON y traza de ejecución opcional (eventos: asignación, llamada, retorno) para el «modo depurador».
6. Robustez: fuzzing de lexer/parser (`std.testing.fuzz`), timeouts en `red`, semilla de `aleatorio` inyectada por el anfitrión (hoy sale de `@intFromPtr`, predecible en WASM).

**Orden dentro de la fase:** 1 (núcleo puro) → 4 + 5 (sandbox y destinos, ABI alloc/free) → 2 (errores) → 3 → 6. Así el motor único se valida pronto y los errores no lo bloquean.

## Fase 2: web nueva (2 semanas, en paralelo con Fase 1 a partir del punto 5)

Multipágina con URLs reales, un `<main>` por página, JS con `defer` solo donde se usa,
fuentes propias, og/canonical/sitemap.

| Página | Contenido |
|---|---|
| `index.html` | Título, una frase, CTA «Instalar» y «Probar», un ejemplo corto (estructura vs modelo), 3–4 características, enlaces. Sin intro, sin canvas, sin XP. |
| `instalar.html` | Instalador por SO + releases. |
| `playground.html` | Editor + `alma.wasm` en un Web Worker cancelable. |
| `docs/` | Primeros pasos, Lenguaje, Memoria, Errores y concurrencia, Biblioteca estándar, Referencia (EBNF, catálogo de errores), Compilador. |
| `como-funciona.html` | La cadena de compilación animada (GSAP se queda aquí, no en la portada). |
| `aprende.html` | Presentación y descarga de la app (sustituye al Laboratorio). |
| Pie | Cambios, licencia, privacidad, GitHub. |

Criterio: Lighthouse ≥ 95 en rendimiento y accesibilidad en la portada; portada < 60 KB de JS.

## Fase 3: app «Aprende Alma» (Flutter)

Repo nuevo `aprende-alma-code` + público `aprende-alma`, mismo flujo de versionado y
release que Flux/MediaKeep (`pro.aurx.aprendealma`). Cursos en `cursos/` del repo del
lenguaje, validados en CI contra el intérprete (cada solución pasa, cada ejercicio
compila con la versión mínima declarada).

**Ejercicios:** completar hueco, ordenar líneas (con distractores), opción múltiple,
predecir la salida, encontrar el error, escribir código con pruebas, mini proyecto.
**Cada lección:** 2–3 pantallas de explicación + 6–10 ejercicios + 1 repaso.

**Mecánicas propias** (sin copiar marcas ni arte de otras apps):
- Energía que se gasta al fallar y se recupera **repasando** (nunca bloquea aprender).
- Racha que también cuenta el repaso.
- Repaso espaciado 1-3-7-14 días por concepto.
- Modo depurador: ejecución paso a paso con la traza del motor.
- Pistas por código de error (Fase 1.2), en lenguaje de principiante.
- Los 5 minijuegos actuales de la web (memoria, cazabugs, laberinto, TDD, CPU) se rehacen como unidades de juego dentro de la app.

**Entregas:**
| Hito | Contenido | Criterio |
|---|---|---|
| 3a MVP | Unidades 1–5 (imprimir y variables, decisiones, repetición, funciones, listas), 5 tipos de ejercicio, progreso local, offline | Ejercicio ejecutado < 100 ms p95 en Android gama media; prueba con 10–20 principiantes |
| 3b Retención | XP, racha, energía, repaso espaciado, logros, unidades 6–9 (diccionarios, estructura vs modelo, errores) | Medir finalización lección 1→5 |
| 3c Ampliación | Windows y web, proyectos guiados, certificado, sincronización opcional | Según datos |

## Orden y dependencias

```
F0 spike + limpieza ──► F1.1 núcleo puro ──► F1.4/1.5 sandbox + wasm/lib ──┬─► F2 playground
                                                                          ├─► F3a app MVP
                                                                          └─► F1.2 errores ─► pistas F3b
F2 (portada, docs, SEO) puede empezar tras F0. La web se muda a Webs/alma cuando
esté decidido cómo se publica `alma.wasm` (adjunto en cada release del lenguaje).
Mejoras de tipos (listas tipadas, enum, coincidir) y backends D2a→D2g: después de F3a.
```

## Reparto de trabajo con IA

- Claude (cabeza): diseño, integración, revisión de cada PR.
- Subagentes Sonnet: partición del intérprete y migración web (archivos disjuntos, worktrees).
- Subagentes Haiku: inventarios, contenido de lecciones en borrador, verificación de enlaces.
- Antigravity (Gemini 4 Neon/Hydrogen XHigh): segunda opinión de diseño y maquetación de la web.
- Codex: solo revisión final de la API del motor (cuota limitada).

## Decisiones tomadas (2026-12-04)

1. **Web:** repo propio `Auralix-Studio/alma-web`, carpeta local `Webs/alma`.
2. **App:** Flutter (Android primero; Windows y web después).
3. **Modelo:** gratuito con anuncios + membresía «Pro» opcional (como Mimo).
   - Clasificación de contenido «Apto para todo público» (IARC) y **público objetivo 13+** en Play Console:
     son cosas distintas; así no aplica el programa de familias y se pueden usar anuncios y suscripción.
   - Gratis: todas las lecciones, con banner fuera de la lección y anuncio con recompensa opcional
     (recuperar energía). Nunca anuncios en mitad de un ejercicio.
   - Pro (Google Play Billing, mensual/anual): sin anuncios, energía ilimitada, práctica extra,
     certificados, cursos sin conexión. Aprender nunca queda detrás del pago.
   - Requiere: perfil de pagos de comerciante en Play Console (verificar requisitos para Perú sin RUC),
     cuenta AdMob, consentimiento UMP, política de privacidad.
4. **Semántica, como en los lenguajes mayoritarios:**
   - I11: `==` compara por valor en `texto`, números, `lista`, `diccionario` y `estructura`
     (como Python, Swift o Kotlin); en `modelo` compara identidad (como Java, C# o Python sin `__eq__`).
   - I14: `x[i] = v` se evalúa de izquierda a derecha: `x`, después `i`, después `v` (como Java, C# o JS).
   - N7: un escape desconocido (`"\q"`) es error léxico (como Java, C#, Rust o Swift).
   - Añadido: `importar` de un módulo inexistente debe ser error (hoy se ignora en silencio, también en la CLI).
   - Añadido: `imprimir(1.0)` muestra `1`; el README promete `1.0`. Python, Java y Kotlin muestran `1.0`:
     el `decimal` debe conservar el `.0`.
5. **App:** nombre «Aprende Alma»; identificador `pro.aurx.aprendealma` (`pro.aurx.alma` ya lo usa
   la app privada). Prefijo `pro.aurx.` porque no se dispone del dominio auralix.com.

## Avance (2026-12-05)

| Tarea | Estado |
|---|---|
| Fase 0 completa (motor, ejemplos en CI, web en `Auralix-Studio/alma-web`, higiene) | Hecho (PR #5) |
| F1.1 intérprete partido: `valores.zig`, `stdlib/*`, `pruebas_interprete.zig` | Hecho (PR #6) |
| F1.2 diagnósticos: fragmento con `^`, «¿quisiste decir…?», códigos E01xx–E05xx y `alma explicar` | Hecho; falta posición por expresión en el analizador |
| F1.3 decisiones I11, I14, N7, `importar` inexistente, formato `.0` | Hecho (cambio incompatible → v0.2.0) |
| F1.4 presupuesto de pasos y memoria (`LimiteExcedido`, no atrapable) | Hecho |
| F1.5 `zig build motor` en CI; release publica `alma-motor.wasm` y `alma-motor-android.zip` | Hecho |
| F1.6 fuzzing (`zig build fuzz`), plazo de red de 30 s (E0320), semilla de `aleatorio` | Hecho |
| El motor pasa por el analizador antes de ejecutar (igual que la CLI) | Hecho |
| F2 web multipágina con el motor wasm en un Web Worker | Hecho, publicada en `alma-web` |
| F3a app Flutter «Aprende Alma» (`pro.aurx.aprendealma`): 5 unidades, 160 ejercicios validados con el motor | Hecho en `Auralix-Studio/aprende-alma-code`; falta probar en Android real |

## Resultado del spike del motor (2026-12-04)

Hecho en `compilador/src/motor.zig` (ABI C: `alma_reservar`, `alma_ejecutar` → JSON, `alma_liberar`).
El intérprete excluye `sistema`, `red` y `bd` cuando se compila sin libc (`con_so` en `interprete.zig`)
y en ese caso importarlos da «el módulo 'x' no está disponible en este entorno».

| Destino | Comando | Resultado |
|---|---|---|
| `alma.wasm` | `zig build-exe src/motor.zig -target wasm32-freestanding -fno-entry -rdynamic -O ReleaseSmall` | 177 KB; hola mundo 2 ms, bucle de 100 000 iteraciones 34 ms en Node; 300 ejecuciones sin crecer la memoria |
| `libalma.so` Android | `zig build-lib -dynamic … -target {aarch64-linux-android, arm-linux-androideabi, x86_64-linux-android} -z max-page-size=16384` | 161–178 KB por ABI, segmentos alineados a 16 KB, **sin NDK** |
| `alma.dll` + Dart | `dart:ffi` dentro de `Isolate.run` | 25 ms incluido el arranque del isolate |

`zig build test` sigue pasando. Pendiente para la fase 1: probar en un Android real,
añadir `zig build motor` a `build.zig` y al CI, presupuesto de pasos (hoy un bucle infinito no termina),
y posiciones en el error de `importar`.
