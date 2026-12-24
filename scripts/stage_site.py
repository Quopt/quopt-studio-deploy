# Copyright (C) 2026 Quopt IT Services B.V.
# SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Quopt-Commercial
#
# This file is part of Quopt Studio. It is dual licensed. You may use it
# under the terms of:
#   - the GNU Affero General Public License, version 3, as published by the
#     Free Software Foundation (see the LICENSE file), or
#   - a commercial licence agreement with Quopt IT Services B.V. (see LICENSING.md).
#
# This program is distributed in the hope that it will be useful, but WITHOUT
# ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
# FOR A PARTICULAR PURPOSE. See the GNU Affero General Public License for details.
#
"""Stage the website for the Docker image: everything the site serves, in one folder.

    python3 deployments/scripts/stage_site.py             # into deployments/build/site
    python3 deployments/scripts/stage_site.py --out DIR --root DIR

Run from the install folder (scripts/server.sh does), which holds:
  app/          github.com/Quopt/quopt-studio: the browser app, its Python core
                (app/python), the source lists (app/data) and the licence notices
  models/       github.com/Quopt/quopt-studio-examples: the example models
  vendor/       what app/tools/fetch_vendor.py downloaded (Pyodide, WebLLM, model code)
  deployments/  this repository: the landing page and health.txt (site/)

What goes in: site/ (the landing page lists every example of models/index.json), app/
without its tests and tools, models/, vendor/ without the model weights (2.4 to 17 GB,
mounted read-only into the container), and LICENSE, LICENSING.md and
THIRD_PARTY_NOTICES.md of the app at the root. Standard library only.
"""
import argparse
import json
import os
import shutil
import stat
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]   # the install folder
SKIP_DIRS = {"tests", "tools", "__pycache__", ".git", "node_modules"}


def copy(src, dst, files):
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)
    files.append(dst)


def copy_tree(src, dst, files, skip=()):
    for p in sorted(src.rglob("*")):
        rel = p.relative_to(src)
        if p.is_dir() or any(part in SKIP_DIRS or part.startswith(".") for part in rel.parts) or any(rel.as_posix().startswith(s) for s in skip):
            continue
        copy(p, dst / rel, files)


class Locked(Exception):
    pass


def remove_tree(out, tries=8):
    """Remove the previous build. On Windows a folder that was just emptied is often still held
    for a moment by OneDrive, the search indexer or a virus scanner (WinError 5 or 32), and
    read-only files refuse to go: clear the read-only flag and retry with a growing pause."""
    def clear(func, path, _exc):
        try:
            os.chmod(path, stat.S_IWRITE)
            func(path)
        except FileNotFoundError:
            pass
    last = None
    for i in range(tries):
        try:
            shutil.rmtree(out, onexc=clear) if sys.version_info >= (3, 12) else shutil.rmtree(out, onerror=clear)
            return
        except FileNotFoundError:
            return
        except PermissionError as e:
            last = e
            time.sleep(0.25 * (i + 1))
    raise Locked(f"cannot remove the previous build in {out}: {last.strerror if last else 'access denied'} ({getattr(last, 'filename', '')}).\n"
                 "Something still holds that folder: a server or Explorer window opened in it, or OneDrive syncing it.\n"
                 "Close those, or pause OneDrive, and run again; or build elsewhere with --out, for example\n"
                 "  python3 deployments/scripts/stage_site.py --out /tmp/qsite")


def examples_html(root):
    """The landing page's list of every example model (models/index.json), by field, the
    showcases first; filled in at staging, so it is as current as the models it ships."""
    import html
    idx = json.loads((root / "models" / "index.json").read_text(encoding="utf-8"))
    fields = sorted(idx["fields"], key=lambda f: f["id"] != "showcase")
    out = ['    <div class="examples">']
    for f in fields:
        ms = [m for m in idx["models"] if m.get("field") == f["id"]]
        if not ms:
            continue
        out.append(f'      <details{" open" if f["id"] == "showcase" else ""}><summary>{html.escape(f["title"])} <span class="n">({len(ms)})</span></summary><ul>')
        for m in sorted(ms, key=lambda m: m["title"].lower()):
            try:
                desc = json.loads((root / m["file"]).read_text(encoding="utf-8")).get("description", "")
            except (OSError, ValueError):
                desc = ""
            first = desc.split(". ")[0].strip().rstrip(".")
            first = first if len(first) <= 120 else first[:119].rsplit(" ", 1)[0] + "…"
            span = f"<span>{html.escape(first)}.</span>" if first else ""
            out.append(f'        <li><a href="app/workspace.html?model={html.escape(m["file"])}">{html.escape(m["title"])}</a>{span}</li>')
        out.append("      </ul></details>")
    out.append("    </div>")
    return "\n".join(out), len(idx["models"])


def stage(out, root=None):
    global ROOT
    ROOT = Path(root).resolve() if root else ROOT
    out = Path(out)
    for need in ("app/python/manifest.json", "models/index.json", "deployments/site/index.html"):
        if not (ROOT / need).exists():
            raise SystemExit(f"{ROOT / need} is missing: run this from the install folder (scripts/server.sh)")
    if out.exists():
        remove_tree(out)
    files = []
    copy_tree(ROOT / "deployments" / "site", out, files)
    page = out / "index.html"
    if "<!-- ALL_EXAMPLES" in page.read_text(encoding="utf-8"):
        listing, _ = examples_html(ROOT)
        t = page.read_text(encoding="utf-8")
        i = t.index("<!-- ALL_EXAMPLES")
        page.write_text(t[:i] + listing + t[t.index("-->", i) + 3:], encoding="utf-8", newline="\n")
    copy_tree(ROOT / "app", out / "app", files)
    copy_tree(ROOT / "models", out / "models", files)  # with the category folders (biology/, showcase/, ...) that index.json lists
    if (ROOT / "vendor").is_dir():
        copy_tree(ROOT / "vendor", out / "vendor", files, skip=("models/",))
    for f in ("LICENSE", "LICENSING.md", "THIRD_PARTY_NOTICES.md"):
        copy(ROOT / "app" / f, out / f, files)
    return files


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--root", help="the install folder (default: two folders above this script)")
    ap.add_argument("--out", help="default: deployments/build/site in the install folder")
    a = ap.parse_args()
    try:
        out = a.out or Path(a.root or ROOT) / "deployments" / "build" / "site"
        files = stage(out, a.root)
    except Locked as e:
        print(f"FAIL {e}", file=sys.stderr)
        return 2
    size = sum(f.stat().st_size for f in files)
    print(f"{out}: {len(files)} files, {size / 1e6:.0f} MB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
