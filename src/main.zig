const std = @import("std");
const syncide = @import("syncide");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const types = syncide.types;
const paths = syncide.paths;
const discovery = syncide.discovery;
const archive = syncide.archive;
const linker = syncide.linker;
const extensions = syncide.extensions;
const state_mod = syncide.state;
const syncer = syncide.syncer;
const updater = syncide.updater;
const uninstaller = syncide.uninstaller;
const tui = syncide.tui;

fn printHelpCmd(
    out: *Io.Writer,
    s: tui.Style,
    cmd_part: []const u8,
    desc_part: []const u8,
) !void {
    try out.print(
        "  {s}{s:<40}{s} {s}{s}{s}\n",
        .{ s.cyan(), cmd_part, s.reset(), s.dim(), desc_part, s.reset() },
    );
}

fn printHelpOpt(
    out: *Io.Writer,
    s: tui.Style,
    opt_part: []const u8,
    desc_part: []const u8,
) !void {
    try out.print(
        "  {s}{s:<30}{s} {s}{s}{s}\n",
        .{ s.yellow(), opt_part, s.reset(), s.dim(), desc_part, s.reset() },
    );
}

fn printHelp(ui: *tui.Tui, out: *Io.Writer) !void {
    const s = ui.style;
    try ui.intro(out, "syncide", updater.VERSION);
    try out.print(
        "{s}{s}{s}  Lightweight cross-IDE settings, keybindings & extensions linker\n\n",
        .{ s.dim(), s.bar(), s.reset() },
    );

    try out.print("{s}Commands:{s}\n", .{ s.bold(), s.reset() });
    try printHelpCmd(out, s, "syncide init [options]", "Interactive TUI setup: pick IDEs, primary, backup & link");
    try printHelpCmd(out, s, "syncide menu", "Interactive arrow-key launcher for all syncide actions");
    try printHelpCmd(out, s, "syncide status", "Show discovered IDEs and live link status (alias: scan)");
    try printHelpCmd(out, s, "syncide sync [--include-new]", "Verify/repair links, merge edits & reconcile extensions");
    try printHelpCmd(out, s, "syncide extension list", "List shared extensions (alias: ext ls, --list-extensions)");
    try printHelpCmd(out, s, "syncide extension install <id...>", "Install extension(s) to shared store (alias: ext -i)");
    try printHelpCmd(out, s, "syncide extension uninstall [id...]", "Remove extension(s) from shared store (alias: ext -u)");
    try printHelpCmd(out, s, "syncide backups create [ide...|all]", "Create compressed .zip backups and print archive paths");
    try printHelpCmd(out, s, "syncide backups clean [-f] [ide...]", "Delete syncide .zip backups with confirmation or --force");
    try printHelpCmd(out, s, "syncide backups list [ide...|all]", "List existing .zip backups and sizes (default)");
    try printHelpCmd(out, s, "syncide unlink [ide-id...|all]", "Detach IDE(s) back into standalone copies");
    try printHelpCmd(out, s, "syncide update [-f] [--check]", "Self-update syncide binary from GitHub Releases");
    try printHelpCmd(out, s, "syncide uninstall [-f] [mode]", "Restore IDEs (rollback or duplicate) & remove syncide");
    try printHelpCmd(out, s, "syncide --version", "Print installed syncide version");

    try out.print("\n{s}Init Options:{s}\n", .{ s.bold(), s.reset() });
    try printHelpOpt(out, s, "--primary <id>", "Primary IDE id (e.g. code, cursor, trae, antigravity)");
    try printHelpOpt(out, s, "--ides <ids|all>", "Comma-separated IDE ids to link, or 'all'");
    try printHelpOpt(out, s, "--store <dir>", "Custom central store directory");
    try printHelpOpt(out, s, "--merge", "Merge unique extensions from non-primary IDEs into store");
    try printHelpOpt(out, s, "-y, --yes", "Non-interactive confirmation");

    try out.print("\n{s}Backups, Update & Uninstall Options:{s}\n", .{ s.bold(), s.reset() });
    try printHelpOpt(out, s, "-f, --force", "Skip confirmation prompts / force reinstall");
    try printHelpOpt(out, s, "--check", "Check whether a newer release is available");
    try printHelpOpt(out, s, "--version <tag>", "Install a specific release version (e.g. v0.5.0)");
    try printHelpOpt(out, s, "--rollback", "Uninstall mode 1 (default): unpack IDE .zip backups");
    try printHelpOpt(out, s, "--duplicate", "Uninstall mode 2: duplicate shared config everywhere");

    try out.print("\n{s}Extension Options:{s}\n", .{ s.bold(), s.reset() });
    try printHelpOpt(out, s, "-l, --list-extensions", "List installed extensions in shared store");
    try printHelpOpt(out, s, "-i, --install-extension <id>", "Install extension ID or .vsix into shared store");
    try printHelpOpt(out, s, "-u, --uninstall-extension <id>", "Uninstall extension ID from shared store");
    try out.writeByte('\n');
}

fn formatLinkBadgeAlloc(arena: Allocator, s: tui.Style, prefix: []const u8, st: types.LinkState) ![]const u8 {
    const col = switch (st) {
        .linked, .hardlinked => s.green(),
        .linked_other, .unlinked_real => s.yellow(),
        .broken => s.boldRed(),
        .missing => s.dim(),
    };
    const short = switch (st) {
        .linked => "link",
        .hardlinked => "hard",
        .linked_other => "other",
        .unlinked_real => "local",
        .broken => "BROKEN",
        .missing => "none",
    };
    return std.fmt.allocPrint(arena, "{s}{s}:{s}{s}{s}", .{ s.dim(), prefix, col, short, s.reset() });
}

fn formatIdeHintAlloc(arena: Allocator, s: tui.Style, ide: types.IdeInstallation) ![]const u8 {
    var set_buf: [32]u8 = undefined;
    var key_buf: [32]u8 = undefined;
    const set_str = if (ide.has_settings) paths.formatBytesBuf(ide.settings_size, &set_buf) else "none";
    const key_str = if (ide.has_keybindings) paths.formatBytesBuf(ide.keybindings_size, &key_buf) else "none";
    return std.fmt.allocPrint(
        arena,
        "settings: {s:<7} {s} keys: {s:<7} {s} {d} ext",
        .{ set_str, s.dot(), key_str, s.dot(), ide.extensions_count },
    );
}

