//! pruebas_fuzz.zig — Fuzzing de lexer, parser, analizador e intérprete.
//!
//! Propiedad: para cualquier secuencia de bytes, ninguna etapa entra en pánico ni fuga
//! memoria (std.testing.allocator lo detecta); los errores "normales" (sintaxis,
//! ejecución, límites) son resultados válidos. El intérprete corre sin E/S
//! (`io = null`), con 10 000 pasos y 1 MB de heap como tope, para que ni un bucle
//! infinito ni un `repetir` gigante cuelguen la prueba.
//!
//! En `zig build test` solo se ejecuta el corpus semilla (más una pasada de mutaciones
//! pseudoaleatorias acotada). Para fuzzing real: `zig build fuzz --fuzz` (Linux/macOS).

const std = @import("std");
const opciones = @import("opciones_fuzz");
const lexer = @import("lexico/lexer.zig");
const parser = @import("sintaxis/parser.zig");
const analizador = @import("semantica/analizador.zig");
const Interprete = @import("ejecucion/interprete.zig").Interprete;

const max_entrada = 4096;

/// Ejecuta toda la tubería sobre `fuente`. Cualquier error esperado se ignora.
fn recorrer(fuente: []const u8) !void {
    const gpa = std.testing.allocator;
    const tokens = lexer.tokenizar(gpa, fuente) catch |e| switch (e) {
        error.OutOfMemory => return e,
    };
    defer gpa.free(tokens);

    var p = parser.Parser.init(gpa, tokens);
    defer p.deinit();
    const programa = p.parsePrograma() catch |e| switch (e) {
        error.OutOfMemory => return e,
        else => return,
    };

    var an = analizador.Analizador.init(gpa);
    defer an.deinit();
    _ = try an.analizar(programa);

    var interp = try Interprete.init(gpa);
    defer interp.deinit();
    interp.limite_pasos = 10_000;
    interp.limite_memoria = 1024 * 1024;
    interp.semilla_aleatoria = 1;
    interp.ejecutar(programa) catch |e| switch (e) {
        error.OutOfMemory => return e,
        else => {},
    };
}

fn probarUna(_: void, smith: *std.testing.Smith) anyerror!void {
    var buf: [max_entrada]u8 = undefined;
    const n = smith.slice(&buf);
    try recorrer(buf[0..n]);
}

/// Entradas difíciles: texto sin cerrar, escapes, indentación mezclada, anidamiento
/// profundo, números enormes, UTF-8 inválido, `fin` sueltos, bucles y recursión sin fin.
/// Cada entrada que haya hecho fallar al fuzzer se añade aquí como regresión.
const corpus = [_][]const u8{
    "\"sin cerrar",
    "imprimir(\"hola",
    "\"escape \\",
    "\"\\q\\u{zz}\\x\"",
    "\"\\n\\t\\\"\\\\\" + \"\\0\"",
    "si verdadero\n\timprimir(1)\n        imprimir(2)\n  fin",
    "\t \t\r\n \t\n\r\r\n  x = 1",
    "(" ** 3000,
    "[" ** 3000 ++ "]" ** 3000,
    "x = " ++ "-" ** 3000 ++ "1",
    "x = " ++ "(1 + " ** 1000 ++ "1" ++ ")" ** 1000,
    "x = 99999999999999999999999999999999999999999999",
    "x = 1e999999\nimprimir(x)",
    "x = 0x\ny = 0b2\nz = 1.2.3\nw = .5",
    "x = 9223372036854775807 + 1\nimprimir(x * x)",
    "x = -9223372036854775808 / -1\nimprimir(x % -1)",
    "\xff\xfe\xc0\x80 = 1\n\"\xed\xa0\x80\"",
    "\xEF\xBB\xBF\xEF\xBB",
    "fin\nfin\nfin",
    "funcion f(\nfin",
    "si x\nsino\nsino\nfin fin",
    "mientras verdadero\nfin",
    "funcion f()\n    retornar f()\nfin\nf()",
    "x = \"a\"\nmientras verdadero\n    x = x + x\nfin",
    "intentar\n    lanzar 1\ncapturar (e)\n    lanzar e\nfin",
    "clase A\n    funcion nuevo()\n        retornar A()\n    fin\nfin\nA()",
    "x = [1]\nmientras verdadero\n    agregar(x, x)\nfin",
    "imprimir(rango(0, 999999999999))",
    "\x00\x00\x00",
    "# comentario sin salto de linea",
    "a.b.c.d.e.f = 1\na[0][1][2] = 3",
    "importar sistema\nsistema.leer_archivo(\"/etc/passwd\")",
};

test "fuzz: corpus semilla" {
    try std.testing.fuzz({}, probarUna, .{ .corpus = &corpus });
}

test "fuzz: cada entrada del corpus recorre toda la tuberia" {
    for (corpus) |entrada| try recorrer(entrada);
}

test "fuzz: mutaciones pseudoaleatorias del corpus" {
    // Windows cannot run Zig's coverage-guided fuzzer yet (build_runner: "--fuzz not yet
    // implemented for windows"), so this deterministic mutator is the fallback; raise the
    // iteration count with `zig build fuzz -Dfuzz-iter=N`.
    var prng = std.Random.DefaultPrng.init(0xA14A);
    const rnd = prng.random();
    var buf: [max_entrada]u8 = undefined;
    var i: usize = 0;
    while (i < opciones.iteraciones) : (i += 1) {
        const base = corpus[rnd.uintLessThan(usize, corpus.len)];
        const n = @min(base.len, max_entrada);
        @memcpy(buf[0..n], base[0..n]);
        var len: usize = n;
        const cambios = rnd.uintAtMost(usize, 8);
        for (0..cambios) |_| {
            switch (rnd.uintLessThan(u8, 4)) {
                0 => if (len > 0) {
                    buf[rnd.uintLessThan(usize, len)] = rnd.int(u8);
                },
                1 => if (len > 0) {
                    const pos = rnd.uintLessThan(usize, len);
                    std.mem.copyForwards(u8, buf[pos .. len - 1], buf[pos + 1 .. len]);
                    len -= 1;
                },
                2 => if (len < max_entrada) {
                    const pos = rnd.uintAtMost(usize, len);
                    std.mem.copyBackwards(u8, buf[pos + 1 .. len + 1], buf[pos..len]);
                    buf[pos] = rnd.int(u8);
                    len += 1;
                },
                else => {
                    // Splice a chunk of another seed to mix keywords across inputs.
                    const otro = corpus[rnd.uintLessThan(usize, corpus.len)];
                    const trozo = otro[0..@min(otro.len, 32)];
                    if (len + trozo.len <= max_entrada) {
                        const pos = rnd.uintAtMost(usize, len);
                        std.mem.copyBackwards(u8, buf[pos + trozo.len .. len + trozo.len], buf[pos..len]);
                        @memcpy(buf[pos .. pos + trozo.len], trozo);
                        len += trozo.len;
                    }
                },
            }
        }
        if (i % 20000 == 0 and i > 0) std.debug.print("fuzz: {d} iteraciones\n", .{i});
        recorrer(buf[0..len]) catch |e| {
            std.debug.print("entrada que falla (iteracion {d}): {any}\n", .{ i, buf[0..len] });
            return e;
        };
    }
}
