# Copyright (C) 2026 Quopt IT Services B.V. SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Quopt-Commercial. Dual licensed: AGPL-3.0 or a commercial licence, see LICENSING.md.
#
# Quopt Studio web server: nginx on Alpine serving the app, the
# example models and vendor/ (without the model weights, which are mounted).
# Build the site first, in the install folder (scripts/server.sh does both):
#   python3 deployments/scripts/stage_site.py  # writes deployments/build/site
#   docker build -t quopt-studio deployments
# Run: see README.md.
FROM nginx:1.29-alpine

# lego (MIT) fetches and renews the Let's Encrypt certificate; openssl makes the
# self-signed one.
RUN apk add --no-cache lego openssl \
 && mkdir -p /etc/lego /srv/quopt/vendor/models /etc/nginx/quopt /run/quopt \
 && chown 101:101 /etc/lego \
 # Alpine's lego carries cap_net_bind_service as a file capability; with no capabilities and
 # no-new-privileges the kernel refuses to start such a file. A plain copy has none (lego
 # only writes the challenge into nginx's webroot and binds nothing).
 && cat /usr/bin/lego > /usr/local/bin/lego && chmod 755 /usr/local/bin/lego && rm /usr/bin/lego

COPY nginx/nginx.conf /etc/nginx/nginx.conf
COPY nginx/headers.conf nginx/site.conf nginx/csp.js nginx/*.template /etc/nginx/quopt/
COPY scripts/entrypoint.sh scripts/renew.sh scripts/reload.sh /usr/local/bin/
COPY build/site/ /srv/quopt/
# Compressed once here, not at every request (owner, 2026-12-20): nginx sends the .gz next to
# a file (gzip_static) to a browser that accepts gzip. Text and WebAssembly shrink 3 to 8 times;
# the model weights (mounted, not in the image), Pyodide's wheels and zips and the images are
# already compressed and are left alone. Brotli would gain another 15-20 %, but the official
# nginx image has no brotli module.
RUN find /srv/quopt -type f -size +1k \( -name '*.js' -o -name '*.mjs' -o -name '*.css' -o -name '*.html' \
      -o -name '*.json' -o -name '*.qs' -o -name '*.py' -o -name '*.md' -o -name '*.txt' -o -name '*.csv' \
      -o -name '*.svg' -o -name '*.wasm' -o -name '*.map' \) -exec gzip -9 -k {} + \
 && echo "precompressed: $(find /srv/quopt -name '*.gz' | wc -l) files"
RUN chmod 755 /usr/local/bin/entrypoint.sh /usr/local/bin/renew.sh /usr/local/bin/reload.sh

ENV DOMAIN="" ACME_EMAIL="" TLS_MODE="auto" ACME_STAGING="0" SUPPORT_EMAIL="" COMPANY_ADDRESS="" KVK="" VAT="" OPERATOR="" OPERATOR_URL="" TERMS_URL="" SOURCE_URL="" WEB_SEARCH=""
EXPOSE 80 443
VOLUME ["/etc/lego"]
HEALTHCHECK --interval=60s --timeout=5s CMD wget -qO- http://127.0.0.1/health.txt >/dev/null || exit 1
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
