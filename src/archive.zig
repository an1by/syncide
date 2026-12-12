const std = @import("std");
const builtin = @import("builtin");
const paths = @import("paths.zig");
const tui = @import("tui.zig");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;
const File = std.Io.File;
const Io = std.Io;
const flate = std.compress.flate;
const zip = std.zip;

pub fn makeTimestampSlugAlloc(arena: Allocator, io: Io) ![]const u8 {
    const ts = Io.Clock.real.now(io);
    const secs_signed = @divFloor(ts.nanoseconds, std.time.ns_per_s);
    const epoch_secs: u64 = if (secs_signed > 0) @intCast(secs_signed) else 0;
    const es = std.time.epoch.EpochSeconds{ .secs = epoch_secs };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();

    return std.fmt.allocPrint(
        arena,
        "{d:0>4}{d:0>2}{d:0>2}-{d:0>2}{d:0>2}{d:0>2}",
        .{
            yd.year,
            md.month.numeric(),
            md.day_index + 1,
            ds.getHoursIntoDay(),
            ds.getMinutesIntoHour(),
            ds.getSecondsIntoMinute(),
        },
    );
}

const CollectedFile = struct {
    abs_path: []const u8,
    zip_rel_path: []const u8,
};

fn collectFilesRecursive(
    arena: Allocator,
    io: Io,
    base_dir: []const u8,
    rel_target: []const u8,
    out: *std.ArrayList(CollectedFile),
) !void {
    const abs_curr = try Dir.path.join(arena, &.{ base_dir, rel_target });
    const st = Dir.cwd().statFile(io, abs_curr, .{ .follow_symlinks = false }) catch return;
    if (st.kind == .sym_link) {
        return;
    }
    if (st.kind == .file) {
        const normalized_rel = try arena.dupe(u8, rel_target);
        for (normalized_rel) |*c| {
            if (c.* == '\\') {
                c.* = '/';
            }
        }
        try out.append(arena, .{
            .abs_path = abs_curr,
            .zip_rel_path = normalized_rel,
        });
        return;
    }
    if (st.kind == .directory) {
        var dir = Dir.openDirAbsolute(io, abs_curr, .{ .iterate = true }) catch return;
        defer dir.close(io);

        var it = dir.iterate();
        while (try it.next(io)) |entry| {
            const child_rel = try std.fmt.allocPrint(arena, "{s}/{s}", .{ rel_target, entry.name });
            try collectFilesRecursive(arena, io, base_dir, child_rel, out);
        }
    }
}

const CentralEntryMeta = struct {
    name: []const u8,
    crc32: u32,
    compressed_size: u32,
    uncompressed_size: u32,
    method: zip.CompressionMethod,
    local_offset: u64,
};

fn deflateBytesAlloc(gpa: Allocator, raw: []const u8) ![]u8 {
    var out_alloc: std.Io.Writer.Allocating = .init(gpa);
    errdefer out_alloc.deinit();

    // Ensure backing writer buffer exceeds Compress.init assertion (> 8 bytes)
    try out_alloc.ensureUnusedCapacity(4096);

    const win_buf = try gpa.alloc(u8, flate.max_window_len);
    defer gpa.free(win_buf);

    var comp = try flate.Compress.init(&out_alloc.writer, win_buf, .raw, .default);
    try comp.writer.writeAll(raw);
    try comp.writer.flush();
    // Finish raw deflate block
    comp.finish() catch return error.CompressionFailed;

    return out_alloc.toOwnedSlice();
}

pub fn extractShortArchiveItem(raw_line: []const u8, out_buf: *[64]u8) []const u8 {
    var s = std.mem.trim(u8, raw_line, " \t\r\n");
    if (std.mem.startsWith(u8, s, "a ")) {
        s = std.mem.trimStart(u8, s[2..], " \t");
    } else if (std.mem.startsWith(u8, s, "adding: ")) {
        s = std.mem.trimStart(u8, s["adding: ".len..], " \t");
    }
    if (std.mem.indexOf(u8, s, " (")) |paren_idx| {
        s = s[0..paren_idx];
    }
    if (s.len == 0) {
        return "";
    }

    const copy_len = @min(s.len, out_buf.len);
    for (0..copy_len) |idx| {
        const c = s[idx];
        out_buf[idx] = if (c == '\\') '/' else c;
    }
    var norm: []const u8 = out_buf[0..copy_len];
    if (std.mem.startsWith(u8, norm, "./")) {
        norm = norm[2..];
    }

    if (std.mem.startsWith(u8, norm, "extensions/")) {
        const after_ext = norm["extensions/".len..];
        if (after_ext.len == 0) {
            return "extensions";
        }
        const seg_end = std.mem.indexOfScalar(u8, after_ext, '/') orelse after_ext.len;
        const folder = after_ext[0..seg_end];
        // Strip trailing '-<digit>...' version suffix from extension folder name
        var cut = folder.len;
        var idx: usize = 0;
        while (idx + 1 < folder.len) : (idx += 1) {
            if (folder[idx] == '-' and std.ascii.isDigit(folder[idx + 1])) {
                cut = idx;
                break;
            }
        }
        return folder[0..cut];
    }

    return norm;
}

