//! sistema.zig — Librería estándar `sistema` (E/S de archivos y salida del proceso). Solo en el CLI (con libc).

const std = @import("std");
const valores = @import("../valores.zig");
const Interprete = @import("../interprete.zig").Interprete;
const nucleo = @import("nucleo.zig");

const ErrorEjec = valores.ErrorEjec;
const Valor = valores.Valor;

// — Librería estándar: sistema (E/S) —

pub fn ioDe(interp: *Interprete) ErrorEjec!std.Io {
    return interp.io orelse interp.fallarCon(.E0316, "E/S no disponible en este contexto", .{});
}
pub fn sisLeerArchivo(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "leer_archivo espera (ruta)", .{});
    const ruta = try interp.comoTexto(args[0], "ruta");
    const io = try ioDe(interp);
    const cwd: std.Io.Dir = .cwd();
    const datos = cwd.readFileAlloc(io, ruta, interp.allocator, .limited(interp.limite_archivo)) catch |err| return interp.fallarCon(.E0316, "no se pudo leer '{s}': {s}", .{ ruta, @errorName(err) });
    try interp.registrarGc(.{ .texto = datos });
    return .{ .texto = datos };
}
pub fn sisEscribirArchivo(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 2) return interp.fallarCon(.E0308, "escribir_archivo espera (ruta, contenido)", .{});
    const ruta = try interp.comoTexto(args[0], "ruta");
    const contenido = try interp.comoTexto(args[1], "contenido");
    const io = try ioDe(interp);
    const cwd: std.Io.Dir = .cwd();
    cwd.writeFile(io, .{ .sub_path = ruta, .data = contenido }) catch |err| return interp.fallarCon(.E0316, "no se pudo escribir '{s}': {s}", .{ ruta, @errorName(err) });
    return .nulo;
}
pub fn sisExiste(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "existe espera (ruta)", .{});
    const ruta = try interp.comoTexto(args[0], "ruta");
    const io = try ioDe(interp);
    const cwd: std.Io.Dir = .cwd();
    const f = cwd.openFile(io, ruta, .{}) catch return .{ .logico = false };
    f.close(io);
    return .{ .logico = true };
}
pub fn sisSalir(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len > 1) return interp.fallarCon(.E0308, "salir espera () o (codigo)", .{});
    const valor: i64 = if (args.len == 1) try nucleo.enteroArg(interp, args[0]) else 0;
    if (valor < 0 or valor > 255) return interp.fallarCon(.E0319, "salir: el código debe estar entre 0 y 255, recibió {d}", .{valor});
    const codigo: u8 = @intCast(valor);
    if (interp.io) |io| std.Io.File.stdout().writeStreamingAll(io, interp.salida.items) catch {};
    std.process.exit(codigo);
}
