<!-- Copyright (C) 2026 Quopt IT Services B.V. SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Quopt-Commercial. Dual licensed: AGPL-3.0 or a commercial licence, see LICENSING.md. -->
# Serving the language model weights

The assistant's language model runs in the visitor's browser, so every visitor downloads the weights of the size they choose once; the browser keeps them (Cache Storage; for XS, S and L, which are Gemma 4, a Storage Bucket in Chrome and Edge) until the model changes.

| Size | Download per visitor | 100 visitors | 1,000 visitors |
|---|---|---|---|
| XS (default) | 2.4 GB | 240 GB | 2.4 TB |
| S | 3.4 GB | 340 GB | 3.4 TB |
| M | 4.6 GB | 460 GB | 4.6 TB |
| L | 6.4 GB | 640 GB | 6.4 TB |

Most visitors use XS; the language model loads only when a question needs it, so visitors who only run models download nothing.

## Options

1. **From this server** (now). Simple and the CSP stays `'self'`. A VPS with 20 TB traffic a month (common at Hetzner or similar for about €5–40) serves about 8,000 XS downloads. nginx sends the files with `sendfile` and Range, so a broken download resumes.
2. **A CDN under our own domain** (for example `cdn.<domain>` as a CNAME at Bunny, Cloudflare or KeyCDN, pointing at this server as origin). Costs about €0.005–0.01 per GB at Bunny; the weights are `immutable`, so the CDN keeps them. The page then names that host in `connect-src`: still our own domain, not a third party's.
3. **Hugging Face directly** (WebLLM's default). No cost for the operator, but every visitor's browser then talks to huggingface.co; that conflicts with the site's Content-Security-Policy (only `'self'`) and with the privacy promise, so not chosen.

Advice: 1 until the traffic asks for 2.