fn countTargetsEntriesFast(
    gpa: Allocator,
    io: Io,
    base_dir: []const u8,
    rel_targets: []const []const u8,
) usize {
    var total: usize = 0;
    var stack: std.ArrayList([]u8) = .empty;
    defer {
        for (stack.items) |item| {
            gpa.free(item);
        }
        stack.deinit(gpa);
    }

    for (rel_targets) |rel| {
        const root_p = Dir.path.join(gpa, &.{ base_dir, rel }) catch continue;
        const st = Dir.cwd().statFile(io, root_p, .{ .follow_symlinks = false }) catch {
            gpa.free(root_p);
            continue;
        };
        if (st.kind == .sym_link) {
            gpa.free(root_p);
            continue;
        }
        if (st.kind == .file) {
            total += 1;
            gpa.free(root_p);
            continue;
        }
        if (st.kind == .directory) {
            total += 1;
            stack.append(gpa, root_p) catch {
                gpa.free(root_p);
                continue;
            };
        } else {
            gpa.free(root_p);
        }
    }

    while (stack.items.len > 0) {
        const curr = stack.pop().?;
        defer gpa.free(curr);

        var dir = Dir.openDirAbsolute(io, curr, .{ .iterate = true }) catch continue;
        defer dir.close(io);

        var it = dir.iterate();
        while (it.next(io) catch null) |entry| {
            switch (entry.kind) {
                .file => {
                    total += 1;
                },
                .directory => {
                    total += 1;
                    if (Dir.path.join(gpa, &.{ curr, entry.name })) |child_p| {
                        stack.append(gpa, child_p) catch {
                            gpa.free(child_p);
                        };
                    } else |_| {}
                },
                else => {},
            }
        }
    }

    return total;
}

fn drainPipeWithProgress(
    io: Io,
    pipe_file: File,
    zip_path: []const u8,
    total_entries: usize,
    progress: *tui.ProgressLine,
) void {
    var pipe_buf: [8192]u8 = undefined;
    var pr = pipe_file.readerStreaming(io, &pipe_buf);

    var line_buf: [256]u8 = undefined;
    var line_len: usize = 0;
    var hint_buf: [64]u8 = undefined;
    var last_hint: []const u8 = "";

    var done_entries: usize = 0;
    var zip_bytes: ?u64 = null;
    var last_stat_ns: i96 = 0;

    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = pr.interface.readSliceShort(&chunk) catch break;
        if (n == 0) {
            break;
        }

        for (chunk[0..n]) |b| {
            if (b == '\n') {
                done_entries += 1;
                const parsed_hint = extractShortArchiveItem(line_buf[0..line_len], &hint_buf);
                if (parsed_hint.len > 0) {
                    last_hint = parsed_hint;
                }
                line_len = 0;
            } else if (b != '\r' and line_len < line_buf.len) {
                line_buf[line_len] = b;
                line_len += 1;
            }
        }

        const now = Io.Clock.awake.now(io).nanoseconds;
        if (last_stat_ns == 0 or (now - last_stat_ns) >= 250 * std.time.ns_per_ms) {
            last_stat_ns = now;
            if (Dir.cwd().statFile(io, zip_path, .{ .follow_symlinks = false })) |zs| {
                zip_bytes = zs.size;
            } else |_| {}
        }

        progress.update(done_entries, total_entries, zip_bytes, last_hint, false);
    }
}

/// Pure-Zig DEFLATE + ZIP64 archive builder (zero external tool fallback).
pub fn createZipPure(
    gpa: Allocator,
    io: Io,
    zip_path: []const u8,
    base_dir: []const u8,
    rel_targets: []const []const u8,
) !void {
    return createZipPureWithProgress(gpa, io, zip_path, base_dir, rel_targets, null);
}

