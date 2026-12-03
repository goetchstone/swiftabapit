#!/usr/bin/env python3
"""Generate the parity goldens in Tests/Fixtures/parity/ from frozen abapit (plan §6.2, invariant 6).

abapit (the Python app) is the behaviour reference. This script extracts abapit's package at the pinned
commit with `git archive` into a scratch directory, imports it from there (never from an installed
copy), runs each pure function over seeded generated inputs and hand-written edge cases, and writes what
it returned. Where abapit is wrong (plan §2.3), a case holds the CORRECTED expectation in `expected`
and abapit's own output in `abapit`; the Swift tests hold that deviation list narrow. Never edit a
golden by hand to make a test pass.

Corrections recorded here (the others in §2.3 are client behaviour, covered by the strict stubs):
  - serials: uppercase ASCII letters only (Python's str.upper() follows its Unicode version; a serial is
    ASCII, and a non-ASCII token matches no device either way);
  - csv: a dict or nested list cell is JSON (sorted keys), not Python's repr;
  - csv: the formula guard also catches a scalar whose compatibility form starts with a trigger (the
    full-width, small and super/subscript forms) or U+2212, and a trigger after leading invisible scalars
    (scripts/check_text.py's set, which covers Python's whitespace), which abapit let through (Phase 1b
    review, LOW; verifier round 1);
  - device_stats: a breakdown counts names as shown (`str` of the value): Python's Counter merges `True`
    with `1` and keeps `"5"` apart from `5`, two rows the dashboard can't tell apart (verifier round 1);
  - audit_digest: newest first by the instant `parse_iso` reads, not by the `eventDateTime` string (wrong with
    mixed offsets and fractional seconds); equal instants keep their input order, and an event with no date it
    can read goes last, in input order; an event whose attributes aren't an object, or whose type isn't a
    string, is no row (abapit raised on both and lost the list);
  - mosyle_os_breakdown, device_timeline, mosyle_stale_devices: a version or a date that isn't a string is read by
    its text (`str` of the value). abapit's Counter keys `26` and `26.0` as one version and `"26"` as another; its
    timeline sort raises when a number meets a string; its `parse_iso` raises on a check-in that isn't a string, where
    the corrected report counts the device as never checked in and keeps the value as it came;
  - diff_snapshots, two decisions of the operator's (2026-11-20; asked whether swiftabapit should report
    true <-> 1 as a change: "Report it (Recommended)"; asked what counts as a changed item: "Only real changes
    (Recommended)"): a boolean is not a number (Python's `True == 1` hid a flag that became a count; 1 and 1.0
    stay one JSON number), and an item is changed only when at least one field really changed (abapit listed
    an item with an empty `fields` for None against a missing field);
  - fleet_age_report: a device ordered more than 365 days ahead is "< 1 yr" (abapit's `bucket_labels[-1]` put it in
    "4+ yrs"); it is never a refresh candidate;
  - private keys: only P-256 is accepted (abapit accepts any key cryptography loads, then fails to sign);
  - mosyle adapt_device: an allowlist (defect 1, invariant 11): what abapit makes of the raw cut to the columns
    the list asks for, so no raw key is passed through (`activation_bypass*`, or a raw `serialNumber`); a serial
    that isn't a string gives the id its `str()` (abapit's id is the raw number or boolean; a Resource's id is a
    string);
  - mosyle adapt_user / adapt_group: cut to an allowlist (invariant 11; abapit kept every raw key, a password or a
    token included);
  - mosyle device dedupe: a list or an object serial is no key, so the device is kept (abapit raised TypeError and
    lost the whole list);
  - mosyle normalize_logs: a log entry that isn't an object is skipped (abapit raised AttributeError and lost the
    page; `abapit_without_junk` holds abapit's own reading once the junk is out);
  - mosyle compliance timestamps (`01:00 PM - 03/12/2024`, no zone) parse as local time (defect 5), with an hour
    of 1 to 12 and a proleptic Gregorian date.

Inputs come only from `random.Random(seed)` and literals here — no Hypothesis, so an unrelated edit to
this file can't move a drawn case (SwiftGamGui RULE-FEEDBACK 2026-10-08). Run it with abapit's venv
(it needs `cryptography` and `PyJWT`), isolated:

    ../abapit/.venv/bin/python -I -B scripts/gen_fixtures.py --abapit ../abapit
"""

from __future__ import annotations

import argparse
import atexit
import base64
import copy
import importlib
import io
import json
import math
import os
import platform
import random
import re
import shutil
import string
import struct
import subprocess
import sys
import tarfile
import tempfile
import unicodedata
from collections import Counter
from datetime import datetime, timedelta, timezone
from pathlib import Path

# abapit's main (the merge of PR #4). Its pure modules are identical to 9875ee7, which the plan was written
# at, but that commit lives only on an unmerged branch that may be deleted (Phase 0's review).
ABAPIT_PIN = "3890091ddc4e57372f45eb6b479ebf5fbcbbfa2f"
FIXED_NOW = datetime(2026, 10, 16, 12, 0, 0, tzinfo=timezone.utc)
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Tests" / "Fixtures" / "parity"

# Every code point Python's str.isspace() (and so `re`'s \s, and str.strip()) treats as whitespace.
PY_WHITESPACE = [c for c in range(0x110000) if chr(c).isspace()]


# -- loading abapit at the pin ---------------------------------------------------------------------

def load_abapit(repo: Path) -> dict:
    """abapit's modules, imported from a `git archive` of the pinned commit."""
    subprocess.run(["git", "-C", str(repo), "cat-file", "-e", f"{ABAPIT_PIN}^{{commit}}"], check=True)
    archive = subprocess.run(["git", "-C", str(repo), "archive", "--format=tar", ABAPIT_PIN, "abapit"],
                             check=True, capture_output=True).stdout
    scratch = Path(tempfile.mkdtemp(prefix="abapit-pin-"))
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        for member in tar.getmembers():
            if member.name.startswith("/") or ".." in Path(member.name).parts or not (member.isfile() or member.isdir()):
                raise SystemExit(f"unexpected archive member {member.name}")
        tar.extractall(scratch, filter="data")
    sys.path.insert(0, str(scratch))
    for name in list(sys.modules):
        if name == "abapit" or name.startswith("abapit."):
            del sys.modules[name]
    modules = {name: importlib.import_module(f"abapit.{name}")
               for name in ("assign", "blueprint_plan", "reports", "history", "config", "auth", "mosyle")}
    for module in modules.values():
        if not str(Path(module.__file__).resolve()).startswith(str(scratch.resolve())):
            raise SystemExit(f"{module.__name__} came from {module.__file__}, not the pinned archive")
    os.environ["ABAPIT_DATA_DIR"] = str(scratch / "data")
    os.environ["ABAPIT_CONFIG_DIR"] = str(scratch / "config")
    modules["scratch"] = scratch
    atexit.register(shutil.rmtree, scratch, ignore_errors=True)   # the throwaway keys written below go with it
    return modules


def header(seed: int | None) -> dict:
    return {"generator": "scripts/gen_fixtures.py", "abapit": ABAPIT_PIN, "python": platform.python_version(),
            "unicode": unicodedata.unidata_version, "seed": seed, "now": FIXED_NOW.isoformat()}


def write(name: str, payload: dict) -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    # Insertion order, never sorted: abapit's CSV columns are its attributes' first-seen order, so an input's
    # key order is part of the case. The generation is seeded, so the order is as deterministic as the values.
    text = json.dumps(payload, indent=1, ensure_ascii=True, default=str) + "\n"
    (OUT / f"{name}.json").write_text(text)
    print(f"{name}: {len(payload.get('cases', []))} cases", file=sys.stderr)


def jsonable(value):
    """abapit's outputs as JSON: tuples become lists, Counters and sets are already lists by now."""
    return json.loads(json.dumps(value, default=str))


def outcome(call):
    try:
        return {"ok": jsonable(call())}
    except Exception as error:  # noqa: BLE001 — the golden records abapit's refusal, whatever it is
        return {"error": type(error).__name__, "message": str(error)}


# -- shared generated data -------------------------------------------------------------------------

FAMILIES = ["Mac", "iPhone", "iPad", "AppleTV", "Watch", "Vision"]
MODELS = {"Mac": ["MacBook Air 13-inch (M3)", "Mac mini (M4)"], "iPhone": ["iPhone 16", "iPhone 15"],
          "iPad": ["iPad Air 11-inch (M2)"], "AppleTV": ["Apple TV 4K (3rd gen)"], "Watch": ["Apple Watch Series 10"],
          "Vision": ["Apple Vision Pro"]}


def fake_serial(rng: random.Random) -> str:
    """Obviously fake: TEST and eight letters or digits (tenant data never enters the repo)."""
    return "TEST" + "".join(rng.choices(string.ascii_uppercase + string.digits, k=8))


def iso(dt: datetime, style: int) -> str:
    if style == 0:
        return dt.strftime("%Y-%m-%dT%H:%M:%SZ")
    if style == 1:
        return dt.strftime("%Y-%m-%dT%H:%M:%S.") + f"{dt.microsecond // 1000:03d}Z"
    if style == 2:
        return dt.isoformat()
    return dt.strftime("%Y-%m-%d")


def when(rng: random.Random, days_back: int = 2000, days_ahead: int = 0) -> str | None:
    roll = rng.random()
    if roll < 0.06:
        return None
    if roll < 0.08:
        return ""
    if roll < 0.09:
        return "not a date"
    offset = rng.uniform(-days_back, days_ahead)
    dt = FIXED_NOW + timedelta(days=offset, seconds=rng.randint(0, 86399))
    return iso(dt.replace(microsecond=rng.randint(0, 999) * 1000), rng.choice([0, 0, 0, 1, 2, 3]))


def device(rng: random.Random, serial: str | None = None) -> dict:
    family = rng.choice(FAMILIES)
    attrs = {"serialNumber": serial, "productFamily": family, "deviceModel": rng.choice(MODELS[family]),
             "status": rng.choice(["ASSIGNED", "UNASSIGNED"]), "addedToOrgDateTime": when(rng),
             "orderDateTime": when(rng, 2600)}
    for key in list(attrs):
        if attrs[key] is None and rng.random() < 0.5:
            del attrs[key]
    if rng.random() < 0.05:
        attrs["productFamily"] = ""
    sid = serial or fake_serial(rng)
    attrs["serialNumber"] = sid
    return {"type": "orgDevices", "id": sid, "attributes": attrs}


def fleet(rng: random.Random, low: int = 0, high: int = 30) -> list[dict]:
    return [device(rng) for _ in range(rng.randint(low, high))]


def servers(rng: random.Random, count: int) -> list[dict]:
    names = ["Mosyle", "Jamf Pro", "Kandji", "Apple Configurator", "Intune"]
    return [{"type": "mdmServers", "id": f"{0xA0 + i:02X}" + "".join(rng.choices("0123456789ABCDEF", k=30)),
             "attributes": {"serverName": names[i % len(names)], "serverType": "MDM"}} for i in range(count)]


def applecare(rng: random.Random, devices: list[dict]) -> list[dict]:
    rows = []
    for d in devices:
        for _ in range(rng.choice([0, 1, 1, 2])):
            rows.append({"type": "applecare", "id": f"{d['id']}:{rng.randint(0, 9)}", "attributes": {
                "serialNumber": d["id"], "status": rng.choice(["ACTIVE", "ACTIVE", "INACTIVE"]),
                "description": rng.choice(["Limited Warranty", "AppleCare+", "AppleCare for Enterprise"]),
                "endDateTime": when(rng, 400, 400), "startDateTime": when(rng, 900)}})
    return rows


# -- serials ---------------------------------------------------------------------------------------

def corrected_serials(raw: str) -> list[str]:
    """The Swift parser's spec: split on runs of Python whitespace, ',' and ';'; uppercase ASCII a-z
    only; drop empties; dedupe keeping the first."""
    seen, out = set(), []
    for token in re.split(r"[\s,;]+", raw.strip()):
        token = "".join(c.upper() if "a" <= c <= "z" else c for c in token.strip())
        if token and token not in seen:
            seen.add(token)
            out.append(token)
    return out


def gen_serials(m: dict) -> None:
    rng = random.Random(1001)
    literal = ["", "   ", "c02x", "a,b;c d", "A a", "c02x,  C02X", "\tx\ny\r\n", "x,,;;y", "a\u00a0b", "a\u2003b",
               "a\u001cb", "a\u200bb", "ab\u0085cd", "a\u3000b", "é", "straße", "ǆx", "ıd",
               "  lead and trail  ", "dup dup DUP", "x;y,z w\nv", "a\fb\vc", "SERIAL-1 serial-1", "\ufeffab"]
    seps = [" ", ",", ";", "\t", "\n", "\r\n", ", ", "\u00a0", "\u2028", "\x1c", "\x0b", "\x0c", "  ;  "]
    alphabet = string.ascii_letters + string.digits + "-_."
    extra = ["é", "ß", "ı", "ñ", "ǆ", "և"]
    cases = []
    for raw in literal + [None] * 220:
        if raw is None:
            tokens = []
            for _ in range(rng.randint(0, 12)):
                token = "".join(rng.choices(alphabet, k=rng.randint(1, 14)))
                if rng.random() < 0.01:
                    token += rng.choice(extra)
                if tokens and rng.random() < 0.15:
                    token = rng.choice(tokens).swapcase()
                tokens.append(token)
            raw = "".join(t + rng.choice(seps) for t in tokens)
            if rng.random() < 0.3:
                raw = rng.choice(seps) + raw
        abapit = m["assign"].parse_serials(raw)
        expected = corrected_serials(raw)
        case = {"input": raw, "expected": expected}
        if abapit != expected:
            case["abapit"] = abapit
        cases.append(case)
    write("serials", {**header(1001), "python_whitespace": PY_WHITESPACE, "cases": cases})


# -- assignment plans ------------------------------------------------------------------------------

def gen_assign(m: dict) -> None:
    rng = random.Random(1002)
    cases = []
    for index in range(90):
        devices = fleet(rng, 1, 25)
        if rng.random() < 0.2:
            devices[0]["id"] = devices[0]["id"].lower()
        svcs = servers(rng, rng.randint(1, 3))
        mapping = {s["id"]: [] for s in svcs}
        for d in devices:
            if rng.random() < 0.6:
                mapping[rng.choice(svcs)["id"]].append(d["id"] if rng.random() < 0.8 else d["id"].lower())
        requested = [rng.choice(devices)["id"] for _ in range(rng.randint(0, 8))]
        requested += [fake_serial(rng) for _ in range(rng.randint(0, 2))]
        requested = [s.lower() if rng.random() < 0.3 else s for s in requested]
        raw = rng.choice([" ", ",", "\n", "; "]).join(requested)
        action = rng.choice(["assign", "unassign"] + (["move"] if index % 30 == 0 else []))
        server_id = rng.choice(svcs)["id"] if index % 25 else "unknown-service"
        call = lambda: m["assign"].plan(raw, action, server_id, copy.deepcopy(devices), svcs, mapping)  # noqa: E731
        cases.append({"input": {"raw": raw, "action": action, "server_id": server_id, "devices": devices,
                                "servers": svcs, "server_device_ids": mapping}, "expected": outcome(call)})
    write("assign_plan", {**header(1002), "cases": cases})


def gen_blueprint_relationships(m: dict) -> None:
    rng = random.Random(1003)
    cases = []
    for index in range(60):
        catalog = {f"id-{i}": f"Item {i}" for i in rng.sample(range(40), rng.randint(0, 12))}
        current = rng.sample(sorted(catalog), rng.randint(0, len(catalog))) if catalog else []
        selected = [rng.choice(sorted(catalog)) for _ in range(rng.randint(0, 6))] if catalog else []
        selected += [f"id-{rng.randint(40, 50)}" for _ in range(rng.randint(0, 2))]
        if rng.random() < 0.2:
            selected.append("")
        op = rng.choice(["add", "remove"] + (["replace"] if index % 20 == 0 else []))
        call = lambda: m["blueprint_plan"].plan_relationship(op, selected, current, catalog)  # noqa: E731
        cases.append({"input": {"op": op, "selected_ids": selected, "current_ids": current, "catalog": catalog},
                      "expected": outcome(call)})
    write("blueprint_relationship", {**header(1003), "cases": cases})


# -- reports ---------------------------------------------------------------------------------------

class FrozenDatetime(datetime):
    @classmethod
    def now(cls, tz=None):
        return FIXED_NOW if tz is not None else FIXED_NOW.replace(tzinfo=None)


def mosyle_like(rng: random.Random, serial: str | None = None) -> dict:
    family = rng.choice(["Mac", "iPhone", "iPad", "AppleTV"])
    attrs = {"productFamily": family, "deviceModel": rng.choice(MODELS[family]),
             "osVersion": rng.choice(["26.0", "26.0.1", "27.0", "18.6", "", None]),
             "lastCheckIn": when(rng, 120), "currentUser": rng.choice(["", "avery@example.com", "kai@example.com"]),
             "status": rng.choice(["enrolled", "pending", ""]), "enrolledAt": when(rng, 900),
             "lastMdmCheckIn": when(rng, 60), "lastPush": when(rng, 30)}
    sid = serial or fake_serial(rng)
    if rng.random() < 0.2:
        sid = sid.lower()
    return {"type": "orgDevices", "id": sid, "attributes": {k: v for k, v in attrs.items() if v is not None}}


AUDIT_TYPES = ["SUBSCRIPTION_CREATED", "SUBSCRIPTION_UPDATED", "SUBJECT_HAS_APPLECARE_PURCHASE_ADDED",
               "DEVICE_ADDED_TO_ORG", "DEVICE_ASSIGNED_TO_SERVER", "DEVICE_UNASSIGNED_FROM_SERVER",
               "DEVICE_IS_ERASED", "ACCOUNT_PASSWORD_CHANGED", "ROLE_CREATED", "API_ACCOUNT_KEY_REVOKED"]


