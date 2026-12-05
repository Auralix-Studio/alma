//! matematicas.zig — Librería estándar `matematicas` (raíz, potencia, redondeo, mínimo/máximo, aleatorio).

const std = @import("std");
const valores = @import("../valores.zig");
const Interprete = @import("../interprete.zig").Interprete;

const ErrorEjec = valores.ErrorEjec;
const Valor = valores.Valor;
const comoDecimal = valores.comoDecimal;

// — Librería estándar: matematicas —

pub fn decArg(interp: *Interprete, v: Valor, ctx: []const u8) ErrorEjec!f64 {
    return comoDecimal(v) orelse interp.fallarCon(.E0309, "{s} espera un número", .{ctx});
}

/// Conversión comprobada: NaN, infinitos y valores fuera de i64 son errores de Alma
/// (un @intFromFloat fuera de rango aborta el proceso o es comportamiento indefinido).
pub fn decimalAEntero(interp: *Interprete, d: f64, ctx: []const u8) ErrorEjec!i64 {
    const limite: f64 = 9223372036854775808.0; // 2^63
    if (!std.math.isFinite(d) or d >= limite or d < -limite) return interp.fallarCon(.E0303, "{s}: el resultado no cabe en un entero", .{ctx});
    return @intFromFloat(d);
}

pub fn matRaiz(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "raiz espera 1 argumento", .{});
    return .{ .decimal = @sqrt(try decArg(interp, args[0], "raiz")) };
}
pub fn matPotencia(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 2) return interp.fallarCon(.E0308, "potencia espera 2 argumentos", .{});
    return .{ .decimal = std.math.pow(f64, try decArg(interp, args[0], "potencia"), try decArg(interp, args[1], "potencia")) };
}
pub fn matAbsoluto(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "absoluto espera 1 argumento", .{});
    return switch (args[0]) {
        .entero => |n| if (n == std.math.minInt(i64)) interp.fallarCon(.E0303, "desbordamiento de entero", .{}) else .{ .entero = if (n < 0) -n else n },
        .decimal => |d| .{ .decimal = @abs(d) },
        else => interp.fallarCon(.E0309, "absoluto espera un número", .{}),
    };
}
pub fn matPiso(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "piso espera 1 argumento", .{});
    return .{ .entero = try decimalAEntero(interp, @floor(try decArg(interp, args[0], "piso")), "piso") };
}
pub fn matTecho(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "techo espera 1 argumento", .{});
    return .{ .entero = try decimalAEntero(interp, @ceil(try decArg(interp, args[0], "techo")), "techo") };
}
pub fn matRedondear(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "redondear espera 1 argumento", .{});
    return .{ .entero = try decimalAEntero(interp, @round(try decArg(interp, args[0], "redondear")), "redondear") };
}
pub fn matMinimo(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 2) return interp.fallarCon(.E0308, "minimo espera 2 argumentos", .{});
    return if (try decArg(interp, args[0], "minimo") <= try decArg(interp, args[1], "minimo")) args[0] else args[1];
}
pub fn matMaximo(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 2) return interp.fallarCon(.E0308, "maximo espera 2 argumentos", .{});
    return if (try decArg(interp, args[0], "maximo") >= try decArg(interp, args[1], "maximo")) args[0] else args[1];
}
/// Semilla usada en wasm/freestanding cuando el anfitrión no fija ninguna: ahí no hay
/// fuente de entropía, y una dirección de pila (lo de antes) es igual de predecible.
const semilla_sin_entropia: u64 = 0x9E3779B97F4A7C15;

/// Entropía del sistema si existe; si no, la constante fija documentada arriba.
fn semillaPorDefecto(interp: *Interprete) u64 {
    if (comptime @import("builtin").os.tag == .freestanding) return semilla_sin_entropia;
    var bytes: [8]u8 = undefined;
    // Se reutiliza el Io del anfitrión; sin él, el Io monohilo global basta para pedir entropía.
    const io = interp.io orelse std.Io.Threaded.global_single_threaded.io();
    io.random(&bytes);
    return std.mem.readInt(u64, &bytes, .little);
}
pub fn matAleatorio(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    _ = args;
    if (interp.prng == null) interp.prng = std.Random.DefaultPrng.init(interp.semilla_aleatoria orelse semillaPorDefecto(interp));
    const p = &interp.prng.?;
    return .{ .decimal = p.random().float(f64) };
}
