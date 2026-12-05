# Alma — Librería Estándar

> **Documento:** `05-libreria-estandar.md`
> **Componente:** Runtime · Módulos de la librería estándar
> **Estado:** Borrador de trabajo `v0.1`
> **Fuente de verdad para:** `compilador/src/ejecucion/interprete.zig`

Los módulos se traen con `importar <nombre>` (sin `desde`) y se usan con notación de punto:

```alma
importar matematicas
imprimir(matematicas.raiz(2.0))   // 1.4142135623730951
```

Si el nombre no es un módulo estándar, `importar` falla en ejecución: `no existe el módulo 'x' (estándar: matematicas, cadena, sistema, json, red, bd)`.

## Funciones globales (siempre disponibles, sin importar)
`imprimir`, `texto(v)` (a texto), `longitud(x)`, `rango(n)`/`rango(a,b)`, `agregar(lista, v)`,
`claves(dicc)`, `tiene(dicc, clave)`, `error(mensaje)`.

## `matematicas`
| Miembro | Descripción |
|---|---|
| `PI`, `E` | constantes |
| `raiz(x)` | raíz cuadrada |
| `potencia(base, exp)` | potencia |
| `absoluto(x)` | valor absoluto (conserva entero/decimal); `absoluto` del mínimo i64 desborda |
| `piso(x)`, `techo(x)`, `redondear(x)` | → entero; NaN, infinito o fuera de i64 es un error capturable |
| `minimo(a, b)`, `maximo(a, b)` | menor / mayor |
| `aleatorio()` | decimal en [0, 1) |

## `cadena` (operaciones de texto)
| Miembro | Descripción |
|---|---|
| `dividir(texto, sep)` | → lista de texto |
| `unir(lista, sep)` | lista de texto → texto |
| `reemplazar(texto, viejo, nuevo)` | reemplaza todas las ocurrencias |
| `mayusculas(texto)`, `minusculas(texto)` | (ASCII) |
| `contiene(texto, sub)` | → logico |
| `recortar(texto)` | quita espacios de los extremos |
| `empieza_con(texto, pre)`, `termina_con(texto, suf)` | → logico |

## `sistema` (entrada/salida)
| Miembro | Descripción |
|---|---|
| `leer_archivo(ruta)` | → texto con el contenido |
| `escribir_archivo(ruta, contenido)` | escribe el archivo |
| `existe(ruta)` | → logico |
| `salir()` / `salir(codigo)` | termina el programa; `codigo` entero entre 0 y 255 |

Las rutas son relativas al directorio de trabajo. Requiere E/S (disponible en `alma ejecutar`).
`leer_archivo` rechaza archivos mayores que el tope de lectura (100 MB por defecto,
`alma ejecutar archivo.alma --limite-lectura=BYTES`). `escribir_archivo` no tiene
sandbox: puede escribir cualquier ruta accesible para el usuario.

## `json`
| Miembro | Descripción |
|---|---|
| `analizar(texto)` | JSON → valor Alma (diccionario/lista/número/texto/logico/nulo) |
| `serializar(valor)` | valor Alma → texto JSON |

`analizar` admite hasta 64 contenedores abiertos, contando conjuntamente objetos
y arreglos. Los escalares no suman profundidad. Entrar en el contenedor 65
produce el error capturable `JSON inválido: límite de anidamiento excedido`.
El contador se restaura al salir, también en errores. `serializar` (y `imprimir`/
`texto`) rechazan más de 64 niveles de anidamiento, lo que también cubre ciclos
(`agregar(l, l)`), con un error capturable.

`analizar` admite los escapes `\"`, `\\`, `\/`, `\b`, `\f`, `\n`, `\r`, `\t` y `\uXXXX` (con pares
sustitutos, convertidos a UTF-8); otro escape es `JSON inválido`. Un número sin
punto ni exponente se lee como entero si cabe en i64 (`-0` se lee como decimal
para conservar su signo). `serializar` escapa los bytes de control como `\u00XX`,
escribe los decimales con el formato canónico de
[la propuesta numérica](../propuestas/PROPUESTA-NUMEROS.md), por ejemplo `1.0` y `-0.0`, y rechaza `nan`/`inf`.

## `red` (cliente HTTP/HTTPS)
| Miembro | Descripción |
|---|---|
| `obtener(url)` / `obtener(url, cabeceras)` | GET; devuelve `{estado, ok, cuerpo}` |
| `publicar(url, cuerpo)` / `publicar(url, cuerpo, cabeceras)` | POST; devuelve `{estado, ok, cuerpo}` |

`cabeceras` es un diccionario `nombre → valor` (p. ej. `{"Content-Type": "…", "User-Agent": "…"}`).
Sin cabeceras, `publicar` usa `content-type: application/json`.

La respuesta es un diccionario: `estado` (entero, p.ej. 200), `ok` (logico, 2xx),
`cuerpo` (texto). Soporta HTTPS con verificación de certificados del sistema. Combina bien
con `json.analizar(respuesta["cuerpo"])`.

