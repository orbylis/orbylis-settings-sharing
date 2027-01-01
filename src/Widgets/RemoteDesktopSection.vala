/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop
 */

// Orbylis Desktop: the part of the Remote Control page for other remote desktop apps, which reach this session over
// RDP (gnome-remote-desktop, screen-sharing mode). Gala locks the session while a client is connected, so a client
// needs the name and password set here and then the account password.
public class Sharing.Widgets.RemoteDesktopSection : Gtk.Box {
    private const string SCHEMA = "org.gnome.desktop.remote-desktop.rdp";
    private const string UNIT = "gnome-remote-desktop.service";

    private GLib.Settings rdp_settings;
    private Gtk.Entry username_entry;
    private Gtk.PasswordEntry password_entry;
    private Gtk.Button save_button;
    private Gtk.Label saved_label;
    private Gtk.Label address_label;
    private Gtk.Label fingerprint_label;
    private Gtk.Label warning_label;
    private bool has_credentials = false;
    private bool updating = false;
    private Gtk.Switch enable_switch;
    private Gtk.Label hint_label;

    private Secret.Schema secret_schema;

    /* Whether remote desktop apps are let in */
    public bool enabled { get; private set; }
    /* Whether the page's own switch is on, without which this one cannot be turned on */
    public bool allowed { get; set; }

    public static bool is_available () {
        var source = SettingsSchemaSource.get_default ();
        return source != null && source.lookup (SCHEMA, true) != null;
    }