pub fn createZipPureWithProgress(
    gpa: Allocator,
    io: Io,
    zip_path: []const u8,
    base_dir: []const u8,
    rel_targets: []const []const u8,
    progress: ?*tui.ProgressLine,
) !void {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var files: std.ArrayList(CollectedFile) = .empty;
    for (rel_targets) |rel| {
        try collectFilesRecursive(arena, io, base_dir, rel, &files);
    }

    if (Dir.path.dirname(zip_path)) |parent| {
        try Dir.cwd().createDirPath(io, parent);
    }

    var out_file = try Dir.createFileAbsolute(io, zip_path, .{ .truncate = true });
    defer out_file.close(io);

    var write_buf: [16384]u8 = undefined;
    var fw = out_file.writer(io, &write_buf);
    const w = &fw.interface;

    var central: std.ArrayList(CentralEntryMeta) = .empty;
    var offset: u64 = 0;

    // Bit 11 (0x0800) indicates UTF-8 file names
    const raw_utf8_flag: u16 = 0x0800;
    var hint_buf: [64]u8 = undefined;

    for (files.items, 0..) |f, idx| {
        const raw = try Dir.cwd().readFileAlloc(io, f.abs_path, gpa, .limited(256 * 1024 * 1024));
        defer gpa.free(raw);

        const crc = std.hash.Crc32.hash(raw);
        var compressed_owned: ?[]u8 = null;
        defer if (compressed_owned) |cb| gpa.free(cb);

        var payload: []const u8 = raw;
        var method: zip.CompressionMethod = .store;
        if (raw.len > 0) {
            if (deflateBytesAlloc(gpa, raw)) |comp_bytes| {
                if (comp_bytes.len < raw.len) {
                    compressed_owned = comp_bytes;
                    payload = comp_bytes;
                    method = .deflate;
                } else {
                    gpa.free(comp_bytes);
                }
            } else |_| {}
        }

        const local_offset = offset;
        var lfh = zip.LocalFileHeader{
            .signature = zip.local_file_header_sig,
            .version_needed_to_extract = 20,
            .flags = @bitCast(raw_utf8_flag),
            .compression_method = method,
            .last_modification_time = 0,
            .last_modification_date = 0x0021, // 1980-01-01 valid DOS date
            .crc32 = crc,
            .compressed_size = @intCast(payload.len),
            .uncompressed_size = @intCast(raw.len),
            .filename_len = @intCast(f.zip_rel_path.len),
            .extra_len = 0,
        };
        if (builtin.cpu.arch.endian() != .little) {
            std.mem.byteSwapAllFields(zip.LocalFileHeader, &lfh);
        }

        try w.writeAll(std.mem.asBytes(&lfh));
        try w.writeAll(f.zip_rel_path);
        if (payload.len > 0) {
            try w.writeAll(payload);
        }
        offset += @sizeOf(zip.LocalFileHeader) + f.zip_rel_path.len + payload.len;

        if (progress) |prog| {
            const h = extractShortArchiveItem(f.zip_rel_path, &hint_buf);
            prog.update(idx + 1, files.items.len, offset, h, false);
        }

        try central.append(arena, .{
            .name = f.zip_rel_path,
            .crc32 = crc,
            .compressed_size = @intCast(payload.len),
            .uncompressed_size = @intCast(raw.len),
            .method = method,
            .local_offset = local_offset,
        });
    }

    const cd_start = offset;
    for (central.items) |entry| {
        const need_z64_off = entry.local_offset >= std.math.maxInt(u32);
        const extra_len: u16 = if (need_z64_off) 12 else 0;

        var cdh = zip.CentralDirectoryFileHeader{
            .signature = zip.central_file_header_sig,
            .version_made_by = 45,
            .version_needed_to_extract = if (need_z64_off) 45 else 20,
            .flags = @bitCast(raw_utf8_flag),
            .compression_method = entry.method,
            .last_modification_time = 0,
            .last_modification_date = 0x0021,
            .crc32 = entry.crc32,
            .compressed_size = entry.compressed_size,
            .uncompressed_size = entry.uncompressed_size,
            .filename_len = @intCast(entry.name.len),
            .extra_len = extra_len,
            .comment_len = 0,
            .disk_number = 0,
            .internal_file_attributes = 0,
            .external_file_attributes = 0,
            .local_file_header_offset = if (need_z64_off) std.math.maxInt(u32) else @intCast(entry.local_offset),
        };
        if (builtin.cpu.arch.endian() != .little) {
            std.mem.byteSwapAllFields(zip.CentralDirectoryFileHeader, &cdh);
        }

        try w.writeAll(std.mem.asBytes(&cdh));
        try w.writeAll(entry.name);
        if (need_z64_off) {
            var extra_buf: [12]u8 = undefined;
            std.mem.writeInt(u16, extra_buf[0..2], 0x0001, .little);
            std.mem.writeInt(u16, extra_buf[2..4], 8, .little);
            std.mem.writeInt(u64, extra_buf[4..12], entry.local_offset, .little);
            try w.writeAll(&extra_buf);
        }
        offset += @sizeOf(zip.CentralDirectoryFileHeader) + entry.name.len + extra_len;
    }

    const cd_size = offset - cd_start;
    const count = central.items.len;
    const need_z64_eocd = count >= std.math.maxInt(u16) or
        cd_size >= std.math.maxInt(u32) or
        cd_start >= std.math.maxInt(u32);

    if (need_z64_eocd) {
        const z64_offset = offset;
        var eocd64 = zip.EndRecord64{
            .signature = zip.end_record64_sig,
            .end_record_size = 44,
            .version_made_by = 45,
            .version_needed_to_extract = 45,
            .disk_number = 0,
            .central_directory_disk_number = 0,
            .record_count_disk = count,
            .record_count_total = count,
            .central_directory_size = cd_size,
            .central_directory_offset = cd_start,
        };
        var loc64 = zip.EndLocator64{
            .signature = zip.end_locator64_sig,
            .zip64_disk_count = 0,
            .record_file_offset = z64_offset,
            .total_disk_count = 1,
        };
        if (builtin.cpu.arch.endian() != .little) {
            std.mem.byteSwapAllFields(zip.EndRecord64, &eocd64);
            std.mem.byteSwapAllFields(zip.EndLocator64, &loc64);
        }
        try w.writeAll(std.mem.asBytes(&eocd64));
        try w.writeAll(std.mem.asBytes(&loc64));
    }

    var eocd = zip.EndRecord{
        .signature = zip.end_record_sig,
        .disk_number = 0,
        .central_directory_disk_number = 0,
        .record_count_disk = @intCast(@min(count, std.math.maxInt(u16))),
        .record_count_total = @intCast(@min(count, std.math.maxInt(u16))),
        .central_directory_size = @intCast(@min(cd_size, std.math.maxInt(u32))),
        .central_directory_offset = @intCast(@min(cd_start, std.math.maxInt(u32))),
        .comment_len = 0,
    };
    if (builtin.cpu.arch.endian() != .little) {
        std.mem.byteSwapAllFields(zip.EndRecord, &eocd);
    }
    try w.writeAll(std.mem.asBytes(&eocd));
    try fw.flush();
}

