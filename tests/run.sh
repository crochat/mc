#!/usr/bin/env bash
# Run setup.sh in disposable containers, one per supported distribution / package manager.
# Usage: tests/run.sh [name...]   (default: all; names: debian ubuntu fedora rocky rocky-yum opensuse arch alpine)
# Requires docker. The repository is mounted read-only; nothing is changed on the host.

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
LOG_DIR=$(mktemp -d)

# name | image | preparation command (run before the check)
# debian: mc links libcom_err.so.2 without declaring it; real installs get it from e2fsprogs, the slim image does not.
TARGETS="
debian|debian:13|apt-get update && apt-get install -y libcom-err2
ubuntu|ubuntu:26.04|true
fedora|fedora:45|true
rocky|rockylinux:9|true
rocky-yum|rockylinux:9|rm -f /usr/bin/dnf
opensuse|opensuse/leap:16.0|true
arch|archlinux:base|pacman -Sy --noconfirm
alpine|alpine:3.23|apk add bash shadow
"

run_target() {
	local name=$1 image=$2 prep=$3
	docker run --rm -v "$REPO_DIR:/src:ro" "$image" \
		sh -c "$prep >/dev/null 2>&1; sh /src/tests/check.sh" >"$LOG_DIR/$name.log" 2>&1
	echo $? >"$LOG_DIR/$name.rc"
}

selected=" $* "
while IFS='|' read -r name image prep; do
	[ -z "$name" ] && continue
	[ $# -gt 0 ] && [[ "$selected" != *" $name "* ]] && continue
	run_target "$name" "$image" "$prep" &
	names+=("$name|$image")
done <<<"$TARGETS"
wait

failed=0
for entry in "${names[@]}"; do
	name=${entry%%|*}
	rc=$(cat "$LOG_DIR/$name.rc")
	[ "$rc" = 0 ] && result=PASS || { result=FAIL; failed=$((failed + 1)); }
	echo "== $result $name (${entry#*|})"
	cat "$LOG_DIR/$name.log"
done
rm -rf "$LOG_DIR"
echo "== $(( ${#names[@]} - failed ))/${#names[@]} passed"
[ "$failed" -eq 0 ]
