# DNF just — installation: new hosts, installer ISO.

# `target` is the network address to reach the node; 'auto' asks `_target`,
# which returns the host name in its own zone and the reserved roaming address
# elsewhere. The machine identity stays {{host}} whatever the address used.
#
# Check the deploy key reaches the node (gateways also get its private half)
[group('install')]
copy-id host target='auto':
	#!/usr/bin/env bash
	set -euo pipefail
	t=$(just _resolve "{{host}}" "{{target}}")
	if sudo -i -u nix ssh -o PreferredAuthentications=publickey -o PasswordAuthentication=no -o BatchMode=yes nix@"$t" "true"; then
		just _info "SSH key already exists for {{host}}, continue..." "SSH"
	else

		# No bootstrap left to attempt: core.nix disables password and
		# keyboard-interactive auth and drops `~/.ssh/authorized_keys`, so
		# ssh-copy-id has neither a way in nor a file sshd would read. The
		# deploy key is declarative (`usr/secrets/nix.pub`).
		just _fail "nix@{{host}} ($t) refuses the deploy key. Check usr/secrets/nix.pub, then re-apply from a channel that still works (console, initrd sshd on 2222)."
	fi

	# Gateways pull TLS certs from the HCS over SSH as `nix` (sync-caddy-certs),
	# so they need the shared deploy PRIVATE key, not just authorized_keys.
	# Restrict it to gateways: admin hosts already hold it (configure-admin-host
	# generates it locally), any other host must never carry it.
	profile=$({{nix}} eval --impure --raw \
		--expr '(builtins.head (builtins.filter (h: h.hostname == "{{host}}") (import {{workDir}}/var/generated/hosts.nix))).profile' 2>/dev/null || echo "")
	if [ "$profile" = "gateway" ] ;then
		just _log "Pushing nix deploy key (gateway TLS cert sync)..." "SSH"
		sudo -i -u nix scp ~nix/.ssh/id_ed25519 ~nix/.ssh/id_ed25519.pub nix@"$t":.ssh/
		sudo -i -u nix ssh nix@"$t" 'chmod 700 ~/.ssh && chmod 600 ~/.ssh/id_ed25519 && chmod 644 ~/.ssh/id_ed25519.pub'
	fi

# `target`: network address to reach the node ('auto' = resolved by `_target`).
# The extracted config is always stored under the machine identity {{host}}.
#
# Extract hardware config from host
[group('install')]
copy-hw host target='auto':
	#!/usr/bin/env bash
	set -euo pipefail
	t=$(just _resolve "{{host}}" "{{target}}")
	just _log "Extracting hardware information..."
	mkdir -p usr/machines/{{host}}/hardware
	sudo -i -u nix ssh nix@"$t" "sudo nixos-generate-config --no-filesystems --show-hardware-config" > {{workDir}}/usr/machines/{{host}}/hardware/hardware-configuration.nix
	just _normalize-nix usr/machines/{{host}}/hardware/hardware-configuration.nix

	# nixos-generate-config never lists NIC drivers: same step, so they cannot drift.
	just detect-hw "{{host}}" "$t"

# A probed file rewritten as `just clean` would (deadnix, then nixfmt -s):
# committed in that form, no later clean or probe turns it into a commit.
_normalize-nix file:
	#!/usr/bin/env bash
	set -euo pipefail
	deadnix -eq "{{file}}"
	nixfmt -s "{{file}}"

