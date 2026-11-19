const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Binario del CLI: alma <comando> [args]
    const exe = b.addExecutable(.{
        .name = "alma",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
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
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Corre las pruebas unitarias del compilador");
    test_step.dependOn(&run_tests.step);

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
