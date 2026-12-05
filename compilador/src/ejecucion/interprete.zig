//! interprete.zig — Intérprete tree-walking del lenguaje Alma.
//!
//! Recorre el AST (ast.zig) y ejecuta el programa. Base de `alma ejecutar`.
//! La salida de `imprimir` se acumula en un buffer (`salida`) para poder testearla.
//!
//! Cubre el lenguaje v0.1 completo: escalares, textos, listas, diccionarios,
//! `estructura`/`modelo` con métodos, errores (`intentar`/`lanzar`), módulos y la
//! librería estándar. `asincrona`/`esperar`/`hilo` se ejecutan de forma síncrona.
//!
//! Memoria: los valores dinámicos viven en un heap con marcado y barrido no móvil
//! (docs/propuestas/PROPUESTA-MEMORIA.md, opción b). Solo se recolecta en `puntoSeguro`
//! (inicio de sentencia y cabeza de bucle); todo objeto creado o leído durante la
//! sentencia en curso queda registrado en `raices_temporales` hasta que termina.
//! La arena solo guarda metadatos inmutables del programa (`TipoDef`).

const std = @import("std");
const lexer = @import("../lexico/lexer.zig");
const parser = @import("../sintaxis/parser.zig");
const ast = @import("../sintaxis/ast.zig");
const tk = @import("../lexico/token.zig");
const limites = @import("../limites.zig");
const modulos = @import("../modulos.zig");
const MemoriaGc = @import("memoria_gc.zig").Memoria;
const numeros = @import("../numeros.zig");
const diagnostico = @import("../diagnostico.zig");
const Expr = ast.Expr;
const Stmt = ast.Stmt;
const Buffer = std.ArrayListUnmanaged(u8);
const valores = @import("valores.zig");
const nucleo = @import("stdlib/nucleo.zig");
const matematicas = @import("stdlib/matematicas.zig");
const cadena = @import("stdlib/cadena.zig");
const sistema = @import("stdlib/sistema.zig");
const json = @import("stdlib/json.zig");
const red = @import("stdlib/red.zig");
const bd = @import("stdlib/bd.zig");
const errores = @import("../errores.zig");
const con_so = bd.con_so;
pub const ErrorEjec = valores.ErrorEjec;
const Lista = valores.Lista;
const Diccionario = valores.Diccionario;
const sin_metodos = valores.sin_metodos;
const TipoDef = valores.TipoDef;
const Instancia = valores.Instancia;
const MetodoLigado = valores.MetodoLigado;
const ErrorAlma = valores.ErrorAlma;
const Promesa = valores.Promesa;
const Modulo = valores.Modulo;
pub const Valor = valores.Valor;
const comoDecimal = valores.comoDecimal;
const ordenNumerico = valores.ordenNumerico;
const sonIguales = valores.sonIguales;
const Flujo = valores.Flujo;
const Entorno = valores.Entorno;

// — Intérprete —

