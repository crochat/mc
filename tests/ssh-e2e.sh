#!/usr/bin/env bash
# End-to-end test of the mc ssh wrapper with the host's real OpenSSH client against a disposable sshd
# container (root login refused, a NOPASSWD sudoer "admin" and a password sudoer "pwuser").
# Every common ssh use is run twice, directly and through the wrapper, and both results must match:
# remote commands, exit codes, binary stdin, stderr, ttys, port forwarding, ProxyJump, multiplexing,
# scp, sftp, rsync, git. Then mc shell links are opened through the wrapper, on a normal alias and
# on a sudo_AT_ alias.
# Usage: tests/ssh-e2e.sh   Needs docker, ssh, scp, sftp, rsync, git, mc, tmux. Nothing changes on the host
# (the client config is passed with -F; the user's ~/.ssh is never read nor written).
set -u
REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# The real client: first ssh in PATH that is not a copy of the wrapper (it may already be installed).
REAL_SSH=
for c in $(type -ap ssh); do grep -q 'mc-custom ssh wrapper' "$c" || { REAL_SSH=$c; break; }; done
work=$(mktemp -d)
name=mc-ssh-e2e-$$
port=$((20000 + $$ % 20000))
failures=0

cleanup() {
	tmux -S "$work/sock" kill-server >/dev/null 2>&1
	docker rm -f "$name" >/dev/null 2>&1
	docker rmi "$name" >/dev/null 2>&1
	rm -rf "$work"
}
trap cleanup EXIT

check() { # label, value, expected (fixed string)
	if [ "$2" = "$3" ]; then status=ok; else status=FAIL; failures=$((failures + 1)); fi
	printf '  %-4s %-34s %s\n' "$status" "$1" "$(printf '%s' "$2" | head -c 90 | tr '\n' ' ')"
	[ "$status" = ok ] || printf '       %-34s %s\n' "expected" "$(printf '%s' "$3" | head -c 90 | tr '\n' ' ')"
}

ssh-keygen -q -t ed25519 -N '' -f "$work/key"
cat >"$work/Dockerfile" <<'EOF'
FROM debian:13
RUN apt-get update && apt-get install -y --no-install-recommends openssh-server sudo git rsync \
	&& mkdir -p /run/sshd && echo 'PermitRootLogin no' >>/etc/ssh/sshd_config \
	&& useradd -m -s /bin/bash admin && echo 'admin ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/admin \
	&& useradd -m -s /bin/bash pwuser && echo 'pwuser ALL=(ALL) ALL' >/etc/sudoers.d/pwuser \
	&& echo root-only >/root/ROOT_ONLY && chmod 600 /root/ROOT_ONLY
COPY key.pub /tmp/key.pub
RUN for u in admin pwuser; do mkdir -p /home/$u/.ssh && cp /tmp/key.pub /home/$u/.ssh/authorized_keys \
	&& chown -R $u: /home/$u/.ssh; done \
	&& su admin -c 'git init -q --bare /home/admin/repo.git'
CMD ["/usr/sbin/sshd", "-D", "-e"]
EOF
docker build -q -t "$name" "$work" >/dev/null || { echo "docker build failed"; exit 1; }
docker run -d --name "$name" -p "127.0.0.1:$port:22" "$name" >/dev/null || exit 1

# ssh keeps the first value it reads for an option: specific blocks come first.
cat >"$work/config" <<EOF
Host inner
	Port 22
	ProxyJump box
Host pw_sudo_AT_box
	User pwuser
Host sudo_AT_box pw_sudo_AT_box
	RequestTTY force
	RemoteCommand sudo -i
Host box sudo_AT_box pw_sudo_AT_box inner
	HostName 127.0.0.1
	Port $port
	User admin
	IdentityFile $work/key
	IdentitiesOnly yes
	StrictHostKeyChecking no
	UserKnownHostsFile /dev/null
	LogLevel ERROR
EOF
mkdir -p "$work/wrap" "$work/shim" "$work/real"
ln -s "$REAL_SSH" "$work/real/ssh"
cp "$REPO_DIR/bin/ssh" "$work/wrap/ssh"
chmod +x "$work/wrap/ssh"
for i in $(seq 1 50); do
	"$REAL_SSH" -F "$work/config" box true 2>/dev/null && break
	sleep 0.2
done

direct="$work/real:$PATH"
wrapped="$work/wrap:$work/real:$PATH"
head -c 1000000 /dev/urandom >"$work/blob"
check "wrapper is the ssh found" "$(PATH=$wrapped command -v ssh)" "$work/wrap/ssh"

