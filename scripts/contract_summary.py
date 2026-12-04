#!/usr/bin/env python3
"""Say what moved between two Apple contract manifests, by name (plan §3.10).

The weekly drift job's raw diff of Contracts/apple/*.json runs to thousands of lines (2.6 to 2.8 was 14,786), so an
issue can show only its start. This prints the whole change in a few dozen lines: the version, each endpoint added,
removed or changed (its parameters, their allowed values and maximum, its status codes, its examples), each object
added or removed and each property that moved, and each enum value added or removed.

Standard library only; reads two local files and prints. Nothing is fetched:

    python3 -I -B scripts/contract_summary.py OLD.json NEW.json

Exit status 0 always: the caller decides what a difference means.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path


def load(path: str) -> dict:
    return json.loads(Path(path).read_text())


def keyed(endpoints: list[dict]) -> dict[str, dict]:
    return {f"{e.get('method', '')} {e.get('path', '')}": e for e in endpoints}


def moved(label: str, old: set, new: set, out: list[str], indent: str = "") -> None:
    for name in sorted(new - old):
        out.append(f"{indent}+ {label} {name}")
    for name in sorted(old - new):
        out.append(f"{indent}- {label} {name}")


def summary(old: dict, new: dict) -> list[str]:
    out = [f"{new.get('scope', '?')}: version {old.get('version')} -> {new.get('version')}; "
           f"counts {old.get('counts')} -> {new.get('counts')}"]
    before, after = keyed(old.get("endpoints", [])), keyed(new.get("endpoints", []))
    moved("endpoint", set(before), set(after), out)
    for name in sorted(set(before) & set(after)):
        a, b = before[name], after[name]
        lines: list[str] = []
        pa = {f"{p.get('in')}:{p.get('name')}": p for p in a.get("parameters", [])}
        pb = {f"{p.get('in')}:{p.get('name')}": p for p in b.get("parameters", [])}
        moved("parameter", set(pa), set(pb), lines, "    ")
        for key in sorted(set(pa) & set(pb)):
            for field in ("type", "allowedValues", "maximum", "minimum", "required", "description", "deprecated"):
                if pa[key].get(field) != pb[key].get(field):
                    if field == "allowedValues":
                        moved(f"{key} value", set(pa[key].get(field) or []), set(pb[key].get(field) or []), lines, "    ")
                    else:
                        lines.append(f"    ~ parameter {key} {field}: {pa[key].get(field)!r} -> {pb[key].get(field)!r}")
        ra = {str(r.get("status")): r for r in a.get("responses", [])}
        rb = {str(r.get("status")): r for r in b.get("responses", [])}
        moved("status", set(ra), set(rb), lines, "    ")
        for code in sorted(set(ra) & set(rb)):
            for field in ("type", "reason"):
                if ra[code].get(field) != rb[code].get(field):
                    lines.append(f"    ~ status {code} {field}: {ra[code].get(field)!r} -> {rb[code].get(field)!r}")
        for field in ("title", "slug", "abstract", "introducedAt", "baseURL", "deprecated", "deprecatedAt", "deprecationSummary", "examples", "discussion", "body"):
            if a.get(field) != b.get(field):
                shown = f"{a.get(field)!r} -> {b.get(field)!r}" if field != "body" else "changed"
                lines.append(f"    ~ {field}: {shown}")
        if lines:
            out.append(f"~ endpoint {name}")
            out += lines
    for kind in ("objects", "enums"):
        a, b = old.get(kind, {}), new.get(kind, {})
        moved(kind[:-1], set(a), set(b), out)
        for name in sorted(set(a) & set(b)):
            lines = []
            if kind == "enums":
                moved("value", set(a[name].get("values") or []), set(b[name].get("values") or []), lines, "    ")
            else:
                qa = {p.get("name"): p for p in a[name].get("properties", [])}
                qb = {p.get("name"): p for p in b[name].get("properties", [])}
                moved("property", set(qa), set(qb), lines, "    ")
                for key in sorted(set(qa) & set(qb), key=str):
                    for field in ("type", "required", "allowedTypes", "allowedValues", "maximum", "minimum", "deprecated", "readOnly", "description"):
                        if qa[key].get(field) != qb[key].get(field):
                            lines.append(f"    ~ property {key} {field}: {qa[key].get(field)!r} -> {qb[key].get(field)!r}")
            for field in ("abstract", "introducedAt", "deprecated", "deprecatedAt", "deprecationSummary"):
                if a[name].get(field) != b[name].get(field):
                    lines.append(f"    ~ {field}: {a[name].get(field)!r} -> {b[name].get(field)!r}")
            if lines:
                out.append(f"~ {kind[:-1]} {name}")
                out += lines
    if len(out) == 1:
        out.append("(no endpoint, parameter, status, object, property or enum value moved: see the raw diff)")
    return out


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__.strip().split("\n\n")[0], file=sys.stderr)
        return 2
    print("\n".join(summary(load(sys.argv[1]), load(sys.argv[2]))))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
