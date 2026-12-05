//! pruebas_interprete.zig — Pruebas del intérprete (lenguaje, GC, librería estándar). Se registran desde pruebas.zig.

const std = @import("std");
const lexer = @import("../lexico/lexer.zig");
const parser = @import("../sintaxis/parser.zig");
const valores = @import("valores.zig");
const Interprete = @import("interprete.zig").Interprete;
const nucleo = @import("stdlib/nucleo.zig");
const json = @import("stdlib/json.zig");
const red = @import("stdlib/red.zig");

const Valor = valores.Valor;

test "JSON limita contenedores anidados y permite analizar despues del error" {
    var interp = try Interprete.init(std.testing.allocator);
    defer interp.deinit();
    for (0..2) |_| {
        _ = try json.jsonAnalizar(&interp, &.{.{ .texto = "[" ** 64 ++ "0" ++ "]" ** 64 }});
        try std.testing.expectError(error.ErrorEjecucion, json.jsonAnalizar(&interp, &.{.{ .texto = "[" ** 65 ++ "0" ++ "]" ** 65 }}));
        try std.testing.expectEqualStrings("JSON inválido: límite de anidamiento excedido", interp.diag.?);
        const normal = try json.jsonAnalizar(&interp, &.{.{ .texto = "42" }});
        try std.testing.expectEqual(@as(i64, 42), normal.entero);
    }
}

test "JSON comparte profundidad entre objetos y arreglos" {
    var interp = try Interprete.init(std.testing.allocator);
    defer interp.deinit();
    _ = try json.jsonAnalizar(&interp, &.{.{ .texto = "[{\"x\":" ** 32 ++ "0" ++ "}]" ** 32 }});
    try std.testing.expectError(error.ErrorEjecucion, json.jsonAnalizar(&interp, &.{.{ .texto = "[{\"x\":" ** 32 ++ "[]" ++ "}]" ** 32 }}));
    try std.testing.expectEqualStrings("JSON inválido: límite de anidamiento excedido", interp.diag.?);
}

test "limite de llamadas: frontera captura y recuperacion" {
    try esperarSalida(
        \\funcion bajar(n)
        \\    si n == 0
        \\        retornar 42
        \\    fin
        \\    retornar bajar(n - 1)
        \\fin
        \\funcion principal()
        \\    imprimir(bajar(62))
        \\    i = 0
        \\    mientras i < 2
        \\        intentar
        \\            bajar(63)
        \\        capturar (e)
        \\            imprimir(e.mensaje)
        \\        fin
        \\        imprimir(bajar(62))
        \\        i = i + 1
        \\    fin
        \\fin
    , "42\ndesbordamiento de pila\n42\ndesbordamiento de pila\n42\n");
}

test "limite de llamadas: recursion mutua" {
    try esperarSalida(
        \\funcion a(n)
        \\    si n == 0
        \\        retornar 1
        \\    fin
        \\    retornar b(n - 1)
        \\fin
        \\funcion b(n)
        \\    retornar a(n)
        \\fin
        \\intentar
        \\    a(33)
        \\capturar (e)
        \\    imprimir(e.mensaje)
        \\fin
    , "desbordamiento de pila\n");
}

test "limite de llamadas: metodos y funciones comparten contador" {
    try esperarSalida(
        \\modelo Contador
        \\    funcion bajar(n)
        \\        si n == 0
        \\            retornar 42
        \\        fin
        \\        retornar yo.bajar(n - 1)
        \\    fin
        \\fin
        \\funcion principal()
        \\    c = Contador()
        \\    imprimir(c.bajar(62))
        \\    intentar
        \\        c.bajar(63)
        \\    capturar (e)
        \\        imprimir(e.mensaje)
        \\    fin
        \\    imprimir(c.bajar(62))
        \\fin
    , "42\ndesbordamiento de pila\n42\n");
}

fn esperarSalida(fuente: []const u8, esperado: []const u8) !void {
    const toks = try lexer.tokenizar(std.testing.allocator, fuente);
    defer std.testing.allocator.free(toks);
    var p = parser.Parser.init(std.testing.allocator, toks);
    defer p.deinit();
    const programa = try p.parsePrograma();
    var interp = try Interprete.init(std.testing.allocator);
    defer interp.deinit();
    interp.ejecutar(programa) catch |err| {
        if (interp.diag) |d| std.debug.print("diag: {s}\n", .{d});
        return err;
    };
    try std.testing.expectEqualStrings(esperado, interp.textoSalida());
}

test "imprimir texto" {
    try esperarSalida("imprimir(\"hola\")", "hola\n");
}