fn printStatusTable(
    arena: Allocator,
    io: Io,
    ui: *tui.Tui,
    out: *Io.Writer,
    p: types.PlatformPaths,
    ides: []const types.IdeInstallation,
) !void {
    const s = ui.style;
    try ui.intro(out, "syncide", updater.VERSION);

    if (ides.len == 0) {
        try out.print(
            "{s}{s}{s}  {s}No VS Code-based IDEs found in {s} or {s}.{s}\n",
            .{ s.dim(), s.barBottom(), s.reset(), s.yellow(), p.app_config_root, p.home_dir, s.reset() },
        );
        return;
    }

    const st_opt = try state_mod.loadState(arena, io, p, null);
    var store_opt: ?types.StorePaths = null;

    if (st_opt) |st| {
        const sp = try paths.getStorePaths(arena, st.storeDir);
        store_opt = sp;
        const shared_cnt = discovery.countExtensionsInDir(arena, io, sp.extensions_dir);
        try out.print(
            "{s}{s}{s}  {s}Store:{s}   {s}{s}{s}\n{s}{s}{s}  {s}Primary:{s} {s}{s}{s}  {s}{s}{s}  {s}Shared extensions:{s} {s}{d}{s}\n{s}{s}{s}\n",
            .{
                s.dim(),
                s.bar(),
                s.reset(),
                s.bold(),
                s.reset(),
                s.cyan(),
                st.storeDir,
                s.reset(),
                s.dim(),
                s.bar(),
                s.reset(),
                s.bold(),
                s.reset(),
                s.boldGreen(),
                st.primaryIdeId,
                s.reset(),
                s.dim(),
                s.dot(),
                s.reset(),
                s.bold(),
                s.reset(),
                s.boldCyan(),
                shared_cnt,
                s.reset(),
                s.dim(),
                s.bar(),
                s.reset(),
            },
        );
    } else {
        try out.print(
            "{s}{s}{s}  {s}Status:{s}  {s}Not initialized{s} {s}(default store: {s}){s}\n{s}{s}{s}\n",
            .{
                s.dim(),
                s.bar(),
                s.reset(),
                s.bold(),
                s.reset(),
                s.yellow(),
                s.reset(),
                s.dim(),
                p.default_store_dir,
                s.reset(),
                s.dim(),
                s.bar(),
                s.reset(),
            },
        );
    }

    for (ides) |ide| {
        var set_buf: [32]u8 = undefined;
        var key_buf: [32]u8 = undefined;
        const set_str = if (ide.has_settings) paths.formatBytesBuf(ide.settings_size, &set_buf) else "none";
        const key_str = if (ide.has_keybindings) paths.formatBytesBuf(ide.keybindings_size, &key_buf) else "none";
        const plain_label = try std.fmt.allocPrint(arena, "{s} ({s})", .{ ide.name, ide.id });

        if (st_opt != null and store_opt != null) {
            var is_managed = false;
            for (st_opt.?.managedIdeIds) |mid| {
                if (std.mem.eql(u8, mid, ide.id)) {
                    is_managed = true;
                    break;
                }
            }
            const is_primary = std.mem.eql(u8, st_opt.?.primaryIdeId, ide.id);
            const bullet = if (is_managed)
                try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ s.boldGreen(), s.radioOn(), s.reset() })
            else
                try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ s.dim(), s.radioOff(), s.reset() });

            const name_col = if (is_primary) s.boldCyan() else if (is_managed) s.bold() else s.dim();
            const rep = linker.inspectIdeLinks(arena, io, ide, store_opt.?);
            const b_set = try formatLinkBadgeAlloc(arena, s, "S", rep.settings_state);
            const b_key = try formatLinkBadgeAlloc(arena, s, "K", rep.keybindings_state);
            const b_ext = try formatLinkBadgeAlloc(arena, s, "E", rep.extensions_state);

            try out.print(
                "{s}{s}{s}  {s} {s}{s:<34}{s} {s}set:{s} {s:<7} {s}keys:{s} {s:<7} {s}ext:{s} {d:<3} [{s} {s} {s}]\n",
                .{
                    s.dim(),
                    s.bar(),
                    s.reset(),
                    bullet,
                    name_col,
                    plain_label,
                    s.reset(),
                    s.dim(),
                    s.reset(),
                    set_str,
                    s.dim(),
                    s.reset(),
                    key_str,
                    s.dim(),
                    s.reset(),
                    ide.extensions_count,
                    b_set,
                    b_key,
                    b_ext,
                },
            );
        } else {
            try out.print(
                "{s}{s}{s}  {s}{s}{s} {s}{s:<34}{s} {s}settings:{s} {s:<8} {s}{s}{s} {s}keys:{s} {s:<8} {s}{s}{s} {s}ext:{s} {d}\n",
                .{
                    s.dim(),
                    s.bar(),
                    s.reset(),
                    s.cyan(),
                    s.radioOff(),
                    s.reset(),
                    s.bold(),
                    plain_label,
                    s.reset(),
                    s.dim(),
                    s.reset(),
                    set_str,
                    s.dim(),
                    s.dot(),
                    s.reset(),
                    s.dim(),
                    s.reset(),
                    key_str,
                    s.dim(),
                    s.dot(),
                    s.reset(),
                    s.dim(),
                    s.reset(),
                    ide.extensions_count,
                },
            );
        }
    }

    try out.print(
        "{s}{s}{s}\n{s}{s}{s}  {s}Tip: run 'syncide init' to configure or 'syncide menu' for interactive actions{s}\n\n",
        .{
            s.dim(),
            s.bar(),
            s.reset(),
            s.dim(),
            s.barBottom(),
            s.reset(),
            s.dim(),
            s.reset(),
        },
    );
}

fn printSyncSummary(ui: *const tui.Tui, out: *Io.Writer, sum: syncer.SyncSummary) !void {
    const s = ui.style;
    try out.print(
        "{s}{s}{s}\n{s}{s}{s}  {s}Synchronization summary{s}\n",
        .{
            s.dim(),
            s.bar(),
            s.reset(),
            s.green(),
            s.stepDone(),
            s.reset(),
            s.bold(),
            s.reset(),
        },
    );
    try out.print(
        "{s}{s}{s}  {s}Store directory:{s}   {s}{s}{s}\n",
        .{ s.dim(), s.bar(), s.reset(), s.dim(), s.reset(), s.cyan(), sum.store_dir, s.reset() },
    );
    try out.print(
        "{s}{s}{s}  {s}Shared extensions:{s} {s}{d}{s}\n",
        .{ s.dim(), s.bar(), s.reset(), s.dim(), s.reset(), s.boldCyan(), sum.extensions_total, s.reset() },
    );

    if (sum.backups_created.len > 0) {
        try out.print(
            "{s}{s}{s}  {s}Backups (.zip):{s}    {s}{d}{s}\n",
            .{ s.dim(), s.bar(), s.reset(), s.dim(), s.reset(), s.boldGreen(), sum.backups_created.len, s.reset() },
        );
        for (sum.backups_created) |z| {
            try out.print(
                "{s}{s}{s}    {s}+{s} {s}{s}{s}\n",
                .{ s.dim(), s.bar(), s.reset(), s.green(), s.reset(), s.dim(), z, s.reset() },
            );
        }
    }

    if (sum.linked_ides.len > 0) {
        try out.print(
            "{s}{s}{s}  {s}Linked IDEs:{s}       ",
            .{ s.dim(), s.bar(), s.reset(), s.dim(), s.reset() },
        );
        for (sum.linked_ides, 0..) |name, i| {
            if (i > 0) {
                try out.print("{s}, {s}", .{ s.dim(), s.reset() });
            }
            try out.print("{s}{s}{s}", .{ s.boldGreen(), name, s.reset() });
        }
        try out.writeByte('\n');
    }

    if (sum.warnings.len > 0) {
        try out.print(
            "{s}{s}{s}\n{s}{s}{s}  {s}Warnings{s}\n",
            .{ s.dim(), s.bar(), s.reset(), s.yellow(), s.stepWarn(), s.reset(), s.boldYellow(), s.reset() },
        );
        for (sum.warnings) |warn| {
            try out.print(
                "{s}{s}{s}    {s}! {s}{s}\n",
                .{ s.dim(), s.bar(), s.reset(), s.yellow(), warn, s.reset() },
            );
        }
    }
}

