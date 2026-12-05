//! red.zig — Librería estándar `red` (cliente HTTP/HTTPS con límites). Solo en el CLI (con libc).

const std = @import("std");
const valores = @import("../valores.zig");
const Interprete = @import("../interprete.zig").Interprete;
const sistema = @import("sistema.zig");
const limites = @import("../../limites.zig");

const Buffer = std.ArrayListUnmanaged(u8);
const ErrorEjec = valores.ErrorEjec;
const Valor = valores.Valor;

// — Librería estándar: red (cliente HTTP/HTTPS) —

/// Realiza una petición HTTP y devuelve un diccionario {estado, ok, cuerpo}.
/// El cuerpo de la respuesta se acota a `interp.limite_red` bytes (StreamTooLong).
/// std.http.Client 0.16 no tiene timeout total de petición, así que `peticionConPlazo`
/// la corre como tarea concurrente y la cancela si vence `limites.red_timeout_ms`.
pub fn redPeticion(interp: *Interprete, url: []const u8, metodo: std.http.Method, payload: ?[]const u8, extra: []const std.http.Header) ErrorEjec!Valor {
    const io = try sistema.ioDe(interp);
    const gpa = interp.arena.child_allocator;

    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();

    const respuesta = peticionConPlazo(&client, gpa, url, metodo, payload, extra, interp.limite_red, limites.red_timeout_ms) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Timeout => return interp.fallarCon(.E0320, "la petición de red superó el tiempo límite de {d} s", .{limites.red_timeout_ms / 1000}),
        error.StreamTooLong => return interp.fallarCon(.E0320, "la respuesta de '{s}' supera el límite de {d} bytes", .{ url, interp.limite_red }),
        else => return interp.fallarCon(.E0320, "error de red al pedir '{s}': {s}", .{ url, @errorName(err) }),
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

const Respuesta = struct { estado: std.http.Status, cuerpo: []u8 };

const ResultadoPlazo = union(enum) {
    peticion: anyerror!Respuesta,
    plazo: std.Io.Cancelable!void,
};

/// Corre `peticionAcotada` junto a un temporizador y devuelve `error.Timeout` si vence
/// primero. Cancelar la tarea interrumpe connect/lectura/TLS (puntos de cancelación de
/// std.Io), y `Select.cancel` espera a que termine antes de que el llamador libere el
/// cliente. Sin concurrencia disponible se pide sin plazo, como antes.
pub fn peticionConPlazo(
    client: *std.http.Client,
    gpa: std.mem.Allocator,
    url: []const u8,
    metodo: std.http.Method,
    payload: ?[]const u8,
    extra: []const std.http.Header,
    limite: usize,
    plazo_ms: u32,
) !Respuesta {
    const io = client.io;
    var buffer: [2]ResultadoPlazo = undefined;
    var sel = std.Io.Select(ResultadoPlazo).init(io, &buffer);
    sel.concurrent(.peticion, peticionAcotada, .{ client, gpa, url, metodo, payload, extra, limite }) catch |err| switch (err) {
        error.ConcurrencyUnavailable => return peticionAcotada(client, gpa, url, metodo, payload, extra, limite),
    };
    sel.concurrent(.plazo, esperarPlazo, .{ io, plazo_ms }) catch |err| switch (err) {
        error.ConcurrencyUnavailable => {
            sel.cancelDiscard(); // aborta la petición ya lanzada y reintenta sin plazo
            return peticionAcotada(client, gpa, url, metodo, payload, extra, limite);
        },
    };
    const primero = sel.await() catch |err| switch (err) {
        error.Canceled => {
            liberarRestos(&sel, gpa);
            return error.Canceled;
        },
    };
    liberarRestos(&sel, gpa);
    return switch (primero) {
        .peticion => |r| r,
        .plazo => error.Timeout,
    };
}

fn esperarPlazo(io: std.Io, ms: u32) std.Io.Cancelable!void {
    return io.sleep(.fromMilliseconds(ms), .awake);
}

/// Cancela la tarea restante; si era la petición y llegó a terminar, libera su cuerpo.
fn liberarRestos(sel: *std.Io.Select(ResultadoPlazo), gpa: std.mem.Allocator) void {
    while (sel.cancel()) |r| switch (r) {
        .peticion => |p| if (p) |ok| gpa.free(ok.cuerpo) else |_| {},
        .plazo => {},
    };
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
) !Respuesta {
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
        else => return interp.fallarCon(.E0309, "las cabeceras deben ser un diccionario", .{}),
    };
    const hs = try interp.allocator.alloc(std.http.Header, d.count());
    errdefer interp.allocator.free(hs);
    for (d.keys(), 0..) |k, i| {
        const valor = try interp.comoTexto(d.get(k).?, "valor de cabecera");
        if (k.len == 0 or std.mem.indexOfAny(u8, k, ":\r\n") != null)
            return interp.fallarCon(.E0309, "nombre de cabecera inválido: '{s}'", .{k});
        if (std.mem.indexOfAny(u8, valor, "\r\n") != null)
            return interp.fallarCon(.E0309, "el valor de la cabecera '{s}' contiene un salto de línea", .{k});
        hs[i] = .{ .name = k, .value = valor };
    }
    return hs;
}

pub fn redObtener(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len < 1 or args.len > 2) return interp.fallarCon(.E0308, "obtener espera (url) o (url, cabeceras)", .{});
    const url = try interp.comoTexto(args[0], "url");
    const extra: []const std.http.Header = if (args.len == 2) try cabecerasDe(interp, args[1]) else &.{};
    defer if (args.len == 2) interp.allocator.free(extra);
    return redPeticion(interp, url, .GET, null, extra);
}

pub fn redPublicar(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len < 2 or args.len > 3) return interp.fallarCon(.E0308, "publicar espera (url, cuerpo) o (url, cuerpo, cabeceras)", .{});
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
    if (args.len != 1) return interp.fallarCon(.E0308, "codificar_url espera (texto)", .{});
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