test "destino de salida recibe cada impresion sin acumular historial" {
    const Receptor = struct {
        llamadas: usize = 0,
        fn escribir(ctx: *anyopaque, bytes: []const u8) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            try std.testing.expectEqualStrings("42\n", bytes);
            self.llamadas += 1;
        }
    };
    var receptor = Receptor{};
    var interp = try Interprete.init(std.testing.allocator);
    defer interp.deinit();
    interp.destino_salida = .{ .contexto = &receptor, .escribir = Receptor.escribir };
    _ = try nucleo.nativaImprimir(&interp, &.{.{ .entero = 42 }});
    const capacidad_inicial = interp.arena.queryCapacity();
    for (0..100) |_| {
        _ = try nucleo.nativaImprimir(&interp, &.{.{ .entero = 42 }});
        try std.testing.expectEqual(@as(usize, 0), interp.textoSalida().len);
    }
    try std.testing.expectEqual(@as(usize, 101), receptor.llamadas);
    try std.testing.expectEqual(capacidad_inicial, interp.arena.queryCapacity());
}

test "fallo del destino se propaga sin conservar salida para reintento" {
    const Receptor = struct {
        fn escribir(_: *anyopaque, _: []const u8) anyerror!void {
            return error.DestinoCerrado;
        }
    };
    var contexto: u8 = 0;
    var interp = try Interprete.init(std.testing.allocator);
    defer interp.deinit();
    interp.destino_salida = .{ .contexto = &contexto, .escribir = Receptor.escribir };
    try std.testing.expectError(error.ErrorEjecucion, nucleo.nativaImprimir(&interp, &.{.{ .entero = 42 }}));
    try std.testing.expectEqualStrings("no se pudo escribir la salida", interp.diag.?);
    try std.testing.expectEqual(@as(usize, 0), interp.textoSalida().len);
}

test "comparaciones enteras conservan precision por encima de 2^53" {
    const src =
        \\a = 9007199254740992
        \\b = 9007199254740993
        \\imprimir(a == b, a != b, a < b, b > a, b <= a, a >= b)
        \\imprimir(-b < -a, -b == -a)
    ;
    try esperarSalida(src, "falso verdadero verdadero verdadero falso falso\nverdadero falso\n");
}

test "comparaciones mixtas entero/decimal son exactas" {
    const src =
        \\a = 9007199254740993
        \\d = 9007199254740992.0
        \\imprimir(a == d, a != d, a > d, a >= d, a < d, a <= d)
        \\imprimir(d < a, d == 9007199254740992, 0 == -0.0, 1 < 1.5, -1 > -1.5)
        \\imprimir(9223372036854775807 < 9223372036854775808.0)
    ;
    try esperarSalida(src, "falso verdadero verdadero verdadero falso falso\nverdadero verdadero verdadero verdadero verdadero\nverdadero\n");
}

test "formato decimal canonico en imprimir y texto" {
    const src =
        \\imprimir(0.1 + 0.2, 10000000.0, 1.0 / 3.0, -0.0, 1e21, 1e-7, 2.5)
        \\imprimir(texto(0.000001) + "|" + texto(100000000000000000000.0))
    ;
    try esperarSalida(src, "0.30000000000000004 10000000.0 0.3333333333333333 -0.0 1e21 1e-7 2.5\n0.000001|100000000000000000000.0\n");
}

test "NaN no es igual ni ordenable" {
    const src =
        \\importar matematicas
        \\n = matematicas.raiz(-1.0)
        \\imprimir(n == n, n != n, n < 1, 1 > n, n >= 0.5, texto(n))
    ;
    try esperarSalida(src, "falso verdadero falso falso falso nan\n");
}

test "escape NUL se conserva como un byte" {
    try esperarSalida("t = \"a\\0b\"\nimprimir(longitud(t), t)", "3 a\x00b\n");
}

test "desbordamientos aritmeticos son errores de Alma" {
    var interp = try Interprete.init(std.testing.allocator);
    defer interp.deinit();
    const max = Valor{ .entero = std.math.maxInt(i64) };
    const min = Valor{ .entero = std.math.minInt(i64) };
    try std.testing.expectError(error.ErrorEjecucion, interp.aplicarBinario(.mas, max, .{ .entero = 1 }));
    try std.testing.expectError(error.ErrorEjecucion, interp.aplicarBinario(.menos, min, .{ .entero = 1 }));
    try std.testing.expectError(error.ErrorEjecucion, interp.aplicarBinario(.por, max, .{ .entero = 2 }));
    try std.testing.expectError(error.ErrorEjecucion, interp.aplicarBinario(.entre, min, .{ .entero = -1 }));
    try std.testing.expectEqualStrings("desbordamiento de entero", interp.diag.?);
    const resto = try interp.aplicarBinario(.modulo, min, .{ .entero = -1 });
    try std.testing.expectEqual(@as(i64, 0), resto.entero);
}

test "negacion del entero minimo se puede capturar" {
    try esperarSalida(
        \\minimo = -9223372036854775807 - 1
        \\intentar
        \\    imprimir(-minimo)
        \\capturar (e)
        \\    imprimir(e.mensaje)
        \\fin
    , "desbordamiento de entero\n");
}

