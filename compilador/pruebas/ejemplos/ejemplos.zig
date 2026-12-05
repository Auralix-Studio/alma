//! Runner de pruebas de ejemplos: ejecuta con el intérprete cada `ejemplos/**/<nombre>.alma`
//! que tenga un `<nombre>.salida` al lado y compara stdout byte a byte (normalizando \r\n a \n).
//! Los ejemplos sin `.salida` (red, interactivos, aleatorios, módulos auxiliares) se omiten.
//! Los programas se ejecutan con directorio de trabajo `<dir-trabajo>` (algunos crean archivos).
//!
//! Uso: ejemplos <alma> <dir-ejemplos> <dir-trabajo>   (lo invoca `zig build ejemplos`)

const std = @import("std");

const timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(60), .clock = .awake } };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 4) {
        std.debug.print("Uso: ejemplos <alma> <dir-ejemplos> <dir-trabajo>\n", .{});
        std.process.exit(2);
    }
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, args[3]);
    const trabajo = try cwd.realPathFileAlloc(io, args[3], arena);
    const alma = try cwd.realPathFileAlloc(io, args[1], arena);
    const raiz = try cwd.realPathFileAlloc(io, args[2], arena);

    var rutas: std.ArrayListUnmanaged([]const u8) = .empty;
    {
        var dir = try cwd.openDir(io, raiz, .{ .iterate = true });
        defer dir.close(io);
        var walker = try dir.walk(arena);
        while (try walker.next(io)) |e| {
            if (e.kind != .file or !std.mem.endsWith(u8, e.path, ".salida")) continue;
            try rutas.append(arena, try arena.dupe(u8, e.path[0 .. e.path.len - ".salida".len]));
        }
    }
    std.mem.sort([]const u8, rutas.items, {}, menorQue);

    var aprobados: usize = 0;
    var fallidos: usize = 0;
    for (rutas.items) |rel| {
        const fuente = try std.fmt.allocPrint(arena, "{s}{c}{s}.alma", .{ raiz, std.fs.path.sep, rel });
        const salida = try std.fmt.allocPrint(arena, "{s}{c}{s}.salida", .{ raiz, std.fs.path.sep, rel });
        const esperado = try normalizar(arena, try cwd.readFileAlloc(io, salida, arena, .limited(1 << 24)));
        const r = std.process.run(arena, io, .{
            .argv = &.{ alma, "ejecutar", fuente },
            .cwd = .{ .path = trabajo },
            .timeout = timeout,
        }) catch |err| {
            std.debug.print("FALLA {s}: {s}\n", .{ rel, @errorName(err) });
            fallidos += 1;
            continue;
        };
        const obtenido = try normalizar(arena, r.stdout);
        const codigo_ok = switch (r.term) {
            .exited => |c| c == 0,
            else => false,
        };
        if (!codigo_ok) {
            std.debug.print("FALLA {s}: terminó con error\n  stderr: {s}\n", .{ rel, r.stderr });
            fallidos += 1;
        } else if (!std.mem.eql(u8, obtenido, esperado)) {
            const i = std.mem.findDiff(u8, obtenido, esperado) orelse 0;
            const desde = i -| 20;
            std.debug.print("FALLA {s}: stdout difiere en el byte {d}\n  obtenido: {f}\n  esperado: {f}\n", .{
                rel,
                i,
                std.zig.fmtString(obtenido[@min(desde, obtenido.len)..@min(i + 40, obtenido.len)]),
                std.zig.fmtString(esperado[@min(desde, esperado.len)..@min(i + 40, esperado.len)]),
            });
            fallidos += 1;
        } else {
            std.debug.print("ok    {s}\n", .{rel});
            aprobados += 1;
        }
    }
    std.debug.print("\nPruebas de ejemplos: {d} aprobados, {d} fallidos.\n", .{ aprobados, fallidos });
    if (fallidos != 0 or aprobados == 0) std.process.exit(1);
}

fn normalizar(arena: std.mem.Allocator, datos: []const u8) ![]const u8 {
    return std.mem.replaceOwned(u8, arena, datos, "\r\n", "\n");
}

fn menorQue(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}
