# Settings

Most desktop settings are GSettings. Always `get` before `set`, and `reset` returns a key to the system default.

```sh
gsettings list-schemas | grep -E '^(io\.elementary|com\.oculusdesktop|org\.gnome\.desktop)'
gsettings list-recursively <schema>
gsettings range <schema> <key>          # allowed values
gsettings describe <schema> <key>
gsettings get <schema> <key>
gsettings set <schema> <key> <value>
gsettings reset <schema> <key>
```

| About | Schema |
|---|---|
| Panel | `io.elementary.desktop.wingpanel` |
| Dock | `io.elementary.dock` (`launchers`, `icon-size`, `autohide-mode`) |
| Window manager shortcuts | `org.gnome.desktop.wm.keybindings`, `io.elementary.desktop.wm.keybindings`, `org.gnome.mutter.keybindings` |
| Night light | `org.gnome.settings-daemon.plugins.color` |
| Power | `org.gnome.settings-daemon.plugins.power` |
| Keyboard layouts and options | `org.gnome.desktop.input-sources` |
| Touchpad and mouse | `org.gnome.desktop.peripherals.*` |

Do not edit dconf files or anything under `/usr`. Things that are not settings keys (accounts, network, printers,
displays, Bluetooth) belong in System Settings: open it with `xdg-open settings://<page>` and tell the person what to
press.

## Keyboard shortcuts

Common defaults: Super opens Applications, Super+A shows all windows, Super+T opens Terminal, Super+Shift+A opens a
coding agent, Super+Left/Right switches workspace, Ctrl+Super+Left/Right tiles, Print takes a screenshot.

Before binding a key, find what already uses it, and tell the person what it did:

```sh
gsettings list-recursively | grep -i '<Super><Shift>a'
```

A shortcut for a command of their own is a custom keybinding. Append to the list without dropping what is in it:

```sh
S=org.gnome.settings-daemon.plugins.media-keys
gsettings get $S custom-keybindings
P=/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0/     # pick an unused number
gsettings set $S.custom-keybinding:$P name 'My command'
gsettings set $S.custom-keybinding:$P command 'flatpak run org.example.App'
gsettings set $S.custom-keybinding:$P binding '<Super><Shift>e'
gsettings set $S custom-keybindings "['$P']"                                     # the old entries and this one
```