fn verifyZipArchive(io: Io, zip_path: []const u8) !void {
    var f = try Dir.openFileAbsolute(io, zip_path, .{});
    defer f.close(io);

    const st = try f.stat(io);
    if (st.size < 22) {
        return error.TruncatedBackupArchive;
    }

    var magic: [2]u8 = undefined;
    var r = f.reader(io, &.{});
    const n = r.interface.readSliceShort(&magic) catch return error.CorruptBackupArchive;
    if (n < 2 or magic[0] != 'P' or magic[1] != 'K') {
        return error.InvalidZipSignature;
    }
}

pub fn createCompressedZip(
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    zip_path: []const u8,
    base_dir: []const u8,
    rel_targets: []const []const u8,
) !void {
    return createCompressedZipWithProgress(gpa, io, environ_map, zip_path, base_dir, rel_targets, null);
}

pub fn createCompressedZipWithProgress(
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    zip_path: []const u8,
    base_dir: []const u8,
    rel_targets: []const []const u8,
    progress: ?*tui.ProgressLine,
) !void {
    if (Dir.path.dirname(zip_path)) |parent| {
        try Dir.cwd().createDirPath(io, parent);
    }
    Dir.deleteFileAbsolute(io, zip_path) catch {};

    const live_progress = if (progress) |prog| blk: {
        prog.start();
        break :blk prog.live_tty;
    } else false;

    const total_entries: usize = if (live_progress) blk: {
        progress.?.update(0, 0, null, "scanning...", true);
        const cnt = countTargetsEntriesFast(gpa, io, base_dir, rel_targets);
        progress.?.update(0, cnt, null, "", true);
        break :blk cnt;
    } else 0;

    var native_ok = false;

    if (builtin.os.tag == .windows) {
        const sys_root = environ_map.get("SystemRoot") orelse "C:\\Windows";
        const tar_exe = try Dir.path.join(gpa, &.{ sys_root, "System32", "tar.exe" });
        defer gpa.free(tar_exe);

        if (Dir.accessAbsolute(io, tar_exe, .{})) |_| {
            var argv: std.ArrayList([]const u8) = .empty;
            defer argv.deinit(gpa);
            try argv.appendSlice(gpa, &.{ tar_exe, "-a", "-c" });
            if (live_progress) {
                try argv.append(gpa, "-v");
            }
            try argv.appendSlice(gpa, &.{
                "--options",
                "zip:compression-level=1",
                "-f",
                zip_path,
                "-C",
                base_dir,
            });
            try argv.appendSlice(gpa, rel_targets);

            var child = std.process.spawn(io, .{
                .argv = argv.items,
                .environ_map = environ_map,
                .stdin = .ignore,
                .stdout = .ignore,
                .stderr = if (live_progress) .pipe else .ignore,
                .create_no_window = true,
            }) catch null;

            if (child) |*c| {
                if (live_progress) {
                    if (c.stderr) |err_pipe| {
                        drainPipeWithProgress(io, err_pipe, zip_path, total_entries, progress.?);
                    }
                }
                const term = c.wait(io) catch std.process.Child.Term{ .unknown = 1 };
                if (term.success()) {
                    if (verifyZipArchive(io, zip_path)) |_| {
                        native_ok = true;
                    } else |_| {}
                }
            }
        } else |_| {}
    } else {
        var argv: std.ArrayList([]const u8) = .empty;
        defer argv.deinit(gpa);
        if (live_progress) {
            try argv.appendSlice(gpa, &.{ "zip", "-1", "-r", zip_path });
        } else {
            try argv.appendSlice(gpa, &.{ "zip", "-1", "-r", "-q", zip_path });
        }
        try argv.appendSlice(gpa, rel_targets);

        var child = std.process.spawn(io, .{
            .argv = argv.items,
            .cwd = .{ .path = base_dir },
            .environ_map = environ_map,
            .stdin = .ignore,
            .stdout = if (live_progress) .pipe else .ignore,
            .stderr = .ignore,
        }) catch null;

        if (child) |*c| {
            if (live_progress) {
                if (c.stdout) |out_pipe| {
                    drainPipeWithProgress(io, out_pipe, zip_path, total_entries, progress.?);
                }
            }
            const term = c.wait(io) catch std.process.Child.Term{ .unknown = 1 };
            if (term.success()) {
                if (verifyZipArchive(io, zip_path)) |_| {
                    native_ok = true;
                } else |_| {}
            }
        }
    }

    if (!native_ok) {
        try createZipPureWithProgress(gpa, io, zip_path, base_dir, rel_targets, progress);
    }

    try verifyZipArchive(io, zip_path);
}

