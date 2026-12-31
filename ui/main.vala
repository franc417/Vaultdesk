// VaultDesk interface. All machine work goes through vaultdesk-engine.
string engine;
delegate void Submit (bool by_itself);
delegate void UsePass (string pass);
delegate void Done ();

const string CSS = """
window { background: #f6f7f9; color: #111827; font-size: 13px; }
window, entry, button, label { font-family: Inter, "Noto Sans", sans-serif; }
label, image { color: #111827; }
.dim-label { color: #6b7280; font-size: 12px; }
.section { color: #6b7280; font-size: 11px; font-weight: bold; }
headerbar { background: #ffffff; background-image: none; border: none; border-bottom: 1px solid #e5e7eb; box-shadow: none; min-height: 44px; padding: 0 8px; }
button { background: #ffffff; background-image: none; color: #111827; border: 1px solid #d9dde3; border-radius: 8px; box-shadow: none; text-shadow: none; padding: 4px 12px; min-height: 24px; }
button:hover { background: #f1f3f6; }
button.flat, button.titlebutton { border-color: transparent; background: transparent; padding: 4px 7px; min-width: 18px; }
button.flat:hover, button.titlebutton:hover { background: #eef0f4; }
button.primary, button.primary label { background: #111827; border-color: #111827; color: #ffffff; }
entry, spinbutton, combobox button { background: #ffffff; background-image: none; color: #111827; border: 1px solid #d9dde3; border-radius: 8px; box-shadow: none; min-height: 28px; }
spinbutton entry, spinbutton button { border: none; }
entry:focus { border-color: #111827; }
list { background: #ffffff; border: 1px solid #e5e7eb; border-radius: 12px; }
row { background: transparent; border-bottom: 1px solid #f0f1f4; padding: 4px 6px; }
row:hover { background: #fafbfc; }
.rail { background: #ffffff; border-right: 1px solid #e5e7eb; }
.card { background: #ffffff; border: 1px solid #e5e7eb; border-radius: 12px; padding: 20px; }
.panel { background: #ffffff; border-right: 1px solid #e5e7eb; padding: 14px; }
popover { background: #ffffff; border: 1px solid #d9dde3; border-radius: 10px; }
progressbar progress { background: #111827; background-image: none; }
""";