test "nativas: conversiones fuera de rango y ciclos son errores capturables" {
    try esperarSalida(
        \\importar matematicas
        \\importar sistema
        \\intentar
        \\    matematicas.piso(1e300)
        \\capturar (e)
        \\    imprimir(e.mensaje)
        \\fin
        \\intentar
        \\    matematicas.redondear(matematicas.raiz(-1.0))
        \\capturar (e)
        \\    imprimir(e.mensaje)
        \\fin
        \\intentar
        \\    matematicas.absoluto(-9223372036854775807 - 1)
        \\capturar (e)
        \\    imprimir(e.mensaje)
        \\fin
        \\intentar
        \\    sistema.salir(256)
        \\capturar (e)
        \\    imprimir(e.mensaje)
        \\fin
        \\l = [1]
        \\agregar(l, l)
        \\intentar
        \\    imprimir("antes", l)
        \\capturar (e)
        \\    imprimir(e.mensaje)
        \\fin
    , "piso: el resultado no cabe en un entero\n" ++
        "redondear: el resultado no cabe en un entero\n" ++
        "desbordamiento de entero\n" ++
        "salir: el código debe estar entre 0 y 255, recibió 256\n" ++
        "estructura demasiado anidada para mostrarse (¿contiene un ciclo?)\n");
}

test "aritmética con precedencia" {
    try esperarSalida("imprimir(2 + 3 * 4)", "14\n");
}

test "variables y concatenación" {
    const src =
        \\nombre = "Alma"
        \\imprimir("Hola " + nombre)
    ;
    try esperarSalida(src, "Hola Alma\n");
}

test "si / sino" {
    const src =
        \\x = 10
        \\si x > 5
        \\    imprimir("grande")
        \\sino
        \\    imprimir("chico")
        \\fin
    ;
    try esperarSalida(src, "grande\n");
}

test "bucle mientras" {
    const src =
        \\i = 0
        \\mientras i < 3
        \\    imprimir(i)
        \\    i = i + 1
        \\fin
    ;
    try esperarSalida(src, "0\n1\n2\n");
}

test "función recursiva y principal()" {
    const src =
        \\funcion fact(n: entero) -> entero
        \\    si n <= 1
        \\        retornar 1
        \\    sino
        \\        retornar n * fact(n - 1)
        \\    fin
        \\fin
        \\funcion principal()
        \\    imprimir(fact(5))
        \\fin
    ;
    try esperarSalida(src, "120\n");
}

test "lógicos con cortocircuito" {
    const src =
        \\imprimir(verdadero && falso)
        \\imprimir(verdadero || falso)
    ;
    try esperarSalida(src, "falso\nverdadero\n");
}

test "igualdad de texto" {
    try esperarSalida("imprimir(\"a\" == \"a\")", "verdadero\n");
}

test "listas: literal, impresión e indexación" {
    try esperarSalida("imprimir([1, 2, 3])", "[1, 2, 3]\n");
    try esperarSalida("imprimir([10, 20, 30][1])", "20\n");
}

test "para sobre lista literal" {
    const src =
        \\suma = 0
        \\para x en [1, 2, 3, 4]
        \\    suma = suma + x
        \\fin
        \\imprimir(suma)
    ;
    try esperarSalida(src, "10\n");
}

test "para sobre rango" {
    const src =
        \\para i en rango(3)
        \\    imprimir(i)
        \\fin
    ;
    try esperarSalida(src, "0\n1\n2\n");
}

test "longitud de lista y texto" {
    try esperarSalida("imprimir(longitud([1, 2, 3, 4]))", "4\n");
    try esperarSalida("imprimir(longitud(\"hola\"))", "4\n");
}

test "agregar y asignación por índice" {
    const src =
        \\lista = [1, 2]
        \\agregar(lista, 3)
        \\lista[0] = 99
        \\imprimir(lista)
    ;
    try esperarSalida(src, "[99, 2, 3]\n");
}

test "estructura: construcción, campos e impresión" {
    const src =
        \\estructura Punto
        \\    x: entero
        \\    y: entero
        \\fin
        \\p = Punto(3, 4)
        \\imprimir(p.x)
        \\imprimir(p)
    ;
    try esperarSalida(src, "3\nPunto(x=3, y=4)\n");
}

test "estructura tiene semántica de VALOR (se copia)" {
    const src =
        \\estructura Punto
        \\    x: entero
        \\    y: entero
        \\fin
        \\a = Punto(1, 2)
        \\b = a
        \\b.x = 99
        \\imprimir(a.x)
        \\imprimir(b.x)
    ;
    try esperarSalida(src, "1\n99\n");
}

test "modelo tiene semántica de REFERENCIA (se comparte)" {
    const src =
        \\modelo Caja
        \\    valor: entero
        \\fin
        \\a = Caja(1)
        \\b = a
        \\b.valor = 99
        \\imprimir(a.valor)
        \\imprimir(b.valor)
    ;
    try esperarSalida(src, "99\n99\n");
}

