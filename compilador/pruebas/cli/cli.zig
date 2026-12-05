//! Pruebas de CLI de Alma (antes cli.ps1, compilar.ps1, limites.ps1, modulos.ps1 y propio.ps1).
//!
//! Programa host multiplataforma: ejecuta el binario `alma` sobre programas de entrada y
//! comprueba salida, código de salida y mensajes. Los casos que dependen de Windows x64
//! (backend propio PE) se omiten con un mensaje «omitido: ...» en el resto de sistemas.
//! El backend C usa el `zig` del PATH, como las pruebas diferenciales.
//!
//! Uso: cli <seccion> <alma> <dir-trabajo>   (lo invoca `zig build pruebas-cli`)
//! Secciones: comandos, compilar, limites, modulos, propio.

const std = @import("std");
const builtin = @import("builtin");

const es_windows = builtin.os.tag == .windows;
const propio_disponible = es_windows and builtin.cpu.arch == .x86_64;
const ext_exe = if (es_windows) ".exe" else "";
const timeout: std.Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(120), .clock = .awake } };

const Res = struct {
    codigo: i32, // -1 si el proceso no terminó con un código de salida
    stdout: []const u8,
    stderr: []const u8,
    /// stdout + stderr sin espacios en los extremos (como `2>&1 | Out-String` recortado).
    texto: []const u8,
};

const Opciones = struct {
    env: ?*const std.process.Environ.Map = null,
    cwd: ?[]const u8 = null,
};

const Ctx = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    alma: []const u8,
    casos: []const u8,
    env_base: *std.process.Environ.Map,
    n: usize = 0,

    fn comprobar(c: *Ctx, cond: bool, comptime f: []const u8, args: anytype) void {
        if (!cond) {
            std.debug.print("FALLA: " ++ f ++ "\n", args);
            std.process.exit(1);
        }
        c.n += 1;
    }

    fn ruta(c: *Ctx, nombre: []const u8) []const u8 {
        return std.fs.path.join(c.arena, &.{ c.casos, nombre }) catch @panic("memoria");
    }

    /// Guarda `<nombre>` (con extensión) en el directorio de casos, creando subdirectorios.
    fn guardar(c: *Ctx, nombre: []const u8, contenido: []const u8) []const u8 {
        const r = c.ruta(nombre);
        const cwd = std.Io.Dir.cwd();
        if (std.fs.path.dirname(r)) |d| cwd.createDirPath(c.io, d) catch |e| c.comprobar(false, "no se pudo crear {s}: {s}", .{ d, @errorName(e) });
        cwd.writeFile(c.io, .{ .sub_path = r, .data = contenido }) catch |e| c.comprobar(false, "no se pudo escribir {s}: {s}", .{ r, @errorName(e) });
        return r;
    }

    fn leer(c: *Ctx, r: []const u8) []const u8 {
        return std.Io.Dir.cwd().readFileAlloc(c.io, r, c.arena, .limited(1 << 26)) catch |e| {
            c.comprobar(false, "no se pudo leer {s}: {s}", .{ r, @errorName(e) });
            unreachable;
        };
    }

    fn existe(c: *Ctx, r: []const u8) bool {
        std.Io.Dir.cwd().access(c.io, r, .{}) catch return false;
        return true;
    }

    fn correr(c: *Ctx, argv: []const []const u8, o: Opciones) Res {
        const r = std.process.run(c.arena, c.io, .{
            .argv = argv,
            .timeout = timeout,
            .environ_map = o.env,
            .cwd = if (o.cwd) |d| .{ .path = d } else .inherit,
        }) catch |e| {
            c.comprobar(false, "no se pudo ejecutar {s}: {s}", .{ argv[0], @errorName(e) });
            unreachable;
        };
        const codigo: i32 = switch (r.term) {
            .exited => |x| x,
            else => -1,
        };
        const out = norm(c.arena, r.stdout);
        const err = norm(c.arena, r.stderr);
        const junto = std.mem.concat(c.arena, u8, &.{ out, err }) catch @panic("memoria");
        return .{ .codigo = codigo, .stdout = out, .stderr = err, .texto = std.mem.trim(u8, junto, " \t\r\n") };
    }

    /// Ejecuta `alma <args...>`.
    fn invocar(c: *Ctx, args: []const []const u8) Res {
        return c.invocarCon(args, .{});
    }
    fn invocarCon(c: *Ctx, args: []const []const u8, o: Opciones) Res {
        var argv: std.ArrayListUnmanaged([]const u8) = .empty;
        argv.append(c.arena, c.alma) catch @panic("memoria");
        argv.appendSlice(c.arena, args) catch @panic("memoria");
        return c.correr(argv.items, o);
    }

    /// `alma analizar|ejecutar|compilar <ruta>` deben fallar con código 1 y `msg` en stderr.
    fn errorAlma(c: *Ctx, r: []const u8, msg: []const u8) void {
        for ([_][]const u8{ "analizar", "ejecutar", "compilar" }) |cmd| {
            const x = c.invocar(&.{ cmd, r });
            c.comprobar(x.codigo == 1 and tiene(x.stderr, msg), "{s} esperaba '{s}': {d} {s}", .{ cmd, msg, x.codigo, x.stderr });
        }
    }

    fn envPath(c: *Ctx, path: []const u8) *std.process.Environ.Map {
        const m = c.arena.create(std.process.Environ.Map) catch @panic("memoria");
        m.* = c.env_base.clone(c.arena) catch @panic("memoria");
        m.put("PATH", path) catch @panic("memoria");
        return m;
    }

    fn contarTmp(c: *Ctx) usize {
        var dir = std.Io.Dir.cwd().openDir(c.io, c.casos, .{ .iterate = true }) catch return 0;
        defer dir.close(c.io);
        var n: usize = 0;
        var it = dir.iterate();
        while (it.next(c.io) catch null) |e| {
            if (e.kind == .directory and std.mem.startsWith(u8, e.name, ".alma-tmp-")) n += 1;
        }
        return n;
    }
};

fn norm(a: std.mem.Allocator, s: []const u8) []const u8 {
    return std.mem.replaceOwned(u8, a, s, "\r\n", "\n") catch @panic("memoria");
}

fn tiene(h: []const u8, n: []const u8) bool {
    return std.mem.indexOf(u8, h, n) != null;
}

fn fmt(c: *Ctx, comptime f: []const u8, args: anytype) []const u8 {
    return std.fmt.allocPrint(c.arena, f, args) catch @panic("memoria");
}

