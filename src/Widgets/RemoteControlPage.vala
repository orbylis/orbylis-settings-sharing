/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// Orbylis Desktop: Remote Control, every way of using this computer from another one. The switch is the Porthole app's
// other end (orbylis-porthole-host), a system service that runs only while this is on, listening on the computer's
// Tailscale address and nowhere else. Other remote desktop apps have a section of their own.
public class Sharing.Widgets.RemoteControlPage : Switchboard.SettingsPage {
    private const string UNIT = "orbylis-porthole-hostd.service";

    private bool updating = false;
    private bool host_enabled = false;
    private Gtk.Label problem_label;
    private RemoteDesktopSection? remote_desktop = null;

    public static bool is_available () {
        return FileUtils.test ("/usr/lib/systemd/system/" + UNIT, EXISTS) || RemoteDesktopSection.is_available ();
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
        var awake_check = new Gtk.CheckButton.with_label (_("Stay awake while plugged in, so this computer can be reached"));
        var power_schema = SettingsSchemaSource.get_default ().lookup ("org.gnome.settings-daemon.plugins.power", true);
        if (power_schema != null) {
            var power_settings = new GLib.Settings ("org.gnome.settings-daemon.plugins.power");
            awake_check.active = power_settings.get_string ("sleep-inactive-ac-type") == "nothing";
            awake_check.toggled.connect (() => {
                power_settings.set_string ("sleep-inactive-ac-type", awake_check.active ? "nothing" : "suspend");
            });
        } else {
            awake_check.visible = false;
        }
        box.append (awake_check);

        if (RemoteDesktopSection.is_available ()) {
            remote_desktop = new RemoteDesktopSection ();
            remote_desktop.notify["enabled"].connect (show_state);
            box.append (new Gtk.Separator (HORIZONTAL));
            box.append (remote_desktop);
        }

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

        host_enabled = enabled;
        show_state ();
        status_switch.sensitive = true;
    }

    /* On while anything at all can get in */
    private void show_state () {
        var on = host_enabled || (remote_desktop != null && remote_desktop.enabled);

        updating = true;
        status_switch.active = on;
        updating = false;
        if (remote_desktop != null) {
            remote_desktop.allowed = on;
        }

        if (on) {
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
                // After the above, so that refusing to authenticate leaves everything as it was
                if (remote_desktop != null) {
                    yield remote_desktop.turn_off ();
                }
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