test "método con self implícito muta el campo" {
    const src =
        \\modelo Contador
        \\    total: entero
        \\    funcion incrementar()
        \\        total = total + 1
        \\    fin
        \\fin
        \\c = Contador(0)
        \\c.incrementar()
        \\c.incrementar()
        \\imprimir(c.total)
    ;
    try esperarSalida(src, "2\n");
}

test "método que retorna a partir de campos" {
    const src =
        \\modelo Caja
        \\    valor: entero
        \\    funcion doble() -> entero
        \\        retornar valor * 2
        \\    fin
        \\fin
        \\b = Caja(21)
        \\imprimir(b.doble())
    ;
    try esperarSalida(src, "42\n");
}

test "método con self explícito (yo)" {
    const src =
        \\modelo P
        \\    x: entero
        \\    funcion obtenerX() -> entero
        \\        retornar yo.x
        \\    fin
        \\fin
        \\p = P(7)
        \\imprimir(p.obtenerX())
    ;
    try esperarSalida(src, "7\n");
}

test "conversión texto() y concatenación" {
    try esperarSalida("imprimir(\"n=\" + texto(42))", "n=42\n");
}

test "diccionario: literal, acceso e impresión" {
    try esperarSalida("imprimir({\"a\": 1, \"b\": 2})", "{\"a\": 1, \"b\": 2}\n");
    try esperarSalida("imprimir({\"nombre\": \"Alma\"}[\"nombre\"])", "Alma\n");
}

test "diccionario: asignación de clave, longitud y tiene" {
    const src =
        \\d = {"x": 1}
        \\d["y"] = 2
        \\imprimir(longitud(d))
        \\imprimir(tiene(d, "y"))
        \\imprimir(tiene(d, "z"))
    ;
    try esperarSalida(src, "2\nverdadero\nfalso\n");
}

test "para sobre claves de diccionario" {
    const src =
        \\d = {"a": 10, "b": 20, "c": 30}
        \\suma = 0
        \\para k en d
        \\    suma = suma + d[k]
        \\fin
        \\imprimir(suma)
    ;
    try esperarSalida(src, "60\n");
}

test "intentar atrapa un error de ejecución (división por cero)" {
    const src =
        \\intentar
        \\    x = 10 / 0
        \\capturar (e)
        \\    imprimir("capturado: " + e.mensaje)
        \\fin
    ;
    try esperarSalida(src, "capturado: división por cero\n");
}

test "lanzar y capturar un error propio" {
    const src =
        \\intentar
        \\    lanzar error("algo falló")
        \\capturar (e)
        \\    imprimir(e.mensaje)
        \\fin
    ;
    try esperarSalida(src, "algo falló\n");
}

test "intentar sin error no ejecuta el capturar" {
    const src =
        \\intentar
        \\    imprimir("ok")
        \\capturar (e)
        \\    imprimir("no deberia")
        \\fin
    ;
    try esperarSalida(src, "ok\n");
}

test "el error se propaga por las llamadas hasta el capturar" {
    const src =
        \\funcion peligrosa()
        \\    lanzar error("boom")
        \\fin
        \\funcion principal()
        \\    intentar
        \\        peligrosa()
        \\    capturar (e)
        \\        imprimir("atrapado: " + e.mensaje)
        \\    fin
        \\fin
    ;
    try esperarSalida(src, "atrapado: boom\n");
}

test "asincrona + esperar resuelve la promesa" {
    const src =
        \\asincrona funcion doble(n: entero) -> entero
        \\    retornar n * 2
        \\fin
        \\funcion principal()
        \\    r = esperar doble(21)
        \\    imprimir(r)
        \\fin
    ;
    try esperarSalida(src, "42\n");
}

test "esperar sobre un valor común es pass-through" {
    try esperarSalida("imprimir(esperar 5)", "5\n");
}

test "hilo ejecuta la tarea" {
    const src =
        \\funcion trabajar()
        \\    imprimir("trabajando")
        \\fin
        \\funcion principal()
        \\    hilo trabajar()
        \\    imprimir("listo")
        \\fin
    ;
    try esperarSalida(src, "trabajando\nlisto\n");
}

test "async con intentar/capturar (patrón de la spec)" {
    const src =
        \\asincrona funcion cargar(falla: logico) -> texto
        \\    si falla
        \\        lanzar error("falló la carga")
        \\    fin
        \\    retornar "datos"
        \\fin
        \\funcion principal()
        \\    intentar
        \\        r = esperar cargar(verdadero)
        \\        imprimir(r)
        \\    capturar (e)
        \\        imprimir("Error: " + e.mensaje)
        \\    fin
        \\fin
    ;
    try esperarSalida(src, "Error: falló la carga\n");
}

test "librería estándar: matematicas" {
    const src =
        \\importar matematicas
        \\funcion principal()
        \\    imprimir(matematicas.raiz(16.0))
        \\    imprimir(matematicas.potencia(2, 10))
        \\    imprimir(matematicas.absoluto(-5))
        \\    imprimir(matematicas.piso(3.7))
        \\    imprimir(matematicas.maximo(3, 8))
        \\fin
    ;
    try esperarSalida(src, "4.0\n1024.0\n5\n3\n8\n");
}