fn handleInit(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    ui: *tui.Tui,
    environ_map: *const std.process.Environ.Map,
    out: *Io.Writer,
    p: types.PlatformPaths,
    args: []const []const u8,
) !void {
    var primary_arg: ?[]const u8 = null;
    var ides_arg: ?[]const u8 = null;
    var store_arg: ?[]const u8 = null;
    var merge_flag = false;
    var yes_flag = false;

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--primary")) {
            i += 1;
            if (i >= args.len) {
                return error.MissingOptionValue;
            }
            primary_arg = args[i];
        } else if (std.mem.eql(u8, arg, "--ides")) {
            i += 1;
            if (i >= args.len) {
                return error.MissingOptionValue;
            }
            ides_arg = args[i];
        } else if (std.mem.eql(u8, arg, "--store")) {
            i += 1;
            if (i >= args.len) {
                return error.MissingOptionValue;
            }
            store_arg = args[i];
        } else if (std.mem.eql(u8, arg, "--merge")) {
            merge_flag = true;
        } else if (std.mem.eql(u8, arg, "-y") or std.mem.eql(u8, arg, "--yes")) {
            yes_flag = true;
        } else {
            return error.UnknownOption;
        }
    }

    const s = ui.style;
    try ui.intro(out, "syncide", updater.VERSION);

    const discovered = try discovery.discoverIdes(arena, io, p);
    if (discovered.len == 0) {
        try ui.cancelOutro(out, "No VS Code-based IDEs detected on this system.");
        return;
    }

    const existing_state = try state_mod.loadState(arena, io, p, store_arg);

    var primary_ide: types.IdeInstallation = undefined;
    var selected_list: std.ArrayList(types.IdeInstallation) = .empty;
    var store_dir: []const u8 = undefined;
    var merge_extensions = merge_flag;

    if (yes_flag and primary_arg != null) {
        var found_primary: ?types.IdeInstallation = null;
        for (discovered) |ide| {
            if (std.ascii.eqlIgnoreCase(ide.id, primary_arg.?)) {
                found_primary = ide;
                break;
            }
        }
        primary_ide = found_primary orelse return error.UnknownPrimaryIde;
        try selected_list.append(arena, primary_ide);

        if (ides_arg == null or std.ascii.eqlIgnoreCase(ides_arg.?, "all")) {
            for (discovered) |ide| {
                if (!std.mem.eql(u8, ide.id, primary_ide.id)) {
                    try selected_list.append(arena, ide);
                }
            }
        } else {
            var tok_it = std.mem.tokenizeScalar(u8, ides_arg.?, ',');
            while (tok_it.next()) |raw_id| {
                const clean_id = std.mem.trim(u8, raw_id, " \t");
                for (discovered) |ide| {
                    if (std.ascii.eqlIgnoreCase(ide.id, clean_id) and !std.mem.eql(u8, ide.id, primary_ide.id)) {
                        try selected_list.append(arena, ide);
                    }
                }
            }
        }

        const raw_store = store_arg orelse (if (existing_state) |es| es.storeDir else p.default_store_dir);
        store_dir = try paths.resolveUserInputPath(arena, io, raw_store);
    } else {
        var ms_items = try arena.alloc(tui.MultiSelectOption, discovered.len);
        for (discovered, 0..) |ide, idx| {
            var preselected = true;
            if (existing_state) |es| {
                if (es.managedIdeIds.len > 0) {
                    preselected = false;
                    for (es.managedIdeIds) |mid| {
                        if (std.mem.eql(u8, mid, ide.id)) {
                            preselected = true;
                            break;
                        }
                    }
                }
            }
            ms_items[idx] = .{
                .label = try std.fmt.allocPrint(arena, "{s} ({s})", .{ ide.name, ide.id }),
                .hint = try formatIdeHintAlloc(arena, s, ide),
                .selected = preselected,
            };
        }

        const chosen_indices = try ui.multiSelect(arena, out, .{
            .message = "Select IDEs to synchronize",
            .items = ms_items,
            .required = true,
        });
        for (chosen_indices) |cidx| {
            try selected_list.append(arena, discovered[cidx]);
        }

        var default_primary_idx: usize = 0;
        if (primary_arg) |pa| {
            for (selected_list.items, 0..) |ide, idx| {
                if (std.ascii.eqlIgnoreCase(ide.id, pa)) {
                    default_primary_idx = idx;
                    break;
                }
            }
        } else if (existing_state) |es| {
            for (selected_list.items, 0..) |ide, idx| {
                if (std.mem.eql(u8, ide.id, es.primaryIdeId)) {
                    default_primary_idx = idx;
                    break;
                }
            }
        }

        if (selected_list.items.len == 1) {
            primary_ide = selected_list.items[0];
        } else {
            var pri_items = try arena.alloc(tui.SelectOption, selected_list.items.len);
            for (selected_list.items, 0..) |ide, idx| {
                pri_items[idx] = .{
                    .label = try std.fmt.allocPrint(arena, "{s} ({s})", .{ ide.name, ide.id }),
                    .hint = try formatIdeHintAlloc(arena, s, ide),
                };
            }
            const primary_idx = try ui.select(arena, out, .{
                .message = "Select primary (base) IDE configuration",
                .items = pri_items,
                .initial_index = default_primary_idx,
            });
            primary_ide = selected_list.items[primary_idx];
        }

        if (selected_list.items.len > 1) {
            const def_merge = if (merge_flag)
                true
            else if (existing_state) |es|
                es.mergeExtensions
            else
                false;

            merge_extensions = try ui.confirm(arena, out, .{
                .message = "Merge unique extensions from other selected IDEs into primary set?",
                .initial_value = def_merge,
            });
        }

        const default_store = store_arg orelse (if (existing_state) |es| es.storeDir else p.default_store_dir);
        const store_input = try ui.textInput(arena, out, .{
            .message = "Central store directory",
            .default_value = default_store,
        });
        store_dir = try paths.resolveUserInputPath(arena, io, store_input);

        // Render Plan preview inside clack rail
        try out.print(
            "{s}{s}{s}  {s}Execution plan{s}\n{s}{s}{s}  {s}Primary IDE:{s}      {s}{s} ({s}){s}\n{s}{s}{s}  {s}Target IDEs:{s}      ",
            .{
                s.magenta(),
                s.stepInfo(),
                s.reset(),
                s.bold(),
                s.reset(),
                s.dim(),
                s.bar(),
                s.reset(),
                s.dim(),
                s.reset(),
                s.boldCyan(),
                primary_ide.name,
                primary_ide.id,
                s.reset(),
                s.dim(),
                s.bar(),
                s.reset(),
                s.dim(),
                s.reset(),
            },
        );
        for (selected_list.items, 0..) |ide, idx| {
            if (idx > 0) {
                try out.print("{s}, {s}", .{ s.dim(), s.reset() });
            }
            try out.writeAll(ide.name);
        }
        try out.print(
            "\n{s}{s}{s}  {s}Merge extensions:{s} {s}\n{s}{s}{s}  {s}Store directory:{s}  {s}{s}{s}\n{s}{s}{s}  {s}Backups:{s}          compressed .zip inside each IDE folder\n{s}{s}{s}\n",
            .{
                s.dim(),
                s.bar(),
                s.reset(),
                s.dim(),
                s.reset(),
                if (merge_extensions) "yes" else "no",
                s.dim(),
                s.bar(),
                s.reset(),
                s.dim(),
                s.reset(),
                s.cyan(),
                store_dir,
                s.reset(),
                s.dim(),
                s.bar(),
                s.reset(),
                s.dim(),
                s.reset(),
                s.dim(),
                s.bar(),
                s.reset(),
            },
        );
        try out.flush();

        if (!(try ui.confirm(arena, out, .{
            .message = "Proceed with .zip backup & linking?",
            .initial_value = true,
        }))) {
            try ui.cancelOutro(out, "Aborted. No changes were made.");
            return;
        }
    }

    try ui.logStep(out, "Creating .zip backups and linking configurations...");

    const summary = try syncer.initializeSync(arena, gpa, io, environ_map, .{
        .platform_paths = p,
        .selected_ides = selected_list.items,
        .primary_ide = primary_ide,
        .store_dir = store_dir,
        .merge_extensions = merge_extensions,
        .progress_out = out,
        .style = s,
        .live_tty = ui.live_output,
    });
    try printSyncSummary(ui, out, summary);
    try out.print("{s}{s}{s}\n", .{ s.dim(), s.bar(), s.reset() });
    try ui.outro(out, "All selected IDEs are now synchronized!");
}

fn handleSync(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    ui: *tui.Tui,
    environ_map: *const std.process.Environ.Map,
    out: *Io.Writer,
    p: types.PlatformPaths,
    args: []const []const u8,
) !void {
    var store_arg: ?[]const u8 = null;
    var include_new = false;

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--store")) {
            i += 1;
            if (i >= args.len) {
                return error.MissingOptionValue;
            }
            store_arg = try paths.resolveUserInputPath(arena, io, args[i]);
        } else if (std.mem.eql(u8, arg, "--include-new")) {
            include_new = true;
        } else {
            return error.UnknownOption;
        }
    }

    try ui.intro(out, "syncide sync", updater.VERSION);
    try ui.logStep(out, "Verifying links & reconciling shared extensions...");
    const summary = try syncer.runManualSync(arena, gpa, io, environ_map, p, store_arg, include_new);
    try printSyncSummary(ui, out, summary);
    try out.print("{s}{s}{s}\n", .{ ui.style.dim(), ui.style.bar(), ui.style.reset() });
    try ui.outro(out, "Sync complete!");
}

