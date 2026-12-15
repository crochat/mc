# Context

## Objective
Deploy a Midnight Commander customization (enlightment256 skin, file highlighting, extensions, user config, ssh
wrapper) with `setup.sh` on common Linux distributions, tested in disposable containers (`tests/run.sh`).

## Decisions
- Extensions are merged between markers into the system `mc.ext.ini` (or converted to legacy `mc.ext` for mc < 4.8.29).
- mc shell links (`sh://`) through a sudo `RemoteCommand`: solved by a transparent `ssh` wrapper (`bin/ssh`, installed
  as `/usr/local/bin/ssh`) rather than a `mc` launcher, because distribution aliases (`mc-wrapper.sh`) call
  `/usr/bin/mc` by absolute path and would bypass a launcher. The wrapper only rewrites calls whose parent process is
  `mc`, whose host is a `sudo_AT_*` alias and whose last argument is mc's `echo SHELL:; /bin/sh` (`echo FISH:; /bin/sh` before mc 4.8.27, e.g. Rocky 9);
  everything else is `exec`ed to the real ssh unchanged.
- Recognition by naming convention: only `sudo_AT_<host>` ssh aliases are rewritten (explicit opt-in, readable;
  decided 2026-12-15). `RemoteCommand` only gives the target user (`-u`, `su - user`), default root.
- The rewritten call uses `sudo -n` (fail fast): mc's shell protocol cannot answer a sudo password prompt.

## Verified behavior
- mc 4.8.33 runs `ssh [-C] [-p port] [-l user] host 'echo SHELL:; /bin/sh'` as a direct child.
- OpenSSH rejects a command line plus `RemoteCommand` ("Cannot execute command-line and remote command");
  `-o RemoteCommand=none -o RequestTTY=no` on the command line overrides the config entry.
- End-to-end (2026-12-15) against a Debian sshd container with `PermitRootLogin no`, a NOPASSWD sudoer and
  alias `sudo_AT_box`, `RequestTTY force` + `RemoteCommand sudo -i`: mc lists `/root` as root through the wrapper, fails without it;
  with a password-requiring sudoer the link fails cleanly ("sudo: a password is required").

- Transparency (2026-12-15): calls not rewritten give identical results directly and through the wrapper
  (`tests/ssh-e2e.sh`: 19 ssh uses against a real sshd; `tests/ssh-wrapper.sh`: byte-level arguments, environment,
  stdin, PID, exit code; containers: real client of 8 distributions). Overhead about 2 ms per call.
- Pitfalls found while hardening: a "first other ssh in PATH" lookup loops with a user wrapper placed before ours
  (fixed: next ssh after our own PATH entry); Fedora merges sbin into bin (`/usr/local/sbin/ssh` is the same
  file, compare with `-ef`); minimal images lack `cmp` (tests use `cksum`); ssh keeps the first value read for
  an option (specific `Host` blocks first); `scp`, `sftp` and `ProxyJump` use `/usr/bin/ssh` by full path.
- Residual differences, from `/bin/sh` itself: `PWD` exported when absent, `SHLVL` changed by bash/busybox.

## Open issues / next steps
- No support for a sudo password in shell links (would need an askpass mechanism outside mc's protocol).
- BASE initialized (claude-code, agents-md); no project-specific agent or process yet. `routing.fallback` was removed
  from `base.config.json`: the framework agent it points to lives outside the repo and was rendered as an absolute path.