def audit_events(rng: random.Random, count: int) -> list[dict]:
    events = []
    for i in range(count):
        attrs = {"type": rng.choice(AUDIT_TYPES), "eventDateTime": when(rng, 60),
                 "outcome": rng.choice(["SUCCESS", "FAILURE", ""])}
        events.append({"type": "auditEvents", "id": f"evt-{i}", "attributes": attrs})
    return events


def stats_edges() -> list[list[dict]]:
    """Hand-written device_stats fleets for what the drawn ones never reach (Phase 1b review, LOW): more than
    ten models, values Python's `or "Unknown"` reads (null, numbers, booleans), a month read in a timestamp's
    own offset across a month boundary, and the exact 30- and 90-day boundaries. Then (verifier round 1)
    whitespace-only names, which Python keeps, and NFC and NFD spellings of one name, which Counter counts
    apart; and the one deviating fleet, where Python's Counter merges `True` with `1` and `1.0`, and keeps `"5"`
    apart from `5` (see `shown`). Then (verifier round 2) `-0.0`, falsy as every zero is. Literals only, so the
    drawn cases don't move."""
    def dev(index: int, **attrs) -> dict:
        serial = f"TESTSTAT{index:04d}"
        return {"type": "orgDevices", "id": serial, "attributes": {"serialNumber": serial, **attrs}}

    # Thirteen models, ties across the tenth place: the cap, then first-seen order among equals.
    counts = [7, 6, 5, 5, 4, 3, 3, 2, 2, 2, 2, 1, 1]
    models, left = [], list(counts)
    while any(left):
        for k, n in enumerate(left):
            if n:
                models.append(f"Model {k + 1:02d}")
                left[k] -= 1
    top = [dev(i, deviceModel=name, productFamily=FAMILIES[i % len(FAMILIES)], status="ASSIGNED")
           for i, name in enumerate(models)]

    odd = [None, True, False, 0, 0.0, 5, 2.5, -1, "0", "", "Mac", "False"]
    unknown = [dev(i, productFamily=odd[i % len(odd)], status=odd[(i + 3) % len(odd)],
                   deviceModel=odd[(i + 7) % len(odd)]) for i in range(2 * len(odd))] + [dev(99)]

    # The month is the one the timestamp was written in. Each stamp below falls in another month in UTC, and
    # unevenly, so a UTC reading changes the counts; two leave the 12-month window in one reading only.
    offsets = [("2026-09-30T23:30:00-05:00", 3), ("2025-12-31T23:00:00-02:00", 2), ("2026-08-01T02:00:00+05:30", 1),
               ("2025-11-01T00:30:00+01:00", 1), ("2025-10-31T22:00:00-03:00", 2), ("2026-11-01T00:30:00+14:00", 1)]
    months = [dev(100 + i, addedToOrgDateTime=stamp, deviceModel="Mac mini (M4)", productFamily="Mac", status="UNASSIGNED")
              for i, stamp in enumerate(stamp for stamp, n in offsets for _ in range(n))]

    def ago(days: int, delta: timedelta = timedelta(0), hours: int = 0) -> str:
        return (FIXED_NOW - timedelta(days=days) + delta).astimezone(timezone(timedelta(hours=hours))).isoformat()

    edges = [ago(30), ago(30, hours=2), ago(30, timedelta(seconds=-1)), ago(30, timedelta(microseconds=-1)),
             ago(30, timedelta(microseconds=1)), ago(90), ago(90, hours=-7), ago(90, timedelta(seconds=-1)),
             ago(0), ago(-1)]
    edges = [stamp.replace("+00:00", "Z") if i % 2 == 0 else stamp for i, stamp in enumerate(edges)]
    boundary = [dev(200 + i, addedToOrgDateTime=stamp, deviceModel="iPhone 16", productFamily="iPhone", status="ASSIGNED")
                for i, stamp in enumerate(edges)]
    blank_or_nfd = [("Caf\u00e9", " ", "\u3000"), ("Cafe\u0301", " ", "ASSIGNED"), ("Caf\u00e9", "\t", "e\u0301"),
                    (" ", "Mac", "\u00e9"), ("\u00a0", "Mac", "\u00e9"), (" ", "Mac", "e\u0301")]
    names = [dev(300 + i, deviceModel=model, productFamily=family, status=status)
             for i, (model, family, status) in enumerate(blank_or_nfd)]
    merged = [(True, "5", 2.5), (1, 5, "2.5"), (True, 5, 2.5), ("True", "5", None), (1.0, "5", 0)]
    quirks = [dev(400 + i, productFamily=family, status=status, deviceModel=model)
              for i, (family, status, model) in enumerate(merged)]
    # Verifier round 2: -0.0 is falsy too, so Unknown (a text test for "0" and "0.0" kept it as a name).
    zeros = [dev(500 + i, productFamily=family, status=status, deviceModel=model)
             for i, (family, status, model) in enumerate([(-0.0, "ASSIGNED", -0.0), ("Mac", -0.0, "Mac mini (M4)"),
                                                           (-0.0, 0.0, 0), ("Mac", "ASSIGNED", "Mac mini (M4)")])]
    return [top, unknown, months, boundary, top + unknown + months + boundary, names, quirks, zeros]


STAT_FIELDS = ("productFamily", "status", "deviceModel")


def shown(devices: list[dict]) -> list[dict]:
    """The fleet with each breakdown value as the dashboard shows it, `str(value)` (a falsy one stays, for
    `or "Unknown"`): the corrected device_stats counts names. abapit's Counter keys by value, so `True`, `1`
    and `1.0` are one row and `"5"` and `5` two rows named alike (a listed deviation, verifier round 1)."""
    out = copy.deepcopy(devices)
    for device in out:
        attributes = device.get("attributes", {})
        for field in STAT_FIELDS:
            value = attributes.get(field)
            if value and not isinstance(value, str):
                attributes[field] = str(value)
    return out


def named(result: dict) -> dict:
    """A device_stats outcome with each tally's name as `str` shows it: what the dashboard displays."""
    out = copy.deepcopy(result)
    for key in ("by_family", "by_status", "top_models"):
        if "ok" in out:
            out["ok"][key] = [[name if isinstance(name, str) else str(name), count] for name, count in out["ok"][key]]
    return out


def as_text(attributes: dict | None, keys: tuple) -> dict | None:
    """A copy of `attributes` with each truthy value under `keys` that isn't a string as `str(value)`."""
    if not isinstance(attributes, dict):
        return attributes
    out = copy.deepcopy(attributes)
    for key in keys:
        if out.get(key) and not isinstance(out[key], str):
            out[key] = str(out[key])
    return out


def with_text(items: list[dict] | None, keys: tuple) -> list[dict] | None:
    """Devices or audit events with `as_text` over each one's attributes."""
    if items is None:
        return None
    return [{**item, "attributes": as_text(item.get("attributes"), keys)} if "attributes" in item else item for item in items]


TIMELINE_ABM_DATES = ("orderDateTime", "addedToOrgDateTime")
TIMELINE_MOSYLE_DATES = ("enrolledAt", "lastMdmCheckIn", "lastPush", "lastCheckIn")


def corrected_stale(reports, devices: list[dict], days: int) -> dict:
    """mosyle_stale_devices where a check-in that isn't a string is no date: the device never checked in, and its row keeps
    the value as it came. abapit's `parse_iso` raised on it (`.replace` on a number) and lost the report."""
    blank = copy.deepcopy(devices)
    raw = {}
    for index, device in enumerate(blank):
        attributes = device.get("attributes", {})
        value = attributes.get("lastCheckIn")
        if value and not isinstance(value, str):
            raw[index] = value
            attributes["lastCheckIn"] = f"not a date {index}"
    result = reports.mosyle_stale_devices(blank, days, now=FIXED_NOW)
    for row in result["rows"]:
        for index, value in raw.items():
            if row["lastCheckIn"] == f"not a date {index}":
                row["lastCheckIn"] = value
    return result


AUDIT_FLOOR = datetime.min.replace(tzinfo=timezone.utc)
MISSING = object()


def corrected_audit_digest(reports, events: list[dict], types: tuple) -> dict:
    """abapit's audit_digest with its listed deviations. abapit sorts by the `eventDateTime` string, which puts
    `T09:00:00-08:00` (17:00 UTC) after `T16:00:00Z`, `T08:00:00Z` before `T08:00:00.5Z` and `not a date` first;
    this sorts by the instant `parse_iso` reads, newest first. Equal instants, however they are spelled, keep their
    input order (Python's sort is stable, `reverse` too), and an event with no date it can read (missing, null,
    empty, not a date, not a string) goes after every dated one, in input order. An event whose attributes aren't
    an object, or whose type isn't a string, is no row: abapit raised on both and lost the whole list. The counts
    are `Counter.most_common` over the rows in that order, as abapit's are over its own."""
    wanted = set(types)

    def attributes(event: dict) -> dict:
        value = event.get("attributes")
        return value if isinstance(value, dict) else {}

    def kind(event: dict):
        value = attributes(event).get("type")
        return value if isinstance(value, str) else None

    def instant(event: dict):
        value = attributes(event).get("eventDateTime")
        return reports.parse_iso(value) if isinstance(value, str) else None

    rows = [event for event in events if kind(event) in wanted]
    rows.sort(key=lambda event: (instant(event) is not None, instant(event) or AUDIT_FLOOR), reverse=True)
    counts = Counter(kind(event) for event in rows)
    return {"rows": rows, "counts": counts.most_common(), "total": len(rows), "scanned": len(events)}


def audit_edges() -> list[tuple[str, list[dict]]]:
    """Hand-written audit_digest lists for what the drawn ones never reach (their stamps are all UTC): instants
    written in mixed offsets and with fractional seconds, where abapit's string sort is wrong; every way an event
    can lack a date; events without attributes, or with attributes or a type of another shape; types outside the
    set, abapit's wrong demo names (defect 12) and future ones; and ties: one instant spelled five ways, counts
    whose tie order is the rows' order and not the input's, and one stamp shared by six events, where abapit is
    right. Literals only, so the drawn cases don't move."""
    def events(rows: list) -> list[dict]:
        """`(type, stamp)` pairs (MISSING as the stamp: no eventDateTime), or the attributes themselves (an object,
        None, or MISSING: no attributes key)."""
        out = []
        for index, row in enumerate(rows):
            event = {"type": "auditEvents", "id": f"evt-edge-{index:02d}"}
            if isinstance(row, tuple):
                kind, stamp = row
                event["attributes"] = {"type": kind} if stamp is MISSING else {"type": kind, "eventDateTime": stamp}
            elif row is not MISSING:
                event["attributes"] = row
            out.append(event)
        return out

    offsets = [("SUBSCRIPTION_CREATED", "2026-10-10T09:00:00-08:00"), ("SUBSCRIPTION_UPDATED", "2026-10-10T16:00:00Z"),
               ("SUBSCRIPTION_DELETED", "2026-10-11T00:30:00+09:00"),
               ("SUBJECT_HAS_APPLECARE_PURCHASE_ADDED", "2026-10-10T20:00:00+05:30"),
               ("SUBSCRIPTION_CREATED", "2026-10-10T14:45:00+00:00"),
               ("SUBJECT_HAS_ICLOUD_STORAGE_PURCHASE_REMOVED", "2026-10-09T23:59:59-14:00"),
               ("SUBSCRIPTION_UPDATED", "20261010T180000Z")]
    fractions = [("DEVICE_ADDED_TO_ORG", "2026-10-12T08:00:00Z"), ("DEVICE_ASSIGNED_TO_SERVER", "2026-10-12T08:00:00.5Z"),
                 ("DEVICE_IS_ERASED", "2026-10-12T08:00:00.25Z"), ("DEVICE_ADDED_TO_ORG", "2026-10-12T08:00:00.250001Z"),
                 ("DEVICE_REMOVED_FROM_ORG", "2026-10-12T08:00:00.999999+00:00"),
                 ("DEVICE_UNASSIGNED_FROM_SERVER", "2026-10-12T08:00:01Z"),
                 ("DEVICE_ASSIGNED_TO_SERVER", "2026-10-12T08:00:00.1234567Z"), ("DEVICE_IS_ERASED", "2026-10-12T08:00:00,75Z"),
                 ("DEVICE_ADDED_TO_ORG", "2026-10-12T08:00:00.000000Z")]
    undated = [("SUBSCRIPTION_CREATED", MISSING), ("SUBSCRIPTION_UPDATED", None), ("SUBSCRIPTION_DELETED", ""),
               ("SUBSCRIPTION_CREATED", "not a date"), ("SUBSCRIPTION_UPDATED", "2026-10-14T10:00:00Z"),
               ("SUBSCRIPTION_CREATED", "2026-13-01T00:00:00Z"), ("SUBSCRIPTION_DELETED", "2026-10-14"),
               ("SUBJECT_HAS_APPLECARE_PURCHASE_REMOVED", "2026-10-14T10:00:00ZZ"),
               ("SUBSCRIPTION_UPDATED", "2026-10-13T23:00:00-02:00")]
    # abapit compares a number, a list or an object with a string and raises TypeError.
    not_strings = [("DEVICE_ADDED_TO_ORG", 20261012), ("DEVICE_IS_ERASED", "2026-10-12T08:00:00Z"),
                   ("DEVICE_ASSIGNED_TO_SERVER", ["2026-10-12T09:00:00Z"]), ("DEVICE_ADDED_TO_ORG", "2026-10-12T07:00:00Z"),
                   ("DEVICE_REMOVED_FROM_ORG", {"at": "2026-10-12T10:00:00Z"})]
    shapes = [MISSING, {}, {"type": None, "eventDateTime": "2026-10-12T08:00:00Z"},
              {"type": 5, "eventDateTime": "2026-10-12T09:00:00Z"}, {"eventDateTime": "2026-10-12T10:00:00Z"},
              {"type": "DEVICE_IS_ERASED", "eventDateTime": "2026-10-12T06:00:00Z"}, MISSING,
              {"type": "DEVICE_ADDED_TO_ORG", "eventDateTime": "2026-10-12T07:00:00Z", "outcome": "FAILURE"}]
    # abapit: `None.get` raises AttributeError; a list type is unhashable, so `in set` raises TypeError.
    null_attributes = [{"type": "DEVICE_IS_ERASED", "eventDateTime": "2026-10-12T06:00:00Z"}, None,
                       {"type": "DEVICE_ADDED_TO_ORG", "eventDateTime": "2026-10-12T07:00:00Z"}]
    list_type = [{"type": ["DEVICE_IS_ERASED"], "eventDateTime": "2026-10-12T06:00:00Z"},
                 {"type": {"name": "DEVICE_IS_ERASED"}, "eventDateTime": "2026-10-12T05:00:00Z"},
                 {"type": "DEVICE_IS_ERASED", "eventDateTime": "2026-10-12T07:00:00Z"}]
    outside_lifecycle = [(kind, f"2026-10-12T{hour:02d}:00:00Z") for hour, kind in enumerate([
        "SUBSCRIPTION_CREATED", "DEVICE_ADDED_TO_ORG", "ROLE_CREATED", "API_ACCOUNT_KEY_REVOKED", "DEVICE_IS_LOCKED",
        "DEVICE_ADDED_TO_ORG_V2", "device_added_to_org", "DEVICE_ADDED_TO_ORG ", " DEVICE_ADDED_TO_ORG", "",
        "DEVICE_ASSIGNED_TO_MDM", "DEVICE_UNASSIGNED_FROM_MDM", "DEVICE_ASSIGNED_TO_SERVER", "CONFIG_SETTINGS_UPDATED"])]
    outside_subscriptions = [(kind, f"2026-10-13T{hour:02d}:30:00Z") for hour, kind in enumerate([
        "SUBSCRIPTION_RENEWED", "SUBSCRIPTION_UPDATED", "SUBJECT_HAS_APPLECARE_PURCHASE_UPDATED", "DEVICE_ADDED_TO_ORG",
        "TERMS_ACCEPTED", "SUBSCRIPTION_CREATED", "subscription_created", "SUBSCRIPTION", "SUBJECT_HAS_ICLOUD_STORAGE"])]
    one_instant = [("SUBSCRIPTION_UPDATED", "2026-10-13T10:00:00Z"), ("SUBSCRIPTION_CREATED", "2026-10-13T12:00:00+02:00"),
                   ("SUBSCRIPTION_DELETED", "2026-10-13T10:00:00.000Z"), ("SUBSCRIPTION_CREATED", "2026-10-13T05:00:00-05:00"),
                   ("SUBSCRIPTION_UPDATED", "2026-10-13T10:00:00+00:00"), ("SUBSCRIPTION_DELETED", "2026-10-13T11:00:00Z"),
                   ("SUBJECT_HAS_ICLOUD_STORAGE_PURCHASE_ADDED", "2026-10-13T09:00:00.000001Z"),
                   ("SUBJECT_HAS_ICLOUD_STORAGE_PURCHASE_ADDED", "2026-10-13T10:00:00.000001+01:00")]
    one_stamp = [(kind, "2026-10-15T07:30:00Z") for kind in [
        "DEVICE_IS_ERASED", "DEVICE_ADDED_TO_ORG", "DEVICE_IS_ERASED", "DEVICE_REMOVED_FROM_ORG", "DEVICE_ADDED_TO_ORG",
        "DEVICE_REMOVED_FROM_ORG"]] + [("DEVICE_ASSIGNED_TO_SERVER", "2026-10-15T07:29:59Z")]
    return [("SUBSCRIPTION_EVENTS", events(offsets)), ("DEVICE_LIFECYCLE_EVENTS", events(fractions)),
            ("SUBSCRIPTION_EVENTS", events(undated)), ("DEVICE_LIFECYCLE_EVENTS", events(not_strings)),
            ("DEVICE_LIFECYCLE_EVENTS", events(shapes)), ("DEVICE_LIFECYCLE_EVENTS", events(null_attributes)),
            ("DEVICE_LIFECYCLE_EVENTS", events(list_type)), ("DEVICE_LIFECYCLE_EVENTS", events(outside_lifecycle)),
            ("SUBSCRIPTION_EVENTS", events(outside_subscriptions)), ("SUBSCRIPTION_EVENTS", events(one_instant)),
            ("DEVICE_LIFECYCLE_EVENTS", events(one_stamp))]


