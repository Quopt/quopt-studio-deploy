// Copyright (C) 2026 Quopt IT Services B.V. SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Quopt-Commercial. Dual licensed: AGPL-3.0 or a commercial licence, see LICENSING.md.
//
// connect-src for the Content-Security-Policy, in njs (nginx JavaScript,
// BSD-2-Clause): this site, the trusted data hosts and the hosts the person
// added in Settings, which the page keeps in the cookie qs_hosts.
// The same rules as the app's own check (app/workspace/hosts.js).
import fs from "fs";

const HOST_RE = /^(?=.{4,253}$)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/;
const LOCAL_RE = /\.(localhost|local|internal|lan|home|test|invalid|example)$/;
const MAX_ADDED = 40;
const TRUSTED = "/srv/quopt/app/data/trusted_hosts.json";

function hostOk(h) {
  return HOST_RE.test(h) && !LOCAL_RE.test(h) && !/^\d+(\.\d+){3}$/.test(h);
}

function trustedHosts(path) {
  try {
    return JSON.parse(fs.readFileSync(path, "utf8")).hosts.map((h) => String(h).toLowerCase()).filter(hostOk);
  } catch (e) {
    return [];
  }
}

function connectSrc(cookieValue, path) {
  let v = "";
  try { v = decodeURIComponent(cookieValue || "").toLowerCase(); } catch (e) { v = ""; }
  const added = v.split(",").filter(hostOk).slice(0, MAX_ADDED);
  const hosts = [];
  // forEach, not for...of: the njs engine of nginx (0.9) does not have for...of.
  trustedHosts(path || TRUSTED).concat(added).forEach((h) => { if (hosts.indexOf(h) < 0) hosts.push(h); });
  return ["'self'"].concat(hosts.map((h) => "https://" + h)).join(" ");
}

function connect(r) {
  return connectSrc(r.variables.cookie_qs_hosts, TRUSTED);
}

export default { connect, connectSrc };
