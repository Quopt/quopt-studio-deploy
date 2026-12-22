<!-- Copyright (C) 2026 Quopt IT Services B.V. SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Quopt-Commercial. Dual licensed: AGPL-3.0 or a commercial licence, see LICENSING.md. -->
# Install Quopt Studio on a server behind HAProxy

This guide makes Quopt Studio run on your own host name on a Linux server that already has HAProxy in front of its websites. `studio.example.org` below stands for your host name; nothing in the install is filled in for you. One command installs it: it makes `/data/quopt-studio` and does everything inside that folder. It does not touch the platform. Two steps stay yours: **HAProxy** (step 4) and, if you want it, the **firewall** (step 5).

[README.md](README.md) covers the other ways to run the container: on your own computer, or on a server without a proxy, where the container fetches its own certificate.

```
internet ──443──▶ HAProxy ──(SNI, not opened)──▶ 127.0.0.1:8443 ─┐
         ──80───▶ HAProxy ──(host name)─────────▶ 127.0.0.1:8080 ─┤   ← step 4, yours
                                                                  ▼
                container quopt-studio (nginx: certificate from Let's Encrypt, site, CSP, headers)
                  └─ weights read-only from /data/quopt-studio/vendor/models
```

## 1. Once: what the server needs

Run these as root or with sudo. They are platform changes, so the install script leaves them to you.

```
sudo apt install git python3 curl                    # sha256sum is in coreutils
# Docker with the compose plugin: https://docs.docker.com/engine/install/
sudo usermod -aG docker "$USER"                      # then log out and in again
```

Also check two things:

- **DNS:** your host name points at this server.
- **Disk space:** about 5 GB in `/data` for the XS and S weights, the site and the image. The M and L sizes need 10 GB more.

## 2. The questions the installer asks

Have the answers ready. The installer suggests nothing; the examples are those of Quopt's own site, studio.quopt.com. Visitors see these details in the footer of the opening page and in the app's Help (privacy statement, terms, imprint).

