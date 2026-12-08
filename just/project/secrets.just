# DNF just — secrets: sops, passwords, YubiKeys, infra key rotation.

# Infra age key rotation, in three explicit, integrity-checked steps:
#   1. just rotate init       generate a new key, keep the old one as a second
#                             recipient, re-encrypt secrets to both.
#   2. just rotate push-keys  push the combined (new+old) key to every hive
#                             host, so each one decrypts whatever its store
#                             holds, in any apply/push order.
#   3. just rotate finalize   once every host carries the new key (verified
#                             first), drop the old one, re-encrypt to the new
#                             key only and push the new-only key everywhere.
#
# The presence of /etc/sops/age/infra.key.old marks a rotation in progress.

# Edit sops secrets
[group('secrets')]
sops:
	#!/usr/bin/env bash
	set -euo pipefail
	just _sops_before_edit
	sudo -i -u nix EDITOR=vim sops {{sopsSecretsFile}} || true
	just _fix_fs_permissions

# `hash`: a ready sha-512 crypt hash (`mkpasswd -m sha-512`), sent by a user
# who sets their password remotely. Single-quote it: it contains `$`.
#
# Update a user password (or record a ready hash)
[group('secrets')]
passwd user hash='':
	#!/usr/bin/env bash
	set -euo pipefail
	[ "${USER:-}" = "nix" ] || exec sudo -u nix just passwd "{{user}}" '{{hash}}'
	if [ ! -f {{sopsSecretsFile}} ] ;then
		just _fail "No secrets sops file found: run 'just configure-admin-host' first."
	fi
	cd {{secretsDir}}
	HASH='{{hash}}'
	if [ -n "$HASH" ] ;then
		[[ $HASH =~ ^\$6\$(rounds=[0-9]+\$)?[./0-9A-Za-z]{1,16}\$[./0-9A-Za-z]{86}$ ]] \
			|| just _fail "Not a sha-512 crypt hash: expected the output of 'mkpasswd -m sha-512'."
	else
		echo -n "New password for {{user}}: "
		IFS= read -rs PASSWORD
		echo
		echo -n "Please confirm: "
		IFS= read -rs PASSWORD_CONFIRM
		echo
		if [ "$PASSWORD" != "$PASSWORD_CONFIRM" ]; then
			just _fail "Error: not corresponding."
		fi

		# `--stdin`: the password stays out of the process list.
		HASH=$(mkpasswd -m sha-512 --stdin <<<"$PASSWORD")
	fi

	# `sops set`, never decrypt-edit-encrypt: an interrupted run would leave the
	# tracked file in clear text. usr/secrets/ is darkone-owned: chowned to nix
	# for the edit, restored after. Explicit key, not the ambient sops one.
	just _sops_before_edit
	export SOPS_AGE_KEY_FILE={{sopsInfraKeyFile}}
	just _log "Updating {{user}} password..." "SOPS"
	sops set {{sopsSecretsFile}} '["user"]["{{user}}"]["password-hash"]' "\"$HASH\""
	just _fix_fs_permissions
	just _log "OK, password updated for {{user}}" "SOPS"
	just _log "Now deploy with 'just apply @user-{{user}}'" "SOPS"

