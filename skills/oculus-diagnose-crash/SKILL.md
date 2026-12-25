---
name: oculus-diagnose-crash
description: Find out why a program crashed on Oculus Desktop. Use for a crash, segfault, core dump, an app that closes by itself or "why did X stop working", for both Flatpak apps and parts of the desktop.
---

# Diagnosing a crash

Only look: change nothing, install nothing on the system, delete nothing but what you extracted yourself.

## 1. Find it

```sh
coredumpctl list --no-pager --since=-7days
coredumpctl info --no-pager <PID>                 # signal, program, unit, and the recorded stack (long: mostly module names)
```

`si_code: SI_USER` in that output means another process sent the signal: the program did not fault by itself.

No core dump? It may not have crashed: check `journalctl --user -b --no-pager` for an error exit, and
`journalctl -b -k --no-pager | grep -i -E 'oom|out of memory|segfault'`.

## 2. Say what the program is

- A Flatpak app (executable under `/app/`): `flatpak info <app-id>` for version and origin.
- Part of the system: `rpm -qf <executable>`.
- Something from the home folder, mise or a toolbox: say so; it is not part of Oculus.

## 3. Get a readable stack

```sh
oculus-coredump-debug --stack <PID>
```

This uses `eu-stack`, which is part of the system: no toolbox and nothing to install. It fetches symbols from the
Oculus and Fedora debuginfo servers by build id, so the first run can take a few minutes. The first thread printed is
the one that crashed.

Only if the stack is not enough (values of variables, registers), use gdb in a toolbox: `toolbox run -c <name> sudo dnf
install -y gdb` (ask first; names from `toolbox list --containers`), then
`printf 'bt full\nquit\n' | oculus-coredump-debug <PID>`.

A core holds the program's memory, which can include passwords. Do not copy it anywhere, do not paste memory contents
into the chat or a report. If you dumped one yourself with `coredumpctl dump`, delete it.

## 4. Look around it

```sh
journalctl --no-pager _PID=<PID> | tail -30
coredumpctl list --no-pager <executable>          # has it done this before, and since when
cat /run/oculus/bootc-status.json                 # did a system update come in just before the first one
flatpak history --columns=time,change,application | tail -20
```

## 5. Report back

In this order, in plain words:

1. What crashed and how (signal, the function at the top of the stack).
2. What the evidence shows.
3. What you infer from it, marked as inference. Never make up a function or a line that was not in the output.
4. What the person can do now: a setting, a restart, rolling back (see the `oculus` skill), or nothing.

A crash in anything that came with Oculus or from the `oculus` app source is for Oculus to fix, wherever the code was
written. Offer to report it with the `oculus-report` skill.
