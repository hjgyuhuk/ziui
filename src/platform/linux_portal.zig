const std = @import("std");
const builtin = @import("builtin");
const platform = @import("platform.zig");

pub fn openFileDialog(out_buf: []u8, opts: platform.FileDialogOpts) ?[]const u8 {
    if (builtin.os.tag != .linux) return null;
    if (out_buf.len == 0) return null;
    return linux.runFileChooser(false, out_buf, opts) catch null;
}

pub fn saveFileDialog(out_buf: []u8, opts: platform.FileDialogOpts) ?[]const u8 {
    if (builtin.os.tag != .linux) return null;
    if (out_buf.len == 0) return null;
    return linux.runFileChooser(true, out_buf, opts) catch null;
}

const linux = struct {
    const af_unix: c_int = 1;
    const sock_stream: c_int = 1;

    const SockAddrUn = extern struct {
        sun_family: u16,
        sun_path: [108]u8,
    };

    extern "c" fn socket(domain: c_int, sock_type: c_int, protocol: c_int) c_int;
    extern "c" fn connect(sockfd: c_int, addr: *const anyopaque, addrlen: u32) c_int;
    extern "c" fn read(fd: c_int, buf: [*]u8, count: usize) isize;
    extern "c" fn write(fd: c_int, buf: [*]const u8, count: usize) isize;
    extern "c" fn close(fd: c_int) c_int;
    extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;
    extern "c" fn getuid() u32;
    extern "c" fn getpid() i32;

    var token_seq: u32 = 0;

    const Error = error{
        NoSessionBus,
        InvalidAddress,
        ConnectFailed,
        AuthFailed,
        IoFailed,
        BufferTooSmall,
        MalformedMessage,
        PortalError,
        Cancelled,
    };

    const MsgType = struct {
        const method_call: u8 = 1;
        const method_return: u8 = 2;
        const error_reply: u8 = 3;
        const signal: u8 = 4;
    };

    const HeaderField = struct {
        const path: u8 = 1;
        const interface: u8 = 2;
        const member: u8 = 3;
        const reply_serial: u8 = 5;
        const destination: u8 = 6;
        const signature: u8 = 8;
    };

    fn alignUp(offset: usize, alignment: usize) usize {
        return (offset + alignment - 1) & ~(alignment - 1);
    }

    fn hexDigit(ch: u8) ?u8 {
        return switch (ch) {
            '0'...'9' => ch - '0',
            'a'...'f' => ch - 'a' + 10,
            'A'...'F' => ch - 'A' + 10,
            else => null,
        };
    }

    fn percentDecode(dst: []u8, src: []const u8) Error![]const u8 {
        var out_idx: usize = 0;
        var in_idx: usize = 0;
        while (in_idx < src.len) {
            if (out_idx >= dst.len) return error.BufferTooSmall;
            if (src[in_idx] == '%' and in_idx + 2 < src.len) {
                if (hexDigit(src[in_idx + 1])) |hi| {
                    if (hexDigit(src[in_idx + 2])) |lo| {
                        dst[out_idx] = (hi << 4) | lo;
                        out_idx += 1;
                        in_idx += 3;
                        continue;
                    }
                }
            }
            dst[out_idx] = src[in_idx];
            out_idx += 1;
            in_idx += 1;
        }
        return dst[0..out_idx];
    }

    fn isEintr() bool {
        return std.c._errno().* == @intFromEnum(std.posix.E.INTR);
    }

    fn writeAll(fd: c_int, data: []const u8) Error!void {
        var sent: usize = 0;
        while (sent < data.len) {
            const rc = write(fd, data.ptr + sent, data.len - sent);
            if (rc < 0) {
                if (isEintr()) continue;
                return error.IoFailed;
            }
            if (rc == 0) return error.IoFailed;
            sent += @intCast(rc);
        }
    }

    fn readExact(fd: c_int, buf: []u8) Error!void {
        var got: usize = 0;
        while (got < buf.len) {
            const rc = read(fd, buf.ptr + got, buf.len - got);
            if (rc < 0) {
                if (isEintr()) continue;
                return error.IoFailed;
            }
            if (rc == 0) return error.IoFailed;
            got += @intCast(rc);
        }
    }

    fn discardBytes(fd: c_int, total: usize) Error!void {
        var scratch: [512]u8 = undefined;
        var remaining = total;
        while (remaining > 0) {
            const chunk = @min(remaining, scratch.len);
            try readExact(fd, scratch[0..chunk]);
            remaining -= chunk;
        }
    }

    fn readLine(fd: c_int, buf: []u8) Error![]const u8 {
        var len: usize = 0;
        while (len < buf.len) {
            var ch: [1]u8 = undefined;
            const rc = read(fd, &ch, 1);
            if (rc < 0) {
                if (isEintr()) continue;
                return error.IoFailed;
            }
            if (rc == 0) return error.IoFailed;
            buf[len] = ch[0];
            len += 1;
            if (ch[0] == '\n') return buf[0..len];
        }
        return error.BufferTooSmall;
    }

    fn parseBusSockAddr(addr_out: *SockAddrUn) Error!u32 {
        addr_out.* = .{
            .sun_family = @intCast(af_unix),
            .sun_path = @splat(0),
        };

        if (getenv("DBUS_SESSION_BUS_ADDRESS")) |raw_ptr| {
            const raw = std.mem.span(raw_ptr);
            var entries = std.mem.splitScalar(u8, raw, ';');
            while (entries.next()) |entry| {
                if (!std.mem.startsWith(u8, entry, "unix:")) continue;
                const params = entry["unix:".len..];
                var kv_iter = std.mem.splitScalar(u8, params, ',');
                while (kv_iter.next()) |kv| {
                    if (std.mem.startsWith(u8, kv, "path=")) {
                        const val = kv["path=".len..];
                        const decoded = try percentDecode(addr_out.sun_path[0 .. addr_out.sun_path.len - 1], val);
                        if (decoded.len == 0) return error.InvalidAddress;
                        addr_out.sun_path[decoded.len] = 0;
                        return @intCast(@offsetOf(SockAddrUn, "sun_path") + decoded.len + 1);
                    }
                    if (std.mem.startsWith(u8, kv, "abstract=")) {
                        const val = kv["abstract=".len..];
                        addr_out.sun_path[0] = 0;
                        const decoded = try percentDecode(addr_out.sun_path[1..], val);
                        if (decoded.len == 0) return error.InvalidAddress;
                        return @intCast(@offsetOf(SockAddrUn, "sun_path") + 1 + decoded.len);
                    }
                }
            }
            return error.InvalidAddress;
        }

        if (getenv("XDG_RUNTIME_DIR")) |dir_ptr| {
            const dir = std.mem.span(dir_ptr);
            const path = std.fmt.bufPrint(addr_out.sun_path[0 .. addr_out.sun_path.len - 1], "{s}/bus", .{dir}) catch
                return error.BufferTooSmall;
            addr_out.sun_path[path.len] = 0;
            return @intCast(@offsetOf(SockAddrUn, "sun_path") + path.len + 1);
        }

        return error.NoSessionBus;
    }

    fn connectSessionBus() Error!c_int {
        var addr: SockAddrUn = undefined;
        const addr_len = try parseBusSockAddr(&addr);

        const fd = socket(af_unix, sock_stream, 0);
        if (fd < 0) return error.ConnectFailed;
        errdefer _ = close(fd);

        if (connect(fd, @ptrCast(&addr), addr_len) != 0) {
            return error.ConnectFailed;
        }
        return fd;
    }

    fn authenticateExternal(fd: c_int) Error!void {
        const uid = getuid();
        var uid_dec_buf: [24]u8 = undefined;
        const uid_dec = std.fmt.bufPrint(&uid_dec_buf, "{d}", .{uid}) catch return error.BufferTooSmall;

        var auth_buf: [96]u8 = undefined;
        var pos: usize = 0;
        const prefix = "\x00AUTH EXTERNAL ";
        @memcpy(auth_buf[pos .. pos + prefix.len], prefix);
        pos += prefix.len;

        const hex_chars = "0123456789abcdef";
        for (uid_dec) |ch| {
            if (pos + 2 > auth_buf.len - 2) return error.BufferTooSmall;
            auth_buf[pos] = hex_chars[ch >> 4];
            auth_buf[pos + 1] = hex_chars[ch & 0x0F];
            pos += 2;
        }
        auth_buf[pos] = '\r';
        auth_buf[pos + 1] = '\n';
        pos += 2;

        try writeAll(fd, auth_buf[0..pos]);

        var resp_buf: [256]u8 = undefined;
        const line = try readLine(fd, &resp_buf);
        if (!std.mem.startsWith(u8, line, "OK ")) {
            return error.AuthFailed;
        }

        try writeAll(fd, "BEGIN\r\n");
    }

    const MsgWriter = struct {
        buf: []u8,
        pos: usize = 0,

        fn alignTo(self: *MsgWriter, alignment: usize) Error!void {
            const target = alignUp(self.pos, alignment);
            if (target > self.buf.len) return error.BufferTooSmall;
            while (self.pos < target) : (self.pos += 1) {
                self.buf[self.pos] = 0;
            }
        }

        fn writeByte(self: *MsgWriter, val: u8) Error!void {
            if (self.pos >= self.buf.len) return error.BufferTooSmall;
            self.buf[self.pos] = val;
            self.pos += 1;
        }

        fn writeBytes(self: *MsgWriter, bytes: []const u8) Error!void {
            if (self.pos + bytes.len > self.buf.len) return error.BufferTooSmall;
            @memcpy(self.buf[self.pos .. self.pos + bytes.len], bytes);
            self.pos += bytes.len;
        }

        fn writeU32(self: *MsgWriter, val: u32) Error!void {
            try self.alignTo(4);
            if (self.pos + 4 > self.buf.len) return error.BufferTooSmall;
            self.buf[self.pos] = @truncate(val);
            self.buf[self.pos + 1] = @truncate(val >> 8);
            self.buf[self.pos + 2] = @truncate(val >> 16);
            self.buf[self.pos + 3] = @truncate(val >> 24);
            self.pos += 4;
        }

        fn patchU32(self: *MsgWriter, at: usize, val: u32) void {
            self.buf[at] = @truncate(val);
            self.buf[at + 1] = @truncate(val >> 8);
            self.buf[at + 2] = @truncate(val >> 16);
            self.buf[at + 3] = @truncate(val >> 24);
        }

        fn writeBool(self: *MsgWriter, val: bool) Error!void {
            try self.writeU32(if (val) 1 else 0);
        }

        fn writeString(self: *MsgWriter, str: []const u8) Error!void {
            try self.writeU32(@intCast(str.len));
            try self.writeBytes(str);
            try self.writeByte(0);
        }

        fn writeSignature(self: *MsgWriter, sig: []const u8) Error!void {
            if (sig.len > 255) return error.BufferTooSmall;
            try self.writeByte(@intCast(sig.len));
            try self.writeBytes(sig);
            try self.writeByte(0);
        }

        const ArrayMark = struct {
            len_pos: usize,
            data_start: usize,
        };

        fn beginArray(self: *MsgWriter, elem_align: usize) Error!ArrayMark {
            try self.alignTo(4);
            const len_pos = self.pos;
            try self.writeU32(0);
            try self.alignTo(elem_align);
            return .{
                .len_pos = len_pos,
                .data_start = self.pos,
            };
        }

        fn endArray(self: *MsgWriter, mark: ArrayMark) void {
            const byte_len: u32 = @intCast(self.pos - mark.data_start);
            self.patchU32(mark.len_pos, byte_len);
        }

        fn writeHeaderStringField(self: *MsgWriter, code: u8, sig: []const u8, val: []const u8) Error!void {
            try self.alignTo(8);
            try self.writeByte(code);
            try self.writeSignature(sig);
            try self.writeString(val);
        }

        fn writeHeaderSigField(self: *MsgWriter, code: u8, val: []const u8) Error!void {
            try self.alignTo(8);
            try self.writeByte(code);
            try self.writeSignature("g");
            try self.writeSignature(val);
        }

        fn writeDictStringVariant(self: *MsgWriter, key: []const u8, val: []const u8) Error!void {
            try self.alignTo(8);
            try self.writeString(key);
            try self.writeSignature("s");
            try self.writeString(val);
        }

        fn writeDictBoolVariant(self: *MsgWriter, key: []const u8, val: bool) Error!void {
            try self.alignTo(8);
            try self.writeString(key);
            try self.writeSignature("b");
            try self.writeBool(val);
        }
    };

    const MsgReader = struct {
        data: []const u8,
        pos: usize = 0,
        little_endian: bool = true,

        fn alignTo(self: *MsgReader, alignment: usize) Error!void {
            const target = alignUp(self.pos, alignment);
            if (target > self.data.len) return error.MalformedMessage;
            self.pos = target;
        }

        fn skip(self: *MsgReader, count: usize) Error!void {
            if (self.pos + count > self.data.len) return error.MalformedMessage;
            self.pos += count;
        }

        fn readByte(self: *MsgReader) Error!u8 {
            if (self.pos >= self.data.len) return error.MalformedMessage;
            const val = self.data[self.pos];
            self.pos += 1;
            return val;
        }

        fn readU32(self: *MsgReader) Error!u32 {
            try self.alignTo(4);
            if (self.pos + 4 > self.data.len) return error.MalformedMessage;
            const b0: u32 = self.data[self.pos];
            const b1: u32 = self.data[self.pos + 1];
            const b2: u32 = self.data[self.pos + 2];
            const b3: u32 = self.data[self.pos + 3];
            self.pos += 4;
            if (self.little_endian) {
                return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
            }
            return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
        }

        fn readString(self: *MsgReader) Error![]const u8 {
            const len = try self.readU32();
            if (self.pos + len + 1 > self.data.len) return error.MalformedMessage;
            const slice = self.data[self.pos .. self.pos + len];
            self.pos += len + 1;
            return slice;
        }

        fn readSignature(self: *MsgReader) Error![]const u8 {
            const len: usize = try self.readByte();
            if (self.pos + len + 1 > self.data.len) return error.MalformedMessage;
            const slice = self.data[self.pos .. self.pos + len];
            self.pos += len + 1;
            return slice;
        }

        fn alignmentOfType(ch: u8) Error!usize {
            return switch (ch) {
                'y', 'g', 'v' => 1,
                'n', 'q' => 2,
                'b', 'i', 'u', 'h', 's', 'o', 'a' => 4,
                'x', 't', 'd', '(', '{' => 8,
                else => error.MalformedMessage,
            };
        }

        fn completeTypeLen(sig: []const u8) Error!usize {
            if (sig.len == 0) return error.MalformedMessage;
            switch (sig[0]) {
                'y', 'b', 'n', 'q', 'i', 'u', 'x', 't', 'd', 'h', 's', 'o', 'g', 'v' => return 1,
                'a' => {
                    const elem_len = try completeTypeLen(sig[1..]);
                    return 1 + elem_len;
                },
                '(', '{' => {
                    const open = sig[0];
                    const close_ch: u8 = if (open == '(') ')' else '}';
                    var depth: usize = 0;
                    var idx: usize = 0;
                    while (idx < sig.len) : (idx += 1) {
                        if (sig[idx] == open) {
                            depth += 1;
                        } else if (sig[idx] == close_ch) {
                            depth -= 1;
                            if (depth == 0) return idx + 1;
                        }
                    }
                    return error.MalformedMessage;
                },
                else => return error.MalformedMessage,
            }
        }

        fn skipValue(self: *MsgReader, sig: []const u8) Error!void {
            if (sig.len == 0) return error.MalformedMessage;
            switch (sig[0]) {
                'y' => try self.skip(1),
                'n', 'q' => {
                    try self.alignTo(2);
                    try self.skip(2);
                },
                'b', 'i', 'u', 'h' => {
                    try self.alignTo(4);
                    try self.skip(4);
                },
                'x', 't', 'd' => {
                    try self.alignTo(8);
                    try self.skip(8);
                },
                's', 'o' => {
                    _ = try self.readString();
                },
                'g' => {
                    _ = try self.readSignature();
                },
                'v' => {
                    const inner_sig = try self.readSignature();
                    try self.skipValue(inner_sig);
                },
                'a' => {
                    if (sig.len < 2) return error.MalformedMessage;
                    const byte_len = try self.readU32();
                    const elem_align = try alignmentOfType(sig[1]);
                    try self.alignTo(elem_align);
                    try self.skip(byte_len);
                },
                '(', '{' => {
                    const full_len = try completeTypeLen(sig);
                    try self.alignTo(8);
                    var inner = sig[1 .. full_len - 1];
                    while (inner.len > 0) {
                        const step = try completeTypeLen(inner);
                        try self.skipValue(inner[0..step]);
                        inner = inner[step..];
                    }
                },
                else => return error.MalformedMessage,
            }
        }
    };

    const ParsedMessage = struct {
        skipped: bool = false,
        msg_type: u8 = 0,
        little_endian: bool = true,
        reply_serial: u32 = 0,
        path: []const u8 = "",
        interface: []const u8 = "",
        member: []const u8 = "",
        body: []const u8 = "",
    };

    fn decodeU32(bytes: *const [4]u8, little_endian: bool) u32 {
        const b0: u32 = bytes[0];
        const b1: u32 = bytes[1];
        const b2: u32 = bytes[2];
        const b3: u32 = bytes[3];
        if (little_endian) {
            return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
        }
        return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
    }

    fn sendMethodCall(
        fd: c_int,
        serial: u32,
        dest: []const u8,
        path: []const u8,
        interface: []const u8,
        member: []const u8,
        sig: []const u8,
        body: []const u8,
    ) Error!void {
        var packet_buf: [6144]u8 = undefined;
        var writer: MsgWriter = .{ .buf = &packet_buf };

        try writer.writeByte('l');
        try writer.writeByte(MsgType.method_call);
        try writer.writeByte(0);
        try writer.writeByte(1);
        try writer.writeU32(@intCast(body.len));
        try writer.writeU32(serial);

        const fields_mark = try writer.beginArray(8);
        try writer.writeHeaderStringField(HeaderField.path, "o", path);
        try writer.writeHeaderStringField(HeaderField.interface, "s", interface);
        try writer.writeHeaderStringField(HeaderField.member, "s", member);
        try writer.writeHeaderStringField(HeaderField.destination, "s", dest);
        if (sig.len > 0) {
            try writer.writeHeaderSigField(HeaderField.signature, sig);
        }
        writer.endArray(fields_mark);

        try writer.alignTo(8);
        try writer.writeBytes(body);
        try writeAll(fd, packet_buf[0..writer.pos]);
    }

    fn readMessage(fd: c_int, msg_buf: []u8) Error!ParsedMessage {
        var hdr: [16]u8 = undefined;
        try readExact(fd, &hdr);

        const little_endian = switch (hdr[0]) {
            'l' => true,
            'B' => false,
            else => return error.MalformedMessage,
        };
        const msg_type = hdr[1];
        const body_len: usize = decodeU32(hdr[4..8], little_endian);
        const fields_len: usize = decodeU32(hdr[12..16], little_endian);
        const body_offset = alignUp(16 + fields_len, 8);
        const total_len = body_offset + body_len;
        const remaining = total_len - 16;

        if (total_len > msg_buf.len) {
            try discardBytes(fd, remaining);
            return .{ .skipped = true };
        }

        @memcpy(msg_buf[0..16], &hdr);
        try readExact(fd, msg_buf[16..total_len]);

        var parsed: ParsedMessage = .{
            .msg_type = msg_type,
            .little_endian = little_endian,
            .body = msg_buf[body_offset..total_len],
        };

        var reader: MsgReader = .{
            .data = msg_buf[0 .. 16 + fields_len],
            .pos = 16,
            .little_endian = little_endian,
        };
        while (reader.pos < reader.data.len) {
            try reader.alignTo(8);
            const code = try reader.readByte();
            const sig = try reader.readSignature();
            switch (code) {
                HeaderField.path => {
                    if (std.mem.eql(u8, sig, "o")) {
                        parsed.path = try reader.readString();
                    } else {
                        try reader.skipValue(sig);
                    }
                },
                HeaderField.interface => {
                    if (std.mem.eql(u8, sig, "s")) {
                        parsed.interface = try reader.readString();
                    } else {
                        try reader.skipValue(sig);
                    }
                },
                HeaderField.member => {
                    if (std.mem.eql(u8, sig, "s")) {
                        parsed.member = try reader.readString();
                    } else {
                        try reader.skipValue(sig);
                    }
                },
                HeaderField.reply_serial => {
                    if (std.mem.eql(u8, sig, "u")) {
                        parsed.reply_serial = try reader.readU32();
                    } else {
                        try reader.skipValue(sig);
                    }
                },
                else => try reader.skipValue(sig),
            }
        }
        return parsed;
    }

    fn trimExt(raw: []const u8) []const u8 {
        var s = std.mem.trim(u8, raw, " \t\r\n");
        if (std.mem.startsWith(u8, s, "*.")) {
            s = s[2..];
        }
        while (s.len > 0 and s[0] == '.') {
            s = s[1..];
        }
        return s;
    }

    fn filterHasPatterns(filter: platform.FileFilter) bool {
        var iter = std.mem.splitScalar(u8, filter.extensions, ',');
        while (iter.next()) |part| {
            if (trimExt(part).len > 0) return true;
        }
        return false;
    }

    fn hasAnyValidFilter(filters: []const platform.FileFilter) bool {
        for (filters) |filter| {
            if (filterHasPatterns(filter)) return true;
        }
        return false;
    }

    fn writeFiltersOption(writer: *MsgWriter, filters: []const platform.FileFilter) Error!void {
        if (!hasAnyValidFilter(filters)) return;

        try writer.alignTo(8);
        try writer.writeString("filters");
        try writer.writeSignature("a(sa(us))");

        const filters_mark = try writer.beginArray(8);
        for (filters) |filter| {
            if (!filterHasPatterns(filter)) continue;
            try writer.alignTo(8);
            const filter_name = if (filter.name.len > 0) filter.name else "Files";
            try writer.writeString(filter_name);

            const patterns_mark = try writer.beginArray(8);
            var iter = std.mem.splitScalar(u8, filter.extensions, ',');
            while (iter.next()) |part| {
                const ext = trimExt(part);
                if (ext.len == 0) continue;
                try writer.alignTo(8);
                try writer.writeU32(0); // 0 = glob pattern
                if (std.mem.eql(u8, ext, "*")) {
                    try writer.writeString("*");
                } else {
                    var pat_buf: [64]u8 = undefined;
                    const pat = std.fmt.bufPrint(&pat_buf, "*.{s}", .{ext}) catch return error.BufferTooSmall;
                    try writer.writeString(pat);
                }
            }
            writer.endArray(patterns_mark);
        }
        writer.endArray(filters_mark);
    }

    fn parseResponseUri(body: []const u8, little_endian: bool, out_buf: []u8) Error![]const u8 {
        var reader: MsgReader = .{
            .data = body,
            .pos = 0,
            .little_endian = little_endian,
        };

        const response_code = try reader.readU32();
        if (response_code != 0) return error.Cancelled;

        const dict_byte_len = try reader.readU32();
        try reader.alignTo(8);
        const dict_end = reader.pos + dict_byte_len;
        if (dict_end > reader.data.len) return error.MalformedMessage;

        while (reader.pos < dict_end) {
            try reader.alignTo(8);
            const key = try reader.readString();
            const sig = try reader.readSignature();
            if (std.mem.eql(u8, key, "uris") and std.mem.eql(u8, sig, "as")) {
                const arr_byte_len = try reader.readU32();
                try reader.alignTo(4);
                const arr_end = reader.pos + arr_byte_len;
                if (arr_end > reader.data.len) return error.MalformedMessage;
                if (reader.pos >= arr_end) return error.Cancelled;

                const uri = try reader.readString();
                const encoded_path = if (std.mem.startsWith(u8, uri, "file://localhost/"))
                    uri["file://localhost".len..]
                else if (std.mem.startsWith(u8, uri, "file://"))
                    uri["file://".len..]
                else
                    return error.PortalError;

                const decoded = try percentDecode(out_buf, encoded_path);
                if (decoded.len == 0) return error.Cancelled;
                return decoded;
            }
            try reader.skipValue(sig);
        }
        return error.Cancelled;
    }

    fn waitForMethodReturn(fd: c_int, msg_buf: []u8, expected_serial: u32) Error!ParsedMessage {
        var guard: usize = 0;
        while (guard < 256) : (guard += 1) {
            const msg = try readMessage(fd, msg_buf);
            if (msg.skipped) continue;
            if (msg.reply_serial != expected_serial) continue;
            if (msg.msg_type == MsgType.error_reply) return error.PortalError;
            if (msg.msg_type == MsgType.method_return) return msg;
        }
        return error.PortalError;
    }

    fn runFileChooser(is_save: bool, out_buf: []u8, opts: platform.FileDialogOpts) Error![]const u8 {
        const fd = try connectSessionBus();
        defer _ = close(fd);

        try authenticateExternal(fd);

        var msg_buf: [16384]u8 = undefined;

        // 1. org.freedesktop.DBus.Hello
        try sendMethodCall(
            fd,
            1,
            "org.freedesktop.DBus",
            "/org/freedesktop/DBus",
            "org.freedesktop.DBus",
            "Hello",
            "",
            &.{},
        );
        const hello_reply = try waitForMethodReturn(fd, &msg_buf, 1);
        var hello_reader: MsgReader = .{
            .data = hello_reply.body,
            .little_endian = hello_reply.little_endian,
        };
        const unique_name = try hello_reader.readString();

        // Sanitize unique name (e.g. ":1.42" -> "1_42") for portal Request object path
        var sender_buf: [128]u8 = undefined;
        var sender_len: usize = 0;
        for (unique_name) |ch| {
            if (ch == ':' and sender_len == 0) continue;
            if (sender_len >= sender_buf.len) return error.BufferTooSmall;
            sender_buf[sender_len] = if (ch == '.') '_' else ch;
            sender_len += 1;
        }
        const sender_sanitized = sender_buf[0..sender_len];

        const seq = @atomicRmw(u32, &token_seq, .Add, 1, .monotonic) + 1;
        var token_buf: [64]u8 = undefined;
        const pid_u: u32 = @intCast(@max(getpid(), 0));
        const token = std.fmt.bufPrint(&token_buf, "ziui_{d}_{d}", .{ pid_u, seq }) catch return error.BufferTooSmall;

        var req_path_buf: [256]u8 = undefined;
        var req_path: []const u8 = std.fmt.bufPrint(
            &req_path_buf,
            "/org/freedesktop/portal/desktop/request/{s}/{s}",
            .{ sender_sanitized, token },
        ) catch return error.BufferTooSmall;

        // 2. Subscribe to org.freedesktop.portal.Request::Response before calling FileChooser
        var match_rule_buf: [384]u8 = undefined;
        const match_rule = std.fmt.bufPrint(
            &match_rule_buf,
            "type='signal',interface='org.freedesktop.portal.Request',member='Response',path='{s}'",
            .{req_path},
        ) catch return error.BufferTooSmall;

        var match_body_buf: [448]u8 = undefined;
        var match_writer: MsgWriter = .{ .buf = &match_body_buf };
        try match_writer.writeString(match_rule);
        try sendMethodCall(
            fd,
            2,
            "org.freedesktop.DBus",
            "/org/freedesktop/DBus",
            "org.freedesktop.DBus",
            "AddMatch",
            "s",
            match_body_buf[0..match_writer.pos],
        );
        _ = try waitForMethodReturn(fd, &msg_buf, 2);

        // 3. Call org.freedesktop.portal.FileChooser.OpenFile / SaveFile
        var call_body_buf: [4096]u8 = undefined;
        var call_writer: MsgWriter = .{ .buf = &call_body_buf };
        try call_writer.writeString(""); // parent_window
        const default_title = if (is_save) "Save File" else "Open File";
        try call_writer.writeString(if (opts.title.len > 0) opts.title else default_title);

        const options_mark = try call_writer.beginArray(8);
        try call_writer.writeDictStringVariant("handle_token", token);
        try call_writer.writeDictBoolVariant("modal", true);
        if (is_save and opts.default_name.len > 0) {
            try call_writer.writeDictStringVariant("current_name", opts.default_name);
        }
        try writeFiltersOption(&call_writer, opts.filters);
        call_writer.endArray(options_mark);

        try sendMethodCall(
            fd,
            3,
            "org.freedesktop.portal.Desktop",
            "/org/freedesktop/portal/desktop",
            "org.freedesktop.portal.FileChooser",
            if (is_save) "SaveFile" else "OpenFile",
            "ssa{sv}",
            call_body_buf[0..call_writer.pos],
        );

        // 4. Wait for OpenFile/SaveFile reply and Request::Response signal
        var actual_req_path_buf: [256]u8 = undefined;
        while (true) {
            const msg = try readMessage(fd, &msg_buf);
            if (msg.skipped) continue;

            if (msg.reply_serial == 3) {
                if (msg.msg_type == MsgType.error_reply) return error.PortalError;
                if (msg.msg_type == MsgType.method_return) {
                    var reply_reader: MsgReader = .{
                        .data = msg.body,
                        .little_endian = msg.little_endian,
                    };
                    const returned_path = reply_reader.readString() catch continue;
                    if (returned_path.len > 0 and returned_path.len <= actual_req_path_buf.len) {
                        @memcpy(actual_req_path_buf[0..returned_path.len], returned_path);
                        req_path = actual_req_path_buf[0..returned_path.len];
                    }
                }
                continue;
            }

            if (msg.msg_type == MsgType.signal and
                std.mem.eql(u8, msg.interface, "org.freedesktop.portal.Request") and
                std.mem.eql(u8, msg.member, "Response") and
                std.mem.eql(u8, msg.path, req_path))
            {
                return try parseResponseUri(msg.body, msg.little_endian, out_buf);
            }
        }
    }
};
