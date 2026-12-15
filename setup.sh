#!/usr/bin/env bash
# Install mc (if needed) and deploy the customization on any common Linux distribution.
# Supported package managers: apt (Debian/Ubuntu), dnf (Fedora/RHEL 8+), yum (CentOS/RHEL 7),
# zypper (openSUSE/SLES), pacman (Arch), apk (Alpine).

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

if [ "$(id -u)" -eq 0 ]; then
	SUDO=""
else
	SUDO="sudo"
fi

# Install the given packages with the first package manager found.
pkg_install() {
	if command -v apt-get >/dev/null 2>&1; then
		$SUDO apt-get update && $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
	elif command -v dnf >/dev/null 2>&1; then
		$SUDO dnf install -y "$@"
	elif command -v yum >/dev/null 2>&1; then
		$SUDO yum install -y "$@"
	elif command -v zypper >/dev/null 2>&1; then
		$SUDO zypper --non-interactive install "$@"
	elif command -v pacman >/dev/null 2>&1; then
		$SUDO pacman -S --needed --noconfirm "$@"
	elif command -v apk >/dev/null 2>&1; then
		$SUDO apk add "$@"
	else
		echo "No supported package manager found, please install manually: $*" >&2
		return 1
	fi
}

# Install mc and the tools its archive browsing relies on (uzip is a perl script), only when missing.
install_dependencies() {
	local missing=()
	command -v mc >/dev/null 2>&1 || missing+=(mc)
	command -v unzip >/dev/null 2>&1 || missing+=(unzip)
	command -v zip >/dev/null 2>&1 || missing+=(zip)
	command -v perl >/dev/null 2>&1 || missing+=(perl)
	if [ ${#missing[@]} -gt 0 ]; then
		pkg_install "${missing[@]}"
	fi
}

# Convert mc.ext.ini fragments (stdin) to the legacy mc.ext format used by mc < 4.8.29:
# "[section] Regex=X RegexIgnoreCase=true Open=Y" becomes "regex/i/X" followed by "<TAB>Open=Y".
ini_to_legacy_ext() {
	awk '
		function unescape(s,    out, i) {
			out = ""
			while ((i = index(s, "\\\\")) > 0) {
				out = out substr(s, 1, i)
				s = substr(s, i + 2)
			}
			return out s
		}
		function flush(    i, sel) {
			if (kind != "") {
				sel = kind (icase && kind != "directory" ? "/i/" : "/") unescape(pattern)
				print sel
				for (i = 1; i <= n; i++) print "\t" actions[i]
			}
			kind = ""; pattern = ""; icase = 0; n = 0
		}
		/^\[.*\]$/ { flush(); next }
		/^[ \t]*(#|$)/ { flush(); print; next }
		{
			key = substr($0, 1, index($0, "=") - 1)
			value = substr($0, index($0, "=") + 1)
			if (key ~ /^(Regex|Shell|Type|Directory)$/) { kind = tolower(key); pattern = value }
			else if (key ~ /IgnoreCase$/) { icase = (value == "true") }
			else actions[++n] = $0
		}
		END { flush() }
	'
}

# Insert (or refresh) every extensions/*.ini fragment into the system extension file, between markers.
# mc >= 4.8.29 reads mc.ext.ini; older versions (e.g. RHEL/Rocky 9) read the legacy mc.ext format.
# Fragments go before the zip rule (or the default one) because mc stops at the first matching entry.
# @EXTHELPERSDIR@ is replaced by the distribution's ext.d directory, read from the stock file.
install_mc_extensions() {
	local begin='### BEGIN mc-custom extensions ###'
	local end='### END mc-custom extensions ###'
	local target format anchor helpers tmp fragment f
	if [ -f /etc/mc/mc.ext.ini ]; then
		target=/etc/mc/mc.ext.ini
		format=ini
		anchor=$(grep -m 1 -xE '\[zip-by-shell\]|\[Default\]' "$target")
	elif [ -f /etc/mc/mc.ext ]; then
		target=/etc/mc/mc.ext
		format=legacy
		anchor=$(grep -m 1 -xE 'shell/i/\.zip|default/.*' "$target")
	else
		echo "Skipping extensions: no /etc/mc/mc.ext.ini nor /etc/mc/mc.ext found" >&2
		return 0
	fi
	helpers=$(grep -o '/[^ ]*/ext\.d' "$target" | head -n 1)
	if [ -z "$helpers" ]; then
		echo "Skipping extensions: cannot find the ext.d helpers directory in $target" >&2
		return 0
	fi
	tmp=$(mktemp)
	fragment=$(mktemp)
	{
		echo "$begin"
		for f in "$SCRIPT_DIR"/extensions/*.ini; do
			if [ "$format" = ini ]; then
				sed "s#@EXTHELPERSDIR@#$helpers#g" "$f"
			else
				sed "s#@EXTHELPERSDIR@#$helpers#g" "$f" | ini_to_legacy_ext
			fi
			echo
		done
		echo "$end"
		echo
	} > "$fragment"
	# Without anchor the block is appended at the end of the file.
	awk -v begin="$begin" -v end="$end" -v anchor="$anchor" -v fragment="$fragment" '
		function insert(    line) { while ((getline line < fragment) > 0) print line; done = 1 }
		$0 == begin { skip = 1; next }
		skip && $0 == end { skip = 0; dropblank = 1; next }
		skip { next }
		dropblank && $0 == "" { dropblank = 0; next }
		{ dropblank = 0 }
		anchor != "" && $0 == anchor && !done { insert() }
		{ print }
		END { if (!done) insert() }
	' "$target" > "$tmp"
	[ -f "$target.bak" ] || $SUDO cp "$target" "$target.bak"
	$SUDO cp "$tmp" "$target"
	$SUDO chmod 644 "$target"
	rm -f "$tmp" "$fragment"
}

# Install bin/ssh as /usr/local/bin/ssh: lets mc shell links (sh://) use ssh hosts that become root
# through sudo (sudo_AT_* aliases). Every other ssh call is passed unchanged to the real client.
# Only installed when a real ssh client exists, so `command -v ssh` never finds a wrapper alone
# (a previously installed wrapper is removed then). Never replaces an /usr/local/bin/ssh that is
# not ours (e.g. a locally built OpenSSH).
install_ssh_wrapper() {
	local target=/usr/local/bin/ssh marker='mc-custom ssh wrapper' candidate real=
	if [ -e "$target" ] && ! grep -q "$marker" "$target" 2>/dev/null; then
		echo "Skipping ssh wrapper: $target already exists and is not ours" >&2
		return 0
	fi
	for candidate in $(type -ap ssh); do
		if ! grep -q "$marker" "$candidate" 2>/dev/null; then
			real=$candidate
			break
		fi
	done
	if [ -z "$real" ]; then
		echo "Skipping ssh wrapper: no ssh client installed (re-run the setup after installing one)" >&2
		[ -e "$target" ] && $SUDO rm -f "$target"
		return 0
	fi
	$SUDO mkdir -p /usr/local/bin
	$SUDO cp "$SCRIPT_DIR/bin/ssh" "$target"
	$SUDO chmod 755 "$target"
}

# Add TERM=screen-256color at the first empty line of a .bashrc, unless TERM is already set.
set_term() {
	local bashrc=$1
	$SUDO test -f "$bashrc" || return 0
	if [ "$($SUDO awk '/TERM=/' "$bashrc")" = "" ]; then
		$SUDO sed -i '0,/^$/ s/^$/TERM=screen-256color\n/' "$bashrc"
	fi
}

main() {
	local theme="$SCRIPT_DIR/theme-enlightment" user
	install_dependencies
	if ! command -v mc >/dev/null 2>&1; then
		echo "mc is not installed, aborting." >&2
		exit 1
	fi

	[ -f /etc/mc/filehighlight.ini.bak ] || $SUDO cp /etc/mc/filehighlight.ini /etc/mc/filehighlight.ini.bak
	$SUDO cp "$theme/etc/mc/filehighlight.ini" /etc/mc/
	$SUDO mkdir -p /usr/share/mc/skins
	$SUDO cp "$theme/usr/share/mc/skins/enlightment256.ini" /usr/share/mc/skins/
	install_mc_extensions
	install_ssh_wrapper

	for user in $(ls /home); do
		if id "$user" >/dev/null 2>&1; then
			$SUDO cp -r "$theme/home/user/.config" "/home/$user/"
			$SUDO chown -R "$user:$(id -gn "$user")" "/home/$user/.config"
			set_term "/home/$user/.bashrc"
		fi
	done
	$SUDO cp -r "$theme/home/user/.config" /root/
	set_term /root/.bashrc
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main "$@"
fi
