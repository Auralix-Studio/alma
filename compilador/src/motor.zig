//! Embeddable engine entry point (spike): one C ABI shared by `alma.wasm`
//! and `libalma` (Flutter dart:ffi). The host owns every returned buffer and
//! must hand it back to `alma_liberar`, because Dart and JS cannot free Zig memory.
const std = @import("std");
const builtin = @import("builtin");
const lexer = @import("lexico/lexer.zig");
const parser = @import("sintaxis/parser.zig");
const interprete = @import("ejecucion/interprete.zig");
const errores = @import("errores.zig");
const analizador = @import("semantica/analizador.zig");

// No libc in any target. The Android .so is single-threaded: it links no libc, so it
// cannot use thread-locals (`__tls_get_addr` is unresolved at dlopen) and smp_allocator
// needs them. Hosts must serialize calls (the Flutter app queues runs).
var asignador_unico: std.heap.DebugAllocator(.{ .safety = false, .thread_safe = false }) = .init;
const gpa: std.mem.Allocator = if (builtin.cpu.arch.isWasm())
    std.heap.wasm_allocator
else if (builtin.single_threaded)
    asignador_unico.allocator()
else
    std.heap.smp_allocator;

// The Android .so links no libc, yet std asks `getauxval` for the page size. Nothing
// in the process would bind it (the .so has no DT_NEEDED), so dlopen failed; this
// hidden definition reads /proc/self/auxv with raw syscalls and stays private to the .so.
comptime {
    if (builtin.os.tag == .linux and !builtin.link_libc and builtin.output_mode == .Lib)
        @export(&getauxvalPropio, .{ .name = "getauxval", .visibility = .hidden });
}

fn getauxvalPropio(tipo: usize) callconv(.c) usize {
    const linux = std.os.linux;
    const fd = linux.open("/proc/self/auxv", .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    if (linux.errno(fd) != .SUCCESS) return 0;
    defer _ = linux.close(@intCast(fd));
    var par: [2]usize = undefined;
    const bytes = std.mem.asBytes(&par);
    while (true) {
        const n = linux.read(@intCast(fd), bytes.ptr, bytes.len);
        if (linux.errno(n) != .SUCCESS or n != bytes.len or par[0] == 0) return 0;
        if (par[0] == tipo) return par[1];
    }
}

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
/// `{ok, salida, error, codigo, linea, columna, limite, pasos}` (`codigo` is e.g. "E0301", null when ok); its length goes to `*largo_salida`.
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
    var codigo: ?errores.Codigo = null;
    var linea: usize = 0;
    var columna: usize = 0;
    var limite = false;
    var pasos: u64 = 0;

    if (lexer.tokenizar(arena, fuente)) |tokens| {
        var p = parser.Parser.init(arena, tokens);
        if (p.parsePrograma()) |programa| {
            // Same static check as the CLI (`validarPrograma`): learner code that the
            // analyzer rejects (e.g. reassigning a `fijo`) must not run.
            var an = analizador.Analizador.init(arena);
            defer an.deinit();
            const diags = try an.analizar(programa);
            if (diags.len > 0) {
                mensaje = diags[0].mensaje;
                codigo = diags[0].codigo;
                linea = diags[0].pos.linea;
                columna = diags[0].pos.columna;
            } else {
                var interp = try interprete.Interprete.init(gpa);
                defer interp.deinit();
                interp.limite_pasos = lim.pasos;
                interp.limite_memoria = lim.memoria;
                interp.ejecutar(programa) catch |err| {
                    limite = err == error.LimiteExcedido;
                    mensaje = interp.diag orelse "error de ejecución";
                    codigo = interp.diag_codigo;
                    linea = interp.diag_pos.linea;
                    columna = interp.diag_pos.columna;
                };
                pasos = interp.pasos;
                salida = try arena.dupe(u8, interp.textoSalida());
                if (mensaje) |m| mensaje = try arena.dupe(u8, m);
            }
        } else |_| {
            if (p.diag) |d| {
                mensaje = d.mensaje;
                codigo = d.codigo;
                linea = d.linea;
                columna = d.columna;
            } else {
                mensaje = "error de sintaxis";
                codigo = .E0101;
            }
        }
    } else |_| {
        mensaje = "error léxico";
        codigo = .E0105;
    }

    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    var js: std.json.Stringify = .{ .writer = &out.writer };
    try js.write(.{ .ok = mensaje == null, .salida = salida, .@"error" = mensaje, .codigo = if (codigo) |c| c.texto() else null, .linea = linea, .columna = columna, .limite = limite, .pasos = pasos });
    return out.toOwnedSlice();
}

fn probar(fuente: []const u8) ![]u8 {
    return ejecutar(fuente, .{ .pasos = 100_000, .memoria = 1024 * 1024 });
}

test "el motor rechaza con el analizador lo que la CLI rechaza" {
    const json = try probar("funcion principal()\n    fijo MAX = 100\n    MAX = 200\nfin\nprincipal()\n");
    defer gpa.free(json);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"ok\":false") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"codigo\":\"E0203\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"salida\":\"\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"linea\":3") != null);
}

test "el motor ejecuta un programa válido con codigo null" {
    const json = try probar("imprimir(1 + 1)\n");
    defer gpa.free(json);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"ok\":true") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"codigo\":null") != null);
}