| # | Question | Needed | Example |
|---|---|---|---|
| 1 | Host name of the site, as HAProxy serves it | yes | `studio.quopt.com` |
| 2 | Port on 127.0.0.1 for HTTP (HAProxy sends port 80 of the host name there) | no, 8080 | `8080` |
| 2b | Port on 127.0.0.1 for HTTPS (HAProxy passes port 443 of the host name there) | no, 8443 | `8443` |
| 3 | Who runs the site: the organisation or person the privacy statement, terms and imprint name | yes | `Quopt IT Services B.V.` |
| 4 | Contact e-mail address for visitors | yes | `support@quopt.com` |
| 5 | Address of the operator (a city is enough) | no | `The Hague, the Netherlands` |
| 6 | Company registration number (Chamber of Commerce) | no | `12345678` |
| 7 | VAT number | no | `NL123456789B01` |
| 8 | Website of the operator, linked in the footer | no | `https://www.quopt.com` |
| 9 | Terms of use of the site, a link (empty: the app's own terms page) | no | `https://www.quopt.com/terms/` |
| 10 | Where visitors find the source code (empty: the Quopt Studio project; give your own if you changed the code, AGPL-3.0) | no | `https://github.com/Quopt/quopt-studio` |
| 11 | Your own search engine for the assistant, an https URL with `{q}` (empty: only the built-in reference sources, such as Wikipedia) | no | `https://search.example.org/search?q={q}&format=json` |
| 12 | Language models: `xs-s` (3.4 GB) or `all` (also M, L and XL, 19.6 GB) | no, xs-s | `xs-s` |

At the end it shows a summary and asks whether to go on; `n` stops it without changing anything. The answers are saved in `/data/quopt-studio/deployments/.env`. Running the installer again shows them in `[brackets]` and keeps them when you press Enter.

To install without questions, set the answers in the environment and add `QS_YES=1`:

```
… | QS_DOMAIN=studio.quopt.com OPERATOR='Quopt IT Services B.V.' SUPPORT_EMAIL=support@quopt.com QS_YES=1 sh
```

The variable names are in [env.example](env.example).

## 3. Install

Run this as the user that will run Quopt Studio, the one in the `docker` group. No GitHub account is needed.

```
curl -fsSL https://raw.githubusercontent.com/Quopt/quopt-studio-deploy/main/install.sh | sh
```

[install.sh](install.sh) does the following:

1. Checks git, python3, sha256sum, curl and Docker. If something is missing, it says what and how to install it.
2. Makes `/data/quopt-studio`, using sudo only for that `mkdir`, and gives the folder to you.
3. Clones `quopt-studio-deploy` into `deployments/` and runs [scripts/server.sh](scripts/server.sh). That script:
   1. clones the app into `app/` and the examples into `models/`;
   2. fetches what the app loads into `vendor/`: Pyodide, WebLLM, the compiled model code, and the XS and S weights (about 3.4 GB; this takes the longest);
   3. checks every weight file against its SHA-256 in [weights.sha256](weights.sha256);
   4. stages the site, with the opening page listing every example;
   5. builds the image and starts the container on `127.0.0.1:8080` (HTTP) and `127.0.0.1:8443` (HTTPS);
   6. waits until `health.txt` answers.
4. Prints the HAProxy step (step 4 below) with your host name and port.

To use another folder, such as `/data/quopt-server`, put `QS_DIR=/data/quopt-server` in front of `sh`, like this: `… | QS_DIR=/data/quopt-server sh`.

### Settings

The answers are in `/data/quopt-studio/deployments/.env` ([env.example](env.example) explains each one). To change one, run the installer again, or edit the file and run `/data/quopt-studio/deployments/scripts/server.sh`. The container puts them in the footer and in Help when it starts; the image itself holds no operator.

## 4. HAProxy (yours)

HAProxy does not open HTTPS for this site: it passes it on by host name (SNI), and the container holds its own Let's Encrypt certificate. Port 80 for the host name goes to the container as well, because Let's Encrypt checks it there; the container sends everything else on port 80 to HTTPS. `studio.example.org` must point at the server in DNS.

`/data/quopt-studio/deployments/scripts/server.sh haproxy` prints this step with your host name and ports. The same lines are in [haproxy/studio.cfg](haproxy/studio.cfg).

1. **In the frontend on port 80** (`mode http`), next to the other sites' lines:
   ```
       acl host_quopt_studio hdr(host),field(1,:),lower eq studio.example.org
       use_backend quopt_studio_http if host_quopt_studio
   ```
2. **In the frontend on port 443** (`mode tcp`, the `req_ssl_sni` lines):
   ```
       use_backend quopt_studio_https if { req_ssl_sni -i studio.example.org }
   ```
3. **At the end of the file**, two new backends:
   ```
   backend quopt_studio_http
       mode http
       server studio 127.0.0.1:8080

   backend quopt_studio_https
       mode tcp
       timeout server 300s
       server studio 127.0.0.1:8443 check
   ```
4. **Check and reload:**
   ```
   sudo haproxy -c -f /etc/haproxy/haproxy.cfg && sudo systemctl reload haproxy
   ```
   **A firewall that drops what it does not allow** (an `iptables` INPUT policy of `DROP`, with rules per port): HAProxy reaches the container on `127.0.0.1:8080` and `127.0.0.1:8443`, so allow those two ports from `127.0.0.1`, as for the other sites' local ports, and keep the rules the way you keep the others (for example `netfilter-persistent save`):
   ```
   sudo iptables -A INPUT -s 127.0.0.1 -p tcp --dport 8080 -j ACCEPT
   sudo iptables -A INPUT -s 127.0.0.1 -p tcp --dport 8443 -j ACCEPT
   ```
   Without them the container is healthy (`docker exec quopt-studio wget -qO- http://127.0.0.1/health.txt` says `ok`), but a request to `127.0.0.1:8080` on the server hangs, and Let's Encrypt cannot check the host name.
5. **The certificate.** Until it has one, the container serves only `health.txt` on port 80 and tries to fetch the certificate every 15 minutes. To try at once: `docker restart quopt-studio`, and follow it with `/data/quopt-studio/deployments/scripts/server.sh logs` until it says *certificate for studio.example.org in use, HTTPS on*. It renews the certificate itself; it is kept in the Docker volume `quopt-studio_certs`.
6. **Test.** This should answer `200` with a `strict-transport-security` line:
   ```
   curl -sI https://studio.example.org/health.txt
   ```
   Then open `https://studio.example.org` in the browser, or run the smoke test.

How HAProxy and the container work together:

- **Headers:** the container sends the Content-Security-Policy, HSTS and the other security headers itself; HAProxy does not see them.
- **No compression needed:** text and WebAssembly come from the container already gzipped. The weights are not compressed, because they would not shrink.
- **HTTPS is required:** the assistant needs a secure context (WebGPU and browser storage), and on a domain that means HTTPS.

## 5. Firewall (yours, optional)

The container listens only on `127.0.0.1`, so it is not reachable from the internet and needs no inbound rule. It needs only one kind of outgoing traffic: HTTPS to Let's Encrypt for its certificate, and DNS to find it. Every visitor's browser fetches data itself. So you can block everything else the container starts on its network bridge `br-quopt`. Run this as root; each rule goes on top of the one before, so the last one is checked first:

```
iptables -I DOCKER-USER -i br-quopt -j DROP
iptables -I DOCKER-USER -i br-quopt -p tcp --dport 443 -j RETURN
iptables -I DOCKER-USER -i br-quopt -p udp --dport 53 -j RETURN
iptables -I DOCKER-USER -i br-quopt -p tcp --dport 53 -j RETURN
iptables -I DOCKER-USER -i br-quopt -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
```

Make the rules survive a reboot the way you do for your other rules, for example with `netfilter-persistent save`. Check them with `curl -sI https://studio.example.org/health.txt` from outside.

## Update

```
/data/quopt-studio/deployments/scripts/server.sh
```

The script pulls the repositories, starting with this one, so a newer script runs at once. It then fetches anything new, checks the weights, stages the site, and rebuilds and restarts the container, with a few seconds of downtime. Old images are cleaned up afterwards.

| Command (in `/data/quopt-studio/deployments`) | What it does |
|---|---|
| `scripts/server.sh` | Installs or updates, builds and starts. |
| `scripts/server.sh status` | Shows whether the container runs and `health.txt` answers. |
| `scripts/server.sh logs` | Follows the access log. Addresses are shortened: the last part of the IP is dropped. |
| `scripts/server.sh haproxy` | Prints step 4 with this installation's host name and ports. |
| `scripts/server.sh stop` | Stops the container. The files stay. |
| `QS_NO_FETCH=1 scripts/server.sh` | Updates without checking `vendor/`. This is faster when only code changed. |
| `QS_FETCH="--with-8b --with-l --with-xl" scripts/server.sh` | Also fetches the M, L and XL weights. |

## Security

- **The container:** it runs as the user `nginx` (101), not root, and has no capabilities at all. Its file system is read-only; only two small memory folders and the certificate volume can be written. `no-new-privileges` is set. Port 8080 is bound to `127.0.0.1` only.
- **The weights:** they are mounted read-only, and every file is checked against the SHA-256 that Hugging Face publishes (for XL, our own build: the SHA256SUMS of its release on this repository):
  - after each download, by `app/tools/fetch_vendor.py`;
  - before each start, against [weights.sha256](weights.sha256), which is kept in git. A file that has changed stops the start.

## Privacy

The container logs addresses without their last part. HAProxy's own log has the full IP address of every visitor. The privacy statement promises that logs are kept for at most 14 days, so the rotation of the HAProxy log (logrotate or journald) must keep to that.

## Remove

```
/data/quopt-studio/deployments/scripts/server.sh stop && docker image rm quopt-studio
```

Then remove the HAProxy lines and the firewall rules, and delete `/data/quopt-studio`.
