const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Release builds strip debug info: on Windows the PDB GUID changes on every link,
    // which would break the byte-for-byte reproducibility check in release.yml.
    const strip = b.option(bool, "strip", "Omite la información de depuración (binarios publicados)");

    // Binario del CLI: alma <comando> [args]
    const exe = b.addExecutable(.{
        .name = "alma",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .strip = strip,
        }),
    });
    agregarSqlite(b, exe.root_module);
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    if (b.args) |args| run_cmd.addArgs(args);
    const run_step = b.step("run", "Ejecuta el CLI de Alma (usa -- para pasar argumentos)");
    run_step.dependOn(&run_cmd.step);

    // Tests del compilador (lexer + parser, agregados en pruebas.zig).
    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/pruebas.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    agregarSqlite(b, tests.root_module);
    // Iteraciones del mutador de pruebas_fuzz.zig; `zig build fuzz -Dfuzz-iter=N` las sube.
    const fuzz_iter = b.option(u32, "fuzz-iter", "Iteraciones del mutador pseudoaleatorio de pruebas_fuzz.zig") orelse 300;
    const opciones_fuzz = b.addOptions();
    opciones_fuzz.addOption(u32, "iteraciones", fuzz_iter);
    tests.root_module.addOptions("opciones_fuzz", opciones_fuzz);
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Corre las pruebas unitarias del compilador");
    test_step.dependOn(&run_tests.step);

    // Fuzzing: solo pruebas_fuzz.zig. `zig build fuzz --fuzz` lanza el fuzzer guiado por
    // cobertura de Zig (Linux/macOS; en Windows 0.16 el build runner responde "--fuzz not
    // yet implemented for windows", ahí corre solo el corpus y el mutador pseudoaleatorio).
    const fuzz_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/pruebas_fuzz.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    agregarSqlite(b, fuzz_tests.root_module);
    fuzz_tests.root_module.addOptions("opciones_fuzz", opciones_fuzz);
    const fuzz_step = b.step("fuzz", "Fuzzing de lexer/parser/analizador/intérprete (usa --fuzz en Linux/macOS)");
    fuzz_step.dependOn(&b.addRunArtifact(fuzz_tests).step);

    // Pruebas diferenciales: intérprete vs backend C vs backend propio sobre
    // pruebas/diferenciales/casos (stdout byte a byte y código de salida).
    const diferencial = b.addExecutable(.{
        .name = "diferencial",
        .root_module = b.createModule(.{
            .root_source_file = b.path("pruebas/diferenciales/diferencial.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        }),
    });
    const run_diferencial = b.addRunArtifact(diferencial);
    run_diferencial.addArtifactArg(exe);
    run_diferencial.addDirectoryArg(b.path("pruebas/diferenciales/casos"));
    _ = run_diferencial.addOutputDirectoryArg("trabajo");
    run_diferencial.has_side_effects = true;
    const diferencial_step = b.step("diferencial", "Compara intérprete, backend C y backend propio");
    diferencial_step.dependOn(&run_diferencial.step);

    // Pruebas de ejemplos: ejecuta ejemplos/**/<n>.alma con <n>.salida y compara stdout.
    const ejemplos = b.addExecutable(.{
        .name = "ejemplos",
        .root_module = b.createModule(.{
            .root_source_file = b.path("pruebas/ejemplos/ejemplos.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        }),
    });
    const run_ejemplos = b.addRunArtifact(ejemplos);
    run_ejemplos.addArtifactArg(exe);
    run_ejemplos.addDirectoryArg(b.path("../ejemplos"));
    _ = run_ejemplos.addOutputDirectoryArg("trabajo-ejemplos");
    run_ejemplos.has_side_effects = true;
    const ejemplos_step = b.step("ejemplos", "Ejecuta los ejemplos y compara su salida con <nombre>.salida");
    ejemplos_step.dependOn(&run_ejemplos.step);

    // Pruebas de CLI (antes .ps1): comandos, compilación segura, límites, módulos y
    // backend propio (este último solo se ejecuta en Windows x64; en el resto se omite).
    const cli = b.addExecutable(.{
        .name = "pruebas-cli",
        .root_module = b.createModule(.{
            .root_source_file = b.path("pruebas/cli/cli.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        }),
    });
    const pruebas_cli_step = b.step("pruebas-cli", "Pruebas de CLI: comandos, compilar, límites, módulos y backend propio");
    const secciones = [_]struct { nombre: []const u8, descripcion: []const u8 }{
        .{ .nombre = "comandos", .descripcion = "Pruebas de CLI: comandos, errores y runtime nativo" },
        .{ .nombre = "compilar", .descripcion = "Pruebas de CLI: compilación segura (salida, residuos, --conservar-c)" },
        .{ .nombre = "limites", .descripcion = "Pruebas de CLI: límites de parser, intérprete, backend C y JSON" },
        .{ .nombre = "modulos", .descripcion = "Pruebas de CLI: módulos, importaciones y ciclos" },
        .{ .nombre = "propio", .descripcion = "Pruebas de CLI: backend propio sin Zig en PATH (solo Windows x64)" },
    };
    for (secciones) |sec| {
        const run = b.addRunArtifact(cli);
        run.addArg(sec.nombre);
        run.addArtifactArg(exe);
        _ = run.addOutputDirectoryArg(b.fmt("trabajo-cli-{s}", .{sec.nombre}));
        run.has_side_effects = true;
        const paso = b.step(b.fmt("cli-{s}", .{sec.nombre}), sec.descripcion);
        paso.dependOn(&run.step);
        pruebas_cli_step.dependOn(&run.step);
    }

    // Motor embebible (src/motor.zig): WebAssembly y bibliotecas Android (.so) sin libc.
    const motor_step = b.step("motor", "Compila el motor: alma.wasm y libalma.so (Android arm64/armv7/x86_64)");
    const motor_optimize: std.builtin.OptimizeMode = if (b.user_input_options.contains("optimize")) optimize else .ReleaseSmall;
    {
        const wasm = b.addExecutable(.{
            .name = "alma",
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/motor.zig"),
                .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding }),
                .optimize = motor_optimize,
            }),
        });
        wasm.entry = .disabled;
        wasm.rdynamic = true;
        motor_step.dependOn(&b.addInstallArtifact(wasm, .{ .dest_dir = .{ .override = .prefix } }).step);
    }
    const android = [_]struct { query: std.Target.Query, dir: []const u8 }{
        // Plain Linux ABI on purpose: with `.android` Zig's std calls bionic (getauxval…)
        // but the .so links no libc, so dlopen fails. Raw syscalls need nothing; the
        // C ABI of the exports is integers and pointers, the same under both.
        .{ .query = .{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .none }, .dir = "android/arm64-v8a" },
        .{ .query = .{ .cpu_arch = .arm, .os_tag = .linux, .abi = .eabi }, .dir = "android/armeabi-v7a" },
        .{ .query = .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .none }, .dir = "android/x86_64" },
    };
    for (android) |a| {
        const lib = b.addLibrary(.{
            .name = "alma",
            .linkage = .dynamic,
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/motor.zig"),
                .target = b.resolveTargetQuery(a.query),
                .optimize = motor_optimize,
                // Without libc the .so cannot resolve `__tls_get_addr`, so it must not use
                // thread-locals; hosts call the engine one run at a time.
                .single_threaded = true,
            }),
        });
        lib.link_z_max_page_size = 16384; // Android 15+: páginas de 16 KB
        motor_step.dependOn(&b.addInstallArtifact(lib, .{ .dest_dir = .{ .override = .{ .custom = a.dir } } }).step);
    }
}

/// SQLite embebido para el módulo `bd`: se compila la amalgamación oficial (un solo
/// archivo C, dominio público) dentro del binario `alma`, sin bibliotecas externas.
fn agregarSqlite(b: *std.Build, modulo: *std.Build.Module) void {
    const sqlite = b.dependency("sqlite", .{});
    modulo.addIncludePath(sqlite.path(""));
    modulo.addCSourceFile(.{
        .file = sqlite.path("sqlite3.c"),
        .flags = &.{
            "-DSQLITE_THREADSAFE=0", // el intérprete usa un solo hilo
            "-DSQLITE_DEFAULT_FOREIGN_KEYS=1", // claves foráneas activas por defecto
            "-DSQLITE_DQS=0", // comillas dobles solo para identificadores (SQL estándar)
            "-DSQLITE_OMIT_LOAD_EXTENSION", // sin carga de bibliotecas dinámicas
            "-DSQLITE_DEFAULT_MEMSTATUS=0",
            "-DSQLITE_ENABLE_MATH_FUNCTIONS",
        },
    });
}