const USER_BACKUP_CANDIDATES = [_][]const u8{
    "settings.json",
    "keybindings.json",
    "tasks.json",
    "mcp.json",
    "snippets",
};

fn uniqueBackupZipPathAlloc(
    arena: Allocator,
    io: Io,
    dir_path: []const u8,
    category: []const u8,
    ts_slug: []const u8,
) ![]const u8 {
    const base_name = try std.fmt.allocPrint(arena, "syncide-backup-{s}-{s}.zip", .{ category, ts_slug });
    const base_path = try Dir.path.join(arena, &.{ dir_path, base_name });
    if (Dir.accessAbsolute(io, base_path, .{})) |_| {} else |_| {
        return base_path;
    }

    var suffix: usize = 2;
    while (suffix <= 999) : (suffix += 1) {
        const alt_name = try std.fmt.allocPrint(
            arena,
            "syncide-backup-{s}-{s}-{d}.zip",
            .{ category, ts_slug, suffix },
        );
        const alt_path = try Dir.path.join(arena, &.{ dir_path, alt_name });
        if (Dir.accessAbsolute(io, alt_path, .{})) |_| {} else |_| {
            return alt_path;
        }
    }
    return base_path;
}

fn copyTreeFollowingSymlinks(
    arena: Allocator,
    io: Io,
    src_path: []const u8,
    dst_path: []const u8,
) !void {
    const st = Dir.cwd().statFile(io, src_path, .{ .follow_symlinks = true }) catch return;
    if (st.kind == .file) {
        if (Dir.path.dirname(dst_path)) |parent| {
            try Dir.cwd().createDirPath(io, parent);
        }
        const bytes = try Dir.cwd().readFileAlloc(io, src_path, arena, .limited(128 * 1024 * 1024));
        try Dir.cwd().writeFile(io, .{ .sub_path = dst_path, .data = bytes });
        return;
    }
    if (st.kind == .directory) {
        try Dir.cwd().createDirPath(io, dst_path);
        var dir = Dir.openDirAbsolute(io, src_path, .{ .iterate = true }) catch return;
        defer dir.close(io);

        var it = dir.iterate();
        while (try it.next(io)) |entry| {
            const child_src = try Dir.path.join(arena, &.{ src_path, entry.name });
            const child_dst = try Dir.path.join(arena, &.{ dst_path, entry.name });
            try copyTreeFollowingSymlinks(arena, io, child_src, child_dst);
        }
    }
}

fn dirHasEntries(io: Io, dir_path: []const u8) bool {
    var dir = Dir.openDirAbsolute(io, dir_path, .{ .iterate = true }) catch return false;
    defer dir.close(io);
    var it = dir.iterate();
    return (it.next(io) catch null) != null;
}

pub fn backupStoreUserConfig(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    store: types.StorePaths,
    ts_slug: []const u8,
) !?[]const u8 {
    return backupStoreUserConfigProgress(arena, gpa, io, environ_map, store, ts_slug, null);
}

pub fn backupStoreUserConfigProgress(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    store: types.StorePaths,
    ts_slug: []const u8,
    progress: ?*tui.ProgressLine,
) !?[]const u8 {
    var rel_targets: std.ArrayList([]const u8) = .empty;
    for (USER_BACKUP_CANDIDATES) |cand| {
        const abs_cand = try Dir.path.join(arena, &.{ store.user_dir, cand });
        const st = Dir.cwd().statFile(io, abs_cand, .{ .follow_symlinks = false }) catch continue;
        if (st.kind == .file or st.kind == .directory) {
            const rel = try Dir.path.join(arena, &.{ "User", cand });
            try rel_targets.append(arena, rel);
        }
    }
    if (rel_targets.items.len == 0) {
        return null;
    }

    const zip_path = try uniqueBackupZipPathAlloc(arena, io, store.store_dir, "user", ts_slug);
    try createCompressedZipWithProgress(gpa, io, environ_map, zip_path, store.store_dir, rel_targets.items, progress);
    return zip_path;
}

pub fn backupStoreExtensions(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    store: types.StorePaths,
    ts_slug: []const u8,
) !?[]const u8 {
    return backupStoreExtensionsProgress(arena, gpa, io, environ_map, store, ts_slug, null);
}

