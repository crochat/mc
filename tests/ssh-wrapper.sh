#!/bin/sh
# Tests the mc ssh wrapper (bin/ssh) without any network: a fake "real" ssh placed after the wrapper
# in PATH answers `ssh -G` with a given RemoteCommand and records the arguments of the real call.
# mc itself is started (inside tmux) on a sh:// path, so the wrapper sees a genuine mc parent.
# Usage: tests/ssh-wrapper.sh [wrapper path]   (default: bin/ssh of this repository). Needs mc and tmux.
set -u
wrapper=${1:-$(cd "$(dirname "$0")/.." && pwd)/bin/ssh}
work=$(mktemp -d)
failures=0
mkdir -p "$work/wrap" "$work/real"
cp "$wrapper" "$work/wrap/ssh"
chmod +x "$work/wrap/ssh"
cat >"$work/real/ssh" <<EOF
#!/bin/sh
if [ "\$1" = -G ]; then
	[ -n "\$(cat $work/remote)" ] && echo "remotecommand \$(cat $work/remote)"
	exit 0
fi
for a in "\$@"; do printf '[%s] ' "\$a"; done >$work/args
exit 1
EOF
chmod +x "$work/real/ssh"

check() { # label, value, expected (fixed string)
	if [ "$2" = "$3" ]; then status=ok; else status=FAIL; failures=$((failures + 1)); fi
	printf '  %-4s %-26s %s\n' "$status" "$1" "$2"
	[ "$status" = ok ] || printf '       %-26s %s\n' "expected" "$3"
}

# Opens url in mc with the given RemoteCommand, prints the arguments received by the real ssh.
through_mc() { # remotecommand, url
	printf '%s' "$1" >"$work/remote"
	rm -f "$work/args"
	tmux -S "$work/sock" new-session -d -x 150 -y 40 \
		"PATH=$work/wrap:$work/real:\$PATH TERM=screen-256color mc -u '$2' /"
	i=0
	while [ ! -f "$work/args" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
	tmux -S "$work/sock" kill-server >/dev/null 2>&1
	cat "$work/args" 2>/dev/null
}

# mc >= 4.8.27 sends "echo SHELL:; /bin/sh", older versions (fish VFS) "echo FISH:; /bin/sh".
plain=$(through_mc '' sh://myhost/)
case $plain in *FISH:*) tag=FISH ;; *) tag=SHELL ;; esac
mc_cmd="[echo $tag:; /bin/sh] "
rewrite="[-o] [RemoteCommand=none] [-o] [RequestTTY=no]"
cd_cmd="/bin/sh -c 'cd; echo $tag:; /bin/sh'] "

check "no RemoteCommand" "$plain" "[myhost] $mc_cmd"
check "sudo -i" "$(through_mc 'sudo -i' sh://sudo_AT_h/)" \
	"$rewrite [sudo_AT_h] [sudo -n -H -u root $cd_cmd"
check "port and user kept" "$(through_mc 'sudo -i' sh://bob@sudo_AT_h:2222/)" \
	"$rewrite [-p] [2222] [-l] [bob] [sudo_AT_h] [sudo -n -H -u root $cd_cmd"
check "sudo -iu user" "$(through_mc 'sudo -iu postgres' sh://sudo_AT_h/)" \
	"$rewrite [sudo_AT_h] [sudo -n -H -u postgres $cd_cmd"
check "sudo --user=user" "$(through_mc '/usr/bin/sudo -i --user=www' sh://sudo_AT_h/)" \
	"$rewrite [sudo_AT_h] [sudo -n -H -u www $cd_cmd"
check "sudo su - user" "$(through_mc 'sudo su - oracle' sh://sudo_AT_h/)" \
	"$rewrite [sudo_AT_h] [sudo -n -H -u oracle $cd_cmd"
check "sudo_AT_ alone means root" "$(through_mc '' sh://sudo_AT_h/)" \
	"$rewrite [sudo_AT_h] [sudo -n -H -u root $cd_cmd"
check "other command means root" "$(through_mc 'tmux attach' sh://sudo_AT_h/)" \
	"$rewrite [sudo_AT_h] [sudo -n -H -u root $cd_cmd"
check "other alias untouched" "$(through_mc 'sudo -i' sh://root_AT_h/)" "[root_AT_h] $mc_cmd"

# Outside mc: always passed through unchanged, even with mc's command.
printf 'sudo -i' >"$work/remote"
PATH="$work/wrap:$work/real:$PATH" ssh -l bob sudo_AT_h "echo $tag:; /bin/sh"
check "not started by mc" "$(cat "$work/args")" "[-l] [bob] [sudo_AT_h] $mc_cmd"
PATH="$work/wrap:$work/real:$PATH" MC_SSH_SUDO=0 ssh h ls
check "plain call" "$(cat "$work/args")" "[h] [ls] "

rm -rf "$work"
exit "$failures"
