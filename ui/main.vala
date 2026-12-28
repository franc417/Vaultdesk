// VaultDesk interface. All machine work goes through vaultdesk-engine.
string engine;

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
    b.relief = Gtk.ReliefStyle.NONE;
    return b;
}

class Viewer : Gtk.Window {
    Spice.Session session = new Spice.Session ();
    Gtk.Box body = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
    Gtk.Box bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
    bool full = false;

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
        add (body);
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
                body.pack_start (display, true, true);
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

    public Home (Gtk.Application app) {
        Object (application: app);
        set_default_size (720, 440);
        var header = new Gtk.HeaderBar ();
        header.title = "VaultDesk";
        header.show_close_button = true;
        var add_button = tool ("list-add-symbolic", "New machine");
        add_button.clicked.connect (new_machine);
        header.pack_end (add_button);
        set_titlebar (header);
        list.selection_mode = Gtk.SelectionMode.NONE;
        list.set_placeholder (make_placeholder ());
        var scroll = new Gtk.ScrolledWindow (null, null);
        scroll.add (list);
        add (scroll);
        refresh ();
        var timer = Timeout.add_seconds (3, () => { refresh (); return true; });
        destroy.connect (() => Source.remove (timer));
        show_all ();
    }

    Gtk.Widget make_placeholder () {
        var l = new Gtk.Label ("No machines yet. Press + to create one.");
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
            if (f.length == 5) list.add (row (f[0], @"$(f[1]) CPU, $(f[2]) MB, $(f[3]) GB", f[4]));
        }
        list.show_all ();
    }

    Gtk.Widget row (string name, string info, string state) {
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
        return box;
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
        var iso = new Gtk.FileChooserButton ("Installer ISO", Gtk.FileChooserAction.OPEN);
        var pass = secret ();
        var again = secret ();
        string[] labels = { "Name", "Disk size (GB)", "Memory (MB)", "CPU cores", "Installer ISO", "Passphrase", "Repeat passphrase" };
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
            if (file == null) { show_error (d, "Choose an installer ISO"); continue; }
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
        var v = new Viewer (args[2]);
        v.destroy.connect (Gtk.main_quit);
        Gtk.main ();
        return 0;
    }
    var app = new Gtk.Application ("io.github.franc417.Vaultdesk", ApplicationFlags.FLAGS_NONE);
    app.activate.connect (() => {
        if (app.get_windows ().length () > 0) { app.get_windows ().data.present (); return; }
        Gtk.Window.set_default_icon_name ("vaultdesk");
        new Home (app);
    });
    return app.run (args);
}