fn handleExtension(
    arena: Allocator,
    io: Io,
    ui: *tui.Tui,
    environ_map: *const std.process.Environ.Map,
    out: *Io.Writer,
    p: types.PlatformPaths,
    args: []const []const u8,
) !void {
    var store_arg: ?[]const u8 = null;
    var list_flag = false;
    var force_flag = false;
    var interactive_uninstall = false;
    var to_install: std.ArrayList([]const u8) = .empty;
    var to_uninstall: std.ArrayList([]const u8) = .empty;
    var positionals: std.ArrayList([]const u8) = .empty;

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--store")) {
            i += 1;
            if (i >= args.len) {
                return error.MissingOptionValue;
            }
            store_arg = try paths.resolveUserInputPath(arena, io, args[i]);
        } else if (std.mem.eql(u8, arg, "-l") or std.mem.eql(u8, arg, "--list-extensions")) {
            list_flag = true;
        } else if (std.mem.eql(u8, arg, "-f") or std.mem.eql(u8, arg, "--force")) {
            force_flag = true;
        } else if (std.mem.eql(u8, arg, "-i") or std.mem.eql(u8, arg, "--install-extension")) {
            i += 1;
            if (i >= args.len) {
                return error.MissingOptionValue;
            }
            try to_install.append(arena, args[i]);
        } else if (std.mem.eql(u8, arg, "-u") or std.mem.eql(u8, arg, "--uninstall-extension")) {
            i += 1;
            if (i >= args.len) {
                return error.MissingOptionValue;
            }
            try to_uninstall.append(arena, args[i]);
        } else {
            try positionals.append(arena, arg);
        }
    }

    const st = (try state_mod.loadState(arena, io, p, store_arg)) orelse return error.NotInitialized;
    const store = try paths.getStorePaths(arena, st.storeDir);
    const discovered = try discovery.discoverIdes(arena, io, p);
    const s = ui.style;

    if (positionals.items.len > 0) {
        const sub = positionals.items[0];
        const rest = positionals.items[1..];
        if (std.ascii.eqlIgnoreCase(sub, "list") or std.ascii.eqlIgnoreCase(sub, "ls")) {
            list_flag = true;
        } else if (std.ascii.eqlIgnoreCase(sub, "install") or std.ascii.eqlIgnoreCase(sub, "add")) {
            try to_install.appendSlice(arena, rest);
        } else if (std.ascii.eqlIgnoreCase(sub, "uninstall") or
            std.ascii.eqlIgnoreCase(sub, "remove") or
            std.ascii.eqlIgnoreCase(sub, "rm"))
        {
            if (rest.len == 0 and ui.interactive) {
                interactive_uninstall = true;
            } else {
                try to_uninstall.appendSlice(arena, rest);
            }
        } else {
            return error.UnknownExtensionAction;
        }
    }

    if (interactive_uninstall) {
        try ui.intro(out, "syncide extensions", updater.VERSION);
        const list = try extensions.reconcileExtensionsManifest(arena, io, store.extensions_dir);
        if (list.len == 0) {
            try ui.cancelOutro(out, "No extensions installed in shared store.");
            return;
        }
        var opts = try arena.alloc(tui.MultiSelectOption, list.len);
        for (list, 0..) |item, idx| {
            opts[idx] = .{
                .label = item.id,
                .hint = try std.fmt.allocPrint(arena, "v{s}", .{item.version}),
                .selected = false,
            };
        }
        const chosen = try ui.multiSelect(arena, out, .{
            .message = "Select extensions to uninstall from shared store",
            .items = opts,
            .required = true,
        });
        for (chosen) |cidx| {
            try to_uninstall.append(arena, list[cidx].id);
        }
    }

    if (list_flag or (!interactive_uninstall and positionals.items.len == 0 and to_install.items.len == 0 and to_uninstall.items.len == 0)) {
        const list = try extensions.reconcileExtensionsManifest(arena, io, store.extensions_dir);
        try ui.intro(out, "syncide extensions", updater.VERSION);
        try out.print(
            "{s}{s}{s}  Shared extensions in {s}{s}{s} ({s}{d}{s}):\n{s}{s}{s}\n",
            .{
                s.dim(),
                s.bar(),
                s.reset(),
                s.cyan(),
                store.extensions_dir,
                s.reset(),
                s.boldCyan(),
                list.len,
                s.reset(),
                s.dim(),
                s.bar(),
                s.reset(),
            },
        );
        for (list) |item| {
            if (std.mem.indexOfScalar(u8, item.id, '.')) |dot_idx| {
                const pub_part = item.id[0 .. dot_idx + 1];
                const name_part = item.id[dot_idx + 1 ..];
                try out.print(
                    "{s}{s}{s}  {s}{s}{s}{s}{s}{s}{s}@{s}{s}\n",
                    .{
                        s.dim(),
                        s.bar(),
                        s.reset(),
                        s.dim(),
                        pub_part,
                        s.reset(),
                        s.bold(),
                        name_part,
                        s.reset(),
                        s.cyan(),
                        item.version,
                        s.reset(),
                    },
                );
            } else {
                try out.print(
                    "{s}{s}{s}  {s}{s}{s}{s}@{s}{s}\n",
                    .{ s.dim(), s.bar(), s.reset(), s.bold(), item.id, s.reset(), s.cyan(), item.version, s.reset() },
                );
            }
        }
        try out.print("{s}{s}{s}\n", .{ s.dim(), s.barBottom(), s.reset() });
        return;
    }

    if (to_install.items.len > 0) {
        try ui.logStep(out, "Installing extension(s) into shared store...");
        try extensions.installExtensionsToStore(
            arena,
            io,
            environ_map,
            store.extensions_dir,
            to_install.items,
            discovered,
            force_flag,
        );
        const done_msg = try std.fmt.allocPrint(
            arena,
            "Installed {d} extension(s) into shared store.",
            .{to_install.items.len},
        );
        try ui.logDone(out, done_msg);
        return;
    }

    if (to_uninstall.items.len > 0) {
        try out.flush();
        const res = try extensions.uninstallExtensionsFromStore(
            arena,
            io,
            environ_map,
            store.extensions_dir,
            to_uninstall.items,
            discovered,
        );
        if (res.removed.len > 0) {
            var rem_buf: std.ArrayList(u8) = .empty;
            try rem_buf.appendSlice(arena, "Removed: ");
            for (res.removed, 0..) |id, idx| {
                if (idx > 0) {
                    try rem_buf.appendSlice(arena, ", ");
                }
                try rem_buf.appendSlice(arena, id);
            }
            try ui.logDone(out, rem_buf.items);
        }
        if (res.not_found.len > 0) {
            var nf_buf: std.ArrayList(u8) = .empty;
            try nf_buf.appendSlice(arena, "Not found: ");
            for (res.not_found, 0..) |id, idx| {
                if (idx > 0) {
                    try nf_buf.appendSlice(arena, ", ");
                }
                try nf_buf.appendSlice(arena, id);
            }
            try ui.logWarn(out, nf_buf.items);
        }
    }
}

