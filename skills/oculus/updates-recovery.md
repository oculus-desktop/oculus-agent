# Updates, rollback and recovery

The whole system updates as one signed image. It is downloaded and staged by itself, applies at the next restart, and
never restarts the computer on its own. The previous image is kept.

## Looking

```sh
cat /run/oculus/bootc-status.json      # booted, staged and rollback images; needs no password
sudo bootc status
```

## Updating and going back

Point the person at System Settings, System: it shows what changes, offers **Restart to Apply Update** and roll back.
If they want it done from a terminal, ask first, then `sudo bootc rollback` and restart. Leave upgrading to System
Settings, which checks that installed apps will still work.

A rollback or an update leaves files, apps and settings alone. Apps update separately, in Software.

## Files

There is no backup app. Strata (install from Software) keeps snapshots of the home folder. Before a large change to the
person's files, copy them aside first, and say where.

## Troubleshooting

```sh
journalctl -b -p warning --no-pager | tail -100
journalctl --user -b --no-pager | tail -100
systemctl --failed
systemctl --user --failed
flatpak run <app-id>                    # read the app's own messages
oculus-dev doctor                       # developer tools
```

Something that broke after an update: compare the booted and rollback versions in the status file. Rolling back is safe
to suggest. Then offer the `oculus-report` skill: a fault in anything Oculus ships is for Oculus to fix.