pub fn backupStoreExtensionsProgress(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    store: types.StorePaths,
    ts_slug: []const u8,
    progress: ?*tui.ProgressLine,
) !?[]const u8 {
    const st = Dir.cwd().statFile(io, store.extensions_dir, .{ .follow_symlinks = false }) catch return null;
    if (st.kind != .directory or !dirHasEntries(io, store.extensions_dir)) {
        return null;
    }

    const ext_base = Dir.path.basename(store.extensions_dir);
    const zip_path = try uniqueBackupZipPathAlloc(arena, io, store.store_dir, "extensions", ts_slug);
    try createCompressedZipWithProgress(gpa, io, environ_map, zip_path, store.store_dir, &.{ext_base}, progress);
    return zip_path;
}

pub fn backupIdeUserConfigCustom(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    ide: types.IdeInstallation,
    ts_slug: []const u8,
    include_linked: bool,
    skip_shared_files: bool,
) !?[]const u8 {
    return backupIdeUserConfigCustomProgress(
        arena,
        gpa,
        io,
        environ_map,
        ide,
        ts_slug,
        include_linked,
        skip_shared_files,
        null,
    );
}

pub fn backupIdeUserConfigCustomProgress(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    ide: types.IdeInstallation,
    ts_slug: []const u8,
    include_linked: bool,
    skip_shared_files: bool,
    progress: ?*tui.ProgressLine,
) !?[]const u8 {
    var rel_targets: std.ArrayList([]const u8) = .empty;
    var found_cands: std.ArrayList([]const u8) = .empty;
    var has_symlink = false;

    for (USER_BACKUP_CANDIDATES) |cand| {
        if (skip_shared_files and
            (std.mem.eql(u8, cand, "settings.json") or std.mem.eql(u8, cand, "keybindings.json")))
        {
            continue;
        }

        const abs_cand = try Dir.path.join(arena, &.{ ide.user_dir, cand });
        const raw_st = Dir.cwd().statFile(io, abs_cand, .{ .follow_symlinks = false }) catch continue;

        if (!include_linked) {
            if (raw_st.kind == .file or raw_st.kind == .directory) {
                const rel = try Dir.path.join(arena, &.{ "User", cand });
                try rel_targets.append(arena, rel);
            }
        } else {
            const eff_st = if (raw_st.kind == .sym_link)
                (Dir.cwd().statFile(io, abs_cand, .{ .follow_symlinks = true }) catch continue)
            else
                raw_st;

            if (eff_st.kind == .file or eff_st.kind == .directory) {
                if (raw_st.kind == .sym_link) {
                    has_symlink = true;
                }
                const rel = try Dir.path.join(arena, &.{ "User", cand });
                try rel_targets.append(arena, rel);
                try found_cands.append(arena, cand);
            }
        }
    }

    if (rel_targets.items.len == 0) {
        return null;
    }

    const zip_path = try uniqueBackupZipPathAlloc(arena, io, ide.app_dir, "user", ts_slug);

    if (!has_symlink) {
        try createCompressedZipWithProgress(gpa, io, environ_map, zip_path, ide.app_dir, rel_targets.items, progress);
        return zip_path;
    }

    const ns = Io.Clock.awake.now(io).nanoseconds;
    const stage_name = try std.fmt.allocPrint(arena, ".syncide-user-stage-{d}", .{ns});
    const stage_dir = try Dir.path.join(arena, &.{ ide.app_dir, stage_name });
    defer Dir.cwd().deleteTree(io, stage_dir) catch {};

    for (found_cands.items) |cand| {
        const src_p = try Dir.path.join(arena, &.{ ide.user_dir, cand });
        const dst_p = try Dir.path.join(arena, &.{ stage_dir, "User", cand });
        try copyTreeFollowingSymlinks(arena, io, src_p, dst_p);
    }

    try createCompressedZipWithProgress(gpa, io, environ_map, zip_path, stage_dir, rel_targets.items, progress);
    return zip_path;
}

pub fn backupIdeUserConfig(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    ide: types.IdeInstallation,
    ts_slug: []const u8,
) !?[]const u8 {
    return backupIdeUserConfigCustomProgress(arena, gpa, io, environ_map, ide, ts_slug, false, false, null);
}

pub fn backupIdeUserConfigProgress(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    ide: types.IdeInstallation,
    ts_slug: []const u8,
    progress: ?*tui.ProgressLine,
) !?[]const u8 {
    return backupIdeUserConfigCustomProgress(arena, gpa, io, environ_map, ide, ts_slug, false, false, progress);
}

pub fn backupIdeExtensionsCustom(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    ide: types.IdeInstallation,
    store_opt: ?types.StorePaths,
    ts_slug: []const u8,
    include_linked: bool,
) !?[]const u8 {
    return backupIdeExtensionsCustomProgress(
        arena,
        gpa,
        io,
        environ_map,
        ide,
        store_opt,
        ts_slug,
        include_linked,
        null,
    );
}

