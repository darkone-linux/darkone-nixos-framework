# Service test: a restic `system` backup restored, database dump included.
#
# Coverage:
#   - the `system` job of a local target runs and creates its repository
#   - a file of `/` comes back from the snapshot
#   - the Postgres dump is pulled by the job (`wants` + `after`): a row
#     written just before the backup is in the restored `all.sql.gz`
#   - the dump has no timer of its own (it would race the snapshot)
#   - one dump a night, by the job of the earliest timer (a host override,
#     not the target order): a later `system` job reuses it
#
# Reuses the forgejo workspace: Postgres without immich, matrix, nextcloud or
# oxicloud, the host that got no dump before `restic.nix` dumped them all.
#
# Boots server1 only; the zone's gateway (gw1) is data-only.

{ pkgs, inputs }:
(import ../../lib/mkNodeTest.nix { inherit pkgs inputs; }) {
  name = "node-server-restic";
  workspace = ../../workspaces/node/configs/server-forgejo;
  host = "server1";

  # Local target: `/mnt` is out of the `system` category, no snapshot of the
  # repository itself.
  testModule = { lib, ... }: {
    darkone.service.restic = {
      enable = true;
      targets = [
        { root = "/mnt/backup/restic"; }
        {
          name = "extra";
          root = "/mnt/backup/restic-extra";
        }
      ];
    };

    # Second target, first timer: as a host file overrides it.
    services.restic.backups.system-extra.timerConfig.OnCalendar = lib.mkForce "00:30";
  };

  testScript = ''
    repo = (
        "RESTIC_REPOSITORY=/mnt/backup/restic/server1/system "
        "RESTIC_PASSWORD_FILE=/run/secrets/restic-password-z1"
    )
    dumped = "systemctl show -p ExecMainStartTimestampMonotonic --value postgresqlBackup.service"

    start_all()
    server1.wait_for_unit("multi-user.target")
    server1.wait_for_unit("postgresql.service")

    # Written right before the backup: only a dump taken by the job sees it.
    server1.succeed(
        "sudo -u postgres psql -c 'CREATE DATABASE probe' && "
        "sudo -u postgres psql probe -c "
        "\"CREATE TABLE t (v text); INSERT INTO t VALUES ('dnf-db-probe')\""
    )
    server1.succeed("echo dnf-file-probe > /root/probe.txt")

    server1.fail("systemctl list-timers --all --no-legend | grep -q postgresqlBackup")

    # Oneshot: `start` returns once backup, check and prune are done.
    server1.succeed("systemctl start restic-backups-system-extra.service")
    first = server1.succeed(dumped).strip()
    assert first != "0", "the earliest system job did not start the dump"

    # A later `system` job reuses tonight's dump: one dump a night.
    server1.succeed("systemctl start restic-backups-system-main.service")
    again = server1.succeed(dumped).strip()
    assert again == first, f"the dump ran twice ({first} -> {again})"

    server1.succeed(f"{repo} restic snapshots --compact | grep -q '^1 snapshots'")
    server1.succeed(
        f"{repo} restic restore latest --target /tmp/restore "
        "--include /root/probe.txt --include /var/backup/postgresql"
    )
    server1.succeed("grep -qx dnf-file-probe /tmp/restore/root/probe.txt")
    server1.succeed(
        "zcat /tmp/restore/var/backup/postgresql/all.sql.gz | grep -q dnf-db-probe"
    )
  '';
}
