//! Embeddable engine entry point (spike): one C ABI shared by `alma.wasm`
//! and `libalma` (Flutter dart:ffi). The host owns every returned buffer and
//! must hand it back to `alma_liberar`, because Dart and JS cannot free Zig memory.
const std = @import("std");
const builtin = @import("builtin");
const lexer = @import("lexico/lexer.zig");
const parser = @import("sintaxis/parser.zig");
const interprete = @import("ejecucion/interprete.zig");

// No libc in either target: Android gets the multi-threaded allocator because
// Flutter calls in from a background isolate.
const gpa: std.mem.Allocator = if (builtin.cpu.arch.isWasm()) std.heap.wasm_allocator else std.heap.smp_allocator;

/// Hosts write the source here before calling `alma_ejecutar`.
export fn alma_reservar(len: usize) ?[*]u8 {
    const buf = gpa.alloc(u8, len) catch return null;
    return buf.ptr;
}

export fn alma_liberar(ptr: [*]u8, len: usize) void {
    gpa.free(ptr[0..len]);
}

/// Learner code always runs with a budget. Measured on alma.wasm in Node, 5 M steps
/// take well under a second, so an infinite loop fails fast instead of freezing the UI.
const pasos_por_defecto: u32 = 5_000_000;
const memoria_por_defecto: u32 = 64 * 1024 * 1024;

/// Runs `fuente` and returns a JSON document
/// `{ok, salida, error, linea, columna, limite, pasos}`; its length goes to `*largo_salida`.
/// `limite_pasos` and `limite_memoria` (bytes) use the defaults when 0. They are u32 so
/// JavaScript passes plain numbers instead of BigInt.
export fn alma_ejecutar(fuente_ptr: [*]const u8, fuente_len: usize, limite_pasos: u32, limite_memoria: u32, largo_salida: *usize) ?[*]u8 {
    const json = ejecutar(fuente_ptr[0..fuente_len], .{
        .pasos = if (limite_pasos == 0) pasos_por_defecto else limite_pasos,
        .memoria = if (limite_memoria == 0) memoria_por_defecto else limite_memoria,
    }) catch return null;
    largo_salida.* = json.len;
    return json.ptr;
}

const Limites = struct { pasos: u32, memoria: u32 };

fn ejecutar(fuente: []const u8, lim: Limites) ![]u8 {
    var arena_estado = std.heap.ArenaAllocator.init(gpa);
    defer arena_estado.deinit();
    const arena = arena_estado.allocator();

    var salida: []const u8 = "";
    var mensaje: ?[]const u8 = null;
    var linea: usize = 0;
    var columna: usize = 0;
    var limite = false;
    var pasos: u64 = 0;

    if (lexer.tokenizar(arena, fuente)) |tokens| {
        var p = parser.Parser.init(arena, tokens);
        if (p.parsePrograma()) |programa| {
            var interp = try interprete.Interprete.init(gpa);
            defer interp.deinit();
            interp.limite_pasos = lim.pasos;
            interp.limite_memoria = lim.memoria;
            interp.ejecutar(programa) catch |err| {
                limite = err == error.LimiteExcedido;
                mensaje = interp.diag orelse "error de ejecución";
                linea = interp.diag_pos.linea;
                columna = interp.diag_pos.columna;
            };
            pasos = interp.pasos;
            salida = try arena.dupe(u8, interp.textoSalida());
            if (mensaje) |m| mensaje = try arena.dupe(u8, m);
        } else |_| {
            if (p.diag) |d| {
                mensaje = d.mensaje;
                linea = d.linea;
                columna = d.columna;
            } else mensaje = "error de sintaxis";
        }
    } else |_| mensaje = "error léxico";

    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    var js: std.json.Stringify = .{ .writer = &out.writer };
    try js.write(.{ .ok = mensaje == null, .salida = salida, .@"error" = mensaje, .linea = linea, .columna = columna, .limite = limite, .pasos = pasos });
    return out.toOwnedSlice();
}
