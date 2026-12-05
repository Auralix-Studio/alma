//! bd.zig — Librería estándar `bd` (SQLite embebido) y el tipo de conexión que usa el intérprete. Solo en el CLI (con libc).

const std = @import("std");
const valores = @import("../valores.zig");
const Interprete = @import("../interprete.zig").Interprete;
const sistema = @import("sistema.zig");

const Diccionario = valores.Diccionario;
const ErrorEjec = valores.ErrorEjec;
const Lista = valores.Lista;
const Valor = valores.Valor;

/// SQLite embebido (amalgamación compilada en build.zig) para el módulo `bd`.
// The embedded engine (alma.wasm, libalma) builds without libc and runs learner code
// sandboxed, so `sistema`, `red` and `bd` (SQLite) only exist in the CLI. Lazy
// analysis keeps their native functions out of the embedded build.
pub const con_so = @import("builtin").link_libc;
pub const sqlite = if (con_so) @cImport(@cInclude("sqlite3.h")) else struct {
    pub const sqlite3 = opaque {};
    pub fn sqlite3_close_v2(_: *sqlite3) c_int {
        return 0;
    }
};

// — Librería estándar: bd (SQLite embebido) —
//
// Una conexión es un entero opaco devuelto por `bd.abrir`. Cada llamada prepara las
// sentencias con sqlite3_prepare_v2, vincula los parámetros (nunca concatena texto en
// el SQL) y convierte cada fila en un diccionario columna → valor.

/// SQLITE_STATIC (puntero nulo): SQLite no copia el texto vinculado. Es seguro porque el
/// texto pertenece a los argumentos de la llamada nativa, que siguen vivos (el GC no
/// corre dentro de una nativa) hasta que `correrSql` finaliza la sentencia. Además evita
/// SQLITE_TRANSIENT (-1), una dirección no alineada que Zig rechaza en aarch64.
pub const sqlite_estatico: sqlite.sqlite3_destructor_type = null;

pub fn conexionDe(interp: *Interprete, v: Valor) ErrorEjec!*sqlite.sqlite3 {
    const id = switch (v) {
        .entero => |n| n,
        else => return interp.fallarCon(.E0309, "bd: se esperaba una conexión (el resultado de bd.abrir)", .{}),
    };
    if (id < 1 or id > interp.conexiones.items.len) return interp.fallarCon(.E0317, "bd: conexión inválida: {d}", .{id});
    return interp.conexiones.items[@intCast(id - 1)] orelse interp.fallarCon(.E0317, "bd: la conexión {d} está cerrada", .{id});
}

pub fn errorBd(interp: *Interprete, db: *sqlite.sqlite3, contexto: []const u8) ErrorEjec {
    return interp.fallarCon(.E0317, "bd: {s}: {s}", .{ contexto, std.mem.span(sqlite.sqlite3_errmsg(db)) });
}

pub fn bdAbrir(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "abrir espera (ruta)", .{});
    const ruta = try interp.comoTexto(args[0], "ruta");
    const en_memoria = std.mem.eql(u8, ruta, ":memoria:") or std.mem.eql(u8, ruta, ":memory:");
    if (!en_memoria) _ = try sistema.ioDe(interp); // un archivo requiere el mismo permiso de E/S que `sistema`
    const ruta_c = try interp.meta.dupeZ(u8, if (en_memoria) ":memory:" else ruta);
    defer interp.meta.free(ruta_c);
    try interp.conexiones.ensureUnusedCapacity(interp.meta, 1);
    var db: ?*sqlite.sqlite3 = null;
    const rc = sqlite.sqlite3_open_v2(ruta_c.ptr, &db, sqlite.SQLITE_OPEN_READWRITE | sqlite.SQLITE_OPEN_CREATE, null);
    if (rc != sqlite.SQLITE_OK) {
        defer _ = sqlite.sqlite3_close_v2(db);
        const motivo: []const u8 = if (db) |d| std.mem.span(sqlite.sqlite3_errmsg(d)) else "sin memoria";
        return interp.fallarCon(.E0317, "bd: no se pudo abrir '{s}': {s}", .{ ruta, motivo });
    }
    interp.conexiones.appendAssumeCapacity(db);
    return .{ .entero = @intCast(interp.conexiones.items.len) };
}