def mosyle_edges() -> dict:
    """Hand-written, drawing nothing (so the drawn cases after them don't move): what the drawn fleets of the Mosyle reports
    never reach. Reconciliation: serials joined after Python's strip() and upper() (an ideographic space, `ß` to `SS`, a
    dotless i), a later device with the same key replacing an earlier one, NFC and NFD spellings as two serials, a
    whitespace-only serial as none, Apple's falsy family or model giving way to Mosyle's, a null and a numeric status kept as
    they came, code-point order, and rates that need Python's round (1/8, 3/16, 1/3, 2/3). Posture: a version spelled
    Unknown, ties ordered by code points (`10.0` before `9.0`), NFC and NFD versions, an empty fleet, a 3/16 share. Stale:
    exactly the threshold, a microsecond short of it, an offset, a naive date, a check-in ahead of now, unreadable dates
    and equal ages in their input order. Timeline: equal dates in their input order, a missing type, falsy outcomes, and
    title() over digits, `ß`, accents and a combining mark."""
    def dev(serial, **attrs):
        return {"type": "orgDevices", "id": serial, "attributes": attrs}
    reconcile = [
        ([dev("  c02abc\u3000", status="ASSIGNED", productFamily="", deviceModel=None, addedToOrgDateTime="2024-01-02"),
          dev("C02ABC", status="UNASSIGNED", productFamily="", deviceModel="", addedToOrgDateTime="2025-01-02"),
          dev("stra\u00dfe1", status=None), dev("C02\u00c9X", status="ASSIGNED", productFamily="Mac"), dev("\t"),
          dev("Zeta"), dev("alpha"), dev("\u00e9clair"), dev("\u0131d", status="ASSIGNED")],
         [dev("c02abc", status="enrolled", productFamily="Mac", deviceModel="Mac mini (M4)", osVersion="27.0",
              lastCheckIn="2026-10-01", currentUser="kai@example.com"),
          dev("STRASSE1", status="pending", productFamily="iPhone"), dev("C02E\u0301X", status=2), dev(""),
          dev("ID", status="enrolled"), dev("id ", status="pending", osVersion=None), dev("beta"), dev("Beta")]),
        ([], []),
        ([dev(f"TIE{n:02}") for n in range(1, 11)], [dev(f"TIE{n:02}") for n in range(1, 4)] + [dev(f"TIEM{n:02}") for n in range(1, 7)]),
        ([dev("ONE")], [dev("ONE")] + [dev(f"M{n}") for n in range(7)]),
        ([dev("A1"), dev("A2")], [dev("A1")]),
        ([dev("A1")], [dev("A1"), dev("A2")]),
        # The author's mutants: Python's upper() is Unicode 15's, so a Garay letter (16.0) has no capital there and its two
        # spellings stay two serials; and NFC and NFD spellings in one bucket sort by code point (`C02E` + U+0301 before
        # `C02F` before `C02` + U+00C9), where Swift's `String <` holds the two spellings equal.
        ([dev("G\U00010D70X"), dev("C02\u00c9X"), dev("C02FX"), dev("C02E\u0301X")], [dev("G\U00010D50X")]),
    ]
    def mdev(serial, version=..., **attrs):
        if version is not ...:
            attrs["osVersion"] = version
        return dev(serial, **attrs)
    posture = [
        [mdev("A", "Unknown"), mdev("B"), mdev("C", ""), mdev("D", "10.0"), mdev("E", "9.0"), mdev("F", "10.0"), mdev("G", "9.0"),
         mdev("H", "Caf\u00e9"), mdev("I", "Cafe\u0301"), mdev("J", None)],
        [],
        [mdev(f"S{n}", "27.0" if n < 3 else "26.0") for n in range(16)],
        [mdev("A", "1"), mdev("B", "2"), mdev("C", "3"), mdev("D", "4"), mdev("E", "5"), mdev("F", "6"), mdev("G", "7"), mdev("H", "7")],
    ]
    stale = [(
        [dev("EDGE", lastCheckIn="2026-09-16T12:00:00Z"), dev("SHORT", lastCheckIn="2026-09-16T12:00:00.000001Z"),
         dev("OFFSET", lastCheckIn="2026-09-16T17:30:00+05:30"), dev("NAIVE", lastCheckIn="2026-09-16"),
         dev("AHEAD", lastCheckIn="2026-10-17T00:00:00Z"), dev("NEVER1"), dev("NEVER2", lastCheckIn=""),
         dev("BAD", lastCheckIn="not a date"), dev("OLD1", lastCheckIn="2026-01-01T00:00:00Z"),
         dev("OLD2", lastCheckIn="2026-01-01T06:00:00Z"), dev("NULL", lastCheckIn=None)], days)
        for days in (0, 1, 30, 31)]
    def event(type_=..., when=None, outcome=...):
        attrs = {"eventDateTime": when}
        if type_ is not ...:
            attrs["type"] = type_
        if outcome is not ...:
            attrs["outcome"] = outcome
        return {"type": "auditEvents", "id": f"evt-{when}", "attributes": attrs}
    timeline = [
        ({"orderDateTime": "2026-01-01", "addedToOrgDateTime": "2026-01-01"},
         {"enrolledAt": "2026-01-01", "lastMdmCheckIn": "", "lastPush": None, "lastCheckIn": "2026-01-02"},
         [event(when="2026-01-01"), event("DEVICE_ADDED_TO_ORG", "2026-01-01", None), event("IPHONE1X_ADDED", "2026-01-03", 0),
          event("device_added", "2026-01-04", "  \u00b7 x \u00b7"), event("\u00c9V\u00c9NEMENT_\u00df", "2026-01-05", "SUCCESS"),
          event("A_\u0301B", "2026-01-06", "FAILURE"), event("X", "2026-01-07", "\u00b7"),
          # An uncased letter before a capital: title() keeps the capital (Hebrew alef is alphabetic, not cased).
          event("\u05d0B_C", "2026-01-08", "SUCCESS")]),
        (None, None, None),
        ({}, {}, []),
    ]
    return {"reconcile": reconcile, "posture": posture, "stale": stale, "timeline": timeline}


FLEET_AGE_DEVIATIONS = 2   # the hand-written fleets with a device ordered more than 365 days ahead


def gen_reports(m: dict) -> None:
    reports = m["reports"]
    reports.datetime = FrozenDatetime  # device_stats reads datetime.now() itself
    rng = random.Random(1004)
    cases = []
    fleet_labels: list = []

    def add(function, args, call):
        cases.append({"function": function, "input": args, "expected": outcome(call)})

    for _ in range(25):
        devices = fleet(rng, 0, 40)
        add("device_stats", {"devices": devices}, lambda: reports.device_stats(devices))
    for devices in stats_edges():
        add("device_stats", {"devices": devices}, lambda: reports.device_stats(devices))
        corrected = outcome(lambda: reports.device_stats(shown(devices)))
        if "ok" not in cases[-1]["expected"] or "ok" not in corrected:
            raise SystemExit(f"device_stats refused a hand-written case: {cases[-1]['expected']}")
        # Only a fleet whose rows read differently deviates; the others keep abapit's output byte for byte.
        if named(cases[-1]["expected"]) != corrected:
            cases[-1]["abapit"], cases[-1]["expected"] = cases[-1]["expected"], corrected
    for _ in range(20):
        devices = fleet(rng, 0, 20)
        svcs = servers(rng, rng.randint(0, 3))
        mapping = {s["id"]: [d["id"] for d in devices if rng.random() < 0.4] + ([fake_serial(rng)] if rng.random() < 0.3 else [])
                   for s in svcs}
        add("assignment_summary", {"devices": devices, "servers": svcs, "server_device_ids": mapping},
            lambda: reports.assignment_summary(devices, svcs, mapping))
    # Hand-written, drawing nothing (verifier round 1): serials are sets by code point, so NFC and NFD spellings
    # of one serial are two devices, and a service listing one twice counts it once.
    nfc, nfd = "C02\u00c9X", "C02E\u0301X"
    devices = [{"type": "orgDevices", "id": serial, "attributes": {"serialNumber": serial}} for serial in (nfc, nfd, "", "TEST1")]
    svcs = [{"type": "mdmServers", "id": "SVC1", "attributes": {"serverName": "Mosyle"}},
            {"type": "mdmServers", "id": "SVC2", "attributes": {"serverName": "Jamf"}}]
    mapping = {"SVC1": [nfd, nfd, "TEST1"], "SVC2": [nfd, "GONE1"]}
    add("assignment_summary", {"devices": devices, "servers": svcs, "server_device_ids": mapping},
        lambda: reports.assignment_summary(devices, svcs, mapping))
    # Verifier round 2: one service lists both spellings of a serial (two devices to Python's set), and the
    # unassigned ones sort by code point, which puts an ASCII serial between an NFD and an NFC spelling.
    nfc_n, nfd_n = "C02\u00d1Y", "C02N\u0303Y"
    devices2 = [{"type": "orgDevices", "id": serial, "attributes": {"serialNumber": serial}}
                for serial in (nfc, "C02F", nfd, nfc_n, nfd_n, "TEST3")]
    svcs2 = [{"type": "mdmServers", "id": "SVC3", "attributes": {"serverName": "Mosyle"}}]
    mapping2 = {"SVC3": [nfc_n, nfd_n, nfc_n, "TEST3"]}
    add("assignment_summary", {"devices": devices2, "servers": svcs2, "server_device_ids": mapping2},
        lambda: reports.assignment_summary(devices2, svcs2, mapping2))
    for _ in range(20):
        devices = fleet(rng, 0, 20)
        care = applecare(rng, devices) + applecare(rng, fleet(rng, 0, 3))
        days = rng.choice([0, 30, 90, 365])
        add("coverage_report", {"applecare_items": care, "devices": devices, "days": days},
            lambda: reports.coverage_report(care, devices, days, now=FIXED_NOW))
    for care, devices, days in coverage_edges():
        add("coverage_report", {"applecare_items": care, "devices": devices, "days": days},
            lambda: reports.coverage_report(care, devices, days, now=FIXED_NOW))
    for _ in range(20):
        devices = fleet(rng, 0, 25)
        care = applecare(rng, devices) if rng.random() < 0.7 else None
        years = rng.choice([1, 3, 4, 5])
        add("fleet_age_report", {"devices": devices, "applecare_items": care, "years": years},
            lambda: reports.fleet_age_report(devices, care, years, now=FIXED_NOW))
        fleet_labels.append(None)
    for label, devices, care, years in fleet_age_edges():
        add("fleet_age_report", {"devices": devices, "applecare_items": care, "years": years},
            lambda: reports.fleet_age_report(devices, care, years, now=FIXED_NOW))
        fleet_labels.append(label)
    # Every fleet-age case, drawn or hand-written, is held to the corrected output: only a case labelled "future"
    # (a device ordered more than 365 days ahead) deviates, and then abapit's output is kept beside it.
    fleet_cases = [c for c in cases if c["function"] == "fleet_age_report"]
    for case, label in zip(fleet_cases, fleet_labels, strict=True):
        i = case["input"]
        corrected = outcome(lambda: corrected_fleet_age(reports, i["devices"], i["applecare_items"], i["years"]))
        if "ok" not in case["expected"] or "ok" not in corrected:
            raise SystemExit(f"fleet_age_report refused a case ({label}): {case['expected']}")
        if case["expected"] != corrected:
            case["abapit"], case["expected"] = case["expected"], corrected
        if (label is not None and "future" in label) != ("abapit" in case):
            raise SystemExit(f"fleet_age_report {label!r}: the future-order correction no longer holds "
                             f"(abapit's output {'differs' if 'abapit' in case else 'matches'} the corrected one)")
        if "abapit" in case:
            buckets = dict(case["expected"]["ok"]["buckets"])
            wrong = dict(case["abapit"]["ok"]["buckets"])
            if buckets["4+ yrs"] >= wrong["4+ yrs"] or buckets["< 1 yr"] <= wrong["< 1 yr"]:
                raise SystemExit(f"fleet_age_report {label!r}: a future order must move from '4+ yrs' to '< 1 yr'")
    if sum(1 for c in fleet_cases if "abapit" in c) != FLEET_AGE_DEVIATIONS:
        raise SystemExit("fleet_age_report: the number of deviating cases changed")
    def audit_case(events: list[dict], which: str) -> None:
        types = getattr(reports, which)
        add("audit_digest", {"events": events, "types": which}, lambda: reports.audit_digest(events, types))
        corrected = outcome(lambda: corrected_audit_digest(reports, events, types))
        if "ok" not in corrected:
            raise SystemExit(f"the corrected audit_digest refused a case: {corrected}")
        # Only a list abapit orders, counts or reads differently deviates; the others keep abapit's output.
        if cases[-1]["expected"] != corrected:
            cases[-1]["abapit"], cases[-1]["expected"] = cases[-1]["expected"], corrected

    for _ in range(15):
        events = audit_events(rng, rng.randint(0, 30))
        audit_case(events, rng.choice(["SUBSCRIPTION_EVENTS", "DEVICE_LIFECYCLE_EVENTS"]))
    for which, events in audit_edges():
        audit_case(events, which)
    for _ in range(20):
        shared = [fake_serial(rng) for _ in range(rng.randint(0, 10))]
        abm = [device(rng, s) for s in shared if rng.random() < 0.8] + fleet(rng, 0, 6)
        mosyle = [mosyle_like(rng, s) for s in shared if rng.random() < 0.8] + [mosyle_like(rng) for _ in range(rng.randint(0, 6))]
        if rng.random() < 0.2:
            abm.append({"type": "orgDevices", "id": "", "attributes": {}})
        add("reconcile_enrollments", {"abm_devices": abm, "mosyle_devices": mosyle},
            lambda: reports.reconcile_enrollments(abm, mosyle))
    for abm, mosyle in mosyle_edges()["reconcile"]:
        add("reconcile_enrollments", {"abm_devices": abm, "mosyle_devices": mosyle},
            lambda: reports.reconcile_enrollments(abm, mosyle))
    for _ in range(20):
        abm = device(rng)["attributes"] if rng.random() < 0.8 else None
        mosyle = mosyle_like(rng)["attributes"] if rng.random() < 0.8 else None
        events = audit_events(rng, rng.randint(0, 5)) if rng.random() < 0.7 else None
        add("device_timeline", {"abm_attrs": abm, "mosyle_attrs": mosyle, "audit_events": events},
            lambda: reports.device_timeline(abm, mosyle, events))
    for abm, mosyle, events in mosyle_edges()["timeline"]:
        add("device_timeline", {"abm_attrs": abm, "mosyle_attrs": mosyle, "audit_events": events},
            lambda: reports.device_timeline(abm, mosyle, events))
    # A listed deviation, hand-written and drawing nothing : dates that aren't strings. abapit sorts the
    # dates as they came and raises when a number meets a string; the corrected timeline reads each by its text.
    abm = {"orderDateTime": "2026-01-01", "addedToOrgDateTime": 20260102}
    mosyle = {"enrolledAt": "2026-01-03", "lastPush": 1700000000, "lastCheckIn": 0, "lastMdmCheckIn": 2026.5}
    events = [{"type": "auditEvents", "id": "evt-number", "attributes": {"type": "DEVICE_ADDED_TO_ORG", "eventDateTime": 1700000001}}]
    add("device_timeline", {"abm_attrs": abm, "mosyle_attrs": mosyle, "audit_events": events},
        lambda: reports.device_timeline(abm, mosyle, events))
    corrected = outcome(lambda: reports.device_timeline(as_text(abm, TIMELINE_ABM_DATES), as_text(mosyle, TIMELINE_MOSYLE_DATES),
                                                        with_text(events, ("eventDateTime",))))
    if "error" not in cases[-1]["expected"] or "ok" not in corrected:
        raise SystemExit(f"the device_timeline deviation case moved: {cases[-1]['expected']} / {corrected}")
    cases[-1]["abapit"], cases[-1]["expected"] = cases[-1]["expected"], corrected
    for _ in range(15):
        devices = [mosyle_like(rng) for _ in range(rng.randint(0, 30))]
        add("mosyle_os_breakdown", {"devices": devices}, lambda: reports.mosyle_os_breakdown(devices))
    for devices in mosyle_edges()["posture"]:
        add("mosyle_os_breakdown", {"devices": devices}, lambda: reports.mosyle_os_breakdown(devices))
    # A listed deviation, hand-written and drawing nothing : versions sent as numbers. abapit's Counter
    # keys by value (`26` and `26.0` one row, `"26"` and `"26.0"` two more); the corrected report counts the name shown.
    devices = [{"type": "orgDevices", "id": f"NUM{index}", "attributes": {"osVersion": version}}
               for index, version in enumerate([26, 26.0, "26", "26.0", 0, None])]
    add("mosyle_os_breakdown", {"devices": devices}, lambda: reports.mosyle_os_breakdown(devices))
    corrected = outcome(lambda: reports.mosyle_os_breakdown(with_text(devices, ("osVersion",))))
    if "ok" not in cases[-1]["expected"] or "ok" not in corrected or cases[-1]["expected"] == corrected:
        raise SystemExit(f"the mosyle_os_breakdown deviation case moved: {cases[-1]['expected']} / {corrected}")
    cases[-1]["abapit"], cases[-1]["expected"] = cases[-1]["expected"], corrected
    for _ in range(15):
        devices = [mosyle_like(rng) for _ in range(rng.randint(0, 25))]
        days = rng.choice([0, 7, 30, 90])
        add("mosyle_stale_devices", {"devices": devices, "days": days},
            lambda: reports.mosyle_stale_devices(devices, days, now=FIXED_NOW))
    for devices, days in mosyle_edges()["stale"]:
        add("mosyle_stale_devices", {"devices": devices, "days": days},
            lambda: reports.mosyle_stale_devices(devices, days, now=FIXED_NOW))
    # A listed deviation, hand-written and drawing nothing : a check-in that isn't a string. abapit's
    # `parse_iso` raises on it; the corrected report counts the device as never checked in and keeps the value as it came.
    devices = [{"type": "orgDevices", "id": "NUMBER", "attributes": {"lastCheckIn": 1700000000}},
               {"type": "orgDevices", "id": "LIST", "attributes": {"lastCheckIn": ["2026-01-01"]}},
               {"type": "orgDevices", "id": "OLD", "attributes": {"lastCheckIn": "2026-01-01T00:00:00Z"}},
               {"type": "orgDevices", "id": "NEW", "attributes": {"lastCheckIn": "2026-10-16T00:00:00Z"}}]
    add("mosyle_stale_devices", {"devices": devices, "days": 30},
        lambda: reports.mosyle_stale_devices(devices, 30, now=FIXED_NOW))
    corrected = outcome(lambda: corrected_stale(reports, devices, 30))
    if "error" not in cases[-1]["expected"] or "ok" not in corrected:
        raise SystemExit(f"the mosyle_stale_devices deviation case moved: {cases[-1]['expected']} / {corrected}")
    cases[-1]["abapit"], cases[-1]["expected"] = cases[-1]["expected"], corrected
    for value in ["2024-03-01T10:00:00Z", "2024-03-01T10:00:00.123Z", "2024-03-01T10:00:00+00:00",
                  "2024-03-01T10:00:00.123456+02:00", "2024-03-01", "2024-03-01T10:00", "2024-03-01 10:00:00",
                  "20240301", "2024-03-01T10:00:00", "2024-13-01", "", None, "not a date", "2024-03-01T10:00:00ZZ",
                  "2024-03-01T24:00:00Z", "2024-W09", "2024-03-01T10:00:00.5Z", "  2024-03-01  ",
                  "2024-03-01T10:00:00,5Z", "2024-03-01T10", "2024-03-01T1000", "2024-03-01T10:00:00.1234567Z",
                  "2024-03-01T10:00:00+0530", "2024-03-01T10:00:00+05", "2024-03-01T10:00:00-00:00", "2024-03",
                  "2024-03-01T10:00:00 +00:00", "2024-02-29", "2023-02-29", "2024-03-01T10:00:60Z",
                  "2024-03-01T10:00:00+24:00", "2024-03-01T23:59:59.999999-12:00", "0001-01-01", "9999-12-31T23:59:59Z"]:
        parsed = reports.parse_iso(value)
        abapit = parsed.isoformat() if parsed else None
        # Python 3.11+ reads ISO week dates and a space before the offset; neither appears in Apple's or
        # Mosyle's data, and the Swift parser refuses both (a listed deviation).
        corrected = None if isinstance(value, str) and ("W" in value or " +" in value) else abapit
        case = {"function": "parse_iso", "input": {"value": value}, "expected": {"ok": corrected}}
        if corrected != abapit:
            case["abapit"] = {"ok": abapit}
        cases.append(case)
    for _ in range(10):
        attrs = rng.choice([{"deviceModel": "iPhone 16"}, {"name": "Sales"}, {"serverName": "Mosyle", "name": ""},
                            {"managedAppleAccount": "avery@example.com"}, {"description": "AppleCare+"}, {},
                            {"deviceModel": "", "name": None, "description": 0}, {"name": 5}])
        cases.append({"function": "item_label", "input": {"attributes": attrs},
                      "expected": {"ok": m["history"].item_label(attrs)}})
    # abapit's two audit type sets, in its order: the Swift views' sets are held to them.
    audit_types = {name: list(getattr(reports, name)) for name in ("SUBSCRIPTION_EVENTS", "DEVICE_LIFECYCLE_EVENTS")}
    write("reports", {**header(1004), "audit_types": audit_types, "cases": cases})


