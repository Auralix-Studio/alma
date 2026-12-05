//! errores.zig — Códigos estables de diagnóstico (E01xx sintaxis, E02xx semántica,
//! E03xx ejecución, E04xx límites, E05xx módulos). Una app de aprendizaje puede mostrar
//! pistas por código sin depender del texto del mensaje, que puede cambiar.
//! Contrato: docs/especificacion/08-errores.md.
const std = @import("std");

/// The numeric value is the code without the `E` (E0301 = 301); the tag name is the code text.
pub const Codigo = enum(u16) {
    E0101 = 101,
    E0102 = 102,
    E0103 = 103,
    E0104 = 104,
    E0105 = 105,
    E0106 = 106,
    E0107 = 107,
    E0201 = 201,
    E0202 = 202,
    E0203 = 203,
    E0204 = 204,
    E0205 = 205,
    E0206 = 206,
    E0207 = 207,
    E0208 = 208,
    E0209 = 209,
    E0210 = 210,
    E0211 = 211,
    E0212 = 212,
    E0213 = 213,
    E0214 = 214,
    E0300 = 300,
    E0301 = 301,
    E0302 = 302,
    E0303 = 303,
    E0304 = 304,
    E0305 = 305,
    E0306 = 306,
    E0307 = 307,
    E0308 = 308,
    E0309 = 309,
    E0310 = 310,
    E0311 = 311,
    E0312 = 312,
    E0313 = 313,
    E0314 = 314,
    E0315 = 315,
    E0316 = 316,
    E0317 = 317,
    E0318 = 318,
    E0319 = 319,
    E0320 = 320,
    E0401 = 401,
    E0402 = 402,
    E0403 = 403,
    E0404 = 404,
    E0405 = 405,
    E0501 = 501,
    E0502 = 502,
    E0503 = 503,
    E0504 = 504,
    E0505 = 505,
    E0506 = 506,
    E0507 = 507,
    E0508 = 508,
    E0509 = 509,

    pub const Grupo = enum { sintaxis, semantica, ejecucion, limites, modulos };

    /// Code as shown to users, e.g. "E0301".
    pub fn texto(c: Codigo) []const u8 {
        return @tagName(c);
    }

    pub fn grupo(c: Codigo) Grupo {
        return switch (@intFromEnum(c) / 100) {
            1 => .sintaxis,
            2 => .semantica,
            3 => .ejecucion,
            4 => .limites,
            else => .modulos,
        };
    }

    pub fn titulo(c: Codigo) []const u8 {
        return info(c).titulo;
    }

    pub fn pista(c: Codigo) []const u8 {
        return info(c).pista;
    }

    /// Minimal program that produces the code; empty when it needs several files or a
    /// special environment (then `nota` describes it).
    pub fn ejemplo(c: Codigo) []const u8 {
        return info(c).ejemplo;
    }

    pub fn nota(c: Codigo) []const u8 {
        return info(c).nota;
    }

    /// Parses "E0301" or "e301" (case-insensitive, leading zeros optional).
    pub fn desdeTexto(s: []const u8) ?Codigo {
        if (s.len < 2 or (s[0] != 'E' and s[0] != 'e')) return null;
        const n = std.fmt.parseInt(u16, s[1..], 10) catch return null;
        return std.enums.fromInt(Codigo, n);
    }
};

const Info = struct { titulo: []const u8, pista: []const u8, ejemplo: []const u8 = "", nota: []const u8 = "" };