/// Ruta del ejecutable que `alma compilar` produce por defecto junto al fuente.
fn binarioDefecto(c: *Ctx, fuente: []const u8) []const u8 {
    return fmt(c, "{s}{s}", .{ fuente[0 .. fuente.len - ".alma".len], ext_exe });
}

fn sha256(datos: []const u8) [32]u8 {
    var h: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(datos, &h, .{});
    return h;
}

fn omitido(seccion: []const u8, motivo: []const u8) void {
    std.debug.print("omitido: {s}: {s}\n", .{ seccion, motivo });
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 4) {
        std.debug.print("Uso: cli <seccion> <alma> <dir-trabajo>\n", .{});
        std.process.exit(2);
    }
    const seccion = args[1];
    const cwd = std.Io.Dir.cwd();
    const alma = try cwd.realPathFileAlloc(io, args[2], arena);
    cwd.deleteTree(io, args[3]) catch {};
    try cwd.createDirPath(io, args[3]);
    const casos = try cwd.realPathFileAlloc(io, args[3], arena);
    var c: Ctx = .{ .arena = arena, .io = io, .alma = alma, .casos = casos, .env_base = init.environ_map };

    if (std.mem.eql(u8, seccion, "comandos")) {
        comandos(&c);
    } else if (std.mem.eql(u8, seccion, "compilar")) {
        compilar(&c);
    } else if (std.mem.eql(u8, seccion, "limites")) {
        limites(&c);
    } else if (std.mem.eql(u8, seccion, "modulos")) {
        modulos(&c);
    } else if (std.mem.eql(u8, seccion, "propio")) {
        propio(&c);
    } else {
        std.debug.print("Sección desconocida: {s}\n", .{seccion});
        std.process.exit(2);
    }
    std.debug.print("{d} comprobaciones correctas ({s}).\n", .{ c.n, seccion });
}

// ---------------------------------------------------------------- comandos (cli.ps1)

fn probarSalida(c: *Ctx, nombre: []const u8, fuente: []const u8, esperado: []const u8) void {
    const archivo = c.guardar(fmt(c, "{s}.alma", .{nombre}), fuente);
    var r = c.invocar(&.{ "ejecutar", archivo });
    c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.texto, esperado), "Intérprete: {s} : {s}", .{ nombre, r.texto });
    r = c.invocar(&.{ "compilar", archivo });
    c.comprobar(r.codigo == 0, "Compilación: {s} : {s}", .{ nombre, r.texto });
    const nat = c.correr(&.{binarioDefecto(c, archivo)}, .{});
    c.comprobar(nat.codigo == 0 and std.mem.eql(u8, nat.texto, esperado), "Runtime nativo: {s} : {s}", .{ nombre, nat.texto });
}

fn probarErrorRuntime(c: *Ctx, nombre: []const u8, cuerpo: []const u8, diagnostico: []const u8) void {
    const archivo = c.guardar(fmt(c, "{s}.alma", .{nombre}), fmt(c, "funcion principal()\n{s}\nfin\n", .{cuerpo}));
    var r = c.invocar(&.{ "ejecutar", archivo });
    c.comprobar(r.codigo == 1 and tiene(r.texto, diagnostico), "Intérprete: {s} : {d} {s}", .{ nombre, r.codigo, r.texto });
    r = c.invocar(&.{ "compilar", archivo });
    c.comprobar(r.codigo == 0, "Compilación: {s} : {s}", .{ nombre, r.texto });
    const nat = c.correr(&.{binarioDefecto(c, archivo)}, .{});
    c.comprobar(nat.codigo != 0 and tiene(nat.texto, diagnostico), "Runtime nativo: {s} : {s}", .{ nombre, nat.texto });
}

