# 08 — Códigos de error

Cada diagnóstico de Alma lleva un código estable (`E` + 4 dígitos). El mensaje puede mejorar con el tiempo; el código no cambia, así que una app de aprendizaje puede mostrar pistas por código.

Formato en la CLI: `archivo:línea:col: error de sintaxis [E0101]: mensaje` (igual para `error semántico`, `error de ejecución` y `error de módulos`), seguido del fragmento de código con `^`. `alma explicar E0101` imprime código, título y pista; `alma explicar` sin argumento lista todos. El motor embebible añade `"codigo":"E0301"` al JSON (`null` si todo va bien).

| Grupo | Rango | Origen |
|---|---|---|
| Léxico y sintaxis | E01xx | `lexico/`, `sintaxis/parser.zig` |
| Semántica | E02xx | `semantica/analizador.zig` |
| Ejecución | E03xx | `ejecucion/interprete.zig`, `ejecucion/stdlib/*` |
| Límites | E04xx | pasos, memoria, pila, anidamiento |
| Módulos e importación | E05xx | `modulos.zig`, `importar` |

Notas: el analizador (E02xx) se ejecuta antes que el intérprete, tanto en la CLI como en el motor embebible, así que un nombre no definido sale como E0210; E0301 solo aparece si el analizador no lo detecta antes (por ejemplo, un nombre creado dentro de una rama que no se ejecutó).


## E01xx — Léxico y sintaxis