test "librería estándar: cadena" {
    const src =
        \\importar cadena
        \\funcion principal()
        \\    imprimir(cadena.mayusculas("hola"))
        \\    imprimir(cadena.reemplazar("a-b-c", "-", "+"))
        \\    imprimir(cadena.contiene("hola mundo", "mundo"))
        \\    partes = cadena.dividir("a,b,c", ",")
        \\    imprimir(longitud(partes))
        \\    imprimir(cadena.unir(partes, "-"))
        \\fin
    ;
    try esperarSalida(src, "HOLA\na+b+c\nverdadero\n3\na-b-c\n");
}

test "librería estándar: json" {
    const src =
        \\importar json
        \\funcion principal()
        \\    datos = json.analizar("{\"nombre\": \"Alma\", \"version\": 1}")
        \\    imprimir(datos["nombre"])
        \\    imprimir(datos["version"])
        \\    imprimir(json.serializar([1, 2, 3]))
        \\fin
    ;
    try esperarSalida(src, "Alma\n1\n[1,2,3]\n");
}

test "json: escapes unicode, control, -0 y no finitos" {
    const src =
        \\importar json
        \\importar matematicas
        \\d = json.analizar("[\"a\\u00e1\\ud83d\\ude00\\/\\b\", -0, 1e21]")
        \\imprimir(longitud(d[0]), d[1], d[2])
        \\imprimir(json.serializar(["x\0y\ty", 0.5, -0.0]))
        \\intentar
        \\    json.serializar([matematicas.raiz(-1.0)])
        \\capturar (e)
        \\    imprimir(e.mensaje)
        \\fin
        \\intentar
        \\    json.analizar("\"\\x\"")
        \\capturar (e)
        \\    imprimir(e.mensaje)
        \\fin
    ;
    try esperarSalida(src, "9 -0.0 1e21\n" ++
        "[\"x\\u0000y\\ty\",0.5,-0.0]\n" ++
        "JSON no admite el decimal nan\n" ++
        "JSON inválido: escape inválido en cadena\n");
}

fn comprobarGc(fuente: []const u8, salida: []const u8, maximo: usize) !void {
    const toks = try lexer.tokenizar(std.testing.allocator, fuente);
    defer std.testing.allocator.free(toks);
    var p = parser.Parser.init(std.testing.allocator, toks);
    defer p.deinit();
    const programa = try p.parsePrograma();
    var interp = try Interprete.init(std.testing.allocator);
    defer interp.deinit();
    interp.gc_umbral = 128;
    interp.ejecutar(programa) catch |err| {
        if (interp.diag) |d| std.debug.print("diag: {s}\n", .{d});
        return err;
    };
    try interp.recolectar();
    try std.testing.expectEqualStrings(salida, interp.textoSalida());
    try std.testing.expect(interp.gc_recolecciones > 100);
    try std.testing.expect(interp.memoria_gc.maximo < maximo);
    try std.testing.expect(interp.arena.queryCapacity() < 64 * 1024);
}

test "GC presion 100000 concatenaciones listas diccionarios y texto" {
    try comprobarGc(
        \\i = 0
        \\mientras i < 100000
        \\    t = "a" + "b"
        \\    l = [i, i + 1, i + 2]
        \\    d = {"n": texto(i), "l": l}
        \\    i = i + 1
        \\fin
        \\imprimir(i, t, l[2], d["n"])
    , "100000 ab 100001 99999\n", 256 * 1024);
}

test "GC presion 100000 crecimiento de una cadena viva" {
    try comprobarGc(
        \\i = 0
        \\s = ""
        \\mientras i < 100000
        \\    s = s + "x"
        \\    i = i + 1
        \\fin
        \\imprimir(i, longitud(s))
    , "100000 100000\n", 2 * 1024 * 1024);
}

test "GC presion 100000 metodos recursion retornos errores y promesas" {
    try comprobarGc(
        \\modelo Caja
        \\    valor: texto
        \\    funcion obtener()
        \\        x = "temporal"
        \\        retornar valor
        \\    fin
        \\fin
        \\funcion bajar(n, valor)
        \\    si n == 0
        \\        retornar valor
        \\    fin
        \\    x = [n]
        \\    retornar bajar(n - 1, valor)
        \\fin
        \\asincrona funcion futuro(v)
        \\    retornar [v]
        \\fin
        \\funcion unir(a, b)
        \\    x = {"a": a}
        \\    retornar a + b
        \\fin
        \\i = 0
        \\mientras i < 100000
        \\    c = Caja(texto(i))
        \\    r = unir("x" + texto(i), bajar(2, c.obtener()))
        \\    p = futuro(r)
        \\    intentar
        \\        lanzar error("e" + texto(i))
        \\    capturar (e)
        \\        mensaje = e.mensaje
        \\    fin
        \\    intentar
        \\        x = 1 / 0
        \\    capturar (e)
        \\        mensaje_interno = e.mensaje
        \\    fin
        \\    i = i + 1
        \\fin
        \\imprimir(i, r, mensaje, (esperar p)[0], mensaje_interno)
    , "100000 x9999999999 e99999 x9999999999 división por cero\n", 512 * 1024);
}

