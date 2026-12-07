#!/usr/bin/env python3
"""Compares the self test of the web demo with the native build (v2.5.0 acceptance criteria).

    python3 scripts/web/compare.py WEB.json NATIVE.json

WEB.json: the `JOULEON_SELFTEST` line of the demo (scripts/web/e2e.js writes it).
NATIVE.json: `cargo run -p jouleon-ffi --example web_reference -- <the same examples>`.

Checks every number (total loss, efficiency, heat-sink temperature, device losses and junction
temperatures, the 20 sweep points) to 4 significant digits: |web - native| <= 1e-4 * |native|
(stricter than rounding both to 4 digits, which can differ at a rounding boundary even for
equal values). Also checks that each 20-point sweep took less than 5 s in the browser.
"""
import json
import sys

REL_TOL = 1e-4
SWEEP_LIMIT_MS = 5000


def close(a, b):
    if a is None or b is None:
        return a is None and b is None
    return abs(a - b) <= REL_TOL * abs(b) + 1e-12


def main():
    web = {c["id"]: c for c in json.load(open(sys.argv[1]))["cases"]}
    native = {c["id"]: c for c in json.load(open(sys.argv[2]))["cases"]}
    errors = []
    if set(web) != set(native):
        errors.append(f"cases differ: web {sorted(web)} native {sorted(native)}")
    for cid in sorted(set(web) & set(native)):
        w, n = web[cid], native[cid]
        checked = 0
        for key in ("total_w", "efficiency", "t_sink"):
            checked += 1
            if not close(w[key], n[key]):
                errors.append(f"{cid}.{key}: web {w[key]} native {n[key]}")
        wd = {d["id"]: d for d in w["devices"]}
        for d in n["devices"]:
            for key in ("total_w", "t_j"):
                checked += 1
                got = wd.get(d["id"], {}).get(key)
                if not close(got, d[key]):
                    errors.append(f"{cid}.{d['id']}.{key}: web {got} native {d[key]}")
        if len(w["sweep_total_w"]) != len(n["sweep_total_w"]):
            errors.append(f"{cid}: sweep lengths differ")
        for i, (a, b) in enumerate(zip(w["sweep_total_w"], n["sweep_total_w"])):
            checked += 1
            if not close(a, b):
                errors.append(f"{cid}.sweep[{i}]: web {a} native {b}")
        ms = w.get("sweep_ms")
        status = "ok" if ms is not None and ms < SWEEP_LIMIT_MS else "TOO SLOW"
        if status != "ok":
            errors.append(f"{cid}: 20-point sweep took {ms} ms (limit {SWEEP_LIMIT_MS} ms)")
        print(f"{cid}: {checked} values compared, total {w['total_w']:.6g} W, sweep {ms} ms {status}")
    if errors:
        print("\n".join(["FAILED:"] + errors))
        sys.exit(1)
    print("web demo = native build (4 significant digits)")


if __name__ == "__main__":
    main()
