# DNF just — fleet management: shell, remote desktop, power, cleanup.

# Same auto-switch pattern as the apply group: each recipe re-execs itself
# under the `nix` user when the caller is somebody else.

alias e := enter
alias rd := remote-desktop

# Port 22 only: a host roaming outside its zone is found by `dnf-locate`; one
# waiting for its LUKS passphrase in initrd is `just unlock`'s business.
#
# Interactive shell to the host.
[group('manage')]
enter on ip='auto':
	#!/usr/bin/env bash
	set -euo pipefail
	target="{{on}}" ; [ "{{ip}}" = "auto" ] || target="{{ip}}"
	down() {
		just _fail "{{on}} unreachable on port 22 ($1). Waiting for its LUKS passphrase? 'just unlock {{on}}'."
	}

	# Roaming elsewhere (another zone, the tailnet): the name probe hits its
	# home address, ask the admin host locator.
	if ! timeout 2 bash -c "exec 3<>/dev/tcp/$target/22" 2>/dev/null ;then
		{ [ "{{ip}}" = "auto" ] && command -v dnf-locate >/dev/null ; } || down "tried: $target"
		just _warn "Not found in its zone, locating {{on}}..."
		target=$(dnf-locate --print "{{on}}" 2>/dev/null) || down "home, zones, tailnet"
		just _log "Target found! Let's continue..." "SSH"
	fi
	just _log "Entering {{on}}..." "SSH"
	if [ "${USER:-}" = "nix" ]; then
		exec ssh nix@"$target"
	else
		exec sudo -i -u nix ssh nix@"$target"
	fi

# Confirmation prompt is inlined (rather than via the `[confirm]` attribute)
# so it fires only once, after the sudo re-exec (stdin is preserved by sudo).
#
# Multi-reboot (using colmena)
[group('manage')]
reboot on:
	#!/usr/bin/env bash
	set -euo pipefail
	[ "${USER:-}" = "nix" ] || exec sudo -u nix just reboot "{{on}}"
	read -p "Are you sure to reboot {{on}}? (y/N) " ans
	[ "$ans" = "y" ] || { just _log "Aborted." "REBOOT"; exit 1; }
	just _log "Rebooting {{on}}..."
	colmena exec --on "{{on}}" "nohup bash -c 'sleep 1; sudo systemctl reboot -i' >/dev/null 2>&1 &"

# Same single-prompt pattern as `reboot`.
#
# Multi-halt (using colmena)
[group('manage')]
halt on:
	#!/usr/bin/env bash
	set -euo pipefail
	[ "${USER:-}" = "nix" ] || exec sudo -u nix just halt "{{on}}"
	read -p "Are you sure to halt {{on}}? (y/N) " ans
	[ "$ans" = "y" ] || { just _log "Aborted." "HALT"; exit 1; }
	just _log "Halting {{on}}..."
	colmena exec --on "{{on}}" "nohup bash -c 'sleep 1; sudo systemctl poweroff -i' >/dev/null 2>&1 &"

# Undo the NFS home wiring left by `home/profiles/minimal/nfs.nix`: dead XDG
# symlinks removed, `<dir>.bak` restored, empty FR/EN duplicates dropped, XDG
# dirs regenerated for the current locale. On the former NFS server the data is
# repatriated from /srv/nfs/homes into each home.
#
# Run it AFTER NFS has been disabled and the host re-applied — the script
# refuses to touch a home while /mnt/nfs/homes is still mounted. `check` (the
# default) writes nothing and prints exactly what `apply` would do.
#
# `on` is a comma-separated list of hostnames, or `all` for every hive node.
#
# Clean up the homes of a host that has left NFS (check | apply)
[group('manage')]
nfs-cleanup on mode='check':
	#!/usr/bin/env bash
	set -euo pipefail
	[ "${USER:-}" = "nix" ] || exec sudo -u nix just nfs-cleanup "{{on}}" "{{mode}}"
	case "{{mode}}" in check|apply) ;; *) just _fail "mode must be 'check' or 'apply'." ;; esac
	script="{{scriptsDir}}/nfs-cleanup.sh"
	[ -f "$script" ] || just _fail "missing $script"
	if [ "{{on}}" = "all" ] ;then
		nodes=$(just _hive-nodes)
	else
		nodes=$(echo "{{on}}" | tr ',' ' ')
	fi
	[ -n "$nodes" ] || just _fail "No target host."
	for node in $nodes ;do
		just _log "Cleaning homes on $node ({{mode}})..." "NFS"

		# `-H` gives ssh the nix user's HOME so it uses ~nix/.ssh. The script is
		# piped in rather than copied: nothing is left behind on the host.
		ssh -o BatchMode=yes nix@"$node" "sudo MODE={{mode}} bash -s" < "$script" \
			|| just _warn "$node: cleanup exited non-zero."
	done

