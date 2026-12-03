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

## Tests
`tests/run.sh [name...]` runs `setup.sh` twice in disposable Docker containers (Debian, Ubuntu, Fedora, Rocky 9
with dnf and yum, openSUSE Leap, Arch, Alpine) and checks the deployed files, plus an end-to-end test that
opens a `.war` in mc (driven through tmux). The repository is mounted read-only; nothing changes on the host.