fn info(c: Codigo) Info {
    return switch (c) {
        .E0101 => .{ .titulo = "Falta o sobra un símbolo", .pista = "El programa tiene un símbolo en un lugar donde no corresponde, o falta uno (un paréntesis, un `fin`, un salto de línea). Revisa que cada `(` tenga su `)` y cada bloque cierre con `fin`.", .ejemplo = "x = (1 + 2\n" },
        .E0102 => .{ .titulo = "Expresión inesperada", .pista = "En ese punto se esperaba un valor (un número, un texto, un nombre...) y apareció otra cosa. Revisa que no falte un valor después de un operador o del signo `=`.", .ejemplo = "x = *\n" },
        .E0103 => .{ .titulo = "Texto sin cerrar", .pista = "Empezaste un texto con comillas pero no lo cerraste. Agrega la comilla `\"` final en la misma línea.", .ejemplo = "x = \"hola\n" },
        .E0104 => .{ .titulo = "Secuencia de escape desconocida", .pista = "Dentro de un texto usaste una barra invertida seguida de una letra que Alma no conoce. Solo valen \\n, \\t, \\r, \\0, \\\\ y \\\".", .ejemplo = "x = \"a\\qb\"\n" },
        .E0105 => .{ .titulo = "Carácter no válido", .pista = "Hay un carácter que Alma no entiende en el código. Bórralo o, si querías escribir texto, ponlo entre comillas.", .ejemplo = "x = @\n" },
        .E0106 => .{ .titulo = "Anotación de tipo mal colocada", .pista = "Solo puedes poner `: tipo` después del nombre de una variable, por ejemplo `edad: entero = 10`. Otras expresiones no admiten tipo.", .ejemplo = "f(1): entero = 2\n" },
        .E0107 => .{ .titulo = "Uso incorrecto de exportar", .pista = "`exportar` solo se puede poner antes de `fijo`, `funcion`, `estructura` o `modelo`, para compartirlos con otros archivos.", .ejemplo = "exportar imprimir(1)\n" },
        .E0201 => .{ .titulo = "Nombre repetido", .pista = "Ya existe algo con ese nombre en el mismo lugar. Elige un nombre distinto o reutiliza el que ya creaste.", .ejemplo = "funcion f()\n    retornar 1\nfin\nfuncion f()\n    retornar 2\nfin\n" },
        .E0202 => .{ .titulo = "Parámetro o campo repetido", .pista = "Dos parámetros de una función, o dos campos de una estructura, tienen el mismo nombre. Cada uno debe llamarse distinto.", .ejemplo = "funcion f(a, a)\n    retornar a\nfin\n" },
        .E0203 => .{ .titulo = "No se puede cambiar una constante", .pista = "Lo declaraste con `fijo`, así que su valor no cambia nunca. Si necesitas cambiarlo, decláralo sin `fijo`.", .ejemplo = "fijo x = 1\nx = 2\n" },
        .E0204 => .{ .titulo = "Nombre importado protegido", .pista = "Un nombre que trajiste con `importar` no se puede redefinir ni reasignar en tu archivo. Usa otro nombre para tu variable.", .nota = "`importar f desde \"a\"` seguido de `f = 1` en el mismo archivo." },
        .E0205 => .{ .titulo = "El tipo no coincide con la variable", .pista = "Dijiste que la variable guarda un tipo (por ejemplo `entero`) pero le asignas un valor de otro tipo. Cambia el valor o el tipo declarado.", .ejemplo = "x: entero = \"hola\"\n" },
        .E0206 => .{ .titulo = "La función devuelve otro tipo", .pista = "La función promete devolver un tipo con `->`, pero `retornar` entrega un valor de otro tipo. Haz que coincidan.", .ejemplo = "funcion f() -> entero\n    retornar \"a\"\nfin\n" },
        .E0207 => .{ .titulo = "Retornar fuera de una función", .pista = "`retornar` solo tiene sentido dentro de una función. Mueve ese código dentro de una `funcion` o quítalo.", .ejemplo = "retornar 1\n" },
        .E0208 => .{ .titulo = "Romper o continuar fuera de un bucle", .pista = "`romper` y `continuar` solo funcionan dentro de `mientras` o `para`. Colócalos dentro de un bucle.", .ejemplo = "romper\n" },
        .E0209 => .{ .titulo = "Número entero demasiado grande", .pista = "Un entero de Alma llega hasta 9223372036854775807. Usa un número más chico o escríbelo con decimales (por ejemplo 1.0e20).", .ejemplo = "x = 99999999999999999999\n" },
        .E0210 => .{ .titulo = "Nombre no definido", .pista = "Usaste un nombre que no existe todavía. Revisa que esté bien escrito y que lo hayas creado antes de usarlo.", .ejemplo = "imprimir(y)\n" },
        .E0211 => .{ .titulo = "Cantidad de argumentos incorrecta", .pista = "Llamaste a una función (o creaste una estructura) con más o menos valores de los que pide. Mira cuántos parámetros declara.", .ejemplo = "funcion f(a)\n    retornar a\nfin\nf(1, 2)\n" },
        .E0212 => .{ .titulo = "Tipo de argumento incorrecto", .pista = "A la función le pasas un valor de un tipo distinto al que declaró en ese parámetro. Pasa un valor del tipo correcto.", .ejemplo = "funcion f(a: entero)\n    retornar a\nfin\nf(\"x\")\n" },
        .E0213 => .{ .titulo = "La condición debe ser verdadero o falso", .pista = "Después de `si` o `mientras` va una condición que da verdadero o falso, por ejemplo `x > 3`. Un número o un texto no sirve.", .ejemplo = "si 1\n    imprimir(1)\nfin\n" },
        .E0214 => .{ .titulo = "Operación con tipos que no combinan", .pista = "Intentaste operar valores de tipos incompatibles, como sumar un número y un texto. Convierte uno con `texto(...)` o usa el mismo tipo en ambos lados.", .ejemplo = "x = 1 + \"a\"\n" },
        .E0300 => .{ .titulo = "Error de ejecución", .pista = "El programa falló mientras se ejecutaba. Lee el mensaje: dice qué operación no pudo hacerse.", .nota = "Código genérico, para errores que todavía no tienen uno propio." },
        .E0301 => .{ .titulo = "Variable no definida", .pista = "Usaste un nombre que no existe en este punto del programa. Revisa la ortografía y que lo hayas creado antes.", .ejemplo = "imprimir(y)\n" },
        .E0302 => .{ .titulo = "División por cero", .pista = "No se puede dividir (ni sacar el resto) entre cero. Comprueba con un `si` que el divisor no sea 0.", .ejemplo = "imprimir(1 / 0)\n" },
        .E0303 => .{ .titulo = "Número fuera de rango", .pista = "El resultado no cabe en un entero de Alma (hasta 9223372036854775807). Trabaja con números más pequeños o con decimales.", .ejemplo = "imprimir(9223372036854775807 + 1)\n" },
        .E0304 => .{ .titulo = "Posición fuera de la lista", .pista = "Pediste una posición que no existe. Las posiciones empiezan en 0 y la última es `longitud(lista) - 1`.", .ejemplo = "l = [1]\nimprimir(l[5])\n" },
        .E0305 => .{ .titulo = "Clave no encontrada", .pista = "El diccionario no tiene esa clave. Pregunta antes con `tiene(diccionario, clave)` o revisa cómo la escribiste.", .ejemplo = "d = {\"a\": 1}\nimprimir(d[\"b\"])\n" },
        .E0306 => .{ .titulo = "Operación no válida para este valor", .pista = "Esa operación no se puede hacer con este tipo de valor, por ejemplo restar textos o negar una lista. Revisa de qué tipo es cada valor.", .ejemplo = "imprimir(-\"a\")\n" },
        .E0307 => .{ .titulo = "La condición no es verdadero o falso", .pista = "La condición de `si` o `mientras` tiene que dar verdadero o falso. Compara con `==`, `>`, `<`... en vez de usar el valor solo.", .ejemplo = "si 1\n    imprimir(1)\nfin\n" },
        .E0308 => .{ .titulo = "Cantidad de argumentos incorrecta", .pista = "Llamaste a algo con más o menos valores de los que espera. Revisa cuántos parámetros tiene la función o la estructura.", .ejemplo = "funcion f(a)\n    retornar a\nfin\nf(1, 2)\n" },
        .E0309 => .{ .titulo = "Tipo de argumento incorrecto", .pista = "La función recibió un valor de un tipo que no puede usar, por ejemplo un número donde esperaba una lista o un texto. Revisa qué tipo pide.", .ejemplo = "imprimir(longitud(5))\n" },
        .E0310 => .{ .titulo = "Campo o método inexistente", .pista = "El valor no tiene ese campo, método o miembro. Revisa cómo lo escribiste y qué campos declaraste en la estructura o modelo.", .ejemplo = "estructura P\n    x: entero\nfin\np = P(1)\nimprimir(p.z)\n" },
        .E0311 => .{ .titulo = "Asignación no permitida", .pista = "No se puede asignar a eso. Solo se asigna a variables, a posiciones de listas o diccionarios y a campos de instancias.", .ejemplo = "x = 5\nx[0] = 1\n" },
        .E0312 => .{ .titulo = "El valor no se puede llamar", .pista = "Pusiste paréntesis después de algo que no es una función. Quita los paréntesis o llama a una función de verdad.", .ejemplo = "x = 5\nx()\n" },
        .E0313 => .{ .titulo = "No se puede recorrer ese valor", .pista = "`para` recorre listas y diccionarios. Si quieres repetir un número de veces usa `rango(n)`.", .ejemplo = "para i en 5\n    imprimir(i)\nfin\n" },
        .E0314 => .{ .titulo = "Error lanzado por el programa", .pista = "El propio programa (o una librería) usó `lanzar` para avisar de un problema. Puedes atraparlo con `intentar` y `capturar`.", .ejemplo = "lanzar error(\"algo falló\")\n" },
        .E0315 => .{ .titulo = "JSON inválido", .pista = "El texto no tiene formato JSON correcto, o el valor no se puede convertir a JSON. Revisa llaves, comillas y comas.", .ejemplo = "importar json\njson.analizar(\"{\")\n" },
        .E0316 => .{ .titulo = "Problema con un archivo", .pista = "No se pudo leer o escribir el archivo: tal vez no existe, no tienes permiso o este entorno no permite archivos. Revisa la ruta.", .ejemplo = "importar sistema\nsistema.leer_archivo(\"no-existe.txt\")\n" },
        .E0317 => .{ .titulo = "Error de base de datos", .pista = "La base de datos rechazó la operación. Revisa la ruta, la conexión (que no esté cerrada) y que el SQL esté bien escrito.", .ejemplo = "importar bd\nbd.cerrar(5)\n" },
        .E0318 => .{ .titulo = "No se pudo escribir la salida", .pista = "El programa no logró mostrar el resultado en pantalla. Suele ser un problema del entorno, no de tu código.", .nota = "Solo ocurre si el destino de la salida falla (por ejemplo, una terminal cerrada)." },
        .E0319 => .{ .titulo = "Valor fuera de rango permitido", .pista = "El valor está fuera de lo que acepta la función. Por ejemplo, `sistema.salir` solo admite códigos de 0 a 255.", .ejemplo = "importar sistema\nsistema.salir(300)\n" },
        .E0320 => .{ .titulo = "Error de red", .pista = "La petición no se completó: no hay conexión, el servidor no respondió a tiempo (30 s) o la respuesta era demasiado grande. Revisa la dirección y tu conexión.", .nota = "`red.obtener(\"http://servidor-que-no-existe.invalid\")`." },
        .E0401 => .{ .titulo = "Código demasiado anidado", .pista = "Tienes demasiados niveles de paréntesis, listas o bloques dentro de otros (el máximo es 64). Divide la expresión en pasos más pequeños.", .nota = "Una expresión con más de 64 niveles de paréntesis, por ejemplo `x = ((((...1...))))`." },
        .E0402 => .{ .titulo = "Se superó el límite de pasos", .pista = "El programa hizo demasiados pasos sin terminar: casi seguro hay un bucle infinito. Revisa que la condición de `mientras` llegue a ser falsa.", .ejemplo = "mientras verdadero\n    x = 1\nfin\n" },
        .E0403 => .{ .titulo = "Se superó el límite de memoria", .pista = "El programa intentó guardar más datos de los permitidos. Revisa que las listas y textos no crezcan sin parar.", .ejemplo = "l = []\nmientras verdadero\n    agregar(l, \"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\" + \"yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy\")\nfin\n" },
        .E0404 => .{ .titulo = "Desbordamiento de pila", .pista = "Una función se llamó a sí misma demasiadas veces sin parar. Agrega un caso base: una condición que haga `retornar` sin volver a llamarse.", .ejemplo = "funcion f(n)\n    retornar f(n + 1)\nfin\nf(1)\n" },
        .E0405 => .{ .titulo = "Estructura demasiado anidada", .pista = "El valor contiene tantos niveles dentro de sí mismo que no se puede mostrar. Seguramente una lista se contiene a sí misma.", .ejemplo = "l = []\nagregar(l, l)\nimprimir(l)\n" },
        .E0501 => .{ .titulo = "Ciclo de importación", .pista = "Dos archivos se importan entre sí, directa o indirectamente. Mueve lo que comparten a un tercer archivo que ambos importen.", .nota = "a.alma hace `importar f desde \"b\"` y b.alma hace `importar g desde \"a\"`." },
        .E0502 => .{ .titulo = "Símbolo no exportado", .pista = "Pediste algo a otro archivo que no lo ofrece. En ese archivo, escribe `exportar` antes de la función, `fijo`, estructura o modelo que quieres compartir.", .nota = "mates.alma declara `funcion auxiliar()` sin `exportar` y otro archivo hace `importar auxiliar desde \"mates\"`." },
        .E0503 => .{ .titulo = "Conflicto de nombre importado", .pista = "El nombre que importas ya existe en tu archivo, o lo importaste dos veces desde sitios distintos. Renombra uno de los dos.", .nota = "El archivo declara `funcion a()` y también hace `importar a desde \"a\"`." },
        .E0504 => .{ .titulo = "Sentencia no permitida en un módulo", .pista = "Un archivo que se importa solo puede declarar funciones, estructuras, modelos y valores `fijo`. El código suelto va en el archivo principal.", .nota = "Un módulo importado contiene una línea suelta como `imprimir(1)` o una variable sin `fijo`." },
        .E0505 => .{ .titulo = "Nombre repetido en un módulo", .pista = "El módulo declara dos veces el mismo nombre. Cada nombre de nivel superior debe ser único dentro del archivo.", .nota = "Un módulo declara `funcion f()` dos veces." },
        .E0506 => .{ .titulo = "Importar fuera del nivel superior", .pista = "`importar` va al principio del archivo, fuera de funciones y bloques. Mueve esa línea hacia arriba.", .nota = "Un `importar` escrito dentro de una función o de otro bloque." },
        .E0507 => .{ .titulo = "No se pudo cargar el archivo", .pista = "Alma no encontró o no pudo leer el archivo. Revisa que la ruta exista, que esté bien escrita y que tengas permiso de lectura.", .nota = "`alma ejecutar no-existe.alma`, o un `importar x desde \"no-existe\"`." },
        .E0508 => .{ .titulo = "Módulo estándar inexistente", .pista = "No existe ese módulo de la librería estándar. Los disponibles son: matematicas, cadena, sistema, json, red y bd.", .ejemplo = "importar fisica\n" },
        .E0509 => .{ .titulo = "Módulo no disponible en este entorno", .pista = "Ese módulo necesita acceso al sistema (archivos, red o base de datos) y este entorno, como el navegador, no lo permite.", .nota = "`importar sistema`, `importar red` o `importar bd` en el motor embebido sin sistema operativo." },
    };
}