test "GC conserva textos derivados y constructores parcialmente evaluados" {
    try comprobarGc(
        \\importar cadena
        \\funcion mover()
        \\    k = 0
        \\    mientras k < 100
        \\        basura = "x" + texto(k)
        \\        k = k + 1
        \\    fin
        \\    retornar "z"
        \\fin
        \\i = 0
        \\mientras i < 1000
        \\    partes = cadena.dividir("xx," + texto(i), ",")
        \\    recorte = cadena.recortar("   " + texto(i) + "  ")
        \\    l = [partes[1], mover()]
        \\    d = {recorte: mover()}
        \\    i = i + 1
        \\fin
        \\imprimir(partes[1], recorte, l[0], d["999"])
    , "999 999 999 z\n", 256 * 1024);
}

test "GC para itera una instantanea aunque el cuerpo agregue y reemplace" {
    try comprobarGc(
        \\l = [texto(1), texto(2)]
        \\suma = ""
        \\i = 0
        \\para x en l
        \\    agregar(l, "nuevo" + texto(i))
        \\    l[0] = "reemplazo" + texto(i)
        \\    j = 0
        \\    mientras j < 20000
        \\        basura = [texto(j)]
        \\        j = j + 1
        \\    fin
        \\    suma = suma + x
        \\    i = i + 1
        \\fin
        \\imprimir(suma, longitud(l), l[0])
    , "12 4 reemplazo1\n", 256 * 1024);
}

test "GC recursion profunda con temporales en cada marco" {
    try comprobarGc(
        \\funcion bajar(n, acumulado)
        \\    si n == 0
        \\        retornar acumulado
        \\    fin
        \\    j = 0
        \\    mientras j < 100
        \\        basura = {"k": texto(j)}
        \\        j = j + 1
        \\    fin
        \\    retornar bajar(n - 1, acumulado + texto(n))
        \\fin
        \\i = 0
        \\mientras i < 20
        \\    r = bajar(60, "")
        \\    i = i + 1
        \\fin
        \\imprimir(longitud(r))
    , "111\n", 512 * 1024);
}

test "GC marcado iterativo conserva ciclos y cadenas profundas" {
    var interp = try Interprete.init(std.testing.allocator);
    defer interp.deinit();
    var actual: Valor = .nulo;
    for (0..10000) |_| {
        const lista = try interp.nuevaLista();
        try lista.append(interp.allocator, actual);
        actual = .{ .lista = lista };
    }
    try actual.lista.append(interp.allocator, actual);
    try interp.global.definir(interp.allocator, "raiz", actual);
    interp.raices_temporales.clearRetainingCapacity();
    try interp.recolectar();
    try std.testing.expectEqual(@as(usize, 10001), interp.gc_objetos.count());
    _ = interp.global.asignar("raiz", .nulo);
    try interp.recolectar();
    try std.testing.expectEqual(@as(usize, 1), interp.gc_objetos.count());
}

fn probarGcSinMemoria(a: std.mem.Allocator) !void {
    var interp = try Interprete.init(a);
    defer interp.deinit();
    _ = try interp.copiarTexto("descartable");
    interp.raices_temporales.clearRetainingCapacity();
    try interp.recolectar();
}

test "GC conserva propiedad y libera recursos ante fallos de asignacion" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, probarGcSinMemoria, .{});
}

test "red: cabeceras con CR/LF, ':' o nombre vacio se rechazan sin abortar" {
    var interp = try Interprete.init(std.testing.allocator);
    defer interp.deinit();
    const casos = [_]struct { nombre: []const u8, valor: []const u8 }{
        .{ .nombre = "X-Valor", .valor = "a\r\nInyectada: 1" },
        .{ .nombre = "X:Nombre", .valor = "a" },
        .{ .nombre = "X\nNombre", .valor = "a" },
        .{ .nombre = "", .valor = "a" },
    };
    for (casos) |caso| {
        const d = try interp.nuevoDiccionario();
        try d.put(interp.allocator, caso.nombre, .{ .texto = caso.valor });
        try std.testing.expectError(error.ErrorEjecucion, red.cabecerasDe(&interp, .{ .diccionario = d }));
    }
    const valido = try interp.nuevoDiccionario();
    try valido.put(interp.allocator, "Content-Type", .{ .texto = "application/json" });
    const hs = try red.cabecerasDe(&interp, .{ .diccionario = valido });
    defer interp.allocator.free(hs);
    try std.testing.expectEqualStrings("application/json", hs[0].value);
}

