// VaultDesk interface. All machine work goes through vaultdesk-engine.
string engine;

const string CSS = """
window, list, row { background: #ffffff; color: #1f2633; font-size: 13px; }
label, image { color: #1f2633; } .dim-label { color: #5d6778; } .title { font-size: 18px; font-weight: bold; }
button { background: #ffffff; background-image: none; color: #1f2633; border: 1px solid #d5d9e0; border-radius: 6px; box-shadow: none; text-shadow: none; }
button:hover { background: #eef0f4; }
headerbar { background: #ffffff; background-image: none; border-bottom: 1px solid #e6e8ec; min-height: 40px; box-shadow: none; }
headerbar label, headerbar image { color: #1f2633; }
window, entry, button { font-family: Inter, "Noto Sans", sans-serif; }
entry { background: #ffffff; color: #1f2633; border: 1px solid #d5d9e0; border-radius: 6px; }
progressbar progress { background: #1f2633; background-image: none; } button.flat { border-color: transparent; }
button.primary, button.primary label { background: #1f2633; color: #ffffff; }
.rail { border-right: 1px solid #e6e8ec; } row { border-bottom: 1px solid #eef0f4; }
.panel { background: #ffffff; border-right: 1px solid #e6e8ec; padding: 12px; }
""";

void style () {
    var p = new Gtk.CssProvider ();
    try { p.load_from_data (CSS); } catch (Error e) { warning (e.message); }
    Gtk.StyleContext.add_provider_for_screen (Gdk.Screen.get_default (), p, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
}

Gtk.Button text_button (string label, bool primary = false) {
    var b = new Gtk.Button.with_label (label);
    if (primary) b.get_style_context ().add_class ("primary");
    return b;
}

Gtk.ComboBoxText net_box (string now) {
    var c = new Gtk.ComboBoxText ();
    c.append ("nat", "NAT (internet)");
    c.append ("isolated", "Isolated");
    c.append ("offline", "Offline");
    c.append ("bridged", "Bridged (br0)");
    c.active_id = now == "" ? "nat" : now;
    return c;
}

Subprocess spawn (string[] args) throws Error {
    string[] argv = { engine };
    foreach (var a in args) argv += a;
    return new Subprocess.newv (argv, SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
}

void show_error (Gtk.Window? parent, string text) {
    var d = new Gtk.MessageDialog (parent, Gtk.DialogFlags.MODAL, Gtk.MessageType.ERROR, Gtk.ButtonsType.CLOSE, "%s", text.strip ());
    d.run ();
    d.destroy ();
}

string call (Gtk.Window? parent, string[] args, string? input = null) {
    if (args[0] != "list" && args[0] != "sock" && args[0] != "downloads" && !(args[0] == "share" && args.length == 2)) {
        var log = FileStream.open (Environment.get_home_dir () + "/.vaultdesk-activity", "a");
        if (log != null) log.printf ("%s  %s\n", new DateTime.now_local ().format ("%d %b %H:%M"), string.joinv (" ", args));
    }
    try {
        var p = spawn (args);
        string output, errors;
        p.communicate_utf8 (input, null, out output, out errors);
        if (p.get_successful ()) return output;
        show_error (parent, errors);
    } catch (Error e) { show_error (parent, e.message); }
    return "";
}

// Same stroke icons as the mockups.
Gtk.Image glyph (string name) {
    string d;
    switch (name) {
        case "media-playback-start-symbolic": d = "M7 5l12 7-12 7z"; break;
        case "media-playback-pause-symbolic": d = "M8 5v14M16 5v14"; break;
        case "system-shutdown-symbolic": d = "M12 3v9M6.5 7a8 8 0 1 0 11 0"; break;
        case "view-fullscreen-symbolic": d = "M4 9V4h5M15 4h5v5M20 15v5h-5M9 20H4v-5"; break;
        case "view-list-symbolic": d = "M4 5h16v14H4zM9 5v14"; break;
        case "video-display-symbolic": d = "M4 5h16v11H4zM8 20h8"; break;
        case "user-trash-symbolic": d = "M5 7h14M9 7V4h6v3M7 7l1 13h8l1-13"; break;
        case "process-stop-symbolic": d = "M6 6l12 12M18 6L6 18"; break;
        case "back": d = "M15 5l-7 7 7 7"; break;
        case "plus": d = "M12 5v14M5 12h14"; break;
        case "disc": d = "M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18zM12 10a2 2 0 1 0 0 4a2 2 0 1 0 0-4z"; break;
        case "log": d = "M3 12h4l3-7 4 14 3-7h4"; break;
        case "restart": d = "M20 12a8 8 0 1 1-3-6M17 2v5h-5"; break;
        case "keys": d = "M3 7h18v10H3zM7 14h10"; break;
        default: d = "M10.3 3h3.4l.5 2.4 1.7 1 2.3-.8 1.7 3-1.8 1.6v1.6l1.8 1.6-1.7 3-2.3-.8-1.7 1-.5 2.4h-3.4l-.5-2.4-1.7-1-2.3.8-1.7-3 1.8-1.6v-1.6L4.1 8.6l1.7-3 2.3.8 1.7-1zM12 9a3 3 0 1 0 0 6a3 3 0 1 0 0-6z"; break;
    }
    var svg = @"<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16' viewBox='0 0 24 24' fill='none' stroke='#1f2633' stroke-width='1.6' stroke-linecap='round' stroke-linejoin='round'><path d='$d'/></svg>";
    try {
        var loader = new Gdk.PixbufLoader.with_type ("svg");
        loader.write (svg.data);
        loader.close ();
        return new Gtk.Image.from_pixbuf (loader.get_pixbuf ());
    } catch (Error e) { return new Gtk.Image.from_icon_name (name, Gtk.IconSize.MENU); }
}

void pactl_apply (bool on, int volume, HashTable<string, int>? fresh = null) {
    try {
        string output;
        new Subprocess (SubprocessFlags.STDOUT_PIPE, "pactl", "list", "sink-inputs").communicate_utf8 (null, null, out output, null);
        string id = "";
        foreach (var line in output.split ("\n")) {
            if (line.has_prefix ("Sink Input #")) id = line.substring (12);
            if (line.contains (@"application.process.id = \"$((int) Posix.getpid ())\"")) {
                if (fresh != null) {
                    // A new stream may start muted: apply the panel state to it a few times.
                    if (fresh.lookup (id) >= 3) continue;
                    fresh.insert (id, fresh.lookup (id) + 1);
                }
                new Subprocess (SubprocessFlags.NONE, "pactl", "set-sink-input-mute", id, on ? "0" : "1");
                new Subprocess (SubprocessFlags.NONE, "pactl", "set-sink-input-volume", id, @"$volume%");
            }
        }
    } catch (Error e) { warning (e.message); }
}

Gtk.Label heading_label (string text) {
    var l = new Gtk.Label (null);
    l.set_markup ("<b>" + text + "</b>");
    l.xalign = 0;
    return l;
}

Gtk.Button tool (string name, string tip) {
    var b = new Gtk.Button ();
    b.add (glyph (name));
    b.tooltip_text = tip;
    b.get_style_context ().add_class ("flat");
    return b;
}

// Asks the guest to power off, and offers to force it if it does not answer.
void shut_down (Gtk.Window parent, string name) {
    call (parent, { "shutdown", name });
    Timeout.add_seconds (20, () => {
        var still = false;
        foreach (var line in call (null, { "list" }).split ("\n")) {
            var f = line.split ("\t");
            if (f.length > 4 && f[0] == name && f[4] != "off") still = true;
        }
        if (still) {
            var d = new Gtk.MessageDialog (null, Gtk.DialogFlags.MODAL, Gtk.MessageType.QUESTION, Gtk.ButtonsType.YES_NO,
                "%s did not shut down. Force it off? Unsaved work in it is lost.", name);
            if (d.run () == Gtk.ResponseType.YES) call (null, { "kill", name });
            d.destroy ();
        }
        return false;
    });
}

class Viewer : Gtk.Window {
    Spice.Session session = new Spice.Session ();
    Gtk.Box body = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
    Gtk.Box bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
    bool full = false;
    bool pinned = false;
    Gtk.Revealer? exit_bar = null;
    int misses = 0;
    Spice.Display? view = null;

    public Viewer (string name) {
        title = name;
        set_default_size (1024, 720);
        var pause = tool ("media-playback-pause-symbolic", "Pause or resume");
        var off = tool ("system-shutdown-symbolic", "Shut down");
        var fs = tool ("view-fullscreen-symbolic", "Full screen (Ctrl+Alt+F)");
        bool paused = false;
        pause.clicked.connect (() => { call (this, { paused ? "resume" : "pause", name }); paused = !paused; });
        off.clicked.connect (() => shut_down (this, name));
        fs.clicked.connect (toggle_full);
        var back = tool ("back", "Machines");
        back.clicked.connect (() => destroy ());
        var info = new Gtk.Label ("Running");
        info.get_style_context ().add_class ("dim-label");
        bar.margin = 4;
        bar.pack_start (back, false, false);
        bar.pack_start (heading_label (name), false, false);
        bar.pack_start (info, false, false, 6);
        bar.pack_end (pause, false, false);
        bar.pack_end (off, false, false);
        bar.reorder_child (off, 0);
        bar.pack_end (fs, false, false);
        bar.reorder_child (fs, 0);
        body.pack_start (bar, false, false);
        var stage = new Gtk.Overlay ();
        var screen = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        stage.add (screen);
        var slide = new Gtk.Revealer ();
        slide.transition_type = Gtk.RevealerTransitionType.SLIDE_RIGHT;
        slide.halign = Gtk.Align.START;
        var side = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
        side.border_width = 0;
        side.width_request = 200;
        side.get_style_context ().add_class ("panel");
        var folder = new Gtk.FileChooserButton ("Shared folder", Gtk.FileChooserAction.SELECT_FOLDER);
        var share_on = new Gtk.CheckButton.with_label ("Share with guest");
        var cable = new Gtk.CheckButton.with_label ("Network cable connected");
        cable.active = true;
        var cad = tool ("keys", "Send Ctrl+Alt+Del");
        var reset = tool ("restart", "Restart");
        var kill = tool ("process-stop-symbolic", "Force off");
        var sound = new Gtk.CheckButton.with_label ("Sound on");
        sound.active = true;
        var volume = new Gtk.Scale.with_range (Gtk.Orientation.HORIZONTAL, 0, 100, 5);
        volume.set_value (100);
        volume.draw_value = false;
        sound.toggled.connect (() => pactl_apply (sound.active, (int) volume.get_value ()));
        volume.value_changed.connect (() => pactl_apply (sound.active, (int) volume.get_value ()));
        side.add (heading_label ("Sound"));
        side.add (sound);
        side.add (volume);
        side.add (heading_label ("Shared folder"));
        side.add (share_on);
        side.add (folder);
        var hint = new Gtk.Label ("Applies after shut down\nand start. Guest: /mnt/shared");
        hint.xalign = 0;
        hint.get_style_context ().add_class ("dim-label");
        side.add (hint);
        side.add (heading_label ("Network"));
        side.add (cable);
        var actions = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
        actions.add (reset);
        actions.add (cad);
        actions.add (kill);
        side.pack_end (actions, false, false);
        var hover = new Gtk.EventBox ();
        hover.add (side);
        slide.add (hover);
        stage.add_overlay (slide);
        body.pack_start (stage, true, true);
        add (body);
        var menu = tool ("view-list-symbolic", "Controls");
        bar.pack_start (menu, false, false);
        bar.reorder_child (menu, 0);
        var pidfile = call (this, { "sock", name }).strip ().replace (".spice", ".pid");
        uint64 last = 0;
        var stats = Timeout.add_seconds (2, () => {
            try {
                string pid, stat;
                FileUtils.get_contents (pidfile, out pid);
                FileUtils.get_contents ("/proc/" + pid.strip () + "/stat", out stat);
                var f = stat.substring (stat.last_index_of (")") + 2).split (" ");
                var ticks = uint64.parse (f[11]) + uint64.parse (f[12]);
                var cpu = last == 0 ? 0 : (ticks - last) * 100 / (2 * Posix.sysconf (Posix._SC_CLK_TCK) * get_num_processors ());
                last = ticks;
                var ram = uint64.parse (f[21]) * Posix.sysconf (Posix._SC_PAGESIZE) / 1073741824.0;
                info.label = "Running, CPU %d%%, RAM %.1f GB".printf ((int) cpu, ram);
            misses = 0;
            } catch (Error e) {
                info.label = "Running";
                // The machine has stopped: close instead of showing a frozen picture.
                if (++misses > 2) destroy ();
            }
            return true;
        });
        destroy.connect (() => Source.remove (stats));
        menu.enter_notify_event.connect (() => { if (!pinned) { side.opacity = 0.75; slide.reveal_child = true; } return false; });
        menu.clicked.connect (() => { pinned = !pinned; side.opacity = 1; slide.reveal_child = pinned; });
        var saved = call (this, { "share", name }).strip ();
        share_on.active = saved != "";
        if (saved != "") folder.set_filename (saved);
        folder.file_set.connect (() => { call (this, { "share", name, folder.get_filename () }); share_on.active = true; });
        share_on.toggled.connect (() => call (this, { "share", name, share_on.active ? (folder.get_filename () ?? "") : "" }));
        cable.toggled.connect (() => call (this, { "cable", name, cable.active ? "on" : "off" }));
        reset.clicked.connect (() => call (this, { "reset", name }));
        kill.clicked.connect (() => call (this, { "kill", name }));
        cad.clicked.connect (() => { if (view != null) view.send_keys ({ Gdk.Key.Control_L, Gdk.Key.Alt_L, Gdk.Key.Delete }, Spice.DisplayKeyEvent.CLICK); });
        // Leaves full screen: move the pointer to the top edge.
        var leave = new Gtk.Revealer ();
        leave.halign = Gtk.Align.CENTER;
        leave.valign = Gtk.Align.START;
        var leave_button = text_button ("Exit full screen  (Ctrl+Alt+F)", true);
        leave_button.clicked.connect (() => { leave.reveal_child = false; toggle_full (); });
        leave.add (leave_button);
        stage.add_overlay (leave);
        exit_bar = leave;
        var streams = new HashTable<string, int> (str_hash, str_equal);
        var audio = Timeout.add_seconds (1, () => { pactl_apply (sound.active, (int) volume.get_value (), streams); return true; });
        destroy.connect (() => Source.remove (audio));
        key_press_event.connect ((e) => {
            var mods = Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.MOD1_MASK;
            if ((e.state & mods) == mods && Gdk.keyval_to_lower (e.keyval) == Gdk.Key.f) { toggle_full (); return true; }
            return false;
        });

        session.uri = "spice+unix://" + call (this, { "sock", name }).strip ();
        // Copy and paste both ways; the guest needs spice-vdagent running.
        Spice.GtkSession.get (session).auto_clipboard = true;
        session.channel_new.connect ((channel) => {
            if (channel is Spice.DisplayChannel) {
                var display = new Spice.Display (session, channel.channel_id);
                display.resize_guest = true;
                display.scaling = true;
                screen.pack_start (display, true, true);
                view = display;
                display.enter_notify_event.connect (() => { if (!pinned) slide.reveal_child = false; return false; });
                // A click in the machine closes the panel and still reaches the guest.
                display.button_press_event.connect (() => { pinned = false; slide.reveal_child = false; return false; });
                display.motion_notify_event.connect ((e) => {
                    if (exit_bar != null) exit_bar.reveal_child = full && e.y < (exit_bar.reveal_child ? 60 : 4);
                    return false;
                });
                display.show ();
                display.grab_focus ();
                channel.connect ();
            }
        });
        Spice.Audio.get (session, null);
        session.connect ();
        destroy.connect (() => session.disconnect ());
        show_all ();
    }

    void toggle_full () {
        full = !full;
        bar.visible = !full;
        if (full) fullscreen (); else unfullscreen ();
    }
}

class Home : Gtk.ApplicationWindow {
    Gtk.ListBox list = new Gtk.ListBox ();
    string shown = "?";
    Gtk.Label status = new Gtk.Label ("");
    Gtk.Box downloads = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
    HashTable<string, Gtk.ProgressBar> bars = new HashTable<string, Gtk.ProgressBar> (str_hash, str_equal);
    HashTable<string, string> last = new HashTable<string, string> (str_hash, str_equal);
    Gtk.Label footer = new Gtk.Label ("");

    void note (string heading, string text) {
        var d = new Gtk.MessageDialog (this, Gtk.DialogFlags.MODAL, Gtk.MessageType.OTHER, Gtk.ButtonsType.CLOSE, "%s", heading);
        d.secondary_text = text;
        d.run ();
        d.destroy ();
    }

    public Home (Gtk.Application app) {
        Object (application: app);
        set_default_size (860, 480);
        title = "VaultDesk";
        var header = new Gtk.HeaderBar ();
        header.show_close_button = true;
        header.set_custom_title (new Gtk.Label (""));
        header.pack_start (heading_label ("VaultDesk"));
        var plus = tool ("plus", "New machine");
        plus.clicked.connect (new_machine);
        var search = new Gtk.SearchEntry ();
        search.placeholder_text = "Search";
        search.search_changed.connect (() => list.set_filter_func ((r) => r.get_child ().name.contains (search.text)));
        header.pack_end (plus);
        header.pack_end (search);
        set_titlebar (header);
        list.selection_mode = Gtk.SelectionMode.NONE;
        list.set_placeholder (make_placeholder ());
        var scroll = new Gtk.ScrolledWindow (null, null);
        scroll.add (list);
        var page = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        var rail = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
        rail.border_width = 10;
        rail.get_style_context ().add_class ("rail");
        var machines = tool ("video-display-symbolic", "Machines");
        var images = tool ("disc", "OS images");
        var activity = tool ("log", "Activity");
        var prefs = tool ("emblem-system-symbolic", "Settings");
        activity.clicked.connect (() => {
            string text = "Nothing yet.";
            try { FileUtils.get_contents (Environment.get_home_dir () + "/.vaultdesk-activity", out text); } catch (Error e) {}
            var lines = text.strip ().split ("\n");
            note ("Activity", string.joinv ("\n", lines[int.max (0, lines.length - 20):lines.length]));
        });
        prefs.clicked.connect (() => note ("Settings", "Machines folder: ~/VaultDesk\n" + footer.label));
        images.clicked.connect (os_images);
        rail.add (machines);
        rail.add (images);
        rail.add (activity);
        rail.add (prefs);
        var main_area = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
                main_area.pack_start (scroll, true, true);
        footer.xalign = 0;
        footer.margin = 12;
        footer.get_style_context ().add_class ("dim-label");
        main_area.pack_start (status, false, false);
        main_area.pack_start (downloads, false, false);
        var ticker = Timeout.add_seconds (1, () => { poll (); return true; });
        destroy.connect (() => Source.remove (ticker));
        poll ();
        main_area.pack_start (footer, false, false);
        page.pack_start (rail, false, false);
        page.pack_start (main_area, true, true);
        add (page);
        refresh ();
        var timer = Timeout.add_seconds (3, () => { refresh (); return true; });
        destroy.connect (() => Source.remove (timer));
        show_all ();
    }

    Gtk.Widget make_placeholder () {
        var l = new Gtk.Label ("No machines yet. Press the + button to create one.");
        l.show ();
        return l;
    }

    void refresh () {
        try {
            var fs = File.new_for_path (Environment.get_home_dir ()).query_filesystem_info ("filesystem::free");
            footer.label = (FileUtils.test ("/dev/kvm", FileTest.EXISTS) ? "KVM ready. " : "KVM missing. ")
                + "%.1f GB free.".printf (fs.get_attribute_uint64 ("filesystem::free") / 1e9);
        } catch (Error e) {}
        var now = call (this, { "list" });
        if (now == shown) return;
        shown = now;
        list.foreach ((w) => w.destroy ());
        foreach (var line in now.split ("\n")) {
            var f = line.split ("\t");
            if (f.length == 8) list.add (row (f, "%s, %s CPU, %.0f GB, %s".printf (f[7], f[1], int.parse (f[2]) / 1024.0, f[3] == "0" ? "imported disk" : f[3] + " GB disk")));
        }
        list.show_all ();
    }

    Gtk.Widget row (string[] f, string info) {
        string name = f[0], state = f[4], cpu = f[1], mem = f[2], net = f[5], fwd = f[6];
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
        box.margin = 6;
        box.name = name;
        var color = state == "running" ? "#0b6e4f" : state == "paused" ? "#855400" : "#5d6778";
        var dot = new Gtk.Label (null);
        dot.set_markup (@"<span foreground='$color'>●</span>");
        box.pack_start (dot, false, false);
        var title = new Gtk.Label (null);
        title.set_markup ("<b>" + name + "</b>");
        title.xalign = 0;
        title.width_chars = 16;
        var detail = new Gtk.Label (info);
        var status_text = new Gtk.Label (null);
        status_text.set_markup (@"<span foreground='$color'>$(state.substring (0, 1).up () + state.substring (1))</span>");
        status_text.width_chars = 9;
        status_text.xalign = 0;
        detail.xalign = 0;
        detail.get_style_context ().add_class ("dim-label");
        box.pack_start (title, false, false);
        box.pack_start (detail, true, true);
        box.pack_start (status_text, false, false);
        if (state == "off") {
            var play = tool ("media-playback-start-symbolic", "Start");
            play.clicked.connect (() => start (name));
            var del = tool ("user-trash-symbolic", "Delete");
            del.clicked.connect (() => remove_machine (name));
            box.pack_start (play, false, false);
            box.pack_start (del, false, false);
        } else {
            var open = tool ("video-display-symbolic", "Open");
            open.clicked.connect (() => open_viewer (name));
            var toggle = state == "paused" ? tool ("media-playback-start-symbolic", "Resume") : tool ("media-playback-pause-symbolic", "Pause");
            toggle.clicked.connect (() => { call (this, { state == "paused" ? "resume" : "pause", name }); refresh (); });
            var off = tool ("system-shutdown-symbolic", "Shut down");
            off.clicked.connect (() => shut_down (this, name));
            var force = tool ("process-stop-symbolic", "Force off");
            force.clicked.connect (() => { call (this, { "kill", name }); refresh (); });
            box.pack_start (open, false, false);
            box.pack_start (toggle, false, false);
            box.pack_start (off, false, false);
            box.pack_start (force, false, false);
        }
        var gear = tool ("emblem-system-symbolic", "Settings");
        gear.clicked.connect (() => settings (name, cpu, mem, net, fwd));
        box.pack_end (gear, false, false);
        return box;
    }

    void settings (string name, string cpu, string mem, string net, string fwd) {
        var d = new Gtk.Dialog.with_buttons (name + " settings", this, Gtk.DialogFlags.MODAL, "Cancel", Gtk.ResponseType.CANCEL, "Save", Gtk.ResponseType.OK);
        var g = new Gtk.Grid ();
        g.margin = 12;
        g.row_spacing = 6;
        g.column_spacing = 12;
        var cpus = new Gtk.SpinButton.with_range (1, 64, 1);
        var ram = new Gtk.SpinButton.with_range (512, 262144, 512);
        cpus.value = int.parse (cpu);
        ram.value = int.parse (mem);
        var network = net_box (net);
        var port = new Gtk.Entry ();
        port.text = fwd;
        port.placeholder_text = "2222:22";
        string[] labels = { "CPU cores", "Memory (MB)", "Network", "Forward port" };
        Gtk.Widget[] fields = { cpus, ram, network, port };
        for (int i = 0; i < 4; i++) { g.attach (new Gtk.Label (labels[i]), 0, i); g.attach (fields[i], 1, i); }
        g.attach (new Gtk.Label ("Changes apply at the next start."), 0, 4, 2, 1);
        d.get_content_area ().add (g);
        d.show_all ();
        if (d.run () == Gtk.ResponseType.OK)
            call (this, { "set", name, cpus.get_value_as_int ().to_string (), ram.get_value_as_int ().to_string (), network.active_id, port.text });
        d.destroy ();
        shown = "?";
        refresh ();
    }

    void os_images () {
        var d = new Gtk.Dialog.with_buttons ("OS images", this, Gtk.DialogFlags.MODAL, "Close", Gtk.ResponseType.CLOSE);
        var box = d.get_content_area ();
        box.border_width = 12;
        box.spacing = 6;
        box.add (new Gtk.Label ("Download an official installer (checksum verified):"));
        string[] distros = { "alpine", "kali", "debian", "ubuntu", "arch" };
        foreach (var item in distros) {
            var distro = item;
            var b = text_button ("Download " + distro + (distro == "alpine" ? " (smallest)" : ""));
            b.clicked.connect (() => { d.response (Gtk.ResponseType.CLOSE); fetch (distro); });
            box.add (b);
        }
        d.show_all ();
        d.run ();
        d.destroy ();
    }

    void fetch (string distro) {
        call (this, { "download", distro });
        poll ();
    }

    void poll () {
        var seen = new GenericSet<string> (str_hash, str_equal);
        foreach (var line in call (this, { "downloads" }).split ("\n")) {
            var f = line.split ("\t");
            if (f.length != 5) continue;
            var d = f[0];
            seen.add (d);
            if (!bars.contains (d)) {
                var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
                box.margin = 6;
                var bar = new Gtk.ProgressBar ();
                bar.show_text = true;
                var stop = tool ("process-stop-symbolic", "Cancel or dismiss");
                stop.clicked.connect (() => { call (this, { "cancel", d }); poll (); });
                box.pack_start (bar, true, true);
                box.pack_start (stop, false, false);
                downloads.add (box);
                box.show_all ();
                bars.insert (d, bar);
            }
            var bar = bars.lookup (d);
            var got = double.parse (f[2]);
            var total = double.parse (f[3]);
            var speed = last.contains (d) ? double.max (0, got - double.parse (last.lookup (d))) / 1e6 : 0;
            last.insert (d, f[2]);
            bar.fraction = f[1] == "done" ? 1 : total > 0 ? got / total : 0;
            if (f[1] == "downloading")
                bar.text = "%s: %.0f%% of %.2f GB, %.1f MB/s".printf (d, bar.fraction * 100, total / 1e9, speed);
            else
                bar.text = @"$d: $(f[1]) $(f[4])";
        }
        foreach (var d in bars.get_keys ()) {
            if (seen.contains (d)) continue;
            bars.lookup (d).parent.destroy ();
            last.remove (d);
            bars.remove (d);
        }
    }

    // One window per machine: the SPICE server accepts a single client.
    HashTable<string, Viewer> viewers = new HashTable<string, Viewer> (str_hash, str_equal);

    Viewer open_viewer (string name) {
        var v = viewers.lookup (name);
        if (v == null) {
            v = new Viewer (name);
            v.destroy.connect (() => viewers.remove (name));
            viewers.insert (name, v);
        }
        v.present ();
        return v;
    }

    Gtk.Entry secret () {
        var e = new Gtk.Entry ();
        e.visibility = false;
        e.activates_default = true;
        return e;
    }

    void start (string name) {
        var d = new Gtk.Dialog.with_buttons ("Start " + name, this, Gtk.DialogFlags.MODAL, "Cancel", Gtk.ResponseType.CANCEL, "Start", Gtk.ResponseType.OK);
        var entry = secret ();
        entry.placeholder_text = "Passphrase";
        entry.margin = 12;
        d.get_content_area ().add (entry);
        d.set_default_response (Gtk.ResponseType.OK);
        d.show_all ();
        var ok = d.run () == Gtk.ResponseType.OK;
        var pass = entry.text;
        d.destroy ();
        if (!ok) return;
        try {
            var p = spawn ({ "start", name });
            Viewer? viewer = null;
            bool ended = false;
            p.communicate_utf8_async.begin (pass, null, (o, res) => {
                ended = true;
                try {
                    string output, errors;
                    p.communicate_utf8_async.end (res, out output, out errors);
                    if (viewer != null) viewer.destroy ();
                    if (!p.get_successful ()) show_error (this, errors);
                } catch (Error e) { show_error (this, e.message); }
                refresh ();
            });
            var sock = call (this, { "sock", name }).strip ();
            int tries = 0;
            Timeout.add (250, () => {
                if (ended || ++tries > 60) return false;
                if (!FileUtils.test (sock, FileTest.EXISTS)) return true;
                viewer = open_viewer (name);
                viewer.destroy.connect (() => viewer = null);
                refresh ();
                return false;
            });
        } catch (Error e) { show_error (this, e.message); }
    }

    void remove_machine (string name) {
        var d = new Gtk.MessageDialog (this, Gtk.DialogFlags.MODAL, Gtk.MessageType.WARNING, Gtk.ButtonsType.OK_CANCEL,
            "Delete %s and its disk? This cannot be undone.", name);
        var ok = d.run () == Gtk.ResponseType.OK;
        d.destroy ();
        if (ok) call (this, { "delete", name });
        refresh ();
    }

    void new_machine () {
        var d = new Gtk.Dialog.with_buttons ("New machine", this, Gtk.DialogFlags.MODAL, "Cancel", Gtk.ResponseType.CANCEL, "Create", Gtk.ResponseType.OK);
        var grid = new Gtk.Grid ();
        grid.margin = 12;
        grid.row_spacing = 6;
        grid.column_spacing = 12;
        var name = new Gtk.Entry ();
        var disk = new Gtk.SpinButton.with_range (4, 4000, 1);
        var ram = new Gtk.SpinButton.with_range (512, 262144, 512);
        var cpus = new Gtk.SpinButton.with_range (1, 64, 1);
        disk.value = 30;
        ram.value = 4096;
        cpus.value = 2;
        var iso = new Gtk.FileChooserButton ("ISO or disk image", Gtk.FileChooserAction.OPEN);
        var isos = Environment.get_home_dir () + "/VaultDesk/isos";
        if (FileUtils.test (isos, FileTest.IS_DIR)) iso.set_current_folder (isos);
        var pass = secret ();
        var again = secret ();
        string[] labels = { "Name", "Disk size (GB)", "Memory (MB)", "CPU cores", "ISO or disk image", "Passphrase", "Repeat passphrase" };
        Gtk.Widget[] fields = { name, disk, ram, cpus, iso, pass, again };
        for (int i = 0; i < fields.length; i++) {
            var l = new Gtk.Label (labels[i]);
            l.xalign = 0;
            grid.attach (l, 0, i);
            grid.attach (fields[i], 1, i);
        }
        d.get_content_area ().add (grid);
        d.show_all ();
        while (d.run () == Gtk.ResponseType.OK) {
            if (pass.text != again.text) { show_error (d, "The passphrases do not match"); continue; }
            var file = iso.get_filename ();
            if (file == null) { show_error (d, "Choose an ISO or a disk image"); continue; }
            try {
                var p = spawn ({ "create", name.text, disk.get_value_as_int ().to_string (), ram.get_value_as_int ().to_string (),
                                 cpus.get_value_as_int ().to_string (), file });
                string output, errors;
                p.communicate_utf8 (pass.text, null, out output, out errors);
                if (p.get_successful ()) break;
                show_error (d, errors);
            } catch (Error e) { show_error (d, e.message); }
        }
        d.destroy ();
        refresh ();
    }
}

int main (string[] args) {
    engine = Environment.get_variable ("VAULTDESK_ENGINE") ?? "vaultdesk-engine";
    if (args.length == 3 && args[1] == "--view") {
        Gtk.init (ref args);
        style ();
        var v = new Viewer (args[2]);
        v.destroy.connect (Gtk.main_quit);
        Gtk.main ();
        return 0;
    }
    var app = new Gtk.Application ("io.github.franc417.Vaultdesk", ApplicationFlags.FLAGS_NONE);
    app.activate.connect (() => {
        if (app.get_windows ().length () > 0) { app.get_windows ().data.present (); return; }
        Gtk.Window.set_default_icon_name ("vaultdesk");
        style ();
        new Home (app);
    });
    return app.run (args);
}