fn comandos(c: *Ctx) void {
    const invalido = c.guardar("constante.alma",
        \\funcion principal()
        \\    fijo x = 1
        \\    x = 2
        \\    imprimir("NO DEBE EJECUTARSE")
        \\fin
        \\
    );
    for ([_][]const u8{ "analizar", "ejecutar", "compilar" }) |cmd| {
        const r = c.invocar(&.{ cmd, invalido });
        c.comprobar(r.codigo != 0 and tiene(r.texto, "constante"), "Falta validación en {s}", .{cmd});
        c.comprobar(!tiene(r.texto, "NO DEBE EJECUTARSE"), "Se ejecutó código inválido en {s}", .{cmd});
    }
    c.comprobar(!c.existe(c.ruta("constante.c")), "Se generó C pese al error semántico", .{});
    for ([_][]const u8{ "analizar", "ejecutar", "compilar", "ast", "tokens" }) |cmd| {
        const r = c.invocar(&.{ cmd, c.ruta("ausente.alma") });
        c.comprobar(r.codigo != 0, "Archivo ausente devuelve éxito en {s}", .{cmd});
    }
    var r = c.invocar(&.{"desconocido"});
    c.comprobar(r.codigo != 0, "Comando desconocido devuelve éxito", .{});
    r = c.invocar(&.{"lsp"});
    c.comprobar(r.codigo != 0, "Comando pendiente devuelve éxito", .{});

    const runtime = c.guardar("runtime.alma",
        \\funcion principal()
        \\    imprimir("antes del error")
        \\    imprimir(1 / 0)
        \\fin
        \\
    );
    r = c.invocar(&.{ "ejecutar", runtime });
    c.comprobar(r.codigo != 0 and tiene(r.texto, "antes del error"), "Se perdió la salida o el error de ejecución", .{});
    c.comprobar(tiene(r.stderr, "error de ejecución [E0302]: división por cero"), "Falta el código en el error de ejecución: {s}", .{r.stderr});
    // Every diagnostic kind prints its stable code between brackets.
    r = c.invocar(&.{ "analizar", invalido });
    c.comprobar(tiene(r.stderr, "error semántico [E0203]: no se puede reasignar la constante"), "Falta el código en el error semántico: {s}", .{r.stderr});
    r = c.invocar(&.{ "ejecutar", c.guardar("sintaxis.alma", "x = (1 + 2\n") });
    c.comprobar(r.codigo != 0 and tiene(r.stderr, "error de sintaxis [E0101]: "), "Falta el código en el error de sintaxis: {s}", .{r.stderr});
    r = c.invocar(&.{ "explicar", "E0101" });
    c.comprobar(r.codigo == 0 and tiene(r.stdout, "E0101: ") and tiene(r.stdout, "Ejemplo:"), "alma explicar E0101: {s}", .{r.stdout});
    r = c.invocar(&.{ "explicar", "e301" });
    c.comprobar(r.codigo == 0 and tiene(r.stdout, "E0301: Variable no definida"), "alma explicar acepta minúsculas: {s}", .{r.stdout});
    r = c.invocar(&.{"explicar"});
    c.comprobar(r.codigo == 0 and tiene(r.stdout, "E0101  ") and tiene(r.stdout, "E0509  "), "alma explicar sin argumento lista todo: {s}", .{r.stdout});
    r = c.invocar(&.{ "explicar", "E9999" });
    c.comprobar(r.codigo != 0, "alma explicar con un código inexistente debe fallar", .{});

    _ = c.guardar("operaciones.alma",
        \\exportar funcion doble(n: entero) -> entero
        \\    retornar n * 2
        \\fin
        \\
    );
    const principal = c.guardar("principal.alma",
        \\importar doble desde "operaciones"
        \\funcion principal()
        \\    imprimir(doble(26))
        \\    a = 9007199254740992
        \\    b = 9007199254740993
        \\    imprimir(a == b, a != b, a < b, b > a, b <= a, a >= b)
        \\    imprimir(-b < -a, -b == -a)
        \\    minimo = -9223372036854775807 - 1
        \\    imprimir(minimo % -1, -7 / 3, -7 % 3)
        \\fin
        \\
    );
    const interpretado = c.invocar(&.{ "ejecutar", principal });
    c.comprobar(interpretado.codigo == 0, "{s}", .{interpretado.texto});
    const ir = c.invocar(&.{ "ir", principal });
    c.comprobar(ir.codigo == 0, "{s}", .{ir.texto});
    const doc = std.json.parseFromSliceLeaky(std.json.Value, c.arena, ir.stdout, .{}) catch |e| {
        c.comprobar(false, "IR no es JSON válido: {s}", .{@errorName(e)});
        unreachable;
    };
    const ok_ir = doc == .object and blk: {
        const v = doc.object.get("version") orelse break :blk false;
        const f = doc.object.get("funciones") orelse break :blk false;
        break :blk v == .integer and v.integer == 1 and f == .array and f.array.items.len == 2;
    };
    c.comprobar(ok_ir, "IR sin módulos o versión incorrecta", .{});
    const esperado = "52\nfalso verdadero verdadero verdadero falso falso\nverdadero falso\n0 -2 -1";
    c.comprobar(std.mem.eql(u8, interpretado.texto, esperado), "Resultado interpretado incorrecto: {s}", .{interpretado.texto});
    r = c.invocar(&.{ "compilar", principal });
    c.comprobar(r.codigo == 0, "{s}", .{r.texto});
    const nativo = c.correr(&.{binarioDefecto(c, principal)}, .{});
    c.comprobar(nativo.codigo == 0, "Falló el ejecutable nativo", .{});
    c.comprobar(std.mem.eql(u8, nativo.texto, esperado), "El resultado nativo difiere del intérprete: {s}", .{nativo.texto});

    _ = c.guardar("mod_const.alma",
        \\exportar fijo FACTOR = 100
        \\exportar funcion sumar(a: entero, b: entero) -> entero
        \\    retornar a + b
        \\fin
        \\
    );
    const test_mod = c.guardar("test_mod.alma",
        \\importar FACTOR desde "mod_const"
        \\importar sumar desde "mod_const"
        \\funcion principal()
        \\    imprimir(sumar(10, FACTOR))
        \\fin
        \\
    );
    r = c.invocar(&.{ "ejecutar", test_mod });
    c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.texto, "110"), "La exportación de constantes y funciones falló", .{});
    std.debug.print("[OK] Módulos con Constantes\n", .{});

    probarSalida(c, "memoria-textos",
        \\funcion renovar(base: texto, i: entero) -> texto
        \\    local = base + texto(i)
        \\    copia = local
        \\    local = "descartado"
        \\    retornar copia
        \\fin
        \\funcion identidad(s: texto) -> texto
        \\    retornar texto(s)
        \\fin
        \\funcion principal()
        \\    i = 0
        \\    mientras i < 2000
        \\        t = renovar("v" + texto(i), i)
        \\        alias = identidad(t)
        \\        t = t
        \\        si i % 2 == 0
        \\            texto(i)
        \\            i = i + 1
        \\            continuar
        \\        fin
        \\        i = i + 1
        \\    fin
        \\    imprimir(t, alias)
        \\    retornar alias
        \\fin
        \\
    , "v19991999 v19991999");

    probarSalida(c, "memoria-recursion",
        \\funcion rec(n: entero) -> texto
        \\    si n == 0
        \\        retornar texto(0)
        \\    fin
        \\    s = "x" + texto(n)
        \\    retornar s + rec(n - 1)
        \\fin
        \\funcion principal()
        \\    imprimir(rec(3))
        \\fin
        \\
    , "x3x2x10");

    probarSalida(c, "orden-evaluacion",
        \\funcion marca(n: entero) -> entero
        \\    imprimir(n)
        \\    retornar n
        \\fin
        \\funcion juntar(a: entero, b: entero) -> entero
        \\    retornar a * 10 + b
        \\fin
        \\funcion principal()
        \\    imprimir(marca(1) + marca(2))
        \\    imprimir(juntar(marca(3), marca(4)))
        \\    imprimir(marca(5), juntar(marca(6), marca(7)))
        \\    imprimir(texto(marca(8)) + texto(marca(9)))
        \\fin
        \\
    , "1\n2\n3\n3\n4\n34\n5\n6\n7\n5 67\n8\n9\n89");

    probarSalida(c, "cortocircuito-bucle",
        \\funcion marca(n: entero) -> logico
        \\    imprimir(n)
        \\    retornar verdadero
        \\fin
        \\funcion limite(n: entero) -> logico
        \\    imprimir(n)
        \\    retornar n < 2
        \\fin
        \\funcion principal()
        \\    imprimir(falso && marca(99), verdadero || marca(98))
        \\    imprimir(verdadero && marca(1), falso || marca(2))
        \\    i = 0
        \\    mientras limite(i)
        \\        i = i + 1
        \\    fin
        \\fin
        \\
    , "falso verdadero\n1\n2\nverdadero verdadero\n0\n1\n2");

    probarSalida(c, "temporales-recursion",
        \\funcion factorial(n: entero) -> entero
        \\    si n <= 1
        \\        retornar 1
        \\    fin
        \\    retornar n * factorial(n - 1)
        \\fin
        \\funcion principal()
        \\    imprimir(factorial(6), factorial(3) + factorial(4))
        \\fin
        \\
    , "720 30");

    // Variables sin anotación: estos errores deben detectarse también en runtime.
    probarErrorRuntime(c, "texto-numero", "    a = \"hola\"\n    b = 1\n    imprimir(a + b)", "n");
    probarErrorRuntime(c, "decimal-cero", "    a = 1.5\n    b = 0.0\n    imprimir(a / b)", "cero");
    probarErrorRuntime(c, "modulo-decimal", "    a = 1.5\n    b = 2\n    imprimir(a % b)", "enteros");
    probarErrorRuntime(c, "condicion-numero", "    a = 1\n    si a\n        imprimir(42)\n    fin", "l");
    probarErrorRuntime(c, "negacion-texto", "    a = \"hola\"\n    imprimir(-a)", "n");
    probarErrorRuntime(c, "suma-overflow", "    a = 9223372036854775807\n    imprimir(a + 1)", "desbordamiento");
    probarErrorRuntime(c, "resta-overflow", "    a = -9223372036854775807 - 1\n    imprimir(a - 1)", "desbordamiento");
    probarErrorRuntime(c, "producto-overflow", "    a = 9223372036854775807\n    imprimir(a * 2)", "desbordamiento");
    probarErrorRuntime(c, "division-overflow", "    a = -9223372036854775807 - 1\n    imprimir(a / -1)", "desbordamiento");
    probarErrorRuntime(c, "negacion-overflow", "    a = -9223372036854775807 - 1\n    imprimir(-a)", "desbordamiento");
    // Un literal fuera de i64 es un error estático del analizador (docs/propuestas/PROPUESTA-NUMEROS.md).
    const parse_overflow = c.guardar("parse-overflow.alma", "funcion principal()\n    a = 9223372036854775808\n    imprimir(a)\nfin\n");
    r = c.invocar(&.{ "ejecutar", parse_overflow });
    c.comprobar(r.codigo != 0 and tiene(r.texto, "fuera del rango de i64"), "Parse overflow en intérprete falló: {s}", .{r.texto});
    r = c.invocar(&.{ "compilar", parse_overflow });
    c.comprobar(r.codigo != 0 and tiene(r.texto, "fuera del rango de i64"), "Parse overflow en compilación falló: {s}", .{r.texto});
    probarErrorRuntime(c, "variable-no-inicializada", "    si falso\n        a = 1\n    fin\n    imprimir(a)", "variable no definida");

    // alma nuevo: crea el proyecto y no sobrescribe uno existente.
    r = c.invocarCon(&.{ "nuevo", "proyecto-nuevo" }, .{ .cwd = c.casos });
    const principal_nuevo = c.ruta("proyecto-nuevo/principal.alma");
    c.comprobar(r.codigo == 0 and c.existe(principal_nuevo), "alma nuevo falló: {s}", .{r.texto});
    _ = c.guardar("proyecto-nuevo/principal.alma", "contenido del usuario");
    r = c.invocarCon(&.{ "nuevo", "proyecto-nuevo" }, .{ .cwd = c.casos });
    c.comprobar(r.codigo != 0 and tiene(r.texto, "no sobrescribe"), "alma nuevo sobre un proyecto existente: {s}", .{r.texto});
    c.comprobar(std.mem.eql(u8, c.leer(principal_nuevo), "contenido del usuario"), "alma nuevo reemplazó principal.alma", .{});

    // Opción nueva del intérprete: --limite-pasos corta un bucle infinito.
    const infinito = c.guardar("infinito.alma", "funcion principal()\n    mientras verdadero\n    fin\nfin\n");
    r = c.invocar(&.{ "ejecutar", infinito, "--limite-pasos=1000" });
    c.comprobar(r.codigo != 0, "--limite-pasos no cortó el programa", .{});
}

