---
name: oculus-report
description: Report a bug or a fault in Oculus Desktop or in any app that came with it, through the Feedback app. Use when the person wants to report, file or send feedback about a problem, or after finding one they may want fixed.
---

# Reporting a problem

You write the draft. The person reads it in Feedback and presses Post. Never file the issue yourself with `gh`, the
GitHub website or any other way, even if asked to "just send it": open the draft and tell them to press Post.

## 1. Is it ours to fix?

**Everything Oculus ships is in scope**, whoever wrote it: every part of the system image and every app from the
`oculus` Flatpak source, including unmodified Fedora and upstream software. Never turn someone away with "that is an
upstream bug". Note the upstream cause in the report if you know it.

| What is failing | How to tell | In scope |
|---|---|---|
| Part of the system | `rpm -qf <file>` names a package | Yes |
| A Flatpak app | `flatpak info --show-origin <app-id>` | Yes, if it says `oculus` |
| Something the person added (Flathub or Fedora app source, mise, toolbox, their own build) | origin, or its path under the home folder | Only if Oculus caused the fault. Otherwise point them to its own tracker |

## 2. Gather the facts

Ask the person only what you cannot find out: what they were doing, what they expected, whether it happens again.
For a crash, follow `oculus-diagnose-crash` first. Look for an existing report:

```sh
gh issue list --repo oculus-desktop/os-image --search "<words>" --state all --limit 10
```

This only reads. If `gh` is not signed in, skip it. If there is a matching report, show it and ask whether they still
want to file.

Feedback adds the system version, image digest and hardware itself. Do not add them.

## 3. Write the draft

A JSON file in the home folder, for example `~/.cache/oculus-report.json`:

```json
{
  "component": "com.oculusdesktop.mail",
  "title": "Mail closes when opening a draft with an attachment",
  "what_happened": "Plain description of what went wrong.",
  "expected": "What should have happened.",
  "steps": "One step\nper line",
  "cause": "Only if you have evidence; say what is inference.",
  "evidence": "The stack frames or log lines that show it.",
  "logs": "A short, relevant extract.",
  "area": "Pantheon desktop",
  "written_by": "Your name, for example Claude Code"
}
```

- `component` (required): the app id of a Flatpak, or for part of the system the exact RPM name, as printed by
  `rpm -qf --qf '%{name}\n' <file>` (the window manager is `oculus-gala`, not `gala`).
- `what_happened` (required).
- `area`: one of "Boot / bootc / upgrades", "Pantheon desktop", "Epiphany / media / PWAs",
  "Storage (stratis / composefs)", "Gaming (ntsync / Wine)", "Accounts (systemd-homed / oo7)", "Installer / images",
  "Other".
- The report becomes public. Leave out names, addresses, keys, tokens, file contents and memory from core dumps.
  Feedback removes what it recognises; do not rely on that.

## 4. Hand it over

```sh
setsid -f com.oculusdesktop.feedback --draft ~/.cache/oculus-report.json   # it runs as long as its window is open
```

Tell the person it is open for them to check, and that nothing is sent until they press Post. If they are not signed
in to GitHub, Feedback asks them to sign in first and shows the draft afterwards; pressing Back there drops it. If Feedback is already
in the middle of a report, it ignores the draft: ask them to finish or close it first.

If Feedback cannot open (no desktop session), show them the draft text and where to report:
`https://github.com/oculus-desktop/os-image/issues`. Security problems are not public: send them to
`https://oculusdesktop.com/security/#report-a-vulnerability` instead.
