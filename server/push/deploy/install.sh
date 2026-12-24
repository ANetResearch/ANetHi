#!/usr/bin/env bash
# install.sh - install, wire up, and roll back anet-push on the hub host (emax). Run as root.
# NOTHING here runs by itself: the lead runs each step after reading its output.
#
#   install.sh check [--hub-db PATH]    read-only: root, systemd, nginx, hub unit, hub.db schema
#   install.sh install BINARY           user, directories, binary (previous kept as .prev), units,
#                                       env file (never overwritten). Starts nothing.
#   install.sh start                    enable + start the tap, then the relay; prints health
#   install.sh nginx                    add the /push/ include to the hub vhost (backup, nginx -t,
#                                       restored on failure); does NOT reload
#   install.sh reload                   nginx -t && systemctl reload nginx
#   install.sh status
#   install.sh rollback [--purge]       stop and remove units, remove the vhost include (restoring
#                                       the backup), reload nginx. Keeps /var/lib/anet-push and the
#                                       user unless --purge. The hub is never touched.
#
# Environment: DRY_RUN=1 prints every mutating command and runs none of them.
#   NGINX_SITE (default /etc/nginx/sites-enabled/hub.agentnetwork.org.cn), NGINX_BIN (nginx),
#   SYSTEMCTL (systemctl), ROOT (prefix for every installed path; tests only).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${ROOT:-}"
DRY_RUN="${DRY_RUN:-}"
SYSTEMCTL="${SYSTEMCTL:-systemctl}"
NGINX_BIN="${NGINX_BIN:-nginx}"
NGINX_SITE="${NGINX_SITE:-/etc/nginx/sites-enabled/hub.agentnetwork.org.cn}"
HUB_DB="${HUB_DB:-/data/projs/anet-hub/data/hub.db}"
PREFIX="$ROOT/opt/anet-push"
ETC="$ROOT/etc/anet-push"
UNITS="$ROOT/etc/systemd/system"
SNIPPET="$ROOT/etc/nginx/snippets/anet-push.conf"
# 备份放在 sites-enabled 之外：nginx 会加载 sites-enabled/ 下的每个文件，备份放在那里会成为第二个同名 server 块。
BACKUP_DIR="$ROOT/var/lib/anet-push-deploy"
INCLUDE_LINE='include snippets/anet-push.conf;'
MARK='# anet-push (install.sh)'
# With ROOT set (tests) nothing touches the real users, groups or ownership.
OWN=(-o root -g anet-push); [ -z "$ROOT" ] || OWN=()

say() { printf '%s\n' "$*"; }
die() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }
run() { if [ -n "$DRY_RUN" ]; then printf '+ %s\n' "$*"; else "$@"; fi; }
need_root() { [ -n "$DRY_RUN" ] || [ -n "$ROOT" ] || [ "$(id -u)" = 0 ] || die "run as root"; }

cmd_check() {
  [ "${1:-}" = "--hub-db" ] && HUB_DB="${2:?path}"
  local ok=1
  [ -n "$ROOT" ] || [ "$(id -u)" = 0 ] || { say "FAIL not root"; ok=0; }
  command -v "$SYSTEMCTL" >/dev/null || { say "FAIL no systemctl"; ok=0; }
  command -v "$NGINX_BIN" >/dev/null || { say "FAIL no nginx"; ok=0; }
  [ -f "$NGINX_SITE" ] || { say "FAIL no vhost at $NGINX_SITE"; ok=0; }
  if [ -f "$NGINX_SITE" ]; then
    grep -q 'server_name hub.agentnetwork.org.cn' "$NGINX_SITE" || { say "FAIL vhost does not name the hub"; ok=0; }
    grep -qE '^[[:space:]]*location / \{' "$NGINX_SITE" || { say "FAIL vhost has no 'location / {' to insert before"; ok=0; }
    grep -q 'location \^~ /push/' "$NGINX_SITE" && say "NOTE vhost already has a /push/ location of its own"
    if grep -qE '^[[:space:]]*access_log[[:space:]]+[^o]' "$NGINX_SITE"; then say "FAIL vhost enables an access log"; ok=0; fi
  fi
  id anet-hub >/dev/null 2>&1 || { say "FAIL no user anet-hub"; ok=0; }
  [ -f "$HUB_DB" ] || { say "FAIL no $HUB_DB"; ok=0; }
  if ss -ltn 2>/dev/null | grep -q '127.0.0.1:8099 '; then say "FAIL 127.0.0.1:8099 is already in use"; ok=0; fi
  [ -x "$PREFIX/bin/anet-push" ] && "$PREFIX/bin/anet-push" check --hub-db "$HUB_DB" || say "NOTE the schema check runs once the binary is installed"
  [ "$ok" = 1 ] && say "check ok" || die "check failed"
}