test "todos los códigos tienen texto, título y pista, y los textos son únicos" {
    var vistos: std.StringHashMapUnmanaged(void) = .empty;
    defer vistos.deinit(std.testing.allocator);
    for (std.enums.values(Codigo)) |c| {
        try std.testing.expectEqual(@as(usize, 5), c.texto().len);
        try std.testing.expect(c.texto()[0] == 'E');
        try std.testing.expect(c.titulo().len > 0);
        try std.testing.expect(c.pista().len > 0);
        // Either a runnable example or a note explaining how to get it.
        try std.testing.expect(c.ejemplo().len > 0 or c.nota().len > 0);
        const nuevo = try vistos.getOrPut(std.testing.allocator, c.texto());
        try std.testing.expect(!nuevo.found_existing);
    }
}

test "desdeTexto acepta mayúsculas y minúsculas y rechaza basura" {
    try std.testing.expectEqual(Codigo.E0301, Codigo.desdeTexto("E0301").?);
    try std.testing.expectEqual(Codigo.E0101, Codigo.desdeTexto("e101").?);
    try std.testing.expect(Codigo.desdeTexto("E9999") == null);
    try std.testing.expect(Codigo.desdeTexto("X0301") == null);
    try std.testing.expect(Codigo.desdeTexto("E") == null);
}