// ---------------------------------------------------------------- compilar (compilar.ps1)

fn compilar(c: *Ctx) void {
    const fuente = c.guardar("programa.alma", "funcion principal()\n    imprimir(42)\nfin\n");
    const c_ajeno = c.guardar("programa.c", "C AJENO");
    var r = c.invocar(&.{ "compilar", fuente });
    c.comprobar(r.codigo == 0 and std.mem.eql(u8, c.leer(c_ajeno), "C AJENO"), "Se sobrescribió C ajeno: {s}", .{r.stderr});
    c.comprobar(c.contarTmp() == 0, "Residuos temporales tras compilar", .{});
    for ([_][]const u8{ "c", "propio" }) |backend| {
        if (std.mem.eql(u8, backend, "propio") and !propio_disponible) {
            omitido("compilar [propio]", "el backend propio solo genera Windows x64");
            continue;
        }
        const nombre = fmt(c, "salida {s}.exe", .{backend});
        const salida = c.guardar(nombre, "BINARIO AJENO");
        const flag = fmt(c, "--backend={s}", .{backend});
        r = c.invocar(&.{ "compilar", fuente, "-o", salida, flag });
        c.comprobar(r.codigo == 1 and std.mem.eql(u8, c.leer(salida), "BINARIO AJENO") and tiene(r.stderr, "--sobrescribir"), "Protección {s} : {s}", .{ backend, r.stderr });
        r = c.invocar(&.{ "compilar", "-o", salida, "--sobrescribir", fuente, flag });
        c.comprobar(r.codigo == 0, "Sobrescritura explícita {s} : {s}", .{ backend, r.stderr });
        r = c.correr(&.{salida}, .{});
        c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.stdout, "42\n"), "Salida con espacios {s} : {s}", .{ backend, r.stderr });
    }
    r = c.invocar(&.{ "compilar", fuente, "-o", fuente, "--sobrescribir" });
    c.comprobar(r.codigo == 1 and std.mem.startsWith(u8, c.leer(fuente), "funcion principal"), "Se destruyó el fuente", .{});
    const conservar = c.ruta("conservar.exe");
    r = c.invocar(&.{ "compilar", fuente, "-o", conservar, "--conservar-c" });
    const c_conservado = rutaConservada(r.stdout);
    c.comprobar(r.codigo == 0 and c_conservado != null, "Conservar C: {s} {s}", .{ r.stderr, r.stdout });
    c.comprobar(c.existe(c_conservado.?) and tiene(c.leer(c_conservado.?), "ALMA_LIMITE_LLAMADAS"), "No se conservó el C generado", .{});

    // Sin Zig en PATH: la compilación C falla sin tocar la salida ni dejar residuos.
    const antes = c.contarTmp();
    const env = c.envPath(c.casos);
    const salida = c.guardar("fallo.exe", "INTACTO");
    r = c.invocarCon(&.{ "compilar", fuente, "-o", salida, "--sobrescribir" }, .{ .env = env });
    c.comprobar(r.codigo == 1 and std.mem.eql(u8, c.leer(salida), "INTACTO"), "La compilación fallida modificó la salida", .{});
    c.comprobar(c.contarTmp() == antes, "Residuos tras fallo de Zig", .{});
    r = c.invocarCon(&.{ "compilar", fuente, "-o", salida, "--sobrescribir", "--conservar-c" }, .{ .env = env });
    const c_fallo = rutaConservada(r.stdout);
    c.comprobar(r.codigo == 1 and c_fallo != null, "No se conservó el C solicitado tras fallo", .{});
    c.comprobar(c.existe(c_fallo.?), "C conservado ausente tras fallo", .{});

    const extras = [_][]const []const u8{ &.{"-o"}, &.{"--desconocido"}, &.{ "--backend=propio", "--conservar-c" } };
    for (extras, 0..) |ex, i| {
        if (i == 2 and !propio_disponible) {
            omitido("compilar --backend=propio --conservar-c", "el backend propio solo genera Windows x64");
            continue;
        }
        var argv: std.ArrayListUnmanaged([]const u8) = .empty;
        argv.append(c.arena, "compilar") catch @panic("memoria");
        argv.append(c.arena, fuente) catch @panic("memoria");
        argv.appendSlice(c.arena, ex) catch @panic("memoria");
        r = c.invocar(argv.items);
        c.comprobar(r.codigo == 1, "Opciones inválidas aceptadas: {s}", .{ex[0]});
    }
}