Límites: el cuerpo de la respuesta se acota a 50 MB (`--limite-red=BYTES`); superarlo
es un error capturable. Nombres de cabecera vacíos o con `:`, y nombres o valores con
CR/LF, se rechazan (evita inyección de cabeceras). **No hay timeout** todavía: ver
[la propuesta de red](../propuestas/PROPUESTA-RED-TLS.md). `codificar_url(texto)` codifica todo
byte fuera de `A-Z a-z 0-9 - _ . ~` como `%XX`.

## `bd` (base de datos SQLite embebida)
El binario `alma` incluye el motor oficial de SQLite (amalgamación 3.54.1, dominio
público), compilado por `build.zig`. No hace falta instalar nada ni usar archivos puente:
el SQL se ejecuta en memoria desde el programa Alma.

| Miembro | Descripción |
|---|---|
| `abrir(ruta)` | Abre o crea el archivo de base de datos; devuelve un identificador de conexión (entero). `":memoria:"` crea una base temporal en memoria |
| `ejecutar(con, sql)` / `ejecutar(con, sql, parametros)` | Ejecuta una o varias sentencias (`CREATE`, `INSERT`, `UPDATE`, `DELETE`, `BEGIN`/`COMMIT`…); devuelve cuántas filas cambiaron |
| `consultar(con, sql)` / `consultar(con, sql, parametros)` | Ejecuta **una** sentencia y devuelve una lista de diccionarios `columna → valor` |
| `ultimo_id(con)` | `rowid` de la última fila insertada |
| `cerrar(con)` | Cierra la conexión; usarla después es un error |

**Parámetros.** Una lista vincula `?` por posición; un diccionario vincula `:nombre`
(también `@nombre` y `$nombre`). La cantidad debe coincidir con la sentencia. Los valores
nunca se concatenan dentro del SQL, lo que evita la inyección SQL. Solo se admiten
parámetros cuando `sql` contiene una sola sentencia.

**Tipos.** `entero` ↔ `INTEGER`, `decimal` ↔ `REAL`, `texto` ↔ `TEXT`, `nulo` ↔ `NULL`;
`logico` se guarda como 0/1. Un `BLOB` se lee como `texto` con sus bytes. Si dos columnas
del resultado tienen el mismo nombre, gana la última: en un `JOIN` conviene usar `AS`.

**Configuración del motor.** Claves foráneas activas por defecto
(`SQLITE_DEFAULT_FOREIGN_KEYS=1`), comillas dobles solo para identificadores
(`SQLITE_DQS=0`), funciones matemáticas habilitadas y sin carga de extensiones dinámicas.

**Errores.** Los errores de sintaxis, de restricciones (`NOT NULL`, `UNIQUE`, `FOREIGN KEY`)
y de uso son errores capturables con el mensaje de SQLite, por ejemplo
`bd: error al ejecutar: FOREIGN KEY constraint failed`.

Abrir un archivo requiere E/S (disponible en `alma ejecutar`), igual que `sistema`.
`bd` existe solo en el intérprete: `alma compilar` todavía no lo admite. Ejemplo completo:
[`bd.alma`](../../ejemplos/biblioteca-estandar/bd.alma).

```alma
importar bd

funcion principal()
    con = bd.abrir(":memoria:")
    bd.ejecutar(con, "CREATE TABLE viaje (modo TEXT, minutos REAL)")
    bd.ejecutar(con, "INSERT INTO viaje VALUES (?, ?)", ["combi", 32.5])
    para fila en bd.consultar(con, "SELECT modo, AVG(minutos) AS promedio FROM viaje GROUP BY modo")
        imprimir(fila["modo"] + ": " + texto(fila["promedio"]))
    fin
    bd.cerrar(con)
fin
```

## Representación de módulos
Un módulo importado es un valor de tipo *módulo*: un espacio de nombres con sus miembros
(funciones y constantes). `matematicas.raiz` resuelve el miembro `raiz`; llamarlo lo ejecuta.

## Presupuesto de ejecución
`alma ejecutar` acepta `--limite-pasos=N` y `--limite-memoria=BYTES`; sin ellos no hay tope. Al superarlo, el programa termina con error: `se superó el límite de N pasos; ¿hay un bucle infinito?` o `se superó el límite de memoria de N KB`. `intentar` no puede atrapar ese error.

El motor embebible (`compilador/src/motor.zig`, que compila a `alma.wasm` y `libalma`) siempre usa tope: 5 000 000 pasos y 64 MB por defecto. En él no existen los módulos `sistema`, `red` ni `bd`: usarlos da `el módulo 'x' no está disponible en este entorno`.

## Diferido
`tiempo`/`fecha`, argumentos de línea de comandos, variables de entorno, y más operaciones
de `sistema`; en `red`, timeout y otros métodos (PUT/DELETE). `cadena`
transforma mayúsculas/minúsculas solo en ASCII (Unicode completo pendiente).