cmd_install() {
  need_root
  local bin="${1:?path to the anet-push binary}"
  [ -x "$bin" ] || die "$bin is not an executable file"
  "$bin" version >/dev/null || die "$bin does not run"
  "$bin" check --hub-db "$HUB_DB" || die "the hub.db schema is not one this build reads; nothing was installed"
  if [ -z "$ROOT" ]; then
    getent group anet-push >/dev/null 2>&1 || run groupadd --system anet-push
    # the event sink's own group: the hub's user joins this one, never anet-push (admin.sock)
    getent group anet-events >/dev/null 2>&1 || run groupadd --system anet-events
    id anet-push >/dev/null 2>&1 || run useradd --system --gid anet-push --home-dir /nonexistent --no-create-home --shell /usr/sbin/nologin anet-push
  fi
  run install -d -m 0755 "$PREFIX" "$PREFIX/bin"
  run install -d -m 0750 "${OWN[@]}" "$ETC"
  if [ -e "$PREFIX/bin/anet-push" ]; then run cp -p "$PREFIX/bin/anet-push" "$PREFIX/bin/anet-push.prev"; fi
  run install -m 0755 "$bin" "$PREFIX/bin/anet-push.new"
  run mv -f "$PREFIX/bin/anet-push.new" "$PREFIX/bin/anet-push"
  run install -m 0644 "$HERE/anet-push.service" "$HERE/anet-push-tap.service" "$UNITS/"
  run install -d -m 0755 "$ROOT/etc/tmpfiles.d"
  run install -m 0644 "$HERE/anet-push.tmpfiles" "$ROOT/etc/tmpfiles.d/anet-push.conf"
  if [ -z "$ROOT" ]; then run systemd-tmpfiles --create /etc/tmpfiles.d/anet-push.conf; fi
  if [ ! -e "$ETC/anet-push.env" ]; then run install -m 0640 "${OWN[@]}" "$HERE/anet-push.env" "$ETC/anet-push.env"
  else say "kept the existing $ETC/anet-push.env"; fi
  run install -d -m 0755 "$(dirname "$SNIPPET")"
  run install -m 0644 "$HERE/nginx-push.locations" "$SNIPPET"
  run "$SYSTEMCTL" daemon-reload
  say "installed. Next: edit $ETC/anet-push.env (key id), put the key at $ETC/AuthKey.p8 (root:root 0600), then: install.sh start"
}

cmd_start() {
  need_root
  if [ ! -f "$ETC/AuthKey.p8" ] && ! grep -q '^ANET_PUSH_APNS_DRY_RUN=true' "$ETC/anet-push.env" 2>/dev/null; then
    die "no $ETC/AuthKey.p8 and the env file is not in dry-run mode"
  fi
  # LoadCredential needs the file to exist even in dry-run; an empty placeholder is enough there.
  if [ ! -f "$ETC/AuthKey.p8" ]; then run install -m 0600 /dev/null "$ETC/AuthKey.p8"; fi
  run "$SYSTEMCTL" enable --now anet-push-tap.service
  run "$SYSTEMCTL" enable --now anet-push.service
  [ -n "$DRY_RUN" ] && return
  sleep 2
  health; echo
}