test "bd: tablas, claves foraneas, parametros, JOIN, GROUP BY y ORDER BY" {
    try esperarSalida(
        \\importar bd
        \\funcion principal()
        \\    con = bd.abrir(":memoria:")
        \\    bd.ejecutar(con, "CREATE TABLE modo (id INTEGER PRIMARY KEY, nombre TEXT NOT NULL UNIQUE); CREATE TABLE viaje (id INTEGER PRIMARY KEY, modo_id INTEGER NOT NULL REFERENCES modo(id), minutos REAL NOT NULL, lluvia INTEGER NOT NULL);")
        \\    bd.ejecutar(con, "INSERT INTO modo (nombre) VALUES (?)", ["combi"])
        \\    combi = bd.ultimo_id(con)
        \\    bd.ejecutar(con, "INSERT INTO modo (nombre) VALUES (?)", ["taxi"])
        \\    taxi = bd.ultimo_id(con)
        \\    para fila en [[combi, 30.0, verdadero], [combi, 40.0, verdadero], [taxi, 20.0, verdadero], [taxi, 18.0, falso]]
        \\        bd.ejecutar(con, "INSERT INTO viaje (modo_id, minutos, lluvia) VALUES (?, ?, ?)", fila)
        \\    fin
        \\    filas = bd.consultar(con, "SELECT m.nombre AS modo, COUNT(*) AS viajes, AVG(v.minutos) AS promedio FROM viaje v JOIN modo m ON m.id = v.modo_id WHERE v.lluvia = :lluvia GROUP BY m.nombre ORDER BY promedio DESC", {"lluvia": 1})
        \\    para f en filas
        \\        imprimir(f["modo"] + " " + texto(f["viajes"]) + " " + texto(f["promedio"]))
        \\    fin
        \\    imprimir(bd.ejecutar(con, "UPDATE viaje SET lluvia = 0 WHERE minutos > ?", [25]))
        \\    bd.cerrar(con)
        \\fin
    , "combi 2 35.0\ntaxi 1 20.0\n2\n");
}

test "bd: errores de SQL, de clave foranea y de uso son capturables" {
    try esperarSalida(
        \\importar bd
        \\funcion intentarSql(con, sql, parametros)
        \\    intentar
        \\        bd.ejecutar(con, sql, parametros)
        \\        imprimir("sin error")
        \\    capturar (e)
        \\        imprimir(e.mensaje)
        \\    fin
        \\fin
        \\funcion principal()
        \\    con = bd.abrir(":memoria:")
        \\    bd.ejecutar(con, "CREATE TABLE a (id INTEGER PRIMARY KEY); CREATE TABLE b (a_id INTEGER REFERENCES a(id));")
        \\    intentarSql(con, "INSERT INTO b (a_id) VALUES (?)", [99])
        \\    intentarSql(con, "SELEC 1", [])
        \\    intentarSql(con, "INSERT INTO a (id) VALUES (?, ?)", [1])
        \\    intentarSql(con, "INSERT INTO a (id) VALUES (?)", [[1]])
        \\    bd.cerrar(con)
        \\    intentar
        \\        bd.consultar(con, "SELECT 1")
        \\    capturar (e)
        \\        imprimir(e.mensaje)
        \\    fin
        \\fin
    ,
        \\bd: error al ejecutar: FOREIGN KEY constraint failed
        \\bd: error de SQL: near "SELEC": syntax error
        \\bd: error de SQL: 2 values for 1 columns
        \\bd: no se puede guardar un valor de tipo lista
        \\bd: la conexión 1 está cerrada
        \\
    );
}

test "bd: nulo, texto vacio, decimales y una sola sentencia en consultar" {
    try esperarSalida(
        \\importar bd
        \\funcion principal()
        \\    con = bd.abrir(":memoria:")
        \\    filas = bd.consultar(con, "SELECT NULL AS n, '' AS vacio, 2.5 AS d, 'ñandú' AS t")
        \\    f = filas[0]
        \\    imprimir(f["n"] == nulo)
        \\    imprimir(longitud(f["vacio"]))
        \\    imprimir(f["d"])
        \\    imprimir(f["t"])
        \\    imprimir(longitud(bd.consultar(con, "SELECT 1 WHERE 0")))
        \\    intentar
        \\        bd.consultar(con, "SELECT 1; SELECT 2")
        \\    capturar (e)
        \\        imprimir(e.mensaje)
        \\    fin
        \\fin
    ,
        \\verdadero
        \\0
        \\2.5
        \\ñandú
        \\0
        \\bd: consultar admite exactamente una sentencia (recibió 2); usa ejecutar para scripts
        \\
    );
}

/// Runs `fuente` with the given budget and expects it to stop with LimiteExcedido.
fn esperarLimite(fuente: []const u8, pasos: ?u64, memoria: ?usize, mensaje: []const u8) !void {
    const toks = try lexer.tokenizar(std.testing.allocator, fuente);
    defer std.testing.allocator.free(toks);
    var p = parser.Parser.init(std.testing.allocator, toks);
    defer p.deinit();
    const programa = try p.parsePrograma();
    var interp = try Interprete.init(std.testing.allocator);
    defer interp.deinit();
    interp.limite_pasos = pasos;
    interp.limite_memoria = memoria;
    try std.testing.expectError(error.LimiteExcedido, interp.ejecutar(programa));
    try std.testing.expect(std.mem.indexOf(u8, interp.diag.?, mensaje) != null);
}

