
Name:           oculus-settings-sharing
Version:        27.0
Release:        %autorelease -b 8
Summary:        Sharing settings page
License:        GPL-3.0-or-later
URL:            https://github.com/oculus-desktop/oculus-settings-sharing
# This spec lives in the source repository; the archive is "git archive" of the released commit
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  meson
BuildRequires:  gcc
BuildRequires:  vala
BuildRequires:  gettext
BuildRequires:  desktop-file-utils
BuildRequires:  libappstream-glib
BuildRequires:  sassc
BuildRequires:  git
BuildRequires:  pkgconfig(gio-2.0)
BuildRequires:  pkgconfig(glib-2.0)
BuildRequires:  pkgconfig(gobject-2.0)
BuildRequires:  pkgconfig(granite-7)
BuildRequires:  pkgconfig(gtk4)
BuildRequires:  pkgconfig(libadwaita-1)
BuildRequires:  pkgconfig(libsecret-1)
BuildRequires:  pkgconfig(switchboard-3)
Requires:       rygel
# The Remote Desktop page makes the server's certificate with it
Requires:       openssl

BuildRequires:  dbus-daemon
BuildRequires:  xorg-x11-server-Xvfb

%description
settings-sharing originated at elementary OS
(https://github.com/elementary/settings-sharing). It has been heavily modified
and is now maintained by Oculus Desktop.

%prep
%autosetup

%build
%meson 
%meson_build

%install
%meson_install
%find_lang com.oculusdesktop.settings.sharing

%check
# as the repositories' CI runs them: a virtual X display, no accessibility bus, software rendering
export LANG=C.UTF-8 NO_AT_BRIDGE=1 GTK_A11Y=none GSK_RENDERER=cairo GSETTINGS_BACKEND=memory GDK_BACKEND=x11
export XDG_RUNTIME_DIR="$(mktemp -d)"
xvfb-run -a -s '-screen 0 1280x800x24' dbus-run-session -- meson test -C %{_vpath_builddir} --print-errorlogs --timeout-multiplier 3

%files -f com.oculusdesktop.settings.sharing.lang
%license COPYING
%{_libdir}/switchboard-3/
%{_metainfodir}/com.oculusdesktop.settings.sharing.metainfo.xml

%changelog
%autochangelog
