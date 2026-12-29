Name:           oculus-agent
Version:        27.0
Release:        %autorelease -b 15
Summary:        Start coding agents with a Strata snapshot and the local model
License:        GPL-3.0-or-later
URL:            https://github.com/oculus-desktop/oculus-agent
# This spec lives in the source repository; the archive is "git archive" of the released commit
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  meson
BuildRequires:  gcc
BuildRequires:  vala
BuildRequires:  gettext
BuildRequires:  desktop-file-utils
BuildRequires:  libappstream-glib
BuildRequires:  pkgconfig(glib-2.0)
BuildRequires:  pkgconfig(gobject-2.0)
BuildRequires:  pkgconfig(gio-2.0)
BuildRequires:  pkgconfig(gio-unix-2.0)
BuildRequires:  pkgconfig(json-glib-1.0)
BuildRequires:  pkgconfig(libsoup-3.0)
BuildRequires:  pkgconfig(libsecret-1)
# The question asked before an app's first task
BuildRequires:  pkgconfig(gtk4)
BuildRequires:  pkgconfig(granite-9)
# The task service test
BuildRequires:  /usr/bin/glib-compile-schemas
BuildRequires:  bubblewrap
BuildRequires:  python3
BuildRequires:  bash
BuildRequires:  dbus-daemon
Requires:       oculus-models
# --ask shuts the agent in a sandbox, with a private bus for Antigravity's keyring
Requires:       bubblewrap
Requires:       dbus-daemon
# A task that may run commands gets a network of its own, with this computer and the local network shut out
Requires:       passt
Requires:       nftables
Requires:       iproute

%description
oculus-agent starts a coding agent (Claude Code, Codex, Antigravity, Gemini
CLI, GitHub Copilot, OpenCode, Qwen Code or Goose) in a terminal, offers to
install and sign in to it with mise, with the local model service set up when
asked and a Strata snapshot taken first, and can undo a session with --undo.
Reports how much of its usage limits each installed agent has used. Refuses to
run when AI is turned off.

%prep
%autosetup

%build
%meson
%meson_build

%check
%meson_test

%install
%meson_install

%files
%license LICENSE
%doc README.md
%{_bindir}/oculus-agent
%{_bindir}/oculus-agent-consent
%{_datadir}/dbus-1/services/com.oculusdesktop.AgentTasks.service
%{_datadir}/oculus-agent/task-tools.json
%{_datadir}/applications/com.oculusdesktop.agent*.desktop
%{_datadir}/glib-2.0/schemas/com.oculusdesktop.agent.gschema.xml
%{_datadir}/oculus-agent/agents.json
%{_datadir}/oculus/skills/

%changelog
%autochangelog