| Código | Título | Pista | Ejemplo mínimo |
|---|---|---|---|
| E0101 | Falta o sobra un símbolo | El programa tiene un símbolo en un lugar donde no corresponde, o falta uno (un paréntesis, un `fin`, un salto de línea). Revisa que cada `(` tenga su `)` y cada bloque cierre con `fin`. | <pre>x = (1 + 2</pre> |
| E0102 | Expresión inesperada | En ese punto se esperaba un valor (un número, un texto, un nombre...) y apareció otra cosa. Revisa que no falte un valor después de un operador o del signo `=`. | <pre>x = *</pre> |
| E0103 | Texto sin cerrar | Empezaste un texto con comillas pero no lo cerraste. Agrega la comilla `"` final en la misma línea. | <pre>x = "hola</pre> |
| E0104 | Secuencia de escape desconocida | Dentro de un texto usaste una barra invertida seguida de una letra que Alma no conoce. Solo valen \n, \t, \r, \0, \\ y \". | <pre>x = "a\qb"</pre> |
| E0105 | Carácter no válido | Hay un carácter que Alma no entiende en el código. Bórralo o, si querías escribir texto, ponlo entre comillas. | <pre>x = @</pre> |
| E0106 | Anotación de tipo mal colocada | Solo puedes poner `: tipo` después del nombre de una variable, por ejemplo `edad: entero = 10`. Otras expresiones no admiten tipo. | <pre>f(1): entero = 2</pre> |
| E0107 | Uso incorrecto de exportar | `exportar` solo se puede poner antes de `fijo`, `funcion`, `estructura` o `modelo`, para compartirlos con otros archivos. | <pre>exportar imprimir(1)</pre> |

## E02xx — Semántica

| Código | Título | Pista | Ejemplo mínimo |
|---|---|---|---|
| E0201 | Nombre repetido | Ya existe algo con ese nombre en el mismo lugar. Elige un nombre distinto o reutiliza el que ya creaste. | <pre>funcion f()<br>    retornar 1<br>fin<br>funcion f()<br>    retornar 2<br>fin</pre> |
| E0202 | Parámetro o campo repetido | Dos parámetros de una función, o dos campos de una estructura, tienen el mismo nombre. Cada uno debe llamarse distinto. | <pre>funcion f(a, a)<br>    retornar a<br>fin</pre> |
| E0203 | No se puede cambiar una constante | Lo declaraste con `fijo`, así que su valor no cambia nunca. Si necesitas cambiarlo, decláralo sin `fijo`. | <pre>fijo x = 1<br>x = 2</pre> |
| E0204 | Nombre importado protegido | Un nombre que trajiste con `importar` no se puede redefinir ni reasignar en tu archivo. Usa otro nombre para tu variable. | `importar f desde "a"` seguido de `f = 1` en el mismo archivo. |
| E0205 | El tipo no coincide con la variable | Dijiste que la variable guarda un tipo (por ejemplo `entero`) pero le asignas un valor de otro tipo. Cambia el valor o el tipo declarado. | <pre>x: entero = "hola"</pre> |
| E0206 | La función devuelve otro tipo | La función promete devolver un tipo con `->`, pero `retornar` entrega un valor de otro tipo. Haz que coincidan. | <pre>funcion f() -&gt; entero<br>    retornar "a"<br>fin</pre> |
| E0207 | Retornar fuera de una función | `retornar` solo tiene sentido dentro de una función. Mueve ese código dentro de una `funcion` o quítalo. | <pre>retornar 1</pre> |
| E0208 | Romper o continuar fuera de un bucle | `romper` y `continuar` solo funcionan dentro de `mientras` o `para`. Colócalos dentro de un bucle. | <pre>romper</pre> |
| E0209 | Número entero demasiado grande | Un entero de Alma llega hasta 9223372036854775807. Usa un número más chico o escríbelo con decimales (por ejemplo 1.0e20). | <pre>x = 99999999999999999999</pre> |
| E0210 | Nombre no definido | Usaste un nombre que no existe todavía. Revisa que esté bien escrito y que lo hayas creado antes de usarlo. | <pre>imprimir(y)</pre> |
| E0211 | Cantidad de argumentos incorrecta | Llamaste a una función (o creaste una estructura) con más o menos valores de los que pide. Mira cuántos parámetros declara. | <pre>funcion f(a)<br>    retornar a<br>fin<br>f(1, 2)</pre> |
| E0212 | Tipo de argumento incorrecto | A la función le pasas un valor de un tipo distinto al que declaró en ese parámetro. Pasa un valor del tipo correcto. | <pre>funcion f(a: entero)<br>    retornar a<br>fin<br>f("x")</pre> |
| E0213 | La condición debe ser verdadero o falso | Después de `si` o `mientras` va una condición que da verdadero o falso, por ejemplo `x > 3`. Un número o un texto no sirve. | <pre>si 1<br>    imprimir(1)<br>fin</pre> |
| E0214 | Operación con tipos que no combinan | Intentaste operar valores de tipos incompatibles, como sumar un número y un texto. Convierte uno con `texto(...)` o usa el mismo tipo en ambos lados. | <pre>x = 1 + "a"</pre> |

## E03xx — Ejecución

| Código | Título | Pista | Ejemplo mínimo |
|---|---|---|---|
| E0300 | Error de ejecución | El programa falló mientras se ejecutaba. Lee el mensaje: dice qué operación no pudo hacerse. | Código genérico, para errores que todavía no tienen uno propio. |
| E0301 | Variable no definida | Usaste un nombre que no existe en este punto del programa. Revisa la ortografía y que lo hayas creado antes. | <pre>imprimir(y)</pre> |
| E0302 | División por cero | No se puede dividir (ni sacar el resto) entre cero. Comprueba con un `si` que el divisor no sea 0. | <pre>imprimir(1 / 0)</pre> |
| E0303 | Número fuera de rango | El resultado no cabe en un entero de Alma (hasta 9223372036854775807). Trabaja con números más pequeños o con decimales. | <pre>imprimir(9223372036854775807 + 1)</pre> |
| E0304 | Posición fuera de la lista | Pediste una posición que no existe. Las posiciones empiezan en 0 y la última es `longitud(lista) - 1`. | <pre>l = [1]<br>imprimir(l[5])</pre> |
| E0305 | Clave no encontrada | El diccionario no tiene esa clave. Pregunta antes con `tiene(diccionario, clave)` o revisa cómo la escribiste. | <pre>d = {"a": 1}<br>imprimir(d["b"])</pre> |
| E0306 | Operación no válida para este valor | Esa operación no se puede hacer con este tipo de valor, por ejemplo restar textos o negar una lista. Revisa de qué tipo es cada valor. | <pre>imprimir(-"a")</pre> |
| E0307 | La condición no es verdadero o falso | La condición de `si` o `mientras` tiene que dar verdadero o falso. Compara con `==`, `>`, `<`... en vez de usar el valor solo. | <pre>si 1<br>    imprimir(1)<br>fin</pre> |
| E0308 | Cantidad de argumentos incorrecta | Llamaste a algo con más o menos valores de los que espera. Revisa cuántos parámetros tiene la función o la estructura. | <pre>funcion f(a)<br>    retornar a<br>fin<br>f(1, 2)</pre> |
| E0309 | Tipo de argumento incorrecto | La función recibió un valor de un tipo que no puede usar, por ejemplo un número donde esperaba una lista o un texto. Revisa qué tipo pide. | <pre>imprimir(longitud(5))</pre> |
| E0310 | Campo o método inexistente | El valor no tiene ese campo, método o miembro. Revisa cómo lo escribiste y qué campos declaraste en la estructura o modelo. | <pre>estructura P<br>    x: entero<br>fin<br>p = P(1)<br>imprimir(p.z)</pre> |
| E0311 | Asignación no permitida | No se puede asignar a eso. Solo se asigna a variables, a posiciones de listas o diccionarios y a campos de instancias. | <pre>x = 5<br>x[0] = 1</pre> |
| E0312 | El valor no se puede llamar | Pusiste paréntesis después de algo que no es una función. Quita los paréntesis o llama a una función de verdad. | <pre>x = 5<br>x()</pre> |
| E0313 | No se puede recorrer ese valor | `para` recorre listas y diccionarios. Si quieres repetir un número de veces usa `rango(n)`. | <pre>para i en 5<br>    imprimir(i)<br>fin</pre> |
| E0314 | Error lanzado por el programa | El propio programa (o una librería) usó `lanzar` para avisar de un problema. Puedes atraparlo con `intentar` y `capturar`. | <pre>lanzar error("algo falló")</pre> |
| E0315 | JSON inválido | El texto no tiene formato JSON correcto, o el valor no se puede convertir a JSON. Revisa llaves, comillas y comas. | <pre>importar json<br>json.analizar("{")</pre> |
| E0316 | Problema con un archivo | No se pudo leer o escribir el archivo: tal vez no existe, no tienes permiso o este entorno no permite archivos. Revisa la ruta. | <pre>importar sistema<br>sistema.leer_archivo("no-existe.txt")</pre> |
| E0317 | Error de base de datos | La base de datos rechazó la operación. Revisa la ruta, la conexión (que no esté cerrada) y que el SQL esté bien escrito. | <pre>importar bd<br>bd.cerrar(5)</pre> |
| E0318 | No se pudo escribir la salida | El programa no logró mostrar el resultado en pantalla. Suele ser un problema del entorno, no de tu código. | Solo ocurre si el destino de la salida falla (por ejemplo, una terminal cerrada). |
| E0319 | Valor fuera de rango permitido | El valor está fuera de lo que acepta la función. Por ejemplo, `sistema.salir` solo admite códigos de 0 a 255. | <pre>importar sistema<br>sistema.salir(300)</pre> |
| E0320 | Error de red | La petición no se completó: no hay conexión, el servidor no respondió a tiempo (30 s) o la respuesta era demasiado grande. Revisa la dirección y tu conexión. | `red.obtener("http://servidor-que-no-existe.invalid")`. |

## E04xx — Límites

| Código | Título | Pista | Ejemplo mínimo |
|---|---|---|---|
| E0401 | Código demasiado anidado | Tienes demasiados niveles de paréntesis, listas o bloques dentro de otros (el máximo es 64). Divide la expresión en pasos más pequeños. | Una expresión con más de 64 niveles de paréntesis, por ejemplo `x = ((((...1...))))`. |
| E0402 | Se superó el límite de pasos | El programa hizo demasiados pasos sin terminar: casi seguro hay un bucle infinito. Revisa que la condición de `mientras` llegue a ser falsa. | <pre>mientras verdadero<br>    x = 1<br>fin</pre> |
| E0403 | Se superó el límite de memoria | El programa intentó guardar más datos de los permitidos. Revisa que las listas y textos no crezcan sin parar. | <pre>l = []<br>mientras verdadero<br>    agregar(l, "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" + "yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy")<br>fin</pre> |
| E0404 | Desbordamiento de pila | Una función se llamó a sí misma demasiadas veces sin parar. Agrega un caso base: una condición que haga `retornar` sin volver a llamarse. | <pre>funcion f(n)<br>    retornar f(n + 1)<br>fin<br>f(1)</pre> |
| E0405 | Estructura demasiado anidada | El valor contiene tantos niveles dentro de sí mismo que no se puede mostrar. Seguramente una lista se contiene a sí misma. | <pre>l = []<br>agregar(l, l)<br>imprimir(l)</pre> |

## E05xx — Módulos e importación

| Código | Título | Pista | Ejemplo mínimo |
|---|---|---|---|
| E0501 | Ciclo de importación | Dos archivos se importan entre sí, directa o indirectamente. Mueve lo que comparten a un tercer archivo que ambos importen. | a.alma hace `importar f desde "b"` y b.alma hace `importar g desde "a"`. |
| E0502 | Símbolo no exportado | Pediste algo a otro archivo que no lo ofrece. En ese archivo, escribe `exportar` antes de la función, `fijo`, estructura o modelo que quieres compartir. | mates.alma declara `funcion auxiliar()` sin `exportar` y otro archivo hace `importar auxiliar desde "mates"`. |
| E0503 | Conflicto de nombre importado | El nombre que importas ya existe en tu archivo, o lo importaste dos veces desde sitios distintos. Renombra uno de los dos. | El archivo declara `funcion a()` y también hace `importar a desde "a"`. |
| E0504 | Sentencia no permitida en un módulo | Un archivo que se importa solo puede declarar funciones, estructuras, modelos y valores `fijo`. El código suelto va en el archivo principal. | Un módulo importado contiene una línea suelta como `imprimir(1)` o una variable sin `fijo`. |
| E0505 | Nombre repetido en un módulo | El módulo declara dos veces el mismo nombre. Cada nombre de nivel superior debe ser único dentro del archivo. | Un módulo declara `funcion f()` dos veces. |
| E0506 | Importar fuera del nivel superior | `importar` va al principio del archivo, fuera de funciones y bloques. Mueve esa línea hacia arriba. | Un `importar` escrito dentro de una función o de otro bloque. |
| E0507 | No se pudo cargar el archivo | Alma no encontró o no pudo leer el archivo. Revisa que la ruta exista, que esté bien escrita y que tengas permiso de lectura. | `alma ejecutar no-existe.alma`, o un `importar x desde "no-existe"`. |
| E0508 | Módulo estándar inexistente | No existe ese módulo de la librería estándar. Los disponibles son: matematicas, cadena, sistema, json, red y bd. | <pre>importar fisica</pre> |
| E0509 | Módulo no disponible en este entorno | Ese módulo necesita acceso al sistema (archivos, red o base de datos) y este entorno, como el navegador, no lo permite. | `importar sistema`, `importar red` o `importar bd` en el motor embebido sin sistema operativo. |
