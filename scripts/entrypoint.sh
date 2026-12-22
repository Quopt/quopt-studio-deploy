#!/bin/sh
# Copyright (C) 2026 Quopt IT Services B.V. SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Quopt-Commercial. Dual licensed: AGPL-3.0 or a commercial licence, see LICENSING.md.
#
# Start of the Quopt Studio container.
#
#   DOMAIN       the site's host name, for example studio.example.com. Empty: localhost.
#   ACME_EMAIL   e-mail address for the Let's Encrypt account (needed with DOMAIN).
#   TLS_MODE     auto (default): ACME with DOMAIN, else a self-signed certificate;
#                acme, selfsigned, or off (plain HTTP, for behind a TLS proxy).
#   ACME_STAGING 1: use Let's Encrypt's staging server (for trying out).
#   OPERATOR     who runs this site (a hosted site: it is named in Help as the party the
#                privacy statement, terms and imprint speak of, and on the opening page).
#                Empty: Help keeps the app's own facts and the opening page names no operator.
#   SUPPORT_EMAIL, COMPANY_ADDRESS, KVK, VAT, OPERATOR_URL, TERMS_URL, SOURCE_URL
#                the operator's facts (site.json for Help, the footer of the opening page);
#                with OPERATOR set, empty ones say "not filled in yet" in Help.
#   WEB_SEARCH   the installation's own search engine for the assistant's web_search tool:
#                an https URL with {q}, e.g. a SearXNG with format=json (site.json webSearch).
#                Empty: no such tool; the built-in reference sources, such as Wikipedia, work without it.
#
# With ACME the first certificate is fetched at start (HTTP-01 on port 80), kept
# in /etc/lego (a volume, so a restart does not ask again), and checked weekly by
# renew.sh, which reloads nginx after a renewal.
set -eu
Q=/etc/nginx/quopt
# Everything written at start goes to /run/quopt (a tmpfs with docker run --read-only); the
# certificates, Let's Encrypt's and the self-signed one, live in the volume on /etc/lego, so a
# restarted or updated container starts with the certificate it already has.
R=/run/quopt
mkdir -p "$R/conf.d" "$R/app" "$R/acme" "$R/crontabs"
CONF=$R/conf.d/default.conf
DOMAIN="${DOMAIN:-}"
MODE="${TLS_MODE:-auto}"
if [ "$MODE" = auto ]; then
  # A domain: Let's Encrypt. No domain: local mode, plain HTTP on port 80 (owner, 2026-12-20).
  # Open it as http://localhost:<port>: localhost counts as a secure context, so WebGPU
  # and the browser storage of the language model work there without a certificate.
  if [ -n "$DOMAIN" ]; then MODE=acme; else MODE=off; fi
fi

render() { # template, certificate, key
  sed -e "s|__DOMAIN__|${DOMAIN:-_}|g" -e "s|__CERT__|${2:-}|g" -e "s|__KEY__|${3:-}|g" "$Q/$1" > "$CONF"
}

json_str() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'; }
# Only http(s) links reach the page (no javascript: or other schemes).
url_ok() { case "$1" in https://*|http://*) return 0 ;; *) return 1 ;; esac; }
for v in OPERATOR_URL TERMS_URL SOURCE_URL WEB_SEARCH; do
  eval "val=\${$v:-}"
  if [ -n "$val" ] && ! url_ok "$val"; then echo "Quopt Studio: $v is not an http(s) address, left out: $val" >&2; eval "$v="; fi
done
site_json() {
  {
    printf '{\n'
    if [ -n "${OPERATOR:-}" ]; then
      # A hosted site: every fact is the operator's, also an empty one ("not filled in yet").
      printf '  "owner": "%s",\n' "$(json_str "$OPERATOR")"
      printf '  "vat": "%s",\n' "$(json_str "${VAT:-}")"
    fi
    printf '  "support": "%s",\n' "$(json_str "${SUPPORT_EMAIL:-}")"
    printf '  "address": "%s",\n' "$(json_str "${COMPANY_ADDRESS:-}")"
    printf '  "kvk": "%s"' "$(json_str "${KVK:-}")"
    [ -n "${SOURCE_URL:-}" ] && printf ',\n  "source": "%s"' "$(json_str "$SOURCE_URL")"
    [ -n "${WEB_SEARCH:-}" ] && printf ',\n  "webSearch": "%s"' "$(json_str "$WEB_SEARCH")"
    printf '\n}\n'
  } > "$R/app/site.json"
}

# The opening page with the operator in its footer (it is served from /run/quopt, the image
# stays as built). Without OPERATOR the markers stay comments and the page names no operator.
html() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'; }
landing() {
  OP_P="" OP_LINKS=""
  if [ -n "${OPERATOR:-}" ]; then
    name=$(html "$OPERATOR")
    [ -n "${OPERATOR_URL:-}" ] && name="<a href=\"$(html "$OPERATOR_URL")\">$name</a>"
    OP_P="  <p>This site is run by $name"
    [ -n "${COMPANY_ADDRESS:-}" ] && OP_P="$OP_P, $(html "$COMPANY_ADDRESS")"
    [ -n "${KVK:-}" ] && OP_P="$OP_P (company registration $(html "$KVK"))"
    OP_P="$OP_P."
    [ -n "${SUPPORT_EMAIL:-}" ] && OP_P="$OP_P Questions: <a href=\"mailto:$(html "$SUPPORT_EMAIL")\">$(html "$SUPPORT_EMAIL")</a>."
    OP_P="$OP_P</p>"
    [ -n "${TERMS_URL:-}" ] && OP_LINKS="    <a href=\"$(html "$TERMS_URL")\">Terms of use</a>"
    if [ -n "${OPERATOR_URL:-}" ]; then
      host=$(printf '%s' "$OPERATOR_URL" | sed -e 's#^[a-z]*://##' -e 's#^www\.##' -e 's#/.*##')
      OP_LINKS="${OP_LINKS:+$OP_LINKS
}    <a href=\"$(html "$OPERATOR_URL")\">$(html "$host")</a>"
    fi
  fi
  export OP_P OP_LINKS
  awk '{ if (index($0, "<!-- OPERATOR -->")) { if (ENVIRON["OP_P"] != "") print ENVIRON["OP_P"]; else print }
         else if (index($0, "<!-- OPERATOR_LINKS -->")) { if (ENVIRON["OP_LINKS"] != "") print ENVIRON["OP_LINKS"]; else print }
         else print }' /srv/quopt/index.html > "$R/index.html"
}

