//! diagnostico.zig — Ayudas comunes para los mensajes de error: fragmento de código
//! con marca bajo la columna y sugerencias «¿quisiste decir…?».
const std = @import("std");

/// Edit distance between two names (Levenshtein, byte-wise). Names are short, so
/// two rows on the stack are enough; anything longer is never suggested.
pub fn distancia(a: []const u8, b: []const u8) usize {
    const max = 64;
    if (a.len > max or b.len > max) return std.math.maxInt(usize);
    var previa: [max + 1]usize = undefined;
    var actual: [max + 1]usize = undefined;
    for (0..b.len + 1) |j| previa[j] = j;
    for (a, 0..) |ca, i| {
        actual[0] = i + 1;
        for (b, 0..) |cb, j| {
            const costo: usize = if (ca == cb) 0 else 1;
            actual[j + 1] = @min(@min(previa[j + 1] + 1, actual[j] + 1), previa[j] + costo);
        }
        @memcpy(previa[0 .. b.len + 1], actual[0 .. b.len + 1]);
    }
    return previa[b.len];
}

/// Keeps the closest candidate to `objetivo`. A typo of about one letter in three
/// counts as close; beyond that the suggestion would mislead more than help.
pub const Sugeridor = struct {
    objetivo: []const u8,
    mejor: ?[]const u8 = null,
    dist: usize = std.math.maxInt(usize),

    pub fn considerar(self: *Sugeridor, candidato: []const u8) void {
        if (std.mem.eql(u8, candidato, self.objetivo)) return;
        const d = distancia(self.objetivo, candidato);
        const tope = @max(1, self.objetivo.len / 3);
        if (d <= tope and d < self.dist) {
            self.mejor = candidato;
            self.dist = d;
        }
    }
};

/// Writes the source line `linea` (1-based) with a `^` under `columna` (1-based byte
/// column), Rust/Elm style. Tabs are kept so the caret lines up in any terminal.
pub fn escribirFragmento(w: *std.Io.Writer, fuente: []const u8, linea: usize, columna: usize) !void {
    if (linea == 0) return;
    var it = std.mem.splitScalar(u8, fuente, '\n');
    var n: usize = 1;
    while (it.next()) |texto_crudo| : (n += 1) {
        if (n != linea) continue;
        const texto = std.mem.trimEnd(u8, texto_crudo, "\r");
        try w.print(" {d: >4} | {s}\n      | ", .{ linea, texto });
        const hasta = @min(texto.len, columna -| 1);
        var i: usize = 0;
        while (i < hasta) {
            if (texto[i] == '\t') {
                try w.writeByte('\t');
                i += 1;
                continue;
            }
            // One space per code point, so accents before the error do not shift it.
            const largo = std.unicode.utf8ByteSequenceLength(texto[i]) catch 1;
            try w.writeByte(' ');
            i += largo;
        }
        try w.writeAll("^\n");
        return;
    }
}

test "distancia de edición" {
    try std.testing.expectEqual(@as(usize, 0), distancia("imprimir", "imprimir"));
    try std.testing.expectEqual(@as(usize, 1), distancia("imprmir", "imprimir"));
    try std.testing.expectEqual(@as(usize, 2), distancia("contdaor", "contador"));
}

test "sugeridor elige el candidato cercano y descarta los lejanos" {
    var s = Sugeridor{ .objetivo = "contadr" };
    for ([_][]const u8{ "total", "contador", "conteo" }) |c| s.considerar(c);
    try std.testing.expectEqualStrings("contador", s.mejor.?);
    var lejos = Sugeridor{ .objetivo = "x" };
    lejos.considerar("abcdef");
    try std.testing.expect(lejos.mejor == null);
}

test "fragmento con marca bajo la columna, con acentos y tabuladores" {
    var buf: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer buf.deinit();
    // Column 16 is the second `y` (byte-based; `ñ` takes two bytes but one space).
    try escribirFragmento(&buf.writer, "a = 1\nañadir = x + yy\n", 2, 16);
    try std.testing.expectEqualStrings("    2 | añadir = x + yy\n      | " ++ " " ** 14 ++ "^\n", buf.written());
    buf.clearRetainingCapacity();
    try escribirFragmento(&buf.writer, "\tx = y\n", 1, 6);
    try std.testing.expectEqualStrings("    1 | \tx = y\n      | \t    ^\n", buf.written());
}
