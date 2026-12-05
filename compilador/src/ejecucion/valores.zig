//! valores.zig — Valores de runtime de Alma (Valor, Lista, Diccionario, tipos, errores) y su entorno (scope).

const std = @import("std");
const ast = @import("../sintaxis/ast.zig");
const numeros = @import("../numeros.zig");
const limites = @import("../limites.zig");
const Interprete = @import("interprete.zig").Interprete;

const Stmt = ast.Stmt;

/// `LimiteExcedido` (step or memory budget) cannot be caught by `intentar`:
/// otherwise a learner's `mientras verdadero` wrapped in `intentar` never ends.
pub const ErrorEjec = error{ ErrorEjecucion, LimiteExcedido, OutOfMemory };

pub const NativaFn = fn (interp: *Interprete, args: []const Valor) ErrorEjec!Valor;

/// Lista de runtime (tipo por referencia).
pub const Lista = std.ArrayListUnmanaged(Valor);

/// Diccionario de runtime (claves texto; preserva el orden de inserción).
pub const Diccionario = std.StringArrayHashMapUnmanaged(Valor);

pub const sin_metodos = [_]Stmt.Funcion{};

/// Definición de un tipo (`estructura` o `modelo`).
pub const TipoDef = struct {
    nombre: []const u8,
    /// `estructura` → false (valor); `modelo` → true (referencia).
    es_referencia: bool,
    campos: []const ast.Campo,
    metodos: []const Stmt.Funcion,
};

/// Instancia en runtime de un tipo. Su semántica (copia vs comparte) la decide
/// `copiarValor` según `tipo.es_referencia`.
pub const Instancia = struct {
    tipo: *const TipoDef,
    campos: std.StringHashMapUnmanaged(Valor) = .{},
};

/// Método resuelto sobre una instancia concreta (self ligado).
pub const MetodoLigado = struct {
    instancia: *Instancia,
    funcion: *const Stmt.Funcion,
};

/// Valor de error (lo que atrapa `capturar`). Expone el campo `.mensaje`.
pub const ErrorAlma = struct {
    mensaje: []const u8,
};

/// Resultado de una función `asincrona`. En el intérprete v0.1 se resuelve de forma
/// síncrona; `esperar` extrae su valor. La concurrencia real llega con el runtime nativo.
pub const Promesa = struct {
    valor: Valor,
};

/// Módulo de la librería estándar (`importar matematicas` → `matematicas.raiz(...)`).
pub const Modulo = struct {
    nombre: []const u8,
    miembros: std.StringHashMapUnmanaged(Valor) = .{},
};

// — Valores de runtime —

pub const Valor = union(enum) {
    nulo,
    entero: i64,
    decimal: f64,
    texto: []const u8,
    logico: bool,
    funcion: *const Stmt.Funcion,
    nativa: *const NativaFn,
    lista: *Lista,
    diccionario: *Diccionario,
    tipo: *const TipoDef,
    instancia: *Instancia,
    metodo: *MetodoLigado,
    falla: *ErrorAlma,
    promesa: *Promesa,
    modulo: *Modulo,
};

pub fn comoDecimal(v: Valor) ?f64 {
    return switch (v) {
        .entero => |n| @as(f64, @floatFromInt(n)),
        .decimal => |d| d,
        else => null,
    };
}

/// Orden exacto entre dos números (docs/propuestas/PROPUESTA-NUMEROS.md). null si alguno es
/// NaN o si algún operando no es numérico.
pub fn ordenNumerico(a: Valor, b: Valor) ?std.math.Order {
    return switch (a) {
        .entero => |x| switch (b) {
            .entero => |y| std.math.order(x, y),
            .decimal => |y| numeros.compararEnteroDecimal(x, y),
            else => null,
        },
        .decimal => |x| switch (b) {
            .entero => |y| if (numeros.compararEnteroDecimal(y, x)) |o| o.invert() else null,
            .decimal => |y| if (std.math.isNan(x) or std.math.isNan(y)) null else std.math.order(x, y),
            else => null,
        },
        else => null,
    };
}