# With the key plugged into this admin host (~3 touches), captures:
#   - the pam_u2f credential -> usr/secrets/yubikeys.json (public, committed):
#     a touch replaces the session password on every host of the user;
#   - a FIDO2 hmac-secret credential -> derived secret in sops: encrypted
#     hosts self-enroll their LUKS headers at next apply (no key needed there).
# Sets a FIDO2 PIN beforehand if the key has none: Kanidm passkeys require
# user verification (PAM and LUKS never request UV, they stay touch-only).
# Ensures the shared `luks-passphrase` sops secret exists (authorizes keyslot
# management on hosts), then prints the Kanidm passkey procedure (WebAuthn is
# an interactive web ceremony by design; Vaultwarden 2FA is self-service).
# `action=revoke` removes the (user, key) everywhere at next apply.
#
# Isolated encrypted hosts never see the fleet salt: one more touch per such
# host, at a salt of its own (value in its own file, admin key).
#
# Re-running is idempotent: the plugged key is identity-checked (silent FIDO2
# assertion against the registered credId). Same key = only the isolated hosts
# it is missing from (a key away today catches up later); different
# key = full replacement, the old credential is pruned fleet-wide at next apply
# (old Kanidm/Vaultwarden passkeys must be removed by hand). Requires exactly
# ONE plugged key: with several, each capture could target a different device.
#
# YubiKey enrollment per (user, key), fleet-wide. Action: enroll,revoke
[group('secrets')]
yubikey user key='main' action='enroll':
	#!/usr/bin/env bash
	set -euo pipefail
	[ "${USER:-}" = "nix" ] || exec sudo -u nix just yubikey "{{user}}" "{{key}}" "{{action}}"
	registry={{secretsDir}}/yubikeys.json
	case "{{key}}" in main|backup) ;; *) just _fail "key must be 'main' or 'backup'" ;; esac
	yq -e '.users."{{user}}"' {{workDir}}/etc/config.yaml >/dev/null 2>&1 \
		|| just _fail "Unknown user '{{user}}' (see etc/config.yaml)."
	[ -f {{sopsSecretsFile}} ] || just _fail "No sops secrets file: run 'just configure-admin-host' first."
	just _sops_before_edit
	export SOPS_AGE_KEY_FILE={{sopsInfraKeyFile}}

	# Revocation is declarative: dropping the registry entry + the sops secret
	# removes the PAM credential and prunes the LUKS keyslots at next apply.
	if [ "{{action}}" = "revoke" ] ;then
		[ -f "$registry" ] || just _fail "No registry ($registry)."

		# Its values at isolated hosts' salts go with it.
		for h in $(yq -r '."{{user}}"."{{key}}".hostSalts // {} | keys | .[]' "$registry") ;do
			[ -f {{secretsDir}}/hosts/"$h".yaml ] || continue
			SOPS_AGE_KEY_FILE={{sopsAdminKeyFile}} sops unset {{secretsDir}}/hosts/"$h".yaml \
				"[\"luks\"][\"$h\"][\"fido2\"][\"{{user}}\"][\"{{key}}\"]" || true
		done
		yq -i -p=json -o=json 'del(."{{user}}"."{{key}}")' "$registry"
		yq -i -p=json -o=json 'del(."{{user}}" | select(length == 0))' "$registry"
		sops unset {{sopsSecretsFile}} '["yubikey"]["{{user}}"]["{{key}}"]' || true
		just _fix_fs_permissions
		just _log "Revoked {{user}}/{{key}}. Commit and 'just apply' to propagate." "YUBIKEY"
		exit 0
	fi
	[ "{{action}}" = "enroll" ] || just _fail "Unknown action '{{action}}' — valid: enroll, revoke"
	domain=$(yq -r '.network.domain' {{workDir}}/etc/config.yaml)
	origin="pam://$domain"

	# FIDO2 tools come from a transient nix shell (nothing to install first)
	# and run as root (direct hidraw access to the key).
	fido() { sudo {{nix}} shell nixpkgs#pam_u2f nixpkgs#libfido2 --command "$@" ; }

	# Exactly one plugged key: with several, pamu2fcfg and fido2-* each pick
	# their own device and can silently capture the wrong key.
	devs=$(fido fido2-token -L | cut -d: -f1)
	[ -n "$devs" ] || just _fail "No FIDO2 key detected: plug the '{{key}}' YubiKey of {{user}}."
	[ "$(printf '%s\n' "$devs" | wc -l)" = 1 ] \
		|| just _fail "Several FIDO2 keys detected: plug only the '{{key}}' YubiKey of {{user}}."
	dev=$devs

	# Physical identity check: a credId only asserts on the key that minted it
	# (up=false: silent, no touch nor PIN). Same key + intact sops secret =
	# idempotent no-op; a key already enrolled under the other name is refused;
	# any other mismatch (new or factory-reset key) = full replacement below.
	assert_ok() {
		printf '%s\n%s\n%s\n' "$(openssl rand -base64 32)" io.systemd.cryptsetup "$1" \
			| fido fido2-assert -G -t up=false "$dev" >/dev/null 2>&1
	}

	# Same credential at each isolated encrypted host's own salt (`hostSalts`).
	# A kept salt recomputes a lost value identically, so only a missing value
	# costs a touch.
	capture_isolated() {
		local credid=$1 hosts h n file path salt secret captured=""
		hosts=$({{nix}} eval --json {{workDir}}#hostSecretsPlans --apply builtins.attrNames | jq -r '.[]') \
			|| just _fail "Cannot list the isolated hosts (nix eval of hostSecretsPlans)."
		for h in $hosts ;do
			n=$({{nix}} eval --json {{workDir}}#nixosConfigurations."$h".config.darkone.system.luks.volumes | jq length)
			[ "$n" -gt 0 ] || continue
			file={{secretsDir}}/hosts/$h.yaml
			[ -f "$file" ] || { just _warn "Isolated $h has no secrets file yet: 'just install $h' seals it, then re-run." ; continue ; }
			[ -f {{sopsAdminKeyFile}} ] || just _fail "No admin age key ({{sopsAdminKeyFile}}): $h's file is sealed for it."
			path="[\"luks\"][\"$h\"][\"fido2\"][\"{{user}}\"][\"{{key}}\"]"
			salt=$(yq -r ".\"{{user}}\".\"{{key}}\".hostSalts.\"$h\" // \"\"" "$registry")
			if [ -n "$salt" ] && SOPS_AGE_KEY_FILE={{sopsAdminKeyFile}} sops -d --extract "$path" "$file" >/dev/null 2>&1 ;then
				continue
			fi
			[ -n "$salt" ] || salt=$(openssl rand -base64 32)
			just _log "LUKS secret of isolated $h (own salt): touch the key..." "YUBIKEY"
			secret=$(printf '%s\n%s\n%s\n%s\n' "$(openssl rand -base64 32)" io.systemd.cryptsetup "$credid" "$salt" \
				| fido fido2-assert -G -h "$dev" | sed -n 5p)
			[ -n "$secret" ] || just _fail "FIDO2 hmac-secret capture failed for $h."

			# Value first: a salt without its value fails the host's build.
			SOPS_AGE_KEY_FILE={{sopsAdminKeyFile}} sops set "$file" "$path" "\"$secret\""
			SALT="$salt" yq -i -p=json -o=json ".\"{{user}}\".\"{{key}}\".hostSalts.\"$h\" = strenv(SALT)" "$registry"
			captured="$captured $h"
		done
		[ -z "$captured" ] || just _log "Captured for isolated$captured: commit usr/secrets, then 'just apply' each." "YUBIKEY"
	}
	if [ -f "$registry" ] ;then
		for kname in main backup ;do
			cred=$(yq -r ".\"{{user}}\".\"$kname\".credId // \"\"" "$registry")
			[ -n "$cred" ] || continue
			if assert_ok "$cred" ;then
				[ "$kname" = "{{key}}" ] \
					|| just _fail "This physical key is already enrolled as {{user}}/$kname."
				if sops -d --extract '["yubikey"]["{{user}}"]["{{key}}"]["luks-secret"]' {{sopsSecretsFile}} >/dev/null 2>&1 ;then
					just _log "This key is already enrolled as {{user}}/{{key}}." "YUBIKEY"
					capture_isolated "$cred"
					just _fix_fs_permissions
					exit 0
				fi
				just _log "Registry entry intact but sops secret missing: re-enrolling." "YUBIKEY"
			elif [ "$kname" = "{{key}}" ] ;then
				just _warn "Different physical key: replacing {{user}}/{{key}} (old credential pruned at next apply; remove old Kanidm/Vaultwarden passkeys by hand)."
			fi
		done
	fi

	# Kanidm passkeys need WebAuthn user verification, which the key satisfies
	# with its FIDO2 PIN: create it if missing. Once set, the captures below
	# prompt for it (CTAP2 requires PIN auth to mint credentials).
	if fido fido2-token -I "$dev" | grep -q noclientPin ;then
		just _log "Kanidm (WebAuthn) requires a FIDO2 PIN and this key has none: set it now." "YUBIKEY"
		fido fido2-token -S "$dev"
	fi

	# Fixed origin/appid: one PAM credential is valid on the whole fleet.
	just _log "PAM credential: touch the key..." "YUBIKEY"
	pamline=$(fido pamu2fcfg -u "{{user}}" -o "$origin" -i "$origin")
	pamcred="${pamline#*:}"
	[ -n "$pamcred" ] || just _fail "pamu2fcfg failed."

	# LUKS: non-discoverable hmac-secret credential bound to the
	# systemd-cryptsetup relying party. The derived secret (HMAC of a fixed
	# salt) is only reproducible with the physical key; it goes to sops and
	# becomes the keyslot passphrase on every encrypted host of the user.
	just _log "LUKS credential: touch the key..." "YUBIKEY"
	cred=$(printf '%s\n%s\n%s\n%s\n' "$(openssl rand -base64 32)" io.systemd.cryptsetup "{{user}}" \
		"$(openssl rand -base64 16)" | fido fido2-cred -M -h "$dev")
	credid=$(printf '%s\n' "$cred" | sed -n 5p)
	salt=$(openssl rand -base64 32)
	just _log "LUKS secret derivation: touch the key..." "YUBIKEY"
	secret=$(printf '%s\n%s\n%s\n%s\n' "$(openssl rand -base64 32)" io.systemd.cryptsetup "$credid" "$salt" \
		| fido fido2-assert -G -h "$dev" | sed -n 5p)
	{ [ -n "$credid" ] && [ -n "$secret" ] ; } || just _fail "FIDO2 hmac-secret capture failed."

	# Shared LUKS install passphrase: asked once (only if missing from sops),
	# hosts use it to authorize new keyslots. Never displayed nor stored in clear.
	if ! sops -d --extract '["luks-passphrase"]' {{sopsSecretsFile}} >/dev/null 2>&1 ;then
		echo -n "LUKS passphrase typed at hosts install (disko): "
		IFS= read -rs LP ; echo
		[ -n "$LP" ] || just _fail "Empty passphrase."

		# JSON value from `jq`: a typed `\` or `"` reaches sops as typed.
		sops set {{sopsSecretsFile}} '["luks-passphrase"]' "$(jq -n --arg v "$LP" '$v')"
	fi
	sops set {{sopsSecretsFile}} '["yubikey"]["{{user}}"]["{{key}}"]["luks-secret"]' "\"$secret\""

	# Public registry consumed by dnf/modules/system/yubikey.nix.
	[ -f "$registry" ] || echo '{}' > "$registry"
	PAM="$pamcred" CID="$credid" SALT="$salt" yq -i -p=json -o=json \
		'."{{user}}"."{{key}}" = {"pam": strenv(PAM), "credId": strenv(CID), "salt": strenv(SALT)}' "$registry"

	# The entry above drops any `hostSalts`: their values were the old credential's.
	capture_isolated "$credid"
	just _fix_fs_permissions
	just _log "Enrolled {{user}}/{{key}}." "YUBIKEY"
	just _log "Now: git add usr/secrets/yubikeys.json && git commit ... && just apply" "YUBIKEY"

	# Kanidm passkey: interactive web ceremony, once for the whole SSO.
	idmhost=$(just _account-info "{{user}}" | jq -r '.idmHost // ""')
	if [ -n "$idmhost" ] && link=$(just _idm-reset-link "$idmhost" "{{user}}") ;then
		just _log "Kanidm reset link for the passkey, valid until $(sed -n 2p <<< "$link"):" "YUBIKEY"
		sed -n 1p <<< "$link"
		just _info "Web ceremony: refuse the password-manager popup (Bitwarden/KeePassXC), the passkey must land on the physical key (FIDO2 PIN + touch)." "YUBIKEY"
	else
		just _warn "No Kanidm reset link: create one later with 'just invite {{user}}'."
	fi
	just _info "Vaultwarden: add the key in the web vault (Settings > Security > Two-step login, WebAuthn)." "YUBIKEY"

# Rotate the infra age key (step: init | push-keys | finalize)
[group('secrets')]
rotate step:
	#!/usr/bin/env bash
	set -euo pipefail
	[ "${USER:-}" = "nix" ] || exec sudo -u nix just rotate "{{step}}"
	case "{{step}}" in
		init)      just _rotate-infra-init ;;
		push-keys) just _rotate-infra-push-keys ;;
		finalize)  just _rotate-infra-finalize ;;
		*) just _fail "Unknown rotate step '{{step}}' — valid: init, push-keys, finalize" ;;
	esac