def ago(days: float = 0, hours: float = 0, seconds: float = 0) -> str:
    """FIXED_NOW minus an offset, as Apple writes it (negative: in the future)."""
    return (FIXED_NOW - timedelta(days=days, hours=hours, seconds=seconds)).strftime("%Y-%m-%dT%H:%M:%SZ")


def demo_device(serial, **attrs) -> dict:
    return {"type": "orgDevices", "id": serial, "attributes": {"serialNumber": serial, **attrs}}


def demo_care(serial, status="ACTIVE", end=..., **attrs) -> dict:
    body = {"serialNumber": serial, "status": status, **attrs}
    if end is not ...:
        body["endDateTime"] = end
    return {"type": "applecare", "id": f"{serial}:0", "attributes": body}


def coverage_edges() -> list[tuple[list[dict], list[dict], int]]:
    """Hand-written coverage cases, drawing nothing. now is 2026-10-16T12:00:00Z."""
    d = [demo_device(f"DEMO{i:04d}") for i in range(1, 9)]
    cutoff30 = ago(days=-30)
    return [
        # the window is closed at both ends: end == now and end == cutoff count, a second either side doesn't
        ([demo_care("DEMO0001", end=ago()), demo_care("DEMO0002", end=cutoff30),
          demo_care("DEMO0003", end=ago(days=-30, seconds=-1)), demo_care("DEMO0004", end=ago(seconds=1))], d[:4], 30),
        ([demo_care("DEMO0001", end=ago())], d[:1], 30),
        ([demo_care("DEMO0002", end=cutoff30)], d[1:2], 30),
        ([demo_care("DEMO0003", end=ago(days=-30, seconds=-1))], d[2:3], 30),
        ([demo_care("DEMO0004", end=ago(seconds=1))], d[3:4], 30),
        # days=0: only an end of exactly now is in the window
        ([demo_care("DEMO0001", end=ago()), demo_care("DEMO0002", end=ago(seconds=-1)),
          demo_care("DEMO0003", end=ago(seconds=1))], d[:3], 0),
        # an end with no zone reads as UTC (a date alone is midnight UTC); an offset is honoured
        ([demo_care("DEMO0001", end="2026-10-20T12:00:00"), demo_care("DEMO0002", end="2026-10-20"),
          demo_care("DEMO0003", end="2026-10-16T14:00:00+02:00"), demo_care("DEMO0004", end="2026-10-16T14:00:00-02:00")],
         d[:4], 30),
        # INACTIVE and a missing or odd status are never active; a missing or unreadable end is covered, never expiring
        ([demo_care("DEMO0001", status="INACTIVE", end=ago(days=-5)), demo_care("DEMO0002", status="active", end=ago(days=-5)),
          demo_care("DEMO0003", status=None, end=ago(days=-5)), demo_care("DEMO0004", end=None),
          demo_care("DEMO0005"), demo_care("DEMO0006", end="not a date"), demo_care("DEMO0007", end="")], d[:7], 30),
        # two coverages for one serial: both list, soonest first, equal days_left keep input order; covered counts it once
        ([demo_care("DEMO0001", end=ago(days=-20), description="AppleCare+"),
          demo_care("DEMO0001", end=ago(days=-10), description="Limited Warranty"),
          demo_care("DEMO0002", end=ago(days=-10, hours=-5), description="AppleCare+"),
          demo_care("DEMO0002", status="INACTIVE", end=ago(days=-3), description="Old"),
          demo_care("DEMO0003", end=ago(days=-10), description="AppleCare for Enterprise")], d[:3], 30),
        # a null or missing serialNumber is covered_serials' None; no device (every device has an id) matches it
        ([demo_care(None, end=ago(days=-4)), {"type": "applecare", "id": "X:0", "attributes": {"status": "ACTIVE"}}],
         [d[0]], 30),
        ([], d[:2], 30),
        ([demo_care("DEMO0001", end=ago(days=-1))], [], 30),
    ]


def fleet_age_edges() -> list[tuple[str, list[dict], list[dict] | None, int]]:
    """Hand-written fleet-age cases, drawing nothing. A label holding 'future' marks a case that deviates."""
    def dev(serial, order=..., added=...):
        attrs = {"deviceModel": "MacBook Air 13-inch (M3)", "productFamily": "Mac"}
        if order is not ...:
            attrs["orderDateTime"] = order
        if added is not ...:
            attrs["addedToOrgDateTime"] = added
        return demo_device(serial, **attrs)

    care = [demo_care("DEMO0001"), demo_care("DEMO0003", status="INACTIVE")]
    return [
        # abapit's bucket_labels[min(int(age), 4)] reads int(-1.2) = -1 as the last bucket: "4+ yrs".
        # The port answers "< 1 yr" (never a candidate); the case keeps abapit's output beside it.
        ("future: ordered more than 365 days ahead", [dev("DEMO0001", order=ago(days=-500)), dev("DEMO0002", order=ago(days=-400)),
                                          dev("DEMO0003", order=ago(days=-30)), dev("DEMO0004", order=ago(days=100))], care, 1),
        ("future: ordered exactly 366 days ahead", [dev("DEMO0001", order=ago(days=-366))], None, 1),
        ("365 days ahead, not more", [dev("DEMO0001", order=ago(days=-365))], None, 1),
        ("a month ahead and a few hours ahead", [dev("DEMO0001", order=ago(days=-30)), dev("DEMO0002", order=ago(hours=-3))], None, 1),
        # a future added date as the fallback, with years=0 (a candidate at any age)
        ("added date, ahead", [dev("DEMO0001", added=ago(days=-10))], [], 0),
        # exactly 365.25 x n days: timedelta.days drops the six hours, so n = 1 is 365 days, still "< 1 yr"
        ("365.25 x n days", [dev(f"DEMO000{n}", order=ago(days=365.25 * n)) for n in (1, 2, 3, 4, 5)], None, 4),
        ("365.25 x 4 days, years 4", [dev("DEMO0004", order=ago(days=365.25 * 4))], [], 4),
        ("365 and 366 days", [dev("DEMO0001", order=ago(days=365)), dev("DEMO0002", order=ago(days=366))], None, 1),
        # ages the rounding to a tenth leaves close to a tie (d / 365.25 near x.x5); none is exact with whole days
        ("rounding near a tie", [dev(f"DEMO{i:04d}", order=ago(days=days)) for i, days in
                                 enumerate((347, 1041, 1114, 1808, 1881), 1)], None, 3),
        # the fallback to the added date: no order, an unreadable or empty order, a null order
        ("added date fallback", [dev("DEMO0001", added=ago(days=800)), dev("DEMO0002", order="not a date", added=ago(days=900)),
                                 dev("DEMO0003", order="", added=ago(days=1000)), dev("DEMO0004", order=None, added=ago(days=1100)),
                                 dev("DEMO0005", order=ago(days=1500), added=ago(days=100))], None, 2),
        ("no dates", [dev("DEMO0001"), dev("DEMO0002", order=None, added=None), dev("DEMO0003", order="", added="x"),
                      dev("DEMO0004", order=ago(days=1200))], None, 3),
        # no AppleCare data (None) and an empty list (data, none active) differ: covered is null against false
        ("coverage None", [dev("DEMO0001", order=ago(days=1600)), dev("DEMO0002", order=ago(days=1700))], None, 4),
        ("coverage empty", [dev("DEMO0001", order=ago(days=1600)), dev("DEMO0002", order=ago(days=1700))], [], 4),
        ("coverage active and not", [dev("DEMO0001", order=ago(days=1600)), dev("DEMO0002", order=ago(days=1700)),
                                     dev("DEMO0003", order=ago(days=1800))],
         [demo_care("DEMO0001"), demo_care("DEMO0002", status="INACTIVE")], 4),
        ("no devices", [], [], 3),
    ]


def corrected_fleet_age(reports, devices: list[dict], care, years: int) -> dict:
    """abapit's report with a device ordered more than 365 days ahead counted "< 1 yr", not "4+ yrs".

    abapit's `bucket_labels[min(int(age), 4)]` reads int(-1.2) = -1 as the last label. A device ahead by
    less than a year already lands in "< 1 yr" (int(-0.5) = 0), and never is a candidate (age < years)."""
    out = reports.fleet_age_report(devices, care, years, now=FIXED_NOW)
    future = 0
    for item in devices:
        attrs = item.get("attributes", {})
        basis = reports.parse_iso(attrs.get("orderDateTime")) or reports.parse_iso(attrs.get("addedToOrgDateTime"))
        if basis is not None and int((FIXED_NOW - basis).days / 365.25) < 0:
            future += 1
    if not future:
        return out
    buckets = dict(out["buckets"])
    if buckets["4+ yrs"] < future:
        raise SystemExit("abapit no longer puts a future order in '4+ yrs': the corrected expectation is stale")
    buckets["4+ yrs"] -= future
    buckets["< 1 yr"] += future
    if any(c["age_years"] < 0 for c in out["candidates"]):
        raise SystemExit("abapit made a future order a refresh candidate")
    out["buckets"] = [(label, buckets[label]) for label, _ in out["buckets"]]
    out["bucket_max"] = max(buckets.values(), default=0)
    return out


# -- CSV -------------------------------------------------------------------------------------------

def json_cell(value) -> str:
    return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":"))


def corrected_cell(value) -> str:
    """abapit's _cell, with JSON for containers instead of Python's repr: a dict, and a dict or a list inside a
    list (verifier round 1: this joined an inner list with "; " where Swift, and the docstring, said JSON)."""
    if value is None:
        return ""
    if isinstance(value, dict):
        return json_cell(value)
    if isinstance(value, list):
        return "; ".join(json_cell(v) if isinstance(v, (dict, list)) else str(v) for v in value)
    return str(value)


