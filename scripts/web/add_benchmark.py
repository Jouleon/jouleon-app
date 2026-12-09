#!/usr/bin/env python3
"""Adds the cross-simulator benchmark report (benchmarks/xsim) to a web demo build as the page
`benchmark/`, linked from the demo's banner.

    scripts/web/add_benchmark.py SITE [XSIM_RESULTS_DIR] [--version V]

With XSIM_RESULTS_DIR (the output of `benchmarks/xsim/run.py --out`, e.g. the `xsim-results`
artifact of the release run) it copies report.html as benchmark/index.html with a bar on top
(version, link back to the demo) and report.md and results.json for download. Without it, or
when the directory has no report.html, it writes a short placeholder page, so the banner link
never ends in a 404 (local and CI builds, a release whose benchmark job failed).

Only the files of the report are copied; the page loads nothing from other servers.
"""

from __future__ import annotations

import argparse
import html
import shutil
import sys
from pathlib import Path

BAR = """<div id="jouleon-release-bar" style="font:14px/1.4 system-ui,sans-serif;padding:8px 16px;\
background:#257de0;color:#fff;display:flex;gap:16px;flex-wrap:wrap;align-items:center">\
<strong>Jouleon {version}</strong><span>Cross-simulator benchmark of this release \
(Jouleon kernel vs. ngspice, OpenModelica, Julia/MTK), run by the release workflow on a GitHub \
ubuntu runner.</span><a href="../" style="color:#fff">&#8592; Web demo</a>\
<a href="report.md" style="color:#fff">report.md</a>\
<a href="results.json" style="color:#fff">results.json</a></div>"""

PLACEHOLDER = """<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Jouleon benchmark</title>
<style>body{{font:16px/1.5 system-ui,sans-serif;max-width:40em;margin:3em auto;padding:0 1em}}</style>
</head><body>
<h1>Jouleon {version}: no benchmark report</h1>
<p>This build has no cross-simulator benchmark report. The release workflow adds it on every
release tag (benchmarks/xsim: Jouleon kernel vs. ngspice, OpenModelica, Julia/MTK).</p>
<p lang="de">Dieser Build enthält keinen Benchmark-Bericht. Der Release-Workflow fügt ihn bei
jedem Release-Tag hinzu.</p>
<p><a href="../">&#8592; Web demo</a></p>
</body></html>
"""


def add(site: Path, results: Path | None, version: str) -> bool:
    """Writes `site/benchmark/`; returns True if the real report was added."""
    out = site / "benchmark"
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    v = html.escape(version)
    report = results / "report.html" if results else None
    if report is None or not report.is_file():
        (out / "index.html").write_text(PLACEHOLDER.format(version=v), encoding="utf-8")
        return False
    page = report.read_text(encoding="utf-8")
    marker = "<body>"
    if marker not in page:
        raise SystemExit(f"{report}: no <body> tag")
    page = page.replace(marker, marker + BAR.format(version=v), 1)
    (out / "index.html").write_text(page, encoding="utf-8")
    for name in ("report.md", "results.json"):
        if (results / name).is_file():
            shutil.copyfile(results / name, out / name)
    return True


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("site", type=Path, help="web build, e.g. app/build/web")
    ap.add_argument("results", type=Path, nargs="?", help="xsim output directory with report.html")
    ap.add_argument("--version", default="", help="shown on the page, e.g. v2.13.0")
    args = ap.parse_args()
    if not (args.site / "index.html").is_file():
        print(f"{args.site}: not a web build (no index.html)", file=sys.stderr)
        return 1
    real = add(args.site, args.results, args.version)
    print(f"benchmark/: {'report' if real else 'placeholder'} ({args.site / 'benchmark'})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
