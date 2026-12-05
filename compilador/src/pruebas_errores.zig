//! pruebas_errores.zig — Cada código de errores.zig tiene un ejemplo mínimo que debe
//! producirlo de verdad, así la tabla de docs/especificacion/08-errores.md no se desfasa.
const std = @import("std");
const lexer = @import("lexico/lexer.zig");
const parser = @import("sintaxis/parser.zig");
const analizador = @import("semantica/analizador.zig");
const interprete = @import("ejecucion/interprete.zig");
const errores = @import("errores.zig");
const Codigo = errores.Codigo;

/// Runs the pipeline up to the stage that owns `etapa` and returns the first code reported.
/// The analyzer only runs for E02xx: for runtime codes the program must reach the
/// interpreter (as it does in the embeddable engine, which does not analyze).
fn codigoDe(fuente: []const u8, etapa: Codigo.Grupo) !?Codigo {
    const alloc = std.testing.allocator;
    const toks = try lexer.tokenizar(alloc, fuente);
    defer alloc.free(toks);
    var p = parser.Parser.init(alloc, toks);
    defer p.deinit();
    const programa = p.parsePrograma() catch |err| switch (err) {
        error.ErrorSintaxis => return p.diag.?.codigo,
        else => return err,
    };
    if (etapa == .sintaxis) return null;
    if (etapa == .semantica) {
        var an = analizador.Analizador.init(alloc);
        defer an.deinit();
        const diags = try an.analizar(programa);
        return if (diags.len > 0) diags[0].codigo else null;
    }
    var interp = try interprete.Interprete.init(alloc);
    defer interp.deinit();
    interp.limite_pasos = 200_000;
    interp.limite_memoria = 1024 * 1024;
    interp.ejecutar(programa) catch |err| switch (err) {
        error.ErrorEjecucion, error.LimiteExcedido => return interp.diag_codigo,
        else => return err,
    };
    return null;
}

test "cada ejemplo de la tabla produce su código" {
    // Report every mismatch before failing, so one run shows all the broken examples.
    var fallos: usize = 0;
    for (std.enums.values(Codigo)) |c| {
        if (c.ejemplo().len == 0) continue;
        const obtenido = try codigoDe(c.ejemplo(), c.grupo());
        if (obtenido != c) {
            fallos += 1;
            std.debug.print("ejemplo de {s} produjo {s}\n", .{ c.texto(), if (obtenido) |o| o.texto() else "nada" });
        }
    }
    try std.testing.expectEqual(@as(usize, 0), fallos);
}

test "casos representativos: sintaxis, semántica, ejecución, límite e importar" {
    try std.testing.expectEqual(@as(?Codigo, .E0103), try codigoDe("x = \"abc", .sintaxis));
    try std.testing.expectEqual(@as(?Codigo, .E0210), try codigoDe("imprimir(nada)", .semantica));
    try std.testing.expectEqual(@as(?Codigo, .E0203), try codigoDe("fijo x = 1\nx = 2", .semantica));
    try std.testing.expectEqual(@as(?Codigo, .E0301), try codigoDe("imprimir(nada)", .ejecucion));
    try std.testing.expectEqual(@as(?Codigo, .E0302), try codigoDe("imprimir(4 % 0)", .ejecucion));
    try std.testing.expectEqual(@as(?Codigo, .E0402), try codigoDe("mientras verdadero\n    x = 1\nfin", .limites));
    try std.testing.expectEqual(@as(?Codigo, .E0404), try codigoDe("funcion f()\n    retornar f()\nfin\nf()", .limites));
    try std.testing.expectEqual(@as(?Codigo, .E0508), try codigoDe("importar inventado", .modulos));
    // A valid program reports nothing at any stage.
    try std.testing.expectEqual(@as(?Codigo, null), try codigoDe("x = 1\nimprimir(x)", .ejecucion));
}

test "la profundidad sintáctica excedida es E0401" {
    const fuente = "x = " ++ "(" ** 80 ++ "1" ++ ")" ** 80 ++ "\n";
    try std.testing.expectEqual(@as(?Codigo, .E0401), try codigoDe(fuente, .sintaxis));
}

test "intentar atrapa un error y el siguiente conserva su propio código" {
    const alloc = std.testing.allocator;
    const fuente = "intentar\n    imprimir(1 / 0)\ncapturar (e)\n    imprimir(e.mensaje)\nfin\nlanzar error(\"boom\")\n";
    const toks = try lexer.tokenizar(alloc, fuente);
    defer alloc.free(toks);
    var p = parser.Parser.init(alloc, toks);
    defer p.deinit();
    const programa = try p.parsePrograma();
    var interp = try interprete.Interprete.init(alloc);
    defer interp.deinit();
    try std.testing.expectError(error.ErrorEjecucion, interp.ejecutar(programa));
    try std.testing.expectEqual(Codigo.E0314, interp.diag_codigo);
}
