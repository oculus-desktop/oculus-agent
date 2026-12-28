---
name: oculus-make-app
description: Write a desktop app for Oculus Desktop (GTK 4, Granite, Vala, packaged as a Flatpak). Use when the person wants an app, a tool, a utility or a small GUI made for this computer. For a game, use oculus-make-game.
---

# Making an app

Make one app that does one job, in the style of the system. The person should end up with it in their Applications menu.

The scripts below are in this skill's folder.

## 1. Set up

```sh
oculus-dev sdk -y                   # the SDK, the runtime and Flatpak Builder, once
./scaffold io.github.<user>.<name> "Name"
```

The project lands in `~/Projects/<last part of the app id>`. Ask the person for the name if they gave none. Never write over an existing
folder. You need no compiler on the system: it is all in the SDK.

## 2. Build and run

From the project folder:

```sh
flatpak run org.flatpak.Builder --user --install --force-clean build-dir <app-id>.yml
flatpak run <app-id>
```

Do not run the app yourself while working: it would open on the person's screen. Look at it instead (step 4).

## 3. Write it

- **Style:** Granite widgets and style classes (`Granite.CssClass`), a `Gtk.HeaderBar`, no custom colours or CSS that
  fights the light and dark styles. The interface guidelines: <https://oculusdesktop.com/developers/hig.md>
- **Flat windows:** for a window with no bar of its own (a page and its header as one surface, or a sidebar beside one),
  use `Marble.FlatPage`, `Marble.FlatSidebar` or `Marble.FlatLayout`, so that themes can make it glass. Put the
  `Gtk.HeaderBar` inside the page and set the window's `titlebar` to `new Gtk.Grid () { visible = false }`. In
  `meson.build` add `dependency('marble-9')` and `dependency('libadwaita-1')`. Never add the `glass` or `glass-pane`
  classes yourself.
- **Wording:** plain, in the words of the person's task. Buttons say what they do.
- **Keyboard:** everything reachable without a mouse; Ctrl+Q quits.
- **Files:** use `Gtk.FileDialog`, which needs no permission in the manifest. Save settings and data under
  `Environment.get_user_config_dir ()` and `get_user_data_dir ()`. Write files atomically
  (`File.replace_contents`), and never change the person's originals without being asked.
- **Waiting:** nothing slow on the main loop. Use `async` calls; watch files with `FileMonitor` instead of polling.
- **Untrusted text:** text from files or the network goes into labels as text, never as markup.
- **Permissions:** add to `finish-args` only what the app cannot work without, and tell the person what it allows.
  `--share=network` only if it uses the network. Never `--filesystem=host`.
- Add new source files to `meson.build`. Keep the `Look.at` call after presenting the main window.

API reference and guides: <https://oculusdesktop.com/developers/apps/>.

## 4. Look at it

After building:

```sh
./look.sh <app-id>
./look.sh --dark <app-id>
```

Open both pictures. Check that nothing is clipped, cramped or unreadable in either. To see another state (with data, an
error, a second view), have the app start in it when an environment variable of your own is set, only while
`OCULUS_LOOK` is set, pass it with `flatpak run --env=`, and take the picture the same way.

## 5. Finish

Replace the placeholder text in `data/app.desktop` and `data/app.metainfo.xml`, and draw an icon in `data/icon.svg`
(a build fails without one). Build once more, look once more, and tell the person the app is in their Applications menu,
where the project is, and how to remove it (`flatpak uninstall --user <app-id>`).

Publishing it for others is a separate step they must ask for.
