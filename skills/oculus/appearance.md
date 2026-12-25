# Appearance

System Settings, Desktop, has all of this. From a terminal:

## Dark mode

Set the desktop's own key; apps and the panel follow it. Do not set `org.gnome.desktop.interface color-scheme`.

```sh
S=io.elementary.settings-daemon.prefers-color-scheme
gsettings get $S color-scheme
gsettings set $S color-scheme 'prefer-dark'      # or 'no-preference' for light
```

On a schedule: `prefer-dark-schedule` (`disabled`, `sunset-to-sunrise` or `manual`; check with `gsettings range`), with
`prefer-dark-schedule-from` and `-to` as hours.

## Accent colour

When a colour name fits two accents (green: lime or mint), pick the closer one and say which.

The accent belongs to the account, not to GSettings. Do not set `gtk-theme` by hand.

| 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 |
|---|---|---|---|---|---|---|---|---|---|----|----|
| automatic (from wallpaper) | strawberry | orange | banana | lime | mint | blueberry | grape | bubblegum | cocoa | slate | latte |

```sh
user=/org/freedesktop/Accounts/User$(id -u)
busctl --system get-property org.freedesktop.Accounts $user io.elementary.pantheon.AccountsService PrefersAccentColor
busctl --system set-property org.freedesktop.Accounts $user io.elementary.pantheon.AccountsService PrefersAccentColor i 5
```

## Wallpaper

System wallpapers are in `/usr/share/backgrounds`. Use a file that will stay where it is.

```sh
S=org.gnome.desktop.background
gsettings get $S picture-uri
gsettings get $S picture-uri-dark
gsettings set $S picture-uri 'file:///home/NAME/Pictures/photo.jpg'     # percent-encode spaces
gsettings set $S picture-uri-dark ''
gsettings set $S picture-options 'zoom'
```

## Text size and fonts

`org.gnome.desktop.interface`: `text-scaling-factor`, `font-name`, `document-font-name`, `monospace-font-name`.
The Fonts app installs fonts; files put in `~/.local/share/fonts` also work.