/// Extrae la ruta de la línea «C conservado: <ruta>» de la salida estándar.
fn rutaConservada(stdout: []const u8) ?[]const u8 {
    var it = std.mem.splitScalar(u8, stdout, '\n');
    while (it.next()) |l| {
        if (std.mem.startsWith(u8, l, "C conservado: ")) return std.mem.trim(u8, l["C conservado: ".len..], " \t\r");
    }
    return null;
}

// ---------------------------------------------------------------- límites (limites.ps1)

fn limites(c: *Ctx) void {
    // Parser: paréntesis anidados 200000 veces.
    {
        const n = 200000;
        const buf = c.arena.alloc(u8, n * 2 + 2) catch @panic("memoria");
        @memset(buf[0..n], '(');
        buf[n] = '1';
        @memset(buf[n + 1 .. 2 * n + 1], ')');
        buf[2 * n + 1] = '\n';
        const archivo = c.guardar("parentesis.alma", buf);
        for ([_][]const u8{ "analizar", "ejecutar", "compilar", "ast" }) |cmd| {
            const r = c.invocar(&.{ cmd, archivo });
            c.comprobar(r.codigo == 1 and tiene(r.stderr, "parentesis.alma:1:65:") and tiene(r.stderr, "límite de profundidad sintáctica excedido"), "Parser/{s} : {d} {s}", .{ cmd, r.codigo, r.stderr });
        }
    }
    // Intérprete: recursión infinita y recuperación con intentar/capturar.
    {
        const def = "funcion repetir()\n    repetir()\nfin\n";
        var archivo = c.guardar("recursion.alma", def ++ "funcion principal()\n    repetir()\nfin\n");
        var r = c.invocar(&.{ "ejecutar", archivo });
        c.comprobar(r.codigo == 1 and tiene(r.stderr, "recursion.alma:2:5:") and tiene(r.stderr, "desbordamiento de pila"), "Recursión infinita: {d} {s}", .{ r.codigo, r.stderr });
        archivo = c.guardar("captura.alma", def ++
            \\funcion principal()
            \\    i = 0
            \\    mientras i < 2
            \\        intentar
            \\            repetir()
            \\        capturar (e)
            \\            imprimir(e.mensaje)
            \\        fin
            \\        i = i + 1
            \\    fin
            \\    imprimir(42)
            \\fin
            \\
        );
        r = c.invocar(&.{ "ejecutar", archivo });
        c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.stdout, "desbordamiento de pila\ndesbordamiento de pila\n42\n"), "Captura y recuperación: {d} {s} {s}", .{ r.codigo, r.stderr, r.stdout });
    }
    // Backend C: frontera del límite de llamadas (62 pasa, 63 desborda) y recursión infinita.
    {
        const bajar =
            \\funcion bajar(n: entero) -> entero
            \\    si n == 0
            \\        retornar 42
            \\    fin
            \\    retornar bajar(n - 1)
            \\fin
            \\
            \\
        ;
        for ([_]u32{ 62, 63 }) |n| {
            const archivo = c.guardar(fmt(c, "frontera-{d}.alma", .{n}), fmt(c, "{s}funcion principal()\n    i = 0\n    mientras i < 100\n        imprimir(bajar({d}))\n        i = i + 1\n    fin\nfin\n", .{ bajar, n }));
            var r = c.invocar(&.{ "compilar", archivo, "--sobrescribir" });
            c.comprobar(r.codigo == 0, "Compilar frontera: {s}", .{r.stderr});
            r = c.correr(&.{binarioDefecto(c, archivo)}, .{});
            if (n == 62) {
                var todo: std.ArrayListUnmanaged(u8) = .empty;
                for (0..100) |_| todo.appendSlice(c.arena, "42\n") catch @panic("memoria");
                c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.stdout, todo.items), "Retornos/frontera 64: {d} {s}", .{ r.codigo, r.stderr });
            } else {
                c.comprobar(r.codigo == 1 and tiene(r.stderr, "desbordamiento de pila"), "Frontera 65: {d} {s}", .{ r.codigo, r.stderr });
            }
        }
        const archivo = c.guardar("recursion-c.alma", "funcion repetir()\n    repetir()\nfin\nfuncion principal()\n    repetir()\nfin\n");
        var r = c.invocar(&.{ "compilar", archivo, "--sobrescribir" });
        c.comprobar(r.codigo == 0, "Compilar recursión: {s}", .{r.stderr});
        r = c.correr(&.{binarioDefecto(c, archivo)}, .{});
        c.comprobar(r.codigo == 1 and tiene(r.stderr, "recursion-c.alma:2:5:") and tiene(r.stderr, "desbordamiento de pila"), "Recursión C: {d} {s}", .{ r.codigo, r.stderr });
    }
    // json.analizar con anidamiento enorme (cortado y completo).
    {
        const antes =
            \\importar json
            \\funcion principal()
            \\    intentar
            \\        json.analizar("
        ;
        const despues =
            \\")
            \\    capturar (e)
            \\        imprimir(e.mensaje)
            \\    fin
            \\    imprimir(json.analizar("42"))
            \\fin
            \\
        ;
        for ([_]bool{ false, true }) |completo| {
            var b: std.ArrayListUnmanaged(u8) = .empty;
            b.appendSlice(c.arena, antes) catch @panic("memoria");
            b.appendNTimes(c.arena, '[', 300000) catch @panic("memoria");
            if (completo) {
                b.append(c.arena, '0') catch @panic("memoria");
                b.appendNTimes(c.arena, ']', 300000) catch @panic("memoria");
            }
            b.appendSlice(c.arena, despues) catch @panic("memoria");
            const archivo = c.guardar(fmt(c, "json-{s}.alma", .{if (completo) "True" else "False"}), b.items);
            const r = c.invocar(&.{ "ejecutar", archivo });
            c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.stdout, "JSON inválido: límite de anidamiento excedido\n42\n"), "JSON profundo: {d} {s} {s}", .{ r.codigo, r.stderr, r.stdout });
        }
    }
}

