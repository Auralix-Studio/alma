//! cadena.zig — Librería estándar `cadena` (dividir, unir, reemplazar, mayúsculas, recortar, búsqueda).

const std = @import("std");
const valores = @import("../valores.zig");
const Interprete = @import("../interprete.zig").Interprete;

const Buffer = std.ArrayListUnmanaged(u8);
const ErrorEjec = valores.ErrorEjec;
const Valor = valores.Valor;

// — Librería estándar: cadena (texto) —

pub fn cadDividir(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 2) return interp.fallarCon(.E0308, "dividir espera (texto, separador)", .{});
    const s = try interp.comoTexto(args[0], "texto");
    const sep = try interp.comoTexto(args[1], "separador");
    const lst = try interp.nuevaLista();
    if (sep.len == 0) {
        try lst.append(interp.allocator, .{ .texto = s });
        return .{ .lista = lst };
    }
    var it = std.mem.splitSequence(u8, s, sep);
    while (it.next()) |parte| try lst.append(interp.allocator, .{ .texto = try interp.copiarTexto(parte) });
    return .{ .lista = lst };
}
pub fn cadUnir(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 2) return interp.fallarCon(.E0308, "unir espera (lista, separador)", .{});
    const lst = try interp.comoLista(args[0], "unir");
    const sep = try interp.comoTexto(args[1], "separador");
    var out: Buffer = .empty;
    defer out.deinit(interp.allocator);
    for (lst.items, 0..) |item, k| {
        if (k > 0) try out.appendSlice(interp.allocator, sep);
        try out.appendSlice(interp.allocator, try interp.comoTexto(item, "elemento"));
    }
    return .{ .texto = try interp.copiarTexto(out.items) };
}
pub fn cadReemplazar(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 3) return interp.fallarCon(.E0308, "reemplazar espera (texto, viejo, nuevo)", .{});
    const s = try interp.comoTexto(args[0], "texto");
    const viejo = try interp.comoTexto(args[1], "viejo");
    const nuevo = try interp.comoTexto(args[2], "nuevo");
    if (viejo.len == 0) return .{ .texto = s };
    const reemplazado = try std.mem.replaceOwned(u8, interp.allocator, s, viejo, nuevo);
    try interp.registrarGc(.{ .texto = reemplazado });
    return .{ .texto = reemplazado };
}
pub fn cadMayusculas(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "mayusculas espera 1 argumento", .{});
    const s = try interp.comoTexto(args[0], "texto");
    const buf = try interp.allocator.alloc(u8, s.len);
    _ = std.ascii.upperString(buf, s);
    try interp.registrarGc(.{ .texto = buf });
    return .{ .texto = buf };
}
pub fn cadMinusculas(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "minusculas espera 1 argumento", .{});
    const s = try interp.comoTexto(args[0], "texto");
    const buf = try interp.allocator.alloc(u8, s.len);
    _ = std.ascii.lowerString(buf, s);
    try interp.registrarGc(.{ .texto = buf });
    return .{ .texto = buf };
}
pub fn cadContiene(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 2) return interp.fallarCon(.E0308, "contiene espera (texto, subcadena)", .{});
    const s = try interp.comoTexto(args[0], "texto");
    const sub = try interp.comoTexto(args[1], "subcadena");
    return .{ .logico = std.mem.indexOf(u8, s, sub) != null };
}
pub fn cadRecortar(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "recortar espera 1 argumento", .{});
    const s = try interp.comoTexto(args[0], "texto");
    return .{ .texto = try interp.copiarTexto(std.mem.trim(u8, s, " \t\r\n")) };
}
pub fn cadEmpiezaCon(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 2) return interp.fallarCon(.E0308, "empieza_con espera (texto, prefijo)", .{});
    const s = try interp.comoTexto(args[0], "texto");
    const p = try interp.comoTexto(args[1], "prefijo");
    return .{ .logico = std.mem.startsWith(u8, s, p) };
}
pub fn cadTerminaCon(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 2) return interp.fallarCon(.E0308, "termina_con espera (texto, sufijo)", .{});
    const s = try interp.comoTexto(args[0], "texto");
    const p = try interp.comoTexto(args[1], "sufijo");
    return .{ .logico = std.mem.endsWith(u8, s, p) };
}