test "limite de pasos corta un bucle infinito" {
    try esperarLimite("mientras verdadero" ++ "\n    x = 1" ++ "\nfin", 10_000, null, "límite de 10000 pasos");
}

test "limite de pasos: intentar no lo atrapa" {
    try esperarLimite("mientras verdadero" ++ "\n    intentar" ++ "\n        x = 1" ++ "\n    capturar(e)" ++ "\n        imprimir(e)" ++ "\n    fin" ++ "\nfin", 10_000, null, "pasos");
}

test "limite de memoria corta el crecimiento sin fin" {
    try esperarLimite("l = []" ++ "\nmientras verdadero" ++ "\n    agregar(l, " ++ "\"" ++ "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ++ "\"" ++ ")" ++ "\nfin", null, 1024 * 1024, "límite de memoria");
}

test "sin limites un programa termina igual" {
    try esperarSalida("s = 0" ++ "\npara i en rango(1000)" ++ "\n    s = s + i" ++ "\nfin" ++ "\nimprimir(s)", "499500" ++ "\n");
}

test "igualdad: por valor en colecciones y estructura, identidad en modelo (I11)" {
    try esperarSalida(
        "estructura P" ++ "\n    x: entero" ++ "\nfin" ++ "\nmodelo C" ++ "\n    n: entero" ++ "\nfin" ++
            "\nimprimir([1, [2]] == [1, [2]], [1, 2] == [2, 1], {\"a\": 1} == {\"a\": 1})" ++
            "\nimprimir(P(1) == P(1), P(1) == P(2))" ++
            "\na = C(1)" ++ "\nb = C(1)" ++ "\nc = a" ++ "\nimprimir(a == b, a == c)" ++
            "\nl = [1]" ++ "\nagregar(l, l)" ++ "\nimprimir(l == l)",
        "verdadero falso verdadero" ++ "\n" ++ "verdadero falso" ++ "\n" ++ "falso verdadero" ++ "\n" ++ "verdadero" ++ "\n",
    );
}

test "asignacion a indice evalua de izquierda a derecha (I14)" {
    try esperarSalida(
        "funcion marca(n, v)" ++ "\n    imprimir(n)" ++ "\n    retornar v" ++ "\nfin" ++
            "\nl = [0, 0]" ++ "\nmarca(\"x\", l)[marca(\"i\", 1)] = marca(\"v\", 9)" ++ "\nimprimir(l)",
        "x" ++ "\n" ++ "i" ++ "\n" ++ "v" ++ "\n" ++ "[0, 9]" ++ "\n",
    );
}

test "importar un modulo estandar inexistente es un error" {
    const toks = try lexer.tokenizar(std.testing.allocator, "importar noexiste");
    defer std.testing.allocator.free(toks);
    var p = parser.Parser.init(std.testing.allocator, toks);
    defer p.deinit();
    const programa = try p.parsePrograma();
    var interp = try Interprete.init(std.testing.allocator);
    defer interp.deinit();
    try std.testing.expectError(error.ErrorEjecucion, interp.ejecutar(programa));
    try std.testing.expect(std.mem.indexOf(u8, interp.diag.?, "no existe el módulo 'noexiste'") != null);
}

test "aleatorio con semilla fija repite la secuencia" {
    const mat = @import("stdlib/matematicas.zig");
    var secuencias: [2][4]f64 = undefined;
    for (&secuencias) |*sec| {
        var interp = try Interprete.init(std.testing.allocator);
        defer interp.deinit();
        interp.semilla_aleatoria = 12345;
        for (sec) |*x| x.* = (try mat.matAleatorio(&interp, &.{})).decimal;
    }
    try std.testing.expectEqualSlices(f64, &secuencias[0], &secuencias[1]);
}

test "aleatorio sin semilla usa entropia y no falla" {
    const mat = @import("stdlib/matematicas.zig");
    var interp = try Interprete.init(std.testing.allocator);
    defer interp.deinit();
    const x = (try mat.matAleatorio(&interp, &.{})).decimal;
    try std.testing.expect(x >= 0 and x < 1);
}

test "red: una peticion a un servidor mudo vence por plazo y no fuga" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    // The kernel completes the TCP handshake from the backlog, so the client connects
    // and then blocks forever waiting for a response that never comes.
    const dir = try std.Io.net.IpAddress.parseIp4("127.0.0.1", 0);
    var servidor = try dir.listen(io, .{});
    defer servidor.deinit(io);
    const url = try std.fmt.allocPrint(std.testing.allocator, "http://127.0.0.1:{d}/", .{servidor.socket.address.getPort()});
    defer std.testing.allocator.free(url);

    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    try std.testing.expectError(error.Timeout, red.peticionConPlazo(&client, std.testing.allocator, url, .GET, null, &.{}, 1024, 300));
}
