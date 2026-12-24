#!/bin/sh
# Copyright (C) 2026 Quopt IT Services B.V. SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Quopt-Commercial. Dual licensed: AGPL-3.0 or a commercial licence, see LICENSING.md.
#
# Install, update and start Quopt Studio on a server in one go (DEPLOY.md):
# pulls the three public repositories (this one, the app and the examples), fetches what
# the app loads (Pyodide, WebLLM, the compiled model code and the XS and S weights), stages
# the site, builds the image and starts the container behind HAProxy. Run it again to update.
#
#   scripts/server.sh                 install or update, build and start
#   scripts/server.sh status          is it running and healthy
#   scripts/server.sh logs            follow the container's log
#   scripts/server.sh stop            stop the container (the files stay)
#   scripts/server.sh haproxy         print what to paste into HAProxy, with this install's port
#
#   QS_DIR         the install folder (default /data/quopt-studio)
#   QS_FETCH       extra options for app/tools/fetch_vendor.py, e.g. "--with-8b --with-l" for M and L
#   QS_NO_FETCH=1  skip fetch_vendor.py (nothing new to download)
#
# The weights are checked against the SHA-256 that Hugging Face publishes, after every
# download (fetch_vendor.py) and at every start (sha256sum -c vendor/models.sha256).
#
# Needs git, python3 (standard library only), sha256sum and docker with the compose plugin.
#
# The install folder:
#   deployments/  this repository        app/     github.com/Quopt/quopt-studio
#   models/       quopt-studio-examples  vendor/  what fetch_vendor.py downloads
set -eu
QS_DIR="${QS_DIR:-/data/quopt-studio}"
QS_GIT="https://github.com/Quopt"
DEP="$QS_DIR/deployments"
setting() { sed -n "s/^$1=//p" "$DEP/.env" 2>/dev/null | tail -1 | sed -e "s/^'//" -e "s/'\$//"; }
say() { printf '\n== %s\n' "$*"; }
die() { printf 'server.sh: %s\n' "$*" >&2; exit 1; }

case "${1:-up}" in
  status) cd "$DEP" && docker compose ps && p=$(setting QS_PORT) && curl -fsS --max-time 5 "http://127.0.0.1:${p:-8080}/health.txt"; exit ;;
  logs) cd "$DEP" && exec docker compose logs -f --tail 100 ;;
  stop) cd "$DEP" && exec docker compose down ;;
  haproxy)
    port=$(setting QS_PORT); port=${port:-8080}; tport=$(setting QS_TLS_PORT); tport=${tport:-8443}
    dom=$(setting QS_DOMAIN); [ -n "$dom" ] || die "no QS_DOMAIN in $DEP/.env: run install.sh, or set it there"
    fill() { sed -e "s/studio\.example\.org/$dom/g" -e "s/127\.0\.0\.1:8080/127.0.0.1:$port/" -e "s/127\.0\.0\.1:8443/127.0.0.1:$tport/"; }
    cat <<HAP

== HAProxy: the one step this script leaves to you (DEPLOY.md, step 4)
HAProxy passes https://$dom on unopened (SNI) to 127.0.0.1:$tport; the container holds
its own certificate. Port 80 for $dom goes to 127.0.0.1:$port, for Let's Encrypt's check.
$dom must point at this server (DNS).

1. In /etc/haproxy/haproxy.cfg, in your frontend on port 80 (mode http):

$(sed -n '/^# PART 1:/,/^# PART 2/p' "$DEP/haproxy/studio.cfg" | grep '^    [a-z]' | fill)

2. In your frontend on port 443 (mode tcp, the req_ssl_sni lines):

$(sed -n '/^# PART 2:/,/^# PART 3/p' "$DEP/haproxy/studio.cfg" | grep '^    [a-z]' | fill)

3. At the end of the file, two new backends:

$(sed -n '/^backend quopt_studio_http/,$p' "$DEP/haproxy/studio.cfg" | fill)

4. Check and reload:   sudo haproxy -c -f /etc/haproxy/haproxy.cfg && sudo systemctl reload haproxy
   If this server's firewall drops what it does not allow (iptables INPUT policy DROP), let
   HAProxy reach the two ports on 127.0.0.1 too, and keep the rules as you keep the others:
   sudo iptables -A INPUT -s 127.0.0.1 -p tcp --dport $port -j ACCEPT
   sudo iptables -A INPUT -s 127.0.0.1 -p tcp --dport $tport -j ACCEPT
5. The certificate:    the container tries every 15 minutes; to try now: docker restart quopt-studio
                       and follow it with: $DEP/scripts/server.sh logs
6. Test:               curl -sI https://$dom/health.txt   (200 and a strict-transport-security line)
HAP
    exit ;;
  up) ;;
  *) die "unknown command '$1' (up, status, logs, stop or haproxy)" ;;
esac

for t in git python3 sha256sum curl docker; do command -v "$t" >/dev/null || die "$t is not installed"; done
docker compose version >/dev/null 2>&1 || die "docker compose (the plugin) is not installed"

