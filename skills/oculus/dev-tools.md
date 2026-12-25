# Developer tools

`oculus-dev doctor` says what is wrong with the developer setup and how to fix it. `oculus-dev setup` sets up git.

## Already part of the system

git, git-lfs, gh, delta, difftastic, rg, fd, bat, eza, fzf, zoxide, tmux, direnv, yq, btop, htop, just, adb, podman.

Before installing anything, check whether it is already there: `command -v <name>`.

## Languages: mise

mise installs languages into the home folder. A missing command (`node`, `python`, `cargo`, `go`) fetches it.

```sh
mise ls
mise use --global node@lts
mise use python@3.13            # in a project folder: writes mise.toml there
mise upgrade
```

`OCULUS_NO_MISE_FALLBACK=1` turns the automatic fetching off.

## Anything else from Fedora: a toolbox

A toolbox is an ordinary Fedora container that shares the home folder. Packages install freely inside it.

```sh
toolbox list --containers
oculus-toolbox-enter             # enters the default toolbox, creating it (with build tools) the first time
toolbox run -c <name> sudo dnf install -y <package>
toolbox run -c <name> <command>
```

Always pass `-c` with a name from the list (usually `fedora-toolbox-<release>`): without it `toolbox run` looks for a
container that does not exist here.

`toolbox run` does not pass your environment variables through: put them in the command.

## Services

```sh
oculus-dev up postgres redis mailpit minio
oculus-dev list
oculus-dev down <name>
```

`podman` runs rootless, and the `docker` and compose commands work against it.

## Local HTTPS

`oculus-dev proxy`, then `oculus-dev route myapp 3000`, serves it at `https://myapp.localhost`.
