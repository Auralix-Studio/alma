//! json.zig — Librería estándar `json`: analizador (JsonParser) y serializador de valores Alma.

const std = @import("std");
const limites = @import("../../limites.zig");
const valores = @import("../valores.zig");
const Interprete = @import("../interprete.zig").Interprete;

const Buffer = std.ArrayListUnmanaged(u8);
const ErrorEjec = valores.ErrorEjec;
const Valor = valores.Valor;

// — Librería estándar: json —

pub const JsonParser = struct {
    interp: *Interprete,
    s: []const u8,
    pos: usize = 0,
    profundidad: usize = 0,

    fn entrar(self: *JsonParser) ErrorEjec!void {
        if (self.profundidad >= limites.json) return self.err("límite de anidamiento excedido");
        self.profundidad += 1;
    }

    fn err(self: *JsonParser, m: []const u8) ErrorEjec {
        return self.interp.fallarCon(.E0315, "JSON inválido: {s}", .{m});
    }
    fn ws(self: *JsonParser) void {
        while (self.pos < self.s.len) : (self.pos += 1) {
            switch (self.s[self.pos]) {
                ' ', '\t', '\n', '\r' => {},
                else => return,
            }
        }
    }
    fn valor(self: *JsonParser) ErrorEjec!Valor {
        self.ws();
        if (self.pos >= self.s.len) return self.err("fin inesperado");
        return switch (self.s[self.pos]) {
            '{' => self.objeto(),
            '[' => self.arreglo(),
            '"' => .{ .texto = try self.cadena() },
            't' => self.lit("true", .{ .logico = true }),
            'f' => self.lit("false", .{ .logico = false }),
            'n' => self.lit("null", .nulo),
            else => self.numero(),
        };
    }
    fn lit(self: *JsonParser, comptime txt: []const u8, v: Valor) ErrorEjec!Valor {
        if (self.pos + txt.len <= self.s.len and std.mem.eql(u8, self.s[self.pos .. self.pos + txt.len], txt)) {
            self.pos += txt.len;
            return v;
        }
        return self.err("literal inválido");
    }
    fn cadena(self: *JsonParser) ErrorEjec![]const u8 {
        self.pos += 1; // comilla de apertura
        var out: Buffer = .empty;
        defer out.deinit(self.interp.allocator);
        while (self.pos < self.s.len) {
            const c = self.s[self.pos];
            self.pos += 1;
            if (c == '"') {
                const _s = try out.toOwnedSlice(self.interp.allocator);
                try self.interp.registrarGc(.{ .texto = _s });
                return _s;
            }
            if (c == '\\' and self.pos < self.s.len) {
                const e = self.s[self.pos];
                self.pos += 1;
                const ch: u8 = switch (e) {
                    'n' => '\n',
                    't' => '\t',
                    'r' => '\r',
                    'b' => 0x08,
                    'f' => 0x0c,
                    '"', '\\', '/' => e,
                    'u' => {
                        try self.escapeUnicode(&out);
                        continue;
                    },
                    else => return self.err("escape inválido en cadena"),
                };
                try out.append(self.interp.allocator, ch);
            } else {
                try out.append(self.interp.allocator, c);
            }
        }
        return self.err("cadena sin cerrar");
    }
    fn hex4(self: *JsonParser) ErrorEjec!u16 {
        if (self.pos + 4 > self.s.len) return self.err("escape \\u incompleto");
        const digitos = self.s[self.pos..][0..4];
        for (digitos) |d| if (!std.ascii.isHex(d)) return self.err("escape \\u inválido");
        const v = std.fmt.parseInt(u16, digitos, 16) catch return self.err("escape \\u inválido");
        self.pos += 4;
        return v;
    }
    /// `\uXXXX` (tras la `u`), con pares sustitutos UTF-16, escrito como UTF-8.
    fn escapeUnicode(self: *JsonParser, out: *Buffer) ErrorEjec!void {
        const alto = try self.hex4();
        var punto: u21 = alto;
        if (alto >= 0xD800 and alto <= 0xDBFF) {
            if (self.pos + 2 > self.s.len or self.s[self.pos] != '\\' or self.s[self.pos + 1] != 'u')
                return self.err("par sustituto incompleto");
            self.pos += 2;
            const bajo = try self.hex4();
            if (bajo < 0xDC00 or bajo > 0xDFFF) return self.err("par sustituto inválido");
            punto = 0x10000 + ((@as(u21, alto) - 0xD800) << 10) + (bajo - 0xDC00);
        } else if (alto >= 0xDC00 and alto <= 0xDFFF) {
            return self.err("par sustituto inválido");
        }
        var bytes: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(punto, &bytes) catch return self.err("escape \\u inválido");
        try out.appendSlice(self.interp.allocator, bytes[0..n]);
    }
    fn numero(self: *JsonParser) ErrorEjec!Valor {
        const inicio = self.pos;
        var es_dec = false;
        if (self.pos < self.s.len and (self.s[self.pos] == '-' or self.s[self.pos] == '+')) self.pos += 1;
        while (self.pos < self.s.len) : (self.pos += 1) {
            const c = self.s[self.pos];
            if (c >= '0' and c <= '9') continue;
            if (c == '.' or c == 'e' or c == 'E' or c == '+' or c == '-') {
                es_dec = true;
                continue;
            }
            break;
        }
        const lex = self.s[inicio..self.pos];
        if (lex.len == 0) return self.err("número inválido");
        if (!es_dec) {
            if (std.fmt.parseInt(i64, lex, 10)) |n| {
                // `-0` conserva su signo como decimal (docs/propuestas/PROPUESTA-NUMEROS.md).
                if (n == 0 and lex[0] == '-') return .{ .decimal = -0.0 };
                return .{ .entero = n };
            } else |_| {}
        }
        const d = std.fmt.parseFloat(f64, lex) catch return self.err("número inválido");
        return .{ .decimal = d };
    }
    fn arreglo(self: *JsonParser) ErrorEjec!Valor {
        try self.entrar();
        defer self.profundidad -= 1;
        self.pos += 1; // '['
        const lst = try self.interp.nuevaLista();
        self.ws();
        if (self.pos < self.s.len and self.s[self.pos] == ']') {
            self.pos += 1;
            return .{ .lista = lst };
        }
        while (true) {
            try lst.append(self.interp.allocator, try self.valor());
            self.ws();
            if (self.pos >= self.s.len) return self.err("arreglo sin cerrar");
            const c = self.s[self.pos];
            self.pos += 1;
            if (c == ']') break;
            if (c != ',') return self.err("se esperaba ',' o ']'");
        }
        return .{ .lista = lst };
    }
    fn objeto(self: *JsonParser) ErrorEjec!Valor {
        try self.entrar();
        defer self.profundidad -= 1;
        self.pos += 1; // '{'
        const d = try self.interp.nuevoDiccionario();
        self.ws();
        if (self.pos < self.s.len and self.s[self.pos] == '}') {
            self.pos += 1;
            return .{ .diccionario = d };
        }
        while (true) {
            self.ws();
            if (self.pos >= self.s.len or self.s[self.pos] != '"') return self.err("se esperaba una clave");
            const clave = try self.cadena();
            self.ws();
            if (self.pos >= self.s.len or self.s[self.pos] != ':') return self.err("se esperaba ':'");
            self.pos += 1;
            try d.put(self.interp.allocator, clave, try self.valor());
            self.ws();
            if (self.pos >= self.s.len) return self.err("objeto sin cerrar");
            const c = self.s[self.pos];
            self.pos += 1;
            if (c == '}') break;
            if (c != ',') return self.err("se esperaba ',' o '}'");
        }
        return .{ .diccionario = d };
    }
};

