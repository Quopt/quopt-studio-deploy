#!/bin/sh
# Copyright (C) 2026 Quopt IT Services B.V. SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Quopt-Commercial. Dual licensed: AGPL-3.0 or a commercial licence, see LICENSING.md.
#
# Quopt Studio server install in one line (DEPLOY.md). As the user that will run it
# (in the docker group, with sudo for one mkdir):
#
#   curl -fsSL https://raw.githubusercontent.com/Quopt/quopt-studio-deploy/main/install.sh | sh
#
# First it asks the questions of your site (DEPLOY.md lists them): its host name, who runs it
# and the details visitors see in the footer and in Help. Nothing is filled in for you; the
# examples are Quopt's own site. Unattended: set them in the environment (QS_DOMAIN=...,
# OPERATOR=..., see DEPLOY.md) and QS_YES=1.
#
# It makes the install folder, clones the deploy repository and runs scripts/server.sh, which clones the rest, fetches
# and checks the weights, builds the image and starts the container on 127.0.0.1 (8080 for HTTP, 8443 for HTTPS).
# It changes nothing outside the install folder: HAProxy and the firewall stay yours; at
# the end it prints what to paste into HAProxy.
#
#   QS_DIR    the install folder (default /data/quopt-studio)
set -eu
QS_DIR="${QS_DIR:-/data/quopt-studio}"
QS_GIT="https://github.com/Quopt"
say() { printf '\n== %s\n' "$*"; }
die() { printf '\ninstall.sh: %s\n' "$*" >&2; exit 1; }

say "Checking this server"
miss=""
for t in git python3 sha256sum curl; do command -v "$t" >/dev/null || miss="$miss $t"; done
[ -z "$miss" ] || die "missing:$miss (Ubuntu/Debian: sudo apt install$miss)"
command -v docker >/dev/null || die "Docker is not installed: https://docs.docker.com/engine/install/"
docker compose version >/dev/null 2>&1 || die "docker compose (the plugin) is missing, or $(id -un) is not in the docker group (sudo usermod -aG docker $(id -un), then log in again)"
docker info >/dev/null 2>&1 || die "$(id -un) cannot use Docker: add it to the docker group (sudo usermod -aG docker $(id -un)) and log in again"
echo "  git, python3, sha256sum, curl and docker compose: ok"

# ---- the questions ---------------------------------------------------------------------
ENVF="$QS_DIR/deployments/.env"
TTY=/dev/tty
if [ "${QS_YES:-0}" = 1 ] || ! { : < "$TTY"; } 2>/dev/null; then TTY=""; fi
old() { if [ -f "$ENVF" ]; then sed -n "s/^$1=//p" "$ENVF" | tail -1 | sed -e "s/^'//" -e "s/'\$//"; fi; }
# ask VAR "question" "example" required
ask() {
  eval "cur=\${$1:-}"
  [ -n "$cur" ] || cur=$(old "$1")
  if [ -n "$TTY" ]; then
    printf '\n%s\n' "$2"
    [ -n "$3" ] && printf '  (example: %s)\n' "$3"
    while :; do
      if [ -n "$cur" ]; then printf '  [%s]: ' "$cur"; else printf '  %s: ' "$([ "$4" = 1 ] && echo "required" || echo "Enter to leave empty")"; fi
      IFS= read -r ans < "$TTY" || ans=""
      [ -n "$ans" ] || ans="$cur"
      case "$ans" in *"'"*) echo "  no ' please"; continue ;; esac
      if [ "$4" = 1 ] && [ -z "$ans" ]; then echo "  this one is needed"; continue; fi
      break
    done
  else
    ans="$cur"
    [ "$4" = 1 ] && [ -z "$ans" ] && die "$1 is needed: set it in the environment (no terminal to ask on)"
  fi
  eval "$1=\$ans"
}

