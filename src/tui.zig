const std = @import("std");
const builtin = @import("builtin");
const paths = @import("paths.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

pub const Key = union(enum) {
    up,
    down,
    left,
    right,
    home,
    end,
    enter,
    space,
    tab,
    backspace,
    delete,
    escape,
    ctrl_c,
    ctrl_u,
    char: u21,
};

pub const Style = struct {
    color: bool,
    unicode: bool,

    pub fn init(io: Io, environ_map: *const std.process.Environ.Map) Style {
        const force_color = blk: {
            if (environ_map.get("CLICOLOR_FORCE")) |v| {
                if (v.len > 0 and !std.mem.eql(u8, v, "0")) {
                    break :blk true;
                }
            }
            break :blk false;
        };

        const no_color = blk: {
            if (environ_map.get("NO_COLOR")) |v| {
                if (v.len > 0) {
                    break :blk true;
                }
            }
            if (environ_map.get("TERM")) |term| {
                if (std.ascii.eqlIgnoreCase(term, "dumb")) {
                    break :blk true;
                }
            }
            break :blk false;
        };

        const stdout_file = Io.File.stdout();
        const is_tty = stdout_file.isTty(io) catch false;

        if (builtin.os.tag == .windows and is_tty) {
            const win = struct {
                extern "kernel32" fn SetConsoleOutputCP(wCodePageID: u32) callconv(.winapi) i32;
            };
            _ = win.SetConsoleOutputCP(65001);
        }

        var ansi_ok = false;
        if (is_tty) {
            if (stdout_file.enableAnsiEscapeCodes(io)) |_| {
                ansi_ok = true;
            } else |_| {
                ansi_ok = stdout_file.supportsAnsiEscapeCodes(io) catch false;
            }
        }

        const use_color = if (no_color) false else (force_color or ansi_ok);
        const use_unicode = blk: {
            if (environ_map.get("TERM")) |term| {
                if (std.ascii.eqlIgnoreCase(term, "dumb") or std.ascii.eqlIgnoreCase(term, "linux")) {
                    break :blk false;
                }
            }
            break :blk is_tty or force_color;
        };

        return .{
            .color = use_color,
            .unicode = use_unicode,
        };
    }

    pub fn reset(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[0m";
        }
        return "";
    }

    pub fn bold(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[1m";
        }
        return "";
    }

    pub fn dim(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[2m";
        }
        return "";
    }

    pub fn cyan(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[36m";
        }
        return "";
    }

    pub fn boldCyan(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[1;36m";
        }
        return "";
    }

    pub fn green(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[32m";
        }
        return "";
    }

    pub fn boldGreen(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[1;32m";
        }
        return "";
    }

    pub fn yellow(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[33m";
        }
        return "";
    }

    pub fn boldYellow(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[1;33m";
        }
        return "";
    }

    pub fn red(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[31m";
        }
        return "";
    }

    pub fn boldRed(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[1;31m";
        }
        return "";
    }

    pub fn magenta(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[35m";
        }
        return "";
    }

    pub fn boldMagenta(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[1;35m";
        }
        return "";
    }

    pub fn badgeCyan(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[46;30;1m";
        }
        return "";
    }

    pub fn inverse(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[7m";
        }
        return "";
    }

    pub fn noInverse(s: Style) []const u8 {
        if (s.color) {
            return "\x1b[27m";
        }
        return "";
    }

    pub fn barTop(s: Style) []const u8 {
        if (s.unicode) {
            return "┌";
        }
        return "+";
    }

    pub fn bar(s: Style) []const u8 {
        if (s.unicode) {
            return "│";
        }
        return "|";
    }

    pub fn barBottom(s: Style) []const u8 {
        if (s.unicode) {
            return "└";
        }
        return "+";
    }

    pub fn stepActive(s: Style) []const u8 {
        if (s.unicode) {
            return "◆";
        }
        return "*";
    }

    pub fn stepDone(s: Style) []const u8 {
        if (s.unicode) {
            return "◇";
        }
        return "o";
    }

    pub fn stepInfo(s: Style) []const u8 {
        if (s.unicode) {
            return "●";
        }
        return "*";
    }

    pub fn stepCancel(s: Style) []const u8 {
        if (s.unicode) {
            return "■";
        }
        return "x";
    }

    pub fn stepWarn(s: Style) []const u8 {
        if (s.unicode) {
            return "▲";
        }
        return "!";
    }

    pub fn pointer(s: Style) []const u8 {
        if (s.unicode) {
            return "❯";
        }
        return ">";
    }

    pub fn radioOn(s: Style) []const u8 {
        if (s.unicode) {
            return "●";
        }
        return "(*)";
    }

    pub fn radioOff(s: Style) []const u8 {
        if (s.unicode) {
            return "○";
        }
        return "( )";
    }

    pub fn checkOn(s: Style) []const u8 {
        if (s.unicode) {
            return "◼";
        }
        return "[x]";
    }

    pub fn checkOff(s: Style) []const u8 {
        if (s.unicode) {
            return "◻";
        }
        return "[ ]";
    }

    pub fn dot(s: Style) []const u8 {
        if (s.unicode) {
            return "•";
        }
        return "|";
    }

    pub fn check(s: Style) []const u8 {
        if (s.unicode) {
            return "✔";
        }
        return "+";
    }

    pub fn cross(s: Style) []const u8 {
        if (s.unicode) {
            return "✖";
        }
        return "x";
    }

    pub fn arrow(s: Style) []const u8 {
        if (s.unicode) {
            return "→";
        }
        return "->";
    }
};

pub const SelectOption = struct {
    label: []const u8,
    hint: []const u8 = "",
    description: []const u8 = "",
};

pub const MultiSelectOption = struct {
    label: []const u8,
    hint: []const u8 = "",
    selected: bool = true,
};

pub const SelectConfig = struct {
    message: []const u8,
    items: []const SelectOption,
    initial_index: usize = 0,
};

pub const MultiSelectConfig = struct {
    message: []const u8,
    items: []const MultiSelectOption,
    required: bool = true,
};

pub const ConfirmConfig = struct {
    message: []const u8,
    initial_value: bool = true,
    yes_label: []const u8 = "Yes",
    no_label: []const u8 = "No",
};

pub const TextInputConfig = struct {
    message: []const u8,
    default_value: ?[]const u8 = null,
};

fn truncateUtf8Prefix(input: []const u8, max_bytes: usize) []const u8 {
    if (input.len <= max_bytes) {
        return input;
    }
    var end = max_bytes;
    while (end > 0 and (input[end] & 0xC0) == 0x80) {
        end -= 1;
    }
    return input[0..end];
}

pub const ProgressLine = struct {
    io: Io,
    out: *Io.Writer,
    style: Style,
    live_tty: bool,
    label: []const u8,
    start_ns: i96,
    last_draw_ns: i96 = 0,
    tick: usize = 0,
    active: bool = false,
    printed_static: bool = false,

    const BAR_WIDTH: usize = 16;
    const SPIN_UNI = [_][]const u8{ "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" };
    const SPIN_ASC = [_][]const u8{ "-", "\\", "|", "/" };

    pub fn init(
        io: Io,
        out: *Io.Writer,
        style: Style,
        live_tty: bool,
        label: []const u8,
    ) ProgressLine {
        return .{
            .io = io,
            .out = out,
            .style = style,
            .live_tty = live_tty,
            .label = label,
            .start_ns = Io.Clock.awake.now(io).nanoseconds,
        };
    }

    pub fn setLabel(self: *ProgressLine, new_label: []const u8) void {
        self.label = new_label;
    }

    pub fn start(self: *ProgressLine) void {
        if (self.live_tty) {
            if (!self.active) {
                self.out.writeAll("\x1b[?25l") catch {};
                self.active = true;
            }
            self.update(0, 0, null, "", true);
        } else if (!self.printed_static) {
            const s = self.style;
            self.out.print("{s}{s}{s}  {s}...\n", .{ s.dim(), s.bar(), s.reset(), self.label }) catch {};
            self.out.flush() catch {};
            self.printed_static = true;
        }
    }

    pub fn abortClean(self: *ProgressLine) void {
        if (self.live_tty and self.active) {
            self.out.writeAll("\r\x1b[2K\x1b[?25h\x1b[?7h") catch {};
            self.out.flush() catch {};
            self.active = false;
        }
    }

    pub fn update(
        self: *ProgressLine,
        done: usize,
        total: usize,
        bytes_opt: ?u64,
        item_hint: []const u8,
        force: bool,
    ) void {
        if (!self.live_tty) {
            if (!self.printed_static) {
                self.start();
            }
            return;
        }

        const now = Io.Clock.awake.now(self.io).nanoseconds;
        if (!force and self.last_draw_ns != 0 and (now - self.last_draw_ns) < 75 * std.time.ns_per_ms) {
            return;
        }
        self.last_draw_ns = now;
        self.tick +%= 1;

        if (!self.active) {
            self.out.writeAll("\x1b[?25l") catch {};
            self.active = true;
        }

        const s = self.style;
        const spin = if (s.unicode)
            SPIN_UNI[self.tick % SPIN_UNI.len]
        else
            SPIN_ASC[self.tick % SPIN_ASC.len];

        const cell_full = if (s.unicode) "█" else "#";
        const cell_empty = if (s.unicode) "░" else "-";

        var line_buf: [1024]u8 = undefined;
        var fbs: Io.Writer = .fixed(&line_buf);

        fbs.writeAll("\r\x1b[?7l") catch return;
        fbs.print(
            "{s}{s}{s}  {s}{s}{s} {s}{s}{s}  ",
            .{ s.dim(), s.bar(), s.reset(), s.cyan(), spin, s.reset(), s.bold(), self.label, s.reset() },
        ) catch return;

        if (total > 0) {
            const clamped = @min(done, total);
            const pct: usize = @min(@as(usize, 100), (clamped * 100) / total);
            const filled: usize = (clamped * BAR_WIDTH) / total;

            fbs.print("{s}[{s}{s}", .{ s.dim(), s.reset(), s.cyan() }) catch return;
            for (0..filled) |_| {
                fbs.writeAll(cell_full) catch return;
            }
            fbs.writeAll(s.dim()) catch return;
            for (filled..BAR_WIDTH) |_| {
                fbs.writeAll(cell_empty) catch return;
            }
            fbs.print("]{s} {s}{d:>3}%{s}", .{ s.reset(), s.boldCyan(), pct, s.reset() }) catch return;
            fbs.print(" {s}{s} {d}/{d}{s}", .{ s.dim(), s.dot(), clamped, total, s.reset() }) catch return;
        } else {
            const pulse_pos = self.tick % BAR_WIDTH;
            fbs.print("{s}[{s}", .{ s.dim(), s.reset() }) catch return;
            for (0..BAR_WIDTH) |bi| {
                const dist = if (bi >= pulse_pos) bi - pulse_pos else pulse_pos - bi;
                if (dist <= 2) {
                    fbs.print("{s}{s}{s}", .{ s.cyan(), cell_full, s.reset() }) catch return;
                } else {
                    fbs.print("{s}{s}{s}", .{ s.dim(), cell_empty, s.reset() }) catch return;
                }
            }
            fbs.print("{s}]{s}", .{ s.dim(), s.reset() }) catch return;
            if (done > 0) {
                fbs.print(" {s}{d} items{s}", .{ s.dim(), done, s.reset() }) catch return;
            }
        }

        if (bytes_opt) |b| {
            if (b > 0) {
                var sz_buf: [32]u8 = undefined;
                const sz_str = paths.formatBytesBuf(b, &sz_buf);
                fbs.print(" {s}{s} {s}{s}", .{ s.dim(), s.dot(), sz_str, s.reset() }) catch return;
            }
        }

        const elapsed_ns: u64 = @intCast(@max(@as(i96, 0), now - self.start_ns));
        const elapsed_s = elapsed_ns / std.time.ns_per_s;
        if (elapsed_s >= 60) {
            fbs.print(
                " {s}{s} {d}m{d:0>2}s{s}",
                .{ s.dim(), s.dot(), elapsed_s / 60, elapsed_s % 60, s.reset() },
            ) catch return;
        } else {
            fbs.print(" {s}{s} {d}s{s}", .{ s.dim(), s.dot(), elapsed_s, s.reset() }) catch return;
        }

        if (item_hint.len > 0) {
            const short_hint = truncateUtf8Prefix(item_hint, 24);
            fbs.print(" {s}{s} {s}{s}", .{ s.dim(), s.dot(), short_hint, s.reset() }) catch return;
        }

        fbs.writeAll("\x1b[K\x1b[?7h") catch return;
        self.out.writeAll(fbs.buffered()) catch {};
        self.out.flush() catch {};
    }

    pub fn finish(self: *ProgressLine, done_message: []const u8) void {
        const now = Io.Clock.awake.now(self.io).nanoseconds;
        const elapsed_ns: u64 = @intCast(@max(@as(i96, 0), now - self.start_ns));
        const tenths = (elapsed_ns * 10) / std.time.ns_per_s;
        const secs = tenths / 10;
        const frac = tenths % 10;

        const s = self.style;
        if (self.live_tty) {
            self.out.print(
                "\r\x1b[2K\x1b[?25h\x1b[?7h{s}{s}{s}  {s}{s}{s} {s} {s}({d}.{d}s){s}\n",
                .{
                    s.dim(),
                    s.bar(),
                    s.reset(),
                    s.green(),
                    s.check(),
                    s.reset(),
                    done_message,
                    s.dim(),
                    secs,
                    frac,
                    s.reset(),
                },
            ) catch {};
            self.out.flush() catch {};
            self.active = false;
        } else {
            self.out.print(
                "{s}{s}{s}  + {s} ({d}.{d}s)\n",
                .{ s.dim(), s.bar(), s.reset(), done_message, secs, frac },
            ) catch {};
            self.out.flush() catch {};
        }
    }
};

pub fn parseSelectionIndicesAlloc(arena: Allocator, raw_input: []const u8, max_count: usize) ![]usize {
    const trimmed = std.mem.trim(u8, raw_input, " \t\r\n");
    if (trimmed.len == 0 or std.ascii.eqlIgnoreCase(trimmed, "all") or std.mem.eql(u8, trimmed, "*")) {
        const all = try arena.alloc(usize, max_count);
        for (0..max_count) |i| {
            all[i] = i;
        }
        return all;
    }

    const selected = try arena.alloc(bool, max_count);
    defer arena.free(selected);

    var has_positive = false;
    var check_it = std.mem.tokenizeAny(u8, trimmed, ", ");
    while (check_it.next()) |tok| {
        if (tok[0] != '-' and tok[0] != '!') {
            has_positive = true;
            break;
        }
    }

    @memset(selected, !has_positive);

    var it = std.mem.tokenizeAny(u8, trimmed, ", ");
    var saw_any = false;
    while (it.next()) |tok| {
        saw_any = true;
        const is_exclude = tok[0] == '-' or tok[0] == '!';
        const body = if (is_exclude) tok[1..] else tok;
        if (body.len == 0) {
            return error.InvalidSelection;
        }

        if (std.mem.indexOfScalar(u8, body, '-')) |dash_pos| {
            const start_num = try std.fmt.parseInt(usize, body[0..dash_pos], 10);
            const end_num = try std.fmt.parseInt(usize, body[dash_pos + 1 ..], 10);
            if (start_num < 1 or end_num < start_num or end_num > max_count) {
                return error.InvalidSelection;
            }
            for (start_num..end_num + 1) |n| {
                selected[n - 1] = !is_exclude;
            }
        } else {
            const num = try std.fmt.parseInt(usize, body, 10);
            if (num < 1 or num > max_count) {
                return error.InvalidSelection;
            }
            selected[num - 1] = !is_exclude;
        }
    }

    if (!saw_any) {
        return error.InvalidSelection;
    }

    var out_indices: std.ArrayList(usize) = .empty;
    for (selected, 0..) |flag, idx| {
        if (flag) {
            try out_indices.append(arena, idx);
        }
    }
    if (out_indices.items.len == 0) {
        return error.EmptySelection;
    }
    return out_indices.toOwnedSlice(arena);
}

pub fn parseEscapeSequence(seq: []const u8) Key {
    if (seq.len == 0) {
        return .escape;
    }
    if (seq.len == 1 and seq[0] == 0x1B) {
        return .escape;
    }
    if (seq.len >= 3 and seq[0] == 0x1B and (seq[1] == '[' or seq[1] == 'O')) {
        const last = seq[seq.len - 1];
        switch (last) {
            'A' => return .up,
            'B' => return .down,
            'C' => return .right,
            'D' => return .left,
            'H' => return .home,
            'F' => return .end,
            '~' => {
                if (seq.len >= 4 and seq[2] == '3') {
                    return .delete;
                }
                if (seq.len >= 4 and (seq[2] == '1' or seq[2] == '7')) {
                    return .home;
                }
                if (seq.len >= 4 and (seq[2] == '4' or seq[2] == '8')) {
                    return .end;
                }
            },
            else => {},
        }
    }
    return .escape;
}

const RawSession = struct {
    saved_win_mode: u32 = 0,
    saved_termios: if (builtin.os.tag != .windows) std.posix.termios else void =
        if (builtin.os.tag != .windows) undefined else {},
    high_surrogate: ?u16 = null,

    fn enter() !RawSession {
        if (builtin.os.tag == .windows) {
            const win = struct {
                const ENABLE_PROCESSED_INPUT: u32 = 0x0001;
                const ENABLE_LINE_INPUT: u32 = 0x0002;
                const ENABLE_ECHO_INPUT: u32 = 0x0004;
                const ENABLE_VIRTUAL_TERMINAL_INPUT: u32 = 0x0200;

                extern "kernel32" fn GetConsoleMode(
                    hConsoleHandle: std.os.windows.HANDLE,
                    lpMode: *u32,
                ) callconv(.winapi) i32;
                extern "kernel32" fn SetConsoleMode(
                    hConsoleHandle: std.os.windows.HANDLE,
                    dwMode: u32,
                ) callconv(.winapi) i32;
            };

            const h = Io.File.stdin().handle;
            var orig: u32 = 0;
            if (win.GetConsoleMode(h, &orig) == 0) {
                return error.NotATerminal;
            }
            const raw_mode = orig & ~(win.ENABLE_PROCESSED_INPUT |
                win.ENABLE_LINE_INPUT |
                win.ENABLE_ECHO_INPUT |
                win.ENABLE_VIRTUAL_TERMINAL_INPUT);
            if (win.SetConsoleMode(h, raw_mode) == 0) {
                return error.NotATerminal;
            }
            return .{ .saved_win_mode = orig };
        } else {
            const fd = Io.File.stdin().handle;
            const orig = try std.posix.tcgetattr(fd);
            var raw = orig;
            raw.lflag.ICANON = false;
            raw.lflag.ECHO = false;
            raw.lflag.ISIG = false;
            raw.iflag.IXON = false;
            raw.iflag.ICRNL = false;
            raw.cc[@intFromEnum(std.posix.V.MIN)] = 1;
            raw.cc[@intFromEnum(std.posix.V.TIME)] = 0;
            try std.posix.tcsetattr(fd, .NOW, raw);
            return .{ .saved_termios = orig };
        }
    }

    fn leave(self: *RawSession) void {
        if (builtin.os.tag == .windows) {
            const win = struct {
                extern "kernel32" fn SetConsoleMode(
                    hConsoleHandle: std.os.windows.HANDLE,
                    dwMode: u32,
                ) callconv(.winapi) i32;
            };
            _ = win.SetConsoleMode(Io.File.stdin().handle, self.saved_win_mode);
        } else {
            std.posix.tcsetattr(Io.File.stdin().handle, .NOW, self.saved_termios) catch {};
        }
    }

    fn readKey(self: *RawSession) !Key {
        if (builtin.os.tag == .windows) {
            const win = struct {
                const KEY_EVENT: u16 = 0x0001;
                const LEFT_CTRL_PRESSED: u32 = 0x0008;
                const RIGHT_CTRL_PRESSED: u32 = 0x0004;

                const VK_BACK: u16 = 0x08;
                const VK_TAB: u16 = 0x09;
                const VK_RETURN: u16 = 0x0D;
                const VK_ESCAPE: u16 = 0x1B;
                const VK_SPACE: u16 = 0x20;
                const VK_END: u16 = 0x23;
                const VK_HOME: u16 = 0x24;
                const VK_LEFT: u16 = 0x25;
                const VK_UP: u16 = 0x26;
                const VK_RIGHT: u16 = 0x27;
                const VK_DOWN: u16 = 0x28;
                const VK_DELETE: u16 = 0x2E;

                const KEY_EVENT_RECORD = extern struct {
                    bKeyDown: i32,
                    wRepeatCount: u16,
                    wVirtualKeyCode: u16,
                    wVirtualScanCode: u16,
                    UnicodeChar: u16,
                    dwControlKeyState: u32,
                };

                const INPUT_RECORD = extern struct {
                    EventType: u16,
                    _pad: u16 = 0,
                    KeyEvent: KEY_EVENT_RECORD,
                };

                comptime {
                    std.debug.assert(@sizeOf(KEY_EVENT_RECORD) == 16);
                    std.debug.assert(@sizeOf(INPUT_RECORD) == 20);
                    std.debug.assert(@offsetOf(INPUT_RECORD, "KeyEvent") == 4);
                }

                extern "kernel32" fn ReadConsoleInputW(
                    hConsoleInput: std.os.windows.HANDLE,
                    lpBuffer: [*]INPUT_RECORD,
                    nLength: u32,
                    lpNumberOfEventsRead: *u32,
                ) callconv(.winapi) i32;
            };

            const h = Io.File.stdin().handle;
            while (true) {
                var rec: [1]win.INPUT_RECORD = undefined;
                var count: u32 = 0;
                if (win.ReadConsoleInputW(h, &rec, 1, &count) == 0) {
                    return error.InputFailed;
                }
                if (count == 0 or rec[0].EventType != win.KEY_EVENT) {
                    continue;
                }
                const kev = rec[0].KeyEvent;
                if (kev.bKeyDown == 0) {
                    continue;
                }

                const ctrl_held = (kev.dwControlKeyState & (win.LEFT_CTRL_PRESSED | win.RIGHT_CTRL_PRESSED)) != 0;
                if (kev.UnicodeChar == 3 or (ctrl_held and kev.wVirtualKeyCode == 'C')) {
                    return .ctrl_c;
                }
                if (kev.UnicodeChar == 4) {
                    return .ctrl_c;
                }
                if (kev.UnicodeChar == 21 or (ctrl_held and kev.wVirtualKeyCode == 'U')) {
                    return .ctrl_u;
                }

                switch (kev.wVirtualKeyCode) {
                    win.VK_UP => return .up,
                    win.VK_DOWN => return .down,
                    win.VK_LEFT => return .left,
                    win.VK_RIGHT => return .right,
                    win.VK_HOME => return .home,
                    win.VK_END => return .end,
                    win.VK_RETURN => return .enter,
                    win.VK_ESCAPE => return .escape,
                    win.VK_TAB => return .tab,
                    win.VK_BACK => return .backspace,
                    win.VK_DELETE => return .delete,
                    else => {},
                }

                const uc = kev.UnicodeChar;
                if (uc == 0) {
                    continue;
                }
                if (uc == ' ' and kev.wVirtualKeyCode == win.VK_SPACE) {
                    return .space;
                }
                if (uc >= 0xD800 and uc <= 0xDBFF) {
                    self.high_surrogate = uc;
                    continue;
                }
                if (uc >= 0xDC00 and uc <= 0xDFFF) {
                    if (self.high_surrogate) |hi| {
                        self.high_surrogate = null;
                        const cp: u21 = 0x10000 +
                            (@as(u21, hi - 0xD800) << 10) +
                            @as(u21, uc - 0xDC00);
                        return .{ .char = cp };
                    }
                    continue;
                }
                self.high_surrogate = null;
                if (uc >= 0x20) {
                    return .{ .char = @intCast(uc) };
                }
            }
        } else {
            const fd = Io.File.stdin().handle;
            var buf: [16]u8 = undefined;
            const n = try std.posix.read(fd, &buf);
            if (n == 0) {
                return error.EndOfInput;
            }
            const b0 = buf[0];
            if (b0 == 3 or b0 == 4) {
                return .ctrl_c;
            }
            if (b0 == 21) {
                return .ctrl_u;
            }
            if (b0 == '\r' or b0 == '\n') {
                return .enter;
            }
            if (b0 == '\t') {
                return .tab;
            }
            if (b0 == 0x7F or b0 == 0x08) {
                return .backspace;
            }
            if (b0 == ' ') {
                return .space;
            }
            if (b0 == 0x1B) {
                if (n > 1) {
                    return parseEscapeSequence(buf[0..n]);
                }
                // Brief non-blocking poll (100ms) in case SSH split an escape sequence
                var poll_term = self.saved_termios;
                poll_term.lflag.ICANON = false;
                poll_term.lflag.ECHO = false;
                poll_term.lflag.ISIG = false;
                poll_term.iflag.IXON = false;
                poll_term.iflag.ICRNL = false;
                poll_term.cc[@intFromEnum(std.posix.V.MIN)] = 0;
                poll_term.cc[@intFromEnum(std.posix.V.TIME)] = 1;
                std.posix.tcsetattr(fd, .NOW, poll_term) catch return .escape;
                defer {
                    poll_term.cc[@intFromEnum(std.posix.V.MIN)] = 1;
                    poll_term.cc[@intFromEnum(std.posix.V.TIME)] = 0;
                    std.posix.tcsetattr(fd, .NOW, poll_term) catch {};
                }
                const extra = std.posix.read(fd, buf[1..]) catch 0;
                return parseEscapeSequence(buf[0 .. 1 + extra]);
            }

            const seq_len = std.unicode.utf8ByteSequenceLength(b0) catch return .{ .char = b0 };
            if (n >= seq_len) {
                const cp = std.unicode.utf8Decode(buf[0..seq_len]) catch return .{ .char = b0 };
                return .{ .char = cp };
            }
            var total = n;
            while (total < seq_len) {
                const more = try std.posix.read(fd, buf[total..seq_len]);
                if (more == 0) {
                    break;
                }
                total += more;
            }
            if (total == seq_len) {
                const cp = std.unicode.utf8Decode(buf[0..seq_len]) catch return .{ .char = b0 };
                return .{ .char = cp };
            }
            return .{ .char = b0 };
        }
    }
};

pub const Tui = struct {
    io: Io,
    style: Style,
    interactive: bool,
    live_output: bool,
    has_printed_intro: bool = false,
    buf: [4096]u8 = undefined,
    stream_reader: ?Io.File.Reader = null,
    is_win_console: bool = false,

    pub fn init(io: Io, environ_map: *const std.process.Environ.Map) Tui {
        const style = Style.init(io, environ_map);
        const stdin_tty = Io.File.stdin().isTty(io) catch false;
        const stdout_tty = Io.File.stdout().isTty(io) catch false;

        var is_win_con = false;
        if (builtin.os.tag == .windows) {
            const win = struct {
                extern "kernel32" fn GetConsoleMode(
                    hConsoleHandle: std.os.windows.HANDLE,
                    lpMode: *u32,
                ) callconv(.winapi) i32;
            };
            var mode: u32 = 0;
            if (win.GetConsoleMode(Io.File.stdin().handle, &mode) != 0) {
                is_win_con = true;
            }
        }

        var ansi_capable = stdout_tty;
        if (stdout_tty) {
            ansi_capable = Io.File.stdout().supportsAnsiEscapeCodes(io) catch false;
        }
        if (environ_map.get("TERM")) |term| {
            if (std.ascii.eqlIgnoreCase(term, "dumb")) {
                ansi_capable = false;
            }
        }

        return .{
            .io = io,
            .style = style,
            .interactive = stdin_tty and stdout_tty and ansi_capable,
            .live_output = stdout_tty and ansi_capable,
            .is_win_console = is_win_con,
        };
    }

    pub fn readLineAlloc(self: *Tui, arena: Allocator) ![]const u8 {
        if (builtin.os.tag == .windows and self.is_win_console) {
            const win = struct {
                extern "kernel32" fn ReadConsoleW(
                    hConsoleInput: std.os.windows.HANDLE,
                    lpBuffer: [*]u16,
                    nNumberOfCharsToRead: u32,
                    lpNumberOfCharsRead: *u32,
                    pInputControl: ?*anyopaque,
                ) callconv(.winapi) i32;
            };

            var line_utf8: std.ArrayList(u8) = .empty;
            var wbuf: [1024]u16 = undefined;
            while (true) {
                var chars_read: u32 = 0;
                if (win.ReadConsoleW(
                    Io.File.stdin().handle,
                    &wbuf,
                    @intCast(wbuf.len),
                    &chars_read,
                    null,
                ) == 0) {
                    return error.InputFailed;
                }
                if (chars_read == 0) {
                    return error.EndOfInput;
                }
                const slice_w = wbuf[0..chars_read];
                var end_w = slice_w.len;
                var saw_newline = false;
                for (slice_w, 0..) |wc, idx| {
                    if (wc == '\n') {
                        end_w = idx;
                        saw_newline = true;
                        break;
                    }
                }
                if (end_w > 0 and slice_w[end_w - 1] == '\r') {
                    end_w -= 1;
                }
                if (end_w > 0) {
                    const chunk_utf8 = try std.unicode.utf16LeToUtf8Alloc(arena, slice_w[0..end_w]);
                    try line_utf8.appendSlice(arena, chunk_utf8);
                }
                if (saw_newline) {
                    break;
                }
            }
            return std.mem.trim(u8, line_utf8.items, " \t\r\n");
        }

        if (self.stream_reader == null) {
            self.stream_reader = Io.File.stdin().readerStreaming(self.io, &self.buf);
        }
        const r = &self.stream_reader.?.interface;
        var line: std.ArrayList(u8) = .empty;
        var got_any = false;
        while (true) {
            const b = r.takeByte() catch |err| switch (err) {
                error.EndOfStream => {
                    if (!got_any) {
                        return error.EndOfInput;
                    }
                    break;
                },
                else => return self.stream_reader.?.err orelse error.InputFailed,
            };
            got_any = true;
            if (b == '\n') {
                break;
            }
            if (b != '\r') {
                try line.append(arena, b);
            }
        }
        var raw_line: []const u8 = line.items;
        if (std.mem.startsWith(u8, raw_line, "\xEF\xBB\xBF")) {
            raw_line = raw_line[3..];
        }
        return std.mem.trim(u8, raw_line, " \t");
    }

    pub fn intro(self: *Tui, out: *Io.Writer, app_name: []const u8, version: []const u8) !void {
        if (self.has_printed_intro) {
            return;
        }
        self.has_printed_intro = true;
        const s = self.style;
        if (s.color) {
            try out.print(
                "\n{s}{s}{s}  {s} {s} {s} {s}v{s}{s}\n{s}{s}{s}\n",
                .{
                    s.dim(),
                    s.barTop(),
                    s.reset(),
                    s.badgeCyan(),
                    app_name,
                    s.reset(),
                    s.dim(),
                    version,
                    s.reset(),
                    s.dim(),
                    s.bar(),
                    s.reset(),
                },
            );
        } else {
            try out.print("{s}  {s} v{s}\n{s}\n", .{ s.barTop(), app_name, version, s.bar() });
        }
        try out.flush();
    }

    pub fn outro(self: *const Tui, out: *Io.Writer, message: []const u8) !void {
        const s = self.style;
        try out.print(
            "{s}{s}{s}  {s}{s}{s}\n\n",
            .{ s.dim(), s.barBottom(), s.reset(), s.boldGreen(), message, s.reset() },
        );
        try out.flush();
    }

    pub fn cancelOutro(self: *const Tui, out: *Io.Writer, message: []const u8) !void {
        const s = self.style;
        try out.print(
            "{s}{s}{s}  {s}{s}{s}\n",
            .{ s.dim(), s.barBottom(), s.reset(), s.yellow(), message, s.reset() },
        );
        try out.flush();
    }

    pub fn logStep(self: *const Tui, out: *Io.Writer, message: []const u8) !void {
        const s = self.style;
        try out.print(
            "{s}{s}{s}  {s}\n",
            .{ s.cyan(), s.stepActive(), s.reset(), message },
        );
        try out.flush();
    }

    pub fn logDone(self: *const Tui, out: *Io.Writer, message: []const u8) !void {
        const s = self.style;
        try out.print(
            "{s}{s}{s}  {s}\n",
            .{ s.green(), s.check(), s.reset(), message },
        );
        try out.flush();
    }

    pub fn logWarn(self: *const Tui, out: *Io.Writer, message: []const u8) !void {
        const s = self.style;
        try out.print(
            "{s}{s}{s}  {s}{s}{s}\n",
            .{ s.yellow(), s.stepWarn(), s.reset(), s.yellow(), message, s.reset() },
        );
        try out.flush();
    }

    fn writeFrame(out: *Io.Writer, prev_newlines: usize, frame: []const u8) !usize {
        if (prev_newlines > 0) {
            try out.print("\r\x1b[{d}A", .{prev_newlines});
        } else {
            try out.writeByte('\r');
        }
        try out.writeAll("\x1b[?7l");
        try out.writeAll(frame);
        try out.writeAll("\x1b[J\x1b[?7h");
        try out.flush();

        var count: usize = 0;
        for (frame) |b| {
            if (b == '\n') {
                count += 1;
            }
        }
        return count;
    }

    fn appendCompletedFrame(
        arena: Allocator,
        buf: *std.ArrayList(u8),
        s: Style,
        message: []const u8,
        summary_value: []const u8,
    ) !void {
        const line1 = try std.fmt.allocPrint(
            arena,
            "{s}{s}{s}  {s}{s}{s}\x1b[K\n",
            .{ s.green(), s.stepDone(), s.reset(), s.bold(), message, s.reset() },
        );
        const line2 = try std.fmt.allocPrint(
            arena,
            "{s}{s}{s}  {s}{s}{s}\x1b[K\n",
            .{ s.dim(), s.bar(), s.reset(), s.dim(), summary_value, s.reset() },
        );
        const line3 = try std.fmt.allocPrint(
            arena,
            "{s}{s}{s}\x1b[K\n",
            .{ s.dim(), s.bar(), s.reset() },
        );
        try buf.appendSlice(arena, line1);
        try buf.appendSlice(arena, line2);
        try buf.appendSlice(arena, line3);
    }

    fn appendCancelledFrame(
        arena: Allocator,
        buf: *std.ArrayList(u8),
        s: Style,
        message: []const u8,
    ) !void {
        const line1 = try std.fmt.allocPrint(
            arena,
            "{s}{s}{s}  {s}{s}{s}\x1b[K\n",
            .{ s.red(), s.stepCancel(), s.reset(), s.bold(), message, s.reset() },
        );
        const line2 = try std.fmt.allocPrint(
            arena,
            "{s}{s}{s}  {s}Cancelled{s}\x1b[K\n",
            .{ s.dim(), s.bar(), s.reset(), s.dim(), s.reset() },
        );
        try buf.appendSlice(arena, line1);
        try buf.appendSlice(arena, line2);
    }

    pub fn multiSelect(self: *Tui, arena: Allocator, out: *Io.Writer, cfg: MultiSelectConfig) ![]usize {
        if (cfg.items.len == 0) {
            return &.{};
        }

        if (!self.interactive) {
            return self.fallbackMultiSelect(arena, out, cfg);
        }

        const selected = try arena.alloc(bool, cfg.items.len);
        for (cfg.items, 0..) |item, i| {
            selected[i] = item.selected;
        }

        var cursor: usize = 0;
        var err_hint: ?[]const u8 = null;
        var prev_lines: usize = 0;
        var frame: std.ArrayList(u8) = .empty;
        const s = self.style;

        var raw = RawSession.enter() catch {
            return self.fallbackMultiSelect(arena, out, cfg);
        };
        defer raw.leave();

        try out.writeAll("\x1b[?25l");
        defer {
            out.writeAll("\x1b[?25h\x1b[?7h") catch {};
            out.flush() catch {};
        }

        var max_label_len: usize = 0;
        for (cfg.items) |it| {
            if (it.label.len > max_label_len) {
                max_label_len = it.label.len;
            }
        }

        const max_visible: usize = 10;

        while (true) {
            frame.clearRetainingCapacity();

            try frame.appendSlice(
                arena,
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s}{s}  {s}{s}{s}\x1b[K\n",
                    .{ s.cyan(), s.stepActive(), s.reset(), s.bold(), cfg.message, s.reset() },
                ),
            );
            try frame.appendSlice(
                arena,
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s}  ↑/↓ move {s} space toggle {s} a all {s} enter confirm{s}\x1b[K\n",
                    .{ s.dim(), s.bar(), s.dot(), s.dot(), s.dot(), s.reset() },
                ),
            );

            var start_idx: usize = 0;
            var end_idx: usize = cfg.items.len;
            if (cfg.items.len > max_visible) {
                const half = max_visible / 2;
                if (cursor > half) {
                    start_idx = @min(cursor - half, cfg.items.len - max_visible);
                }
                end_idx = start_idx + max_visible;
            }

            if (start_idx > 0) {
                try frame.appendSlice(
                    arena,
                    try std.fmt.allocPrint(
                        arena,
                        "{s}{s}    ↑ {d} more above{s}\x1b[K\n",
                        .{ s.cyan(), s.bar(), start_idx, s.reset() },
                    ),
                );
            }

            for (start_idx..end_idx) |idx| {
                const item = cfg.items[idx];
                const is_cur = (idx == cursor);
                const is_sel = selected[idx];

                const ptr_str = if (is_cur)
                    try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ s.boldCyan(), s.pointer(), s.reset() })
                else
                    " ";

                const box_str = if (is_sel)
                    try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ s.boldGreen(), s.checkOn(), s.reset() })
                else
                    try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ s.dim(), s.checkOff(), s.reset() });

                const label_style = if (is_cur) s.bold() else if (is_sel) "" else s.dim();
                const pad_count = if (max_label_len > item.label.len) max_label_len - item.label.len else 0;
                const pad_spaces = try arena.alloc(u8, pad_count);
                @memset(pad_spaces, ' ');
                const hint_part = if (item.hint.len > 0)
                    try std.fmt.allocPrint(arena, "{s}  {s}{s}{s}", .{ pad_spaces, s.dim(), item.hint, s.reset() })
                else
                    "";

                try frame.appendSlice(
                    arena,
                    try std.fmt.allocPrint(
                        arena,
                        "{s}{s}{s}  {s} {s} {s}{s}{s}{s}\x1b[K\n",
                        .{
                            s.cyan(),
                            s.bar(),
                            s.reset(),
                            ptr_str,
                            box_str,
                            label_style,
                            item.label,
                            s.reset(),
                            hint_part,
                        },
                    ),
                );
            }

            if (end_idx < cfg.items.len) {
                try frame.appendSlice(
                    arena,
                    try std.fmt.allocPrint(
                        arena,
                        "{s}{s}    ↓ {d} more below{s}\x1b[K\n",
                        .{ s.cyan(), s.bar(), cfg.items.len - end_idx, s.reset() },
                    ),
                );
            }

            if (err_hint) |eh| {
                try frame.appendSlice(
                    arena,
                    try std.fmt.allocPrint(
                        arena,
                        "{s}{s}{s}  {s}{s}{s}\x1b[K\n",
                        .{ s.yellow(), s.barBottom(), s.reset(), s.yellow(), eh, s.reset() },
                    ),
                );
            } else {
                try frame.appendSlice(
                    arena,
                    try std.fmt.allocPrint(
                        arena,
                        "{s}{s}{s}\x1b[K\n",
                        .{ s.cyan(), s.barBottom(), s.reset() },
                    ),
                );
            }

            prev_lines = try writeFrame(out, prev_lines, frame.items);

            const key = try raw.readKey();
            err_hint = null;

            switch (key) {
                .up => {
                    if (cursor == 0) {
                        cursor = cfg.items.len - 1;
                    } else {
                        cursor -= 1;
                    }
                },
                .down => {
                    cursor = (cursor + 1) % cfg.items.len;
                },
                .home => {
                    cursor = 0;
                },
                .end => {
                    cursor = cfg.items.len - 1;
                },
                .space => {
                    selected[cursor] = !selected[cursor];
                },
                .enter => {
                    var result: std.ArrayList(usize) = .empty;
                    for (selected, 0..) |flag, idx| {
                        if (flag) {
                            try result.append(arena, idx);
                        }
                    }
                    if (cfg.required and result.items.len == 0) {
                        err_hint = "Select at least one option (Space to toggle, 'a' to select all)";
                        continue;
                    }

                    var sum_buf: std.ArrayList(u8) = .empty;
                    if (result.items.len == 0) {
                        try sum_buf.appendSlice(arena, "none");
                    } else {
                        for (result.items, 0..) |ridx, i| {
                            if (i > 0) {
                                try sum_buf.appendSlice(arena, ", ");
                            }
                            try sum_buf.appendSlice(arena, cfg.items[ridx].label);
                        }
                        try sum_buf.appendSlice(
                            arena,
                            try std.fmt.allocPrint(arena, " ({d} selected)", .{result.items.len}),
                        );
                    }

                    frame.clearRetainingCapacity();
                    try appendCompletedFrame(arena, &frame, s, cfg.message, sum_buf.items);
                    _ = try writeFrame(out, prev_lines, frame.items);
                    return result.toOwnedSlice(arena);
                },
                .escape, .ctrl_c => {
                    frame.clearRetainingCapacity();
                    try appendCancelledFrame(arena, &frame, s, cfg.message);
                    _ = try writeFrame(out, prev_lines, frame.items);
                    return error.Cancelled;
                },
                .char => |cp| {
                    if (cp == 'k' or cp == 'K') {
                        if (cursor == 0) {
                            cursor = cfg.items.len - 1;
                        } else {
                            cursor -= 1;
                        }
                    } else if (cp == 'j' or cp == 'J') {
                        cursor = (cursor + 1) % cfg.items.len;
                    } else if (cp == 'a' or cp == 'A') {
                        var all_on = true;
                        for (selected) |flag| {
                            if (!flag) {
                                all_on = false;
                                break;
                            }
                        }
                        @memset(selected, !all_on);
                    } else if (cp == 'i' or cp == 'I') {
                        for (selected) |*flag| {
                            flag.* = !flag.*;
                        }
                    } else if (cp >= '1' and cp <= '9') {
                        const target: usize = @intCast(cp - '1');
                        if (target < cfg.items.len) {
                            cursor = target;
                            selected[cursor] = !selected[cursor];
                        }
                    }
                },
                else => {},
            }
        }
    }

    pub fn select(self: *Tui, arena: Allocator, out: *Io.Writer, cfg: SelectConfig) !usize {
        if (cfg.items.len == 0) {
            return 0;
        }

        if (!self.interactive) {
            return self.fallbackSelect(arena, out, cfg);
        }

        var cursor: usize = if (cfg.initial_index < cfg.items.len) cfg.initial_index else 0;
        var prev_lines: usize = 0;
        var frame: std.ArrayList(u8) = .empty;
        const s = self.style;

        var raw = RawSession.enter() catch {
            return self.fallbackSelect(arena, out, cfg);
        };
        defer raw.leave();

        try out.writeAll("\x1b[?25l");
        defer {
            out.writeAll("\x1b[?25h\x1b[?7h") catch {};
            out.flush() catch {};
        }

        var max_label_len: usize = 0;
        for (cfg.items) |it| {
            if (it.label.len > max_label_len) {
                max_label_len = it.label.len;
            }
        }

        const max_visible: usize = 10;

        while (true) {
            frame.clearRetainingCapacity();

            try frame.appendSlice(
                arena,
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s}{s}  {s}{s}{s}\x1b[K\n",
                    .{ s.cyan(), s.stepActive(), s.reset(), s.bold(), cfg.message, s.reset() },
                ),
            );
            try frame.appendSlice(
                arena,
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s}  ↑/↓ move {s} enter confirm{s}\x1b[K\n",
                    .{ s.dim(), s.bar(), s.dot(), s.reset() },
                ),
            );

            var start_idx: usize = 0;
            var end_idx: usize = cfg.items.len;
            if (cfg.items.len > max_visible) {
                const half = max_visible / 2;
                if (cursor > half) {
                    start_idx = @min(cursor - half, cfg.items.len - max_visible);
                }
                end_idx = start_idx + max_visible;
            }

            if (start_idx > 0) {
                try frame.appendSlice(
                    arena,
                    try std.fmt.allocPrint(
                        arena,
                        "{s}{s}    ↑ {d} more above{s}\x1b[K\n",
                        .{ s.cyan(), s.bar(), start_idx, s.reset() },
                    ),
                );
            }

            for (start_idx..end_idx) |idx| {
                const item = cfg.items[idx];
                const is_cur = (idx == cursor);

                const ptr_str = if (is_cur)
                    try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ s.boldCyan(), s.pointer(), s.reset() })
                else
                    " ";

                const rad_str = if (is_cur)
                    try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ s.boldGreen(), s.radioOn(), s.reset() })
                else
                    try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ s.dim(), s.radioOff(), s.reset() });

                const label_style = if (is_cur) s.bold() else s.dim();
                const pad_count = if (max_label_len > item.label.len) max_label_len - item.label.len else 0;
                const pad_spaces = try arena.alloc(u8, pad_count);
                @memset(pad_spaces, ' ');
                const hint_part = if (item.hint.len > 0)
                    try std.fmt.allocPrint(arena, "{s}  {s}{s}{s}", .{ pad_spaces, s.dim(), item.hint, s.reset() })
                else
                    "";

                try frame.appendSlice(
                    arena,
                    try std.fmt.allocPrint(
                        arena,
                        "{s}{s}{s}  {s} {s} {s}{s}{s}{s}\x1b[K\n",
                        .{
                            s.cyan(),
                            s.bar(),
                            s.reset(),
                            ptr_str,
                            rad_str,
                            label_style,
                            item.label,
                            s.reset(),
                            hint_part,
                        },
                    ),
                );

                if (is_cur and item.description.len > 0) {
                    try frame.appendSlice(
                        arena,
                        try std.fmt.allocPrint(
                            arena,
                            "{s}{s}{s}        {s}{s}{s}\x1b[K\n",
                            .{ s.cyan(), s.bar(), s.reset(), s.dim(), item.description, s.reset() },
                        ),
                    );
                }
            }

            if (end_idx < cfg.items.len) {
                try frame.appendSlice(
                    arena,
                    try std.fmt.allocPrint(
                        arena,
                        "{s}{s}    ↓ {d} more below{s}\x1b[K\n",
                        .{ s.cyan(), s.bar(), cfg.items.len - end_idx, s.reset() },
                    ),
                );
            }

            try frame.appendSlice(
                arena,
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s}{s}\x1b[K\n",
                    .{ s.cyan(), s.barBottom(), s.reset() },
                ),
            );

            prev_lines = try writeFrame(out, prev_lines, frame.items);

            const key = try raw.readKey();
            switch (key) {
                .up => {
                    if (cursor == 0) {
                        cursor = cfg.items.len - 1;
                    } else {
                        cursor -= 1;
                    }
                },
                .down => {
                    cursor = (cursor + 1) % cfg.items.len;
                },
                .home => {
                    cursor = 0;
                },
                .end => {
                    cursor = cfg.items.len - 1;
                },
                .enter, .space => {
                    frame.clearRetainingCapacity();
                    try appendCompletedFrame(arena, &frame, s, cfg.message, cfg.items[cursor].label);
                    _ = try writeFrame(out, prev_lines, frame.items);
                    return cursor;
                },
                .escape, .ctrl_c => {
                    frame.clearRetainingCapacity();
                    try appendCancelledFrame(arena, &frame, s, cfg.message);
                    _ = try writeFrame(out, prev_lines, frame.items);
                    return error.Cancelled;
                },
                .char => |cp| {
                    if (cp == 'k' or cp == 'K') {
                        if (cursor == 0) {
                            cursor = cfg.items.len - 1;
                        } else {
                            cursor -= 1;
                        }
                    } else if (cp == 'j' or cp == 'J') {
                        cursor = (cursor + 1) % cfg.items.len;
                    } else if (cp >= '1' and cp <= '9') {
                        const target: usize = @intCast(cp - '1');
                        if (target < cfg.items.len) {
                            cursor = target;
                        }
                    }
                },
                else => {},
            }
        }
    }

    pub fn confirm(self: *Tui, arena: Allocator, out: *Io.Writer, cfg: ConfirmConfig) !bool {
        if (!self.interactive) {
            return self.fallbackConfirm(arena, out, cfg);
        }

        var value = cfg.initial_value;
        var prev_lines: usize = 0;
        var frame: std.ArrayList(u8) = .empty;
        const s = self.style;

        var raw = RawSession.enter() catch {
            return self.fallbackConfirm(arena, out, cfg);
        };
        defer raw.leave();

        try out.writeAll("\x1b[?25l");
        defer {
            out.writeAll("\x1b[?25h\x1b[?7h") catch {};
            out.flush() catch {};
        }

        while (true) {
            frame.clearRetainingCapacity();

            try frame.appendSlice(
                arena,
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s}{s}  {s}{s}{s}\x1b[K\n",
                    .{ s.cyan(), s.stepActive(), s.reset(), s.bold(), cfg.message, s.reset() },
                ),
            );

            const yes_part = if (value)
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s}{s} {s}{s}{s}",
                    .{ s.boldGreen(), s.radioOn(), s.reset(), s.bold(), cfg.yes_label, s.reset() },
                )
            else
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s} {s}{s}",
                    .{ s.dim(), s.radioOff(), cfg.yes_label, s.reset() },
                );

            const no_part = if (!value)
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s}{s} {s}{s}{s}",
                    .{ s.boldGreen(), s.radioOn(), s.reset(), s.bold(), cfg.no_label, s.reset() },
                )
            else
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s} {s}{s}",
                    .{ s.dim(), s.radioOff(), cfg.no_label, s.reset() },
                );

            try frame.appendSlice(
                arena,
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s}{s}  {s}   {s}   {s}(←/→ toggle {s} enter confirm){s}\x1b[K\n",
                    .{ s.cyan(), s.bar(), s.reset(), yes_part, no_part, s.dim(), s.dot(), s.reset() },
                ),
            );
            try frame.appendSlice(
                arena,
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s}{s}\x1b[K\n",
                    .{ s.cyan(), s.barBottom(), s.reset() },
                ),
            );

            prev_lines = try writeFrame(out, prev_lines, frame.items);

            const key = try raw.readKey();
            switch (key) {
                .left, .right, .up, .down, .space, .tab => {
                    value = !value;
                },
                .enter => {
                    frame.clearRetainingCapacity();
                    try appendCompletedFrame(
                        arena,
                        &frame,
                        s,
                        cfg.message,
                        if (value) cfg.yes_label else cfg.no_label,
                    );
                    _ = try writeFrame(out, prev_lines, frame.items);
                    return value;
                },
                .escape, .ctrl_c => {
                    frame.clearRetainingCapacity();
                    try appendCancelledFrame(arena, &frame, s, cfg.message);
                    _ = try writeFrame(out, prev_lines, frame.items);
                    return error.Cancelled;
                },
                .char => |cp| {
                    if (cp == 'y' or cp == 'Y' or cp == 0x0434 or cp == 0x0414) {
                        value = true;
                    } else if (cp == 'n' or cp == 'N' or cp == 0x043D or cp == 0x041D) {
                        value = false;
                    } else if (cp == 'h' or cp == 'l' or cp == 'H' or cp == 'L') {
                        value = !value;
                    }
                },
                else => {},
            }
        }
    }

    pub fn textInput(self: *Tui, arena: Allocator, out: *Io.Writer, cfg: TextInputConfig) ![]const u8 {
        if (!self.interactive) {
            return self.fallbackTextInput(arena, out, cfg);
        }

        var edit_buf: std.ArrayList(u8) = .empty;
        var has_edited = false;
        var prev_lines: usize = 0;
        var frame: std.ArrayList(u8) = .empty;
        const s = self.style;

        var raw = RawSession.enter() catch {
            return self.fallbackTextInput(arena, out, cfg);
        };
        defer raw.leave();

        try out.writeAll("\x1b[?25l");
        defer {
            out.writeAll("\x1b[?25h\x1b[?7h") catch {};
            out.flush() catch {};
        }

        while (true) {
            frame.clearRetainingCapacity();

            try frame.appendSlice(
                arena,
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s}{s}  {s}{s}{s}\x1b[K\n",
                    .{ s.cyan(), s.stepActive(), s.reset(), s.bold(), cfg.message, s.reset() },
                ),
            );

            if (!has_edited and cfg.default_value != null and cfg.default_value.?.len > 0) {
                const def = cfg.default_value.?;
                const first_len = std.unicode.utf8ByteSequenceLength(def[0]) catch 1;
                const head = def[0..@min(first_len, def.len)];
                const tail = if (def.len > first_len) def[first_len..] else "";

                try frame.appendSlice(
                    arena,
                    try std.fmt.allocPrint(
                        arena,
                        "{s}{s}  enter accept default {s} tab edit {s} type custom{s}\x1b[K\n",
                        .{ s.dim(), s.bar(), s.dot(), s.dot(), s.reset() },
                    ),
                );
                try frame.appendSlice(
                    arena,
                    try std.fmt.allocPrint(
                        arena,
                        "{s}{s}{s}  {s}{s}{s}{s}{s}{s}\x1b[K\n",
                        .{
                            s.cyan(),
                            s.bar(),
                            s.reset(),
                            s.inverse(),
                            head,
                            s.noInverse(),
                            s.dim(),
                            tail,
                            s.reset(),
                        },
                    ),
                );
            } else {
                try frame.appendSlice(
                    arena,
                    try std.fmt.allocPrint(
                        arena,
                        "{s}{s}  enter confirm {s} ctrl+u clear{s}\x1b[K\n",
                        .{ s.dim(), s.bar(), s.dot(), s.reset() },
                    ),
                );
                try frame.appendSlice(
                    arena,
                    try std.fmt.allocPrint(
                        arena,
                        "{s}{s}{s}  {s}{s} {s}{s}\x1b[K\n",
                        .{
                            s.cyan(),
                            s.bar(),
                            s.reset(),
                            edit_buf.items,
                            s.inverse(),
                            s.noInverse(),
                            s.reset(),
                        },
                    ),
                );
            }

            try frame.appendSlice(
                arena,
                try std.fmt.allocPrint(
                    arena,
                    "{s}{s}{s}\x1b[K\n",
                    .{ s.cyan(), s.barBottom(), s.reset() },
                ),
            );

            prev_lines = try writeFrame(out, prev_lines, frame.items);

            const key = try raw.readKey();
            switch (key) {
                .enter => {
                    const trimmed = std.mem.trim(u8, edit_buf.items, " \t\r\n");
                    const final_val = if (!has_edited or trimmed.len == 0)
                        (cfg.default_value orelse "")
                    else
                        try arena.dupe(u8, trimmed);

                    frame.clearRetainingCapacity();
                    try appendCompletedFrame(arena, &frame, s, cfg.message, final_val);
                    _ = try writeFrame(out, prev_lines, frame.items);
                    return final_val;
                },
                .tab, .right, .end => {
                    if (!has_edited) {
                        if (cfg.default_value) |def| {
                            try edit_buf.appendSlice(arena, def);
                        }
                        has_edited = true;
                    }
                },
                .backspace => {
                    if (!has_edited) {
                        if (cfg.default_value) |def| {
                            try edit_buf.appendSlice(arena, def);
                        }
                        has_edited = true;
                    }
                    popLastUtf8Codepoint(&edit_buf);
                    if (edit_buf.items.len == 0 and cfg.default_value != null) {
                        has_edited = false;
                    }
                },
                .ctrl_u => {
                    edit_buf.clearRetainingCapacity();
                    has_edited = false;
                },
                .escape, .ctrl_c => {
                    frame.clearRetainingCapacity();
                    try appendCancelledFrame(arena, &frame, s, cfg.message);
                    _ = try writeFrame(out, prev_lines, frame.items);
                    return error.Cancelled;
                },
                .space => {
                    if (!has_edited) {
                        edit_buf.clearRetainingCapacity();
                        has_edited = true;
                    }
                    try edit_buf.append(arena, ' ');
                },
                .char => |cp| {
                    if (cp >= 0x20 and cp != 0x7F) {
                        if (!has_edited) {
                            edit_buf.clearRetainingCapacity();
                            has_edited = true;
                        }
                        var enc: [4]u8 = undefined;
                        if (std.unicode.utf8Encode(cp, &enc)) |enc_len| {
                            try edit_buf.appendSlice(arena, enc[0..enc_len]);
                        } else |_| {}
                    }
                },
                else => {},
            }
        }
    }

    fn popLastUtf8Codepoint(buf: *std.ArrayList(u8)) void {
        while (buf.items.len > 0 and (buf.items[buf.items.len - 1] & 0xC0) == 0x80) {
            _ = buf.pop();
        }
        if (buf.items.len > 0) {
            _ = buf.pop();
        }
    }

    fn fallbackTextInput(self: *Tui, arena: Allocator, out: *Io.Writer, cfg: TextInputConfig) ![]const u8 {
        if (cfg.default_value) |def| {
            try out.print("{s} [{s}]: ", .{ cfg.message, def });
        } else {
            try out.print("{s}: ", .{cfg.message});
        }
        try out.flush();

        const ans = try self.readLineAlloc(arena);
        if (ans.len == 0 and cfg.default_value != null) {
            return cfg.default_value.?;
        }
        return ans;
    }

    fn fallbackConfirm(self: *Tui, arena: Allocator, out: *Io.Writer, cfg: ConfirmConfig) !bool {
        const hint = if (cfg.initial_value) "Y/n" else "y/N";
        try out.print("{s} [{s}]: ", .{ cfg.message, hint });
        try out.flush();

        const ans = try self.readLineAlloc(arena);
        if (ans.len == 0) {
            return cfg.initial_value;
        }
        return std.ascii.eqlIgnoreCase(ans, "y") or
            std.ascii.eqlIgnoreCase(ans, "yes") or
            std.mem.eql(u8, ans, "д") or
            std.mem.eql(u8, ans, "да") or
            std.mem.eql(u8, ans, "Д") or
            std.mem.eql(u8, ans, "Да");
    }

    fn fallbackSelect(self: *Tui, arena: Allocator, out: *Io.Writer, cfg: SelectConfig) !usize {
        for (cfg.items, 0..) |item, idx| {
            if (item.hint.len > 0) {
                try out.print("  [{d}] {s} ({s})\n", .{ idx + 1, item.label, item.hint });
            } else {
                try out.print("  [{d}] {s}\n", .{ idx + 1, item.label });
            }
        }
        var def_buf: [16]u8 = undefined;
        const def_str = try std.fmt.bufPrint(&def_buf, "{d}", .{cfg.initial_index + 1});
        while (true) {
            const raw = try self.fallbackTextInput(arena, out, .{
                .message = cfg.message,
                .default_value = def_str,
            });
            if (std.fmt.parseInt(usize, raw, 10)) |num| {
                if (num >= 1 and num <= cfg.items.len) {
                    return num - 1;
                }
            } else |_| {}
            try out.print("Enter a number between 1 and {d}.\n", .{cfg.items.len});
        }
    }

    fn fallbackMultiSelect(self: *Tui, arena: Allocator, out: *Io.Writer, cfg: MultiSelectConfig) ![]usize {
        for (cfg.items, 0..) |item, idx| {
            const mark = if (item.selected) "x" else " ";
            if (item.hint.len > 0) {
                try out.print("  [{d}] [{s}] {s:<32} {s}\n", .{ idx + 1, mark, item.label, item.hint });
            } else {
                try out.print("  [{d}] [{s}] {s}\n", .{ idx + 1, mark, item.label });
            }
        }
        while (true) {
            const raw = try self.fallbackTextInput(arena, out, .{
                .message = cfg.message,
                .default_value = "all",
            });
            if (parseSelectionIndicesAlloc(arena, raw, cfg.items.len)) |indices| {
                return indices;
            } else |_| {
                try out.print(
                    "Enter 'all', numbers/ranges (e.g. '1,2,5' or '1-3'), or exclusions (e.g. '-4') within 1..{d}.\n",
                    .{cfg.items.len},
                );
            }
        }
    }
};

