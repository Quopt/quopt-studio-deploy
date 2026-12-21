<!-- Copyright (C) 2026 Quopt IT Services B.V. SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Quopt-Commercial. Dual licensed: AGPL-3.0 or a commercial licence, see LICENSING.md. -->
# Quopt Studio deployment

An nginx container on Alpine that serves Quopt Studio (the app, github.com/Quopt/quopt-studio), the example models (github.com/Quopt/quopt-studio-examples) and a landing page as one website, over HTTPS with a Let's Encrypt certificate on a server, or over plain HTTP on your own computer. Static files only: everything is computed in the visitor's browser.

> **Experimental.** Quopt Studio is experimental software; the landing page and the app's Help say so.

## Install on a server (quick install)

On a Linux server with Docker, as a user in the `docker` group:

```
curl -fsSL https://raw.githubusercontent.com/Quopt/quopt-studio-deploy/main/install.sh | sh
```

No GitHub account is needed.

First it asks the details of your site: the host name, who runs it, a contact address and, if you want, an address, registration and VAT number, links to your website and terms, and a search engine. Nothing is filled in for you; see the list of questions in [DEPLOY.md](DEPLOY.md#the-questions-the-installer-asks). Then it installs Quopt Studio in `/data/quopt-studio`, starts it on `127.0.0.1:8080`, and prints the HAProxy lines that serve it on your host name. [DEPLOY.md](DEPLOY.md) covers the details: what the server needs, HAProxy, the firewall and updates.

## Build

The site is put together from three public repositories, side by side in one folder: `app/` ([quopt-studio](https://github.com/Quopt/quopt-studio)), `models/` ([quopt-studio-examples](https://github.com/Quopt/quopt-studio-examples)) and `deployments/` (this one). `scripts/server.sh` does all of it; by hand:

```
git clone https://github.com/Quopt/quopt-studio app
git clone https://github.com/Quopt/quopt-studio-examples models
git clone https://github.com/Quopt/quopt-studio-deploy deployments
python3 app/tools/fetch_vendor.py           # vendor/: Pyodide, WebLLM, model code and the XS and S weights
python3 deployments/scripts/stage_site.py   # deployments/build/site: app, models, vendor without weights
docker build -t quopt-studio deployments
```

## Run on your own computer (Windows, macOS or Linux)

One command, no domain and no certificate: without `DOMAIN` the container starts in local mode and serves the app over plain HTTP on port 80.

```
docker run --rm -p 8080:80 quopt-studio
```

Open **http://localhost:8080**. Use `localhost` (or `127.0.0.1`), not the computer's name or its network address: browsers treat only `localhost` over HTTP as a secure context, and the assistant needs one (WebGPU and the browser storage of the language model). To use the assistant, mount the folder with the weights (see below), for example `-v C:\quopt-weights:/srv/quopt/vendor/models:ro` on Windows or `-v ~/quopt-weights:/srv/quopt/vendor/models:ro` on Linux and macOS.

From another computer in the network the app opens, but over HTTP the assistant does not work there. For that, give the container a certificate: `-e TLS_MODE=selfsigned -p 8443:443` (the browser warns once; the certificate is kept in the volume on `/etc/lego` if you mount one) or a real domain as below.

## Run on a server

On a server with a domain name pointing at it and ports 80 and 443 open. The certificates are kept in a named volume, so a restarted or updated container (`docker pull`/`docker build`, `docker rm -f`, `docker run` again) starts at once with the certificate it already has, without asking Let's Encrypt again:

```
docker volume create quopt-certs
docker network create -o com.docker.network.bridge.name=br-quopt quopt
docker run -d --name quopt-studio --restart unless-stopped \
  --network quopt -p 80:80 -p 443:443 \
  --read-only --tmpfs /run:rw,size=8m --tmpfs /var/cache/nginx:rw,size=64m \
  --cap-drop ALL --cap-add NET_BIND_SERVICE --cap-add SETUID --cap-add SETGID --cap-add CHOWN \
  --security-opt no-new-privileges \
  -e DOMAIN=studio.example.com -e ACME_EMAIL=admin@example.com \
  -e OPERATOR='Example Org' -e SUPPORT_EMAIL=support@example.com \
  -v quopt-certs:/etc/lego \
  -v /srv/quopt-weights:/srv/quopt/vendor/models:ro \
  --log-opt max-size=10m --log-opt max-file=5 \
  quopt-studio
```

What the hardening does:

- `--read-only`: the image cannot be changed while it runs. What the container writes at start (the nginx server block, `site.json`, the HSTS line, the crontab, Let's Encrypt's challenge files) goes to `/run/quopt` on the `/run` tmpfs; nginx's buffers go to the `/var/cache/nginx` tmpfs. Both are memory, empty at every start, and rebuilt by `entrypoint.sh`. There is no `/tmp`.
- `quopt-certs` on `/etc/lego`: the only lasting storage. It holds the Let's Encrypt account and certificate (or the self-signed one with `TLS_MODE=selfsigned`). At start the certificate in the volume is used right away; 20 seconds later, and every Monday at 03:17, it is renewed if it expires within 30 days.
- `--cap-drop ALL` with four capabilities back: `NET_BIND_SERVICE` for ports 80 and 443, `SETUID` and `SETGID` so nginx's master can start its workers as the unprivileged user `nginx`, `CHOWN` so it can hand its buffer folders to that user.
- `--security-opt no-new-privileges`: no process in the container can gain rights (no setuid binaries).
- Port 80 answers Let's Encrypt's challenge and `health.txt`, and sends everything else to HTTPS: on a domain, plain HTTP is not a secure context, so the assistant would not work there.

### Firewall: what the container may reach

The site needs no outgoing traffic except Let's Encrypt (HTTPS) and DNS; the visitor's browser fetches data itself. On the host, in Docker's `DOCKER-USER` chain, allow the container's network only those two (as root; `br-quopt` is the bridge of the network made above):

```
iptables -I DOCKER-USER 1 -i br-quopt -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
iptables -I DOCKER-USER 2 -i br-quopt -p udp --dport 53 -j RETURN
iptables -I DOCKER-USER 3 -i br-quopt -p tcp --dport 53 -j RETURN
iptables -I DOCKER-USER 4 -i br-quopt -p tcp --dport 443 -j RETURN
iptables -I DOCKER-USER 5 -i br-quopt -j DROP
ip6tables -I DOCKER-USER 1 -i br-quopt -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
ip6tables -I DOCKER-USER 2 -i br-quopt -p udp --dport 53 -j RETURN
ip6tables -I DOCKER-USER 3 -i br-quopt -p tcp --dport 53 -j RETURN
ip6tables -I DOCKER-USER 4 -i br-quopt -p tcp --dport 443 -j RETURN
ip6tables -I DOCKER-USER 5 -i br-quopt -j DROP
```

The rules match traffic that starts in the container (`-i br-quopt`); visitors reaching ports 80 and 443 are not affected, and the answers to them pass as established connections. Keep the rules over a reboot with your distribution's tool (on Debian and Ubuntu: `apt install iptables-persistent`, then `netfilter-persistent save`). Check with `iptables -L DOCKER-USER -n -v`.

| Variable | Meaning |
|---|---|
| `DOMAIN` | Host name of the site. With it, a Let's Encrypt certificate is fetched at start (HTTP-01 on port 80). |
| `ACME_EMAIL` | E-mail address of the Let's Encrypt account; needed with `DOMAIN`. |
| `TLS_MODE` | `auto` (default: ACME with a domain, else local mode: plain HTTP), `acme`, `selfsigned` (HTTPS with a certificate the browser warns about, kept in `/etc/lego`), or `off` (plain HTTP, also behind a proxy that does TLS). |
| `ACME_STAGING` | `1` uses Let's Encrypt's staging server, to try without hitting the rate limits. |
| `OPERATOR` | Who runs the site: named in the footer of the opening page and in the app's Help (privacy statement, terms, imprint). |
| `SUPPORT_EMAIL`, `COMPANY_ADDRESS`, `KVK`, `VAT` | Contact address, address, company registration and VAT number of the operator, in the footer and in Help. Empty: Help says "not filled in yet". |
| `OPERATOR_URL`, `TERMS_URL` | The operator's website and the site's terms of use, linked in the footer (https only). |
| `SOURCE_URL` | Where visitors find the source code (AGPL-3.0). Empty: the Quopt Studio project. |
| `WEB_SEARCH` | Your own search engine for the assistant: an https URL with `{q}`. |

The certificate is kept in the volume on `/etc/lego` and used at once when the container starts again. A check 20 seconds after start and a cron job every Monday at 03:17 renew it with lego (MIT licence) when it expires within 30 days, and reload nginx.

## What the server sends

- The Content-Security-Policy on every response, Worker scripts included. `connect-src` holds the site itself, the trusted data hosts (`data/trusted_hosts.json`) and the hosts the visitor added in Settings (cookie `qs_hosts`), by the same rules as the development server; `nginx/csp.js` (njs) builds it.
- HSTS (two years) with a real certificate, `X-Content-Type-Options`, `Referrer-Policy: no-referrer`, `X-Frame-Options: DENY`, `Cross-Origin-Opener-Policy` and `-Resource-Policy`, `Permissions-Policy`.
- `application/wasm` for `.wasm`, `text/javascript` for `.mjs`, gzip, Range requests (model weights, Parquet), `Cache-Control: immutable` for `vendor/` and `no-cache` (revalidate) for the rest.
- No `/_remote` relay and no `/_extra` route: those exist only in the development server.
- `health.txt` for an external uptime ping, on HTTP and HTTPS.
- Access logs on standard output without the last part of the IP address. Keep them short with Docker's log options (see the example) or the host's log rotation: the privacy statement promises at most 14 days.

## The language model weights

The weights (1 GB for XS up to 19.6 GB for all sizes) are not in the image. Fetch them once on the host with `python3 app/tools/fetch_vendor.py` (and `--with-8b`, `--with-l`, `--with-xl` for M, L and XL) and mount `vendor/models` read-only at `/srv/quopt/vendor/models`. Without them the app works, but the assistant answers only fixed questions and commands. See [docs/WEIGHTS.md](docs/WEIGHTS.md) for what serving them costs.
