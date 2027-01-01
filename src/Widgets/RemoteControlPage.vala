/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// Orbylis Desktop: Remote Control, the other end of the Porthole app (orbylis-porthole-host). A system service that
// runs only while this is on, listening on the computer's Tailscale address and nowhere else.
public class Sharing.Widgets.RemoteControlPage : Switchboard.SettingsPage {
    private const string UNIT = "orbylis-porthole-hostd.service";

    private bool updating = false;
    private Gtk.Label problem_label;

    public static bool is_available () {
        return FileUtils.test ("/usr/lib/systemd/system/" + UNIT, EXISTS);
    }

    public RemoteControlPage () {
        Object (activatable: true);
    }

    construct {
        title = _("Remote Control");
        // Our icon is only in this plug's resources, which Settings does not search by itself
        Gtk.IconTheme.get_for_display (Gdk.Display.get_default ()).add_resource_path ("/org/orbylis/settings/icons");
        icon = new ThemedIcon ("preferences-system-sharing-remote-desktop");
        show_end_title_buttons = true;

        var how = new Gtk.Label (
            _("Open Porthole on another computer in your tailnet. A computer you have paired gets straight in. Any other asks for a user name and that account's password.")
        ) {
            wrap = true,
            xalign = 0
        };

        var meanwhile = new Gtk.Label (
            _("While someone is connected, the screens here are turned off, and touching this computer's keyboard or mouse locks it.")
        ) {
            wrap = true,
            xalign = 0
        };
        meanwhile.add_css_class (Granite.CssClass.DIM);

        var paired = new Gtk.LinkButton.with_label ("settings://network/paired-computers", _("Paired computers…")) {
            halign = START
        };

        problem_label = new Gtk.Label (null) {
            wrap = true,
            xalign = 0,
            visible = false
        };
        problem_label.add_css_class (Granite.CssClass.WARNING);

        var box = new Gtk.Box (VERTICAL, 24);
        box.append (problem_label);
        box.append (how);
        box.append (meanwhile);
        box.append (paired);
        child = box;

        status_switch.notify["active"].connect (() => {
            if (!updating) {
                set_enabled.begin (status_switch.active);
            }
        });
        map.connect (() => update_state.begin ());
        update_state.begin ();
    }

    private async Variant systemd_call (string method, Variant? parameters) throws Error {
        var bus = yield Bus.get (SYSTEM);
        // Turning it on or off is for an administrator, who is asked
        return yield bus.call (
            "org.freedesktop.systemd1", "/org/freedesktop/systemd1", "org.freedesktop.systemd1.Manager",
            method, parameters, null, ALLOW_INTERACTIVE_AUTHORIZATION, -1
        );
    }

    private async void update_state () {
        var enabled = false;
        try {
            var reply = yield systemd_call ("GetUnitFileState", new Variant ("(s)", UNIT));
            enabled = reply.get_child_value (0).get_string () == "enabled";
        } catch (Error e) {
            debug ("%s", e.message);
        }

        updating = true;
        status_switch.active = enabled;
        updating = false;
        status_switch.sensitive = true;

        if (enabled) {
            description = _("This computer can be seen and controlled from your other computers.");
            status = _("Enabled");
            status_type = SUCCESS;
        } else {
            description = _("See and control this computer from another one in your tailnet, with sound.");
            status = _("Disabled");
            status_type = OFFLINE;
        }
    }

    private async void set_enabled (bool enable) {
        status_switch.sensitive = false;
        problem_label.visible = false;

        try {
            var units = new string[] { UNIT };
            if (enable) {
                yield systemd_call ("EnableUnitFiles", new Variant ("(^asbb)", units, false, false));
                yield systemd_call ("Reload", null);
                yield systemd_call ("RestartUnit", new Variant ("(ss)", UNIT, "replace"));
            } else {
                // Stopping it ends every session, and the desktops started with no screen
                yield systemd_call ("StopUnit", new Variant ("(ss)", UNIT, "replace"));
                yield systemd_call ("DisableUnitFiles", new Variant ("(^asb)", units, false));
                yield systemd_call ("Reload", null);
            }
        } catch (Error e) {
            warning ("Unable to %s Remote Control: %s", enable ? "start" : "stop", e.message);
            DBusError.strip_remote_error (e);
            problem_label.label = e.message;
            problem_label.visible = true;
        }

        yield update_state ();
    }
}