fn handleUnlink(
    arena: Allocator,
    io: Io,
    ui: *tui.Tui,
    out: *Io.Writer,
    p: types.PlatformPaths,
    args: []const []const u8,
) !void {
    const st = (try state_mod.loadState(arena, io, p, null)) orelse return error.NotInitialized;
    const store = try paths.getStorePaths(arena, st.storeDir);
    const discovered = try discovery.discoverIdes(arena, io, p);

    var target_ids: std.ArrayList([]const u8) = .empty;
    var unlink_all = false;

    if (args.len == 0) {
        if (!ui.interactive) {
            return error.MissingUnlinkTarget;
        }
        try ui.intro(out, "syncide unlink", updater.VERSION);

        var managed_ides: std.ArrayList(types.IdeInstallation) = .empty;
        for (discovered) |ide| {
            for (st.managedIdeIds) |mid| {
                if (std.mem.eql(u8, mid, ide.id)) {
                    try managed_ides.append(arena, ide);
                    break;
                }
            }
        }
        if (managed_ides.items.len == 0) {
            try ui.cancelOutro(out, "No linked IDEs found to detach.");
            return;
        }

        var opts = try arena.alloc(tui.MultiSelectOption, managed_ides.items.len);
        for (managed_ides.items, 0..) |ide, idx| {
            opts[idx] = .{
                .label = try std.fmt.allocPrint(arena, "{s} ({s})", .{ ide.name, ide.id }),
                .hint = try formatIdeHintAlloc(arena, ui.style, ide),
                .selected = false,
            };
        }
        const chosen = try ui.multiSelect(arena, out, .{
            .message = "Select linked IDEs to detach into standalone copies",
            .items = opts,
            .required = true,
        });
        for (chosen) |cidx| {
            try target_ids.append(arena, managed_ides.items[cidx].id);
        }
    } else {
        for (args) |a| {
            if (std.ascii.eqlIgnoreCase(a, "all")) {
                unlink_all = true;
                break;
            }
            try target_ids.append(arena, a);
        }
    }

    var detached: std.StringHashMapUnmanaged(void) = .empty;
    for (discovered) |ide| {
        var match = false;
        if (unlink_all) {
            for (st.managedIdeIds) |mid| {
                if (std.mem.eql(u8, mid, ide.id)) {
                    match = true;
                    break;
                }
            }
        } else {
            for (target_ids.items) |tid| {
                if (std.ascii.eqlIgnoreCase(tid, ide.id)) {
                    match = true;
                    break;
                }
            }
        }
        if (match) {
            try linker.unlinkIde(arena, io, ide, store);
            try detached.put(arena, ide.id, {});
            const msg = try std.fmt.allocPrint(
                arena,
                "Detached {s} ({s}) -> standalone copies restored.",
                .{ ide.name, ide.id },
            );
            try ui.logDone(out, msg);
        }
    }

    if (detached.count() == 0) {
        return error.NoMatchingIdeFound;
    }

    var remaining: std.ArrayList([]const u8) = .empty;
    for (st.managedIdeIds) |mid| {
        if (!detached.contains(mid)) {
            try remaining.append(arena, mid);
        }
    }

    try state_mod.saveState(arena, io, p, .{
        .version = 1,
        .storeDir = st.storeDir,
        .primaryIdeId = st.primaryIdeId,
        .managedIdeIds = try remaining.toOwnedSlice(arena),
        .mergeExtensions = st.mergeExtensions,
    });
}

const BackupsSubcommand = enum {
    list,
    create,
    clean,
};

fn appendCreatedZipInfo(
    arena: Allocator,
    io: Io,
    label: []const u8,
    zip_path_opt: ?[]const u8,
    out_list: *std.ArrayList(archive.BackupArchiveInfo),
) !void {
    const zp = zip_path_opt orelse return;
    const st = Io.Dir.cwd().statFile(io, zp, .{ .follow_symlinks = false }) catch return;
    try out_list.append(arena, .{
        .ide_name = label,
        .path = zp,
        .size = st.size,
    });
}