# Rotation step 1: introduce a new infra key alongside the old one.
_rotate-infra-init:
	#!/usr/bin/env bash
	set -euo pipefail
	just _check_infra_admin
	if [ -f {{sopsInfraOldKeyFile}} ] || [ -f {{sopsInfraCurKeyFile}} ] ;then
		just _err "A rotation is already in progress."
		just _fail "Run 'just rotate push-keys' then 'just rotate finalize' (or remove {{sopsInfraCurKeyFile}} / {{sopsInfraOldKeyFile}} to abort)."
	fi
	if [ ! -s {{sopsAdminKeyFile}} ] ;then
		just _fail "Admin age key not found ({{sopsAdminKeyFile}}). Run 'just configure-admin-host' first."
	fi
	if [ ! -f {{sopsSecretsFile}} ] ;then
		just _fail "Secrets file not found ({{sopsSecretsFile}})."
	fi
	just _log "Generating a new infra key (keeping the old one as recipient)..." "ROTATE"

	# Make sure the key store is writable by the nix deploy user.
	sudo mkdir -p {{sopsInfraTargetDir}}
	sudo chown nix {{sopsInfraTargetDir}}

	# Preserve the current single key as .old, generate the new single key as
	# .cur, then make the operational infra.key the concatenation new+old: any
	# host that receives it decrypts secrets sealed for either identity.
	cp {{sopsInfraKeyFile}} {{sopsInfraOldKeyFile}}
	age-keygen -o {{sopsInfraCurKeyFile}}
	cat {{sopsInfraCurKeyFile}} {{sopsInfraOldKeyFile}} > {{sopsInfraKeyFile}}
	chmod 600 {{sopsInfraCurKeyFile}} {{sopsInfraOldKeyFile}} {{sopsInfraKeyFile}}

	# Re-encrypt secrets to admin + new + old, decrypting with the stable admin
	# key. sops resolves .sops.yaml from the CWD, so run it from the secrets dir
	# (same pattern as passwd), in a subshell to keep the recipe CWD.
	just _regen-sops-yaml
	just _log "Re-encrypting secrets for new + old recipients..." "ROTATE"
	( cd {{secretsDir}} && SOPS_AGE_KEY_FILE={{sopsAdminKeyFile}} sops updatekeys -y {{sopsSecretsFile}} )
	just _fix_fs_permissions
	just _log "Init done. Commit, deploy ('just apply ...'), then 'just rotate push-keys'." "ROTATE"