# The full health (version, counters, rings) is on the admin socket; the public route answers
# only {"ok":bool}.
health() { curl -fsS --unix-socket "$ROOT/run/anet-push/admin.sock" http://admin/internal/v1/health; }

# Insert the include line before the first "location / {" that follows "listen 443" in the vhost.
insert_include() {
  local site="$1" out="$2"
  awk -v inc="    $INCLUDE_LINE $MARK" '
    /^[[:space:]]*listen[[:space:]]+(\[::\]:)?443/ { in443 = 1 }
    in443 && !done && /^[[:space:]]*location \/ \{/ { print inc; done = 1 }
    { print }
    END { if (!done) exit 3 }
  ' "$site" > "$out"
}

cmd_nginx() {
  need_root
  local site; site="$(readlink -f "$NGINX_SITE")"
  [ -f "$site" ] || die "no vhost at $NGINX_SITE"
  if grep -qF "$MARK" "$site"; then say "the vhost already includes anet-push"; return; fi
  local tmp; tmp="$(mktemp)"
  insert_include "$site" "$tmp" || die "found no 'location / {' after 'listen 443' in $site; edit it by hand"
  if [ -n "$DRY_RUN" ]; then say "+ would change $site:"; diff -u "$site" "$tmp" || true; rm -f "$tmp"; return; fi
  install -d -m 0700 "$BACKUP_DIR"
  local bak="$BACKUP_DIR/$(basename "$site").bak"
  cp -p "$site" "$bak"
  cat "$tmp" > "$site"; rm -f "$tmp"
  if ! "$NGINX_BIN" -t 2>&1; then
    cp -p "$bak" "$site"
    die "nginx -t failed; the vhost was restored"
  fi
  say "vhost changed (backup $bak); nginx NOT reloaded. Next: install.sh reload"
}

cmd_reload() { need_root; run "$NGINX_BIN" -t; run "$SYSTEMCTL" reload nginx; }

cmd_status() {
  "$SYSTEMCTL" --no-pager status anet-push-tap.service anet-push.service 2>&1 | sed -n '1,14p' || true
  health 2>&1 || true; echo
  curl -fsS http://127.0.0.1:8099/push/healthz 2>&1 || true; echo
}

cmd_rollback() {
  need_root
  local purge="${1:-}"
  run "$SYSTEMCTL" disable --now anet-push.service anet-push-tap.service || true
  local site; site="$(readlink -f "$NGINX_SITE")"
  if [ -f "$site" ] && grep -qF "$MARK" "$site"; then
    if [ -n "$DRY_RUN" ]; then say "+ would remove the include line from $site"
    else
      grep -vF "$MARK" "$site" > "$site.tmp" && cat "$site.tmp" > "$site" && rm -f "$site.tmp"
      "$NGINX_BIN" -t 2>&1 || { local bak="$BACKUP_DIR/$(basename "$site").bak"; [ -f "$bak" ] && cat "$bak" > "$site"; die "nginx -t failed after removing the include; restored the backup"; }
      "$SYSTEMCTL" reload nginx
    fi
  fi
  run rm -f "$UNITS/anet-push.service" "$UNITS/anet-push-tap.service" "$SNIPPET"
  run "$SYSTEMCTL" daemon-reload
  if [ "$purge" = "--purge" ]; then
    run rm -rf "$PREFIX" "$ETC" "$ROOT/var/lib/anet-push"
    [ -n "$ROOT" ] || { run userdel anet-push || true; run groupdel anet-push || true; }
  else
    say "kept $PREFIX, $ETC, $ROOT/var/lib/anet-push and the anet-push user (use --purge to remove)"
  fi
  say "rolled back. The hub was not touched."
}

case "${1:-}" in
  check) shift; cmd_check "$@" ;;
  install) shift; cmd_install "$@" ;;
  start) cmd_start ;;
  nginx) cmd_nginx ;;
  reload) cmd_reload ;;
  status) cmd_status ;;
  rollback) shift; cmd_rollback "$@" ;;
  *) sed -n '2,/^set -euo/p' "$0" | sed 's/^# \{0,1\}//' | head -28; exit 2 ;;
esac