# Print the loadable modules each wired NIC of `target` binds to, one per line.
# `target` = `local`: the machine running just (`install-here`).
#
# The whole sysfs parent chain, not the NIC alone: `virtio_net` is useless
# without `virtio_pci`. `initstate` only exists for loadable modules, so
# built-ins (pcieportdrv) are skipped. Wi-Fi is left out: no stage 1 network.
_nic-drivers target user='nix':
	#!/usr/bin/env bash
	set -euo pipefail
	probe='for n in /sys/class/net/*; do
		case ${n##*/} in en*|eth*) ;; *) continue ;; esac
		[ -e "$n/device" ] && [ ! -e "$n/wireless" ] || continue
		d=$(readlink -f "$n/device")
		while [ "$d" != /sys/devices ] && [ "$d" != / ]; do
			m=$(readlink -f "$d/driver/module" 2>/dev/null || true)
			[ -n "$m" ] && [ -e "$m/initstate" ] && basename "$m"
			d=$(dirname "$d")
		done
	done | sort -u'

	if [ "{{target}}" = local ] ;then
		printf '%s\n' "$probe" | bash -s
		exit 0
	fi

	# Read-only probe, no secret sent: host key not checked, since the installer
	# image and the installed system answer with different keys.
	ssh=(ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
	[ "${USER:-}" = "nix" ] || ssh=(sudo -i -u nix "${ssh[@]}")
	printf '%s\n' "$probe" | "${ssh[@]}" "{{user}}@{{target}}" bash -s

# Hypervisor seen from the node, `none` on bare metal. `--vm`: a container
# shares its host's kernel and firmware, it is not a guest here.
_virt target user='nix':
	#!/usr/bin/env bash
	set -euo pipefail
	if [ "{{target}}" = local ] ;then
		systemd-detect-virt --vm || true
		exit 0
	fi
	ssh=(ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
	[ "${USER:-}" = "nix" ] || ssh=(sudo -i -u nix "${ssh[@]}")
	"${ssh[@]}" "{{user}}@{{target}}" 'systemd-detect-virt --vm || true'

# Machine inventory of `target` as ONE JSON object on stdout, validated by jq
# here. One ssh, same shape as `_nic-drivers`; `local` = this machine. Consumer:
# `host-info`, then `darkone add gateway`. Runs on the generic ISO, a project ISO
# (no jq there) and an installed host: the JSON is built with plain bash.
#
# Schema 1, keys stable, new keys only added:
#   schema     int    always 1
#   virt       string systemd-detect-virt --vm: "none" or kvm, oracle, ...
#   uefi       bool   booted in UEFI mode
#   ram_bytes  int    MemTotal
#   nics[]     physical cards only (virtual ones have no `device`)
#     name, mac            string
#     link       bool      carrier up
#     ipv4       [string]  global addresses, "10.0.2.15/24"
#     wifi       bool
#     route      bool      carries `ip route get 1.1.1.1`, or is a port of the
#                          bridge that does: the WAN candidate. False on every
#                          card without route, or behind a bond, VLAN or tunnel
#   disks[]    real disks, installation medium (/iso) and empty ones left out
#     name       string    kernel name, "sda"
#     dev        string    "/dev/sda"
#     by_id      string|null  most readable /dev/disk/by-id link
#     path       string    by_id, else dev: what disko.devices takes
#     size_bytes int
#     model      string    "" when the kernel gives none (virtio-blk)
_probe target user='nix':
	#!/usr/bin/env bash
	set -euo pipefail
	probe=$(cat <<-'EOF'
		set -u

		# JSON string: printable ASCII only, `\` and `"` escaped. No jq required.
		js() {
			local s
			s=$(printf '%s' "$1" | tr -cd '\040-\176' | sed 's/\\/\\\\/g; s/"/\\"/g')
			printf '"%s"' "$s"
		}

		# Interface of the default route: `ip route get` resolves, sends nothing.
		rdev=""
		read -ra w <<<"$(ip -4 -o route get 1.1.1.1 2>/dev/null || true)"
		for ((i = 0; i < ${#w[@]} - 1; i++)); do
			if [ "${w[i]}" = dev ]; then
				rdev=${w[i + 1]}
			fi
		done

		# Physical cards only: lo, bridge, veth, tun have no `device`.
		nics=""
		for n in /sys/class/net/*; do
			[ -e "$n/device" ] || continue
			name=${n##*/}
			link=false
			wifi=false
			route=false
			[ "$(cat "$n/carrier" 2>/dev/null || true)" = 1 ] && link=true
			[ -e "$n/wireless" ] && wifi=true
			[ "$name" = "$rdev" ] && route=true

			# Route through a bridge: the card enslaved to it carries the route.
			[ -n "$rdev" ] && [ -e "/sys/class/net/$rdev/brif/$name" ] && route=true
			addrs=""
			while read -r -a f; do
				for ((i = 0; i < ${#f[@]} - 1; i++)); do
					[ "${f[i]}" = inet ] && addrs="$addrs${addrs:+,}$(js "${f[i + 1]}")"
				done
			done < <(ip -4 -o addr show dev "$name" scope global 2>/dev/null || true)
			mac=$(cat "$n/address" 2>/dev/null || true)
			nics="$nics${nics:+,}{\"name\":$(js "$name"),\"mac\":$(js "$mac"),\"link\":$link,\"ipv4\":[$addrs],\"wifi\":$wifi,\"route\":$route}"
		done

		# Disk holding the booted medium (/iso): never a target. Empty with
		# `copytoram` or an optical drive.
		media=""
		src=$(findmnt -n -o SOURCE /iso 2>/dev/null || true)
		if [ -b "$src" ]; then
			src=$(readlink -f "$src")
			parent=$(lsblk -no PKNAME "$src" 2>/dev/null | head -n 1 || true)
			media=$(basename "${parent:-$src}")
		fi

		# Readable by-id link first: ata-/nvme-/usb- (model + serial), then scsi-,
		# then wwn-/eui. (unique, unreadable). Whole disks, names disko accepts.
		disk_link() {
			local l base rank best="" best_rank=9
			for l in /dev/disk/by-id/*; do
				base=${l##*/}
				case "$base" in *-part*) continue ;; esac
				[ "$(readlink -f "$l")" = "/dev/$1" ] || continue
				[[ "$base" =~ ^[A-Za-z0-9._:+-]+$ ]] || continue
				case "$base" in
					wwn-* | *eui.*) rank=3 ;;
					scsi-*) rank=2 ;;
					*) rank=1 ;;
				esac
				if [ "$rank" -lt "$best_rank" ]; then
					best=$l
					best_rank=$rank
				fi
			done
			printf '%s' "$best"
		}

		# Disks with hardware behind them: loop, zram, md, dm have no `device`.
		disks=""
		for n in /sys/block/*; do
			name=${n##*/}
			sectors=$(cat "$n/size" 2>/dev/null || echo 0)

			# Optical drives, eMMC boot/RPMB areas and empty card readers.
			case "$name" in sr* | mmcblk*boot* | mmcblk*rpmb) continue ;; esac
			[ -e "$n/device" ] && [ "$sectors" -gt 0 ] && [ "$name" != "$media" ] || continue
			by_id=$(disk_link "$name")
			model=$(tr -s ' ' 2>/dev/null <"$n/device/model" | sed 's/^ //; s/ $//' || true)
			byj=null
			path=/dev/$name
			if [ -n "$by_id" ]; then
				byj=$(js "$by_id")
				path=$by_id
			fi
			disks="$disks${disks:+,}{\"name\":$(js "$name"),\"dev\":$(js "/dev/$name"),\"by_id\":$byj,\"path\":$(js "$path"),\"size_bytes\":$((sectors * 512)),\"model\":$(js "$model")}"
		done

		# `--vm`: a container shares its host's kernel, it is no guest here.
		virt=$(systemd-detect-virt --vm 2>/dev/null || true)
		uefi=false
		[ -d /sys/firmware/efi ] && uefi=true
		ram=0
		while read -r k v _; do
			[ "$k" = MemTotal: ] && ram=$((v * 1024))
		done </proc/meminfo

		printf '{"schema":1,"virt":%s,"uefi":%s,"ram_bytes":%s,"nics":[%s],"disks":[%s]}\n' \
			"$(js "${virt:-none}")" "$uefi" "$ram" "$nics" "$disks"
	EOF
	)

	if [ "{{target}}" = local ] ;then
		out=$(printf '%s\n' "$probe" | bash -s)
	else

		# Read-only probe, no secret sent: host key not checked, since the installer
		# image and the installed system answer with different keys.
		ssh=(ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
		[ "${USER:-}" = "nix" ] || ssh=(sudo -i -u nix "${ssh[@]}")
		out=$(printf '%s\n' "$probe" | "${ssh[@]}" "{{user}}@{{target}}" bash -s)
	fi

	# A truncated or garbled answer must fail here, not in the consumer.
	jq . <<<"$out" || just _fail "Probe of {{user}}@{{target}} did not return valid JSON."

# Admin half of the pairing (`dnf-pair`, generic installer): gets the deploy
# key into `user@target`, prints the ed25519 host key it went through for the
# caller to pin. No question when the key already gets in (project image,
# paired machine, `ssh-copy-id`); else the code `PPPPPP-FFFF` of the machine's
# screen, on /dev/tty. `FFFF` must match the scanned key before `PPPPPP` goes,
# to that key only.
_pair target user='nixos' port='22':
	#!/usr/bin/env bash
	set -euo pipefail
	dest="{{user}}@{{target}}"
	pub="{{secretsDir}}/nix.pub"
	asnix=()
	[ "${USER:-}" = "nix" ] || asnix=(sudo -i -u nix)

	# No secret sent: the scan only names the key every ssh below is held to.
	# sshd drops a source after a few refused logins (`PerSourcePenalties`).
	scan=$(ssh-keyscan -p {{port}} -T 10 -t ed25519 "{{target}}" 2>/dev/null || true)
	key=$(awk '/^[^#]/ { print $2, $3; exit }' <<<"$scan")
	[ -n "$key" ] || just _fail "No ed25519 host key read from {{target}}: machine down, wrong address, or its sshd shutting this host out after refused logins (wait a minute)."

	# In RAM, for `nix` alone. /run, not /tmp: askpass is executed, and /tmp
	# may be `noexec` (R28). `*`: one key in the file, whatever the address form.
	tmp=$(sudo mktemp -d -p /run dnf-pair-XXXXXX)
	trap 'sudo rm -rf "$tmp"' EXIT
	printf '* %s\n' "$key" | sudo tee "$tmp/known_hosts" >/dev/null
	sudo install -m 700 /dev/null "$tmp/askpass"
	sudo chown -R nix "$tmp"
	pinned=(-o ConnectTimeout=10 -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$tmp/known_hosts" -o GlobalKnownHostsFile=/dev/null)
	bykey=("${asnix[@]}" ssh "${pinned[@]}" -o BatchMode=yes "$dest")

	# 255 is ssh's own failure; `Permission denied` then tells a refused login
	# from an unreachable machine. stdin holds the answers to `install`'s prompts.
	rc=0
	err=$("${bykey[@]}" true 2>&1 </dev/null) || rc=$?
	if [ "$rc" -eq 0 ] ;then
		echo "$key"
		exit 0
	fi
	if [ "$rc" -ne 255 ] || [[ "$err" != *"Permission denied"* ]] ;then
		printf '%s\n' "$err" >&2
		just _fail "Cannot reach $dest."
	fi
	[ -s "$pub" ] || just _fail "$dest refuses the deploy key, and the project has no usr/secrets/nix.pub to push."
	{ : < /dev/tty ; } 2>/dev/null || just _fail "$dest refuses the deploy key, and there is no terminal to ask its pairing code."
	ffff=$(bash {{scriptsDir}}/pair-fingerprint.sh <<<"$scan")
	just _info "$dest refuses the deploy key: pairing code needed." "PAIR"
	just _info "On the machine: entry 2 of the installer menu, or 'dnf-pair'. Type the code its screen shows." "PAIR"
	paired=false
	for _ in 1 2 3 ;do
		printf 'Pairing code (PPPPPP-FFFF): ' > /dev/tty
		read -r code < /dev/tty || code=""
		code=${code//[^0-9]/}
		if ! [[ "$code" =~ ^[0-9]{10}$ ]] ;then
			just _warn "A pairing code is 6 digits, a dash, 4 digits."
			continue
		fi

		# Another FFFF than this host key gives: wrong machine, PPPPPP stays here.
		if [ "${code:6}" != "$ffff" ] ;then
			just _fail "Refused: {{target}} is not the machine whose screen shows this code. Nothing was sent: check the address."
		fi

		# Through stdin into a file of `nix`: never in argv, which `ps` shows.
		printf '#!/bin/sh\necho %s\n' "${code:0:6}" | "${asnix[@]}" tee "$tmp/askpass" >/dev/null

		# One method, one prompt: a wrong code costs one PAM delay (10 s), not
		# two. The session that used the password also kills it (`stop`).
		rc=0
		err=$("${asnix[@]}" env SSH_ASKPASS="$tmp/askpass" SSH_ASKPASS_REQUIRE=force ssh "${pinned[@]}" \
			-o PubkeyAuthentication=no -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 \
			"$dest" 'umask 077; mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys && sudo systemctl stop dnf-pair' \
			2>&1 >/dev/null < "$pub") || rc=$?
		if [ "$rc" -eq 0 ] ;then
			paired=true
			break
		fi
		if [ "$rc" -ne 255 ] || [[ "$err" != *"Permission denied"* ]] ;then
			printf '%s\n' "$err" >&2
			just _fail "Cannot push the deploy key to $dest."
		fi

		# sshd refuses a wrong and an expired code alike.
		just _warn "Code refused: wrong or expired (a new one every 10 min). Read the screen of the machine again."
	done
	$paired || just _fail "No valid pairing code. If the machine shows none any more, run 'dnf-pair' on it, then retry."
	"${bykey[@]}" true </dev/null 2>/dev/null \
		|| just _fail "Key pushed, yet $dest refuses it: usr/secrets/nix.pub is not the key of the nix account here."
	just _info "{{target}} paired: deploy key in, code dead." "PAIR"
	echo "$key"

# `user`: `nixos` on the installer image, `nix` on an installed host.
# `target` = `local`: the machine running just (`install-here`).
# Imported by `lib/flake/mk-configuration.nix`; modules shipped only when stage 1
# has a network (remote LUKS unlock), so a clear host keeps its initrd as is.
# A virtual machine loads no firmware (`darkone.system.hardware.virtual`).
#
# Detect the wired NIC drivers the initrd needs, and a virtual machine (detected-hardware.nix)
[group('install')]
detect-hw host target='auto' user='nix':
	#!/usr/bin/env bash
	set -euo pipefail
	t=$(just _resolve "{{host}}" "{{target}}")
	[ -d "{{workDir}}/usr/machines/{{host}}" ] || just _fail "usr/machines/{{host}} not found: declare the host first."
	out={{workDir}}/usr/machines/{{host}}/hardware/detected-hardware.nix
	mkdir -p "$(dirname "$out")"
	mods=$(just _nic-drivers "$t" "{{user}}") || just _fail "Cannot probe {{user}}@$t."
	virt=$(just _virt "$t" "{{user}}") || just _fail "Cannot probe {{user}}@$t."
	virtual=false
	if [ -n "$virt" ] && [ "$virt" != none ] ;then
		virtual=true
		just _log "Virtual machine ($virt): no firmware loaded." "HW"
	fi
	if [ -z "$mods" ] ;then
		just _warn "No wired NIC on {{host}}: no stage 1 network, remote LUKS unlock impossible."
	else
		just _log "Wired NIC drivers for stage 1: $(echo $mods)" "HW"
	fi
	{
		echo "# Hardware detected on the live machine by 'just detect-hw'"
		echo "# --> DO NOT EDIT: rewritten by 'just install' and 'just copy-hw' <--"
		echo
		echo "{ config, lib, ... }:"
		echo "{"
		echo "  boot.initrd.availableKernelModules = lib.mkIf ("
		echo "    config.boot.initrd.network.enable || config.boot.initrd.systemd.network.enable"
		echo "  ) [ $(printf '"%s" ' $mods)];"
		echo
		echo "  # systemd-detect-virt --vm: ${virt:-none}"
		echo "  darkone.system.hardware.virtual = $virtual;"
		echo "}"
	} > "$out"
	nixfmt "$out"

# `target`: network address to reach the node ('auto' = resolved by `_target`).
#
# Push the infrastructure key to the host
[group('install')]
push-key host target='auto':
	#!/usr/bin/env bash
	set -euo pipefail
	[ "${USER:-}" = "nix" ] || exec sudo -u nix just push-key "{{host}}" "{{target}}"
	t=$(just _resolve "{{host}}" "{{target}}")
	just _check_infra_admin

	# An isolated host reads untrusted input: never the infra key. Same rule
	# as the staging of `install`.
	reads=$(just _reads-infra-key "{{host}}")
	if [ "$reads" != true ] ;then
		just _info "{{host}} does not read the infra key: not pushed." "SOPS"
		exit 0
	fi
	just _log "Pushing infra key file..." "SOPS"
	ssh nix@"$t" 'sudo mkdir -p {{sopsInfraTargetDir}}'
	ssh nix@"$t" 'sudo chown -R nix {{sopsInfraTargetDir}}'
	scp {{sopsInfraKeyFile}} nix@"$t":{{sopsInfraKeyFile}} > /dev/null
	ssh nix@"$t" 'sudo chown -R root {{sopsInfraTargetDir}}'
	ssh nix@"$t" 'sudo chmod 600 {{sopsInfraKeyFile}}'

# Confirmation prompt is inlined (instead of using the `[confirm]` attribute)
# so it fires only once, after the sudo re-exec. Environment, from `darkone
# add gateway`: `DNF_INSTALL_CONFIRMED=1` skips it (asked on its recap),
# `DNF_PAIR_HOSTKEY` is the host key the machine was paired and probed with.
# `port`: forwarded ssh port of the installer (box NAT), 22 otherwise.
#
# New host: format with nixos-everywhere + disko
[group('install')]
install host user='nix' ip='auto' do='install' port='22':
	#!/usr/bin/env bash
	set -euo pipefail
	[ "${USER:-}" != "nix" ] || just _fail "Run install as the owner of the project, not as nix."

	# `git add .` below folds every pending change into the install commits:
	# list what lies outside this host while answering N still costs nothing.
	others=$(git status --porcelain | grep -vE '^.. (etc/config\.yaml|flake\.lock|var/generated/|usr/secrets/|usr/machines/{{host}}/)' || true)
	if [ -n "$others" ] ;then
		just _warn "Uncommitted changes outside {{host}}, committed with its install:"
		printf '%s\n' "$others" >&2
	fi

	# Asked once: `darkone add gateway` got this answer on its recap.
	if [ "${DNF_INSTALL_CONFIRMED:-}" != 1 ] ;then
		read -p "Are you sure to format disks and install a new system? (y/N) " ans
		[ "$ans" = "y" ] || { just _log "Aborted." "INSTALL"; exit 1; }
	fi
	just _fix_fs_permissions
	just _check_infra_admin

	# A run that died between `configure` and its final cleanup leaves this host
	# redirected to an install-time address, host key checking disabled, for
	# every later ssh and colmena. Start from a clean slate.
	just roaming-clear "{{host}}"
	just clean
	just _log "Preparation..."
	if [ ! -f "./usr/machines/{{host}}/install/disko.nix" ]; then
		just _fail "No disk layout for '{{host}}': declare disko.profile + disko.devices in etc/config.yaml."
	fi

	# Placeholder on a first install only: nixos-anywhere rewrites the file
	# before its build. A reinstall keeps it, or a run dying before the format
	# would commit a host without its disk drivers.
	mkdir -p ./usr/machines/{{host}}/hardware
	[ -f ./usr/machines/{{host}}/hardware/hardware-configuration.nix ] \
		|| echo "{ }" > ./usr/machines/{{host}}/hardware/hardware-configuration.nix

	# The install ends on a reboot, and the rest of the chain has to find the
	# machine again. dnsmasq keys its reservation on the MAC and DNS publishes
	# the fixed address of the host's zone: without both, the installed system
	# takes a random lease and everything after this points at nothing.
	hostconf=$(just _host_conf "{{host}}")
	mac=$(echo "$hostconf" | yq -p=json -r '.mac // ""')
	zonespec=$(echo "$hostconf" | yq -p=json -r '.zone // ""')
	extip=$(echo "$hostconf" | yq -p=json -r '.ipv4.external // ""')

	# Only where a gateway actually serves the zone: the very first host of a
	# network has nothing to reserve an address for it, and is installed on an
	# address given by hand.
	zonegw=$({{nix}} eval --impure --raw \
		--expr "(import {{workDir}}/var/generated/network.nix).zones.\"${zonespec%%:*}\".gateway.hostname or \"\"" 2>/dev/null || echo "")
	if [ -z "$extip" ] && [ -n "$zonegw" ] ;then

		# The gateway of its own zone needs no reservation: its LAN address is
		# static (`<zone>:1.1`, what makes it the gateway) and its WAN one comes
		# from the box. `mac:` stays optional, e.g. to install from another zone.
		if [ "$zonegw" != "{{host}}" ] ;then
			if [ -z "$mac" ] ;then
				just _err "{{host}} has no 'mac:' in etc/config.yaml: no DHCP reservation, so it will"
				just _err "come back on a random address after the reboot that ends the install."
				just _err "Boot the installer, then: just host-info {{host}} <its-current-ip>"
				just _fail "Declare mac + a fixed 'zone: <zone>:<x.y>', then 'just apply $zonegw'."
			fi
			case "$zonespec" in
				*:*) ;;
				*) just _fail "{{host}} has no fixed address: use 'zone: <zone>:<x.y>' in etc/config.yaml, then 'just apply $zonegw'." ;;
			esac
		fi
	elif [ -z "$extip" ] && [ -z "$mac" ] ;then
		just _warn "No gateway in zone '${zonespec%%:*}': {{host}} keeps whatever address it was given."
	fi

	TARGET_HOST=$(just _resolve "{{host}}" "{{ip}}")

	# Every ssh below runs as nix (nixos-anywhere included): its ssh config
	# carries a forwarded port, no `-p` to thread through each step.
	[ "{{port}}" = 22 ] || just roaming "{{host}}" "$TARGET_HOST" "{{port}}"

	# Installer image: first ssh of the run, the pairing code if the deploy key
	# is not in yet. Its host key is pinned below for whatever carries a secret.
	hostkey=""
	if [ "{{user}}" = "nixos" ] ;then
		hostkey=$(just _pair "$TARGET_HOST" "{{user}}" "{{port}}")
	fi

	# Another key than the one the caller paired and probed: another machine
	# holds the address now. Before any secret goes, before the format.
	if [ -n "${DNF_PAIR_HOSTKEY:-}" ] && [ "$hostkey" != "$DNF_PAIR_HOSTKEY" ] ;then
		just _fail "$TARGET_HOST does not show the host key it was paired with: another machine, or it rebooted. No secret sent, nothing formatted."
	fi

	# The gateway of a zone cannot sit on a box that overlaps that zone: its WAN
	# and LAN would share one network, and the zone prefix is final. Only the
	# addresses it keeps (`10.x.1.1`, reinstall from the LAN) may fall inside.
	if [ "$zonegw" = "{{host}}" ] && ! just _outside-zones "$TARGET_HOST" "${zonespec%%:*}" 2>/dev/null \
		&& ! grep -qx -- "$TARGET_HOST" <<<"$(just _candidates "{{host}}")" ;then

		# Box network as seen from here: the connected route to the target, as
		# `a.b.c.d/len`. Left empty when the target is routed (`via`) or unknown.
		boxnet=""
		route=$(ip -4 -o route get "$TARGET_HOST" 2>/dev/null | head -n 1 || true)
		dev=$(sed -n 's/.* dev \([^ ]*\).*/\1/p' <<<"$route")
		if [ -n "$dev" ] && [[ "$route" != *" via "* ]] ;then
			cidr=$(ip -4 -o addr show dev "$dev" | awk '{ print $4; exit }')
			IFS=./ read -r o1 o2 o3 o4 len <<<"$cidr"
			if [ -n "${len:-}" ] ;then
				mask=$(( (0xFFFFFFFF << (32 - len)) & 0xFFFFFFFF ))
				net=$(( ((o1 << 24) + (o2 << 16) + (o3 << 8) + o4) & mask ))
				boxnet="$(( net >> 24 )).$(( (net >> 16) & 255 )).$(( (net >> 8) & 255 )).$(( net & 255 ))/$len on $dev"
			fi
		fi
		znet=$({{nix}} eval --raw --impure --expr \
			"let z = (import {{workDir}}/var/generated/network.nix).zones.\"${zonespec%%:*}\"; in z.networkIp + \"/\" + toString z.prefixLength")
		just _err "Cannot install {{host}} on $TARGET_HOST: the box network (${boxnet:-address $TARGET_HOST}) overlaps"
		just _err "zone '${zonespec%%:*}' ($znet), so its WAN and LAN would share one network."
		just _err "The zone prefix is final: move the box to another network (its LAN subnet or DHCP range)."
		just _fail "Then boot the installer again and retry."
	fi

	# Where the installer sits drives the reservation check and its caches
	# below. Outside every zone network (public IP, box LAN) neither a DNF
	# reservation nor a zone cache can reach it.
	outside=false
	if just _outside-zones "$TARGET_HOST" 2>/dev/null ;then
		outside=true
	fi

	# nixos-anywhere pins --target-host for the whole run and has no option to
	# follow a renumbering (only a port change, --post-kexec-ssh-port). So the
	# address must already be one the machine will KEEP: installing over an OS
	# still holding an older dynamic lease strands the run the moment the
	# installer re-runs DHCP and lands on the reserved address.
	# 
	# LUKS based hosts in a zone -> will be unlocked with the declared IP.
	#
	# `_candidates` without an explicit ip lists exactly the addresses the host
	# legitimately answers on — its own, its roaming reservation, its name — so
	# a host installed while visiting another zone still passes.
	#
	# Only inside a zone network: elsewhere (public IP of a remote gateway, box
	# LAN, tailnet) no DNF reservation exists to move the installer.
	if [ -n "$zonegw" ] && [ "$outside" = true ] ;then
		just _log "{{host}} installed on $TARGET_HOST, outside every zone network: no DNF reservation can move it." "INSTALL"
	elif [ -n "$zonegw" ] ;then
		expected=$(just _candidates "{{host}}")
		if ! printf '%s\n' "$expected" | grep -qx -- "$TARGET_HOST" ;then
			just _err "Installing {{host}} on $TARGET_HOST, which is not an address it keeps."
			just _err "The installer re-runs DHCP and will move to its reservation mid-install,"
			just _err "leaving nixos-anywhere talking to nothing. Expected: $(echo $expected)."
			just _fail "Put the machine on its reserved address first (reboot it), then install there."
		fi
	fi

	# Last cheap stop: nothing formatted nor committed yet. `test` mode
	# installs nothing the fleet has to reach.
	if [ "{{do}}" = "install" ] ;then
		warnings=$(just _install-preflight "{{host}}" "$TARGET_HOST" "$outside")
		if [ "$warnings" != 0 ] ;then
			read -p "Continue anyway? (y/N) " ans
			[ "$ans" = "y" ] || { just _log "Aborted." "INSTALL"; exit 1; }
		fi
	fi

	# Probed on the installer, before the build and the commit: the very first
	# initrd must already carry the NIC driver `just unlock` depends on.
	just detect-hw "{{host}}" "$TARGET_HOST" "{{user}}"

	# Seal: stateVersion and disk layout frozen from here on, kept on
	# reinstall. Never in `test` mode, which installs nothing.
	if [ "{{do}}" = "install" ] ;then
		just _seal "{{host}}"
	fi

	# Staged before the sops steps on purpose: they evaluate the flake, and nix
	# only sees files git already knows about — a brand new host would stay
	# invisible to the very steps that must create its credentials.
	just _log "We need to add, commit and build..."
	git add .
	just _log "Sops updates..."

	# An isolated host decrypts only its own file, needed by the build: sealed
	# for the installer's host key, the one `--copy-host-keys` puts on the disk
	# (a kexec installer keeps the running system's).
	if [ "{{do}}" = "install" ] ;then
		isolated=$({{nix}} eval --json "{{workDir}}#nixosConfigurations.{{host}}.config.darkone.system.sops.isolated") \
			|| just _fail "Cannot evaluate {{host}}: unknown whether it is isolated."
		if [ "$isolated" = true ] ;then

			# The key `_pair` held the installer to, never a second, blind scan.
			pub=$hostkey
			[ -n "$pub" ] || pub=$( { ssh-keyscan -p {{port}} -T 10 -t ed25519 "$TARGET_HOST" 2>/dev/null || true ; } | awk '/^[^#]/ {print $2, $3; exit}')
			[ -n "$pub" ] || just _fail "Cannot read the host key of the installer ($TARGET_HOST)."
			just _space-seal "{{host}}" "$pub"
		fi
	fi

	# Offline half of the LUKS provisioning, BEFORE the build: the module only
	# wakes up for a host listed in usr/secrets/luks.json, and the initrd host
	# key it needs must exist in sops so `--extra-files` can stage it below.
	# After the seal: an isolated host keeps them in its own file. No-op on an
	# unencrypted host.
	just luks "{{host}}" pre
	just _gen-secrets
	just _fix_fs_permissions

	# `maintenance.autoDetach=false`: a detached auto-maintenance is still
	# repacking when `chown -R nix .git` walks the tree, dying on its temp files.
	git add . && (git diff --cached --quiet || git -c maintenance.autoDetach=false commit -m "chore(install): new host {{host}}") && git reset
	just _log "Launching installation ({{do}})..."
	if [ "{{do}}" == "test" ]; then

		# nixos-anywhere refuses --vm-test together with --extra-files or
		# --disk-encryption-keys, so this mode exercises neither the staged
		# secrets nor the LUKS format key.
		if grep -q '"luks"' {{workDir}}/usr/machines/{{host}}/install/disko.nix 2>/dev/null ;then
			just _warn "vm-test cannot supply the LUKS format key: disko will fail on {{host}}."
		fi
		{{nix}} run {{workDir}}#nixos-anywhere -- --flake .#{{host}} --vm-test
	elif [ "{{do}}" == "install" ] ;then

		# Before the tree changes hands: a failing evaluation leaves nothing to undo.
		reads=$(just _reads-infra-key "{{host}}")
		luks=false
		if grep -q '"luks"' {{workDir}}/usr/machines/{{host}}/install/disko.nix 2>/dev/null ;then
			luks=true
			s=$(just _luks-store "{{host}}") ; read -r store storekey <<<"$s"
		fi
		NIX_HOME=$(getent passwd nix | cut -d: -f6)
		mkdir -p {{workDir}}/usr/machines/{{host}}
		sudo chown -R nix {{workDir}}/usr/machines/{{host}}
		sudo chown -R nix {{workDir}}/.git

		# Everything the FIRST boot needs, staged into /mnt before nixos-install
		# runs. nixos-anywhere untars it as root with --no-same-owner, so modes
		# are what matters here, not ownership. Lives in /run: never on disk.
		stage=$(sudo mktemp -d -p /run dnf-extra-XXXXXX)
		pwfile=$(sudo mktemp -p /run dnf-luks-XXXXXX)
		pin=$(sudo mktemp -d -p /run dnf-pin-XXXXXX)

		# Ownership handed back on failure too: a host dir left to nix makes the
		# next `just generate` die on a permission error.
		trap 'sudo rm -rf "$stage" "$pwfile" "$pin"; just _fix_fs_permissions' EXIT
		sudo chown nix "$stage" "$pwfile" "$pin"
		sudo chmod 700 "$stage" ; sudo chmod 600 "$pwfile"

		# sops age key: without it the first activation decrypts nothing —
		# `just push-key` only runs later, at `just configure`. Same rule as
		# `push-key`: never on a host whose sops-nix does not read it.
		if [ "$reads" = true ] ;then
			sudo install -D -m 600 {{sopsInfraKeyFile}} "$stage{{sopsInfraKeyFile}}"
		else
			just _info "{{host}} does not read the infra key: not staged." "SOPS"
		fi
		sudo chown -R nix "$stage"

		naflags=()

		# nixos-anywhere hands the host's own substituters to the installer: its
		# zone caches, the LAN path for closures. Outside a zone each one only
		# times out (5 attempts per nix command); cache.nixos.org stays.
		if [ "$outside" = true ] ;then
			naflags+=(--no-use-machine-substituters)
			just _log "Installer outside every zone network: public cache only, the rest from here." "INSTALL"

		# A gateway reaches its zone caches (own proxy, zone harmonia) through
		# itself: dead during its own install. The global harmonia alone could
		# answer; the admin host serves its share instead.
		elif [ "$zonegw" = "{{host}}" ] ;then
			naflags+=(--no-use-machine-substituters)
			just _log "{{host}} is its zone gateway, its zone caches sit behind it: public cache only, the rest from here." "INSTALL"
		else
			just _log "Installer inside a zone network: it pulls from the zone caches of {{host}}." "INSTALL"
		fi
		if $luks ;then

			# The initrd host key must be on the disk before nixos-install
			# embeds it in the bootloader: that is what makes the very first
			# boot answer on 2222 (dnf/modules/system/luks.nix). base64 in sops
			# so the key round-trips byte for byte.
			sudo -u nix mkdir -p "$stage/var/lib/luks-initrd"
			sudo -u nix env SOPS_AGE_KEY_FILE="$storekey" \
				sops -d --extract '["luks"]["{{host}}"]["initrd-key"]' "$store" \
				| base64 -d | sudo -u nix tee "$stage/var/lib/luks-initrd/ssh_host_ed25519_key" >/dev/null
			sudo -u nix env SOPS_AGE_KEY_FILE="$storekey" \
				sops -d --extract '["luks"]["{{host}}"]["initrd-key-pub"]' "$store" \
				| sudo -u nix tee "$stage/var/lib/luks-initrd/ssh_host_ed25519_key.pub" >/dev/null
			sudo chmod 700 "$stage/var/lib/luks-initrd"
			sudo chmod 600 "$stage/var/lib/luks-initrd/ssh_host_ed25519_key"
			sudo chmod 644 "$stage/var/lib/luks-initrd/ssh_host_ed25519_key.pub"

			# disko formats with the shared fleet passphrase (passwordFile in
			# dnf/hosts/disko/luks-*.nix), so the format keyslot IS the shared
			# keyslot: nothing to type here, nothing to retype at `just luks`.
			# An isolated host: with its own, the fleet one never reaches it.
			# Piped, never captured: `$(...)` would eat a trailing byte and
			# cryptsetup compares raw file contents.
			fmtkey='["luks-passphrase"]'
			[ "$store" = {{sopsSecretsFile}} ] || fmtkey='["luks"]["{{host}}"]["passphrase"]'
			sudo -u nix env SOPS_AGE_KEY_FILE="$storekey" \
				sops -d --extract "$fmtkey" "$store" \
				| sudo -u nix tee "$pwfile" >/dev/null
			[ -s "$pwfile" ] || just _fail "Empty LUKS format passphrase in sops ($fmtkey)."
			naflags+=(--disk-encryption-keys /tmp/dnf-luks.key "$pwfile")
		fi

		# nixos-anywhere checks no host key: its leading `StrictHostKeyChecking=no`
		# outranks any `--ssh-option`. It sets no ProxyCommand, so each of its
		# connections rides a tunnel held to the pinned key, ending on the sshd
		# of that machine. A file: `NIX_SSHOPTS` splits on spaces.
		if [ -n "$hostkey" ] ;then
			printf '* %s\n' "$hostkey" | sudo -u nix tee "$pin/known_hosts" >/dev/null
			printf '%s\n' '#!/bin/sh' \
				"exec ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$pin/known_hosts -o GlobalKnownHostsFile=/dev/null -W 127.0.0.1:22 {{user}}@$TARGET_HOST" \
				| sudo -u nix tee "$pin/proxy" >/dev/null
			sudo chmod 700 "$pin/proxy"
			naflags+=(--ssh-option "ProxyCommand=$pin/proxy")
		fi

		# Revision locked by the framework, the one its install tests run.
		sudo -i -u nix {{nix}} run {{workDir}}#nixos-anywhere -- \
			--copy-host-keys \
			--flake "{{workDir}}#{{host}}" \
			-i "${NIX_HOME}/.ssh/id_ed25519" \
			--extra-files "$stage" \
			"${naflags[@]}" \
			--generate-hardware-config nixos-generate-config {{workDir}}/usr/machines/{{host}}/hardware/hardware-configuration.nix \
			--target-host {{user}}@$TARGET_HOST

		# Committed before the reboot: a full-install interrupted at unlock or
		# configure would otherwise lose the only probe of this machine. In the
		# form `copy-hw` gives it, so its next probe finds nothing to commit.
		just _fix_fs_permissions
		just _normalize-nix {{workDir}}/usr/machines/{{host}}/hardware/hardware-configuration.nix
		git add usr/machines/{{host}}/hardware
		git diff --cached --quiet || git -c maintenance.autoDetach=false commit -m "chore(install): hardware of {{host}}"
		git reset -q
	else
		just _fail "Unknown action '{{do}}' — valid values: install, test"
	fi
	[ -n "${DNF_FULL_INSTALL:-}" ] || just _log "Now you can test nix@{{host}} and run 'just configure {{host}}'"

# What `install` cannot see failing until the host has rebooted, checked before
# anything is formatted. Warns about each, then prints how many there were.
_install-preflight host target outside:
	#!/usr/bin/env bash
	set -euo pipefail
	n=0
	warn() { just _warn "$1" ; n=$((n + 1)) ; }
	cfg={{workDir}}/etc/config.yaml

	# Every step after the install reaches the host by name: `roaming-clear`
	# drops any other route at the end.
	if ! getent hosts "{{host}}" >/dev/null ;then
		gw=$(just _here-gateway)

		# The gateway is the resolver of the zone: its name resolves only once
		# this machine sits behind it, so there is nothing to apply first.
		if [ "$gw" = "{{host}}" ] ;then
			just _info "{{host}} does not resolve yet: it will once this machine sits behind it."
		else
			warn "{{host}} does not resolve here, every step by name would fail after the install: 'just apply ${gw:-<local gateway>}' first."
		fi
	fi

	# `tailnet-enroll` mints the key the HCS declares, so an HCS deployed
	# before this host refuses it. Same lookup as `dnf-tailnet-enroll status`,
	# on the spec built here and on the one it serves.
	hcs=$(yq -r '.network.coordination.hostname // ""' "$cfg")
	if [ "$(yq -r '.network.coordination.enable // false' "$cfg")" = true ] && [ -n "$hcs" ] && [ "{{host}}" != "$hcs" ] ;then
		lookup='first(.nodes[] | select(.name == $h) | {tags, ipv4}) // null'
		if ! spec=$({{nix}} build --no-link --print-out-paths \
			"{{workDir}}#nixosConfigurations.$hcs.config.darkone.service.headscale.shared.auditSpec" 2>/dev/null) ;then
			warn "Cannot evaluate the tailnet identities of $hcs: enrollment of {{host}} unchecked."
		elif want=$(jq -c --arg h "{{host}}" "$lookup" "$spec") && [ "$want" != null ] ;then

			# `-n`: stdin holds the answers to `install`'s prompts, not this ssh's.
			have=$(sudo -i -u nix ssh -n -o BatchMode=yes -o ConnectTimeout=15 "nix@$hcs" \
				sudo /run/current-system/sw/bin/dnf-tailnet-enroll status "{{host}}" 2>/dev/null | jq -c '.declared') || have=""
			if [ -z "$have" ] ;then
				warn "$hcs unreachable, enrollment of {{host}} unchecked: 'just tailnet-enroll {{host}}' after the install if it fails."
			elif [ "$have" != "$want" ] ;then
				warn "$hcs does not declare {{host}} as configured: 'just apply $hcs' first, its tailnet enrollment depends on it."
			fi
		fi
	fi

	# An encrypted host first boots into its initrd, listening on 2222.
	if [ "{{outside}}" = true ] && grep -q '"luks"' "{{workDir}}/usr/machines/{{host}}/install/disko.nix" 2>/dev/null ;then
		warn "{{host}} is encrypted and outside every zone: {{target}} must also answer on 2222 (box port forward) for the unlock."
	fi
	echo "$n"

# Seal a host: `install/state.nix` at the release of its locked nixpkgs, what
# `nixos-generate-config` writes. Also freezes `install/disko.nix` (generator).
# Never overwritten: delete it to rebuild the host as a new machine.
_seal host:
	#!/usr/bin/env bash
	set -euo pipefail
	state={{workDir}}/usr/machines/{{host}}/install/state.nix
	if [ -f "$state" ] ;then
		just _info "{{host}} already sealed, stateVersion kept." "INSTALL"
		exit 0
	fi
	release=$({{nix}} eval --raw "{{workDir}}#nixosConfigurations.{{host}}.config.system.nixos.release")
	[[ "$release" =~ ^[0-9]+\.[0-9]+$ ]] || just _fail "Unexpected NixOS release '$release' for {{host}}."
	sed "s/@STATE_VERSION@/$release/" {{dnfDir}}/hosts/templates/usr-machines-state.nix > "$state"
	just _log "{{host}} sealed, stateVersion $release." "INSTALL"

# Inlined confirmation, same rationale as `install`.
#
# Format a USB key (or local device) with disko and install NixOS on it
[group('install')]
install-key host:
	#!/usr/bin/env bash
	set -euo pipefail
	[ "${USER:-}" = "nix" ] || exec sudo -u nix just install-key "{{host}}"
	read -p "Are you sure to format the device and install a new system? (y/N) " ans
	[ "$ans" = "y" ] || { just _log "Aborted." "INSTALL-KEY"; exit 1; }
	just _check_infra_admin
	just _log "Preparation..."
	if [ ! -f "./usr/machines/{{host}}/install/disko.nix" ]; then
		just _fail "No disk layout for '{{host}}': declare disko.profile + disko.devices in etc/config.yaml, then 'just generate'."
	fi
	sudo mkdir -p {{dnfInstallDir}}
	sudo chmod 750 {{dnfInstallDir}}
	just _log "Hardware configuration for usb key..."
	mkdir -p ./usr/machines/{{host}}/hardware
	echo "_:{imports=[./../../../../dnf/hosts/templates/hardware-usb-key.nix];}" > ./usr/machines/{{host}}/hardware/hardware-configuration.nix
	just clean
	just _fix_fs_permissions
	just _seal "{{host}}"
	just _log "We need to add, commit and build..."
	git add . && (git diff --cached --quiet || git commit -m "chore(install-key): new host {{host}}") && git reset
	just _log "Launching format with disko..."

	# Local counterpart of `install`'s --disk-encryption-keys: disko reads the
	# shared fleet passphrase from the path its `passwordFile` names, so the
	# format keyslot is the managed one. Piped, never captured: cryptsetup
	# compares raw file contents. No-op on an unencrypted layout.
	if grep -q '"luks"' ./usr/machines/{{host}}/install/disko.nix 2>/dev/null ;then
		trap 'sudo rm -f /tmp/dnf-luks.key' EXIT
		SOPS_AGE_KEY_FILE={{sopsInfraKeyFile}} \
			sops -d --extract '["luks-passphrase"]' {{sopsSecretsFile}} \
			| sudo tee /tmp/dnf-luks.key >/dev/null
		sudo chmod 600 /tmp/dnf-luks.key
		[ -s /tmp/dnf-luks.key ] || just _fail "Empty shared LUKS passphrase in sops."
	fi
	sudo {{nix}} run {{workDir}}#disko -- \
	  --mode disko \
	  --root-mountpoint {{dnfInstallDir}} ./usr/machines/{{host}}/install/disko.nix
	just _log "NixOS DNF installation..."
	sudo nixos-install --flake '.#{{host}}' --root {{dnfInstallDir}} --no-root-password
	just _log "Unmounting new system..."
	sudo umount -R {{dnfInstallDir}}
	sudo rmdir {{dnfInstallDir}}
	just _log "End of key installation"

# The machine running this recipe, booted on the DNF installer image, becomes
# the admin host of the project: disko erases its own disks, the keys land on
# the target (`bootstrap-keys`), then `nixos-install`. The project follows into
# /etc/nixos of the new system, owned by `login`.
#
# `hash`: crypt hash of the `login` password, single-quoted (empty: kept as is).
# `yes`: `yes` skips the confirmation, already asked by `darkone new`.
# `luks`: file holding the passphrase of an encrypted layout, typed at each
# boot; it becomes the shared `luks-passphrase` of the fleet.
# `cache`, `cacheKey`: an extra binary cache and its public key, for this
# install only (the new system does not keep it).
# `DNF_RESUME=1` (environment): resume an interrupted attempt of this session,
# its disk kept as it is, only if it still holds this project's deploy key.
#
# Install this very machine as the admin host (from the DNF installer)
[group('install')]
install-here host login hash='' yes='' luks='' cache='' cacheKey='':
	#!/usr/bin/env bash
	set -euo pipefail
	root=/mnt
	disko="{{workDir}}/usr/machines/{{host}}/install/disko.nix"

	# The marker of the installer image: anywhere else, this would erase the
	# disks of a running system.
	[ -f /etc/dnf-installer ] || just _fail "Not on the DNF installer image: install-here erases the disks of the machine it runs on."
	[ -f "$disko" ] || just _fail "No disk layout for '{{host}}': declare disko.profile + disko.devices in etc/config.yaml, then 'just generate'."
	encrypted=false
	if grep -q '"luks"' "$disko" ;then
		encrypted=true
		[ -s "{{luks}}" ] || just _fail "{{host}} has an encrypted layout: pass the file of its passphrase as its luks argument."
	fi
	uid=$({{nix}} eval --impure --raw --expr 'toString ((import {{workDir}}/var/generated/users.nix)."{{login}}".uid or "")' 2>/dev/null || true)
	[ -n "$uid" ] || just _fail "Unknown user '{{login}}' (see etc/config.yaml, then 'just generate')."

	# Anything but unset or 1 is a doubt: refused, never read as "erase".
	case "${DNF_RESUME:-}" in
		'') resume=false ;;
		1) resume=true ;;
		*) just _fail "DNF_RESUME must be 1 (resume) or unset (erase the disks)." ;;
	esac
	if [ "{{yes}}" != yes ] && ! $resume ;then
		read -p "Erase the disks of THIS machine and install {{host}}? (y/N) " ans
		[ "$ans" = "y" ] || { just _log "Aborted." "INSTALL"; exit 1; }
	fi

	# Keeping the disk unerased rests on this check alone: the target is still
	# mounted and holds the deploy key whose public half the project already
	# has. Every missing or unreadable piece refuses.
	refuseResume() {
		just _err "Cannot resume: $1. Relaunch darkone new and choose 'Start from scratch'."
		exit 1
	}
	checkResume() {
		local key="$root/home/nix/.ssh/id_ed25519" pub="{{secretsDir}}/nix.pub" have want
		mountpoint -q "$root" || refuseResume "$root is not mounted"
		sudo test -f "$key" || refuseResume "no deploy key under $root"
		[ -s "$pub" ] || refuseResume "no usr/secrets/nix.pub in the project"
		have=$(sudo env "PATH=$PATH" ssh-keygen -y -f "$key" | cut -d' ' -f1,2) || refuseResume "unreadable deploy key under $root"
		want=$(cut -d' ' -f1,2 "$pub")
		[ -n "$have" ] && [ "$have" = "$want" ] || refuseResume "the deploy key under $root is not the one of usr/secrets/nix.pub"
	}

	# A previous run that failed half-way left the target mounted: kept for a
	# resume, unmounted before the erase otherwise.
	if $resume ;then
		checkResume
		just _log "Resuming on the disk of the previous attempt, not erased..." "INSTALL"
	elif mountpoint -q "$root" ;then
		just _log "Unmounting the previous attempt..." "INSTALL"
		sudo umount -R "$root"
	fi

	# The `passwordFile` of dnf/hosts/disko/luks-*.nix, read by disko to format
	# and open the volume. In RAM, like everything on the installer. A resume
	# skips disko: `bootstrap-keys.sh --luks` still checks the passphrase.
	keys=(--root "$root")
	if $encrypted ;then
		trap 'sudo rm -f /tmp/dnf-luks.key' EXIT
		sudo install -m 600 "{{luks}}" /tmp/dnf-luks.key
		keys+=(--luks "{{host}}" /tmp/dnf-luks.key)
	fi
	if ! $resume ;then
		just _log "Erasing and mounting the disks..." "INSTALL"
		sudo disko --mode destroy,format,mount --yes-wipe-all-disks --root-mountpoint "$root" "$disko"
	fi
	[ -z '{{hash}}' ] || keys+=(--password-hash "{{login}}" '{{hash}}')
	sudo env "PATH=$PATH" WORKDIR="{{workDir}}" bash {{scriptsDir}}/bootstrap-keys.sh "${keys[@]}"

	just _log "Hardware detection..." "INSTALL"
	hw="{{workDir}}/usr/machines/{{host}}/hardware"
	mkdir -p "$hw"
	sudo nixos-generate-config --root "$root" --no-filesystems --show-hardware-config > "$hw/hardware-configuration.nix"
	nixfmt -s "$hw/hardware-configuration.nix"
	just detect-hw "{{host}}" local

	# The installer image has no git identity: a neutral one, unless the
	# project sets its own.
	git=(git)
	git config user.email > /dev/null || git+=(-c user.name="DNF installer" -c user.email="installer@{{host}}")

	# Staged first: the seal and the secrets plan evaluate the flake, which only
	# sees tracked files. `nix` does not exist here: the infra key is read as
	# root, from the target.
	"${git[@]}" add -A
	just _seal "{{host}}"
	"${git[@]}" add -A
	n=$(sudo env "PATH=$PATH" WORKDIR="{{workDir}}" SOPS_AGE_KEY_FILE="$root{{sopsInfraKeyFile}}" 		bash {{scriptsDir}}/generate-secrets.sh)
	case "$n" in skip|0) ;; *) just _log "$n secret(s) generated." "SOPS" ;; esac
	sudo chown -R "$(id -u):$(id -g)" "{{secretsDir}}"
	"${git[@]}" add -A
	"${git[@]}" diff --cached --quiet || "${git[@]}" commit -q -m "chore(install): admin host {{host}}"

	# Unreachable cache: Nix warns and falls back on cache.nixos.org.
	nixOpts=()
	if [ -n '{{cache}}' ] ;then
		nixOpts+=(--option extra-substituters '{{cache}}')
		[ -z '{{cacheKey}}' ] || nixOpts+=(--option extra-trusted-public-keys '{{cacheKey}}')
	fi
	just _log "Installing {{host}}..." "INSTALL"

	# nixos-install downloads over the network: a dropped link stops it half-way.
	# The store under /mnt keeps what was copied, so a retry resumes.
	attempt=0
	while true ;do
		attempt=$((attempt + 1))
		rc=0

		# Ctrl-C makes nix exit 1, like a dropped link, and sudo's `use_pty` keeps
		# the signal from this shell: the inner bash turns it into 130.
		sudo bash -c 'trap "exit 130" INT; "$@"' nixos-install \
			nixos-install --flake "{{workDir}}#{{host}}" --root "$root" --no-root-password --no-channel-copy "${nixOpts[@]}" || rc=$?
		[ "$rc" -eq 0 ] && break
		[ "$rc" -ne 130 ] || { just _err "nixos-install interrupted."; exit 130; }
		if [ "$attempt" -lt 3 ] ;then
			just _warn "nixos-install failed (attempt $attempt/3), retrying..."
			continue
		fi

		# Beyond 3 failures, only an operator at a terminal may go on.
		if [ ! -t 0 ] ;then
			just _err "nixos-install failed after $attempt attempts (exit $rc)."
			exit "$rc"
		fi
		read -r -p "Retry? [y/N] " ans
		[[ "$ans" =~ ^[yY]$ ]] || { just _err "nixos-install failed (exit $rc)."; exit "$rc"; }
	done

	# `dnf/` links a framework tree of this live system's store: copied too, or
	# every recipe of the new system would point at nothing.
	just _log "Copying the project to /etc/nixos of {{host}}..." "INSTALL"
	sudo mkdir -p "$root/etc/nixos"
	sudo cp -a "{{workDir}}/." "$root/etc/nixos/"
	sudo {{nix}} copy --no-check-sigs --to "$root" "$(readlink -f "{{workDir}}/dnf")"

	# The GC root of `nix run .#init` is in the store of the installer: the
	# same indirect one in the new system, on its /etc/nixos/dnf.
	sudo mkdir -p "$root/nix/var/nix/gcroots/auto"
	sudo ln -sfn /etc/nixos/dnf "$root/nix/var/nix/gcroots/auto/dnf-etc-nixos"
	sudo chown -R "$uid:100" "$root/etc/nixos"
	just _log "{{host}} installed: back up its keys (just backup-admin), then reboot." "INSTALL"

