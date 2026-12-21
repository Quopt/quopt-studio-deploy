#!/bin/sh
# Copyright (C) 2026 Quopt IT Services B.V. SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Quopt-Commercial. Dual licensed: AGPL-3.0 or a commercial licence, see LICENSING.md.
#
# The Let's Encrypt certificate, with lego (MIT; not acme.sh, which is GPL).
#   renew.sh run     fetch the first certificate
#   renew.sh renew   renew when it expires within 30 days, then reload nginx
set -eu
set -- "${1:-renew}"
server=""
[ "${ACME_STAGING:-0}" = 1 ] && server="--server https://acme-staging-v02.api.letsencrypt.org/directory"
# shellcheck disable=SC2086
lego --path /etc/lego --accept-tos --email "$ACME_EMAIL" --domains "$DOMAIN" \
  --http --http.webroot /run/quopt/acme $server \
  "$1" $( [ "$1" = renew ] && echo "--days 30 --no-random-sleep --renew-hook /usr/local/bin/reload.sh" )