    public RemoteDesktopSection () {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 24);
    }

    construct {
        rdp_settings = new GLib.Settings (SCHEMA);
        // The name the server looks its credentials up by
        secret_schema = new Secret.Schema (
            "org.gnome.RemoteDesktop.RdpCredentials", Secret.SchemaFlags.NONE,
            "credentials", Secret.SchemaAttributeType.STRING
        );

        warning_label = new Gtk.Label (null) {
            wrap = true,
            xalign = 0,
            visible = false
        };
        warning_label.add_css_class (Granite.CssClass.WARNING);

        address_label = new Gtk.Label (null) {
            selectable = true,
            wrap = true,
            xalign = 0
        };

        username_entry = new Gtk.Entry () {
            hexpand = true
        };

        password_entry = new Gtk.PasswordEntry () {
            show_peek_icon = true,
            hexpand = true
        };

        saved_label = new Gtk.Label (null) {
            wrap = true,
            xalign = 0,
            hexpand = true
        };
        saved_label.add_css_class (Granite.CssClass.DIM);

        save_button = new Gtk.Button.with_label (_("Save")) {
            halign = END,
            sensitive = false
        };

        var credentials_info = new Gtk.Label (
            _("Remote desktop apps ask for this name and password. Your account password is asked for afterwards, on the lock screen.")
        ) {
            wrap = true,
            xalign = 0
        };
        credentials_info.add_css_class (Granite.CssClass.DIM);

        fingerprint_label = new Gtk.Label (null) {
            selectable = true,
            wrap = true,
            wrap_mode = CHAR,
            xalign = 0
        };
        fingerprint_label.add_css_class ("monospace");

        var grid = new Gtk.Grid () {
            column_spacing = 12,
            row_spacing = 6
        };
        grid.attach (field_label (_("Address:"), address_label), 0, 0);
        grid.attach (address_label, 1, 0, 2);
        grid.attach (field_label (_("User name:"), username_entry), 0, 1);
        grid.attach (username_entry, 1, 1, 2);
        grid.attach (field_label (_("Password:"), password_entry), 0, 2);
        grid.attach (password_entry, 1, 2, 2);
        grid.attach (saved_label, 1, 3);
        grid.attach (save_button, 2, 3);
        grid.attach (credentials_info, 1, 4, 2);

        var fingerprint_info = new Gtk.Label (
            _("Certificate fingerprint. On the first connection, check that your remote desktop app shows the same one.")
        ) {
            wrap = true,
            xalign = 0
        };
        fingerprint_info.add_css_class (Granite.CssClass.DIM);

        var fingerprint_box = new Gtk.Box (VERTICAL, 6);
        fingerprint_box.append (fingerprint_info);
        fingerprint_box.append (fingerprint_label);

        enable_switch = new Gtk.Switch () {
            valign = CENTER
        };
        var enable_label = new Granite.HeaderLabel (_("Other remote desktop (RDP) apps")) {
            hexpand = true,
            mnemonic_widget = enable_switch,
            secondary_text = _("For computers without Porthole, such as Windows. They connect over your local network or Tailscale.")
        };
        var enable_box = new Gtk.Box (HORIZONTAL, 12);
        enable_box.append (enable_label);
        enable_box.append (enable_switch);

        // Why the switch cannot be turned on, when it cannot
        hint_label = new Gtk.Label (null) {
            wrap = true,
            xalign = 0
        };
        hint_label.add_css_class (Granite.CssClass.DIM);

        append (enable_box);
        append (hint_label);
        append (warning_label);
        append (grid);
        append (fingerprint_box);

        username_entry.changed.connect (update_save_button);
        password_entry.changed.connect (update_save_button);
        password_entry.activate.connect (() => {
            if (save_button.sensitive) {
                save_credentials.begin ();
            }
        });
        save_button.clicked.connect (() => save_credentials.begin ());

        enable_switch.notify["active"].connect (() => {
            if (!updating) {
                apply_enabled.begin (enable_switch.active);
            }
        });
        notify["allowed"].connect (update_state);
        rdp_settings.changed["enable"].connect (update_state);
        map.connect (() => {
            update_address ();
            update_warning.begin ();
        });

        update_fingerprint ();
        load_credentials.begin ();
        update_state ();
    }

    private Gtk.Label field_label (string text, Gtk.Widget widget) {
        return new Gtk.Label (text) {
            halign = END,
            valign = BASELINE_CENTER,
            mnemonic_widget = widget
        };
    }

    private void update_save_button () {
        save_button.sensitive = username_entry.text.strip () != "" && password_entry.text != "";
    }

    private void update_state () {
        var on = rdp_settings.get_boolean ("enable");

        updating = true;
        enable_switch.active = on;
        updating = false;
        // Turning it off has to work even if the saved password cannot be read
        enable_switch.sensitive = on || (allowed && has_credentials);

        hint_label.visible = !enable_switch.sensitive;
        hint_label.label = !allowed ? _("Turn on Remote Control to use this.") :
            _("Save a user name and password below to turn this on.");
        enabled = on;
    }

    /* Turning Remote Control off turns this off too */
    public async void turn_off () {
        if (rdp_settings.get_boolean ("enable")) {
            yield apply_enabled (false);
        }
    }

    private async void load_credentials () {
        try {
            var serialized = yield Secret.password_lookup (secret_schema, null);
            if (serialized != null) {
                var credentials = Variant.parse (new VariantType ("a{sv}"), serialized);
                var username = credentials.lookup_value ("username", VariantType.STRING);
                if (username != null) {
                    username_entry.text = username.get_string ();
                    has_credentials = true;
                    saved_label.label = _("A password is saved. Type a new one to change it.");
                }
            }
        } catch (Error e) {
            warning ("Unable to read the remote desktop password: %s", e.message);
        }

        update_state ();
    }

    private async void save_credentials () {
        save_button.sensitive = false;

        var builder = new VariantBuilder (new VariantType ("a{sv}"));
        builder.add ("{sv}", "username", new Variant.string (username_entry.text.strip ()));
        builder.add ("{sv}", "password", new Variant.string (password_entry.text));

        try {
            yield Secret.password_store (
                secret_schema, Secret.COLLECTION_DEFAULT, "GNOME Remote Desktop RDP credentials",
                builder.end ().print (true), null
            );
            password_entry.text = "";
            has_credentials = true;
            saved_label.label = _("Saved.");
        } catch (Error e) {
            saved_label.label = _("Could not save the password: %s").printf (e.message);
        }

        update_save_button ();
        update_state ();
    }

    private async void apply_enabled (bool enable) {
        enable_switch.sensitive = false;

        try {
            var bus = yield Bus.get (SESSION);
            if (enable) {
                yield ensure_certificate ();
                rdp_settings.set_string ("screen-share-mode", "extend");
                // The firewall's Tailscale zone lets in the usual port only, so do not move to another one
                rdp_settings.set_boolean ("negotiate-port", false);
                rdp_settings.set_boolean ("view-only", false);
                rdp_settings.set_boolean ("enable", true);

                yield systemd_call (bus, "EnableUnitFiles", new Variant ("(^asbb)", new string[] { UNIT }, false, false));
                yield systemd_call (bus, "Reload", null);
                yield systemd_call (bus, "RestartUnit", new Variant ("(ss)", UNIT, "replace"));
            } else {
                rdp_settings.set_boolean ("enable", false);

                // Stopping the server also drops whoever is connected
                yield systemd_call (bus, "StopUnit", new Variant ("(ss)", UNIT, "replace"));
                yield systemd_call (bus, "DisableUnitFiles", new Variant ("(^asb)", new string[] { UNIT }, false));
                yield systemd_call (bus, "Reload", null);
            }
        } catch (Error e) {
            warning ("Unable to %s Remote Desktop: %s", enable ? "start" : "stop", e.message);
            if (enable) {
                rdp_settings.set_boolean ("enable", false);
            }
            saved_label.label = e.message;
        }

        update_state ();
        update_fingerprint ();
    }

    private async void systemd_call (DBusConnection bus, string method, Variant? parameters) throws Error {
        yield bus.call (
            "org.freedesktop.systemd1", "/org/freedesktop/systemd1", "org.freedesktop.systemd1.Manager",
            method, parameters, null, NONE, -1
        );
    }

    // A self-signed certificate of our own, made once so that clients keep recognizing this computer
    private async void ensure_certificate () throws Error {
        var cert = rdp_settings.get_string ("tls-cert");
        var key = rdp_settings.get_string ("tls-key");
        if (cert != "" && key != "" && FileUtils.test (cert, EXISTS) && FileUtils.test (key, EXISTS)) {
            return;
        }

        var dir = Path.build_filename (Environment.get_user_data_dir (), "gnome-remote-desktop");
        DirUtils.create_with_parents (dir, 0700);
        cert = Path.build_filename (dir, "rdp-tls.crt");
        key = Path.build_filename (dir, "rdp-tls.key");

        var openssl = new Subprocess (
            STDERR_SILENCE,
            "openssl", "req", "-x509", "-newkey", "rsa:3072", "-nodes", "-days", "3650",
            "-subj", "/CN=%s".printf (Environment.get_host_name ()), "-keyout", key, "-out", cert
        );
        yield openssl.wait_check_async ();
        FileUtils.chmod (key, 0600);

        rdp_settings.set_string ("tls-cert", cert);
        rdp_settings.set_string ("tls-key", key);
    }

    private void update_fingerprint () {
        var path = rdp_settings.get_string ("tls-cert");
        string? fingerprint = null;

        try {
            if (path != "") {
                string pem;
                FileUtils.get_contents (path, out pem);

                var start = pem.index_of ("-----BEGIN CERTIFICATE-----");
                var end = pem.index_of ("-----END CERTIFICATE-----");
                if (start >= 0 && end > start) {
                    start += "-----BEGIN CERTIFICATE-----".length;
                    var der = Base64.decode (pem.substring (start, end - start).replace ("\n", "").replace ("\r", ""));
                    var hex = Checksum.compute_for_data (SHA256, der);

                    var pairs = new StringBuilder ();
                    for (var i = 0; i < hex.length; i += 2) {
                        if (i > 0) {
                            pairs.append_c (':');
                        }
                        pairs.append (hex.substring (i, 2));
                    }
                    fingerprint = pairs.str;
                }
            }
        } catch (Error e) {
            warning ("Unable to read the certificate: %s", e.message);
        }

        fingerprint_label.label = fingerprint ?? _("Made when this is first turned on.");
    }

    private void update_address () {
        var addresses = "%s.local".printf (Environment.get_host_name ().split (".")[0]);

        try {
            // Connecting a datagram socket sends nothing; it only picks the address other computers would use
            var socket = new Socket (IPV4, DATAGRAM, UDP);
            socket.connect (new InetSocketAddress (new InetAddress.from_string ("192.0.2.1"), 9));
            var local = (InetSocketAddress) socket.get_local_address ();
            addresses = _("%s or %s").printf (addresses, local.address.to_string ());
        } catch (Error e) {
            debug ("No network address: %s", e.message);
        }

        var port = rdp_settings.get_value ("port").get_uint16 ();
        address_label.label = port == 3389 ? addresses : _("%s, port %u").printf (addresses, port);
    }

    private async void update_warning () {
        string[] problems = {};

        var lockdown = new GLib.Settings ("org.gnome.desktop.lockdown");
        if (lockdown.get_boolean ("disable-lock-screen")) {
            problems += _("The lock screen is turned off, so anyone with the remote desktop password gets straight into your session.");
        }

        try {
            var bus = yield Bus.get (SYSTEM);
            var found = yield bus.call (
                "org.freedesktop.Accounts", "/org/freedesktop/Accounts", "org.freedesktop.Accounts",
                "FindUserByName", new Variant ("(s)", Environment.get_user_name ()), new VariantType ("(o)"), NONE, -1
            );
            var property = yield bus.call (
                "org.freedesktop.Accounts", found.get_child_value (0).get_string (), "org.freedesktop.DBus.Properties",
                "Get", new Variant ("(ss)", "org.freedesktop.Accounts.User", "PasswordMode"),
                new VariantType ("(v)"), NONE, -1
            );
            // 2 is "no password"
            if (property.get_child_value (0).get_variant ().get_int32 () == 2) {
                problems += _("Your account has no password, so anyone with the remote desktop password gets into your session.");
            }
        } catch (Error e) {
            debug ("Unable to check the account password: %s", e.message);
        }

        warning_label.label = string.joinv ("\n", problems);
        warning_label.visible = problems.length > 0;
    }
}