fn handleBackups(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    ui: *tui.Tui,
    environ_map: *const std.process.Environ.Map,
    out: *Io.Writer,
    p: types.PlatformPaths,
    args: []const []const u8,
) !void {
    var force_flag = false;
    var store_arg: ?[]const u8 = null;
    var positionals: std.ArrayList([]const u8) = .empty;

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "-f") or std.mem.eql(u8, arg, "--force")) {
            force_flag = true;
        } else if (std.mem.eql(u8, arg, "--store")) {
            i += 1;
            if (i >= args.len) {
                return error.MissingOptionValue;
            }
            store_arg = try paths.resolveUserInputPath(arena, io, args[i]);
        } else if (arg.len > 0 and arg[0] == '-') {
            return error.UnknownOption;
        } else {
            try positionals.append(arena, arg);
        }
    }

    var action: BackupsSubcommand = .list;
    var filter_slice: []const []const u8 = &.{};

    if (positionals.items.len > 0) {
        const sub = positionals.items[0];
        filter_slice = positionals.items[1..];
        if (std.ascii.eqlIgnoreCase(sub, "create") or
            std.ascii.eqlIgnoreCase(sub, "new") or
            std.ascii.eqlIgnoreCase(sub, "make") or
            std.ascii.eqlIgnoreCase(sub, "add"))
        {
            action = .create;
        } else if (std.ascii.eqlIgnoreCase(sub, "clean") or
            std.ascii.eqlIgnoreCase(sub, "rm") or
            std.ascii.eqlIgnoreCase(sub, "remove") or
            std.ascii.eqlIgnoreCase(sub, "delete") or
            std.ascii.eqlIgnoreCase(sub, "prune") or
            std.ascii.eqlIgnoreCase(sub, "clear"))
        {
            action = .clean;
        } else if (std.ascii.eqlIgnoreCase(sub, "list") or std.ascii.eqlIgnoreCase(sub, "ls")) {
            action = .list;
        } else {
            return error.UnknownBackupsAction;
        }
    }

    const st_opt = try state_mod.loadState(arena, io, p, store_arg);
    const effective_store_dir: ?[]const u8 = store_arg orelse if (st_opt) |s| s.storeDir else null;
    const discovered = try discovery.discoverIdes(arena, io, p);
    const s = ui.style;

    var all_mode = (filter_slice.len == 0);
    for (filter_slice) |flt| {
        if (std.ascii.eqlIgnoreCase(flt, "all")) {
            all_mode = true;
            break;
        }
    }

    var include_store = false;
    var targets: std.ArrayList(types.IdeInstallation) = .empty;

    if (all_mode) {
        include_store = (effective_store_dir != null);
        try targets.appendSlice(arena, discovered);
    } else {
        for (filter_slice) |flt| {
            if (std.ascii.eqlIgnoreCase(flt, "store")) {
                include_store = true;
            }
        }
        for (discovered) |ide| {
            for (filter_slice) |flt| {
                if (std.ascii.eqlIgnoreCase(ide.id, flt)) {
                    try targets.append(arena, ide);
                    break;
                }
            }
        }
        if (!include_store and targets.items.len == 0) {
            return error.NoMatchingIdeFound;
        }
    }

    try ui.intro(out, "syncide backups", updater.VERSION);

    switch (action) {
        .list => {
            const scan_store = if (include_store) effective_store_dir else null;
            const backups = try archive.findBackups(arena, io, targets.items, scan_store);
            if (backups.len == 0) {
                try ui.cancelOutro(out, "No syncide backup archives (.zip) found.");
                return;
            }

            var total_bytes: u64 = 0;
            for (backups) |b| {
                total_bytes += b.size;
            }
            var total_buf: [32]u8 = undefined;
            const total_str = paths.formatBytesBuf(total_bytes, &total_buf);
            try out.print(
                "{s}{s}{s}  Found {s}{d}{s} backup archive(s) ({s}{s}{s} total):\n{s}{s}{s}\n",
                .{
                    s.dim(),
                    s.bar(),
                    s.reset(),
                    s.boldCyan(),
                    backups.len,
                    s.reset(),
                    s.bold(),
                    total_str,
                    s.reset(),
                    s.dim(),
                    s.bar(),
                    s.reset(),
                },
            );
            for (backups) |b| {
                var sz_buf: [32]u8 = undefined;
                const sz_str = paths.formatBytesBuf(b.size, &sz_buf);
                try out.print(
                    "{s}{s}{s}  {s}[{s:>8}]{s} {s}\n",
                    .{ s.dim(), s.bar(), s.reset(), s.cyan(), sz_str, s.reset(), b.path },
                );
            }
            try out.print("{s}{s}{s}\n", .{ s.dim(), s.barBottom(), s.reset() });
        },
        .clean => {
            const scan_store = if (include_store) effective_store_dir else null;
            const backups = try archive.findBackups(arena, io, targets.items, scan_store);
            if (backups.len == 0) {
                try ui.cancelOutro(out, "No syncide backup archives (.zip) found.");
                return;
            }

            var total_bytes: u64 = 0;
            for (backups) |b| {
                total_bytes += b.size;
            }

            var total_buf: [32]u8 = undefined;
            const total_str = paths.formatBytesBuf(total_bytes, &total_buf);
            try out.print(
                "{s}{s}{s}  Found {s}{d}{s} backup archive(s) ({s}{s}{s} total):\n",
                .{
                    s.dim(),
                    s.bar(),
                    s.reset(),
                    s.boldYellow(),
                    backups.len,
                    s.reset(),
                    s.bold(),
                    total_str,
                    s.reset(),
                },
            );

            for (backups) |b| {
                var sz_buf: [32]u8 = undefined;
                const sz_str = paths.formatBytesBuf(b.size, &sz_buf);
                try out.print(
                    "{s}{s}{s}    {s}-{s} {s}[{s:>8}]{s} {s}{s}{s}\n",
                    .{
                        s.dim(),
                        s.bar(),
                        s.reset(),
                        s.red(),
                        s.reset(),
                        s.yellow(),
                        sz_str,
                        s.reset(),
                        s.dim(),
                        b.path,
                        s.reset(),
                    },
                );
            }
            try out.print("{s}{s}{s}\n", .{ s.dim(), s.bar(), s.reset() });
            try out.flush();

            if (!force_flag) {
                const prompt_msg = try std.fmt.allocPrint(
                    arena,
                    "Permanently delete {d} backup archive(s) ({s})?",
                    .{ backups.len, total_str },
                );
                if (!(try ui.confirm(arena, out, .{
                    .message = prompt_msg,
                    .initial_value = false,
                }))) {
                    try ui.cancelOutro(out, "Aborted. Backups kept intact.");
                    return;
                }
            }

            const res = archive.deleteBackupArchives(io, backups);
            var freed_buf: [32]u8 = undefined;
            const freed_str = paths.formatBytesBuf(res.freed_bytes, &freed_buf);
            if (res.failed_count > 0) {
                const warn_msg = try std.fmt.allocPrint(
                    arena,
                    "Failed to delete {d} archive(s).",
                    .{res.failed_count},
                );
                try ui.logWarn(out, warn_msg);
            }
            const done_msg = try std.fmt.allocPrint(
                arena,
                "Deleted {d} backup archive(s), freed {s}.",
                .{ res.deleted_count, freed_str },
            );
            try ui.outro(out, done_msg);
        },
        .create => {
            try ui.logStep(out, "Creating compressed .zip backups...");

            const ts = try archive.makeTimestampSlugAlloc(arena, io);
            const sp_opt: ?types.StorePaths = if (effective_store_dir) |sd|
                try paths.getStorePaths(arena, sd)
            else
                null;

            var created: std.ArrayList(archive.BackupArchiveInfo) = .empty;

            if (all_mode) {
                if (sp_opt) |sp| {
                    {
                        var prog = tui.ProgressLine.init(io, out, s, ui.live_output, "Shared store (user)");
                        errdefer prog.abortClean();
                        const st_user = try archive.backupStoreUserConfigProgress(arena, gpa, io, environ_map, sp, ts, &prog);
                        if (st_user != null) {
                            prog.finish("Backed up shared store user config");
                        } else {
                            prog.abortClean();
                        }
                        try appendCreatedZipInfo(arena, io, "shared store", st_user, &created);
                    }

                    {
                        var prog = tui.ProgressLine.init(io, out, s, ui.live_output, "Shared store (extensions)");
                        errdefer prog.abortClean();
                        const st_ext = try archive.backupStoreExtensionsProgress(arena, gpa, io, environ_map, sp, ts, &prog);
                        if (st_ext != null) {
                            prog.finish("Backed up shared store extensions");
                        } else {
                            prog.abortClean();
                        }
                        try appendCreatedZipInfo(arena, io, "shared store", st_ext, &created);
                    }

                    for (targets.items, 0..) |ide, idx| {
                        const rep = linker.inspectIdeLinks(arena, io, ide, sp);
                        const skip_shared = rep.settings_state == .linked or
                            rep.settings_state == .hardlinked or
                            rep.keybindings_state == .linked or
                            rep.keybindings_state == .hardlinked;

                        const lbl = try std.fmt.allocPrint(arena, "[{d}/{d}] {s}", .{ idx + 1, targets.items.len, ide.name });
                        var prog = tui.ProgressLine.init(io, out, s, ui.live_output, lbl);
                        errdefer prog.abortClean();

                        const u_zip = try archive.backupIdeUserConfigCustomProgress(
                            arena,
                            gpa,
                            io,
                            environ_map,
                            ide,
                            ts,
                            false,
                            skip_shared,
                            &prog,
                        );
                        try appendCreatedZipInfo(arena, io, ide.name, u_zip, &created);

                        const e_zip = try archive.backupIdeExtensionsCustomProgress(
                            arena,
                            gpa,
                            io,
                            environ_map,
                            ide,
                            sp,
                            ts,
                            false,
                            &prog,
                        );
                        try appendCreatedZipInfo(arena, io, ide.name, e_zip, &created);

                        if (u_zip != null or e_zip != null) {
                            prog.finish(lbl);
                        } else {
                            prog.abortClean();
                        }
                    }
                } else {
                    for (targets.items, 0..) |ide, idx| {
                        const lbl = try std.fmt.allocPrint(arena, "[{d}/{d}] {s}", .{ idx + 1, targets.items.len, ide.name });
                        var prog = tui.ProgressLine.init(io, out, s, ui.live_output, lbl);
                        errdefer prog.abortClean();

                        prog.setLabel(try std.fmt.allocPrint(arena, "{s} (user)", .{lbl}));
                        const u_zip = try archive.backupIdeUserConfigProgress(arena, gpa, io, environ_map, ide, ts, &prog);
                        try appendCreatedZipInfo(arena, io, ide.name, u_zip, &created);

                        prog.setLabel(try std.fmt.allocPrint(arena, "{s} (extensions)", .{lbl}));
                        const e_zip = try archive.backupIdeExtensionsProgress(arena, gpa, io, environ_map, ide, ts, &prog);
                        try appendCreatedZipInfo(arena, io, ide.name, e_zip, &created);

                        if (u_zip != null or e_zip != null) {
                            prog.finish(lbl);
                        } else {
                            prog.abortClean();
                        }
                    }
                }
            } else {
                if (include_store) {
                    const sp = sp_opt orelse return error.NotInitialized;
                    var prog = tui.ProgressLine.init(io, out, s, ui.live_output, "Shared store");
                    errdefer prog.abortClean();

                    prog.setLabel("Shared store (user)");
                    const st_user = try archive.backupStoreUserConfigProgress(arena, gpa, io, environ_map, sp, ts, &prog);
                    try appendCreatedZipInfo(arena, io, "shared store", st_user, &created);

                    prog.setLabel("Shared store (extensions)");
                    const st_ext = try archive.backupStoreExtensionsProgress(arena, gpa, io, environ_map, sp, ts, &prog);
                    try appendCreatedZipInfo(arena, io, "shared store", st_ext, &created);

                    if (st_user != null or st_ext != null) {
                        prog.finish("Shared store");
                    } else {
                        prog.abortClean();
                    }
                }

                for (targets.items, 0..) |ide, idx| {
                    const lbl = try std.fmt.allocPrint(arena, "[{d}/{d}] {s}", .{ idx + 1, targets.items.len, ide.name });
                    var prog = tui.ProgressLine.init(io, out, s, ui.live_output, lbl);
                    errdefer prog.abortClean();

                    prog.setLabel(try std.fmt.allocPrint(arena, "{s} (user)", .{lbl}));
                    const u_zip = try archive.backupIdeUserConfigCustomProgress(
                        arena,
                        gpa,
                        io,
                        environ_map,
                        ide,
                        ts,
                        true,
                        false,
                        &prog,
                    );
                    try appendCreatedZipInfo(arena, io, ide.name, u_zip, &created);

                    prog.setLabel(try std.fmt.allocPrint(arena, "{s} (extensions)", .{lbl}));
                    const e_zip = try archive.backupIdeExtensionsCustomProgress(
                        arena,
                        gpa,
                        io,
                        environ_map,
                        ide,
                        sp_opt,
                        ts,
                        true,
                        &prog,
                    );
                    try appendCreatedZipInfo(arena, io, ide.name, e_zip, &created);

                    if (u_zip != null or e_zip != null) {
                        prog.finish(lbl);
                    } else {
                        prog.abortClean();
                    }
                }
            }

            if (created.items.len == 0) {
                try ui.cancelOutro(out, "No configurations or extensions found to back up.");
                return;
            }

            var total_bytes: u64 = 0;
            for (created.items) |item| {
                total_bytes += item.size;
            }
            var total_buf: [32]u8 = undefined;
            const total_str = paths.formatBytesBuf(total_bytes, &total_buf);
            for (created.items) |item| {
                var sz_buf: [32]u8 = undefined;
                const sz_str = paths.formatBytesBuf(item.size, &sz_buf);
                try out.print(
                    "{s}{s}{s}  {s}+{s} {s}[{s:>8}]{s} {s}\n",
                    .{ s.dim(), s.bar(), s.reset(), s.green(), s.reset(), s.cyan(), sz_str, s.reset(), item.path },
                );
            }
            try out.print("{s}{s}{s}\n", .{ s.dim(), s.bar(), s.reset() });
            const outro_msg = try std.fmt.allocPrint(
                arena,
                "Created {d} backup archive(s) ({s} total).",
                .{ created.items.len, total_str },
            );
            try ui.outro(out, outro_msg);
        },
    }
}