test "parseEscapeSequence decodes VT arrow, home, end, delete, and bare escape" {
    try std.testing.expectEqual(Key.escape, parseEscapeSequence("\x1b"));
    try std.testing.expectEqual(Key.up, parseEscapeSequence("\x1b[A"));
    try std.testing.expectEqual(Key.down, parseEscapeSequence("\x1b[B"));
    try std.testing.expectEqual(Key.right, parseEscapeSequence("\x1b[C"));
    try std.testing.expectEqual(Key.left, parseEscapeSequence("\x1b[D"));
    try std.testing.expectEqual(Key.up, parseEscapeSequence("\x1bOA"));
    try std.testing.expectEqual(Key.home, parseEscapeSequence("\x1b[H"));
    try std.testing.expectEqual(Key.end, parseEscapeSequence("\x1b[F"));
    try std.testing.expectEqual(Key.delete, parseEscapeSequence("\x1b[3~"));
}

test "parseSelectionIndicesAlloc supports all, ranges, lists, and exclusions" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const def_all = try parseSelectionIndicesAlloc(arena, "", 5);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1, 2, 3, 4 }, def_all);

    const explicit_all = try parseSelectionIndicesAlloc(arena, "all", 4);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1, 2, 3 }, explicit_all);

    const ranges = try parseSelectionIndicesAlloc(arena, "1-3, 5", 5);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1, 2, 4 }, ranges);

    const excluded = try parseSelectionIndicesAlloc(arena, "-3, -4", 5);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1, 4 }, excluded);
}

test "ProgressLine renders percentage, counts, size, and hint in live TTY mode" {
    var out_buf: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out_buf.deinit();

    const style: Style = .{ .color = true, .unicode = true };
    var prog = ProgressLine.init(std.testing.io, &out_buf.writer, style, true, "[1/5] Cursor");
    prog.update(50, 100, 10 * 1024 * 1024, "openai.chatgpt", true);
    prog.finish("[1/5] Cursor — backed up 10.0 MB");

    const rendered = out_buf.written();
    try std.testing.expect(std.mem.indexOf(u8, rendered, "50%") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "50/100") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "10.0 MB") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "openai.chatgpt") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "✔") != null);
}