# clone or update one repository: folder, repository name
repo() {
  if [ -d "$1/.git" ]; then
    git -C "$1" pull --ff-only -q || die "git pull failed in $1 (local changes? see git -C $1 status)"
  else
    git clone -q "$QS_GIT/$2.git" "$1" || die "cannot clone $QS_GIT/$2"
  fi
  printf '  %-12s %s\n' "$2" "$(git -C "$1" log -1 --format='%h %cs %s' | cut -c1-70)"
}

say "Repositories in $QS_DIR"
mkdir -p "$QS_DIR" 2>/dev/null || die "cannot make $QS_DIR (make it once with sudo and give it to $(id -un))"
# The deploy repository first: when it brings a new version of this script, run that one.
before=$(git -C "$DEP" rev-parse HEAD 2>/dev/null || echo none)
repo "$DEP" quopt-studio-deploy
if [ "$before" != "$(git -C "$DEP" rev-parse HEAD)" ] && [ -z "${QS_REEXEC:-}" ]; then
  QS_REEXEC=1 exec sh "$DEP/scripts/server.sh" up
fi
repo "$QS_DIR/app" quopt-studio
repo "$QS_DIR/models" quopt-studio-examples

cd "$QS_DIR"
if [ "${QS_NO_FETCH:-0}" != 1 ]; then
  say "What the app loads (skips what is already complete)"
  # Assistant size XL was removed from the app (2026-12-24): an old setting for it is ignored.
  case " ${QS_FETCH:-} $(setting QS_MODELS) " in *" --with-xl "*|*" xl "*|*" XL "*) echo "  Note: assistant size XL no longer exists; the setting for it is ignored." ;; esac
  QS_FETCH=$(printf '%s' " ${QS_FETCH:-} " | sed -e 's/ --with-xl / /g' -e 's/^ *//' -e 's/ *$//')
  # shellcheck disable=SC2086
  [ -n "$QS_FETCH" ] || { [ "$(setting QS_MODELS)" = all ] && QS_FETCH="--with-8b --with-l"; }
  python3 app/tools/fetch_vendor.py ${QS_FETCH:-}
fi

say "Checking the weights against their published SHA-256"
# deployments/weights.sha256 is in git: the hashes of every size (also XL, which the app no longer has) as published when
# the weights were chosen. Every weight file here must be in it with the same SHA-256, so a
# file that changed (on disk, or upstream since) stops the start.
have=$(cd vendor 2>/dev/null && find models -type f ! -name '*.part' | sort)
n=$(printf '%s' "$have" | grep -c . || true)
if [ "$n" -gt 0 ]; then
  extra=$(printf '%s\n' "$have" | awk 'NR == FNR { h[$2] = 1; next } $0 != "" && !($0 in h)' "$DEP/weights.sha256" -)
  [ -z "$extra" ] || die "not in deployments/weights.sha256 (a model that was not chosen?): $(echo $extra | cut -c1-300)"
  printf '%s\n' "$have" | awk 'NR == FNR { w[$0] = 1; next } ($2 in w)' - "$DEP/weights.sha256" | (cd vendor && sha256sum -c --quiet -) \
    || die "weight files differ from deployments/weights.sha256 (above): delete them and run again"
fi
echo "  $n weight files ok"

say "Staging the site"
python3 "$DEP/scripts/stage_site.py" --root "$QS_DIR"

cd "$DEP"
[ -f .env ] || { cp env.example .env; echo "  Made $DEP/.env from env.example: check it."; }
say "Building and starting"
port=$(setting QS_PORT); port=${port:-8080}; tport=$(setting QS_TLS_PORT); tport=${tport:-8443}
# The ports must be free for this container: another program on one of them gets HAProxy's
# requests instead (Let's Encrypt then sees its 404, visitors its pages).
docker compose stop >/dev/null 2>&1 || true
for p in "$port" "$tport"; do
  if command -v ss >/dev/null && ss -ltnH "sport = :$p" | grep -q .; then
    ss -ltnp "sport = :$p" 2>/dev/null | sed 's/^/  /'
    die "port $p is already used by another program (above; sudo ss -ltnp shows its name). Run install.sh again and choose a free port, e.g. 1$p"
  fi
done
docker compose up -d --build --remove-orphans
for i in $(seq 1 60); do
  if curl -fs --max-time 3 "http://127.0.0.1:$port/health.txt" >/dev/null 2>&1; then
    say "Quopt Studio runs on 127.0.0.1:$port (HAProxy step: scripts/server.sh haproxy)"
    docker image prune -f >/dev/null 2>&1 || true
    exit 0
  fi
  sleep 1
done
docker compose logs --tail 40
die "the container does not answer on 127.0.0.1:$port/health.txt within a minute. If docker exec quopt-studio wget -qO- http://127.0.0.1/health.txt says ok, a firewall on this server blocks 127.0.0.1:$port (an INPUT policy of DROP): allow it, see DEPLOY.md step 4"