# Without it, a lost or broken admin host loses every secret of the network:
# the `nix` deploy key, the admin and infra age keys and the project, in one
# age file on the stick (`dnf/just/scripts/backup-admin.sh`). Nothing erased.
#
# `device`: a partition of the stick, `/dev/disk/by-label/<label>` for instance.
# `passphrase`: a file holding it; empty, age asks for it.
# `root`: the system holding the keys, `/mnt` from the installer.
#
# Back up the admin keys and the project on a USB stick
[group('install')]
backup-admin device passphrase='' root='/':
	@sudo env "PATH=$PATH" WORKDIR="{{workDir}}" bash {{scriptsDir}}/backup-admin.sh write "{{device}}" "{{passphrase}}" "{{root}}"

# Reads the backup of `just backup-admin` back, same arguments, and compares it
# with the keys and the last commit of the project.
#
# Check the backup of the admin keys on a USB stick
[group('install')]
backup-check device passphrase='' root='/':
	@sudo env "PATH=$PATH" WORKDIR="{{workDir}}" bash {{scriptsDir}}/backup-admin.sh check "{{device}}" "{{passphrase}}" "{{root}}"

# Read the cards, disks and MAC of a machine so it can be declared before being
# installed.
#
# `target` is usually the dynamic lease the installer picked up: a host with no
# `mac:` yet has no reservation, so it cannot be reached by name. Declare the
# address it prints, give the host a fixed `zone: "<zone>:<x.y>"` outside the
# DHCP pool, then `just apply <gateway>` — from there the installer and the
# installed system land on the very same address.
#
# Show cards, disks and the mac address of a host (to declare it in etc/config.yaml)
[group('install')]
host-info host target='auto':
	#!/usr/bin/env bash
	set -euo pipefail
	t=$(just _resolve "{{host}}" "{{target}}")

	# `nixos` on purpose: the very machine whose MAC is still unknown is the one
	# running the DNF installer image, where the account is `nixos`, not `nix`.
	info=""
	for u in nix nixos ;do

		# Generic installer: nothing gets in before the pairing code.
		[ "$u" != "nixos" ] || just _pair "$t" nixos >/dev/null

		# `BatchMode` (in `_probe`): that installer also offers
		# keyboard-interactive, and would ask for the password of `nix@`.
		info=$(just _probe "$t" "$u" 2>/dev/null || true)
		[ -z "$info" ] || break
	done
	[ -n "$info" ] || just _fail "Could not probe $t (tried nix@ and nixos@)."

	# `_log` pastes its message into shell source: a remote string reaches it
	# only once checked (`virt` a plain word, MAC below).
	just _log "System: $(jq -r '"\(if .uefi then "UEFI" else "BIOS" end), virt \(.virt | if test("^[A-Za-z0-9_-]+$") then . else "?" end), \(.ram_bytes / 1073741824 * 10 | round / 10) GiB RAM"' <<<"$info")"
	echo
	echo "Network cards (wan.interface, lan.interfaces):"
	jq -r '["NAME","MAC","LINK","IPV4","NOTE"],
		(.nics[] | [.name, .mac, (if .link then "up" else "down" end),
			(.ipv4 | if length > 0 then join(",") else "-" end),
			([(if .wifi then "wifi" else empty end), (if .route then "default route (WAN)" else empty end)]
				| if length > 0 then join(", ") else "-" end)]) | @tsv' <<<"$info" \
		| column -t -s $'\t' | sed 's/^/  /'
	echo
	echo "Disks (disko.devices):"
	jq -r '.disks[] | [.path, .size_bytes, (if .model == "" then "-" else .model end), (if .by_id == null then "no by-id link" else .name end)] | @tsv' <<<"$info" \
		| while IFS=$'\t' read -r path size model note ;do
			printf '  %s\n      %s  %s  [%s]\n' "$path" "$(numfmt --to=iec "$size")" "$model" "$note"
		done
	[ "$(jq '.disks | length' <<<"$info")" -gt 0 ] || echo "  none found"
	echo

	MAC_ADDR=$(jq -r '[.nics[] | select(.route)][0].mac // empty' <<<"$info")
	if [ -z "$MAC_ADDR" ] ;then

		# No default route (or behind a bond, VLAN, tunnel): best guess.
		MAC_ADDR=$(jq -r '[.nics[] | select(.link and (.wifi | not))][0].mac // empty' <<<"$info")
		[ -n "$MAC_ADDR" ] || just _fail "No network card with a link on $t."
		just _warn "No card holds the default route: first wired card with a link taken, check it."
	fi

	# The card holding the default route is the one the machine is reached by,
	# and the future WAN of a gateway: its MAC is the one to declare.
	[[ "$MAC_ADDR" =~ ^[0-9a-f]{2}(:[0-9a-f]{2}){5}$ ]] || just _fail "Malformed MAC address read from $t."
	just _log "Mac address (to register in etc/config.yaml): {{GREEN}}$MAC_ADDR{{NORMAL}}"

