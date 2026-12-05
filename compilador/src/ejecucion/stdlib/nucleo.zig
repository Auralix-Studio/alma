//! nucleo.zig — Funciones nativas globales de Alma (imprimir, rango, longitud, claves, tiene, agregar, texto, error).
//! Se registran en el entorno global al iniciar el intérprete.

const std = @import("std");
const valores = @import("../valores.zig");
const Interprete = @import("../interprete.zig").Interprete;

const Buffer = std.ArrayListUnmanaged(u8);
const ErrorEjec = valores.ErrorEjec;
const Valor = valores.Valor;

// — Funciones nativas (librería estándar embrionaria) —

pub fn nativaImprimir(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    // Una línea que falla a mitad del formateo no deja fragmentos en la salida.
    const inicio = interp.salida.items.len;
    errdefer interp.salida.items.len = inicio;
    for (args, 0..) |arg, i| {
        if (i > 0) try interp.salida.append(interp.allocator, ' ');
        try interp.formatearValor(&interp.salida, arg);
    }
    try interp.salida.append(interp.allocator, '\n');
    if (interp.destino_salida) |destino| {
        defer interp.salida.clearRetainingCapacity();
        destino.escribir(destino.contexto, interp.salida.items) catch
            return interp.fallarCon(.E0318, "no se pudo escribir la salida", .{});
    }
    return .nulo;
}

/// rango(n) → [0, 1, …, n-1];  rango(a, b) → [a, …, b-1].
pub fn nativaRango(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    var inicio: i64 = 0;
    var fin: i64 = 0;
    if (args.len == 1) {
        fin = try enteroArg(interp, args[0]);
    } else if (args.len == 2) {
        inicio = try enteroArg(interp, args[0]);
        fin = try enteroArg(interp, args[1]);
    } else {
        return interp.fallarCon(.E0308, "rango espera 1 o 2 argumentos", .{});
    }
    // Check the size up front: the memory limit is only enforced at safe points, so
    // rango(0, 10^12) would otherwise exhaust the host before the next check.
    const largo: u64 = if (fin > inicio) @as(u64, @intCast(fin -% inicio)) else 0;
    if (interp.limite_memoria) |tope| {
        const bytes = std.math.mul(u64, largo, @sizeOf(Valor)) catch std.math.maxInt(u64);
        if (bytes > tope -| interp.memoria_gc.bytes) return interp.fallarLimite(.E0403, "se superó el límite de memoria de {d} KB", .{tope / 1024});
    }
    const lst = try interp.nuevaLista();
    try lst.ensureTotalCapacity(interp.allocator, std.math.cast(usize, largo) orelse return error.OutOfMemory);
    var k = inicio;
    while (k < fin) : (k += 1) try lst.append(interp.allocator, .{ .entero = k });
    return .{ .lista = lst };
}

/// longitud(lista) o longitud(texto) → entero.
pub fn nativaLongitud(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "longitud espera 1 argumento", .{});
    return switch (args[0]) {
        .lista => |l| .{ .entero = @intCast(l.items.len) },
        .texto => |t| .{ .entero = @intCast(t.len) },
        .diccionario => |d| .{ .entero = @intCast(d.count()) },
        else => interp.fallarCon(.E0309, "longitud espera una lista, texto o diccionario", .{}),
    };
}

/// claves(diccionario) → lista de las claves (texto), en orden de inserción.
pub fn nativaClaves(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "claves espera 1 argumento", .{});
    const d = switch (args[0]) {
        .diccionario => |dd| dd,
        else => return interp.fallarCon(.E0309, "claves espera un diccionario", .{}),
    };
    const lst = try interp.nuevaLista();
    for (d.keys()) |k| try lst.append(interp.allocator, .{ .texto = k });
    return .{ .lista = lst };
}

/// tiene(diccionario, clave) → verdadero si la clave existe.
pub fn nativaTiene(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 2) return interp.fallarCon(.E0308, "tiene espera (diccionario, clave)", .{});
    const d = switch (args[0]) {
        .diccionario => |dd| dd,
        else => return interp.fallarCon(.E0309, "tiene espera un diccionario", .{}),
    };
    const clave = try interp.comoTexto(args[1], "clave");
    return .{ .logico = d.get(clave) != null };
}

/// agregar(lista, valor) → añade al final (muta la lista); devuelve nulo.
pub fn nativaAgregar(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 2) return interp.fallarCon(.E0308, "agregar espera (lista, valor)", .{});
    const lst = try interp.comoLista(args[0], "agregar");
    try lst.append(interp.allocator, try interp.copiarValor(args[1]));
    return .nulo;
}

pub fn enteroArg(interp: *Interprete, v: Valor) ErrorEjec!i64 {
    return switch (v) {
        .entero => |n| n,
        else => interp.fallarCon(.E0309, "se esperaba un entero", .{}),
    };
}

/// texto(valor) → representación textual del valor.
pub fn nativaTexto(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "texto espera 1 argumento", .{});
    var buf: Buffer = .empty;
    defer buf.deinit(interp.allocator);
    try interp.formatearValor(&buf, args[0]);
    return .{ .texto = try interp.copiarTexto(buf.items) };
}

/// error(mensaje) → construye un valor de error (para `lanzar`).
pub fn nativaError(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "error espera 1 argumento (el mensaje)", .{});
    const msg = try interp.comoTexto(args[0], "mensaje de error");
    return .{ .falla = try interp.crearFalla(msg) };
}