// ---------------------------------------------------------------- módulos (modulos.ps1)

fn modulos(c: *Ctx) void {
    var entrada = c.guardar("ciclo.alma", "importar f desde \"ciclo-b\"\nexportar funcion principal()\n    retornar 0\nfin\n");
    _ = c.guardar("ciclo-b.alma", "importar principal desde \"ciclo\"\nexportar funcion f()\n    retornar 0\nfin\n");
    c.errorAlma(entrada, "error de módulos [E0501]: ciclo de importación:");
    var r = c.invocar(&.{ "analizar", entrada });
    c.comprobar(tiene(r.stderr, "ciclo-b.alma:1:1:") and tiene(r.stderr, " -> "), "Ciclo sin cadena o posición", .{});
    const directo = c.guardar("directo.alma", "importar f desde \"directo\"\nexportar funcion f()\n    retornar 0\nfin\n");
    c.errorAlma(directo, "error de módulos [E0501]: ciclo de importación:");
    _ = c.guardar("sub/x.alma", "exportar funcion f()\n    retornar 42\nfin\n");
    const alias = c.guardar("alias.alma", "importar f desde \"sub/x\"\nimportar f desde \"sub/../sub/x\"\nfuncion principal()\n    imprimir(f())\nfin\n");
    r = c.invocar(&.{ "ejecutar", alias });
    c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.stdout, "42\n"), "Alias de ruta: {s}", .{r.stderr});
    _ = c.guardar("mates.alma",
        \\importar matematicas
        \\fijo X = 3
        \\exportar funcion calcular() -> entero
        \\    retornar X + matematicas.piso(2.9)
        \\fin
        \\funcion auxiliar()
        \\    retornar 100
        \\fin
        \\exportar funcion otra()
        \\    retornar 200
        \\fin
        \\funcion principal()
        \\    imprimir("NO EJECUTAR")
        \\fin
        \\
    );
    entrada = c.guardar("con-constante.alma", "importar calcular desde \"mates\"\nfuncion principal()\n    imprimir(calcular())\nfin\n");
    r = c.invocar(&.{ "ejecutar", entrada });
    c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.stdout, "5\n"), "Importaciones/constantes privadas: {s} {s}", .{ r.stderr, r.stdout });
    c.errorAlma(c.guardar("privado.alma", "importar auxiliar desde \"mates\"\n"), "[E0502]: símbolo no exportado");
    c.errorAlma(c.guardar("ausente.alma", "importar fantasma desde \"mates\"\n"), "[E0502]: símbolo no exportado");
    c.errorAlma(c.guardar("filtrado.alma", "importar calcular desde \"mates\"\nfuncion principal()\n    auxiliar()\nfin\n"), "error semántico [E0210]: nombre no definido: 'auxiliar'");
    c.errorAlma(c.guardar("selectivo.alma", "importar calcular desde \"mates\"\nfuncion principal()\n    otra()\nfin\n"), "error semántico [E0210]: nombre no definido: 'otra'");
    for ([_][]const u8{ "a", "b" }) |nombre| {
        const n: u32 = if (std.mem.eql(u8, nombre, "a")) 10 else 20;
        _ = c.guardar(fmt(c, "{s}.alma", .{nombre}), fmt(c, "funcion auxiliar()\n    retornar {d}\nfin\nexportar funcion {s}()\n    retornar auxiliar()\nfin\n", .{ n, nombre }));
    }
    const aislado = c.guardar("aislado.alma",
        \\importar a desde "a"
        \\importar b desde "b"
        \\funcion auxiliar()
        \\    retornar 99
        \\fin
        \\funcion principal()
        \\    imprimir(a(), b(), auxiliar())
        \\fin
        \\
    );
    r = c.invocar(&.{ "ejecutar", aislado });
    c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.stdout, "10 20 99\n"), "Aislamiento: {s}", .{r.stderr});
    for ([_][]const u8{ "c", "propio" }) |backend| {
        if (std.mem.eql(u8, backend, "propio") and !propio_disponible) {
            omitido("módulos aislados [propio]", "el backend propio solo genera Windows x64");
            continue;
        }
        r = c.invocar(&.{ "compilar", aislado, fmt(c, "--backend={s}", .{backend}), "--sobrescribir" });
        c.comprobar(r.codigo == 0, "Compilar {s} : {s}", .{ backend, r.stderr });
        r = c.correr(&.{binarioDefecto(c, aislado)}, .{});
        c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.stdout, "10 20 99\n"), "Aislamiento {s} : {s} {s}", .{ backend, r.stderr, r.stdout });
    }
    c.errorAlma(c.guardar("colision.alma", "importar a desde \"a\"\nfuncion a()\n    retornar 1\nfin\n"), "[E0503]: conflicto de nombre importado");
    c.errorAlma(c.guardar("reasignar.alma", "importar a desde \"a\"\na = 1\n"), "[E0204]: no se puede reasignar el nombre importado");
    c.errorAlma(c.guardar("anidado.alma", "funcion principal()\n    importar matematicas\nfin\n"), "[E0506]: importar solo se permite a nivel superior");
    _ = c.guardar("suelto.alma", "imprimir(99)\nexportar funcion f()\n    retornar 1\nfin\n");
    c.errorAlma(c.guardar("usa-suelto.alma", "importar f desde \"suelto\"\n"), "[E0504]: sentencia de nivel superior no permitida");
    _ = c.guardar("base.alma",
        \\fijo X = crear()
        \\funcion crear()
        \\    imprimir("inicializado")
        \\    retornar 7
        \\fin
        \\exportar funcion valor()
        \\    retornar X
        \\fin
        \\
    );
    for ([_][]const u8{ "izq", "der" }) |nombre| {
        _ = c.guardar(fmt(c, "{s}.alma", .{nombre}), fmt(c, "importar valor desde \"base\"\nexportar funcion {s}()\n    retornar valor()\nfin\n", .{nombre}));
    }
    const diamante = c.guardar("diamante.alma", "importar izq desde \"izq\"\nimportar der desde \"der\"\nfuncion principal()\n    imprimir(izq(), der())\nfin\n");
    r = c.invocar(&.{ "analizar", diamante });
    c.comprobar(r.codigo == 0 and !tiene(r.stdout, "inicializado"), "Analizar ejecutó inicializadores", .{});
    r = c.invocar(&.{ "ejecutar", diamante });
    c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.stdout, "inicializado\n7 7\n"), "Diamante/inicialización: {s} {s}", .{ r.stderr, r.stdout });
    r = c.invocar(&.{ "compilar", diamante });
    c.comprobar(r.codigo == 1 and tiene(r.stderr, "inicializadores globales"), "C no diagnosticó el subconjunto no soportado", .{});
    _ = c.guardar("temprano.alma", "fijo X = obtener()\nfijo Y = 3\nfuncion obtener()\n    retornar Y\nfin\nexportar funcion valor()\n    retornar X\nfin\n");
    const temprano = c.guardar("usa-temprano.alma", "importar valor desde \"temprano\"\nfuncion principal()\n    imprimir(99)\nfin\n");
    r = c.invocar(&.{ "analizar", temprano });
    c.comprobar(r.codigo == 0, "Validación anticipada de fijo: {s}", .{r.stderr});
    r = c.invocar(&.{ "ejecutar", temprano });
    c.comprobar(r.codigo == 1 and tiene(r.stderr, "variable no definida: Y") and r.stdout.len == 0, "No se detuvo ante constante sin inicializar", .{});
    _ = c.guardar("objeto.alma",
        \\fijo X = 9
        \\exportar modelo Caja
        \\    funcion valor()
        \\        retornar X
        \\    fin
        \\fin
        \\exportar estructura Punto
        \\    x: entero
        \\fin
        \\
    );
    const objeto = c.guardar("usa-objeto.alma", "importar Caja desde \"objeto\"\nimportar Punto desde \"objeto\"\nfuncion principal()\n    c = Caja()\n    p = Punto(4)\n    imprimir(c.valor(), p.x)\nfin\n");
    r = c.invocar(&.{ "ejecutar", objeto });
    c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.stdout, "9 4\n"), "Tipos y métodos: {s}", .{r.stderr});

    // Un junction no necesita privilegio de creación de symlinks en Windows; identidad de archivo.
    if (es_windows) {
        _ = c.correr(&.{ "cmd", "/c", "mklink", "/J", c.ruta("enlace"), c.ruta("sub") }, .{});
        const con_enlace = c.guardar("con-enlace.alma", "importar f desde \"sub/x\"\nimportar f desde \"enlace/x\"\nimportar f desde \"SUB/X\"\nfuncion principal()\n    imprimir(f())\nfin\n");
        r = c.invocar(&.{ "ejecutar", con_enlace });
        c.comprobar(r.codigo == 0 and std.mem.eql(u8, r.stdout, "42\n"), "Identidad de archivo Windows: {s}", .{r.stderr});
    } else {
        omitido("módulos [identidad de archivo]", "el caso del junction y de mayúsculas/minúsculas es específico de Windows");
    }
}