# One address for the whole run: `_target` gives the host name when it is
# installed at home, and the address its host zone reserves for it otherwise.
# The reservation is a DHCP one, keyed on the MAC, so the installer and the
# installed system land on the very same address — nothing to type, nothing to
# guess. Requires the local gateway to be up to date (`just apply <gateway>`)
# when the host has just been declared in etc/config.yaml.
#
# `port`: ssh port forwarded to the machine (box NAT, source port not 22).
#
# New host: full installation (install, configure, apply)
[group('install')]
full-install host user='nixos' ip='auto' port='22':
	#!/usr/bin/env bash
	set -euo pipefail

	# Each recipe below is one step of this chain: no "next, run X" hint.
	export DNF_FULL_INSTALL=1
	target=$(just _resolve "{{host}}" "{{ip}}")
	if [ "$target" != "{{host}}" ] ;then
		just _log "{{host}} sits outside its own zone, reachable at $target." "INSTALL"
	fi

	# A fresh gateway with no SSH on its WAN answers only on its LAN (D8): said
	# before the format prompt, so the cable is at hand. Empty: the usual path.
	rewire=$(just _rewire-lan "{{host}}" "$target")
	if [ -n "$rewire" ] ;then
		just _warn "{{host}} will answer SSH only on its LAN ($rewire) once installed, not on this network."
		just _warn "After its reboot, plug THIS machine into a LAN port of {{host}}: get the cable ready now."
	fi
	just install {{host}} {{user}} "$target" install "{{port}}"
	just _log "Waiting for reboot..."

	# nixos-anywhere returns while the installer still answers on ssh: watch the
	# machine go down before waiting for it to come back, or `configure` would
	# talk to a system about to vanish. Non-fatal — a fast reboot can be over
	# before the first poll.
	just _wait-ssh "$target" down 180 "{{port}}" || true

	# An encrypted host comes back into its initrd, not into its system: it now
	# listens on 2222 from the very first boot (the install staged the initrd
	# key), so the passphrase can be answered from here. No-op otherwise.
	just unlock "{{host}}" "$target"

	# NOT "$target": the installer and the installed system do not always land
	# on the same address. Take whichever one actually answers and carry it
	# through the rest of the chain.
	if [ -z "$rewire" ] ;then
		answer=$(just _wait-any "{{host}}" "$target" "{{port}}")
	else

		# Unlocked from the box side above: an initrd has no firewall. Port 22
		# only: closed on the WAN, so the box address cannot win.
		just _warn "Now unplug this machine from the box and plug it into a LAN port of {{host}}."
		just _info "Nothing to press: the install goes on once $rewire answers (30 min max)." "INSTALL"
		answer=$(just _wait-any "{{host}}" "$rewire" 22 1800) \
			|| just _fail "Once this machine sits behind {{host}}: 'just configure {{host}} $rewire', then 'just apply {{host}}'."
	fi
	read -r target port <<<"$answer"
	just _log "{{host}} is back at $target." "INSTALL"
	just configure {{host}} "$target" "$port"
	just _log "Committing what configure changed..." "GIT"

	# A commit of its own: HEAD is one of `install`'s, or somebody else's work
	# when `install` had nothing to commit. Only a re-run finding its own
	# commit on top amends it.
	msg="chore(full-install): new host {{host}}"
	git add .
	if git diff --cached --quiet ;then
		git reset
	elif [ "$(git log -1 --format=%s)" = "$msg" ] ;then
		git commit --amend --no-edit --allow-empty && git reset
	else
		git commit -m "$msg" && git reset
	fi
	just apply-verbose {{host}}
	just _log "Cleaning new system..."
	just gc {{host}}
	just _log "Last reboot..."
	sudo -i -u nix colmena exec --config "{{workDir}}/flake.nix" --on "{{host}}" "nohup bash -c 'sleep 1; systemctl reboot' >/dev/null 2>&1 &"

	# Without this an encrypted host ENDS the procedure sitting in its initrd,
	# waiting for a passphrase nobody is there to type — the whole point of a
	# remote install lost on the very last step. No-op on a clear host, and on
	# an encrypted one that came back on 22 on its own.
	just _wait-ssh "$target" down 180 "$port" || true
	just unlock "{{host}}" "$target"

	# A clear host is still booting here: a gateway gives the DNS of what runs
	# next (`apply-local` of `darkone add gateway`) only once it is back.
	just _wait-ssh "$target" up 600 "$port"

	# The redirection was only meant to survive the install: from here the host
	# answers under its own name, at home or wherever it is next plugged in.
	just roaming-clear "{{host}}"
	just _done

# Build DNF iso image. Build from workDir (the consumer flake), whose
# `mkConfigurations` injects the admin pubkey (`usr/secrets/nix.pub`) into the
# ISO — this is what makes it passwordless-installable with `just full-install`.
# A standalone dnf/ checkout has workDir == the framework root, so it falls back
# to the framework's own (keyless) ISO.
#
# Build the DNF ISO image (carries the admin key)
[group('install')]
build-iso arch="x86_64-linux":
	@just _log "Building local DNF ISO image..."
	{{nix}} build {{workDir}}#nixosConfigurations.iso-{{arch}}.config.system.build.isoImage