# Rotation step 2: push the combined key to every hive host.
_rotate-infra-push-keys:
	#!/usr/bin/env bash
	set -euo pipefail
	just _check_infra_admin
	if [ ! -f {{sopsInfraOldKeyFile}} ] ;then
		just _fail "No rotation in progress. Run 'just rotate init' first."
	fi
	self=$(hostname)

	# Fail safe: an empty list means colmena eval failed — never report success
	# (or, in finalize, prune the old key) against zero hosts.
	nodes=$(just _hive-nodes)
	[ -n "$nodes" ] || just _fail "No hive nodes found (colmena eval failed?). Aborting."
	just _log "Pushing combined infra key to all hive hosts..." "ROTATE"
	failed=()
	for node in $nodes ;do

		# The admin host already holds the combined key locally; never scp to
		# self (push-key would chown the key to root and lock the tooling out).
		if [ "$node" = "$self" ] ;then
			just _info "Skipping admin host $node (already up to date)." "ROTATE"
			continue
		fi
		if just push-key "$node" ;then
			just _info "Pushed to $node." "ROTATE"
		else
			just _warn "Push FAILED for $node."
			failed+=("$node")
		fi
	done
	if [ ${#failed[@]} -ne 0 ] ;then
		just _fail "Key not delivered to: ${failed[*]} — fix connectivity and re-run 'just rotate push-keys'."
	fi
	just _log "All hosts have the combined key. After 'just apply' everywhere, run 'just rotate finalize'." "ROTATE"

# Rotation step 3: verify every host carries the new key, then drop the old one.
_rotate-infra-finalize:
	#!/usr/bin/env bash
	set -euo pipefail
	just _check_infra_admin
	if [ ! -f {{sopsInfraOldKeyFile}} ] || [ ! -f {{sopsInfraCurKeyFile}} ] ;then
		just _fail "No rotation in progress (nothing to finalize). Run 'just rotate init' first."
	fi
	if [ ! -s {{sopsAdminKeyFile}} ] ;then
		just _fail "Admin age key not found ({{sopsAdminKeyFile}})."
	fi
	self=$(hostname)
	NEW_PUB=$(age-keygen -y {{sopsInfraCurKeyFile}})

	# Fail safe: empty list => colmena eval failed; never prune against zero hosts.
	nodes=$(just _hive-nodes)
	[ -n "$nodes" ] || just _fail "No hive nodes found (colmena eval failed?). Aborting."

	# Integrity gate: refuse to drop the old key until EVERY hive host that
	# reads it carries the new one (else a host would be left unable to
	# decrypt). Unreachable hosts count as missing.
	just _log "Verifying every host carries the new key..." "ROTATE"
	missing=()
	for node in $nodes ;do
		[ "$node" = "$self" ] && continue

		# Never pushed there (`push-key`): nothing to verify.
		reads=$(just _reads-infra-key "$node")
		if [ "$reads" != true ] ;then
			just _info "$node does not read the infra key, skipped." "ROTATE"
			continue
		fi
		tmp=$(mktemp)
		if ssh -o BatchMode=yes nix@"$node" 'sudo cat {{sopsInfraKeyFile}}' > "$tmp" 2>/dev/null \
			&& age-keygen -y "$tmp" 2>/dev/null | grep -qxF "$NEW_PUB" ;then
			just _info "$node OK." "ROTATE"
		else
			just _warn "$node is missing the new key (or unreachable)."
			missing+=("$node")
		fi
		rm -f "$tmp"
	done
	if [ ${#missing[@]} -ne 0 ] ;then
		just _fail "Cannot finalize — these hosts lack the new key: ${missing[*]}. Run 'just rotate push-keys' (and 'just apply') first."
	fi
	just _log "All hosts verified. Dropping the old key..." "ROTATE"

	# Operational key becomes the new single identity; remove the sidecars.
	mv {{sopsInfraCurKeyFile}} {{sopsInfraKeyFile}}
	rm -f {{sopsInfraOldKeyFile}}
	chmod 600 {{sopsInfraKeyFile}}

	# Re-encrypt secrets to admin + new only (the old key becomes useless).
	# Run sops from the secrets dir (CWD-based .sops.yaml discovery).
	just _regen-sops-yaml
	just _log "Re-encrypting secrets for the new key only..." "ROTATE"
	( cd {{secretsDir}} && SOPS_AGE_KEY_FILE={{sopsAdminKeyFile}} sops updatekeys -y {{sopsSecretsFile}} )
	just _fix_fs_permissions

	# Replace the combined key with the new-only key on every host. Hosts we
	# can't reach keep the combined key, so they keep working until re-pushed.
	just _log "Pushing new-only key to all hive hosts..." "ROTATE"
	failed=()
	for node in $nodes ;do
		[ "$node" = "$self" ] && continue
		if just push-key "$node" ;then :; else failed+=("$node"); fi
	done
	if [ ${#failed[@]} -ne 0 ] ;then
		just _warn "New-only key not pushed to: ${failed[*]} — re-run 'just push-key <host>' for them."
	fi
	just _log "Finalize done. Commit and 'just apply' everywhere to flush the old recipient." "ROTATE"