// ---------------------------------------------------------------- backend propio (propio.ps1)

fn probarPropio(c: *Ctx, env: *const std.process.Environ.Map, nombre: []const u8, fuente: []const u8, esperado: []const u8, codigo: i32) []const u8 {
    const archivo = c.guardar(fmt(c, "{s}.alma", .{nombre}), fuente);
    var r = c.invocarCon(&.{ "compilar", archivo, "--backend=propio" }, .{ .env = env });
    c.comprobar(r.codigo == 0, "Compilar {s} : {s}", .{ nombre, r.stderr });
    c.comprobar(!c.existe(c.ruta(fmt(c, "{s}.c", .{nombre}))), "El backend propio generó C", .{});
    const bin = c.correr(&.{c.ruta(fmt(c, "{s}.exe", .{nombre}))}, .{ .env = env });
    const salida = std.mem.trim(u8, bin.stdout, " \t\r\n");
    const errores = std.mem.trim(u8, bin.stderr, " \t\r\n");
    c.comprobar(bin.codigo == codigo, "Ejecutar {s} : código {d}, {s}{s}", .{ nombre, bin.codigo, salida, errores });
    if (codigo == 0) {
        c.comprobar(std.mem.eql(u8, salida, esperado), "Salida {s} : {s}", .{ nombre, salida });
        r = c.invocarCon(&.{ "ejecutar", archivo }, .{ .env = env });
        c.comprobar(r.codigo == 0 and std.mem.eql(u8, std.mem.trim(u8, r.stdout, " \t\r\n"), salida), "Diferencia con intérprete: {s}", .{nombre});
    } else {
        c.comprobar(tiene(errores, esperado), "Diagnóstico stderr {s} : {s}{s}", .{ nombre, salida, errores });
    }
    return archivo;
}