pub fn jsonAnalizar(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "analizar espera (texto)", .{});
    const s = try interp.comoTexto(args[0], "json");
    var p = JsonParser{ .interp = interp, .s = s };
    return p.valor();
}

pub fn jsonEscribirCadena(interp: *Interprete, out: *Buffer, s: []const u8) ErrorEjec!void {
    try out.append(interp.allocator, '"');
    for (s) |c| {
        switch (c) {
            '"' => try out.appendSlice(interp.allocator, "\\\""),
            '\\' => try out.appendSlice(interp.allocator, "\\\\"),
            '\n' => try out.appendSlice(interp.allocator, "\\n"),
            '\t' => try out.appendSlice(interp.allocator, "\\t"),
            '\r' => try out.appendSlice(interp.allocator, "\\r"),
            // JSON no admite caracteres de control sin escapar (incluido NUL).
            0...0x08, 0x0b, 0x0c, 0x0e...0x1f => {
                const hex = "0123456789abcdef";
                try out.appendSlice(interp.allocator, &[_]u8{ '\\', 'u', '0', '0', hex[c >> 4], hex[c & 0xf] });
            },
            else => try out.append(interp.allocator, c),
        }
    }
    try out.append(interp.allocator, '"');
}

pub fn jsonEscribir(interp: *Interprete, out: *Buffer, v: Valor, nivel: usize) ErrorEjec!void {
    if (nivel > limites.anidamiento) return interp.fallarCon(.E0405, "estructura demasiado anidada para serializar (¿contiene un ciclo?)", .{});
    switch (v) {
        .nulo => try out.appendSlice(interp.allocator, "null"),
        .entero => try interp.formatearValor(out, v),
        .decimal => |d| {
            if (!std.math.isFinite(d)) return interp.fallarCon(.E0315, "JSON no admite el decimal {s}", .{if (std.math.isNan(d)) "nan" else if (d < 0) "-inf" else "inf"});
            try interp.formatearValor(out, v);
        },
        .logico => |b| try out.appendSlice(interp.allocator, if (b) "true" else "false"),
        .texto => |s| try jsonEscribirCadena(interp, out, s),
        .lista => |lst| {
            try out.append(interp.allocator, '[');
            for (lst.items, 0..) |item, k| {
                if (k > 0) try out.append(interp.allocator, ',');
                try jsonEscribir(interp, out, item, nivel + 1);
            }
            try out.append(interp.allocator, ']');
        },
        .diccionario => |d| {
            try out.append(interp.allocator, '{');
            const ks = d.keys();
            for (ks, 0..) |k, idx| {
                if (idx > 0) try out.append(interp.allocator, ',');
                try jsonEscribirCadena(interp, out, k);
                try out.append(interp.allocator, ':');
                try jsonEscribir(interp, out, d.get(k).?, nivel + 1);
            }
            try out.append(interp.allocator, '}');
        },
        else => return interp.fallarCon(.E0315, "no se puede serializar este valor a JSON", .{}),
    }
}

pub fn jsonSerializar(interp: *Interprete, args: []const Valor) ErrorEjec!Valor {
    if (args.len != 1) return interp.fallarCon(.E0308, "serializar espera 1 argumento", .{});
    var out: Buffer = .empty;
    defer out.deinit(interp.allocator);
    try jsonEscribir(interp, &out, args[0], 0);
    return .{ .texto = try interp.copiarTexto(out.items) };
}
