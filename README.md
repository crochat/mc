# Midnight Commander Enlightment Theme
This is just a 256 color very clean and nice to use Midnight Commander theme I've prepared years ago with Jean-Samuel Christophe.
Just use the files pretty much the way they're placed in the different folders, there's nothing else to say.
Be sure to export 256 color TERM variable in your .bashrc (or just in command line to test), the way it's
explained in home/user/.bashrc file.

## Installation
Run `./setup.sh` (as root or a sudoer). It installs `mc`, `unzip`, `zip` and `perl` when missing, using the first
package manager found: apt (Debian/Ubuntu), dnf (Fedora/RHEL 8+), yum (CentOS/RHEL 7), zypper (openSUSE/SLES),
pacman (Arch) or apk (Alpine, needs `bash`). It then deploys the skin, file highlighting, extensions,
and the user config for root and every user in `/home`.

## Extensions (file associations)
Every `extensions/*.ini` fragment (mc.ext.ini syntax) is merged by `setup.sh` into the system extension file,
between `### BEGIN/END mc-custom extensions ###` markers, right before the zip rule (mc stops at the first match).
Re-running the setup refreshes the block; the original file is saved once with a `.bak` suffix.

- mc >= 4.8.29: merged into `/etc/mc/mc.ext.ini` as is.
- older mc (e.g. RHEL/Rocky 9): automatically converted to the legacy `/etc/mc/mc.ext` syntax.
- `@EXTHELPERSDIR@` is replaced by the distribution's `ext.d` helpers directory, read from the stock file.

- `java-archives.ini`: open `.jar`, `.war`, `.ear` (and `.aar`, `.sar`, `.apk`, `.whl`) as zip archives.

Note: a user-level `~/.config/mc/mc.ext.ini` (or `mc.ext` for older mc) fully replaces the system file, so remove it to benefit from these rules.
Re-run the setup after an mc package upgrade if it replaced the system extension file.

## Shell links as root through sudo
mc shell links (`sh://host`) run `ssh [options] host 'echo SHELL:; /bin/sh'` (`FISH:` before mc 4.8.27).
That fails with a host where root cannot log in and the `~/.ssh/config` entry becomes root through sudo: ssh refuses
a command line together with `RemoteCommand` ("Cannot execute command-line and remote command"), and a forced tty
or an interactive `sudo -i` shell breaks mc's protocol.

Name such an entry `sudo_AT_<host>` (the convention the wrapper recognizes) and open `sh://sudo_AT_<host>` in mc:

    Host sudo_AT_myhost
        HostName myhost
        User admin
        RequestTTY force
        RemoteCommand sudo -i

`setup.sh` installs `bin/ssh` as `/usr/local/bin/ssh` (never over an existing non-mc-custom file). When ssh is started
by mc for a shell link to a `sudo_AT_*` alias, the wrapper adds `-o RemoteCommand=none -o RequestTTY=no` and runs
mc's command through `sudo -n -H -u <user> /bin/sh -c 'cd; <mc command>'`. Every other ssh call is passed unchanged
to the real client (next `ssh` in `PATH`). The same `Host` entry keeps working for interactive ssh.

- Target user: root, or the one a sudo `RemoteCommand` names (`sudo -u user`, `-iu user`, `--user=user`, `sudo su - user`).
- The remote sudo must not ask for a password (`NOPASSWD`, at least for `/bin/sh`) nor require a tty (`requiretty`);
  otherwise the connection fails ("sudo: a password is required" on stderr) and mc stays on the local directory.
- `/usr/local/bin` must come before `/usr/bin` in `PATH` (the default on common distributions).
- `MC_SSH_SUDO=0` disables the rewriting.

## Tests
`tests/run.sh [name...]` runs `setup.sh` twice in disposable Docker containers (Debian, Ubuntu, Fedora, Rocky 9
with dnf and yum, openSUSE Leap, Arch, Alpine) and checks the deployed files, plus an end-to-end test that
opens a `.war` in mc (driven through tmux) and `tests/ssh-wrapper.sh`. The repository is mounted read-only; nothing changes on the host.
`tests/ssh-wrapper.sh` also runs alone on the host (needs mc and tmux): it starts mc on `sh://` paths with a fake
ssh client behind the wrapper and checks the rewritten arguments, without any network access.