site_json
landing
: > "$R/hsts.conf"
rm -f "$CONF"

case "$MODE" in
  off)
    render plain.conf.template
    if [ -z "$DOMAIN" ]; then echo "Quopt Studio: local mode, plain HTTP; open http://localhost:<the port you mapped to 80>"; fi
    ;;
  selfsigned)
    dir=/etc/lego/selfsigned
    if [ ! -s "$dir/cert.pem" ]; then
      mkdir -p "$dir"
      openssl req -x509 -newkey rsa:2048 -nodes -days 825 -subj "/CN=${DOMAIN:-localhost}" \
        -addext "subjectAltName=DNS:${DOMAIN:-localhost},DNS:localhost,IP:127.0.0.1" \
        -keyout "$dir/key.pem" -out "$dir/cert.pem" 2>/dev/null
      echo "Quopt Studio: a self-signed certificate for ${DOMAIN:-localhost}; the browser will warn about it."
    fi
    render https.conf.template "$dir/cert.pem" "$dir/key.pem"
    ;;
  acme)
    [ -n "$DOMAIN" ] || { echo "TLS_MODE=acme needs DOMAIN" >&2; exit 64; }
    [ -n "${ACME_EMAIL:-}" ] || { echo "DOMAIN=$DOMAIN needs ACME_EMAIL for the Let's Encrypt account" >&2; exit 64; }
    cert="/etc/lego/certificates/$DOMAIN.crt"
    key="/etc/lego/certificates/$DOMAIN.key"
    had_cert=""
    if [ -s "$cert" ]; then had_cert=1; echo "Quopt Studio: using the certificate for $DOMAIN from the volume on /etc/lego"; fi
    if [ -s "$cert" ]; then
      echo 'add_header Strict-Transport-Security "max-age=63072000; includeSubDomains" always;' > "$R/hsts.conf"
      render https.conf.template "$cert" "$key"
    else
      # No certificate yet: serve only health.txt and the challenge on port 80, and fetch the
      # certificate in the background once nginx runs. It may fail while the proxy in front
      # does not yet send $DOMAIN here: then it tries again every 15 minutes (Let's Encrypt
      # allows 5 failed checks an hour), or at once after "docker restart quopt-studio".
      render acme.conf.template
      (
        sleep 3
        until echo "Quopt Studio: fetching a Let's Encrypt certificate for $DOMAIN" && /usr/local/bin/renew.sh run; do
          echo "Quopt Studio: no certificate yet. Does $DOMAIN point at this server, and does port 80 for $DOMAIN reach this container? Next try in 15 minutes." >&2
          sleep 900
        done
        echo 'add_header Strict-Transport-Security "max-age=63072000; includeSubDomains" always;' > "$R/hsts.conf"
        render https.conf.template "$cert" "$key"
        nginx -s reload && echo "Quopt Studio: certificate for $DOMAIN in use, HTTPS on"
      ) >> /proc/1/fd/1 2>&1 &
    fi
    # Renewal: a check once a day (lego renews 30 days before the end); renew.sh reloads nginx.
    # The first check 20 seconds after start: a certificate from the volume may be close to its end.
    ( sleep 20; while :; do [ -s "$cert" ] && /usr/local/bin/renew.sh renew; sleep 86400; done ) >> /proc/1/fd/1 2>&1 &
    ;;
  *)
    echo "TLS_MODE must be auto, acme, selfsigned or off, not $MODE" >&2; exit 64 ;;
esac

nginx -t
echo "Quopt Studio: serving ${DOMAIN:-localhost} ($MODE)"
exec nginx -g 'daemon off;'
