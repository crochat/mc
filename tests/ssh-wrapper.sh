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

# Transparency: every call not rewritten must reach the real ssh exactly as a direct call would:
# same arguments (byte for byte), environment, working directory, stdin, PID and exit code.
# Not compared: SHLVL, which /bin/sh may change (bash, busybox), and PATH, which differs by design.
mkdir -p "$work/rec"
cat >"$work/rec/ssh" <<'EOF'
#!/bin/sh
: >"$REC_OUT.args"
for a in "$@"; do printf '%s|%s\n' "${#a}" "$a" >>"$REC_OUT.args"; done
env | LC_ALL=C sort | grep -v -e '^SHLVL=' -e '^_=' -e '^REC_OUT=' -e '^PATH=' >"$REC_OUT.env"
pwd >"$REC_OUT.pwd"
echo "$$" >"$REC_OUT.pid"
cat >"$REC_OUT.stdin"
exit "$(cat "$REC_RC")"
EOF
chmod +x "$work/rec/ssh"
head -c 200000 /dev/urandom >"$work/stdin"
printf '\000\000end' >>"$work/stdin"
nl='
'
same() { # label, exit code to return, ssh arguments...
	label=$1
	echo "$2" >"$work/rc"
	shift 2
	# Variables named like the wrapper's internals once were: they must reach ssh untouched.
	(cd / && REC_RC=$work/rc REC_OUT=$work/d PATH="$work/rec:$PATH" \
		host=H dir=D real=R last=L user=U remote=X ssh "$@" <"$work/stdin")
	drc=$?
	(cd / && REC_RC=$work/rc REC_OUT=$work/w PATH="$work/wrap:$work/rec:$PATH" \
		host=H dir=D real=R last=L user=U remote=X ssh "$@" <"$work/stdin")
	wrc=$?
	diffs=
	for part in args env pwd stdin; do
		[ "$(cksum <"$work/d.$part")" = "$(cksum <"$work/w.$part")" ] || diffs="$diffs $part"
	done
	[ "$drc" = "$wrc" ] || diffs="$diffs exit($drc/$wrc)"
	check "same: $label" "${diffs:-identical}" identical
}
same "no argument" 255
same "-V" 0 -V
same "host only" 0 myhost
same "special arguments" 42 -o 'X=1' -- h 'a b' "it's" '$HOME' '*' '' "two${nl}lines" '\' '-l'
same "mc marker, other host" 1 h 'echo SHELL:; /bin/sh'
same "mc marker, not from mc" 1 -l bob sudo_AT_h 'echo SHELL:; /bin/sh'
# shellcheck disable=SC2046
same "300 arguments" 0 h $(seq 1 300)

printf 0 >"$work/rc"
(REC_RC=$work/rc REC_OUT=$work/p PATH="$work/wrap:$work/rec:$PATH" ssh h </dev/null) &
bgpid=$!
wait "$bgpid"
check "same PID (exec)" "$(cat "$work/p.pid")" "$bgpid"

# PATH oddities: a directory named ssh is skipped, two wrapper copies do not loop, no client = 127.
mkdir -p "$work/dirssh/ssh" "$work/wrap2"
cp "$work/wrap/ssh" "$work/wrap2/ssh"
REC_RC=$work/rc REC_OUT=$work/o PATH="$work/wrap:$work/dirssh:$work/wrap2:$work/rec:$PATH" \
	timeout 10 ssh odd </dev/null
check "dir named ssh, 2 copies" "$? $(cat "$work/o.args" 2>/dev/null)" "0 3|odd"
# A user's own ssh wrapper placed before this one and calling it by its full path must not loop.
mkdir -p "$work/user"
printf '#!/bin/sh\nexec %s "$@"\n' "$work/wrap/ssh" >"$work/user/ssh"
chmod +x "$work/user/ssh"
REC_RC=$work/rc REC_OUT=$work/u PATH="$work/user:$work/wrap:$work/rec:$PATH" \
	timeout 10 ssh viauser </dev/null
check "user wrapper before ours" "$? $(cat "$work/u.args" 2>/dev/null)" "0 7|viauser"
PATH="$work/wrap:/nonexistent" "$work/wrap/ssh" h 2>/dev/null
check "no real ssh" "$?" 127

rm -rf "$work"
exit "$failures"