say "Your site (Enter keeps what is in [brackets]; the examples are only examples)"
ask QS_DOMAIN "Host name of the site, as HAProxy will serve it" "studio.quopt.com" 1
QS_PORT=${QS_PORT:-$(old QS_PORT)}; QS_PORT=${QS_PORT:-8080}
ask QS_PORT "Port on 127.0.0.1 for HTTP (HAProxy sends port 80 of the host name there)" "" 1
QS_TLS_PORT=${QS_TLS_PORT:-$(old QS_TLS_PORT)}; QS_TLS_PORT=${QS_TLS_PORT:-8443}
ask QS_TLS_PORT "Port on 127.0.0.1 for HTTPS (HAProxy passes port 443 of the host name there)" "" 1
ask OPERATOR "Who runs this site: the organisation or person that the privacy statement, terms and imprint name" "Quopt IT Services B.V." 1
ask SUPPORT_EMAIL "Contact e-mail address for visitors (also for the Let's Encrypt account)" "support@quopt.com" 1
ask COMPANY_ADDRESS "Address of the operator (a city is enough)" "The Hague, the Netherlands" 0
ask KVK "Company registration number (Chamber of Commerce)" "12345678" 0
ask VAT "VAT number" "NL123456789B01" 0
ask OPERATOR_URL "Website of the operator (linked in the footer)" "https://www.quopt.com" 0
ask TERMS_URL "Terms of use of your site, a link (empty: the app's own terms page)" "https://www.quopt.com/terms/" 0
ask SOURCE_URL "Where visitors find the source code (empty: the Quopt Studio project; give your own if you changed the code, AGPL)" "https://github.com/Quopt/quopt-studio" 0
ask WEB_SEARCH "Your own search engine for the assistant: an https URL with {q} (empty: only the built-in reference sources, such as Wikipedia)" "https://search.example.org/search?q={q}&format=json" 0
QS_MODELS=${QS_MODELS:-$(old QS_MODELS)}; QS_MODELS=${QS_MODELS:-xs-s}
ask QS_MODELS "Language models to fetch: xs-s (3.4 GB) or all (also M and L, 13 GB)" "" 1
case "${QS_MODELS:-xs-s}" in all) QS_FETCH="${QS_FETCH:---with-8b --with-l}" ;; xl|XL) echo "  Note: assistant size XL no longer exists; QS_MODELS is set to xs-s (all: also M and L)."; QS_MODELS=xs-s ;; *) QS_MODELS=xs-s ;; esac
for v in OPERATOR_URL TERMS_URL SOURCE_URL WEB_SEARCH; do
  eval "val=\${$v:-}"
  case "$val" in ""|https://*|http://*) ;; *) die "$v must start with https:// (or http://): $val" ;; esac
done

say "Summary"
for v in QS_DOMAIN QS_PORT QS_TLS_PORT OPERATOR SUPPORT_EMAIL COMPANY_ADDRESS KVK VAT OPERATOR_URL TERMS_URL SOURCE_URL WEB_SEARCH QS_MODELS; do
  eval "printf '  %-16s %s\\n' \"$v\" \"\${$v:-(empty)}\""
done
if [ -n "$TTY" ]; then
  printf '\nInstall with these settings? [Y/n] '; IFS= read -r ok < "$TTY" || ok=""
  case "$ok" in n*|N*) die "stopped; nothing was changed" ;; esac
fi

say "The install folder $QS_DIR"
if [ ! -d "$QS_DIR" ]; then
  mkdir -p "$QS_DIR" 2>/dev/null || { echo "  making it with sudo"; sudo mkdir -p "$QS_DIR" && sudo chown "$(id -u):$(id -g)" "$QS_DIR"; } || die "cannot make $QS_DIR"
fi
[ -w "$QS_DIR" ] || die "$QS_DIR is not writable for $(id -un) (sudo chown $(id -un): $QS_DIR)"
echo "  $QS_DIR: ok"

say "The deploy repository"
if [ -d "$QS_DIR/deployments/.git" ]; then
  git -C "$QS_DIR/deployments" pull --ff-only -q || die "git pull failed in $QS_DIR/deployments"
else
  git clone -q "$QS_GIT/quopt-studio-deploy.git" "$QS_DIR/deployments" \
    || die "cannot clone $QS_GIT/quopt-studio-deploy"
fi
echo "  $(git -C "$QS_DIR/deployments" log -1 --format='%h %cs %s' | cut -c1-70)"

# The answers, for docker compose and later runs (single quotes: taken literally).
{
  echo "# Written by install.sh $(date -u +%Y-%m-%dT%H:%MZ); run it again, or edit this file and run scripts/server.sh."
  for v in QS_DOMAIN QS_PORT QS_TLS_PORT OPERATOR SUPPORT_EMAIL COMPANY_ADDRESS KVK VAT OPERATOR_URL TERMS_URL SOURCE_URL WEB_SEARCH QS_MODELS; do
    eval "printf \"%s='%s'\\n\" \"$v\" \"\${$v:-}\""
  done
} > "$ENVF"
echo "  settings saved in $ENVF"

# Everything else: the other repositories, the weights, the build and the start.
QS_DIR="$QS_DIR" QS_FETCH="${QS_FETCH:-}" sh "$QS_DIR/deployments/scripts/server.sh" up
QS_DIR="$QS_DIR" sh "$QS_DIR/deployments/scripts/server.sh" haproxy
