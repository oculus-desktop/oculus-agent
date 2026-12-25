# Apps

Apps are Flatpaks. Software (`com.oculusdesktop.appcenter`) is where the person installs, updates and removes them.
The `oculus` source is set up already; its apps are maintained by Oculus Desktop.

```sh
flatpak list --app --columns=application,version,origin,installation
flatpak search <name>                     # searches the configured sources only
flatpak remotes --columns=name,url
flatpak info <app-id>
flatpak info --show-permissions <app-id>
flatpak install -y oculus <app-id>   # -y: there is no terminal to answer the question; ask the person first
flatpak uninstall <app-id>                # ask first; --delete-data also erases the app's files, ask separately
flatpak run <app-id>                      # run from a terminal to read an app's error messages
```

- Look in the `oculus` source first. If the app is only in another source (Flathub, Fedora), say so and ask before the
  person adds it (System Settings, Applications, Software Sources). Apps from those are not maintained by Oculus.
- A few apps work outside the sandbox (Strata, for example) and can only be installed from Software. Send the person
  there.
- Apps update through Software, separately from the system.
- An app that cannot open a file is usually sandboxed: use its Open button, which grants that file.