# `keep`: empty keeps the current generation only, `9d` drops generations
# older than 9 days, `9` keeps the last 9 (current included). Bare `nix-env`
# targets root's profile: the count form needs `-p` on the system profile.
#
# Multi garbage collector (using colmena), keep: 9d (days) or 9 (generations)
[group('manage')]
gc on keep='':
	#!/usr/bin/env bash
	set -euo pipefail
	[ "${USER:-}" = "nix" ] || exec sudo -u nix just gc "{{on}}" "{{keep}}"
	if [ -z "{{keep}}" ] ;then
		just _log "Deleting all old generations on {{on}}..." "GC"
		clean="sudo nix-collect-garbage -d"
	elif [[ "{{keep}}" =~ ^[1-9][0-9]?d$ ]] ;then
		just _log "Deleting generations older than {{keep}} on {{on}}..." "GC"
		clean="sudo nix-collect-garbage --delete-older-than {{keep}}"
	elif [[ "{{keep}}" =~ ^[1-9][0-9]?$ ]] ;then
		just _log "Keeping the last {{keep}} system generations on {{on}}..." "GC"
		clean="sudo nix-env -p /nix/var/nix/profiles/system --delete-generations +{{keep}} && sudo nix-collect-garbage"
	else
		just _fail "Bad keep value '{{keep}}': expected 1-99 (generations) or 1d-99d (days)."
	fi
	colmena exec --on "{{on}}" "$clean && sudo /run/current-system/bin/switch-to-configuration boot"