fn propio(c: *Ctx) void {
    if (!propio_disponible) {
        omitido("propio", "el backend propio solo genera Windows x64");
        return;
    }
    // No hay Zig, C, ensamblador ni enlazador en el PATH durante estas pruebas.
    const env = c.envPath(c.casos);
    const basico = probarPropio(c, env, "basico",
        \\funcion principal()
        \\    imprimir("Hola, Alma: áéíóú", verdadero, falso, nulo)
        \\    imprimir("a" == "a", "a" == "b", "á" != "a", nulo == falso)
        \\fin
        \\
    , "Hola, Alma: áéíóú verdadero falso nulo\nverdadero falso verdadero falso", 0);
    const exe_basico = c.ruta("basico.exe");
    const hash = sha256(c.leer(exe_basico));
    var r = c.invocarCon(&.{ "compilar", basico, "--backend=propio", "--sobrescribir" }, .{ .env = env });
    c.comprobar(r.codigo == 0 and std.mem.eql(u8, &hash, &sha256(c.leer(exe_basico))), "La compilación no es reproducible: Codigo={d} Error={s}", .{ r.codigo, r.stderr });

    _ = probarPropio(c, env, "enteros",
        \\funcion principal()
        \\    minimo = -9223372036854775807 - 1
        \\    maximo = 9223372036854775807
        \\    imprimir(minimo, maximo, minimo % -1, -7 / 3, -7 % 3)
        \\    imprimir(9007199254740992 < 9007199254740993, maximo > minimo)
        \\fin
        \\
    , "-9223372036854775808 9223372036854775807 0 -2 -1\nverdadero verdadero", 0);

    _ = c.guardar("modulo.alma", "exportar funcion doble(n: entero) -> entero\n    retornar n * 2\nfin\n");
    _ = probarPropio(c, env, "funciones",
        \\importar doble desde "modulo"
        \\funcion factorial(n: entero) -> entero
        \\    si n <= 1
        \\        retornar 1
        \\    fin
        \\    retornar n * factorial(n - 1)
        \\fin
        \\funcion marca(n: entero) -> entero
        \\    imprimir(n)
        \\    retornar n
        \\fin
        \\funcion principal()
        \\    imprimir(factorial(6), doble(21), marca(1) + marca(2))
        \\fin
        \\
    , "1\n2\n720 42 3", 0);

    _ = probarPropio(c, env, "control",
        \\funcion marca() -> logico
        \\    imprimir("NO")
        \\    retornar verdadero
        \\fin
        \\funcion principal()
        \\    imprimir(falso && marca(), verdadero || marca())
        \\    i = 0
        \\    mientras i < 8
        \\        i = i + 1
        \\        si i == 2
        \\            continuar
        \\        sino si i == 4
        \\            romper
        \\        fin
        \\        imprimir(i)
        \\    fin
        \\fin
        \\
    , "falso verdadero\n1\n3", 0);
    _ = probarPropio(c, env, "overflow", "funcion principal()\n    a = 9223372036854775807\n    imprimir(a + 1)\nfin\n", "desbordamiento", 1);
    _ = probarPropio(c, env, "cero", "funcion principal()\n    imprimir(1 / 0)\nfin\n", "cero", 1);
    _ = probarPropio(c, env, "negacion-minimo", "funcion principal()\n    a = -9223372036854775807 - 1\n    imprimir(-a)\nfin\n", "desbordamiento", 1);
    _ = probarPropio(c, env, "division-minimo", "funcion principal()\n    a = -9223372036854775807 - 1\n    imprimir(a / -1)\nfin\n", "desbordamiento", 1);
    _ = probarPropio(c, env, "variable-indefinida", "funcion principal()\n    si falso\n        a = 1\n    fin\n    imprimir(a)\nfin\n", "variable no definida", 1);
    _ = probarPropio(c, env, "condicion-invalida", "funcion principal()\n    a = 1\n    si a\n        imprimir(1)\n    fin\nfin\n", "tipo incompatible", 1);
    const recursion =
        \\funcion bajar(n: entero) -> entero
        \\    si n == 0
        \\        retornar 42
        \\    fin
        \\    retornar bajar(n - 1)
        \\fin
        \\
        \\
    ;
    _ = probarPropio(c, env, "limite-llamadas-frontera", recursion ++ "funcion principal()\n    imprimir(bajar(62))\nfin\n", "42", 0);
    const lim = probarPropio(c, env, "limite-llamadas", recursion ++ "funcion principal()\n    imprimir(\"antes\")\n    imprimir(bajar(63))\nfin\n", "desbordamiento de pila", 1);
    const b = c.correr(&.{c.ruta("limite-llamadas.exe")}, .{ .env = env });
    c.comprobar(std.mem.eql(u8, std.mem.trim(u8, b.stdout, " \t\r\n"), "antes"), "La salida previa al error se perdió: '{s}'", .{b.stdout});
    r = c.invocarCon(&.{ "ejecutar", lim }, .{ .env = env });
    c.comprobar(r.codigo == 1 and std.mem.eql(u8, std.mem.trim(u8, r.stdout, " \t\r\n"), "antes"), "El intérprete difiere en el límite de llamadas", .{});

    var grande: std.ArrayListUnmanaged(u8) = .empty;
    for (1..3001) |i| {
        if (i > 1) grande.append(c.arena, '\n') catch @panic("memoria");
        grande.print(c.arena, "linea {d}", .{i}) catch @panic("memoria");
    }
    _ = probarPropio(c, env, "salida-grande", "funcion principal()\n    i = 1\n    mientras i <= 3000\n        imprimir(\"linea\", i)\n        i = i + 1\n    fin\nfin\n", grande.items, 0);

    var muchas: std.ArrayListUnmanaged(u8) = .empty;
    muchas.appendSlice(c.arena, "funcion principal()\n    a = 0\n") catch @panic("memoria");
    for (0..400) |_| muchas.appendSlice(c.arena, "    a = a + 1\n") catch @panic("memoria");
    muchas.appendSlice(c.arena, "    imprimir(a)\nfin\n") catch @panic("memoria");
    _ = probarPropio(c, env, "muchos-temporales", muchas.items, "400", 0);

    var vars: std.ArrayListUnmanaged(u8) = .empty;
    vars.appendSlice(c.arena, "funcion principal()\n") catch @panic("memoria");
    for (1..301) |i| vars.print(c.arena, "    v{d} = {d}\n", .{ i, i }) catch @panic("memoria");
    vars.appendSlice(c.arena, "    imprimir(v1 + v300)\nfin\n") catch @panic("memoria");
    _ = probarPropio(c, env, "marco-grande", vars.items, "301", 0);

    const rechazado = c.guardar("sin-texto-dinamico.alma", "funcion principal()\n    imprimir(texto(42))\nfin\n");
    r = c.invocarCon(&.{ "compilar", rechazado, "--backend=propio" }, .{ .env = env });
    c.comprobar(r.codigo != 0 and tiene(r.stderr, "texto()"), "Falta rechazo explícito de texto dinámico", .{});
    c.comprobar(!c.existe(c.ruta("sin-texto-dinamico.exe")), "Se generó un ejecutable no soportado", .{});
    const decimal = c.guardar("decimal.alma", "funcion principal()\n    imprimir(1.5)\nfin\n");
    r = c.invocarCon(&.{ "compilar", decimal, "--backend=propio" }, .{ .env = env });
    c.comprobar(r.codigo != 0 and tiene(r.stderr, "decimales"), "Falta rechazo de decimales", .{});
}