pub const Interprete = struct {
    pub const DestinoSalida = struct {
        contexto: *anyopaque,
        escribir: *const fn (*anyopaque, []const u8) anyerror!void,
    };

    pub const GcObjeto = struct {
        pub const Datos = union(enum) {
            texto: []const u8,
            lista: *Lista,
            diccionario: *Diccionario,
            instancia: *Instancia,
            metodo: *MetodoLigado,
            falla: *ErrorAlma,
            promesa: *Promesa,
            modulo: *Modulo,
            entorno: *Entorno,
        };
        marcado: bool,
        datos: Datos,
    };

    allocator: std.mem.Allocator,
    memoria_gc: *MemoriaGc,
    /// Estructuras internas del GC (índice de objetos, raíces, pila de marcado). Se
    /// reservan fuera del conteo: crecen con la basura y no deben inflar el umbral.
    meta: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    global: *Entorno,
    entornos_funciones: std.AutoHashMapUnmanaged(*const Stmt.Funcion, *Entorno) = .empty,
    gc_objetos: std.AutoHashMapUnmanaged(usize, GcObjeto) = .empty,
    bytes_reservados: usize = 0,
    gc_umbral: usize = 1024 * 1024,
    gc_pendiente: bool = false,
    gc_base: usize = 0,
    gc_recolecciones: usize = 0,
    raices_temporales: std.ArrayListUnmanaged(usize) = .empty,
    raices_modulos: std.ArrayListUnmanaged(*Entorno) = .empty,
    pila_marcado: std.ArrayListUnmanaged(usize) = .empty,
    salida: Buffer = .empty,
    /// null captura la salida para pruebas; un destino la recibe al imprimir.
    destino_salida: ?DestinoSalida = null,
    diag: ?[]const u8 = null,
    /// Posición de la sentencia en ejecución (para reportar errores con línea/columna).
    stmt_pos: ast.Pos = .{},
    /// Posición asociada al último error.
    diag_pos: ast.Pos = .{},
    /// Stable code of the last error (see errores.zig); E0300 until a site sets a specific one.
    diag_codigo: errores.Codigo = .E0300,
    /// Valor de error en vuelo (fijado por `lanzar`; lo consume `capturar`).
    error_valor: ?Valor = null,
    profundidad_llamadas: usize = 0,
    /// Presupuesto de pasos (puntos seguros: sentencias y vueltas de bucle) y de
    /// memoria del heap de Alma. null = sin tope (CLI por defecto); el motor
    /// embebible siempre los fija para cortar bucles infinitos del alumno.
    limite_pasos: ?u64 = null,
    pasos: u64 = 0,
    limite_memoria: ?usize = null,
    /// E/S para el módulo `sistema` (archivos). La fija el CLI; null = sin E/S.
    io: ?std.Io = null,
    /// Generador pseudoaleatorio (para `matematicas.aleatorio`), sembrado perezosamente.
    prng: ?std.Random.DefaultPrng = null,
    /// Semilla fijada por el anfitrión para `aleatorio` (secuencia reproducible). null = entropía del SO.
    semilla_aleatoria: ?u64 = null,
    /// Topes de lectura configurables (CLI: --limite-lectura, --limite-red).
    limite_archivo: usize = limites.archivo_datos,
    limite_red: usize = limites.red_respuesta,
    /// Conexiones abiertas con `bd.abrir`. El identificador que ve Alma es índice + 1;
    /// una conexión cerrada deja su lugar en null para que el id no se reutilice.
    conexiones: std.ArrayListUnmanaged(?*bd.sqlite.sqlite3) = .empty,

    pub fn init(child: std.mem.Allocator) !Interprete {
        const memoria = try child.create(MemoriaGc);
        memoria.* = .{ .padre = child };
        var self = Interprete{ .allocator = memoria.allocator(), .memoria_gc = memoria, .meta = child, .arena = std.heap.ArenaAllocator.init(child), .global = undefined };
        errdefer self.deinit();
        self.global = try self.nuevoEntorno(null);
        try self.global.definir(self.allocator, "imprimir", .{ .nativa = &nucleo.nativaImprimir });
        try self.global.definir(self.allocator, "rango", .{ .nativa = &nucleo.nativaRango });
        try self.global.definir(self.allocator, "longitud", .{ .nativa = &nucleo.nativaLongitud });
        try self.global.definir(self.allocator, "agregar", .{ .nativa = &nucleo.nativaAgregar });
        try self.global.definir(self.allocator, "texto", .{ .nativa = &nucleo.nativaTexto });
        try self.global.definir(self.allocator, "claves", .{ .nativa = &nucleo.nativaClaves });
        try self.global.definir(self.allocator, "tiene", .{ .nativa = &nucleo.nativaTiene });
        try self.global.definir(self.allocator, "error", .{ .nativa = &nucleo.nativaError });
        self.raices_temporales.clearRetainingCapacity();
        return self;
    }

    pub fn deinit(self: *Interprete) void {
        for (self.conexiones.items) |conexion| {
            if (conexion) |db| _ = bd.sqlite.sqlite3_close_v2(db);
        }
        self.conexiones.deinit(self.meta);
        var it = self.gc_objetos.iterator();
        while (it.next()) |entry| {
            self.liberarObjeto(entry.value_ptr.datos);
        }
        self.gc_objetos.deinit(self.meta);
        self.entornos_funciones.deinit(self.allocator);
        self.salida.deinit(self.allocator);
        self.raices_temporales.deinit(self.meta);
        self.raices_modulos.deinit(self.allocator);
        self.pila_marcado.deinit(self.meta);
        self.arena.deinit();
        self.memoria_gc.padre.destroy(self.memoria_gc);
    }

    pub fn textoSalida(self: *Interprete) []const u8 {
        return self.salida.items;
    }


    pub fn registrarGc(self: *Interprete, datos: GcObjeto.Datos) !void {
        // Consume la reserva también si falla el registro. Nunca recolecta aquí:
        // aún puede haber objetos parcialmente construidos y temporales Zig.
        errdefer self.liberarObjeto(datos);
        if (datos == .texto and datos.texto.len == 0) return;
        const ptr = switch (datos) {
            .texto => |s| @intFromPtr(s.ptr),
            .lista => |l| @intFromPtr(l),
            .diccionario => |d| @intFromPtr(d),
            .instancia => |i| @intFromPtr(i),
            .metodo => |m| @intFromPtr(m),
            .falla => |f| @intFromPtr(f),
            .promesa => |p| @intFromPtr(p),
            .modulo => |m| @intFromPtr(m),
            .entorno => |e| @intFromPtr(e),
        };
        try self.raices_temporales.ensureUnusedCapacity(self.meta, 1);
        try self.gc_objetos.put(self.meta, ptr, .{ .marcado = false, .datos = datos });
        self.raices_temporales.appendAssumeCapacity(ptr);
        self.bytes_reservados = self.memoria_gc.bytes;
        self.gc_pendiente = self.gc_pendiente or self.bytes_reservados -| self.gc_base >= self.limiteGc();
    }

    /// Bytes nuevos tolerados antes de recolectar: el umbral mínimo o el heap vivo
    /// tras la última recolección (crecimiento geométrico, coste amortizado lineal).
    pub fn limiteGc(self: *const Interprete) usize {
        return @max(self.gc_umbral, self.gc_base);
    }

    /// Único lugar donde se recolecta: inicio de sentencia y cabeza de bucle. Ahí
    /// todo valor vivo en el stack de Zig está en `raices_temporales` o en un entorno.
    pub fn puntoSeguro(self: *Interprete) ErrorEjec!void {
        if (self.limite_pasos) |tope| {
            self.pasos += 1;
            if (self.pasos > tope) return self.fallarLimite(.E0402, "se superó el límite de {d} pasos; ¿hay un bucle infinito?", .{tope});
        }
        self.bytes_reservados = self.memoria_gc.bytes;
        if (self.gc_pendiente or self.bytes_reservados -| self.gc_base >= self.limiteGc()) try self.recolectar();
        if (self.limite_memoria) |tope| {
            if (self.memoria_gc.bytes > tope) {
                // Only live data counts: collect before blaming the program.
                try self.recolectar();
                if (self.memoria_gc.bytes > tope) return self.fallarLimite(.E0403, "se superó el límite de memoria de {d} KB", .{tope / 1024});
            }
        }
    }

    pub fn recolectar(self: *Interprete) ErrorEjec!void {
        // Reservar ANTES de modificar marcas. Un fallo conserva el heap íntegro.
        try self.pila_marcado.ensureTotalCapacity(self.meta, self.gc_objetos.count());
        self.pila_marcado.clearRetainingCapacity();
        self.marcarRaices();
        while (self.pila_marcado.pop()) |ptr| {
            const datos = self.gc_objetos.get(ptr).?.datos;
            switch (datos) {
                .lista => |l| for (l.items) |v| self.marcarValor(v),
                .diccionario => |d| {
                    for (d.keys(), d.values()) |k, v| {
                        self.marcarValor(.{ .texto = k });
                        self.marcarValor(v);
                    }
                },
                .instancia => |i| self.marcarMapa(i.campos),
                .metodo => |m| self.marcarPtr(@intFromPtr(m.instancia)),
                .falla => |f| self.marcarValor(.{ .texto = f.mensaje }),
                .modulo => |m| self.marcarMapa(m.miembros),
                .entorno => |e| {
                    if (e.padre) |p| self.marcarPtr(@intFromPtr(p));
                    if (e.self_inst) |i| self.marcarPtr(@intFromPtr(i));
                    self.marcarMapa(e.mapa);
                },
                .promesa => |p| self.marcarValor(p.valor),
                .texto => {},
            }
        }
        self.barrer();
        self.bytes_reservados = self.memoria_gc.bytes;
        self.gc_base = self.bytes_reservados;
        self.gc_pendiente = false;
        self.gc_recolecciones += 1;
    }

    pub fn marcarRaices(self: *Interprete) void {
        self.marcarPtr(@intFromPtr(self.global));
        var it = self.entornos_funciones.iterator();
        while (it.next()) |entry| self.marcarPtr(@intFromPtr(entry.value_ptr.*));
        for (self.raices_modulos.items) |env| self.marcarPtr(@intFromPtr(env));
        for (self.raices_temporales.items) |ptr| self.marcarPtr(ptr);
        if (self.error_valor) |ev| self.marcarValor(ev);
        if (self.diag) |d| self.marcarValor(.{ .texto = d });
    }

    pub fn punteroValor(v: Valor) ?usize {
        return switch (v) {
            .texto => |s| if (s.len == 0) null else @intFromPtr(s.ptr),
            .lista => |p| @intFromPtr(p),
            .diccionario => |p| @intFromPtr(p),
            .instancia => |p| @intFromPtr(p),
            .metodo => |p| @intFromPtr(p),
            .falla => |p| @intFromPtr(p),
            .promesa => |p| @intFromPtr(p),
            .modulo => |p| @intFromPtr(p),
            else => null,
        };
    }

    pub fn proteger(self: *Interprete, valor: Valor) ErrorEjec!void {
        if (punteroValor(valor)) |ptr| try self.raices_temporales.append(self.meta, ptr);
    }

    pub fn marcarValor(self: *Interprete, v: Valor) void {
        if (punteroValor(v)) |ptr| self.marcarPtr(ptr);
    }

    pub fn marcarPtr(self: *Interprete, ptr: usize) void {
        if (self.gc_objetos.getPtr(ptr)) |obj| {
            if (obj.marcado) return;
            obj.marcado = true;
            self.pila_marcado.appendAssumeCapacity(ptr);
        }
    }

    pub fn marcarMapa(self: *Interprete, mapa: std.StringHashMapUnmanaged(Valor)) void {
        var it = mapa.iterator();
        while (it.next()) |entry| {
            self.marcarValor(.{ .texto = entry.key_ptr.* });
            self.marcarValor(entry.value_ptr.*);
        }
    }

    /// No reserva memoria: no puede fallar a mitad del barrido.
    pub fn barrer(self: *Interprete) void {
        var liberados: usize = 0;
        var it = self.gc_objetos.iterator();
        while (it.next()) |entry| {
            if (!entry.value_ptr.marcado) {
                self.liberarObjeto(entry.value_ptr.datos);
                self.gc_objetos.removeByPtr(entry.key_ptr);
                liberados += 1;
            } else {
                entry.value_ptr.marcado = false;
            }
        }
        // Las bajas dejan lápidas; sin rehash las búsquedas se degradan en
        // programas que crean y descartan objetos durante mucho tiempo.
        if (liberados > 0 and self.gc_objetos.capacity() > 0)
            self.gc_objetos.rehash(std.hash_map.AutoContext(usize){});
    }

    pub fn liberarObjeto(self: *Interprete, datos: GcObjeto.Datos) void {
        switch (datos) {
            .texto => |s| self.allocator.free(s),
            .lista => |l| {
                l.deinit(self.allocator);
                self.allocator.destroy(l);
            },
            .diccionario => |d| {
                d.deinit(self.allocator);
                self.allocator.destroy(d);
            },
            .instancia => |i| {
                i.campos.deinit(self.allocator);
                self.allocator.destroy(i);
            },
            .metodo => |m| self.allocator.destroy(m),
            .falla => |f| self.allocator.destroy(f),
            .promesa => |p| self.allocator.destroy(p),
            .modulo => |m| {
                m.miembros.deinit(self.allocator);
                self.allocator.destroy(m);
            },
            .entorno => |e| {
                e.mapa.deinit(self.allocator);
                self.allocator.destroy(e);
            },
        }
    }

    pub fn a(self: *Interprete) std.mem.Allocator {
        return self.arena.allocator();
    }

    pub fn nuevoEntorno(self: *Interprete, padre: ?*Entorno) !*Entorno {
        const e = try self.allocator.create(Entorno);
        e.* = .{ .padre = padre };
        try self.registrarGc(.{ .entorno = e });
        return e;
    }

    pub fn nuevoEntornoConSelf(self: *Interprete, padre: ?*Entorno, inst: *Instancia) !*Entorno {
        const e = try self.nuevoEntorno(padre);
        e.self_inst = inst;
        return e;
    }

    /// Like `fallar`, but `intentar` cannot catch it.
    pub fn fallarLimite(self: *Interprete, codigo: errores.Codigo, comptime fmt: []const u8, args: anytype) ErrorEjec {
        self.fallarCon(codigo, fmt, args) catch {};
        return error.LimiteExcedido;
    }

    /// Generic failure (E0300). Kept so library code that predates error codes keeps compiling.
    pub fn fallar(self: *Interprete, comptime fmt: []const u8, args: anytype) ErrorEjec {
        return self.fallarCon(.E0300, fmt, args);
    }

    pub fn fallarCon(self: *Interprete, codigo: errores.Codigo, comptime fmt: []const u8, args: anytype) ErrorEjec {
        self.diag_codigo = codigo;
        self.diag = blk: {
            const mensaje = std.fmt.allocPrint(self.allocator, fmt, args) catch break :blk "error de ejecución (sin memoria)";
            self.registrarGc(.{ .texto = mensaje }) catch break :blk "error de ejecución (sin memoria)";
            break :blk mensaje;
        };
        self.diag_pos = self.stmt_pos;
        self.error_valor = null; // error interno: se representa por su mensaje
        return error.ErrorEjecucion;
    }

    pub fn crearFalla(self: *Interprete, mensaje: []const u8) !*ErrorAlma {
        const e = try self.allocator.create(ErrorAlma);
        e.* = .{ .mensaje = mensaje };
        try self.registrarGc(.{ .falla = e });
        return e;
    }

    // — Librería estándar (módulos con namespace) —

    pub fn procesarImportar(self: *Interprete, imp: Stmt.Importar) ErrorEjec!void {
        if (imp.desde != null) return; // los módulos de usuario los enlaza el empaquetador
        if (try self.cargarModuloEstandar(imp.que)) |modv| {
            try self.global.definir(self.allocator, imp.que, modv);
        } else if (!con_so and esModuloDelSistema(imp.que)) {
            return self.fallarCon(.E0509, "el módulo '{s}' no está disponible en este entorno", .{imp.que});
        } else {
            return self.fallarCon(.E0508, "no existe el módulo '{s}' (estándar: matematicas, cadena, sistema, json, red, bd)", .{imp.que});
        }
    }

    pub fn esModuloDelSistema(nombre: []const u8) bool {
        return std.mem.eql(u8, nombre, "sistema") or std.mem.eql(u8, nombre, "red") or std.mem.eql(u8, nombre, "bd");
    }

    pub fn cargarModuloEstandar(self: *Interprete, nombre: []const u8) ErrorEjec!?Valor {
        if (std.mem.eql(u8, nombre, "matematicas")) return .{ .modulo = try self.moduloMatematicas() };
        if (std.mem.eql(u8, nombre, "cadena")) return .{ .modulo = try self.moduloCadena() };
        if (con_so and std.mem.eql(u8, nombre, "sistema")) return .{ .modulo = try self.moduloSistema() };
        if (std.mem.eql(u8, nombre, "json")) return .{ .modulo = try self.moduloJson() };
        if (con_so and std.mem.eql(u8, nombre, "red")) return .{ .modulo = try self.moduloRed() };
        if (con_so and std.mem.eql(u8, nombre, "bd")) return .{ .modulo = try self.moduloBd() };
        return null;
    }

    pub fn nuevoModulo(self: *Interprete, nombre: []const u8) ErrorEjec!*Modulo {
        const m = try self.allocator.create(Modulo);
        m.* = .{ .nombre = nombre };
        try self.registrarGc(.{ .modulo = m });
        return m;
    }

    pub fn miembro(self: *Interprete, m: *Modulo, nombre: []const u8, v: Valor) ErrorEjec!void {
        try m.miembros.put(self.allocator, nombre, v);
    }

    pub fn moduloMatematicas(self: *Interprete) ErrorEjec!*Modulo {
        const m = try self.nuevoModulo("matematicas");
        try self.miembro(m, "PI", .{ .decimal = std.math.pi });
        try self.miembro(m, "E", .{ .decimal = std.math.e });
        try self.miembro(m, "raiz", .{ .nativa = &matematicas.matRaiz });
        try self.miembro(m, "potencia", .{ .nativa = &matematicas.matPotencia });
        try self.miembro(m, "absoluto", .{ .nativa = &matematicas.matAbsoluto });
        try self.miembro(m, "piso", .{ .nativa = &matematicas.matPiso });
        try self.miembro(m, "techo", .{ .nativa = &matematicas.matTecho });
        try self.miembro(m, "redondear", .{ .nativa = &matematicas.matRedondear });
        try self.miembro(m, "minimo", .{ .nativa = &matematicas.matMinimo });
        try self.miembro(m, "maximo", .{ .nativa = &matematicas.matMaximo });
        try self.miembro(m, "aleatorio", .{ .nativa = &matematicas.matAleatorio });
        return m;
    }

    pub fn moduloCadena(self: *Interprete) ErrorEjec!*Modulo {
        const m = try self.nuevoModulo("cadena");
        try self.miembro(m, "dividir", .{ .nativa = &cadena.cadDividir });
        try self.miembro(m, "unir", .{ .nativa = &cadena.cadUnir });
        try self.miembro(m, "reemplazar", .{ .nativa = &cadena.cadReemplazar });
        try self.miembro(m, "mayusculas", .{ .nativa = &cadena.cadMayusculas });
        try self.miembro(m, "minusculas", .{ .nativa = &cadena.cadMinusculas });
        try self.miembro(m, "contiene", .{ .nativa = &cadena.cadContiene });
        try self.miembro(m, "recortar", .{ .nativa = &cadena.cadRecortar });
        try self.miembro(m, "empieza_con", .{ .nativa = &cadena.cadEmpiezaCon });
        try self.miembro(m, "termina_con", .{ .nativa = &cadena.cadTerminaCon });
        return m;
    }

    pub fn moduloSistema(self: *Interprete) ErrorEjec!*Modulo {
        const m = try self.nuevoModulo("sistema");
        try self.miembro(m, "leer_archivo", .{ .nativa = &sistema.sisLeerArchivo });
        try self.miembro(m, "escribir_archivo", .{ .nativa = &sistema.sisEscribirArchivo });
        try self.miembro(m, "existe", .{ .nativa = &sistema.sisExiste });
        try self.miembro(m, "salir", .{ .nativa = &sistema.sisSalir });
        return m;
    }

    pub fn moduloJson(self: *Interprete) ErrorEjec!*Modulo {
        const m = try self.nuevoModulo("json");
        try self.miembro(m, "analizar", .{ .nativa = &json.jsonAnalizar });
        try self.miembro(m, "serializar", .{ .nativa = &json.jsonSerializar });
        return m;
    }

    pub fn moduloRed(self: *Interprete) ErrorEjec!*Modulo {
        const m = try self.nuevoModulo("red");
        try self.miembro(m, "obtener", .{ .nativa = &red.redObtener });
        try self.miembro(m, "publicar", .{ .nativa = &red.redPublicar });
        try self.miembro(m, "codificar_url", .{ .nativa = &red.redCodificarUrl });
        return m;
    }

    pub fn moduloBd(self: *Interprete) ErrorEjec!*Modulo {
        const m = try self.nuevoModulo("bd");
        try self.miembro(m, "abrir", .{ .nativa = &bd.bdAbrir });
        try self.miembro(m, "cerrar", .{ .nativa = &bd.bdCerrar });
        try self.miembro(m, "ejecutar", .{ .nativa = &bd.bdEjecutar });
        try self.miembro(m, "consultar", .{ .nativa = &bd.bdConsultar });
        try self.miembro(m, "ultimo_id", .{ .nativa = &bd.bdUltimoId });
        return m;
    }

    // — Ejecución —

    pub fn ejecutarModulos(self: *Interprete, programa: *const modulos.Programa) ErrorEjec!void {
        const marca = self.raices_temporales.items.len;
        defer self.raices_temporales.items.len = marca;
        const nativas = self.global;
        var entornos: std.AutoHashMapUnmanaged(*const modulos.Unidad, *Entorno) = .empty;
        defer entornos.deinit(self.allocator);
        for (programa.unidades) |unidad| {
            const env = try self.nuevoEntorno(nativas);
            try self.raices_modulos.append(self.allocator, env);
            try entornos.put(self.allocator, unidad, env);
            self.global = env;
            // Declaraciones y enlaces preceden a cualquier inicializador.
            for (unidad.stmts) |*s| switch (s.dato) {
                .funcion => |*f| {
                    try env.definir(self.allocator, f.nombre, .{ .funcion = f });
                    try self.entornos_funciones.put(self.allocator, f, env);
                },
                .estructura => |e| try self.registrarTipo(e.nombre, false, e.campos, &sin_metodos),
                .modelo => |m| try self.registrarTipo(m.nombre, true, m.campos, m.metodos),
                .importar => |imp| if (imp.desde == null) {
                    self.stmt_pos = s.pos;
                    try self.procesarImportar(imp);
                },
                else => {},
            };
            for (unidad.enlaces) |enlace| {
                const origen = entornos.get(enlace.unidad).?;
                const val = origen.obtener(enlace.nombre) orelse
                    return self.fallarCon(.E0502, "'{s}' no está definido en el módulo de origen", .{enlace.nombre});
                try env.definir(self.allocator, enlace.nombre, val);
            }
            for (unidad.stmts) |*s| switch (s.dato) {
                .funcion, .estructura, .modelo, .importar => {},
                else => _ = try self.ejecStmt(s, env),
            };
        }
        self.global = entornos.get(programa.entrada).?;
        // Solo una definición propia de principal es punto de entrada.
        for (programa.entrada.stmts) |*s| if (s.dato == .funcion and std.mem.eql(u8, s.dato.funcion.nombre, "principal")) {
            _ = try self.llamarFuncion(&s.dato.funcion, &.{});
            break;
        };
    }

    pub fn ejecutar(self: *Interprete, programa: []Stmt) ErrorEjec!void {
        const marca = self.raices_temporales.items.len;
        defer self.raices_temporales.items.len = marca;
        for (programa) |*s| {
            switch (s.dato) {
                .funcion => |*f| try self.global.definir(self.allocator, f.nombre, .{ .funcion = f }),
                .estructura => |e| try self.registrarTipo(e.nombre, false, e.campos, &sin_metodos),
                .modelo => |m| try self.registrarTipo(m.nombre, true, m.campos, m.metodos),
                .importar => |imp| try self.procesarImportar(imp),
                else => _ = try self.ejecStmt(s, self.global),
            }
        }
        if (self.global.obtener("principal")) |v| {
            switch (v) {
                .funcion => |f| _ = try self.llamarFuncion(f, &.{}),
                else => {},
            }
        }
    }

    pub fn ejecBloque(self: *Interprete, cuerpo: []Stmt, env: *Entorno) ErrorEjec!Flujo {
        for (cuerpo) |*s| {
            const f = try self.ejecStmt(s, env);
            switch (f) {
                .normal => {},
                else => return f,
            }
        }
        return .normal;
    }

    pub fn ejecStmt(self: *Interprete, s: *Stmt, env: *Entorno) ErrorEjec!Flujo {
        const marca = self.raices_temporales.items.len;
        defer self.raices_temporales.items.len = marca;
        try self.raices_temporales.append(self.meta, @intFromPtr(env));
        try self.puntoSeguro();
        self.stmt_pos = s.pos;
        switch (s.dato) {
            .declaracion => |d| {
                const v = try self.copiarValor(try self.evalExpr(d.valor, env));
                try env.definir(self.allocator, d.nombre, v);
                return .normal;
            },
            // Left to right, as in Java, C# and JavaScript (decision I14): target
            // object, then index, then the value.
            .asignacion => |asig| {
                switch (asig.objetivo.*) {
                    .identificador => |nombre| {
                        const v = try self.copiarValor(try self.evalExpr(asig.valor, env));
                        if (!env.asignar(nombre, v)) try env.definir(self.allocator, nombre, v);
                    },
                    .indice => |ix| {
                        const obj = try self.evalExpr(ix.objeto, env);
                        const idx = try self.evalExpr(ix.indice, env);
                        const v = try self.copiarValor(try self.evalExpr(asig.valor, env));
                        switch (obj) {
                            .lista => |lst| {
                                const i = try self.indiceValido(lst, idx);
                                lst.items[i] = v;
                            },
                            .diccionario => |d| {
                                const clave = try self.comoTexto(idx, "clave de diccionario");
                                try d.put(self.allocator, clave, v);
                            },
                            else => return self.fallarCon(.E0311, "solo se puede asignar a índices de listas o diccionarios", .{}),
                        }
                    },
                    .acceso => |ac| {
                        const obj = try self.evalExpr(ac.objeto, env);
                        const v = try self.copiarValor(try self.evalExpr(asig.valor, env));
                        const inst = switch (obj) {
                            .instancia => |ins| ins,
                            else => return self.fallarCon(.E0311, "solo las instancias tienen campos asignables", .{}),
                        };
                        if (inst.campos.getPtr(ac.campo)) |ptr| {
                            ptr.* = v;
                        } else {
                            return self.fallarCon(.E0310, "el tipo '{s}' no tiene el campo '{s}'", .{ inst.tipo.nombre, ac.campo });
                        }
                    },
                    else => {
                        _ = try self.evalExpr(asig.valor, env);
                        return self.fallarCon(.E0311, "objetivo de asignación no soportado", .{});
                    },
                }
                return .normal;
            },
            .expresion => |e| {
                _ = try self.evalExpr(e, env);
                return .normal;
            },
            .retornar => |maybe| {
                const v = if (maybe) |e| try self.evalExpr(e, env) else Valor.nulo;
                return Flujo{ .retornar = v };
            },
            .romper => return .romper,
            .continuar => return .continuar,
            .si => |si| return self.ejecSi(si, env),
            .mientras => |m| return self.ejecMientras(m, env),
            .para => |p| return self.ejecPara(p, env),
            .funcion => |*f| {
                try env.definir(self.allocator, f.nombre, .{ .funcion = f });
                return .normal;
            },
            .estructura => |e| {
                try self.registrarTipo(e.nombre, false, e.campos, &sin_metodos);
                return .normal;
            },
            .modelo => |m| {
                try self.registrarTipo(m.nombre, true, m.campos, m.metodos);
                return .normal;
            },
            .importar => |imp| {
                try self.procesarImportar(imp);
                return .normal;
            },
            .intentar => |t| return self.ejecIntentar(t, env),
            .lanzar => |e| return self.ejecLanzar(e, env),
            // `hilo` lanza una tarea. En v0.1 se ejecuta de forma síncrona (sin
            // paralelismo real, que llegará con el runtime nativo).
            .hilo => |e| {
                _ = try self.evalExpr(e, env);
                return .normal;
            },
        }
    }

    pub fn ejecIntentar(self: *Interprete, t: Stmt.Intentar, env: *Entorno) ErrorEjec!Flujo {
        if (self.ejecBloque(t.cuerpo, env)) |flujo| {
            return flujo; // sin error: fluye normal (incluye retornar/romper/continuar)
        } else |err| {
            if (err == error.OutOfMemory or err == error.LimiteExcedido) return err;
            // error de ejecución: se atrapa y se liga a la variable de `capturar`.
            const val = try self.tomarErrorComoValor();
            self.error_valor = null;
            self.diag = null;
            try env.definir(self.allocator, t.variable, val);
            return self.ejecBloque(t.captura, env);
        }
    }

    pub fn ejecLanzar(self: *Interprete, e: *const Expr, env: *Entorno) ErrorEjec!Flujo {
        const v = try self.evalExpr(e, env);
        const falla: Valor = switch (v) {
            .falla => v,
            .texto => |t| .{ .falla = try self.crearFalla(t) },
            else => blk: {
                var buf: Buffer = .empty;
                defer buf.deinit(self.allocator);
                try self.formatearValor(&buf, v);
                break :blk .{ .falla = try self.crearFalla(try self.copiarTexto(buf.items)) };
            },
        };
        self.error_valor = falla;
        self.diag = falla.falla.mensaje;
        self.diag_codigo = .E0314;
        self.diag_pos = self.stmt_pos;
        return error.ErrorEjecucion;
    }

    pub fn tomarErrorComoValor(self: *Interprete) ErrorEjec!Valor {
        if (self.error_valor) |v| return v;
        return Valor{ .falla = try self.crearFalla(self.diag orelse "error de ejecución") };
    }

    pub fn registrarTipo(self: *Interprete, nombre: []const u8, es_referencia: bool, campos: []const ast.Campo, metodos: []const Stmt.Funcion) !void {
        const t = try self.a().create(TipoDef);
        t.* = .{ .nombre = nombre, .es_referencia = es_referencia, .campos = campos, .metodos = metodos };
        try self.global.definir(self.allocator, nombre, .{ .tipo = t });
        for (metodos) |*metodo| try self.entornos_funciones.put(self.allocator, metodo, self.global);
    }

    /// Copia según la semántica del tipo: `estructura` se clona en profundidad (valor);
    /// `modelo` y `lista` se comparten (referencia); los primitivos se copian por valor.
    pub fn copiarValor(self: *Interprete, v: Valor) ErrorEjec!Valor {
        switch (v) {
            .instancia => |inst| {
                if (inst.tipo.es_referencia) return v; // modelo: comparte la referencia
                const nueva = try self.allocator.create(Instancia);
                nueva.* = .{ .tipo = inst.tipo };
                try self.registrarGc(.{ .instancia = nueva });
                for (inst.tipo.campos) |c| {
                    const actual = inst.campos.get(c.nombre) orelse Valor.nulo;
                    try nueva.campos.put(self.allocator, c.nombre, try self.copiarValor(actual));
                }
                return .{ .instancia = nueva };
            },
            else => return v,
        }
    }

    pub fn construir(self: *Interprete, t: *const TipoDef, args: []const Valor) ErrorEjec!Valor {
        if (args.len != t.campos.len) {
            return self.fallarCon(.E0308, "'{s}' espera {d} campo(s), recibió {d}", .{ t.nombre, t.campos.len, args.len });
        }
        const inst = try self.allocator.create(Instancia);
        inst.* = .{ .tipo = t };
        try self.registrarGc(.{ .instancia = inst });
        for (t.campos, 0..) |c, i| {
            try inst.campos.put(self.allocator, c.nombre, try self.copiarValor(args[i]));
        }
        return .{ .instancia = inst };
    }

    pub fn ejecSi(self: *Interprete, si: Stmt.Si, env: *Entorno) ErrorEjec!Flujo {
        for (si.ramas) |r| {
            const c = try self.evalExpr(r.condicion, env);
            if (try self.esVerdadero(c)) return self.ejecBloque(r.cuerpo, env);
        }
        if (si.sino) |cuerpo| return self.ejecBloque(cuerpo, env);
        return .normal;
    }

    pub fn ejecMientras(self: *Interprete, m: Stmt.Mientras, env: *Entorno) ErrorEjec!Flujo {
        while (true) {
            const marca = self.raices_temporales.items.len;
            defer self.raices_temporales.items.len = marca;
            try self.puntoSeguro();
            const c = try self.evalExpr(m.condicion, env);
            if (!try self.esVerdadero(c)) break;
            const f = try self.ejecBloque(m.cuerpo, env);
            switch (f) {
                .normal, .continuar => {},
                .romper => break,
                .retornar => return f,
            }
        }
        return .normal;
    }

    pub fn ejecPara(self: *Interprete, p: Stmt.Para, env: *Entorno) ErrorEjec!Flujo {
        const iterable = try self.evalExpr(p.iterable, env);
        // Se itera una instantánea: el cuerpo puede agregar elementos (lo que
        // reubicaría `l.items`) o reemplazarlos. Cada elemento queda como raíz
        // temporal de la sentencia para que el GC no lo libere a mitad del bucle.
        const items: []Valor = switch (iterable) {
            .lista => |l| try self.allocator.dupe(Valor, l.items),
            // `para` sobre diccionario itera sus claves (texto).
            .diccionario => |d| blk: {
                const claves = d.keys();
                const buf = try self.allocator.alloc(Valor, claves.len);
                for (claves, 0..) |k, j| buf[j] = .{ .texto = k };
                break :blk buf;
            },
            else => return self.fallarCon(.E0313, "'para' requiere una lista o diccionario (usa rango(n) para números)", .{}),
        };
        defer self.allocator.free(items);
        try self.raices_temporales.ensureUnusedCapacity(self.meta, items.len);
        for (items) |v| if (punteroValor(v)) |ptr| self.raices_temporales.appendAssumeCapacity(ptr);
        var i: usize = 0;
        while (i < items.len) : (i += 1) {
            const marca = self.raices_temporales.items.len;
            defer self.raices_temporales.items.len = marca;
            try self.puntoSeguro();
            try env.definir(self.allocator, p.variable, try self.copiarValor(items[i]));
            const f = try self.ejecBloque(p.cuerpo, env);
            switch (f) {
                .normal, .continuar => {},
                .romper => break,
                .retornar => return f,
            }
        }
        return .normal;
    }

    pub fn comoLista(self: *Interprete, v: Valor, contexto: []const u8) ErrorEjec!*Lista {
        return switch (v) {
            .lista => |l| l,
            else => self.fallarCon(.E0309, "se esperaba una lista para {s}", .{contexto}),
        };
    }

    pub fn comoTexto(self: *Interprete, v: Valor, contexto: []const u8) ErrorEjec![]const u8 {
        return switch (v) {
            .texto => |t| t,
            else => self.fallarCon(.E0309, "se esperaba texto para {s}", .{contexto}),
        };
    }

    pub fn indiceValido(self: *Interprete, lst: *Lista, idx: Valor) ErrorEjec!usize {
        const i = switch (idx) {
            .entero => |n| n,
            else => return self.fallarCon(.E0309, "el índice debe ser un entero", .{}),
        };
        if (i < 0 or i >= @as(i64, @intCast(lst.items.len))) {
            return self.fallarCon(.E0304, "índice fuera de rango: {d} (longitud {d})", .{ i, lst.items.len });
        }
        return @intCast(i);
    }

    pub fn llamarFuncion(self: *Interprete, f: *const Stmt.Funcion, args: []const Valor) ErrorEjec!Valor {
        try self.entrarLlamada();
        defer self.profundidad_llamadas -= 1;
        if (args.len != f.params.len) {
            return self.fallarCon(.E0308, "'{s}' espera {d} argumento(s), recibió {d}", .{ f.nombre, f.params.len, args.len });
        }
        const anterior = self.global;
        self.global = self.entornos_funciones.get(f) orelse self.global;
        defer self.global = anterior;
        const local = try self.nuevoEntorno(self.global);
        for (f.params, args) |p, arg| try local.definir(self.allocator, p.nombre, try self.copiarValor(arg));
        const flujo = try self.ejecBloque(f.cuerpo, local);
        const resultado: Valor = switch (flujo) {
            .retornar => |v| v,
            else => .nulo,
        };
        // Una función `asincrona` devuelve una Promesa (resuelta de forma síncrona en v0.1).
        if (f.asincrona) {
            const p = try self.allocator.create(Promesa);
            p.* = .{ .valor = resultado };
            try self.registrarGc(.{ .promesa = p });
            return .{ .promesa = p };
        }
        return resultado;
    }

    pub fn llamarMetodo(self: *Interprete, inst: *Instancia, f: *const Stmt.Funcion, args: []const Valor) ErrorEjec!Valor {
        try self.entrarLlamada();
        defer self.profundidad_llamadas -= 1;
        if (args.len != f.params.len) {
            return self.fallarCon(.E0308, "'{s}' espera {d} argumento(s), recibió {d}", .{ f.nombre, f.params.len, args.len });
        }
        const anterior = self.global;
        self.global = self.entornos_funciones.get(f) orelse self.global;
        defer self.global = anterior;
        const local = try self.nuevoEntornoConSelf(self.global, inst);
        try local.definir(self.allocator, "yo", .{ .instancia = inst });
        for (f.params, args) |p, arg| try local.definir(self.allocator, p.nombre, try self.copiarValor(arg));
        const flujo = try self.ejecBloque(f.cuerpo, local);
        return switch (flujo) {
            .retornar => |v| v,
            else => .nulo,
        };
    }

    pub fn entrarLlamada(self: *Interprete) ErrorEjec!void {
        if (self.profundidad_llamadas >= limites.llamadas) return self.fallarCon(.E0404, "desbordamiento de pila", .{});
        self.profundidad_llamadas += 1;
    }

    pub fn esVerdadero(self: *Interprete, v: Valor) ErrorEjec!bool {
        return switch (v) {
            .logico => |b| b,
            else => self.fallarCon(.E0307, "la condición debe ser un valor lógico (verdadero/falso)", .{}),
        };
    }

    // — Evaluación de expresiones —

    pub fn evalExpr(self: *Interprete, e: *const Expr, env: *Entorno) ErrorEjec!Valor {
        const valor = try self.evalExprInterna(e, env);
        try self.proteger(valor);
        return valor;
    }

    pub fn evalExprInterna(self: *Interprete, e: *const Expr, env: *Entorno) ErrorEjec!Valor {
        switch (e.*) {
            .literal_entero => |s| {
                const n = std.fmt.parseInt(i64, s, 10) catch return self.fallarCon(.E0303, "desbordamiento de entero", .{});
                return .{ .entero = n };
            },
            .literal_decimal => |s| {
                const d = std.fmt.parseFloat(f64, s) catch return self.fallarCon(.E0303, "decimal inválido: {s}", .{s});
                return .{ .decimal = d };
            },
            .literal_texto => |s| return .{ .texto = try self.decodificarTexto(s) },
            .literal_bool => |b| return .{ .logico = b },
            .literal_nulo => return .nulo,
            .identificador => |nombre| {
                if (env.obtener(nombre)) |v| return v;
                if (sugerirNombre(env, nombre)) |m|
                    return self.fallarCon(.E0301, "variable no definida: {s}; ¿quisiste decir '{s}'?", .{ nombre, m });
                return self.fallarCon(.E0301, "variable no definida: {s}", .{nombre});
            },
            .unaria => |u| return self.evalUnaria(u, env),
            .binaria => |b| return self.evalBinaria(b, env),
            .llamada => |l| return self.evalLlamada(l, env),
            .acceso => |ac| {
                const obj = try self.evalExpr(ac.objeto, env);
                switch (obj) {
                    .falla => |f| {
                        if (std.mem.eql(u8, ac.campo, "mensaje")) return .{ .texto = f.mensaje };
                        return self.fallarCon(.E0310, "un error solo expone el campo 'mensaje'", .{});
                    },
                    .instancia => |inst| {
                        if (inst.campos.get(ac.campo)) |val| return val;
                        for (inst.tipo.metodos) |*m| {
                            if (std.mem.eql(u8, m.nombre, ac.campo)) {
                                const bm = try self.allocator.create(MetodoLigado);
                                bm.* = .{ .instancia = inst, .funcion = m };
                                try self.registrarGc(.{ .metodo = bm });
                                return .{ .metodo = bm };
                            }
                        }
                        return self.fallarCon(.E0310, "el tipo '{s}' no tiene el campo ni método '{s}'", .{ inst.tipo.nombre, ac.campo });
                    },
                    .modulo => |m| {
                        if (m.miembros.get(ac.campo)) |val| return val;
                        return self.fallarCon(.E0310, "el módulo '{s}' no tiene '{s}'", .{ m.nombre, ac.campo });
                    },
                    else => return self.fallarCon(.E0310, "solo las instancias, errores y módulos tienen miembros (acceso a '.{s}')", .{ac.campo}),
                }
            },
            .lista => |elems| {
                const lst = try self.nuevaLista();
                for (elems) |el| try lst.append(self.allocator, try self.copiarValor(try self.evalExpr(el, env)));
                return .{ .lista = lst };
            },
            .diccionario => |pares| {
                const d = try self.nuevoDiccionario();
                for (pares) |par| {
                    const clave = try self.comoTexto(try self.evalExpr(par.clave, env), "clave de diccionario");
                    const valor = try self.copiarValor(try self.evalExpr(par.valor, env));
                    try d.put(self.allocator, clave, valor);
                }
                return .{ .diccionario = d };
            },
            .indice => |ix| {
                const obj = try self.evalExpr(ix.objeto, env);
                const idx = try self.evalExpr(ix.indice, env);
                switch (obj) {
                    .lista => |lst| {
                        const i = try self.indiceValido(lst, idx);
                        return lst.items[i];
                    },
                    .diccionario => |d| {
                        const clave = try self.comoTexto(idx, "clave de diccionario");
                        if (d.get(clave)) |v| return v;
                        return self.fallarCon(.E0305, "clave no encontrada: {s}", .{clave});
                    },
                    else => return self.fallarCon(.E0306, "solo se pueden indexar listas o diccionarios", .{}),
                }
            },
        }
    }

    pub fn evalUnaria(self: *Interprete, u: Expr.Unaria, env: *Entorno) ErrorEjec!Valor {
        const v = try self.evalExpr(u.operando, env);
        switch (u.op) {
            .menos => return switch (v) {
                .entero => |n| if (n == std.math.minInt(i64)) self.fallarCon(.E0303, "desbordamiento de entero", .{}) else .{ .entero = -n },
                .decimal => |d| .{ .decimal = -d },
                else => self.fallarCon(.E0306, "la negación aritmética requiere un número", .{}),
            },
            .no_logico => return switch (v) {
                .logico => |b| .{ .logico = !b },
                else => self.fallarCon(.E0306, "'!' requiere un valor lógico", .{}),
            },
            // `esperar` resuelve una promesa; sobre cualquier otro valor es pass-through.
            .kw_esperar => return switch (v) {
                .promesa => |p| p.valor,
                else => v,
            },
            else => return self.fallarCon(.E0306, "operador unario desconocido", .{}),
        }
    }

    pub fn evalBinaria(self: *Interprete, b: Expr.Binaria, env: *Entorno) ErrorEjec!Valor {
        // Cortocircuito lógico.
        if (b.op == .y_logico or b.op == .o_logico) {
            const izq = try self.evalExpr(b.izq, env);
            const li = try self.esVerdadero(izq);
            if (b.op == .y_logico and !li) return .{ .logico = false };
            if (b.op == .o_logico and li) return .{ .logico = true };
            const der = try self.evalExpr(b.der, env);
            return .{ .logico = try self.esVerdadero(der) };
        }

        const izq = try self.evalExpr(b.izq, env);
        const der = try self.evalExpr(b.der, env);
        return self.aplicarBinario(b.op, izq, der);
    }

    pub fn aplicarBinario(self: *Interprete, op: tk.TipoToken, izq: Valor, der: Valor) ErrorEjec!Valor {
        const T = std.meta.activeTag;

        // Concatenación de texto con '+'.
        if (op == .mas and T(izq) == .texto and T(der) == .texto) {
            var out: Buffer = .empty;
            defer out.deinit(self.allocator);
            try out.appendSlice(self.allocator, izq.texto);
            try out.appendSlice(self.allocator, der.texto);
            return .{ .texto = try self.copiarTexto(out.items) };
        }

        // Igualdad general.
        if (op == .igual or op == .distinto) {
            const eq = sonIguales(izq, der);
            return .{ .logico = if (op == .igual) eq else !eq };
        }

        const li = comoDecimal(izq);
        const ld = comoDecimal(der);
        if (li == null or ld == null) return self.fallarCon(.E0306, "la operación '{s}' requiere números", .{@tagName(op)});

        // Comparaciones por valor matemático exacto (sin pasar enteros por f64).
        // NaN no es ordenable: toda comparación de orden con NaN es falsa.
        switch (op) {
            .menor, .mayor, .menor_igual, .mayor_igual => {
                const orden = ordenNumerico(izq, der) orelse return .{ .logico = false };
                return .{ .logico = switch (op) {
                    .menor => orden == .lt,
                    .mayor => orden == .gt,
                    .menor_igual => orden != .gt,
                    else => orden != .lt,
                } };
            },
            else => {},
        }

        // Aritmética: entero puro si ambos son enteros; si no, decimal.
        if (T(izq) == .entero and T(der) == .entero) {
            const x = izq.entero;
            const y = der.entero;
            return switch (op) {
                .mas => self.enteroComprobado(@addWithOverflow(x, y)),
                .menos => self.enteroComprobado(@subWithOverflow(x, y)),
                .por => self.enteroComprobado(@mulWithOverflow(x, y)),
                .entre => if (y == 0) self.fallarCon(.E0302, "división por cero", .{}) else if (x == std.math.minInt(i64) and y == -1) self.fallarCon(.E0303, "desbordamiento de entero", .{}) else .{ .entero = @divTrunc(x, y) },
                .modulo => if (y == 0) self.fallarCon(.E0302, "módulo por cero", .{}) else if (x == std.math.minInt(i64) and y == -1) .{ .entero = 0 } else .{ .entero = @rem(x, y) },
                else => self.fallarCon(.E0306, "operador binario no soportado: {s}", .{@tagName(op)}),
            };
        } else {
            const x = li.?;
            const y = ld.?;
            return switch (op) {
                .mas => .{ .decimal = x + y },
                .menos => .{ .decimal = x - y },
                .por => .{ .decimal = x * y },
                .entre => if (y == 0) self.fallarCon(.E0302, "división por cero", .{}) else .{ .decimal = x / y },
                .modulo => self.fallarCon(.E0306, "'%' requiere enteros", .{}),
                else => self.fallarCon(.E0306, "operador binario no soportado: {s}", .{@tagName(op)}),
            };
        }
    }

    pub fn enteroComprobado(self: *Interprete, resultado: struct { i64, u1 }) ErrorEjec!Valor {
        if (resultado[1] != 0) return self.fallarCon(.E0303, "desbordamiento de entero", .{});
        return .{ .entero = resultado[0] };
    }

    pub fn evalLlamada(self: *Interprete, l: Expr.Llamada, env: *Entorno) ErrorEjec!Valor {
        const callee = try self.evalExpr(l.callee, env);
        const argv = try self.allocator.alloc(Valor, l.args.len);
        defer self.allocator.free(argv);
        for (l.args, 0..) |arg, i| argv[i] = try self.evalExpr(arg, env);
        switch (callee) {
            .nativa => |f| return f(self, argv),
            .funcion => |f| return self.llamarFuncion(f, argv),
            .tipo => |t| return self.construir(t, argv),
            .metodo => |m| return self.llamarMetodo(m.instancia, m.funcion, argv),
            else => return self.fallarCon(.E0312, "el valor no es invocable", .{}),
        }
    }

    pub fn decodificarTexto(self: *Interprete, lex: []const u8) ErrorEjec![]const u8 {
        const texto = try numeros.decodificarTexto(self.allocator, lex);
        try self.registrarGc(.{ .texto = texto });
        return texto;
    }

    pub fn copiarTexto(self: *Interprete, s: []const u8) ErrorEjec![]const u8 {
        const copia = try self.allocator.dupe(u8, s);
        try self.registrarGc(.{ .texto = copia });
        return copia;
    }

    pub fn nuevaLista(self: *Interprete) ErrorEjec!*Lista {
        const lst = try self.allocator.create(Lista);
        lst.* = .empty;
        try self.registrarGc(.{ .lista = lst });
        return lst;
    }

    pub fn nuevoDiccionario(self: *Interprete) ErrorEjec!*Diccionario {
        const d = try self.allocator.create(Diccionario);
        d.* = .empty;
        try self.registrarGc(.{ .diccionario = d });
        return d;
    }

    pub fn formatearValor(self: *Interprete, out: *Buffer, v: Valor) ErrorEjec!void {
        return self.formatearAnidado(out, v, 0);
    }

    /// El nivel acota la recursión: una lista que se contiene a sí misma (o un
    /// anidamiento extremo) produce un error de Alma en vez de agotar el stack.
    pub fn formatearAnidado(self: *Interprete, out: *Buffer, v: Valor, nivel: usize) ErrorEjec!void {
        if (nivel > limites.anidamiento) return self.fallarCon(.E0405, "estructura demasiado anidada para mostrarse (¿contiene un ciclo?)", .{});
        switch (v) {
            .nulo => try out.appendSlice(self.allocator, "nulo"),
            .entero => |n| {
                var temporal: [32]u8 = undefined;
                const bytes = std.fmt.bufPrint(&temporal, "{d}", .{n}) catch return self.fallarCon(.E0318, "no se pudo formatear el entero", .{});
                try out.appendSlice(self.allocator, bytes);
            },
            .decimal => |d| {
                var temporal: [numeros.max_decimal]u8 = undefined;
                try out.appendSlice(self.allocator, numeros.formatearDecimal(&temporal, d));
            },
            .texto => |s| try out.appendSlice(self.allocator, s),
            .logico => |b| try out.appendSlice(self.allocator, if (b) "verdadero" else "falso"),
            .funcion => try out.appendSlice(self.allocator, "<funcion>"),
            .nativa => try out.appendSlice(self.allocator, "<nativa>"),
            .lista => |lst| {
                try out.append(self.allocator, '[');
                for (lst.items, 0..) |item, i| {
                    if (i > 0) try out.appendSlice(self.allocator, ", ");
                    try self.formatearAnidado(out, item, nivel + 1);
                }
                try out.append(self.allocator, ']');
            },
            .diccionario => |d| {
                try out.append(self.allocator, '{');
                const ks = d.keys();
                for (ks, 0..) |k, i| {
                    if (i > 0) try out.appendSlice(self.allocator, ", ");
                    try out.append(self.allocator, '"');
                    try out.appendSlice(self.allocator, k);
                    try out.appendSlice(self.allocator, "\": ");
                    try self.formatearAnidado(out, d.get(k).?, nivel + 1);
                }
                try out.append(self.allocator, '}');
            },
            .instancia => |inst| {
                try out.appendSlice(self.allocator, inst.tipo.nombre);
                try out.append(self.allocator, '(');
                for (inst.tipo.campos, 0..) |c, i| {
                    if (i > 0) try out.appendSlice(self.allocator, ", ");
                    try out.appendSlice(self.allocator, c.nombre);
                    try out.append(self.allocator, '=');
                    try self.formatearAnidado(out, inst.campos.get(c.nombre) orelse Valor.nulo, nivel + 1);
                }
                try out.append(self.allocator, ')');
            },
            .tipo => |t| {
                try out.appendSlice(self.allocator, "<tipo ");
                try out.appendSlice(self.allocator, t.nombre);
                try out.append(self.allocator, '>');
            },
            .metodo => |m| {
                try out.appendSlice(self.allocator, "<metodo ");
                try out.appendSlice(self.allocator, m.funcion.nombre);
                try out.append(self.allocator, '>');
            },
            .falla => |f| {
                try out.appendSlice(self.allocator, "<error: ");
                try out.appendSlice(self.allocator, f.mensaje);
                try out.append(self.allocator, '>');
            },
            .promesa => try out.appendSlice(self.allocator, "<promesa>"),
            .modulo => |m| {
                try out.appendSlice(self.allocator, "<modulo ");
                try out.appendSlice(self.allocator, m.nombre);
                try out.append(self.allocator, '>');
            },
        }
    }
};

/// Closest visible name to `nombre` along the scope chain (including the fields of
/// `yo` inside methods), for «¿quisiste decir…?».
fn sugerirNombre(env: *Entorno, nombre: []const u8) ?[]const u8 {
    var s = diagnostico.Sugeridor{ .objetivo = nombre };
    var actual: ?*Entorno = env;
    while (actual) |e| : (actual = e.padre) {
        var it = e.mapa.keyIterator();
        while (it.next()) |k| s.considerar(k.*);
        if (e.self_inst) |inst| {
            var campos = inst.campos.keyIterator();
            while (campos.next()) |k| s.considerar(k.*);
        }
    }
    return s.mejor;
}