# Runs a bash snippet with the direct client, then through the wrapper; output and exit code must match.
# In the snippet: $S is "ssh -F config", $W a per-run scratch directory.
same() { # label, snippet
	local mode path out rc
	for mode in direct wrapped; do
		[ "$mode" = direct ] && path=$direct || path=$wrapped
		mkdir -p "$work/run-$mode"
		out=$(cd "$work/run-$mode" && PATH=$path S="ssh -F $work/config" W="$work/run-$mode" \
			B="$work/blob" C="$work/config" timeout 60 bash -c "$2" 2>&1)
		rc=$?
		printf '%s\nrc=%s' "$out" "$rc" >"$work/$mode.out"
	done
	check "same: $1" "$(cat "$work/wrapped.out")" "$(cat "$work/direct.out")"
}

same "ssh -V" 'ssh -V'
same "ssh -G" 'ssh -G -F "$C" box | grep -v -i -e identityfile'
same "remote command" '$S box "echo hello; id -un"'
same "exit code" '$S box "exit 42"'
same "stderr apart" '$S box "echo out; echo err >&2" 2>/dev/null'
same "binary stdin" '$S box sha256sum <"$B"'
same "binary stdout" '$S box "cat" <"$B" | sha256sum'
same "forced tty" '$S -tt box tty | grep -c "^/dev/pts/"'
same "bad option" 'ssh -Z 2>&1 | head -n 1'
same "connection refused" 'ssh -F "$C" -p 1 box true'
same "unknown host" 'ssh -F "$C" -o LogLevel=QUIET nonexistent.invalid true'
same "ProxyJump" '$S inner "echo jumped"'
same "local forward" '$S -L 127.0.0.1:'"$((port + 1))"':127.0.0.1:22 box "sleep 3" & sleep 1.5;
	exec 3<>/dev/tcp/127.0.0.1/'"$((port + 1))"'; head -c 7 <&3; exec 3<&-; wait'
same "multiplexing" 'o="-o ControlMaster=auto -o ControlPath=$W/cm -o ControlPersist=20";
	$S $o box "echo one"; $S $o -O check box 2>&1 | grep -c "Master running"; $S $o box "echo two"; $S $o -O exit box 2>/dev/null'
same "scp -S" 'scp -q -F "$C" -S ssh "$B" box:blob && $S box "sha256sum blob"'
same "sftp -S" 'echo "ls -1 blob" | sftp -q -F "$C" -S ssh box 2>&1 | tail -n 1'
same "rsync -e ssh" 'rsync -a -e "ssh -F $C" "$B" box:rsynced && $S box "sha256sum rsynced"'
same "git over ssh" 'export GIT_SSH_COMMAND="ssh -F $C"; git init -q r && cd r && echo x >f && git add f &&
	git -c user.name=t -c user.email=t@t commit -qm m && git push -q box:repo.git HEAD:refs/heads/w$$RANDOM 2>&1;
	echo pushed $?'

# mc shell links: mc runs plain "ssh" (no -F), so a shim after the wrapper adds the test config.
printf '#!/bin/sh\nexec %s -F %s "$@"\n' "$REAL_SSH" "$work/config" >"$work/shim/ssh"
chmod +x "$work/shim/ssh"
mc_panel() { # path prefix, url: prints the left panel title and its file names
	tmux -S "$work/sock" new-session -d -x 160 -y 30 \
		"PATH=$1:\$PATH TERM=screen-256color mc -u '$2' /"
	sleep 6
	tmux -S "$work/sock" capture-pane -p
	tmux -S "$work/sock" kill-server >/dev/null 2>&1
}
check "mc sh:// normal alias" "$(mc_panel "$work/wrap:$work/shim" sh://box/home/admin | grep -c 'repo.git')" 1
check "mc sh://sudo_AT_ as root" "$(mc_panel "$work/wrap:$work/shim" sh://sudo_AT_box/root | grep -c 'ROOT_ONLY')" 1
check "mc sh://sudo_AT_ without wrapper" "$(mc_panel "$work/shim" sh://sudo_AT_box/root | grep -c 'ROOT_ONLY')" 0
check "mc sudo password: no access" "$(mc_panel "$work/wrap:$work/shim" sh://pw_sudo_AT_box/root | grep -c 'ROOT_ONLY')" 0

echo "== $failures failure(s)"
exit "$failures"
