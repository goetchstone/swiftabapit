#!/usr/bin/env python3
"""Self-test of the drift job's report step (scripts/drift_report.sh), of scripts/contract_summary.py and of the
generator's sample scrub. Offline and fast: each case is a temporary git repository with two small manifests, and a
stand-in `gh` on PATH that serves prepared issues and records what the step posts. Nothing is fetched.

The cases that matter: a drift the open issue has not reported is added to it; one it has is not; the fingerprint is the
sha256 of the diff, not a constant; a stranger's issue or comment holding the fingerprint does not silence the job; a
report over GitHub's limit is cut, with its fingerprint kept and a line that says so.

    python3 -I scripts/drift_report_selftest.py
    DRIFT_REPORT=path/to/another/drift_report.sh python3 -I scripts/drift_report_selftest.py   (to see it fail on a mutant)
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPORT = Path(os.environ.get("DRIFT_REPORT", ROOT / "scripts" / "drift_report.sh"))
FAKE_GH = r"""#!/bin/bash
# A stand-in gh: serves $FAKE/issues.json (list) and $FAKE/view.json (view), through the real --jq expression, and
# writes the body of a create or comment to $FAKE/posted. Every call is logged.
echo "$*" >> "$FAKE/calls"
expr='.'; body=''; author=''
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
  case "${args[$i]}" in
    --jq) expr="${args[$((i + 1))]}" ;;
    --body-file) body="${args[$((i + 1))]}" ;;
    --author) author="${args[$((i + 1))]}" ;;
  esac
done
case "$1 $2" in
  "issue list")
    if [ -n "$author" ]; then
      jq -c "[.[] | select(.author == \"${author#app/}\") | {number}]" "$FAKE/issues.json" | jq -r "$expr"
    else
      jq -c '[.[] | {number}]' "$FAKE/issues.json" | jq -r "$expr"
    fi ;;
  "issue view") jq -r "$expr" "$FAKE/view.json" ;;
  "issue create") cp "$body" "$FAKE/posted"; echo "created" > "$FAKE/kind" ;;
  "issue comment") cp "$body" "$FAKE/posted"; echo "commented $3" > "$FAKE/kind" ;;
  *) echo "unexpected gh call: $*" >&2; exit 9 ;;