fn handleUpdate(
    arena: Allocator,
    io: Io,
    ui: *tui.Tui,
    environ_map: *const std.process.Environ.Map,
    out: *Io.Writer,
    args: []const []const u8,
) !void {
    var opts: updater.UpdateOptions = .{};

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "-f") or std.mem.eql(u8, arg, "--force")) {
            opts.force = true;
        } else if (std.mem.eql(u8, arg, "--check")) {
            opts.check_only = true;
        } else if (std.mem.eql(u8, arg, "--version")) {
            i += 1;
            if (i >= args.len) {
                return error.MissingOptionValue;
            }
            opts.target_version = args[i];
        } else {
            return error.UnknownOption;
        }
    }

    try ui.intro(out, "syncide update", updater.VERSION);
    try updater.runSelfUpdate(arena, io, environ_map, out, opts);
}

fn handleUninstall(
    arena: Allocator,
    io: Io,
    ui: *tui.Tui,
    environ_map: *const std.process.Environ.Map,
    out: *Io.Writer,
    p: types.PlatformPaths,
    args: []const []const u8,
) !void {
    var force_flag = false;
    var store_arg: ?[]const u8 = null;
    var explicit_mode: ?uninstaller.RestoreMode = null;

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "-f") or std.mem.eql(u8, arg, "--force")) {
            force_flag = true;
        } else if (std.mem.eql(u8, arg, "--rollback") or std.mem.eql(u8, arg, "-1")) {
            explicit_mode = .rollback_backups;
        } else if (std.mem.eql(u8, arg, "--duplicate") or
            std.mem.eql(u8, arg, "--keep-shared") or
            std.mem.eql(u8, arg, "-2"))
        {
            explicit_mode = .duplicate_shared;
        } else if (std.mem.eql(u8, arg, "--store")) {
            i += 1;
            if (i >= args.len) {
                return error.MissingOptionValue;
            }
            store_arg = try paths.resolveUserInputPath(arena, io, args[i]);
        } else {
            return error.UnknownOption;
        }
    }

    const s = ui.style;
    const exe_path = try std.process.executablePathAlloc(io, arena);
    const plan = try uninstaller.inspectUninstallPlan(arena, io, p, store_arg);

    try ui.intro(out, "syncide uninstall", updater.VERSION);
    try out.print(
        "{s}{s}{s}  {s}Binary:{s}      {s}{s}{s}\n",
        .{ s.dim(), s.bar(), s.reset(), s.dim(), s.reset(), s.cyan(), exe_path, s.reset() },
    );
    if (plan.store_dir) |sd| {
        try out.print(
            "{s}{s}{s}  {s}Store:{s}       {s}{s}{s}\n",
            .{ s.dim(), s.bar(), s.reset(), s.dim(), s.reset(), s.cyan(), sd, s.reset() },
        );
    }
    if (plan.linked_ides.len > 0) {
        try out.print(
            "{s}{s}{s}  {s}Linked IDEs:{s} ",
            .{ s.dim(), s.bar(), s.reset(), s.dim(), s.reset() },
        );
        for (plan.linked_ides, 0..) |ide, idx| {
            if (idx > 0) {
                try out.print("{s}, {s}", .{ s.dim(), s.reset() });
            }
            try out.print("{s}{s}{s}", .{ s.bold(), ide.name, s.reset() });
        }
        try out.print(
            " {s}({d} IDE .zip backup(s) found){s}\n{s}{s}{s}\n",
            .{ s.dim(), plan.ide_backup_count, s.reset(), s.dim(), s.bar(), s.reset() },
        );
    } else {
        try out.print(
            "{s}{s}{s}  {s}Linked IDEs:{s} none\n{s}{s}{s}\n",
            .{ s.dim(), s.bar(), s.reset(), s.dim(), s.reset(), s.dim(), s.bar(), s.reset() },
        );
    }
    try out.flush();

    var mode: uninstaller.RestoreMode = explicit_mode orelse .rollback_backups;

    if (plan.linked_ides.len > 0 and explicit_mode == null and !force_flag) {
        const mode_items = [_]tui.SelectOption{
            .{
                .label = "Rollback from .zip backups",
                .hint = "default",
                .description = "Unpack each IDE's .zip archive if present; fallback to shared copy if missing",
            },
            .{
                .label = "Duplicate shared config",
                .hint = "standalone copies",
                .description = "Keep current unified settings, keybindings & extensions duplicated in every IDE",
            },
        };
        const choice_idx = try ui.select(arena, out, .{
            .message = "Choose how linked IDEs should be restored before uninstalling",
            .items = &mode_items,
            .initial_index = 0,
        });
        mode = if (choice_idx == 0) .rollback_backups else .duplicate_shared;
    }

    if (!force_flag) {
        const mode_desc = switch (mode) {
            .rollback_backups => "rollback from .zip backups where available",
            .duplicate_shared => "duplicate current shared config everywhere",
        };
        const confirm_q = if (plan.linked_ides.len > 0)
            try std.fmt.allocPrint(
                arena,
                "Proceed with full syncide uninstall ({s})?",
                .{mode_desc},
            )
        else
            "Proceed with removing syncide binary, store, and PATH entry?";

        if (!(try ui.confirm(arena, out, .{
            .message = confirm_q,
            .initial_value = false,
        }))) {
            try ui.cancelOutro(out, "Aborted. syncide kept intact.");
            return;
        }
    }

    if (plan.linked_ides.len > 0) {
        switch (mode) {
            .rollback_backups => {
                try ui.logStep(out, "Restoring IDEs from .zip backups (fallback: shared copies)...");
            },
            .duplicate_shared => {
                try ui.logStep(out, "Duplicating current shared configuration into all IDEs...");
            },
        }
    }

    const res = try uninstaller.restoreIdesAndRemoveStore(arena, io, p, store_arg, mode);
    for (res.outcomes) |item| {
        const u_label = if (item.user_from_backup) ".zip backup" else "shared copy";
        const e_label = if (item.ext_from_backup) ".zip backup" else "shared copy";
        try out.print(
            "{s}{s}{s}  {s}+{s} {s}{s}{s} ({s}): user={s}{s}{s}, extensions={s}{s}{s}\n",
            .{
                s.dim(),
                s.bar(),
                s.reset(),
                s.green(),
                s.reset(),
                s.bold(),
                item.ide_name,
                s.reset(),
                item.ide_id,
                s.cyan(),
                u_label,
                s.reset(),
                s.cyan(),
                e_label,
                s.reset(),
            },
        );
    }

    for (res.removed_store_dirs) |sd| {
        const sd_msg = try std.fmt.allocPrint(arena, "Removed store directory: {s}", .{sd});
        try ui.logDone(out, sd_msg);
    }
    for (res.warnings) |w| {
        try ui.logWarn(out, w);
    }

    if (uninstaller.cleanSystemPath(arena, io, environ_map, p, exe_path)) {
        try ui.logDone(out, "Cleaned syncide from user PATH.");
    }

    try uninstaller.scheduleOrRemoveBinary(arena, io, environ_map, exe_path);
    const done_msg = try std.fmt.allocPrint(arena, "Uninstalled syncide ({s}).", .{exe_path});
    try ui.outro(out, done_msg);
}