pub fn bdCerrar(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "cerrar espera (conexion)", .{});
    const db = try conexionDe(interp, args[0]);
    if (sqlite.sqlite3_close_v2(db) != sqlite.SQLITE_OK) return errorBd(interp, db, "no se pudo cerrar");
    interp.conexiones.items[@intCast(args[0].entero - 1)] = null;
    return .nulo;
}

pub fn bdEjecutar(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len < 2 or args.len > 3) return interp.fallarCon(.E0308, "ejecutar espera (conexion, sql) o (conexion, sql, parametros)", .{});
    const db = try conexionDe(interp, args[0]);
    const sql = try interp.comoTexto(args[1], "sql");
    const antes = sqlite.sqlite3_total_changes64(db);
    _ = try correrSql(interp, db, sql, if (args.len == 3) args[2] else null, null);
    return .{ .entero = sqlite.sqlite3_total_changes64(db) - antes };
}

pub fn bdConsultar(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len < 2 or args.len > 3) return interp.fallarCon(.E0308, "consultar espera (conexion, sql) o (conexion, sql, parametros)", .{});
    const db = try conexionDe(interp, args[0]);
    const sql = try interp.comoTexto(args[1], "sql");
    const filas = try interp.nuevaLista();
    const sentencias = try correrSql(interp, db, sql, if (args.len == 3) args[2] else null, filas);
    if (sentencias != 1) return interp.fallarCon(.E0317, "bd: consultar admite exactamente una sentencia (recibió {d}); usa ejecutar para scripts", .{sentencias});
    return .{ .lista = filas };
}

pub fn bdUltimoId(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "ultimo_id espera (conexion)", .{});
    return .{ .entero = sqlite.sqlite3_last_insert_rowid(try conexionDe(interp, args[0])) };
}

/// Prepara y ejecuta una a una las sentencias de `sql`. Los parámetros solo se admiten
/// cuando hay una sola sentencia. Si `filas` no es null, agrega cada fila resultante.
/// Devuelve cuántas sentencias se ejecutaron.
pub fn correrSql(interp: *Interprete, db: *sqlite.sqlite3, sql: []const u8, parametros: ?Valor, filas: ?*Lista) ErrorEjec!usize {
    if (sql.len > std.math.maxInt(c_int)) return interp.fallarCon(.E0317, "bd: la sentencia SQL es demasiado grande", .{});
    var desplazamiento: usize = 0;
    var sentencias: usize = 0;
    while (desplazamiento < sql.len) {
        var stmt: ?*sqlite.sqlite3_stmt = null;
        var cola: [*c]const u8 = null;
        const inicio = sql.ptr + desplazamiento;
        const rc = sqlite.sqlite3_prepare_v2(db, inicio, @intCast(sql.len - desplazamiento), &stmt, &cola);
        if (rc != sqlite.SQLITE_OK) return errorBd(interp, db, "error de SQL");
        desplazamiento = if (cola == null) sql.len else @intFromPtr(cola) - @intFromPtr(sql.ptr);
        const sentencia = stmt orelse continue; // solo espacios o comentarios
        defer _ = sqlite.sqlite3_finalize(sentencia);
        sentencias += 1;
        if (parametros) |p| {
            if (sentencias > 1) return interp.fallarCon(.E0317, "bd: los parámetros solo se admiten con una sola sentencia", .{});
            try vincularParametros(interp, db, sentencia, p);
        } else if (sqlite.sqlite3_bind_parameter_count(sentencia) > 0) {
            return interp.fallarCon(.E0317, "bd: la sentencia tiene parámetros pero no se pasaron valores", .{});
        }
        while (true) {
            const paso = sqlite.sqlite3_step(sentencia);
            if (paso == sqlite.SQLITE_DONE) break;
            if (paso != sqlite.SQLITE_ROW) return errorBd(interp, db, "error al ejecutar");
            if (filas) |lista| try lista.append(interp.allocator, .{ .diccionario = try filaComoDiccionario(interp, sentencia) });
        }
    }
    return sentencias;
}