// The same look on every desktop: custom GTK themes and user stylesheets are overridden.
void style () {
    var settings = Gtk.Settings.get_default ();
    settings.gtk_theme_name = "Adwaita";
    settings.gtk_application_prefer_dark_theme = false;
    var p = new Gtk.CssProvider ();
    try { p.load_from_data (CSS); } catch (Error e) { warning (e.message); }
    Gtk.StyleContext.add_provider_for_screen (Gdk.Screen.get_default (), p, Gtk.STYLE_PROVIDER_PRIORITY_USER + 1);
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

// Saved passphrases live in the desktop keyring, never in a file of ours.
string? secret_tool (string[] args, string? input) {
    string[] argv = { "secret-tool" };
    foreach (var a in args) argv += a;
    try {
        var p = new Subprocess.newv (argv, SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
        string output;
        p.communicate_utf8 (input, null, out output, null);
        return p.get_successful () ? output : null;
    } catch (Error e) { return null; }
}
string? keyring_get (string name) { var v = secret_tool ({ "lookup", "app", "vaultdesk", "vm", name }, null); return v == "" ? null : v; }
bool keyring_set (string name, string pass) { return secret_tool ({ "store", "--label=VaultDesk " + name, "app", "vaultdesk", "vm", name }, pass) != null; }
void keyring_clear (string name) { secret_tool ({ "clear", "app", "vaultdesk", "vm", name }, null); }

void field (Gtk.Box box, string label, Gtk.Widget input) {
    if (input is Gtk.SpinButton || input is Gtk.ComboBox)
        input.scroll_event.connect (() => { Signal.stop_emission_by_name (input, "scroll-event"); return false; });
    var l = new Gtk.Label (label);
    l.xalign = 0;
    l.margin_top = 8;
    l.get_style_context ().add_class ("section");
    box.add (l);
    box.add (input);
}

Gtk.Label muted (string text) {
    var l = new Gtk.Label (text);
    l.xalign = 0;
    l.wrap = true;
    l.max_width_chars = 48;
    l.get_style_context ().add_class ("dim-label");
    return l;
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
    Gtk.HeaderBar bar = new Gtk.HeaderBar ();
    Spice.MainChannel? link = null;
    uint pending = 0;
    bool full = false;
    bool pinned = false;
    bool sharp = true;
    bool wide = true;
    Gtk.Revealer? exit_bar = null;
    int misses = 0;
    Spice.Display? view = null;

    public Viewer (string name) {
        title = name;
        set_default_size (1280, 766);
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
        var menu = tool ("view-list-symbolic", "Controls");
        bar.show_close_button = true;
        bar.set_custom_title (new Gtk.Label (""));
        bar.pack_start (menu);
        bar.pack_start (back);
        bar.pack_start (heading_label (name));
        bar.pack_start (info);
        bar.pack_end (fs);
        bar.pack_end (off);
        bar.pack_end (pause);
        set_titlebar (bar);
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
        var sharp_box = new Gtk.CheckButton.with_label ("Sharp text (actual size)");
        sharp_box.active = true;
        sharp_box.toggled.connect (() => { sharp = sharp_box.active; refit (); });
        side.add (heading_label ("Display"));
        side.add (sharp_box);
        var wide_box = new Gtk.CheckButton.with_label ("Keep 16:9");
        wide_box.active = true;
        wide_box.toggled.connect (() => { wide = wide_box.active; refit (); });
        side.add (wide_box);
        side.add (heading_label ("Sound"));
        side.add (sound);
        side.add (volume);
        var usb = text_button ("USB devices");
        usb.clicked.connect (() => {
            var pop = new Gtk.Popover (usb);
            var list = new Spice.UsbDeviceWidget (session, null);
            list.border_width = 8;
            pop.add (list);
            list.show_all ();
            pop.popup ();
        });
        side.add (heading_label ("USB"));
        side.add (usb);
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
        destroy.connect (() => { if (pending != 0) Source.remove (pending); pending = 0; });
        session.channel_new.connect ((channel) => {
            if (channel is Spice.MainChannel) {
                link = (Spice.MainChannel) channel;
                link.notify["agent-connected"].connect (() => refit ());
            }
            if (channel is Spice.DisplayChannel) {
                var display = new Spice.Display (session, channel.channel_id);
                display.resize_guest = false;
                display.size_allocate.connect ((a) => refit ());
                display.scaling = true;
                // Never stretch: a picture a few pixels narrower than the window stays pixel exact.
                display.only_downscale = true;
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

    // Never ask the guest for less than a usable desktop; small windows show it scaled down.
    void refit () {
        if (pending != 0) Source.remove (pending);
        pending = Timeout.add (200, () => {
            pending = 0;
            if (view == null || link == null || !link.agent_connected) return false;
            double w = view.get_allocated_width (), h = view.get_allocated_height ();
            if (w < 64 || h < 64) return false;
            if (wide) { if (w * 9 > h * 16) w = h * 16 / 9; else h = w * 9 / 16; }
            var k = double.max (1, sharp ? double.max (800 / w, 450 / h) : double.max (1280 / w, 720 / h));
            link.update_display_enabled (0, true, false);
            link.update_display (0, 0, 0, ((int) (w * k)) / 8 * 8, ((int) (h * k)) / 8 * 8, true);
            link.send_monitor_config ();
            return false;
        });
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
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
        var l = new Gtk.Label (text);
        l.xalign = 0;
        l.wrap = true;
        l.selectable = true;
        box.add (l);
        open_page (heading, box, null);
    }

    public Home (Gtk.Application app) {
        Object (application: app);
        set_default_size (960, 640);
        title = "VaultDesk";
        var header = new Gtk.HeaderBar ();
        header.show_close_button = true;
        header.set_custom_title (new Gtk.Label (""));
        back_button = tool ("back", "Back to machines");
        back_button.get_child ().show ();
        back_button.no_show_all = true;
        back_button.clicked.connect (go_home);
        header.pack_start (back_button);
        var logo = new Gtk.Image.from_icon_name ("vaultdesk", Gtk.IconSize.LARGE_TOOLBAR);
        logo.pixel_size = 22;
        header.pack_start (logo);
        page_title.set_markup ("<b>VaultDesk</b>");
        header.pack_start (page_title);
        plus = tool ("plus", "New machine");
        plus.clicked.connect (new_machine);
        search.placeholder_text = "Search";
        search.search_changed.connect (() => list.set_filter_func ((r) => r.get_child ().name.contains (search.text)));
        header.pack_end (plus);
        header.pack_end (search);
        set_titlebar (header);
        list.margin = 16;
        list.valign = Gtk.Align.START;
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
        pages.add_named (page, "home");
        add (pages);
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
            play.clicked.connect (() => start (name, play));
            var del = tool ("user-trash-symbolic", "Delete");
            del.clicked.connect (() => remove_machine (name, del));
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

    Gtk.Stack pages = new Gtk.Stack ();
    Gtk.Button back_button;
    Gtk.Button plus;
    Gtk.SearchEntry search = new Gtk.SearchEntry ();
    Gtk.Label page_title = new Gtk.Label (null);

    // Full pages rather than small dialogs, which tiling desktops cannot move or size well.
    void open_page (string heading, Gtk.Box body, Gtk.Button? action) {
        var old = pages.get_child_by_name ("form");
        if (old != null) old.destroy ();
        body.get_style_context ().add_class ("card");
        body.width_request = 420;
        body.halign = Gtk.Align.CENTER;
        body.valign = Gtk.Align.START;
        body.margin = 24;
        if (action != null) { action.margin_top = 14; body.add (action); }
        var scroll = new Gtk.ScrolledWindow (null, null);
        scroll.add (body);
        scroll.show_all ();
        pages.add_named (scroll, "form");
        pages.visible_child = scroll;
        page_title.set_markup ("<b>" + Markup.escape_text (heading) + "</b>");
        back_button.show ();
        plus.hide ();
        search.hide ();
    }

    void go_home () {
        pages.visible_child_name = "home";
        page_title.set_markup ("<b>VaultDesk</b>");
        back_button.hide ();
        plus.show ();
        search.show ();
        shown = "?";
        refresh ();
    }

    bool verify (string name, string pass) {
        return send ({ "check", name }, pass);
    }

    bool send (string[] args, string input) {
        try {
            var p = spawn (args);
            string output, errors;
            p.communicate_utf8 (input, null, out output, out errors);
            if (p.get_successful ()) return true;
            show_error (this, errors);
        } catch (Error e) { show_error (this, e.message); }
        return false;
    }

    void settings (string name, string cpu, string mem, string net, string fwd) {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
        var cpus = new Gtk.SpinButton.with_range (1, 64, 1);
        var ram = new Gtk.SpinButton.with_range (512, 262144, 512);
        cpus.value = int.parse (cpu);
        ram.value = int.parse (mem);
        var network = net_box (net);
        var port = new Gtk.Entry ();
        port.text = fwd;
        port.placeholder_text = "host:guest, e.g. 2222:22";
        field (box, "CPU cores", cpus);
        field (box, "Memory (MB)", ram);
        field (box, "Network", network);
        field (box, "Forwarded port", port);
        var had = keyring_get (name) != null;
        var ask = new Gtk.CheckButton.with_label ("Ask for the passphrase when starting");
        ask.active = !had;
        var pass = secret ();
        pass.placeholder_text = "Passphrase, to save in your keyring";
        pass.no_show_all = true;
        ask.toggled.connect (() => { pass.visible = !ask.active && !had; });
        field (box, "Security", ask);
        box.add (pass);
        box.add (muted ("When off, anyone using your unlocked session can start this machine."));
        box.add (muted ("Other changes apply at the next start."));
        var save = text_button ("Save", true);
        save.clicked.connect (() => {
            if (!ask.active && !had) {
                if (!verify (name, pass.text)) return;
                if (!keyring_set (name, pass.text)) { show_error (this, "No system keyring is available, so the passphrase was not saved."); return; }
            }
            if (ask.active && had) keyring_clear (name);
            call (this, { "set", name, cpus.get_value_as_int ().to_string (), ram.get_value_as_int ().to_string (), network.active_id, port.text });
            go_home ();
        });
        box.add (save);
        var disk_size = 0;
        foreach (var line in call (this, { "list" }).split ("\n")) {
            var f = line.split ("\t");
            if (f.length > 3 && f[0] == name) disk_size = int.parse (f[3]);
        }
        tools (box, name, disk_size, () => { pages.visible_child_name = "home"; settings (name, cpu, mem, net, fwd); });
        open_page (name + " settings", box, null);
    }

    void os_images () {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
        box.add (muted ("Official installers, checked against the publisher's SHA-256 list."));
        string[] distros = { "alpine", "kali", "debian", "ubuntu", "arch" };
        foreach (var item in distros) {
            var distro = item;
            var b = text_button ("Download " + distro + (distro == "alpine" ? " (smallest)" : ""));
            b.clicked.connect (() => { go_home (); fetch (distro); });
            box.add (b);
        }
        open_page ("OS images", box, null);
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
        return e;
    }

    void start (string name, Gtk.Widget anchor) {
        ask_pass (name, anchor, "Start", (pass) => launch (name, pass));
    }

    // Uses the saved passphrase, or asks for it next to the button.
    void ask_pass (string name, Gtk.Widget anchor, string action, owned UsePass use) {
        var saved = keyring_get (name);
        if (saved != null) { use (saved); return; }
        var entry = secret ();
        entry.placeholder_text = "Passphrase";
        var go = text_button (action, true);
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        box.border_width = 8;
        box.add (entry);
        box.add (go);
        var pop = new Gtk.Popover (anchor);
        pop.add (box);
        go.clicked.connect (() => { var pass = entry.text; pop.popdown (); use (pass); });
        entry.activate.connect (() => go.clicked ());
        box.show_all ();
        pop.popup ();
        entry.grab_focus ();
    }

    // Long jobs run in the background so the window stays responsive.
    void work (Gtk.Button button, string[] args, string? input, owned Done done) {
        try {
            var p = spawn (args);
            var label = button.label;
            button.sensitive = false;
            button.label = "Working...";
            p.communicate_utf8_async.begin (input, null, (o, res) => {
                try {
                    string output, errors;
                    p.communicate_utf8_async.end (res, out output, out errors);
                    button.sensitive = true;
                    button.label = label;
                    if (p.get_successful ()) done (); else show_error (this, errors);
                } catch (Error e) { show_error (this, e.message); }
            });
        } catch (Error e) { show_error (this, e.message); }
    }

    // Snapshots, disk size, clone and backup, below a machine's settings.
    void tools (Gtk.Box box, string name, int size, owned Done reload) {
        var later = (owned) reload;
        var tag = new Gtk.Entry ();
        tag.placeholder_text = "Snapshot name, e.g. clean-install";
        var take = text_button ("Take snapshot");
        take.clicked.connect (() => ask_pass (name, take, "Take", (pass) => work (take, { "snapshot", "create", name, tag.text }, pass, () => later ())));
        field (box, "Snapshots (shut the machine down first)", tag);
        box.add (take);
        foreach (var line in call (this, { "snapshots", name }).split ("\n")) {
            var f = line.split ("\t");
            if (f.length != 2) continue;
            var id = f[0];
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            row.pack_start (muted (id + "   " + f[1]), true, true);
            var back = text_button ("Roll back");
            var drop = tool ("user-trash-symbolic", "Delete snapshot");
            back.clicked.connect (() => ask_pass (name, back, "Roll back and lose newer changes", (pass) => work (back, { "snapshot", "revert", name, id }, pass, () => later ())));
            drop.clicked.connect (() => ask_pass (name, drop, "Delete snapshot", (pass) => work (drop, { "snapshot", "delete", name, id }, pass, () => later ())));
            row.pack_start (back, false, false);
            row.pack_start (drop, false, false);
            box.add (row);
        }
        var bigger = new Gtk.SpinButton.with_range (double.max (4, size + 1), 4000, 1);
        var grow = text_button ("Grow disk");
        grow.clicked.connect (() => ask_pass (name, grow, "Grow", (pass) => work (grow, { "grow", name, bigger.get_value_as_int ().to_string () }, pass, () => later ())));
        field (box, size > 0 ? @"Disk: $size GB now. New size (GB)" : "Disk: new size (GB)", bigger);
        box.add (grow);
        box.add (muted ("Then enlarge the partition inside the guest. A disk cannot be shrunk."));
        var copy = new Gtk.Entry ();
        copy.placeholder_text = name + "-copy";
        var clone = text_button ("Clone");
        clone.clicked.connect (() => work (clone, { "clone", name, copy.text == "" ? name + "-copy" : copy.text }, null, () => go_home ()));
        field (box, "Clone", copy);
        box.add (clone);
        var save = text_button ("Back up to a file...");
        save.clicked.connect (() => {
            var chooser = new Gtk.FileChooserNative ("Back up " + name, this, Gtk.FileChooserAction.SAVE, "Save", "Cancel");
            chooser.set_current_name (name + ".vaultdesk");
            chooser.do_overwrite_confirmation = true;
            if (chooser.run () == Gtk.ResponseType.ACCEPT)
                work (save, { "backup", name, chooser.get_filename () }, null, () => note ("Backup saved", "The disk inside is still encrypted with the same passphrase."));
        });
        field (box, "Backup", save);
    }

    void restore (Gtk.Button button) {
        var chooser = new Gtk.FileChooserNative ("Restore a backup", this, Gtk.FileChooserAction.OPEN, "Restore", "Cancel");
        if (chooser.run () != Gtk.ResponseType.ACCEPT) return;
        var file = chooser.get_filename ();
        var name = Path.get_basename (file).replace (".vaultdesk", "").replace (" ", "-").replace (".", "-");
        work (button, { "restore", file, name }, null, () => go_home ());
    }

    void launch (string name, string pass) {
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
                    // The installer powered off: start the installed system.
                    else if (output.contains ("RELAUNCH")) launch (name, pass);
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

    void remove_machine (string name, Gtk.Widget anchor) {
        var pop = new Gtk.Popover (anchor);
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        box.border_width = 8;
        box.add (new Gtk.Label (@"Delete $name and its disk for good?"));
        var yes = text_button ("Delete", true);
        yes.clicked.connect (() => { pop.popdown (); call (this, { "delete", name }); keyring_clear (name); refresh (); });
        box.add (yes);
        pop.add (box);
        box.show_all ();
        pop.popup ();
    }

    void new_machine () {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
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
        var from_backup = text_button ("Restore from a backup file...");
        from_backup.clicked.connect (() => restore (from_backup));
        box.add (from_backup);
        field (box, "Name", name);
        field (box, "ISO or disk image", iso);
        field (box, "Disk size (GB)", disk);
        box.add (muted ("The disk file grows only as the machine writes data."));
        field (box, "Memory (MB)", ram);
        field (box, "CPU cores", cpus);
        field (box, "Disk passphrase (8 characters or more)", pass);
        field (box, "Repeat passphrase", again);
        box.add (muted ("A lost passphrase cannot be recovered."));

        var create = text_button ("Create machine", true);
        var automate = text_button ("Automate creation");
        var buttons = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        buttons.homogeneous = true;
        buttons.margin_top = 14;
        buttons.add (create);
        buttons.add (automate);
        box.add (buttons);

        // Second menu: everything the automatic install needs.
        var more = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
        var desktop = new Gtk.ComboBoxText ();
        string[] ids = { "xfce", "lxqt", "mate", "gnome", "plasma", "none" };
        string[] names = { "Xfce (light)", "LXQt (lightest)", "MATE", "GNOME", "KDE Plasma", "None (terminal only)" };
        for (int i = 0; i < ids.length; i++) desktop.append (ids[i], names[i]);
        desktop.active_id = "xfce";
        var user = new Gtk.Entry ();
        user.placeholder_text = "small letters, e.g. mkz";
        var upass = secret ();
        var autologin = new Gtk.CheckButton.with_label ("Log in automatically");
        var devtools = new Gtk.CheckButton.with_label ("Developer tools (git, compilers, Python)");
        var zone = new Gtk.CheckButton.with_label ("Use this computer's time zone");
        zone.active = true;
        field (more, "Desktop environment", desktop);
        field (more, "Guest user name", user);
        field (more, "Guest password", upass);
        field (more, "Extras", autologin);
        more.add (devtools);
        more.add (zone);
        var go = text_button ("Create and install", true);
        go.margin_top = 10;
        more.add (go);
        more.no_show_all = true;
        box.add (more);
        automate.clicked.connect (() => {
            more.no_show_all = false;
            if (more.visible) more.hide (); else more.show_all ();
        });
        iso.file_set.connect (() => {
            var picked = Path.get_basename (iso.get_filename () ?? "").down ();
            if (picked.contains ("alpine")) { disk.value = 10; ram.value = 2048; }
            else if (picked.contains ("kali")) disk.value = 40;
        });
        desktop.changed.connect (() => {
            if (desktop.active_id == "gnome" || desktop.active_id == "plasma") {
                disk.value = double.max (disk.value, 20);
                ram.value = double.max (ram.value, 4096);
            }
        });

        Submit submit = (by_itself) => {
            var file = iso.get_filename ();
            if (pass.text != again.text) { show_error (this, "The passphrases do not match"); return; }
            if (file == null) { show_error (this, "Choose an ISO or a disk image"); return; }
            if (by_itself && (user.text == "" || upass.text == "")) { show_error (this, "Choose a guest user name and password"); return; }
            string[] flags = {};
            if (autologin.active) flags += "autologin";
            if (devtools.active) flags += "dev";
            if (zone.active) flags += "tz";
            try {
                var p = spawn ({ "create", name.text, disk.get_value_as_int ().to_string (), ram.get_value_as_int ().to_string (),
                                 cpus.get_value_as_int ().to_string (), file });
                create.sensitive = go.sensitive = false;
                var options = string.joinv (",", flags);
                var machine = name.text, secret_text = pass.text;
                p.communicate_utf8_async.begin (secret_text, null, (o, res) => {
                    try {
                        string output, errors;
                        p.communicate_utf8_async.end (res, out output, out errors);
                        if (p.get_successful ()) {
                            var ready = by_itself && send ({ "express", machine, user.text, desktop.active_id, options }, upass.text);
                            go_home ();
                            if (ready) launch (machine, secret_text);
                            return;
                        }
                        show_error (this, errors);
                        create.sensitive = go.sensitive = true;
                    } catch (Error e) { show_error (this, e.message); }
                });
            } catch (Error e) { show_error (this, e.message); }
        };
        create.clicked.connect (() => submit (false));
        go.clicked.connect (() => submit (true));
        open_page ("New machine", box, null);
    }
}

int main (string[] args) {
    Environment.unset_variable ("GTK_THEME");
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
