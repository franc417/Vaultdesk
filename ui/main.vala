// VaultDesk interface. All machine work goes through vaultdesk-engine.
string engine;

const string CSS = """
window, list, row { background: #ffffff; color: #1f2633; font-size: 13px; }
label, image { color: #1f2633; } .dim-label { color: #5d6778; } .title { font-size: 18px; font-weight: bold; }
button { background: #ffffff; background-image: none; color: #1f2633; border: 1px solid #d5d9e0; border-radius: 6px; box-shadow: none; text-shadow: none; }
button:hover { background: #eef0f4; } button.flat { border-color: transparent; }
button.primary, button.primary label { background: #1f2633; color: #ffffff; }
.rail { border-right: 1px solid #e6e8ec; } row { border-bottom: 1px solid #eef0f4; }
.panel { background: #ffffff; border-right: 1px solid #e6e8ec; }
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
    try {
        var p = spawn (args);
        string output, errors;
        p.communicate_utf8 (input, null, out output, out errors);
        if (p.get_successful ()) return output;
        show_error (parent, errors);
    } catch (Error e) { show_error (parent, e.message); }
    return "";
}

Gtk.Button tool (string name, string tip) {
    var b = new Gtk.Button.from_icon_name (name, Gtk.IconSize.SMALL_TOOLBAR);
    b.tooltip_text = tip;
    b.get_style_context ().add_class ("flat");
    return b;
}

class Viewer : Gtk.Window {
    Spice.Session session = new Spice.Session ();
    Gtk.Box body = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
    Gtk.Box bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
    bool full = false;
    bool pinned = false;
    Spice.Display? view = null;

    public Viewer (string name) {
        title = name;
        set_default_size (1024, 720);
        var pause = tool ("media-playback-pause-symbolic", "Pause or resume");
        var off = tool ("system-shutdown-symbolic", "Shut down");
        var fs = tool ("view-fullscreen-symbolic", "Full screen (Ctrl+Alt+F)");
        bool paused = false;
        pause.clicked.connect (() => { call (this, { paused ? "resume" : "pause", name }); paused = !paused; });
        off.clicked.connect (() => call (this, { "shutdown", name }));
        fs.clicked.connect (toggle_full);
        bar.pack_start (pause, false, false);
        bar.pack_start (off, false, false);
        bar.pack_end (fs, false, false);
        body.pack_start (bar, false, false);
        var stage = new Gtk.Overlay ();
        var screen = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        stage.add (screen);
        var slide = new Gtk.Revealer ();
        slide.transition_type = Gtk.RevealerTransitionType.SLIDE_RIGHT;
        slide.halign = Gtk.Align.START;
        var side = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
        side.border_width = 12;
        side.width_request = 200;
        side.get_style_context ().add_class ("panel");
        var folder = new Gtk.FileChooserButton ("Shared folder", Gtk.FileChooserAction.SELECT_FOLDER);
        var cable = new Gtk.CheckButton.with_label ("Network cable connected");
        cable.active = true;
        var cad = text_button ("Send Ctrl+Alt+Del");
        var reset = text_button ("Restart");
        var kill = text_button ("Force off");
        side.add (new Gtk.Label ("Shared folder"));
        side.add (folder);
        side.add (cable);
        side.add (cad);
        side.add (reset);
        side.add (kill);
        var hover = new Gtk.EventBox ();
        hover.add (side);
        slide.add (hover);
        stage.add_overlay (slide);
        body.pack_start (stage, true, true);
        add (body);
        var menu = tool ("view-list-symbolic", "Controls");
        bar.pack_start (menu, false, false);
        bar.reorder_child (menu, 0);
        menu.enter_notify_event.connect (() => { if (!pinned) { side.opacity = 0.75; slide.reveal_child = true; } return false; });
        menu.clicked.connect (() => { pinned = !pinned; side.opacity = 1; slide.reveal_child = pinned; });
        folder.file_set.connect (() => session.shared_dir = folder.get_filename ());
        cable.toggled.connect (() => call (this, { "cable", name, cable.active ? "on" : "off" }));
        reset.clicked.connect (() => call (this, { "reset", name }));
        kill.clicked.connect (() => call (this, { "kill", name }));
        cad.clicked.connect (() => { if (view != null) view.send_keys ({ Gdk.Key.Control_L, Gdk.Key.Alt_L, Gdk.Key.Delete }, Spice.DisplayKeyEvent.CLICK); });
        // Share nothing until a folder is chosen (the library's default is ~/Public).
        var nothing = Environment.get_user_runtime_dir () + "/vaultdesk/noshare";
        DirUtils.create_with_parents (nothing, 0700);
        session.shared_dir = nothing;
        key_press_event.connect ((e) => {
            var mods = Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.MOD1_MASK;
            if ((e.state & mods) == mods && Gdk.keyval_to_lower (e.keyval) == Gdk.Key.f) { toggle_full (); return true; }
            return false;
        });

        session.uri = "spice+unix://" + call (this, { "sock", name }).strip ();
        session.channel_new.connect ((channel) => {
            if (channel is Spice.DisplayChannel) {
                var display = new Spice.Display (session, channel.channel_id);
                display.resize_guest = true;
                display.scaling = true;
                screen.pack_start (display, true, true);
                view = display;
                display.enter_notify_event.connect (() => { if (!pinned) slide.reveal_child = false; return false; });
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

    public Home (Gtk.Application app) {
        Object (application: app);
        set_default_size (860, 480);
        title = "VaultDesk";
        list.selection_mode = Gtk.SelectionMode.NONE;
        list.set_placeholder (make_placeholder ());
        var scroll = new Gtk.ScrolledWindow (null, null);
        scroll.add (list);
        var page = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        var rail = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
        rail.border_width = 10;
        rail.get_style_context ().add_class ("rail");
        var machines = text_button ("Machines");
        var images = text_button ("OS images");
        images.clicked.connect (os_images);
        rail.add (machines);
        rail.add (images);
        var main_area = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
        var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        top.border_width = 12;
        var heading = new Gtk.Label ("Machines");
        heading.get_style_context ().add_class ("title");
        var create = text_button ("+ New machine", true);
        create.clicked.connect (new_machine);
        top.pack_start (heading, false, false);
        top.pack_end (create, false, false);
        main_area.pack_start (top, false, false);
        main_area.pack_start (scroll, true, true);
        main_area.pack_start (status, false, false, 6);
        page.pack_start (rail, false, false);
        page.pack_start (main_area, true, true);
        add (page);
        refresh ();
        var timer = Timeout.add_seconds (3, () => { refresh (); return true; });
        destroy.connect (() => Source.remove (timer));
        show_all ();
    }

    Gtk.Widget make_placeholder () {
        var l = new Gtk.Label ("No machines yet. Press + New machine to create one.");
        l.show ();
        return l;
    }

    void refresh () {
        var now = call (this, { "list" });
        if (now == shown) return;
        shown = now;
        list.foreach ((w) => w.destroy ());
        foreach (var line in now.split ("\n")) {
            var f = line.split ("\t");
            if (f.length == 7) list.add (row (f, @"$(f[1]) CPU, $(f[2]) MB, $(f[3] == "0" ? "imported disk" : f[3] + " GB")"));
        }
        list.show_all ();
    }

    Gtk.Widget row (string[] f, string info) {
        string name = f[0], state = f[4], cpu = f[1], mem = f[2], net = f[5], fwd = f[6];
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
        box.margin = 6;
        var title = new Gtk.Label (name);
        title.xalign = 0;
        title.width_chars = 16;
        var detail = new Gtk.Label (@"$info  ($state)");
        detail.xalign = 0;
        detail.get_style_context ().add_class ("dim-label");
        box.pack_start (title, false, false);
        box.pack_start (detail, true, true);
        if (state == "off") {
            var play = tool ("media-playback-start-symbolic", "Start");
            play.clicked.connect (() => start (name));
            var del = tool ("user-trash-symbolic", "Delete");
            del.clicked.connect (() => remove_machine (name));
            box.pack_start (play, false, false);
            box.pack_start (del, false, false);
        } else {
            var open = tool ("video-display-symbolic", "Open");
            open.clicked.connect (() => new Viewer (name));
            var toggle = state == "paused" ? tool ("media-playback-start-symbolic", "Resume") : tool ("media-playback-pause-symbolic", "Pause");
            toggle.clicked.connect (() => { call (this, { state == "paused" ? "resume" : "pause", name }); refresh (); });
            var off = tool ("system-shutdown-symbolic", "Shut down");
            off.clicked.connect (() => call (this, { "shutdown", name }));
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
        string[] distros = { "kali", "debian", "ubuntu", "arch" };
        foreach (var item in distros) {
            var distro = item;
            var b = text_button ("Download " + distro);
            b.clicked.connect (() => { d.response (Gtk.ResponseType.CLOSE); fetch (distro); });
            box.add (b);
        }
        d.show_all ();
        d.run ();
        d.destroy ();
    }

    void fetch (string distro) {
        try {
            var p = spawn ({ "download", distro });
            status.label = @"Downloading $distro. Keep VaultDesk open.";
            p.communicate_utf8_async.begin (null, null, (o, res) => {
                try {
                    string output, errors;
                    p.communicate_utf8_async.end (res, out output, out errors);
                    status.label = p.get_successful () ? "Saved " + output.strip () : "";
                    if (!p.get_successful ()) show_error (this, errors);
                } catch (Error e) { show_error (this, e.message); }
            });
        } catch (Error e) { show_error (this, e.message); }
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
                viewer = new Viewer (name);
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