pub fn vincularParametros(interp: *Interprete, db: *sqlite.sqlite3, sentencia: *sqlite.sqlite3_stmt, parametros: Valor) ErrorEjec!void {
    const esperados: usize = @intCast(sqlite.sqlite3_bind_parameter_count(sentencia));
    switch (parametros) {
        .lista => |lista| {
            if (lista.items.len != esperados)
                return interp.fallarCon(.E0317, "bd: la sentencia espera {d} parámetros y recibió {d}", .{ esperados, lista.items.len });
            for (lista.items, 1..) |v, indice| try vincularUno(interp, db, sentencia, @intCast(indice), v);
        },
        .diccionario => |dicc| {
            if (dicc.count() != esperados)
                return interp.fallarCon(.E0317, "bd: la sentencia espera {d} parámetros con nombre y recibió {d}", .{ esperados, dicc.count() });
            for (dicc.keys(), dicc.values()) |clave, v| {
                const indice = try indiceParametro(interp, sentencia, clave);
                try vincularUno(interp, db, sentencia, indice, v);
            }
        },
        else => return interp.fallarCon(.E0317, "bd: los parámetros deben ser una lista (?) o un diccionario (:nombre)", .{}),
    }
}

/// Busca `:clave`, `@clave` o `$clave` en la sentencia (las tres formas de SQLite).
pub fn indiceParametro(interp: *Interprete, sentencia: *sqlite.sqlite3_stmt, clave: []const u8) ErrorEjec!c_int {
    for ([_]u8{ ':', '@', '$' }) |prefijo| {
        const nombre = try std.fmt.allocPrintSentinel(interp.meta, "{c}{s}", .{ prefijo, clave }, 0);
        defer interp.meta.free(nombre);
        const indice = sqlite.sqlite3_bind_parameter_index(sentencia, nombre.ptr);
        if (indice > 0) return indice;
    }
    return interp.fallarCon(.E0317, "bd: la sentencia no tiene el parámetro ':{s}'", .{clave});
}

pub fn vincularUno(interp: *Interprete, db: *sqlite.sqlite3, sentencia: *sqlite.sqlite3_stmt, indice: c_int, v: Valor) ErrorEjec!void {
    const rc = switch (v) {
        .nulo => sqlite.sqlite3_bind_null(sentencia, indice),
        .entero => |n| sqlite.sqlite3_bind_int64(sentencia, indice, n),
        .decimal => |d| sqlite.sqlite3_bind_double(sentencia, indice, d),
        .logico => |b| sqlite.sqlite3_bind_int(sentencia, indice, @intFromBool(b)),
        .texto => |t| sqlite.sqlite3_bind_text64(sentencia, indice, if (t.len == 0) "" else t.ptr, t.len, sqlite_estatico, sqlite.SQLITE_UTF8),
        else => return interp.fallarCon(.E0317, "bd: no se puede guardar un valor de tipo {s}", .{@tagName(v)}),
    };
    if (rc != sqlite.SQLITE_OK) return errorBd(interp, db, "no se pudo vincular un parámetro");
}

/// Convierte la fila actual en {columna: valor}. INTEGER → entero, REAL → decimal,
/// TEXT y BLOB → texto, NULL → nulo. Si dos columnas se llaman igual gana la última:
/// en un JOIN conviene usar alias (AS).
pub fn filaComoDiccionario(interp: *Interprete, sentencia: *sqlite.sqlite3_stmt) ErrorEjec!*Diccionario {
    const fila = try interp.nuevoDiccionario();
    const columnas: usize = @intCast(sqlite.sqlite3_column_count(sentencia));
    for (0..columnas) |i| {
        const col: c_int = @intCast(i);
        const nombre = try interp.copiarTexto(std.mem.span(sqlite.sqlite3_column_name(sentencia, col)));
        const valor: Valor = switch (sqlite.sqlite3_column_type(sentencia, col)) {
            sqlite.SQLITE_INTEGER => .{ .entero = sqlite.sqlite3_column_int64(sentencia, col) },
            sqlite.SQLITE_FLOAT => .{ .decimal = sqlite.sqlite3_column_double(sentencia, col) },
            sqlite.SQLITE_NULL => .nulo,
            else => blk: {
                // Primero el puntero y después el tamaño, como pide la API de SQLite.
                const ptr: ?[*]const u8 = @ptrCast(sqlite.sqlite3_column_blob(sentencia, col));
                const bytes: usize = @intCast(sqlite.sqlite3_column_bytes(sentencia, col));
                break :blk .{ .texto = if (ptr) |p| try interp.copiarTexto(p[0..bytes]) else "" };
            },
        };
        try fila.put(interp.allocator, nombre, valor);
    }
    return fila;
}
