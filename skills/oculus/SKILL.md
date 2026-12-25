---
name: oculus
description: How to change or look after this computer, which runs Oculus Desktop. Use before changing settings, appearance, wallpaper or keyboard shortcuts, installing or removing apps and command-line tools, updating, rolling back or troubleshooting the system, and before running dnf, rpm-ostree, bootc or sudo here.
---

# Oculus Desktop

This computer runs Oculus Desktop: a Fedora-based system shipped as one read-only image, with the Pantheon desktop
(panel, dock, System Settings). It is not an ordinary Fedora, and habits from one do not work here.

## Rules

1. **The system is read-only.** Never install packages onto it (`dnf`, `rpm-ostree install`), never switch or edit the
   image (`bootc switch`, `bootc usr-overlay`), and never work around this. See the table below for where things go.
2. **Changing a setting:** read the current value first, tell the person what it was, then change it and read it back.
3. **Ask before** adding a software source, restarting, signing out, rolling back, removing an app or deleting files.
4. **`sudo`** only in a terminal the person can see, where they type the password. Never ask for the password in chat.
5. **Supervised (child) accounts:** some things need a parent. Read [family.md](family.md) before working around a
   refusal. Never work around it.
6. Say what you could not check. If the change can only be seen on screen, ask the person to look.

## Where things go

| Wanted | Use | Read |
|---|---|---|
| A desktop app | Flatpak, through Software or `flatpak install oculus <id>` | [apps.md](apps.md) |
| A language or its package manager (node, python, go, rust) | mise | [dev-tools.md](dev-tools.md) |
| A compiler, a `-devel` package, any other Fedora package | a toolbox | [dev-tools.md](dev-tools.md) |
| A database or other service | `oculus-dev up`, or podman | [dev-tools.md](dev-tools.md) |

## Topics

- [apps.md](apps.md): installing, removing and updating apps
- [dev-tools.md](dev-tools.md): mise, toolbox, containers, git
- [settings.md](settings.md): reading and changing desktop settings, shortcuts, panel and dock
- [appearance.md](appearance.md): dark mode, accent colour, wallpaper, fonts
- [updates-recovery.md](updates-recovery.md): system updates, rollback, snapshots, troubleshooting
- [family.md](family.md): supervised accounts

For a crash use the `oculus-diagnose-crash` skill; to report a fault, `oculus-report`; to write an app,
`oculus-make-app`; to make a game, `oculus-make-game`.