def load_check_text():
    """scripts/check_text.py, whose `invisible` is the repo's one definition of a character a reader can't see."""
    import importlib.util
    spec = importlib.util.spec_from_file_location("check_text", ROOT / "scripts" / "check_text.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


CHECK_TEXT = load_check_text()


def csv_trigger(char: str) -> bool:
    """abapit's triggers (=+-@) and U+2212 MINUS SIGN, or a character whose compatibility form starts with one
    (the full-width, small, super- and subscript forms)."""
    return unicodedata.normalize("NFKC", char)[:1] in ("=", "+", "-", "@", "\u2212")


def csv_blank(char: str) -> bool:
    """What may stand before a trigger unseen: whatever check_text.py calls invisible (Cc, Cf, Zs, Zl, Zp,
    default-ignorable, U+2800), and the space, tab, CR and LF it allows. Python's whitespace is a subset."""
    return char in " \t\r\n" or CHECK_TEXT.invisible(char)


def code_points(test) -> list[int]:
    return [c for c in range(0x110000) if not 0xD800 <= c <= 0xDFFF and test(chr(c))]


def ranges(points: list[int]) -> list[list[int]]:
    """Code points as [first, last] runs, so the golden can list a set of thousands."""
    runs: list[list[int]] = []
    for point in points:
        if runs and runs[-1][1] == point - 1:
            runs[-1][1] = point
        else:
            runs.append([point, point])
    return runs


def corrected_safe(value: str) -> str:
    """abapit's _csv_safe (a tab or CR first, or a trigger first), extended (a listed deviation): a cell whose
    first visible character is a trigger, or reads as one, is guarded too."""
    if value and value[0] in "\t\r":
        return "'" + value
    lead = next((char for char in value if not csv_blank(char)), "")
    return "'" + value if lead and csv_trigger(lead) else value


def corrected_csv(items: list[dict], abapit_safe) -> str:
    columns: list[str] = []
    for item in items:
        for key in item.get("attributes", {}):
            if key not in columns:
                columns.append(key)
    rows = [["id"] + columns] + [[item.get("id", "")] + [corrected_cell(item.get("attributes", {}).get(c)) for c in columns]
                                 for item in items]
    for cell in (cell for row in rows for cell in row):
        if abapit_safe(cell) != cell and corrected_safe(cell) != abapit_safe(cell):
            raise SystemExit(f"the corrected guard dropped abapit's own rule for {cell!r}")
    rows = [[corrected_safe(cell) for cell in row] for row in rows]
    import csv as pycsv
    buffer = io.StringIO()
    pycsv.writer(buffer).writerows(rows)
    text = buffer.getvalue()
    # Read back as a spreadsheet's importer would: every cell intact (none split, none joined), and none whose
    # first visible character is a trigger. The Phase 1b review's H1 rows read back as an extra `=2+5` cell.
    read = list(pycsv.reader(io.StringIO(text, newline="")))
    if read != rows:
        raise SystemExit(f"csv round trip changed the cells: {rows!r} -> {read!r}")
    for cell in (cell for row in read for cell in row):
        lead = next((char for char in cell if not csv_blank(char)), "")
        if lead and csv_trigger(lead):
            raise SystemExit(f"csv cell reads as a formula: {cell!r}")
    return text


def csv_edges() -> list[list[dict]]:
    """Hand-written CSV cases (Phase 1b review H1 and LOW), after the drawn ones so those don't move."""
    def item(id_: str, attrs: dict) -> dict:
        return {"type": "orgDevices", "id": id_, "attributes": attrs}

    marks = ["\u0301", "\u20dd", "\ufe0f"]   # a combining acute, an enclosing circle, an emoji presentation selector
    return [
        # H1: a quote then a combining mark is one Character in Swift but still a quote to Python's csv. The
        # Character-level replace left it single, the field closed early, and the rest was a new, unguarded cell.
        [item("C02X", {"serverName": 'Mosyle"\u0301,=HYPERLINK("https://example.com/x","x")'})],
        [item("C02X", {"notes": 'x"\u0301,=2+5,"\u0301'})],
        [item("TEST1", {f"k{i}": f'a"{mark},b' for i, mark in enumerate(marks)} | {"lone": '"\u0301'})],
        [item('"\u0301,=1', {'"\u20dd,=cmd': "x", "plain": "y"})],
        # CR LF is one Character in Swift: a field holding it is still quoted, and one starting with it guarded
        # (abapit's own rule, a CR first). So is a trigger carrying a combining mark.
        [item("TEST1", {"notes": "crlf\r\nfield", "lead": "\r\n=1", "mark": "=\u0301x", "plus": "+\u20dd1"}),
         item("\r\nid", {"notes": "\r\n", "lead": "a\r\n=1"})],
        # The extended guard (a listed deviation): full-width triggers, and triggers after leading blanks.
        [item("TEST1", {"fw_eq": "\uff1d1+1", "fw_plus": "\uff0bx", "fw_minus": "\uff0d1", "fw_at": "\uff20cmd"}),
         item("TEST2", {"fw_eq": " \uff1d1", "fw_plus": "\u3000\uff0b1", "fw_minus": "x\uff0d1", "fw_at": "\uff20"})],
        [item("TEST1", {"space": " =1", "nbsp": "\u00a0=1", "em": "\u2003-1", "ideographic": "\u3000+1",
                        "bom": "\ufeff=1", "zwsp": "\u200b=1", "lrm": "\u200e@x", "joiner": "\u2060=1",
                        "lf": "\n=1", "tab_space": "\t =1", "mixed": "\r\n\u200b =1", "list": [" =1", "x"]})],
        [item(" =id", {" =key": "\u200bplain", "\u00a0@key": "\n plain", "lead": " lead"})],
        # Columns and JSON keys by code point: NFC and NFD spellings are two keys, as in Python.
        [item("TEST1", {"\u00e9": "nfc", "e\u0301": "nfd", "meta": {"\u00e9": 1, "e\u0301": 2}}),
         item("TEST2", {"e\u0301": "nfd only"})],
        # Verifier round 1. The wider guard: a trigger after any invisible lead (controls, separators,
        # default-ignorables, U+2800), and look-alike triggers. A leading combining mark shows, so isn't skipped.
        [item("TEST1", {"vt": "\u000b=1", "ff": "\u000c+1", "fs": "\u001c-1", "us": "\u001f@x", "nel": "\u0085=1",
                        "ls": "\u2028=1", "ps": "\u2029+1", "nul": "\u0000=1", "soh": "\u0001=1",
                        "filler": "\u3164=1", "jungseong": "\u1160=1", "halfwidth": "\uffa0=1", "braille": "\u2800=1",
                        "cgj": "\u034f=1", "vs16": "\ufe0f=1", "mark": "\u0301=1"}),
         item("TEST2", {"vt": "\u000bplain", "ls": "\u2028 plain", "filler": "\u3164plain"})],
        [item("TEST1", {"small_eq": "\ufe66" + "1+1", "small_plus": "\ufe62" + "1", "small_minus": "\ufe63" + "1",
                        "small_at": "\ufe6b" + "x", "minus": "\u2212" + "1", "sup_plus": "\u207a" + "1",
                        "sub_eq": "\u208c" + "1", "sup_minus": "\u207b" + "1", "eqeq": "\u2a75" + "1",
                        "hebrew_plus": "\ufb29" + "1", "nbsp_minus": "\u00a0\u2212" + "1"}),
         # Not triggers: a hyphen, a heavy minus, a modifier minus, a plus-minus, a sign not first.
         item("TEST2", {"small_eq": "\u2010" + "1", "small_plus": "\u2796" + "1", "small_minus": "\u02d7" + "1",
                        "small_at": "\u00b1" + "1", "minus": "x\u2212" + "1"})],
        # A row of empty fields: one is `""`, two or more are commas only (Python 3.12's csv).
        [item("", {"a": None}), item("", {})],
        [item("", {"a": "", "b": None, "c": ""})],
        [item("", {})],
        # JSON keys sort by code point: U+FF5E before U+1F600 (UTF-16 order puts the surrogate pair first).
        [item("TEST1", {"meta": {"\U0001f600": 1, "\uff5e": 2, "\ue000": 3, "z": 4}})],
        # A list inside a list is JSON, as a dict inside a list is.
        [item("TEST1", {"tags": [["a", "b"], "y"], "empty": [[]], "deep": [[["x"], {"k": [1, None]}], None, True, 2.5],
                        "flat": ["a", None, False, 0]})],
        # Verifier round 2. A blank (Cf) that is also a Prepend character joins the trigger after it into one
        # Swift Character, so the guard must find its lead by scalar: U+0600, U+06DD, U+070F, U+0890, U+110BD.
        [item("\u06dd=id", {"\u0600=key": "\u0600=1", "end_of_ayah": "\u06dd+1", "syriac": "\u070f-1",
                             "pound": "\u0890=1", "kaithi": "\U000110bd@x", "plain": "\u0600" + "1"})],
        # A JSON key is escaped as a JSON string is: a quote, a backslash and the C0 controls, and nothing else.
        [item("TEST1", {"meta": {'a"b\\c\u0001': 1, "tab\tnl\n": 2, "\u007f\u2028": 3, "\u00e9": [{'"': None}]}})],
    ]


def gen_csv(m: dict) -> None:
    rng = random.Random(1005)
    risky = ["=SUM(A1)", "+1", "-1", "@cmd", "\tx", "\rx", "a,b", 'say "hi"', "line\nbreak", "cr\rlf", " lead", "trail ",
             "", "été", "日本", "'quoted", "=", "plain"]
    scalars = [None, True, False, 0, 5, -3, 0.81, 64.0, 1e-05, 1e16, 2.5]
    cases = []
    for _ in range(70):
        items = []
        keys = rng.sample(["serialNumber", "deviceModel", "=formula", "status", "tags", "notes", "meta", "count",
                           "ratio", "name", "@at"], rng.randint(0, 6))
        for i in range(rng.randint(0, 6)):
            attrs = {}
            for key in keys:
                if rng.random() < 0.15:
                    continue
                roll = rng.random()
                if roll < 0.45:
                    attrs[key] = rng.choice(risky)
                elif roll < 0.7:
                    attrs[key] = rng.choice(scalars)
                elif roll < 0.85:
                    attrs[key] = [rng.choice(risky + ["x", "y"]) for _ in range(rng.randint(0, 3))]
                elif roll < 0.93:
                    attrs[key] = {"b": rng.choice(risky), "a": rng.choice(scalars)}
                else:
                    attrs[key] = [{"id": "x", "n": 1}, "y"]
            items.append({"type": "orgDevices", "id": rng.choice(["", "TEST1", "=id", f"TEST{i}"]), "attributes": attrs})
        cases.append(csv_case(m, items))
    cases += [csv_case(m, items) for items in csv_edges()]
    # The guard's two sets, for the Swift test to hold `CSV.isBlank` and `CSV.isTrigger` to, scalar by scalar.
    write("csv", {**header(1005), "blank": ranges(code_points(csv_blank)), "triggers": code_points(csv_trigger),
                  "cases": cases})


def csv_case(m: dict, items: list[dict]) -> dict:
    abapit = m["reports"].items_to_csv(items)
    expected = corrected_csv(items, m["reports"]._csv_safe)
    case = {"input": items, "expected": expected}
    if abapit != expected:
        case["abapit"] = abapit
    return case


# -- snapshot diffs --------------------------------------------------------------------------------

DIFF_DRAWN = 40
DIFF_DEVIATIONS = 6   # hand-written pairs: a boolean against a number (4), None against a missing field (2)


def strict_equal(a, b) -> bool:
    """JSON equality that tells a boolean from a number, as the port does. Python's `True == 1` is why abapit
    reports no change for a flag that became a count. 1 and 1.0 stay equal (one JSON number)."""
    if isinstance(a, bool) or isinstance(b, bool):
        return isinstance(a, bool) and isinstance(b, bool) and a == b
    if isinstance(a, dict) and isinstance(b, dict):
        return a.keys() == b.keys() and all(strict_equal(a[k], b[k]) for k in a)
    if isinstance(a, list) and isinstance(b, list):
        return len(a) == len(b) and all(strict_equal(x, y) for x, y in zip(a, b))
    if isinstance(a, dict) or isinstance(b, dict) or isinstance(a, list) or isinstance(b, list):
        return False
    return a == b


def corrected_diff(history, old: dict, new: dict) -> dict:
    """abapit's `diff_snapshots` over two in-memory snapshots, equality by `strict_equal`. It reuses the shape
    of abapit's code (sorted by code point; a field that reads None on both sides is no field change)."""
    result: dict = {}
    for resource in sorted(set(old) | set(new)):
        o, n = old.get(resource, {}), new.get(resource, {})
        added = [{"id": key, "attributes": n[key]} for key in sorted(n.keys() - o.keys())]
        removed = [{"id": key, "attributes": o[key]} for key in sorted(o.keys() - n.keys())]
        changed = []
        for key in sorted(o.keys() & n.keys()):
            if strict_equal(o[key], n[key]):
                continue
            fields = [{"field": field, "old": o[key].get(field), "new": n[key].get(field)}
                      for field in sorted(set(o[key]) | set(n[key]))
                      if not strict_equal(o[key].get(field), n[key].get(field))]
            if fields:   # the operator's decision: an item is changed only when a field really changed
                changed.append({"id": key, "attributes": n[key], "fields": fields})
        if added or removed or changed:
            result[resource] = {"added": added, "removed": removed, "changed": changed}
    return result


def diff_edges() -> list[tuple[dict, dict]]:
    """Hand-written snapshot pairs, drawing nothing. Each is {resource: {id: attributes}}."""
    def one(old_attrs: dict, new_attrs: dict, key: str = "id-1"):
        return {"devices": {key: old_attrs}}, {"devices": {key: new_attrs}}

    nfc, nfd = "\u00c9", "E\u0301"
    return [
        # Python's True == 1 == 1.0: abapit sees no change. A boolean against a number is a change (4 cases
        # deviate: the three below and the nested one); 1 against 1.0 is the same JSON number (no change).
        one({"flag": True}, {"flag": 1}),
        one({"flag": 1}, {"flag": True}),
        one({"flag": False}, {"flag": 0}),
        one({"n": 1}, {"n": 1.0}),
        one({"n": 1.0}, {"n": 1}),
        one({"n": 2}, {"n": 2.0, "m": 1}),
        # numbers abapit pins: Python ints are exact (2**53 + 1 differs from 2**53), and 10**16 == 1e16 although
        # the JSON texts differ ("10000000000000000" against "1e+16"): a port comparing by Double gets both wrong
        one({"n": 9007199254740993}, {"n": 9007199254740992}),
        one({"n": 10**16}, {"n": 1e16}),
        # nested equality: objects ignore key order, lists don't; a flag inside a list counts the same way
        one({"o": {"a": 1, "b": [1, 2, {"c": None}]}}, {"o": {"b": [1, 2, {"c": None}], "a": 1}}),
        one({"o": {"a": 1, "b": [1, 2]}}, {"o": {"a": 1, "b": [2, 1]}}),
        one({"o": {"a": [1, {"b": True}]}}, {"o": {"a": [1, {"b": 1}]}}),
        one({"o": {"a": [1, {"b": 2}]}}, {"o": {"a": [1, {"b": 3}]}}),
        one({"o": {"a": 1}}, {"o": {"a": 1, "z": {}}}),
        one({"t": []}, {"t": {}}),
        one({"t": ""}, {"t": None}),
        # None against a missing field: abapit's .get() reads both as None, so the item is "changed" with no fields
        one({"x": None}, {}),
        one({}, {"x": None}),
        one({"x": None, "y": 1}, {"y": 2}),
        one({"x": None}, {"x": None}),
        # NFC and NFD are two ids, two field names and two values; none merges
        ({"devices": {nfc: {"k": 1}, nfd: {"k": 2}}}, {"devices": {nfc: {"k": 1}, nfd: {"k": 3}}}),
        ({"devices": {nfc: {"k": 1}}}, {"devices": {nfd: {"k": 1}}}),
        one({nfc: 1, nfd: 2}, {nfc: 1, nfd: 3}),
        one({"name": nfc}, {"name": nfd}),
        # order by code point: ASCII, U+00E9, U+FF21 (UTF-16 would put U+1F600 before it), U+1F600
        ({"devices": {}}, {"devices": {"z": {}, "\U0001f600": {}, "\uff21": {}, "\u00e9": {}, "A": {}, "a": {}, "": {}}}),
        ({"devices": {"\U0001f600": {"k": 1}, "\uff21": {"k": 1}, "\ue000": {"k": 1}, "b": {"k": 1}}},
         {"devices": {"\U0001f600": {"k": 2}, "\uff21": {"k": 2}, "\ue000": {"k": 2}, "b": {"k": 2}}}),
        one({"\U0001f600": 1, "\uff21": 1, "\ue000": 1, "b": 1}, {"\U0001f600": 2, "\uff21": 2, "\ue000": 2, "b": 2}),
        # an empty id, added, removed and changed
        ({"devices": {}}, {"devices": {"": {"name": "Empty id"}}}),
        ({"devices": {"": {"name": "Empty id"}}}, {"devices": {}}),
        one({"name": "A"}, {"name": "B"}, key=""),
        # resources and shapes
        ({}, {}),
        ({"devices": {}}, {"devices": {}}),
        ({"devices": {"id-1": {"a": 1}}}, {"users": {"id-1": {"a": 1}}}),
    ]


def gen_diff(m: dict) -> None:
    history = m["history"]
    rng = random.Random(1006)
    cases = []
    conn = history.connect()
    for _ in range(40):
        def snapshot_data():
            data = {}
            for resource in rng.sample(["devices", "mdm_servers", "assignments", "applecare", "users"], rng.randint(0, 4)):
                data[resource] = {}
                for i in rng.sample(range(12), rng.randint(0, 8)):
                    data[resource][f"id-{i}"] = {"name": rng.choice(["A", "B", "C"]), "count": rng.choice([1, 2, None]),
                                                 "tags": rng.choice([["x"], ["x", "y"], []])}
                    if rng.random() < 0.3:
                        data[resource][f"id-{i}"]["extra"] = rng.choice(["e", 1.5, False])
            return data
        old = snapshot_data()
        new = copy.deepcopy(old) if rng.random() < 0.5 else snapshot_data()
        for resource in new:
            for key in list(new[resource]):
                if rng.random() < 0.2:
                    new[resource][key]["name"] = rng.choice(["A", "B", "Z"])
                if rng.random() < 0.1:
                    del new[resource][key]
        ids = []
        with conn:
            for data in (old, new):
                cur = conn.execute("INSERT INTO snapshots (taken_at, org_client_id, org_name, org_scope, abapit_version, errors) "
                                   "VALUES ('2026-10-16T12:00:00Z', 'gen', 'Gen', 'business', '0.2.0', '{}')")
                ids.append(cur.lastrowid)
                for resource, items in data.items():
                    conn.executemany("INSERT INTO items VALUES (?, ?, ?, ?)",
                                     [(cur.lastrowid, resource, key, json.dumps(attrs, sort_keys=True)) for key, attrs in items.items()])
        cases.append({"input": {"old": old, "new": new}, "expected": outcome(lambda: history.diff_snapshots(ids[0], ids[1]))})
    for old, new in diff_edges():
        ids = []
        with conn:
            for data in (old, new):
                cur = conn.execute("INSERT INTO snapshots (taken_at, org_client_id, org_name, org_scope, abapit_version, errors) "
                                   "VALUES ('2026-10-16T12:00:00Z', 'gen', 'Gen', 'business', '0.2.0', '{}')")
                ids.append(cur.lastrowid)
                for resource, items in data.items():
                    conn.executemany("INSERT INTO items VALUES (?, ?, ?, ?)",
                                     [(cur.lastrowid, resource, key, json.dumps(attrs, sort_keys=True)) for key, attrs in items.items()])
        cases.append({"input": {"old": old, "new": new}, "expected": outcome(lambda: history.diff_snapshots(ids[0], ids[1]))})
    # Every case, drawn or hand-written, is held to the corrected diff. A drawn case must equal abapit's output;
    # a hand-written one may deviate (abapit's output is kept beside the corrected one), and only the counted ones.
    deviating = 0
    for index, case in enumerate(cases):
        corrected = outcome(lambda: corrected_diff(history, case["input"]["old"], case["input"]["new"]))
        if "ok" not in case["expected"] or "ok" not in corrected:
            raise SystemExit(f"diff_snapshots refused case {index}: {case['expected']}")
        if case["expected"] != corrected:
            if index < DIFF_DRAWN:
                raise SystemExit(f"diff_snapshots: drawn case {index} differs from the corrected diff; "
                                 "a seed change would record an uncorrected output")
            case["abapit"], case["expected"] = case["expected"], corrected
            deviating += 1
    # A corrected expectation that abapit now agrees with, or that never fires, is stale: say so loudly.
    if deviating != DIFF_DEVIATIONS:
        raise SystemExit(f"diff_snapshots: {deviating} cases deviate from abapit, expected {DIFF_DEVIATIONS}: "
                         "the corrected expectation (a boolean is not a number; only real changes) no longer holds")
    conn.close()
    write("diff", {**header(1006), "cases": cases})


# -- abapit's history store ------------------------------------------------------------------------

def history_seed() -> dict:
    """Synthetic snapshot rows for a FAKE history database: two orgs, interleaved ids, all invented."""
    def snap(id_, taken, org, name, **errors):
        return {"id": id_, "taken_at": taken, "org_client_id": org, "org_name": name, "org_scope": "business",
                "abapit_version": "0.2.0", "errors": json.dumps(errors)}

    def item(snapshot, resource, item_id, attrs):
        return {"snapshot_id": snapshot, "resource": resource, "item_id": item_id, "attributes": attrs}

    def dev(serial, **attrs):
        return {"serialNumber": serial, "deviceModel": "MacBook Air 13-inch (M3)", "productFamily": "Mac",
                "status": "ASSIGNED", "addedToOrgDateTime": "2026-01-05T09:00:00Z", **attrs}

    def care(serial, end, status="ACTIVE"):
        return {"serialNumber": serial, "description": "AppleCare+", "status": status, "endDateTime": end}

    a, b = "DEMO-ORG-A", "DEMO-ORG-B"
    snapshots = [snap(1, "2026-09-01T08:00:00Z", a, "Demo Org A"),
                 snap(2, "2026-09-08T08:00:00Z", b, "Demo Org B"),
                 snap(3, "2026-09-15T08:00:00Z", a, "Demo Org A", applecare="HTTP 403 (demo)"),
                 snap(5, "2026-10-01T08:00:00Z", a, "Demo Org A (renamed)"),
                 snap(6, "2026-10-02T08:00:00Z", b, "Demo Org B"),
                 snap(9, "2026-10-15T08:00:00Z", a, "Demo Org A (renamed)")]
    items = [
        item(1, "devices", "DEMO0001", dev("DEMO0001")), item(1, "devices", "DEMO0002", dev("DEMO0002", status="UNASSIGNED")),
        item(1, "applecare", "DEMO0001:0", care("DEMO0001", "2026-12-01T00:00:00Z")),
        item(1, "mdm_servers", "AB01", {"serverName": "Demo MDM", "serverType": "MDM"}),
        item(2, "devices", "DEMO0100", dev("DEMO0100")), item(2, "applecare", "DEMO0100:0", care("DEMO0100", "2027-01-01T00:00:00Z")),
        item(3, "devices", "DEMO0001", dev("DEMO0001")), item(3, "devices", "DEMO0003", dev("DEMO0003")),
        item(3, "mdm_servers", "AB01", {"serverName": "Demo MDM", "serverType": "MDM"}),
        item(5, "devices", "DEMO0001", dev("DEMO0001", status="UNASSIGNED")), item(5, "devices", "DEMO0003", dev("DEMO0003")),
        item(5, "applecare", "DEMO0003:0", care("DEMO0003", "2026-11-30T12:00:00Z")),
        item(5, "applecare", "DEMO0001:0", care("DEMO0001", "2026-12-01T00:00:00Z", status="INACTIVE")),
        item(5, "users", "demo.user@example.com", {"managedAppleAccount": "demo.user@example.com", "name": "Demo User"}),
        item(6, "devices", "DEMO0100", dev("DEMO0100")),
        item(9, "devices", "DEMO0001", dev("DEMO0001")), item(9, "devices", "DEMO0003", dev("DEMO0003")),
        item(9, "devices", "DEMO0004", dev("DEMO0004", flag=True, tags=["x", "y"], note=None)),
        # ids that sort differently by code point, UTF-16 and canonical equivalence; an empty id; an unusual name
        item(9, "users", "\u00c9", {"name": "NFC"}), item(9, "users", "E\u0301", {"name": "NFD"}),
        item(9, "users", "\uff21", {"name": "Fullwidth"}), item(9, "users", "\U0001f600", {"name": "Astral"}),
        item(9, "users", "", {"name": "Empty id"}), item(9, "users", "demo.user@example.com", {"name": "Demo User"}),
    ]
    return {"snapshots": snapshots, "items": items}


def gen_history(m: dict) -> None:
    """abapit's own history store over a fake database in a temp directory, never the operator's."""
    history = m["history"]
    seed = history_seed()
    saved = os.environ.get("ABAPIT_DATA_DIR")
    directory = Path(tempfile.mkdtemp(prefix="abapit-fake-history-"))
    os.environ["ABAPIT_DATA_DIR"] = str(directory)
    try:
        if Path(history.data_dir()).resolve() != directory.resolve():
            raise SystemExit("abapit's history database is not the fake one: refusing to go on")
        conn = history.connect()
        with conn:
            conn.executemany("INSERT INTO snapshots (id, taken_at, org_client_id, org_name, org_scope, abapit_version, errors) "
                             "VALUES (:id, :taken_at, :org_client_id, :org_name, :org_scope, :abapit_version, :errors)",
                             seed["snapshots"])
            conn.executemany("INSERT INTO items VALUES (?, ?, ?, ?)",
                             [(i["snapshot_id"], i["resource"], i["item_id"], json.dumps(i["attributes"], sort_keys=True))
                              for i in seed["items"]])
        conn.close()
        a, b = "DEMO-ORG-A", "DEMO-ORG-B"
        reads = []

        def seeded(snapshot_id: int) -> dict:
            data: dict = {}
            for i in seed["items"]:
                if i["snapshot_id"] == snapshot_id:
                    data.setdefault(i["resource"], {})[i["item_id"]] = i["attributes"]
            return data

        def read(call: str, args: dict, fn) -> None:
            reads.append({"call": call, "args": args, "expected": outcome(fn)})

        for org, limit in ((a, None), (a, 1), (a, 2), (a, 0), (a, -1), (b, None), ("DEMO-ORG-NONE", None), ("", None)):
            args = {"org_client_id": org} | ({} if limit is None else {"limit": limit})
            read("list_snapshots", args, lambda: history.list_snapshots(**args))
        for org, resource in ((a, "applecare"), (a, "devices"), (a, "users"), (a, "mdm_servers"), (a, "blueprints"),
                              (b, "applecare"), (b, "devices"), (b, "users"), ("DEMO-ORG-NONE", "devices"), (a, "")):
            args = {"org_client_id": org, "resource": resource}
            read("latest_resource", args, lambda: history.latest_resource(**args))
        for snapshot_id, resource in ((9, "users"), (9, "devices"), (5, "applecare"), (3, "applecare"), (1, "mdm_servers"),
                                      (4, "devices"), (9, "nothing"), (7, "devices"), (2, "devices"), (2, "users")):
            args = {"snapshot_id": snapshot_id, "resource": resource}
            read("snapshot_resource", args, lambda: history.snapshot_resource(**args))
        for old_id, new_id in ((1, 3), (3, 5), (5, 9), (1, 9), (9, 1), (2, 6), (1, 2)):
            args = {"old_id": old_id, "new_id": new_id}
            read("diff_snapshots", args, lambda: history.diff_snapshots(**args))
            # held to the corrected diff over the seed too: a seed change can't record an uncorrected output
            if reads[-1]["expected"] != outcome(lambda: corrected_diff(history, seeded(old_id), seeded(new_id))):
                raise SystemExit(f"history.json: diff_snapshots {old_id}->{new_id} differs from the corrected diff")
        for org in (a, b):
            args = {"org_client_id": org}
            read("latest_applecare", args, lambda: history.latest_applecare(**args))

        # prune runs in order against one database; each step records what is left (snapshot ids and the item
        # count behind each, since a removed snapshot takes its items with it through the foreign key).
        def left() -> dict:
            conn = history.connect()
            try:
                return {"snapshots": [r["id"] for r in conn.execute("SELECT id FROM snapshots ORDER BY id")],
                        "items": {str(r["snapshot_id"]): r["n"] for r in conn.execute(
                            "SELECT snapshot_id, COUNT(*) AS n FROM items GROUP BY snapshot_id ORDER BY snapshot_id")}}
            finally:
                conn.close()

        prunes = []
        for org, keep in (("DEMO-ORG-NONE", 3), (a, 10), (a, -1), (a, 4), (a, 2), (a, 2), (b, 0), (a, 0)):
            step = {"org_client_id": org, "keep": keep}
            step["expected"] = outcome(lambda: history.prune(org, keep))
            step["after"] = left()
            prunes.append(step)
        removed = sum(step["expected"].get("ok", 0) for step in prunes)
        if removed != 6 or prunes[-1]["after"] != {"snapshots": [], "items": {}}:
            raise SystemExit(f"abapit's prune no longer behaves as the history golden assumes: {prunes}")
    finally:
        if saved is None:
            os.environ.pop("ABAPIT_DATA_DIR", None)
        else:
            os.environ["ABAPIT_DATA_DIR"] = saved
        shutil.rmtree(directory, ignore_errors=True)
    write("history", {**header(None), "schema": history.SCHEMA, "seed": seed, "cases": reads, "prunes": prunes})


# -- private keys and the client assertion ---------------------------------------------------------

def gen_keys_and_claims(m: dict) -> None:
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    import jwt

    def pem(key, fmt) -> str:
        return key.private_bytes(serialization.Encoding.PEM, fmt, serialization.NoEncryption()).decode()

    sec1, pkcs8 = serialization.PrivateFormat.TraditionalOpenSSL, serialization.PrivateFormat.PKCS8
    # Throwaway keys from fixed scalars: deterministic, and never used for anything real.
    keys = [ec.derive_private_key(scalar, ec.SECP256R1()) for scalar in (0x1111, 0xC0FFEE * 0x10001, 2**255 - 19)]
    p384 = ec.derive_private_key(0x2222, ec.SECP384R1())

    def swap(text: str) -> str:
        if "BEGIN EC PRIVATE KEY" in text:
            return text.replace("BEGIN EC PRIVATE KEY", "BEGIN PRIVATE KEY").replace("END EC PRIVATE KEY", "END PRIVATE KEY")
        return text.replace("BEGIN PRIVATE KEY", "BEGIN EC PRIVATE KEY").replace("END PRIVATE KEY", "END EC PRIVATE KEY")

    inputs = []
    for key in keys:
        scalar = f"{key.private_numbers().private_value:064x}"
        for name, text in [("sec1", pem(key, sec1)), ("pkcs8", pem(key, pkcs8))]:
            inputs += [(f"{name}", text, scalar), (f"{name}-crlf", text.replace("\n", "\r\n"), scalar),
                       (f"{name}-cr", text.replace("\n", "\r"), scalar), (f"{name}-mislabelled", swap(text), scalar),
                       (f"{name}-padded", "\n\n  " + text.strip() + "  \n\n", scalar),
                       (f"{name}-no-newline", text.strip(), scalar)]
    # No RSA or real encrypted key: their generation is random, and a golden must not move between runs.
    inputs += [("p384", pem(p384, pkcs8), None), ("p384-sec1", pem(p384, sec1), None), ("empty", "", None),
               ("garbage", "-----BEGIN PRIVATE KEY-----\nnot base64\n-----END PRIVATE KEY-----\n", None),
               ("public", keys[0].public_key().public_bytes(serialization.Encoding.PEM,
                                                            serialization.PublicFormat.SubjectPublicKeyInfo).decode(), None),
               ("truncated", pem(keys[0], pkcs8)[:120] + "\n-----END PRIVATE KEY-----\n", None),
               ("encrypted-label", "-----BEGIN ENCRYPTED PRIVATE KEY-----\nMIGHAgEAMBMG\n-----END ENCRYPTED PRIVATE KEY-----\n", None)]
    cases = []
    for name, text, scalar in inputs:
        result = outcome(lambda: m["config"].normalize_private_key(text))
        accepted = "ok" in result
        expected = {"accepted": scalar is not None, "scalar": scalar}
        case = {"name": name, "input": text, "expected": expected}
        if accepted:
            case["normalized"] = result["ok"]   # abapit's canonical PKCS#8 PEM, for reference
        if accepted != expected["accepted"]:
            case["abapit"] = {"accepted": accepted}
        cases.append(case)
    write("private_keys", {**header(None), "cases": cases})

    claims = []
    scratch = m["scratch"]
    for index, (client_id, key_id, team_id) in enumerate([
            ("BUSINESSAPI.00000000-0000-4000-8000-000000000001", "00000000-0000-4000-8000-0000000000aa", ""),
            ("SCHOOLAPI.00000000-0000-4000-8000-000000000002", "00000000-0000-4000-8000-0000000000bb", "TEAM000001")]):
        key_path = scratch / f"claims-{index}.pem"
        key_path.write_text(pem(keys[index], pkcs8))
        org = m["config"].Org(name="Example", scope=["business", "school"][index], client_id=client_id, key_id=key_id,
                              private_key_path=str(key_path), team_id=team_id)
        token = m["auth"].build_client_assertion(org, now=1_790_000_000)
        payload = jwt.decode(token, options={"verify_signature": False})
        if not re.fullmatch(r"[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}", payload.pop("jti")):
            raise SystemExit("jti is not a UUID4")
        signature = base64.urlsafe_b64decode(token.split(".")[2] + "==")
        claims.append({"input": {"client_id": client_id, "key_id": key_id, "team_id": team_id, "scope": org.scope,
                                 "now": 1_790_000_000},
                       "expected": {"header": jwt.get_unverified_header(token), "payload": payload,
                                    "jti": "uuid4", "signature_bytes": len(signature),
                                    "token_scope": m["auth"].SCOPES[org.scope], "token_url": m["auth"].TOKEN_URL}})
    write("auth_claims", {**header(None), "cases": claims})


# -- Mosyle adapters -------------------------------------------------------------------------------

# Defect 5's parser. abapit left the stamp unparsed, so this is the spec rather than abapit's behaviour: the whole
# string (`fullmatch`: `$` also matches before a final newline), ASCII digits only (`\d` alone takes any script's),
# an hour of 1 to 12 (Phase 7a review L4: `13:00 PM` and `00:30 PM` read as times), and a real date in the
# proleptic Gregorian calendar Python's datetime keeps (`02/29/1500` is not one).
COMPLIANCE = re.compile(r"(\d{1,2}):(\d{2}) (AM|PM) - (\d{2})/(\d{2})/(\d{4})", re.ASCII)


def compliance_time(value) -> str | None:
    """Defect 5: Mosyle's compliance timestamp, no zone given, read as local time (no suffix)."""
    match = COMPLIANCE.fullmatch(value) if isinstance(value, str) else None
    if not match:
        return None
    hour, minute, half, month, day, year = (int(part) if part.isdigit() else part for part in match.groups())
    if not 1 <= hour <= 12:
        return None
    try:
        stamp = datetime(year, month, day, hour % 12 + (12 if half == "PM" else 0), minute)
    except ValueError:
        return None
    return f"{stamp.year:04d}-{stamp.month:02d}-{stamp.day:02d}T{stamp.hour:02d}:{stamp.minute:02d}:00"


# Phase 7a review L1 (invariant 11): users and groups pass an allowlist, as devices do. abapit's adapt_user and
# adapt_group kept every raw key (its generic tables and its CSV showed them all), so a password or a bypass code
# sent on a user reached the page and the export. Kept: abapit's own names and the raw fields they read, the only
# Mosyle user and group fields with a source here. MosyleAdapter.userAttributes and groupAttributes equal these
# (the "allowlists" case pins them).
USER_ATTRIBUTES = ["name", "email", "identifier", "userType", "iduser", "id", "managedappleid", "type", "usertype"]
GROUP_ATTRIBUTES = ["name", "identifier", "memberCount", "os", "idusergroup", "iddevicegroup", "id", "device_numbers",
                    "idusers_primary", "members"]


def allowlisted(case: dict, abapit: dict, allowed: list) -> dict:
    """The case with abapit's item cut to `allowed` as `expected`, and abapit's own beside it when they differ."""
    expected = copy.deepcopy(abapit)
    expected["attributes"] = {k: v for k, v in expected["attributes"].items() if k in allowed}
    case["expected"] = expected
    if expected != abapit:
        case["abapit"] = abapit
    return case


def sensitive_extras(rng: random.Random) -> dict:
    """What must not get past the user and group allowlist: a bypass code, a password, tokens, an unknown field."""
    keys = {"activation_bypass": "TESTBYPASS-" + "".join(rng.choices(string.ascii_uppercase, k=8)),
            "password": "TESTPASSWORD", "token": "TESTTOKEN", "apikey": "TESTAPIKEY", "custom_field": "x"}
    return {k: v for k, v in keys.items() if rng.random() < 0.3}


def json_case(function: str, text: str, call) -> dict:
    """A case whose input is the JSON text Mosyle would send (`input_json`). Swift parses it as abapit's httpx
    did, so a number reaches the code as written (`1e20`), not as Python writes it back (`1e+20`)."""
    return {"function": function, "input_json": text, "expected": jsonable(call(json.loads(text)))}


def logs_without_junk(block):
    """The response with each `Logs` that isn't a list emptied and each of its entries that isn't an object taken
    out: the corrected reading. abapit called `.get` on them and raised AttributeError, losing the whole page.
    Only the containers are walked, never a log entry itself."""
    if not isinstance(block, dict):
        return block
    return {key: ([entry for entry in value if isinstance(entry, dict)] if isinstance(value, list) else []) if key == "Logs"
            else logs_without_junk(value) for key, value in block.items()}


def logs_case(mosyle, response: dict, text: str | None = None) -> dict:
    """normalize_logs, with defect 5's correction: compliance stamps parsed, then newest first again."""
    try:
        abapit = jsonable(mosyle.normalize_logs(response))
    except AttributeError:
        abapit = "AttributeError"
    expected = jsonable(mosyle.normalize_logs(logs_without_junk(response)))
    if abapit != "AttributeError" and expected != abapit:
        raise SystemExit(f"taking out the junk changed a log abapit read: {response}")
    for event in expected:
        if event["kind"] == "compliance":
            event["when"] = compliance_time(event["when"]) or event["when"]
    expected.sort(key=lambda e: e["when"], reverse=True)
    case = {"function": "normalize_logs", **({"input_json": text} if text else {"input": response}), "expected": expected}
    if expected != abapit:
        case["abapit"] = abapit
    if abapit == "AttributeError":
        # Verifier round 1: what abapit made of the response once the junk was out, so the test can check that the
        # expectation differs from it only by the compliance stamps.
        case["abapit_without_junk"] = jsonable(mosyle.normalize_logs(logs_without_junk(response)))
    return case


def corrected_device_key(raw: dict):
    """abapit's dedupe key, `raw.get("serial_number") or raw.get("deviceudid")`, except that a list or an object is
    no key: abapit raised TypeError on one (unhashable) and lost the whole device list; here that device is kept."""
    key = raw.get("serial_number") or raw.get("deviceudid")
    return None if isinstance(key, (list, dict)) else key


def dedupe_case(m: dict, text: str) -> dict:
    """abapit's own MosyleClient.devices() over one page of devices (JSON text, parsed as httpx parses it), with
    `_post` answering in place of the network: which rows survive its dedupe, by their `custom_index`."""
    client = m["mosyle"].MosyleClient(m["config"].Org(name="parity", scope="business", client_id="", key_id="",
                                                      private_key_path="", provider="mosyle"))

    def post(path, operation, options=None):
        if options.get("os") == "ios":
            return {"status": "OK", "response": [{"devices": json.loads(text)}]}
        return {"status": "OK", "response": [{"status": "DEVICES_NOTFOUND"}]}

    client._post = post
    try:
        abapit = [device["attributes"]["custom_index"] for device in client.devices()]
    except TypeError:
        abapit = "TypeError"
    finally:
        client.close()
    seen, expected = set(), []
    for raw in json.loads(text):
        key = corrected_device_key(raw)
        if key and key in seen:
            continue
        if key:
            seen.add(key)
        expected.append(raw["custom_index"])
    if abapit != "TypeError" and abapit != expected:
        raise SystemExit(f"the corrected dedupe drifted from abapit's on {text}")
    case = {"function": "dedupe_devices", "input_json": text, "expected": expected}
    if abapit != expected:
        case["abapit"] = abapit
    return case


def device_columns(mosyle) -> list:
    """The raw columns the device list asks for (`specific_columns`): abapit's `_FIELD_MAP` and `_DATE_MAP` sources,
    in order, then the two its `_family` reads. abapit never sent the parameter (it took every column); this pins
    the list MosyleAdapter.deviceColumns sends, so a column can't be added unseen (verifier round 1). Whether
    Mosyle accepts each name is the Phase 7 live check's, not this golden's."""
    return list(mosyle._FIELD_MAP) + list(mosyle._DATE_MAP) + ["os", "device_type"]


def device_case(mosyle, raw: dict) -> dict:
    """adapt_device as an allowlist (defect 1, invariant 11): abapit's own output for the raw cut to the requested
    columns. That is abapit's output with its passed-through raw keys taken off the end (bypass codes, a raw
    `serialNumber` or `lastCheckIn` sent without its source, anything unknown), and an id that is a string."""
    abapit = jsonable(mosyle.adapt_device(raw))
    columns = device_columns(mosyle)
    expected = jsonable(mosyle.adapt_device({k: v for k, v in raw.items() if k in columns}))
    if not isinstance(expected["id"], str):
        expected["id"] = str(raw.get("serial_number") or raw.get("deviceudid"))
    kept, full = list(expected["attributes"].items()), list(abapit["attributes"].items())
    if kept != full[:len(kept)] or any(raw.get(k, object()) != v for k, v in full[len(kept):]):
        raise SystemExit(f"the allowlisted device is not abapit's with its passed-through keys cut: {raw}")
    case = {"function": "adapt_device", "input": raw, "expected": expected}
    if expected != abapit:
        case["abapit"] = abapit
    return case


def raw_mosyle_device(rng: random.Random) -> dict:
    os_value = rng.choice(["ios", "mac", "tvos", "visionos", "", "macos", "watchos", None])
    raw = {"serial_number": fake_serial(rng) if rng.random() < 0.9 else "",
           "deviceudid": "".join(rng.choices("0123456789abcdef", k=24)),
           "device_name": rng.choice(["Avery's Mac", "iPad 3", "", "Lobby TV"]),
           "device_model": rng.choice(["Mac15,12", "iPad12,1", "iPhone17,3", "AppleTV14,1", ""]),
           "device_model_name": rng.choice(["MacBook Air", "iPad (9th generation)", "", "iPhone 16"]),
           "osversion": rng.choice(["26.0", "18.6", ""]), "status": rng.choice(["enrolled", "pending"]),
           "is_supervised": rng.choice(["1", "0", 1, True]), "battery": rng.choice(["0.81", "1", None]),
           "total_disk": rng.choice(["64.0000000000", "256", None]),
           "date_last_beat": rng.choice([str(1_790_000_000 - rng.randint(0, 10**7)), "", None, "2026-10-01", "junk"]),
           "date_enroll": rng.choice([1_700_000_000, "1700000000", None]),
           "lostmode_status": rng.choice(["DISABLED", "ENABLED", "PENDINGTOENABLE"]),
           "tags": rng.choice(["", "a,b", None]), "custom_field": "x"}
    if os_value is not None:
        raw["os"] = os_value
    if rng.random() < 0.6:
        raw["activation_bypass"] = "TESTBYPASS-" + "".join(rng.choices(string.ascii_uppercase, k=8))
    if rng.random() < 0.4:
        raw["activation_bypass_mdm"] = "TESTBYPASSMDM-" + "".join(rng.choices(string.ascii_uppercase, k=8))
    if rng.random() < 0.3:
        raw["CurrentConsoleManagedUser"] = "avery"
    return {k: v for k, v in raw.items() if v is not None or rng.random() < 0.3}


def gen_mosyle(m: dict) -> None:
    mosyle = m["mosyle"]
    rng = random.Random(1007)
    # Draws added after the first golden use their own generators, so the cases drawn from `rng` never move.
    extras = random.Random(1008)
    cases = []
    devices = [raw_mosyle_device(rng) for _ in range(60)]
    # Phase 7a review L4: a serial that isn't a string (abapit's id is the raw value; a Resource's id is a string,
    # Python's `str()` of it), a family read by code points ("iPad" + U+0301 holds "ipad" for Python, not for
    # Swift's Character comparison), and a falsy 0.0 model name.
    devices += [{"serial_number": 123, "deviceudid": "u1", "os": "ios"}, {"serial_number": 1000.0, "os": "mac"},
                {"serial_number": True, "os": "mac"},
                {"serial_number": "", "deviceudid": "u2", "device_model": "iPad\u0301", "os": ""},
                {"serial_number": "TESTPAD00001", "device_model_name": 0.0, "device_model": "iPad12,1"},
                {"serial_number": "TESTPHONE001", "device_type": "IPHONE\u0301", "model_name": "x"}]
    # Verifier round 1: `in` when the word is the whole text or ends it, an `os` that only holds "ios", and raw keys
    # spelled like abapit's own names (abapit passed them through when their source was missing; here they are cut).
    devices += [{"serial_number": "TESTPAD00002", "device_type": "iPad", "os": ""},
                {"serial_number": "TESTPHONE002", "device_type": "iPhone"},
                {"serial_number": "TESTPHONE003", "device_model": "Xiphone", "os": ""},
                {"serial_number": "TESTPAD00003", "model_name": "myipad", "device_type": "x"},
                {"serial_number": "TESTIOSX0001", "os": "iosx", "device_model": "x"},
                {"serialNumber": "TESTCAMEL001", "deviceudid": "u3", "lastCheckIn": "2026-01-01", "productFamily": "Mac",
                 "managedBy": "Jamf", "deviceModel": "Fake", "osVersion": "1.0"},
                {"serial_number": "TESTCAMEL002", "serialNumber": "TESTOTHER001", "date_last_beat": "1700000000",
                 "lastCheckIn": "2001-01-01"}]
    # Verifier round 2: `_OS_FAMILY`'s other spellings (`atv`, `osx`) and an `os` in capitals (abapit lowers it), a
    # model and a device type holding both words (iPad is checked first), and the model's sources in abapit's order
    # (`device_model`, then `model_name`, then `device_model_name`).
    devices += [{"serial_number": "TESTATV00001", "os": "atv"}, {"serial_number": "TESTOSX00001", "os": "osx"},
                {"serial_number": "TESTMACOS001", "os": "MacOS"}, {"serial_number": "TESTTVOS0001", "os": "TVOS"},
                {"serial_number": "TESTIOS00001", "os": "IOS"},
                {"serial_number": "TESTDOCK0001", "device_model": "iPhone-on-iPad-dock", "os": ""},
                {"serial_number": "TESTDOCK0002", "device_type": "iPhone or iPad", "model_name": "x"},
                {"serial_number": "TESTORDER001", "device_model": "iPhone17,3", "model_name": "iPad", "os": "ios"},
                {"serial_number": "TESTORDER002", "model_name": "iPad Pro", "device_model_name": "iPhone 16", "os": ""}]
    for raw in devices:
        cases.append(device_case(mosyle, raw))
    cases.append({"function": "device_columns", "input": None, "expected": device_columns(mosyle)})
    for _ in range(25):
        raw = {k: v for k, v in {"iduser": rng.choice([str(rng.randint(1, 999)), rng.randint(1, 999), None]),
                                 "identifier": rng.choice(["avery", "", None]), "name": rng.choice(["Avery Chen", ""]),
                                 "email": rng.choice(["avery@example.com", "", None]),
                                 "managedappleid": rng.choice(["avery@appleid.example.com", None]),
                                 "type": rng.choice(["student", "teacher", None]), "usertype": rng.choice(["admin", None])}.items()
               if v is not None}
        raw.update(sensitive_extras(extras))
        cases.append(allowlisted({"function": "adapt_user", "input": raw}, jsonable(mosyle.adapt_user(raw)), USER_ATTRIBUTES))
    for raw in [{"iduser": "U1", "name": "Avery Chen", "email": "avery@example.com",
                 "activation_bypass": "TESTBYPASS-USER", "activation_bypass_mdm": "TESTBYPASSMDM-USER",
                 "password": "TESTPASSWORD", "token": "TESTTOKEN", "apikey": "TESTAPIKEY", "accessToken": "TESTACCESS",
                 "secret": "TESTSECRET", "custom_field": "x"},
                {"id": 7, "identifier": "kai", "type": 0.0, "usertype": "admin", "Password": "TESTPASSWORD2"}]:
        cases.append(allowlisted({"function": "adapt_user", "input": raw}, jsonable(mosyle.adapt_user(raw)), USER_ATTRIBUTES))
    # Verifier round 2: null fields (abapit keeps None), the id's sources in order (`iduser`, `id`, `identifier`),
    # allowlisted names in other cases (`ID`, `Name`: the list is case-sensitive, as Python's `in` is), and a group's
    # fields on a user.
    for raw in [{"name": None, "identifier": None, "managedappleid": None, "usertype": None, "iduser": "U"},
                {"iduser": "U1", "id": "I1", "identifier": "ident1"}, {"id": "I2", "identifier": "ident2"},
                {"ID": "TESTUPPER", "Name": "TESTUPPER", "EMAIL": "TESTUPPER", "Type": "TESTUPPER", "iduser": "U"},
                {"iduser": "U", "os": "ios", "members": 3, "idusergroup": "G", "memberCount": 3}]:
        cases.append(allowlisted({"function": "adapt_user", "input": raw}, jsonable(mosyle.adapt_user(raw)), USER_ATTRIBUTES))
    for _ in range(25):
        raw = {k: v for k, v in {"idusergroup": rng.choice(["7", None]), "iddevicegroup": rng.choice(["9", 9, None]),
                                 "id": rng.choice(["11", None]), "name": rng.choice(["Sales", ""]),
                                 "device_numbers": rng.choice([3, "3", None]),
                                 "idusers_primary": rng.choice([["1", "2"], [], "x", None]),
                                 "members": rng.choice([5, None]), "os": rng.choice(["ios", "mac", None])}.items()
               if v is not None}
        kind = rng.choice(["userGroups", "deviceGroups"])
        raw.update(sensitive_extras(extras))
        cases.append(allowlisted({"function": "adapt_group", "input": {"raw": raw, "kind": kind}},
                                 jsonable(mosyle.adapt_group(raw, kind)), GROUP_ATTRIBUTES))
    for raw, kind in [({"idusergroup": "G1", "name": "Staff", "idusers_primary": ["U1"], "activation_bypass": "TESTBYPASS-G",
                        "password": "TESTPASSWORD", "token": "TESTTOKEN", "apikey": "TESTAPIKEY", "unknown": {"nested": "x"}},
                       "userGroups"),
                      ({"iddevicegroup": 9, "name": "Carts", "device_numbers": None, "members": 4, "os": "ios",
                        "token": "TESTTOKEN"}, "deviceGroups")]:
        cases.append(allowlisted({"function": "adapt_group", "input": {"raw": raw, "kind": kind}},
                                 jsonable(mosyle.adapt_group(raw, kind)), GROUP_ATTRIBUTES))
    # Verifier round 2: null fields (abapit keeps None), a user's fields on a group, and allowlisted names in other
    # cases.
    for raw, kind in [({"idusergroup": "G2", "name": None, "identifier": None, "os": None, "email": "TESTUSERFIELD",
                        "type": "TESTUSERFIELD", "iduser": "U1"}, "userGroups"),
                      ({"IDUSERGROUP": "TESTUPPER", "Name": "TESTUPPER", "OS": "TESTUPPER", "ID": "TESTUPPER",
                        "iddevicegroup": "D1"}, "deviceGroups")]:
        cases.append(allowlisted({"function": "adapt_group", "input": {"raw": raw, "kind": kind}},
                                 jsonable(mosyle.adapt_group(raw, kind)), GROUP_ATTRIBUTES))
    cases.append({"function": "allowlists", "input": None, "expected": {"user": USER_ATTRIBUTES, "group": GROUP_ATTRIBUTES}})
    # Phase 7a review L4: the range's ends and the calendar before 1582 (Python's datetime is proleptic Gregorian;
    # Foundation's Gregorian calendar turns Julian there), int()'s underscores, Unicode digits and whitespace (any
    # script's decimal digits; U+001C to U+001F are str.isspace() but not int()'s), and str.isdigit()'s wider set
    # for the "already a date" test, whose `"-" in value` is by code points (a `-` with a combining mark counts).
    # Year 1 is `0001` because abapit's `%Y` is macOS's strftime, which pads (abapit ran there, and so does this).
    for value in [None, "", "1700000000", 1700000000, " 1700000000", "+1700000000", "0", "-1", "1.5", "abc",
                  "99999999999999999999", "2024-03-12", "2024-03-12 10:00:00", "2024-3-12", "01:00 PM - 03/12/2024",
                  "12:30 AM - 01/02/2025", "1e9", True, 3.7,
                  -62135596800, -62135596801, 253402300799, 253402300800, -12219292801, -12219292800, -30610224000,
                  -2208988800, 951782400, 4107542400, "-62135596800", "253402300800", False,
                  "1_700_000_000", "1__700", "_1700", "1700_", "+_1", "-0", "+0", "+-1", "+ 1", "1 2", "0x10", " ", "\u00a0",
                  "\u0661\u0662", "1\u0661", "\uff11\uff12", "\U0001d7ce\U0001d7cf", "\u0967\u0968", "\u0661_\u0662", "\u00b2",
                  "\x1c12", "12\x1f", "\x8512", "\u300012\u3000", " \t12\n", "\x0b12\x0c", "12\x00",
                  "\u0661\u0669\u0667\u0660-01-01", "\u00b2\u00b2\u00b2\u00b2-01", "\u2460\u2461\u2462\u2463-", "12-", "2024-\u0301"]:
        cases.append({"function": "to_iso", "input": {"value": value}, "expected": mosyle._to_iso(value)})
    # Verifier round 1: each of str.isspace()'s characters around the digits (int() strips ASCII's, maps the others
    # to a space and strips that, refuses U+001C to U+001F); a character that is neither a space nor a decimal digit
    # among them (a superscript, a zero-width space); a numeric that isn't a digit (a vulgar fraction, for
    # str.isdigit()); three digits before the dash; and digits on each side of the golden's `unicode`: Nag Mundari
    # (15.0) is a digit to abapit's Python, Garay (16.0) is not.
    for value in [chr(c) + "1700000000" + chr(c) for c in PY_WHITESPACE] + [
            "1\u00b2", "17\u200b00000000", "1\u00b5", "\u00bd\u00bd\u00bd\u00bd-01", "\u4e00\u4e8c\u4e09\u56db-01",
            "123a-x", "1\U0001e4f12", "\U0001e4f1\U0001e4f2\U0001e4f3\U0001e4f4-01", "1\U00010d402",
            "\U00010d40\U00010d41", "\U00010d40\U00010d41\U00010d42\U00010d43-01"]:
        cases.append({"function": "to_iso", "input": {"value": value}, "expected": mosyle._to_iso(value)})
    for text in ['{"value": 1e3}', '{"value": 1E3}', '{"value": -0.5}', '{"value": -0}', '{"value": 0.0}', '{"value": 1e20}',
                 '{"value": 9.2e18}', '{"value": NaN}', '{"value": Infinity}', '{"value": -Infinity}', '{"value": 1700000000.9}',
                 '{"value": 253402300799.5}', '{"value": -62135596800.9}', '{"value": -62135596801.5}', '{"value": []}',
                 '{"value": {}}', '{"value": 123456789012345678901234567890}']:
        cases.append(json_case("to_iso", text, lambda parsed: mosyle._to_iso(parsed["value"])))
    # Verifier round 2: floats just past Int64 (2^63 exactly, 9.25e18: `Int(Double)` traps there, so the clamp has to
    # hold below it) and their negatives, and integers at and just past Int64's ends.
    for text in ['{"value": 9.25e18}', '{"value": 9.223372036854775808e18}', '{"value": -9.25e18}', '{"value": -1e20}',
                 '{"value": 9223372036854775807}', '{"value": 9223372036854775808}', '{"value": -9223372036854775808}',
                 '{"value": -9223372036854775809}']:
        cases.append(json_case("to_iso", text, lambda parsed: mosyle._to_iso(parsed["value"])))
    for value in ["01:00 PM - 03/12/2024", "12:30 AM - 01/02/2025", "12:05 PM - 12/31/2023", "13:00 PM - 03/12/2024",
                  "01:00 PM - 02/30/2024", "1:07 AM - 07/04/2026", "01:00 pm - 03/12/2024", "", None,
                  "99:59 PM - 03/12/2024", "00:30 PM - 03/12/2024", "00:00 AM - 03/12/2024", "12:00 PM - 03/12/2024",
                  "12:00 AM - 03/12/2024", "01:00 AM - 03/12/2024", "11:59 PM - 12/31/9999", "01:00 PM - 01/01/0001",
                  "01:00 PM - 03/12/0000", "01:00 PM - 02/29/1500", "01:00 PM - 02/29/1600", "01:00 PM - 02/29/1900",
                  "01:00 PM - 02/29/2000", "01:00 PM - 02/29/2023", "01:00 PM - 02/29/2024", "01:00 PM - 10/10/1582",
                  "01:00 PM - 00/12/2024", "01:00 PM - 13/12/2024", "01:00 PM - 03/00/2024", "01:00 PM - 03/32/2024",
                  "01:00 PM - 04/31/2024", "01:60 PM - 03/12/2024", "1:5 PM - 03/12/2024", "001:00 PM - 03/12/2024",
                  "01:00 PM - 03/12/2024\n", " 01:00 PM - 03/12/2024", "01:00  PM - 03/12/2024",
                  "\u0661:00 PM - 03/12/2024", "01:00 PM - 03/12/2024\u0301", 1700000000]:
        cases.append({"function": "compliance_time", "input": {"value": value}, "expected": compliance_time(value)})
    # Verifier round 2: every month's 30th and 31st, so each month's length is pinned (not only February's and
    # April's), and a wrong character in each separator's place.
    for value in [f"01:00 PM - {month:02d}/{day}/2023" for month in range(1, 13) for day in (30, 31)] + [
            "01.00 PM - 03/12/2024", "1.00 PM - 03/12/2024", "01:00 PM - 03-12/2024", "01:00 PM - 03/12-2024",
            "01:00 PM + 03/12/2024", "01:00 PM -03/12/2024 ", "01:00PM  - 03/12/2024"]:
        cases.append({"function": "compliance_time", "input": {"value": value}, "expected": compliance_time(value)})
    # Phase 7a review L4: Python's str() and bool() of what json.loads made of Mosyle's text. A JSON integer is an
    # int (exact, `-0` is 0); anything with a fraction or an exponent is a float, written by repr(): the shortest
    # digits that read back, positional from 1e-4 up to 1e16, else `1e+16` and `1e-05`. A list or a dict is its
    # repr(). The floats below are written to 17 digits, so the shortest form has to be found, not copied.
    texts = ["1e20", "1e3", "1E3", "0.1", "-0.0", "1e16", "1e15", "9.5e15", "123456789012345680.0", "5e-324", "1e-5",
             "0.0001", "0.00012", "100", "-0", "0", "-12", "12345678901234567890123", "1.5", "2.5e-7", "1e999", "-1e999",
             "1e-999", "NaN", "Infinity", "-Infinity", "9007199254740993", "9007199254740993.0", "1.7976931348623157e308",
             "4.9e-324", "0.30000000000000004", "1e22", "1e21", "123e-20", "1.0", "1.50", "-1.5e+300", "true", "false",
             "null", '"x"', '""', "[]", "{}", '[1, "a", null, true, false, 1e3, -0.0, [], {}]',
             '["it\'s", "say \\"hi\\"", "both \' and \\"", "back\\\\slash"]',
             '["\\u00e9", "\\u200b", "\\u0085", "\\u00a0", "\\t\\n\\r", "\\u0007", "\\u007f", "\\ud83d\\ude00", '
             '"\\udb40\\udc01", "\\u2028", "\\ue000", "\\u0378", "\\u00ff", "\\u0100"]',
             # Verifier round 1: U+2029, the last \u and the first \U escape, noncharacters, the last code point, and
             # characters on each side of the golden's `unicode` (15.0's print; 15.1's, 16.0's and 17.0's are
             # unassigned there, so escaped).
             '["\\u2029", "\\uffff", "\\ufffe", "\\ud800\\udc00", "\\udbff\\udfff", "\\ud839\\udcd0", "\\ud87a\\udff0", '
             '"\\ud803\\udd40", "\\u1acf", "\\u088f"]',
             '{"a": [1, {"b": null}], "k\'": "v", "": 1.25}',
             # Verifier round 2: the last ASCII control (U+001F, `\x1f`) and its neighbours.
             '["\\u001f", "\\u001e", "\\u0001", "\\u0000", " ", "~"]']
    floats = random.Random(1009)
    for _ in range(300):
        value = struct.unpack("<d", struct.pack("<Q", floats.getrandbits(64)))[0]
        if math.isfinite(value):
            texts.append(f"{value:.17g}")
    for _ in range(150):
        texts.append(f"{floats.uniform(-1e6, 1e6):.17g}")
        texts.append(f"{round(floats.uniform(-1e4, 1e4), floats.randint(0, 6)):.17g}")
        texts.append(f"{floats.uniform(1e15, 1e17):.17g}")
        texts.append(f"{floats.uniform(1e-5, 1e-3):.17g}")
    for text in texts:
        cases.append(json_case("py_str", f'{{"value": {text}}}', lambda parsed: str(parsed["value"])))
    for text in ["0", "0.0", "-0.0", "-0", "0e5", "0E-3", "1e-400", "1", "0.5", "5e-324", "1e400", "NaN", "Infinity",
                 "-Infinity", '""', '"0"', '" "', "[]", "[0]", "{}", '{"a": 0}', "true", "false", "null"]:
        cases.append(json_case("py_truthy", f'{{"value": {text}}}', lambda parsed: bool(parsed["value"])))
    # Phase 7a review L4: a numeric serial is deduplicated as abapit's set compared it: by value (123, 123.0 and
    # 1.23e2 are one key; "123" is another; True is 1), a string by its code points, a NaN matching the NaN json
    # hands out every time, and a list or an object refused (abapit's TypeError, the corrected key above).
    # Each row as Mosyle would write it; `custom_index` (first) names it in the expected list.
    for rows in [['{"serial_number": 123, "deviceudid": "a"}', '{"serial_number": 123, "deviceudid": "b"}',
                  '{"serial_number": "123", "deviceudid": "c"}', '{"serial_number": 123.0}', '{"serial_number": 1.23e2}'],
                 ['{"serial_number": true}', '{"serial_number": 1}', '{"serial_number": 1.0}', '{"serial_number": "1"}'],
                 ['{"serial_number": "", "deviceudid": "U"}', '{"serial_number": 0, "deviceudid": "U"}',
                  '{"serial_number": null, "deviceudid": "U"}', '{"serial_number": false, "deviceudid": "V"}',
                  '{"serial_number": 0.0, "deviceudid": ""}', '{"serial_number": "", "deviceudid": ""}', '{}'],
                 ['{"serial_number": "\\u00e9"}', '{"serial_number": "e\\u0301"}', '{"serial_number": "\\u00e9"}'],
                 ['{"serial_number": 9007199254740993}', '{"serial_number": 9007199254740992.0}',
                  '{"serial_number": 9007199254740992}', '{"serial_number": 1e20}', '{"serial_number": 100000000000000000000}'],
                 ['{"serial_number": 1e300}', f'{{"serial_number": {int(1e300)}}}', f'{{"serial_number": 1{"0" * 300}}}'],
                 ['{"serial_number": NaN}', '{"serial_number": NaN}', '{"serial_number": Infinity}',
                  '{"serial_number": 1e999}', '{"serial_number": -Infinity}'],
                 ['{"serial_number": 0.1}', '{"serial_number": 0.10000000000000001}', '{"serial_number": 0.2}',
                  '{"serial_number": -5}', '{"serial_number": -5.0}', '{"serial_number": -0.5}'],
                 ['{"serial_number": ["A"]}', '{"serial_number": "A"}', '{"serial_number": "A"}'],
                 ['{"serial_number": {"a": 1}, "deviceudid": "U"}', '{"deviceudid": "U"}'],
                 # Verifier round 1: a string serial that spells a number's key is still a string.
                 ['{"serial_number": "i123"}', '{"serial_number": 123}', '{"serial_number": "f0.5"}',
                  '{"serial_number": 0.5}', '{"serial_number": "123"}'],
                 # Verifier round 2: a string that spells a float is still a string (`len({"0.5", 0.5}) == 2`).
                 ['{"serial_number": "0.5"}', '{"serial_number": 0.5}', '{"serial_number": "nan"}', '{"serial_number": NaN}',
                  '{"serial_number": "inf"}', '{"serial_number": Infinity}', '{"serial_number": "-inf"}',
                  '{"serial_number": -Infinity}', '{"serial_number": "1e+20"}', '{"serial_number": 1e20}']]:
        text = "[" + ", ".join(f'{{"custom_index": {i}' + (", " + row[1:] if row != "{}" else "}")
                               for i, row in enumerate(rows)) + "]"
        cases.append(dedupe_case(m, text))
    for _ in range(30):
        def logs(kind):
            out = []
            for i in range(rng.randint(0, 3)):
                stamp = rng.choice([str(1_790_000_000 - rng.randint(0, 10**6)), "01:00 PM - 03/12/2024",
                                    "2026-10-01T10:00:00Z", "", None])
                out.append({"compliance": {"Timestamp": stamp, "RuleName": f"Rule {i}", "Status": "Failed",
                                           "DeviceName": "Mac", "SerialNumber": fake_serial(rng), "E-mail": "avery@example.com"},
                            "zero_trust": {"Timestamp": stamp, "Application": rng.choice(["Slack", None]),
                                           "FileName": "a.dmg", "Action": "Blocked", "Device": "Mac", "Source": "kai"},
                            "action_logs": {"ActionDate": stamp, "Action": "Wipe requested", "UserName": rng.choice(["admin", None]),
                                            "E-mail": "admin@example.com"},
                            "dns": {"Timestamp": stamp, "Domain": "example.com", "Action": "Allowed", "Device": "iPad"},
                            "av": {"Timestamp": stamp, "FileName": "x.exe", "Status": "Quarantined", "DeviceName": "Mac",
                                   "SerialNumber": fake_serial(rng)}}[kind])
            return out
        response = {}
        if rng.random() < 0.7:
            response["compliance"] = {"mac": {"Logs": logs("compliance")}, "ios": {"Logs": logs("compliance")}}
        if rng.random() < 0.5:
            response["zero_trust"] = rng.choice([{"Events": {"Logs": logs("zero_trust")}}, {"Logs": logs("zero_trust")}])
        if rng.random() < 0.5:
            response["action_logs"] = {"Logs": logs("action_logs")}
        if rng.random() < 0.4:
            response["dns"] = rng.choice([logs("dns"), {"Logs": logs("dns")}])
        if rng.random() < 0.4:
            response["av"] = {"Logs": logs("av")}
        cases.append(logs_case(mosyle, response))
    # Phase 7a review L4: a stamp that is a number as Mosyle wrote it, so its str() is Python's (`1e+20`).
    for text in ['{"dns": [{"Timestamp": 1e20, "Domain": "a.example.com"}]}',
                 '{"dns": [{"Timestamp": 1e15, "Domain": "b.example.com"}, {"Timestamp": 0.0, "Domain": "c.example.com"}]}',
                 '{"av": {"Logs": [{"Timestamp": 1e3, "FileName": "x.exe"}]}}',
                 '{"action_logs": {"Logs": [{"ActionDate": NaN, "Action": "A"}, {"ActionDate": ["x", 1e3], "Action": "B"}]}}',
                 '{"compliance": {"mac": {"Logs": [{"Timestamp": "13:00 PM - 03/12/2024", "RuleName": "R"},'
                 ' {"Timestamp": "01:00 PM - 02/29/1500", "RuleName": "S"}]}}}',
                 '{"zero_trust": {"Logs": [{"Timestamp": -62135596800, "Application": "App"},'
                 ' {"Timestamp": -12219292801, "Application": "Old"}]}}',
                 # Junk where a log belongs: abapit raised AttributeError, here it is skipped.
                 '{"compliance": {"mac": {"Logs": ["x", {"Timestamp": "1700000000", "RuleName": "R"}]}, "ios": "x"}}',
                 '{"action_logs": {"Logs": {"a": 1}}, "dns": [{"Timestamp": "1700000001", "Domain": "d"}, "x"]}',
                 '{"zero_trust": {"Events": {"Logs": ["x"]}, "Logs": [{"Timestamp": "1700000002", "Application": "Z"}]}}']:
        cases.append(logs_case(mosyle, json.loads(text), text))
    # Verifier round 2: stamps sorted by code points (`2024-e` + U+0301 and `2024-` + U+00E9 are canonically
    # equivalent, a tie to Swift's `==`; `e` + U+0301 sorts before `f`, where its composed U+00E9 would sort after
    # it), an entry holding each field and its fallback, present falsy values (each becomes ""), and falsy stamps.
    for text in ['{"dns": [{"Timestamp": "2024-e\\u0301", "Domain": "first"}, {"Timestamp": "2024-\\u00e9", "Domain": "second"}]}',
                 '{"dns": [{"Timestamp": "2024-\\u00e9", "Domain": "first"}, {"Timestamp": "2024-e\\u0301", "Domain": "second"}]}',
                 '{"dns": [{"Timestamp": "2024-e\\u0301", "Domain": "nfd"}, {"Timestamp": "2024-f", "Domain": "f"}]}',
                 '{"dns": [{"Timestamp": "1700000000", "Domain": "d", "FileName": "f", "RuleName": "r", "Action": "A", '
                 '"Status": "S", "Device": "D", "DeviceName": "N", "SerialNumber": "SN"}]}',
                 '{"av": {"Logs": [{"Timestamp": "1700000001", "Domain": "", "FileName": "f", "RuleName": "r", "Action": 0, '
                 '"Status": "S", "Device": "", "DeviceName": "N"}]}}',
                 '{"zero_trust": {"Logs": [{"Timestamp": "1700000002", "Application": "", "FileName": "f.dmg", "Action": null, '
                 '"Device": false, "Source": {}}]}}',
                 '{"action_logs": {"Logs": [{"ActionDate": "1700000003", "Action": 0, "UserName": null, "E-mail": false}]}}',
                 '{"dns": [{"Timestamp": "1700000004", "Domain": "", "FileName": 0, "RuleName": null, "Action": false, '
                 '"Status": [], "Device": {}, "DeviceName": 0.0, "SerialNumber": 0}]}',
                 '{"compliance": {"ios": {"Logs": [{"Timestamp": "1700000005", "RuleName": 0, "Status": null, '
                 '"DeviceName": false, "SerialNumber": "", "E-mail": []}]}}}',
                 '{"dns": [{"Timestamp": 0, "Domain": "zero"}, {"Timestamp": "junk", "Domain": "junk"}, '
                 '{"Timestamp": false, "Domain": "false"}]}']:
        cases.append(logs_case(mosyle, json.loads(text), text))
    write("mosyle", {**header(1007), "cases": cases})


def gen_unicode_case(m: dict) -> None:
    """Python's own case and space rules, for every code point that has one, as abapit's Python reads them (its Unicode,
    the header's): `upper()`, `title()` of the character alone and after a cased one (CPython's lower_ucs4, the final
    sigma included), whether it is cased (what `title()` reads to case the next one) and `isspace()`. The reconciliation's
    serial key (`strip().upper()`) and the timeline's `title()` are held to this, character by character, because Swift's
    tables are newer: the review of step 3 found four letters with a capital only since Unicode 16 and one that became
    cased (each joined two serials abapit keeps apart)."""
    cases = {}
    for point in range(0x110000):
        if 0xD800 <= point <= 0xDFFF:
            continue
        char, entry = chr(point), {}
        if char.upper() != char:
            entry["upper"] = char.upper()
        if char.title() != char:
            entry["title"] = char.title()
        after = ("A" + char).title()[1:]
        if after != char:
            entry["after_cased"] = after
        if (char + "A").title()[-1] == "a":
            entry["cased"] = True
        if char.isspace():
            entry["space"] = True
        if entry:
            cases[str(point)] = entry
    write("unicode_case", {**header(None), "cases": cases})


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--abapit", type=Path, required=True, help="a checkout of abapit holding the pinned commit")
    args = parser.parse_args()
    modules = load_abapit(args.abapit.resolve())
    gen_serials(modules)
    gen_assign(modules)
    gen_blueprint_relationships(modules)
    gen_reports(modules)
    gen_csv(modules)
    gen_diff(modules)
    gen_history(modules)
    gen_keys_and_claims(modules)
    gen_mosyle(modules)
    gen_unicode_case(modules)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