fn handleMenu(
    arena: Allocator,
    gpa: Allocator,
    io: Io,
    ui: *tui.Tui,
    environ_map: *const std.process.Environ.Map,
    out: *Io.Writer,
    p: types.PlatformPaths,
) !void {
    try ui.intro(out, "syncide", updater.VERSION);

    const menu_items = [_]tui.SelectOption{
        .{ .label = "Configure / link IDEs", .hint = "syncide init", .description = "Choose IDEs, primary config, create .zip backups & link" },
        .{ .label = "Inspect IDE link status", .hint = "syncide status", .description = "View discovered IDEs, link health & shared extension count" },
        .{ .label = "Sync & repair links", .hint = "syncide sync", .description = "Repair broken links and reconcile extensions.json" },
        .{ .label = "Create .zip backups", .hint = "syncide backups create", .description = "Archive current configs & extensions with paths printed" },
        .{ .label = "List .zip backups", .hint = "syncide backups list", .description = "Inspect existing syncide backup archives and sizes" },
        .{ .label = "Clean .zip backups", .hint = "syncide backups clean", .description = "Delete backup archives to free disk space" },
        .{ .label = "List shared extensions", .hint = "syncide extension list", .description = "Display all extensions installed in central store" },
        .{ .label = "Detach (unlink) IDEs", .hint = "syncide unlink", .description = "Restore selected IDEs back to standalone copies" },
        .{ .label = "Update syncide", .hint = "syncide update", .description = "Check GitHub Releases and self-update binary" },
        .{ .label = "Uninstall syncide", .hint = "syncide uninstall", .description = "Rollback backups or duplicate shared config & remove syncide" },
    };

    const choice = try ui.select(arena, out, .{
        .message = "What would you like to do?",
        .items = &menu_items,
        .initial_index = 0,
    });

    switch (choice) {
        0 => try handleInit(arena, gpa, io, ui, environ_map, out, p, &.{}),
        1 => {
            const ides = try discovery.discoverIdes(arena, io, p);
            try printStatusTable(arena, io, ui, out, p, ides);
        },
        2 => try handleSync(arena, gpa, io, ui, environ_map, out, p, &.{}),
        3 => try handleBackups(arena, gpa, io, ui, environ_map, out, p, &.{"create"}),
        4 => try handleBackups(arena, gpa, io, ui, environ_map, out, p, &.{"list"}),
        5 => try handleBackups(arena, gpa, io, ui, environ_map, out, p, &.{"clean"}),
        6 => try handleExtension(arena, io, ui, environ_map, out, p, &.{"list"}),
        7 => try handleUnlink(arena, io, ui, out, p, &.{}),
        8 => try handleUpdate(arena, io, ui, environ_map, out, &.{}),
        9 => try handleUninstall(arena, io, ui, environ_map, out, p, &.{}),
        else => {},
    }
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const gpa = init.gpa;
    const io = init.io;

    updater.cleanupOldExecutable(arena, io);

    const raw_args = try init.minimal.args.toSlice(arena);
    const cli_args = if (raw_args.len > 1) raw_args[1..] else &[_][]const u8{};

    var stdout_buf: [4096]u8 = undefined;
    var stdout_fw: Io.File.Writer = .initStreaming(.stdout(), io, &stdout_buf);
    const out = &stdout_fw.interface;
    var ui = tui.Tui.init(io, init.environ_map);
    const s = ui.style;

    for (cli_args) |a| {
        if (std.mem.eql(u8, a, "-h") or std.mem.eql(u8, a, "--help") or std.mem.eql(u8, a, "help")) {
            try printHelp(&ui, out);
            try out.flush();
            return;
        }
    }

    if (cli_args.len == 1 and
        (std.mem.eql(u8, cli_args[0], "-v") or
            std.mem.eql(u8, cli_args[0], "--version") or
            std.ascii.eqlIgnoreCase(cli_args[0], "version")))
    {
        try out.print("syncide {s}\n", .{updater.VERSION});
        try out.flush();
        return;
    }

    const p = try paths.resolvePlatformPaths(arena, init.environ_map, .{});
    const cmd = if (cli_args.len > 0) cli_args[0] else "status";
    const rest = if (cli_args.len > 1) cli_args[1..] else &[_][]const u8{};

    const runResult: anyerror!void = blk: {
        if (std.ascii.eqlIgnoreCase(cmd, "init") or std.ascii.eqlIgnoreCase(cmd, "setup")) {
            break :blk handleInit(arena, gpa, io, &ui, init.environ_map, out, p, rest);
        } else if (std.ascii.eqlIgnoreCase(cmd, "menu") or
            std.ascii.eqlIgnoreCase(cmd, "ui") or
            std.ascii.eqlIgnoreCase(cmd, "interactive"))
        {
            break :blk handleMenu(arena, gpa, io, &ui, init.environ_map, out, p);
        } else if (std.ascii.eqlIgnoreCase(cmd, "status") or std.ascii.eqlIgnoreCase(cmd, "scan")) {
            const ides = try discovery.discoverIdes(arena, io, p);
            break :blk printStatusTable(arena, io, &ui, out, p, ides);
        } else if (std.ascii.eqlIgnoreCase(cmd, "sync")) {
            break :blk handleSync(arena, gpa, io, &ui, init.environ_map, out, p, rest);
        } else if (std.ascii.eqlIgnoreCase(cmd, "extension") or
            std.ascii.eqlIgnoreCase(cmd, "extensions") or
            std.ascii.eqlIgnoreCase(cmd, "ext"))
        {
            break :blk handleExtension(arena, io, &ui, init.environ_map, out, p, rest);
        } else if (std.ascii.eqlIgnoreCase(cmd, "backups") or std.ascii.eqlIgnoreCase(cmd, "backup")) {
            break :blk handleBackups(arena, gpa, io, &ui, init.environ_map, out, p, rest);
        } else if (std.ascii.eqlIgnoreCase(cmd, "update") or
            std.ascii.eqlIgnoreCase(cmd, "self-update") or
            std.ascii.eqlIgnoreCase(cmd, "upgrade"))
        {
            break :blk handleUpdate(arena, io, &ui, init.environ_map, out, rest);
        } else if (std.ascii.eqlIgnoreCase(cmd, "uninstall") or std.ascii.eqlIgnoreCase(cmd, "self-uninstall")) {
            break :blk handleUninstall(arena, io, &ui, init.environ_map, out, p, rest);
        } else if (std.ascii.eqlIgnoreCase(cmd, "unlink")) {
            break :blk handleUnlink(arena, io, &ui, out, p, rest);
        } else {
            try out.flush();
            std.debug.print(
                "{s}{s} Error:{s} Unknown command '{s}'. Run '{s}syncide --help{s}' for usage.\n",
                .{ s.boldRed(), s.cross(), s.reset(), cmd, s.cyan(), s.reset() },
            );
            std.process.exit(1);
        }
    };

    runResult catch |err| {
        if (err == error.Cancelled) {
            try ui.cancelOutro(out, "Operation cancelled.");
            std.process.exit(130);
        }
        if (err == error.EndOfInput) {
            try ui.cancelOutro(out, "Aborted (end of input).");
            std.process.exit(1);
        }
        try out.flush();
        if (err == error.NotInitialized) {
            std.debug.print(
                "{s}{s} Error:{s} syncide is not initialized yet. Run '{s}syncide init{s}' first.\n",
                .{ s.boldRed(), s.cross(), s.reset(), s.cyan(), s.reset() },
            );
        } else if (err == error.UnknownBackupsAction) {
            std.debug.print(
                "{s}{s} Error:{s} Unknown backups subcommand. Expected 'create', 'clean', or 'list'.\n",
                .{ s.boldRed(), s.cross(), s.reset() },
            );
        } else if (err == error.UpdatePermissionDenied or err == error.UninstallPermissionDenied) {
            std.debug.print(
                "{s}{s} Error:{s} Permission denied modifying syncide executable. Re-run from an elevated terminal (or sudo).\n",
                .{ s.boldRed(), s.cross(), s.reset() },
            );
        } else if (err == error.ChecksumMismatch) {
            std.debug.print(
                "{s}{s} Error:{s} SHA-256 checksum verification failed! Aborting update.\n",
                .{ s.boldRed(), s.cross(), s.reset() },
            );
        } else {
            std.debug.print(
                "{s}{s} Error:{s} {s}\n",
                .{ s.boldRed(), s.cross(), s.reset(), @errorName(err) },
            );
        }
        std.process.exit(1);
    };

    try out.flush();
}