pub fn backupIdeExtensionsCustomProgress(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    ide: types.IdeInstallation,
    store_opt: ?types.StorePaths,
    ts_slug: []const u8,
    include_linked: bool,
    progress: ?*tui.ProgressLine,
) !?[]const u8 {
    const raw_st = Dir.cwd().statFile(io, ide.extensions_dir, .{ .follow_symlinks = false }) catch return null;

    if (raw_st.kind == .directory) {
        if (!dirHasEntries(io, ide.extensions_dir)) {
            return null;
        }
        const ext_base = Dir.path.basename(ide.extensions_dir);
        const zip_path = try uniqueBackupZipPathAlloc(arena, io, ide.dot_dir, "extensions", ts_slug);
        try createCompressedZipWithProgress(gpa, io, environ_map, zip_path, ide.dot_dir, &.{ext_base}, progress);
        return zip_path;
    }

    if (include_linked and raw_st.kind == .sym_link) {
        if (!dirHasEntries(io, ide.extensions_dir)) {
            return null;
        }
        const zip_path = try uniqueBackupZipPathAlloc(arena, io, ide.dot_dir, "extensions", ts_slug);

        if (store_opt) |sp| {
            const sp_st = Dir.cwd().statFile(io, sp.extensions_dir, .{ .follow_symlinks = false }) catch null;
            if (sp_st != null and sp_st.?.kind == .directory) {
                const ext_base = Dir.path.basename(sp.extensions_dir);
                try createCompressedZipWithProgress(gpa, io, environ_map, zip_path, sp.store_dir, &.{ext_base}, progress);
                return zip_path;
            }
        }

        const ns = Io.Clock.awake.now(io).nanoseconds;
        const stage_name = try std.fmt.allocPrint(arena, ".syncide-ext-stage-{d}", .{ns});
        const stage_dir = try Dir.path.join(arena, &.{ ide.dot_dir, stage_name });
        defer Dir.cwd().deleteTree(io, stage_dir) catch {};

        const staged_ext = try Dir.path.join(arena, &.{ stage_dir, "extensions" });
        try copyTreeFollowingSymlinks(arena, io, ide.extensions_dir, staged_ext);
        try createCompressedZipWithProgress(gpa, io, environ_map, zip_path, stage_dir, &.{"extensions"}, progress);
        return zip_path;
    }

    return null;
}

pub fn backupIdeExtensions(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    ide: types.IdeInstallation,
    ts_slug: []const u8,
) !?[]const u8 {
    return backupIdeExtensionsCustomProgress(arena, gpa, io, environ_map, ide, null, ts_slug, false, null);
}

pub fn backupIdeExtensionsProgress(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    environ_map: *const std.process.Environ.Map,
    ide: types.IdeInstallation,
    ts_slug: []const u8,
    progress: ?*tui.ProgressLine,
) !?[]const u8 {
    return backupIdeExtensionsCustomProgress(arena, gpa, io, environ_map, ide, null, ts_slug, false, progress);
}

pub const BackupArchiveInfo = struct {
    ide_name: []const u8,
    path: []const u8,
    size: u64,
};

pub const DeleteBackupsResult = struct {
    deleted_count: usize,
    freed_bytes: u64,
    failed_count: usize,
};

pub fn isSyncideBackupZip(name: []const u8) bool {
    return std.mem.startsWith(u8, name, "syncide-backup-") and
        std.ascii.endsWithIgnoreCase(name, ".zip");
}

fn scanDirForBackups(
    arena: Allocator,
    io: Io,
    ide_name: []const u8,
    dir_path: []const u8,
    out: *std.ArrayList(BackupArchiveInfo),
) !void {
    var dir = Dir.openDirAbsolute(io, dir_path, .{ .iterate = true }) catch return;
    defer dir.close(io);

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file or !isSyncideBackupZip(entry.name)) {
            continue;
        }
        const full_path = try Dir.path.join(arena, &.{ dir_path, entry.name });
        const st = Dir.cwd().statFile(io, full_path, .{ .follow_symlinks = false }) catch continue;
        if (st.kind != .file) {
            continue;
        }
        try out.append(arena, .{
            .ide_name = ide_name,
            .path = full_path,
            .size = st.size,
        });
    }
}

pub fn findBackups(
    arena: Allocator,
    io: Io,
    ides: []const types.IdeInstallation,
    extra_store_dir: ?[]const u8,
) ![]BackupArchiveInfo {
    var results: std.ArrayList(BackupArchiveInfo) = .empty;
    var seen_dirs: std.ArrayList([]const u8) = .empty;

    const addUniqueDir = struct {
        fn checkAndAdd(alloc: Allocator, seen: *std.ArrayList([]const u8), dir_p: []const u8) !bool {
            for (seen.items) |existing| {
                if (paths.pathsEqual(existing, dir_p)) {
                    return false;
                }
            }
            try seen.append(alloc, dir_p);
            return true;
        }
    }.checkAndAdd;

    if (extra_store_dir) |store_dir| {
        if (try addUniqueDir(arena, &seen_dirs, store_dir)) {
            try scanDirForBackups(arena, io, "shared store", store_dir, &results);
        }
    }

    for (ides) |ide| {
        if (try addUniqueDir(arena, &seen_dirs, ide.app_dir)) {
            try scanDirForBackups(arena, io, ide.name, ide.app_dir, &results);
        }
        if (try addUniqueDir(arena, &seen_dirs, ide.dot_dir)) {
            try scanDirForBackups(arena, io, ide.name, ide.dot_dir, &results);
        }
    }

    std.mem.sort(BackupArchiveInfo, results.items, {}, struct {
        fn lessThan(_: void, a: BackupArchiveInfo, b: BackupArchiveInfo) bool {
            return std.mem.order(u8, a.path, b.path) == .lt;
        }
    }.lessThan);

    return results.toOwnedSlice(arena);
}

