#!/bin/sh
# Runs inside a disposable container as root (see tests/run.sh):
# runs setup.sh twice, then checks the deployed files and that mc really opens a .war through uzip.
set -u
failures=0
check() { # label, value, expected (extended regex)
	if printf '%s' "$2" | grep -qE "$3"; then status=ok; else status=FAIL; failures=$((failures + 1)); fi
	printf '  %-4s %-26s %s\n' "$status" "$1" "$2"
}

(useradd -m tester || adduser -D tester) >/dev/null 2>&1
cp -r /src /tmp/mc
# First run without any ssh client when the image has none: the wrapper must not be installed then
# (`command -v ssh` must never find a wrapper alone). The client is installed before the second run.
if command -v ssh >/dev/null 2>&1; then had_ssh=yes; else had_ssh=no; fi
bash /tmp/mc/setup.sh >/tmp/setup.log 2>&1
rc=$?
[ -e /usr/local/bin/ssh ] && wrapper_alone=yes || wrapper_alone=no
if command -v apt-get >/dev/null 2>&1; then ssh_pkg=openssh-client
elif command -v pacman >/dev/null 2>&1; then ssh_pkg=openssh
elif command -v apk >/dev/null 2>&1; then ssh_pkg=openssh-client
else ssh_pkg=openssh-clients; fi
bash -c ". /tmp/mc/setup.sh; command -v ssh >/dev/null || pkg_install $ssh_pkg" >>/tmp/setup.log 2>&1
bash /tmp/mc/setup.sh >>/tmp/setup.log 2>&1
real_ssh=$(for c in /usr/bin/ssh /bin/ssh; do [ -x "$c" ] && echo "$c" && break; done)

if [ -f /etc/mc/mc.ext.ini ]; then ext=/etc/mc/mc.ext.ini; else ext=/etc/mc/mc.ext; fi
helper=$(sed -n '/BEGIN mc-custom/,/END mc-custom/p' "$ext" 2>/dev/null | grep -o '/[^ ]*archive\.sh' | head -n 1)

check "setup exit code" "$rc" '^0$'
check "mc version" "$(TERM=xterm mc -V 2>/dev/null | head -n 1)" 'Midnight Commander'
check "unzip zip perl" "$(for c in unzip zip perl; do command -v $c >/dev/null && printf '%s ' $c; done)" '^unzip zip perl $'
check "extension file" "$ext" '.'
check "blocks after 2 runs" "$(grep -c 'BEGIN mc-custom' "$ext" 2>/dev/null)" '^1$'
check "archive.sh helper" "$helper" '^/.+'
check "helper is executable" "$([ -n "$helper" ] && [ -x "$helper" ] && echo yes || echo no)" '^yes$'
check "skin" "$(ls /usr/share/mc/skins/enlightment256.ini 2>/dev/null)" '.'
check "user config owner" "$(stat -c %U /home/tester/.config/mc/ini 2>/dev/null)" '^tester$'
[ "$had_ssh" = no ] && check "no wrapper without client" "$wrapper_alone" '^no$'
check "ssh wrapper" "$(grep -l 'mc-custom ssh wrapper' /usr/local/bin/ssh 2>/dev/null)" '^/usr/local/bin/ssh$'
# Fedora merges sbin into bin: /usr/local/sbin/ssh may be found first, as the same file.
check "ssh found is the wrapper" "$([ "$(command -v ssh)" -ef /usr/local/bin/ssh ] && echo yes)" '^yes$'
check "same ssh -V" "$([ "$(ssh -V 2>&1)" = "$("$real_ssh" -V 2>&1)" ] && ssh -V 2>&1)" '^OpenSSH'
check "same ssh -G" "$([ "$(ssh -G -p 2222 -l u h 2>&1)" = "$("$real_ssh" -G -p 2222 -l u h 2>&1)" ] && echo same)" '^same$'
check "same exit code (bad option)" "$(ssh -Z >/dev/null 2>&1; echo $?) $("$real_ssh" -Z >/dev/null 2>&1; echo $?)" '^255 255$'
check "root config" "$(ls /root/.config/mc/ini 2>/dev/null)" '.'

# End-to-end: open a .war in mc (inside tmux) and check its content (META-INF) is listed through uzip
mkdir -p /tmp/w /tmp/j/META-INF
echo 'Manifest-Version: 1.0' > /tmp/j/META-INF/MANIFEST.MF
(cd /tmp/j && zip -qr /tmp/w/app.war .)
bash -c '. /tmp/mc/setup.sh; command -v tmux >/dev/null || pkg_install tmux' >/dev/null 2>&1
sock=/tmp/mc-e2e.sock
if command -v tmux >/dev/null 2>&1; then
	tmux -S "$sock" new-session -d -s e2e -x 160 -y 40 "TERM=screen-256color mc /tmp/w /tmp/w"
	sleep 3
	tmux -S "$sock" send-keys -t e2e Down Enter
	sleep 3
	screen=$(tmux -S "$sock" capture-pane -p -t e2e)
	tmux -S "$sock" kill-server >/dev/null 2>&1
	check "mc opens .war (e2e)" "$(printf '%s\n' "$screen" | grep -c 'MANIFEST\|META-INF')" '^[1-9]'
	sh /tmp/mc/tests/ssh-wrapper.sh /usr/local/bin/ssh
	check "ssh wrapper through mc" "$?" '^0$'
else
	check "mc opens .war (e2e)" "tmux unavailable" '^$'
fi

if [ "$failures" -ne 0 ]; then
	echo "  --- last lines of setup.log ---"
	tail -n 5 /tmp/setup.log | sed 's/^/  | /'
fi
exit "$failures"
