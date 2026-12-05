//! pruebas.zig â€” RaÃ­z que agrega todos los tests del compilador.
//! Se ejecuta con `zig build test`.

test {
    _ = @import("lexico/token.zig");
    _ = @import("lexico/lexer.zig");
    _ = @import("sintaxis/ast.zig");
    _ = @import("sintaxis/parser.zig");
    _ = @import("ejecucion/interprete.zig");
    _ = @import("ejecucion/pruebas_interprete.zig");
    _ = @import("semantica/analizador.zig");
    _ = @import("paquete.zig");
    _ = @import("numeros.zig");
    _ = @import("diagnostico.zig");
    _ = @import("ir.zig");
    _ = @import("emision_c.zig");
    _ = @import("codegen_c.zig");
    _ = @import("codegen_pe.zig");
    _ = @import("modulos.zig");
    _ = @import("actualizar.zig");
    _ = @import("errores.zig");
    _ = @import("pruebas_errores.zig");
    _ = @import("motor.zig");
    _ = @import("pruebas_fuzz.zig");
}