pub fn findIdeBackups(
    arena: Allocator,
    io: Io,
    ides: []const types.IdeInstallation,
) ![]BackupArchiveInfo {
    return findBackups(arena, io, ides, null);
}

pub fn deleteBackupArchives(io: Io, backups: []const BackupArchiveInfo) DeleteBackupsResult {
    var deleted_count: usize = 0;
    var freed_bytes: u64 = 0;
    var failed_count: usize = 0;

    for (backups) |b| {
        if (Dir.deleteFileAbsolute(io, b.path)) |_| {
            deleted_count += 1;
            freed_bytes += b.size;
        } else |_| {
            failed_count += 1;
        }
    }

    return .{
        .deleted_count = deleted_count,
        .freed_bytes = freed_bytes,
        .failed_count = failed_count,
    };
}

pub fn findLatestCategoryBackupAlloc(
    arena: Allocator,
    io: Io,
    dir_path: []const u8,
    category: []const u8,
) !?[]const u8 {
    const prefix = try std.fmt.allocPrint(arena, "syncide-backup-{s}-", .{category});
    var dir = Dir.openDirAbsolute(io, dir_path, .{ .iterate = true }) catch return null;
    defer dir.close(io);

    var best_name: ?[]const u8 = null;
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file) {
            continue;
        }
        if (!std.mem.startsWith(u8, entry.name, prefix) or !std.ascii.endsWithIgnoreCase(entry.name, ".zip")) {
            continue;
        }
        const full_p = try Dir.path.join(arena, &.{ dir_path, entry.name });
        const st = Dir.cwd().statFile(io, full_p, .{ .follow_symlinks = false }) catch continue;
        if (st.kind != .file or st.size < 22) {
            continue;
        }
        if (best_name == null or std.mem.order(u8, entry.name, best_name.?) == .gt) {
            best_name = try arena.dupe(u8, entry.name);
        }
    }

    if (best_name) |bn| {
        return try Dir.path.join(arena, &.{ dir_path, bn });
    }
    return null;
}

fn isSafeZipEntryPath(rel_path: []const u8) bool {
    if (rel_path.len == 0 or rel_path[0] == '/' or rel_path[0] == '\\') {
        return false;
    }
    if (std.mem.indexOfScalar(u8, rel_path, ':') != null) {
        return false;
    }
    var it = std.mem.splitScalar(u8, rel_path, '/');
    while (it.next()) |seg| {
        if (std.mem.eql(u8, seg, "..")) {
            return false;
        }
    }
    return true;
}

pub fn extractZipOverwrite(io: Io, zip_path: []const u8, dest_dir_path: []const u8) !void {
    try Dir.cwd().createDirPath(io, dest_dir_path);
    var dest_dir = try Dir.openDirAbsolute(io, dest_dir_path, .{});
    defer dest_dir.close(io);

    var zip_file = try Dir.openFileAbsolute(io, zip_path, .{});
    defer zip_file.close(io);

    var read_buf: [16384]u8 = undefined;
    var fr = zip_file.reader(io, &read_buf);
    var iter = try zip.Iterator.init(&fr);

    var filename_buf: [std.fs.max_path_bytes]u8 = undefined;
    const opts: zip.ExtractOptions = .{ .allow_backslashes = true };

    while (try iter.next()) |entry| {
        const filename = try entry.getFilename(&fr, &filename_buf, opts);
        if (!isSafeZipEntryPath(filename)) {
            return error.UnsafeZipEntryPath;
        }

        if (filename[filename.len - 1] == '/') {
            const trimmed = filename[0 .. filename.len - 1];
            if (trimmed.len > 0) {
                try dest_dir.createDirPath(io, trimmed);
            }
            continue;
        }

        const out_file = blk: {
            if (std.mem.lastIndexOfScalar(u8, filename, '/')) |slash_idx| {
                const parent_rel = filename[0..slash_idx];
                const base_name = filename[slash_idx + 1 ..];
                var parent_dir = try dest_dir.createDirPathOpen(io, parent_rel, .{});
                defer parent_dir.close(io);
                break :blk try parent_dir.createFile(io, base_name, .{ .truncate = true });
            }
            break :blk try dest_dir.createFile(io, filename, .{ .truncate = true });
        };
        defer out_file.close(io);

        var write_buf: [16384]u8 = undefined;
        var fw = out_file.writer(io, &write_buf);
        entry.extractTo(&fr, &fw.interface) catch |err| switch (err) {
            error.WriteFailed => return fw.err orelse err,
            else => return err,
        };
        try fw.end();
    }
}