# `ro` (default) watches the screen already open on the host, `rw` watches and
# takes control; both are enforced by the remote server, never by the client,
# and both fail when nobody is logged in — an admin asking to see a user's
# screen must never be silently given a different session instead. `login` is
# that other session, asked for on purpose: a GDM login screen and a desktop
# of one's own, whoever is sitting at the machine.
#
# Nothing is ever exposed on the network: the RDP listener is armed for the
# length of the session and reached through an ssh tunnel, so the fleet's
# deny-by-default firewall is left alone.
#
# Deliberately NOT re-exec'd as nix like its neighbours: only the ssh side runs
# as nix, because the FreeRDP window has to reach the caller's own Wayland
# display and nix cannot.
#
# Remote desktop (ro = view only, rw = control, login = own GDM session, stop = disarm).
[group('manage')]
remote-desktop host mode='ro':
	#!/usr/bin/env bash
	set -euo pipefail
	case "{{mode}}" in
		ro | rw | login | stop) ;;
		*) just _fail "mode must be 'ro', 'rw', 'login' or 'stop'." ;;
	esac
	target=$(just _target "{{host}}")
	rssh() { sudo -i -u nix ssh -o ConnectTimeout=5 nix@"$target" "$@" ; }

	# Leftover of a session whose client died before its cleanup ran: the host
	# refuses any new one until it is disarmed or its timeout fires.
	if [ "{{mode}}" = stop ] ;then
		just _log "Disarming the support session on {{host}} ($target)..." "RDP"
		rssh sudo dnf-remote-desktop stop \
			|| just _fail "could not disarm {{host}}: is the remote-desktop enabled there?"
		just _done
		exit 0
	fi

	# Pinned to the same nixpkgs as the fleet, so the client never depends on
	# what happens to be installed on the machine running just.
	just _log "Resolving the RDP client..." "RDP"

	# 3.34.0 frees the redirection certificate twice: `login` segfaults on the
	# GDM handover (FreeRDP#14531). Bumped for this client only, self-disabling.
	client=$({{nix}} build --no-link --print-out-paths --impure --expr '
		let
			pkgs = (builtins.getFlake "{{workDir}}/dnf").inputs.nixpkgs.legacyPackages.${builtins.currentSystem};
			fixed = pkgs.freerdp.overrideAttrs {
				version = "3.34.2";
				src = pkgs.fetchFromGitHub {
					owner = "FreeRDP";
					repo = "FreeRDP";
					tag = "3.34.2";
					hash = "sha256-Jf3oKW0cfC4uV1PV/AYKan0kD3n1w55vqQvHE5gk9jE=";
				};
			};
		in
		if pkgs.lib.versionOlder pkgs.freerdp.version "3.34.2" then fixed else pkgs.freerdp
	')/bin/sdl-freerdp

	just _log "Arming a {{mode}} session on {{host}} ($target)..." "RDP"

	# The host's own reason replaces the generic guess; a missing helper (feature
	# off, host not redeployed) leaves no reason and keeps the guess.
	errf=$(mktemp)
	if ! params=$(rssh sudo dnf-remote-desktop start "{{mode}}" 2>"$errf") ;then
		reason=$(sed -n 's/^dnf-remote-desktop: //p' "$errf" | tail -n1)
		[ -n "$reason" ] || cat "$errf" >&2
		rm -f "$errf"
		case "$reason" in
			*"already open"*)
				just _fail "a support session is already armed on {{host}}: 'just rd {{host}} stop' closes it." ;;
			"")
				just _fail "could not arm a {{mode}} session on {{host}}: is the remote-desktop enabled there?" ;;
			*)
				just _fail "could not arm a {{mode}} session on {{host}}: $reason" ;;
		esac
	fi
	rm -f "$errf"
	get() { printf '%s\n' "$params" | sed -n "s/^$1=//p" | head -n1 ; }

	# The remote port is fixed by the port registry; the local one only has to
	# be free here.
	lport=3389
	while timeout 1 bash -c "exec 3<>/dev/tcp/127.0.0.1/$lport" 2>/dev/null ;do
		lport=$((lport + 1))
	done
	ctl=$(mktemp -u /tmp/dnf-rd-XXXXXXXX)

	# Client closed, ctrl-c or failure: the host disarms and the tunnel goes.
	# The host keeps its own timeout as a last resort if this machine dies.
	cleanup() {
		sudo -i -u nix ssh -S "$ctl" -O exit nix@"$target" 2>/dev/null || true
		rssh sudo dnf-remote-desktop stop >/dev/null 2>&1 || true
	}
	trap cleanup EXIT

	sudo -i -u nix ssh -M -S "$ctl" -f -N -o ExitOnForwardFailure=yes \
		-L "127.0.0.1:$lport:127.0.0.1:$(get port)" nix@"$target"
	if [ "$(get backend)" = login ] ;then
		just _warn "GDM login screen: you get your OWN session, not the screen on the monitor."
	fi
	just _log "$(get backend) session, closing itself in $(get timeout) min." "RDP"

	# Arguments through a pipe rather than argv: the password stays out of ps.
	"$client" /args-from:fd:3 3< <(
		echo "/v:127.0.0.1:$lport"
		echo "/t:{{host}} ({{mode}})"
		echo "/network:lan"

		# AVC444 asserts on an odd-width region and *aborts* the encoder
		# (prim_YUV.c, RGBToAVC444YUVv2_BGRX_DOUBLE_ROW). gnome-remote-desktop
		# never hands it one; freerdp-shadow-cli does, and dies mid-session —
		# taking the pointer updates with it. Let GFX negotiate there instead.
		if [ "$(get backend)" = x11 ] ;then
			echo "/gfx"
		else
			echo "/gfx:AVC444"
		fi

		# Mirroring a physical monitor, the server cannot resize anything, so
		# `+dynamic-resolution` would leave the client showing the top-left
		# crop of a desktop larger than its default 1024x768 window. The
		# client has to adapt instead. Opening at the REMOTE resolution maps
		# one pixel to one pixel: right aspect ratio, and no resampling blur.
		# Fullscreen is then exact whenever both screens match. Smart-sizing
		# still follows every manual resize. Falling back to a share of the
		# local screen when the host could not report its geometry costs the
		# aspect ratio, not the session.
		# A login session is a virtual monitor the server CAN resize, so there
		# the client dictates the resolution and gets a crisp 1:1.
		if [ "$(get backend)" = login ] ;then
			echo "+dynamic-resolution"
		else
			geom=$(get geometry)
			if [ -n "$geom" ] ;then
				echo "/size:$geom"
			else
				echo "/size:100%"
			fi
			echo "/smart-sizing"
		fi

		if [ -n "$(get username)" ] ;then
			echo "/u:$(get username)"
			echo "/p:$(get password)"
		fi

		# freerdp-shadow-cli mints its own certificate and runs with client
		# authentication off; the login daemon hands the client over to a
		# session presenting yet another one. So pin only the certificate we
		# generated ourselves: elsewhere the loopback tunnel carries the trust.
		[ "$(get backend)" != x11 ] || echo "/sec:tls"
		if [ -n "$(get fingerprint)" ] ;then
			echo "/cert:fingerprint:sha256:$(get fingerprint)"
		else
			echo "/cert:ignore"
		fi
	)
