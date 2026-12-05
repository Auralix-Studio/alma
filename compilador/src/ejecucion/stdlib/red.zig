//! red.zig — Librería estándar `red` (cliente HTTP/HTTPS con límites). Solo en el CLI (con libc).

const std = @import("std");
const valores = @import("../valores.zig");
const Interprete = @import("../interprete.zig").Interprete;
const sistema = @import("sistema.zig");

const Buffer = std.ArrayListUnmanaged(u8);
const ErrorEjec = valores.ErrorEjec;
const Valor = valores.Valor;

// — Librería estándar: red (cliente HTTP/HTTPS) —

/// Realiza una petición HTTP y devuelve un diccionario {estado, ok, cuerpo}.
/// El cuerpo de la respuesta se acota a `interp.limite_red` bytes (StreamTooLong).
/// La librería std 0.16 no expone un timeout de petición en std.http.Client: ver
/// docs/propuestas/PROPUESTA-RED-TLS.md; `limites.red_timeout_ms` queda reservado.
pub fn redPeticion(interp: *Interprete, url: []const u8, metodo: std.http.Method, payload: ?[]const u8, extra: []const std.http.Header) ErrorEjec!Valor {
    const io = try sistema.ioDe(interp);
    const gpa = interp.arena.child_allocator;

    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();

    const respuesta = peticionAcotada(&client, gpa, url, metodo, payload, extra, interp.limite_red) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StreamTooLong => return interp.fallar("la respuesta de '{s}' supera el límite de {d} bytes", .{ url, interp.limite_red }),
        else => return interp.fallar("error de red al pedir '{s}': {s}", .{ url, @errorName(err) }),
    };
    defer gpa.free(respuesta.cuerpo);

    const codigo: i64 = @intFromEnum(respuesta.estado);
    const cuerpo = try interp.copiarTexto(respuesta.cuerpo);

    const d = try interp.nuevoDiccionario();
    try d.put(interp.allocator, "estado", .{ .entero = codigo });
    try d.put(interp.allocator, "ok", .{ .logico = codigo >= 200 and codigo < 300 });
    try d.put(interp.allocator, "cuerpo", .{ .texto = cuerpo });
    return .{ .diccionario = d };
}

/// Igual que std.http.Client.fetch, pero lee el cuerpo con un tope de bytes en
/// lugar de acumularlo sin límite.
pub fn peticionAcotada(
    client: *std.http.Client,
    gpa: std.mem.Allocator,
    url: []const u8,
    metodo: std.http.Method,
    payload: ?[]const u8,
    extra: []const std.http.Header,
    limite: usize,
) !struct { estado: std.http.Status, cuerpo: []u8 } {
    const uri = try std.Uri.parse(url);
    var req = try client.request(metodo, uri, .{
        .redirect_behavior = if (payload == null) @enumFromInt(3) else .unhandled,
        .extra_headers = extra,
        .keep_alive = false,
    });
    defer req.deinit();

    if (payload) |datos| {
        req.transfer_encoding = .{ .content_length = datos.len };
        var body = try req.sendBodyUnflushed(&.{});
        try body.writer.writeAll(datos);
        try body.end();
        try req.connection.?.flush();
    } else {
        try req.sendBodiless();
    }

    var redirect_buffer: [8 * 1024]u8 = undefined;
    var response = try req.receiveHead(if (payload == null) &redirect_buffer else &.{});
    const estado = response.head.status;

    const decompress_buffer: []u8 = switch (response.head.content_encoding) {
        .identity => &.{},
        .zstd => try gpa.alloc(u8, std.compress.zstd.default_window_len),
        .deflate, .gzip => try gpa.alloc(u8, std.compress.flate.max_window_len),
        .compress => return error.UnsupportedCompressionMethod,
    };
    defer gpa.free(decompress_buffer);

    var transfer_buffer: [64]u8 = undefined;
    var decompress: std.http.Decompress = undefined;
    const reader = response.readerDecompressing(&transfer_buffer, &decompress, decompress_buffer);
    const cuerpo = reader.allocRemaining(gpa, .limited(limite)) catch |err| switch (err) {
        error.ReadFailed => return response.bodyErr().?,
        else => |e| return e,
    };
    return .{ .estado = estado, .cuerpo = cuerpo };
}

/// Convierte un diccionario Alma (nombre -> valor texto) en cabeceras HTTP.
/// Rechaza nombres vacíos o con ':' y cualquier CR/LF: evita inyección de
/// cabeceras y los assert de std.http.Client que abortarían el proceso.
pub fn cabecerasDe(interp: *Interprete, v: Valor) ErrorEjec![]const std.http.Header {
    const d = switch (v) {
        .diccionario => |dd| dd,
        else => return interp.fallar("las cabeceras deben ser un diccionario", .{}),
    };
    const hs = try interp.allocator.alloc(std.http.Header, d.count());
    errdefer interp.allocator.free(hs);
    for (d.keys(), 0..) |k, i| {
        const valor = try interp.comoTexto(d.get(k).?, "valor de cabecera");
        if (k.len == 0 or std.mem.indexOfAny(u8, k, ":\r\n") != null)
            return interp.fallar("nombre de cabecera inválido: '{s}'", .{k});
        if (std.mem.indexOfAny(u8, valor, "\r\n") != null)
            return interp.fallar("el valor de la cabecera '{s}' contiene un salto de línea", .{k});
        hs[i] = .{ .name = k, .value = valor };
    }
    return hs;
}

pub fn redObtener(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len < 1 or args.len > 2) return interp.fallar("obtener espera (url) o (url, cabeceras)", .{});
    const url = try interp.comoTexto(args[0], "url");
    const extra: []const std.http.Header = if (args.len == 2) try cabecerasDe(interp, args[1]) else &.{};
    defer if (args.len == 2) interp.allocator.free(extra);
    return redPeticion(interp, url, .GET, null, extra);
}

pub fn redPublicar(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len < 2 or args.len > 3) return interp.fallar("publicar espera (url, cuerpo) o (url, cuerpo, cabeceras)", .{});
    const url = try interp.comoTexto(args[0], "url");
    const cuerpo = try interp.comoTexto(args[1], "cuerpo");
    if (args.len == 3) {
        const extra = try cabecerasDe(interp, args[2]);
        defer interp.allocator.free(extra);
        return redPeticion(interp, url, .POST, cuerpo, extra);
    }
    const headers = [_]std.http.Header{.{ .name = "content-type", .value = "application/json" }};
    return redPeticion(interp, url, .POST, cuerpo, &headers);
}

pub fn redCodificarUrl(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallar("codificar_url espera (texto)", .{});
    const txt = try interp.comoTexto(args[0], "texto");
    var out: Buffer = .empty;
    defer out.deinit(interp.allocator);
    for (txt) |c| {
        switch (c) {
            'A'...'Z', 'a'...'z', '0'...'9', '-', '_', '.', '~' => try out.append(interp.allocator, c),
            else => {
                const hex = "0123456789ABCDEF";
                try out.appendSlice(interp.allocator, &[_]u8{ '%', hex[c >> 4], hex[c & 0xf] });
            },
        }
    }
    return .{ .texto = try interp.copiarTexto(out.items) };
}