/// `==` as in mainstream languages (decision I11): numbers, texts, lists,
/// dictionaries and `estructura` instances compare by value, deeply; `modelo`
/// instances and everything else (functions, types, modules, errors) by identity.
pub fn sonIguales(a: Valor, b: Valor) bool {
    return igualesHasta(a, b, 0);
}

fn igualesHasta(a: Valor, b: Valor, profundidad: usize) bool {
    if (comoDecimal(a) != null and comoDecimal(b) != null) {
        const orden = ordenNumerico(a, b) orelse return false;
        return orden == .eq;
    }
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    // A list that contains itself would recurse forever: past the display depth
    // limit only identity counts.
    const hondo = profundidad >= limites.anidamiento;
    return switch (a) {
        .texto => std.mem.eql(u8, a.texto, b.texto),
        .logico => a.logico == b.logico,
        .nulo => true,
        .lista => |x| {
            const y = b.lista;
            if (x == y) return true;
            if (hondo or x.items.len != y.items.len) return false;
            for (x.items, y.items) |ex, ey| if (!igualesHasta(ex, ey, profundidad + 1)) return false;
            return true;
        },
        .diccionario => |x| {
            const y = b.diccionario;
            if (x == y) return true;
            if (hondo or x.count() != y.count()) return false;
            for (x.keys(), x.values()) |k, v| {
                const otro = y.get(k) orelse return false;
                if (!igualesHasta(v, otro, profundidad + 1)) return false;
            }
            return true;
        },
        .instancia => |x| {
            const y = b.instancia;
            if (x == y) return true;
            if (x.tipo != y.tipo or x.tipo.es_referencia or hondo) return false;
            if (x.campos.count() != y.campos.count()) return false;
            var it = x.campos.iterator();
            while (it.next()) |e| {
                const otro = y.campos.get(e.key_ptr.*) orelse return false;
                if (!igualesHasta(e.value_ptr.*, otro, profundidad + 1)) return false;
            }
            return true;
        },
        .funcion => a.funcion == b.funcion,
        .nativa => a.nativa == b.nativa,
        .tipo => a.tipo == b.tipo,
        .metodo => a.metodo == b.metodo,
        .falla => a.falla == b.falla,
        .promesa => a.promesa == b.promesa,
        .modulo => a.modulo == b.modulo,
        .entero, .decimal => unreachable, // handled above
    };
}

// — Señal de control de flujo —

pub const Flujo = union(enum) {
    normal,
    retornar: Valor,
    romper,
    continuar,
};

// — Entorno (scope) —

pub const Entorno = struct {
    padre: ?*Entorno,
    mapa: std.StringHashMapUnmanaged(Valor) = .{},
    /// Si no es null, los campos de esta instancia son visibles como variables
    /// (self implícito dentro de los métodos).
    self_inst: ?*Instancia = null,

    pub fn definir(self: *Entorno, alloc: std.mem.Allocator, nombre: []const u8, valor: Valor) !void {
        try self.mapa.put(alloc, nombre, valor);
    }

    pub fn obtener(self: *Entorno, nombre: []const u8) ?Valor {
        var actual: ?*Entorno = self;
        while (actual) |e| {
            if (e.mapa.get(nombre)) |v| return v;
            if (e.self_inst) |inst| {
                if (inst.campos.get(nombre)) |v| return v;
            }
            actual = e.padre;
        }
        return null;
    }

    pub fn asignar(self: *Entorno, nombre: []const u8, valor: Valor) bool {
        var actual: ?*Entorno = self;
        while (actual) |e| {
            if (e.mapa.getPtr(nombre)) |ptr| {
                ptr.* = valor;
                return true;
            }
            if (e.self_inst) |inst| {
                if (inst.campos.getPtr(nombre)) |ptr| {
                    ptr.* = valor;
                    return true;
                }
            }
            actual = e.padre;
        }
        return false;
    }
};