esac
"""

failures: list[str] = []


def check(ok: bool, what: str) -> None:
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failures.append(what)


def manifest(scope: str, version: str, endpoints: list[dict]) -> dict:
    return {"source": "test", "scope": scope, "version": version, "counts": {"endpoints": len(endpoints)},
            "endpoints": endpoints, "objects": {}, "enums": {}}


def endpoint(name: str) -> dict:
    return {"method": "GET", "path": f"/v1/{name}", "parameters": [], "responses": [{"status": 200, "reason": "OK"}]}


def run(cmd: list[str], cwd: Path, env: dict | None = None) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True)


class Case:
    """A repository whose committed manifests are the old ones and whose working tree holds the crawl."""

    def __init__(self, tmp: Path, added: list[str]):
        self.root = tmp / "repo"
        self.fake = tmp / "fake"
        self.runner = tmp / "runner"
        (self.root / "Contracts/apple").mkdir(parents=True)
        (self.root / "Tests/Fixtures/docc").mkdir(parents=True)
        self.fake.mkdir()
        self.runner.mkdir()
        (tmp / "bin").mkdir()
        gh = tmp / "bin/gh"
        gh.write_text(FAKE_GH)
        gh.chmod(0o755)
        old = {"business": manifest("business", "2.8", [endpoint("a")]), "school": manifest("school", "1.8", [endpoint("s")])}
        for scope, data in old.items():
            (self.root / f"Contracts/apple/{scope}-{data['version']}.json").write_text(json.dumps(data, indent=2) + "\n")
        (self.root / "Tests/Fixtures/docc/keep").write_text("x\n")
        for cmd in (["git", "init", "-q"], ["git", "add", "-A"],
                    ["git", "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "old"]):
            run(cmd, self.root)
        (self.runner / "before").mkdir()
        for f in (self.root / "Contracts/apple").glob("*.json"):
            (self.runner / "before" / f.name).write_text(f.read_text())
        new = manifest("business", "2.8", [endpoint("a")] + [endpoint(n) for n in added])
        (self.root / "Contracts/apple/business-2.8.json").write_text(json.dumps(new, indent=2) + "\n")
        self.env = {**os.environ, "PATH": f"{tmp / 'bin'}:{os.environ['PATH']}", "FAKE": str(self.fake),
                    "RUNNER_TEMP": str(self.runner), "GITHUB_STEP_SUMMARY": str(tmp / "summary.md"),
                    "GH_TOKEN": "none", "GITHUB_SERVER_URL": "https://github.example", "GITHUB_REPOSITORY": "o/r",
                    "GITHUB_RUN_ID": "1"}

    def issues(self, issues: list[dict], view: dict | None = None) -> None:
        (self.fake / "issues.json").write_text(json.dumps(issues))
        (self.fake / "view.json").write_text(json.dumps(view or {"body": "", "comments": []}))

    def run(self) -> subprocess.CompletedProcess:
        return run(["bash", "-e", str(REPORT)], self.root, self.env)

    def fingerprint(self) -> str:
        diff = run(["git", "diff", "--cached", "--", "Contracts", "Tests/Fixtures/docc"], self.root).stdout
        return hashlib.sha256(diff.encode()).hexdigest()[:16]

    def posted(self) -> str:
        p = self.fake / "posted"
        return p.read_text() if p.exists() else ""

    def kind(self) -> str:
        p = self.fake / "kind"
        return p.read_text().strip() if p.exists() else "nothing"


def report_cases() -> None:
    with tempfile.TemporaryDirectory() as t:
        c = Case(Path(t), ["b"])
        c.issues([])
        r = c.run()
        fp = c.fingerprint()
        check(r.returncode == 0, f"no open issue: step exits 0 ({r.stderr[-200:]})")
        check(c.kind() == "created", "no open issue: an issue is created")
        check(f"drift-fingerprint: {fp}" in c.posted(), "the fingerprint is the sha256 of the staged diff")

    fps = []
    for added in (["b"], ["c"]):
        with tempfile.TemporaryDirectory() as t:
            c = Case(Path(t), added)
            c.issues([])
            c.run()
            fps.append(re.search(r"drift-fingerprint: (\w+)", c.posted()).group(1))
    check(fps[0] != fps[1], "two different drifts have two different fingerprints")

    bot = {"number": 7, "author": "github-actions"}
    with tempfile.TemporaryDirectory() as t:
        c = Case(Path(t), ["b"])
        c.issues([bot], {"body": f"<!-- drift-fingerprint: {fp} -->", "comments": []})
        c.run()
        check(c.kind() == "nothing", "open issue holding the fingerprint in its body: nothing is posted")

    with tempfile.TemporaryDirectory() as t:
        c = Case(Path(t), ["b"])
        c.issues([bot], {"body": "<!-- drift-fingerprint: 0000000000000000 -->", "comments": []})
        c.run()
        check(c.kind() == "commented 7", "open issue with an older fingerprint: a comment is added to it")
        check(f"drift-fingerprint: {c.fingerprint()}" in c.posted(), "the comment carries the new fingerprint")

    with tempfile.TemporaryDirectory() as t:
        c = Case(Path(t), ["b"])
        mine = {"author": {"login": "github-actions"}, "body": f"<!-- drift-fingerprint: {fp} -->"}
        c.issues([bot], {"body": "old", "comments": [mine]})
        c.run()
        check(c.kind() == "nothing", "the job's own comment holding the fingerprint: nothing is posted")

    with tempfile.TemporaryDirectory() as t:
        c = Case(Path(t), ["b"])
        stranger = {"author": {"login": "someone"}, "body": f"<!-- drift-fingerprint: {fp} -->"}
        c.issues([bot], {"body": "old", "comments": [stranger]})
        c.run()
        check(c.kind() == "commented 7", "a stranger's comment holding the fingerprint does not silence the job")

    with tempfile.TemporaryDirectory() as t:
        c = Case(Path(t), ["b"])
        c.issues([{"number": 9, "author": "someone"}], {"body": f"<!-- drift-fingerprint: {fp} -->", "comments": []})
        c.run()
        check(c.kind() == "created", "a stranger's issue with the title does not count as the open drift issue")
        check("--author app/github-actions" in (c.fake / "calls").read_text(), "the issue list is asked for the job's author only")

    with tempfile.TemporaryDirectory() as t:
        c = Case(Path(t), [])
        (c.root / "Contracts/apple/business-2.8.json").write_text((c.runner / "before/business-2.8.json").read_text())
        c.issues([])
        r = c.run()
        check(r.returncode == 0 and "No drift." in r.stdout and not (c.fake / "calls").exists(), "no drift: says so and calls gh not at all")

    with tempfile.TemporaryDirectory() as t:
        c = Case(Path(t), [f"{'n' * 60}{i}" for i in range(2500)])
        (c.root / "Contracts/apple/guides.json").write_text(json.dumps({"guides": {"g": {"text": ["word " * 20] * 2000}}}, indent=1) + "\n")
        c.issues([])
        r = c.run()
        body = c.posted()
        check(r.returncode == 0, f"a very large drift: step exits 0 ({r.stderr[-200:]})")
        check(0 < len(body) <= 65536 and len(body.encode()) <= 61000, f"a very large drift: body is under GitHub's limit ({len(body)} characters)")
        check("Report cut at" in body, "a very large drift: the body says it was cut and how to see all of it")
        check(f"drift-fingerprint: {c.fingerprint()}" in body, "a very large drift: the fingerprint survives the cut")
        check(sum(1 for line in body.splitlines() if line.startswith("```")) % 2 == 0, "a very large drift: no code fence is left open")


def summary_cases() -> None:
    sys.path.insert(0, str(ROOT / "scripts"))
    import contract_summary

    def ep(**extra):
        base = {"method": "GET", "path": "/v1/x", "abstract": "a", "introducedAt": "2.7",
                "parameters": [{"name": "p", "in": "query", "type": {"text": "string"}}],
                "responses": [{"status": 200, "reason": "OK", "type": {"text": "X"}}]}
        base.update(extra)
        return base

    def prop(**extra):
        return {"name": "q", "type": {"text": "string"}, "allowedTypes": ["a"], "maximum": 10, "minimum": 1, **extra}

    def man(endpoint_, prop_, abstract, introduced):
        return {"scope": "business", "version": "2.8", "counts": {}, "endpoints": [endpoint_],
                "objects": {"O": {"abstract": abstract, "introducedAt": introduced, "properties": [prop_]}}, "enums": {}}

    old = man(ep(), prop(), "old", "2.7")
    new = man(ep(abstract="b", introducedAt="2.8",
                 parameters=[{"name": "p", "in": "query", "type": {"text": "integer"}}],
                 responses=[{"status": 200, "reason": "Fine", "type": {"text": "Y"}}]),
              prop(allowedTypes=["b"], maximum=20, minimum=2), "new", "2.8")
    text = "\n".join(contract_summary.summary(old, new))
    for needle in ("~ parameter query:p type:", "~ status 200 type:", "~ status 200 reason:", "~ abstract:", "~ introducedAt:",
                   "~ property q allowedTypes:", "~ property q maximum:", "~ property q minimum:"):
        check(needle in text, f"contract_summary names: {needle}")
    check(text.count("~ abstract:") == 2 and text.count("~ introducedAt:") == 2, "contract_summary names an object's abstract and introducedAt too")


def scrub_cases() -> None:
    sys.path.insert(0, str(ROOT / "scripts"))
    import apple_contracts as gen

    jwt = "eyJhbGciOiJFUzI1NiIsImtpZCI6IkQ4M1lYTkI3VjIifQ.eyJzdWIiOiJTQ0hPT0wiLCJhdWQiOiJ4In0.MEQCIGabc"
    pem = "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA+abc/defghijklmnopqrstuvwxyz0123=="
    slug = "implementing-oauth-for-the-apple-school-manager-and-apple-business-api"
    check(gen.scrub(jwt) == "(sample)", "scrub: a JWT is a sample")
    check(gen.scrub(pem) == "(sample)", "scrub: a base64 or PEM-like body with + / = is a sample")
    check(gen.scrub("hmacsha256=" + "a1" * 32) == "hmacsha256=(sample)", "scrub: a hex digest is a sample; the text before it stays")
    url = '"self": "https://api-business.apple.com/v1/mdmServers/1F97349736CF4614A94F624E705841AD"'
    check(gen.scrub(url) == url, "scrub: a URL with an identifier stays")
    check(gen.scrub(f"see {slug} now") == f"see {slug} now", "scrub: a hyphenated URL slug stays")
    check(gen.scrub("a/b/c/" + "lower-words-only-" * 4) == "a/b/c/" + "lower-words-only-" * 4, "scrub: a long lower-case path stays")


def main() -> int:
    report_cases()
    summary_cases()
    scrub_cases()
    if failures:
        print(f"{len(failures)} failed", file=sys.stderr)
        return 1
    print("all ok")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
