<!-- Copyright (C) 2026 Quopt IT Services B.V. SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Quopt-Commercial. Dual licensed: AGPL-3.0 or a commercial licence, see LICENSING.md. -->
# Install Quopt Studio on a server behind HAProxy

This guide makes Quopt Studio run on your own host name on a Linux server that already has HAProxy in front of its websites. `studio.example.org` below stands for your host name; nothing in the install is filled in for you. One command installs it: it makes `/data/quopt-studio` and does everything inside that folder. It does not touch the platform. Two steps stay yours: **HAProxy** (step 4) and, if you want it, the **firewall** (step 5).

[README.md](README.md) covers the other ways to run the container: on your own computer, or on a server without a proxy, where the container fetches its own certificate.

```
internet ──443──▶ HAProxy  (certificate for your host, HSTS)      ← step 4, yours
                    │ plain HTTP, only on the server itself
                    ▼
             127.0.0.1:8080 ──▶ container quopt-studio (nginx: site, CSP and headers)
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
| 2 | Port on 127.0.0.1 that HAProxy connects to | no, 8080 | `8080` |
| 3 | Who runs the site: the organisation or person the privacy statement, terms and imprint name | yes | `Quopt IT Services B.V.` |
| 4 | Contact e-mail address for visitors | yes | `support@quopt.com` |
| 5 | Address of the operator (a city is enough) | no | `The Hague, the Netherlands` |
| 6 | Company registration number (Chamber of Commerce) | no | `12345678` |
| 7 | VAT number | no | `NL123456789B01` |
| 8 | Website of the operator, linked in the footer | no | `https://www.quopt.com` |
| 9 | Terms of use of the site, a link (empty: the app's own terms page) | no | `https://www.quopt.com/terms/` |
| 10 | Where visitors find the source code (empty: the Quopt Studio project; give your own if you changed the code, AGPL-3.0) | no | `https://github.com/Quopt/quopt-studio` |
| 11 | Your own search engine for the assistant, an https URL with `{q}` (empty: GDELT and Wikipedia only) | no | `https://search.example.org/search?q={q}&format=json` |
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
   5. builds the image and starts the container on `127.0.0.1:8080`;
   6. waits until `health.txt` answers.
4. Prints the HAProxy step (step 4 below) with your host name and port.

To use another folder, such as `/data/quopt-server`, put `QS_DIR=/data/quopt-server` in front of `sh`, like this: `… | QS_DIR=/data/quopt-server sh`.

### Settings

The answers are in `/data/quopt-studio/deployments/.env` ([env.example](env.example) explains each one). To change one, run the installer again, or edit the file and run `/data/quopt-studio/deployments/scripts/server.sh`. The container puts them in the footer and in Help when it starts; the image itself holds no operator.

## 4. HAProxy (yours)

`/data/quopt-studio/deployments/scripts/server.sh haproxy` prints this step with your host name and port. The same lines are in [haproxy/studio.cfg](haproxy/studio.cfg).

1. **Certificate.** Put the certificate and key for `studio.example.org` in one `.pem` file, where the `crt` of your HTTPS frontend finds the certificates of the other sites, for example `/etc/haproxy/certs/studio.example.org.pem`. If you use certbot, make the `.pem` from `fullchain.pem` and `privkey.pem`, as you do for the other sites.
2. **In the existing HTTPS frontend** (the one with `bind :443 ssl crt …`), next to the other sites' lines and before `default_backend`:
   ```
       acl host_quopt_studio hdr(host),field(1,:),lower eq studio.example.org
       use_backend quopt_studio if host_quopt_studio
   ```
3. **In the port 80 frontend**, only if it does not already send everything to HTTPS:
   ```
       http-request redirect scheme https code 301 if { hdr(host),field(1,:),lower eq studio.example.org } !{ ssl_fc }
   ```
4. **At the end of the file**, a new backend:
   ```
   backend quopt_studio
       mode http
       option forwardfor
       http-request set-header X-Forwarded-Proto https
       option httpchk
       http-check send meth GET uri /health.txt ver HTTP/1.1 hdr Host studio.example.org
       http-check expect status 200
       http-response set-header Strict-Transport-Security "max-age=63072000; includeSubDomains"
       timeout server 300s
       server studio 127.0.0.1:8080 check inter 30s
   ```
5. **Check and reload:**
   ```
   sudo haproxy -c -f /etc/haproxy/haproxy.cfg && sudo systemctl reload haproxy
   ```
6. **Test.** This should answer `HTTP/2 200` with a `strict-transport-security` line:
   ```
   curl -sI https://studio.example.org/health.txt
   ```
   Then open `https://studio.example.org` in the browser.

How HAProxy and the container work together:

- **Headers:** HAProxy passes on the container's Content-Security-Policy and other security headers unchanged and adds only HSTS. If a global `http-response del-header` or `set-header` rule touches those headers, leave this backend out of it.
- **No compression needed:** text and WebAssembly come from the container already gzipped. The weights are not compressed, because they would not shrink.
- **HTTPS is required:** the assistant needs a secure context (WebGPU and browser storage), and on a domain that means HTTPS.

## 5. Firewall (yours, optional)

The container listens only on `127.0.0.1`, so it is not reachable from the internet and needs no inbound rule. Behind HAProxy it also needs no outgoing traffic at all: no certificate to fetch, and every visitor's browser fetches data itself. So you can block everything the container starts on its network bridge `br-quopt` and let only the answers to HAProxy through. Run this as root; the second rule goes on top of the first:

```
iptables -I DOCKER-USER -i br-quopt -j DROP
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
| `scripts/server.sh haproxy` | Prints step 4 with this installation's port. |
| `scripts/server.sh stop` | Stops the container. The files stay. |
| `QS_NO_FETCH=1 scripts/server.sh` | Updates without checking `vendor/`. This is faster when only code changed. |
| `QS_FETCH="--with-8b --with-l --with-xl" scripts/server.sh` | Also fetches the M, L and XL weights. |

## Security

- **The container:** it runs as the user `nginx` (101), not root, and has no capabilities at all. Its file system is read-only, and only two small memory folders can be written. `no-new-privileges` is set. Port 8080 is bound to `127.0.0.1` only.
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
