#!/usr/bin/env python3
"""Generate the Apple API contract manifests from Apple's DocC JSON (plan §3.10).

Apple publishes no OpenAPI spec for the Apple Business API or the Apple School Manager API, but every
documentation page is machine-readable JSON under
https://developer.apple.com/tutorials/data/documentation/<root>/<slug>.json, with the endpoint
(`restEndpoint`), its parameters (`restParameters`, with `allowedValues`/`maximum`), body
(`restBody`), status codes (`restResponses`), object properties (`properties`), enum values
(`possibleValues`) and example requests and responses (code listings).

This crawler walks both documentation roots and writes, deterministically (sorted, no timestamps, so a
re-run that finds nothing new changes nothing):

    Contracts/apple/business-<version>.json   endpoints, objects, enums
    Contracts/apple/school-<version>.json
    Contracts/apple/guides.json               the words of Apple's three guides the code is written from (GUIDES)
    Tests/Fixtures/docc/<scope>/<slug>.response.json   each JSON example, as Apple wrote it (key order kept)
    Tests/Fixtures/docc/<scope>/<slug>.request.json    each JSON request body found in an example
    .../<slug>.request.2.json, .3, ...                 the second and later examples of the same kind on a page
                                                       (create-an-orgdeviceactivity has five request bodies)

Downloaded pages are DATA: parsed as JSON and nothing else, capped in size and count, fetched only from
developer.apple.com over HTTPS, and never written anywhere but the outputs above. Run it isolated
(`python3 -I -B`), standard library only:

    python3 -I -B scripts/apple_contracts.py --out Contracts/apple --examples Tests/Fixtures/docc

The weekly drift job (.github/workflows/contracts-drift.yml) runs it and opens an issue with the diff.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

HOST = "developer.apple.com"
DATA = f"https://{HOST}/tutorials/data"
ROOTS = {"business": "applebusinessapi", "school": "appleschoolmanagerapi"}
# Apple's guides sit under another documentation root, which the crawl of ROOTS never reaches. The code is written from
# three of them: the changelog (new versions, deprecations and removals are announced there), the OAuth guide (the
# token URL, the assertion's audience and lifetime, the scopes: ClientAssertion, TokenBroker) and the webhook guide (the
# payloads WebhookTests holds). Their words are kept, so a change to any of them is drift.
GUIDE_ROOT = "apple-school-and-business-manager-api"
GUIDES = ("apple-school-manager-and-apple-business-api-changelog",
          "implementing-oauth-for-the-apple-school-manager-and-apple-business-api",
          "understanding-apple-business-api-webhook-events")
# Apple's sample tokens and digests (a JWT's parts, an HMAC, a base64 or PEM body) are long unbroken runs: kept out of
# the repo, where a secret scanner would read them as real. A run is 50 or more of letters, digits and `_ . -`, and
# it is written "(sample)" only when it looks like a token: all hex digits with at least one digit (a digest), or holding
# an upper-case letter, a lower-case letter and a digit (a JWT part). A hyphenated URL slug is words, so it stays. A
# longer run that also holds `/` and a `+` or ends in `=` is base64 (a PEM body): the whole of it is judged. Without
# `+` or `=` a `/` ends a run, so a URL such as https://host/v1/orgDevices/XABC123DEF4 is never mistaken for one.
SAMPLE_BASE64 = re.compile(r"[A-Za-z0-9_.\-+/]{50,}={0,2}")
SAMPLE = re.compile(r"[A-Za-z0-9_.\-]{50,}")


def _token_like(run: str) -> bool:
    digit = any(c.isdigit() for c in run)
    if digit and re.fullmatch(r"[0-9A-Fa-f]+", run):
        return True
    if digit and any(c.islower() for c in run) and any(c.isupper() for c in run):
        return True
    return digit and "+" in run


def scrub(text: str) -> str:
    def plain(text: str) -> str:
        return SAMPLE.sub(lambda m: "(sample)" if _token_like(m.group(0)) else m.group(0), text)

    def base64(m: re.Match) -> str:
        run = m.group(0)
        if "+" in run or run.endswith("="):
            return "(sample)" if _token_like(run) else run
        return plain(run)

    return SAMPLE_BASE64.sub(base64, text)


MAX_PAGES = 1500          # per root; both roots are a few hundred pages today
MAX_BYTES = 4 * 1024 * 1024
DELAY = 0.05              # be gentle with Apple's CDN


class NoRedirects(urllib.request.HTTPRedirectHandler):
    """A redirect is refused before it is followed, so no request ever leaves developer.apple.com."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise SystemExit(f"{req.full_url} redirected to {newurl}; refusing to follow")


OPENER = urllib.request.build_opener(NoRedirects)


def fetch(url_path: str) -> dict | None:
    """One DocC page as JSON, or None when it doesn't exist. Only developer.apple.com, only HTTPS."""
    url = f"{DATA}{url_path}.json"
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme != "https" or parsed.hostname != HOST:
        raise SystemExit(f"refusing to fetch {url}")
    request = urllib.request.Request(url, headers={"User-Agent": "swiftabapit-contracts/1"})
    try:
        with OPENER.open(request, timeout=30) as response:
            body = response.read(MAX_BYTES + 1)
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return None
        raise
    if len(body) > MAX_BYTES:
        raise SystemExit(f"{url} is larger than {MAX_BYTES} bytes")
    time.sleep(DELAY)
    return json.loads(body)


def text_of(tokens) -> str:
    """The plain text of a DocC token or inline-content list."""
    if isinstance(tokens, str):
        return tokens
    out = []
    for token in tokens or []:
        if not isinstance(token, dict):
            continue
        if "text" in token:
            out.append(str(token["text"]))
        elif "inlineContent" in token:
            out.append(text_of(token["inlineContent"]))
        elif "code" in token and isinstance(token["code"], str):
            out.append(token["code"])
    return "".join(out)


def prose(content) -> str:
    """A paragraph list's text, whitespace collapsed."""
    parts = [text_of(block.get("inlineContent")) for block in content or [] if isinstance(block, dict)]
    return re.sub(r"\s+", " ", " ".join(parts)).strip()


def discussion_of(sections) -> str:
    """An endpoint page's prose outside its examples: the rules Apple states only in words (a deadline's limit, what a
    delete refuses, how filters combine). Paragraphs and table cells, in page order; headings, code listings and the
    example tabs are left out."""
    parts = []

    def walk(node):
        if isinstance(node, dict):
            if node.get("type") in ("codeListing", "heading") or "tabs" in node:
                return
            if node.get("type") == "paragraph":
                parts.append(text_of(node.get("inlineContent")))
                return
            for value in node.values():
                walk(value)
        elif isinstance(node, list):
            for value in node:
                walk(value)

    walk(sections)
    return re.sub(r"\s+", " ", " ".join(part for part in parts if part)).strip()


def guide_text(page: dict) -> list[str]:
    """A guide's words in page order: one entry per heading (`# `), paragraph or table cell, and per line of a code
    listing. A link is written as the title of the page it names."""
    references = page.get("references") or {}
    lines = []

    def words(tokens) -> str:
        out = []
        for token in tokens or []:
            if not isinstance(token, dict):
                continue
            if token.get("type") == "reference":
                target = references.get(token.get("identifier")) or {}
                out.append(str(target.get("title") or token.get("identifier") or ""))
            elif "inlineContent" in token:
                out.append(words(token["inlineContent"]))
            elif isinstance(token.get("text"), str):
                out.append(token["text"])
            elif isinstance(token.get("code"), str):
                out.append(token["code"])
        return "".join(out)

    def walk(node):
        if isinstance(node, dict):
            kind = node.get("type")
            if kind == "heading":
                lines.append("# " + str(node.get("text", "")))
            elif kind == "paragraph":
                text = re.sub(r"\s+", " ", words(node.get("inlineContent"))).strip()
                if text:
                    lines.append(scrub(text))
            elif kind == "codeListing":
                lines.extend(scrub(str(line)) for line in node.get("code", []))
            else:
                for value in node.values():
                    walk(value)
        elif isinstance(node, list):
            for value in node:
                walk(value)

    walk(page.get("primaryContentSections", []))
    return lines


def guides() -> dict:
    """The three guides' titles and words. A guide that is gone stops the run: Apple moved or removed it."""
    found = {}
    for slug in GUIDES:
        page = fetch(f"/documentation/{GUIDE_ROOT}/{slug}")
        if page is None:
            raise SystemExit(f"the guide {slug} is gone from /documentation/{GUIDE_ROOT}: find where it went and update GUIDES")
        found[slug] = {"title": page.get("metadata", {}).get("title", ""), "text": guide_text(page)}
    return {"source": f"https://{HOST}/documentation/{GUIDE_ROOT}", "generator": "scripts/apple_contracts.py", "guides": found}


def type_of(type_tokens) -> dict:
    """A property's or parameter's type: its text, and the DocC type it names, if any."""
    found = {"text": text_of(type_tokens)}
    names = [t.get("text") for t in type_tokens or [] if isinstance(t, dict) and t.get("kind") == "typeIdentifier"]
    if names:
        found["types"] = names
    return found


def constraints(attributes) -> dict:
    found = {}
    for attribute in attributes or []:
        kind = attribute.get("kind")
        if kind == "allowedValues":
            found["allowedValues"] = list(attribute.get("values", []))
        elif kind in ("maximum", "minimum", "maximumLength", "minimumLength", "default"):
            found[kind] = attribute.get("value")
        elif kind == "allowedTypes":
            found["allowedTypes"] = [text_of(t) for t in attribute.get("values", [])]
    return found


def code_listings(sections) -> list[dict]:
    """Every code listing on the page, with the tab it sits under (Request / Response)."""
    listings = []

    def walk(node, tab):
        if isinstance(node, dict):
            if node.get("type") == "codeListing":
                listings.append({"tab": tab, "syntax": node.get("syntax"), "code": "\n".join(node.get("code", []))})
                return
            if "tabs" in node:
                for entry in node["tabs"]:
                    for item in entry.get("content", []):
                        walk(item, entry.get("title", tab))
                return
            for value in node.values():
                walk(value, tab)
        elif isinstance(node, list):
            for value in node:
                walk(value, tab)

    walk(sections, None)
    return listings


def json_in(code: str):
    """The JSON a listing holds: the listing itself, or the body a curl example sends (-d '…')."""
    try:
        return json.loads(code)
    except ValueError:
        pass
    match = re.search(r"(?:-d|--data(?:-raw)?)\s+'(.*)'", code, re.S)
    if match:
        try:
            return json.loads(match.group(1))
        except ValueError:
            return None
    return None


def parse_page(page: dict, slug: str) -> tuple[str, dict]:
    """(kind, record) for one page: an endpoint, an object, an enum, or other."""
    meta = page.get("metadata", {})
    sections = page.get("primaryContentSections", [])
    by_kind = {}
    for section in sections:
        by_kind.setdefault(section.get("kind"), []).append(section)
    record = {"title": meta.get("title", ""), "slug": slug}
    abstract = text_of(page.get("abstract"))
    if abstract:
        record["abstract"] = re.sub(r"\s+", " ", abstract).strip()
    if meta.get("platforms"):
        record["introducedAt"] = meta["platforms"][0].get("introducedAt")
        # DocC marks a deprecation as `deprecated: true` or, with a version, as `deprecatedAt`.
        if meta["platforms"][0].get("deprecated") or meta["platforms"][0].get("deprecatedAt"):
            record["deprecated"] = True
        if meta["platforms"][0].get("deprecatedAt"):
            record["deprecatedAt"] = meta["platforms"][0].get("deprecatedAt")
    if page.get("deprecationSummary"):
        record["deprecationSummary"] = prose(page.get("deprecationSummary"))

    if "restEndpoint" in by_kind:
        tokens = by_kind["restEndpoint"][0].get("tokens", [])
        method = next((t["text"] for t in tokens if t.get("kind") == "method"), "")
        base = next((t["text"] for t in tokens if t.get("kind") == "baseURL"), "")
        path = "".join(t["text"] for t in tokens if t.get("kind") in ("path", "parameter"))
        record.update({"method": method, "baseURL": base, "path": "/" + path.lstrip("/")})
        params = []
        for section in by_kind.get("restParameters", []):
            for item in section.get("items", []):
                entry = {"name": item.get("name"), "in": section.get("source"), "required": bool(item.get("required")),
                         "type": type_of(item.get("type"))}
                entry.update(constraints(item.get("attributes")))
                text = prose(item.get("content"))
                if text:
                    entry["description"] = text
                params.append(entry)
        record["parameters"] = sorted(params, key=lambda p: (p["in"] or "", p["name"] or ""))
        for section in by_kind.get("restBody", []):
            record["body"] = {"mimeType": section.get("mimeType"), "type": type_of(section.get("bodyContentType")),
                              "parameters": [dict({"name": i.get("name"), "required": bool(i.get("required")),
                                                   "type": type_of(i.get("type"))}, **constraints(i.get("attributes")))
                                             for i in section.get("parameters", [])]}
        responses = []
        for section in by_kind.get("restResponses", []):
            for item in section.get("items", []):
                responses.append({"status": item.get("status"), "reason": item.get("reason", ""),
                                  "type": type_of(item.get("type"))})
        record["responses"] = sorted(responses, key=lambda r: r["status"] or 0)
        discussion = discussion_of(by_kind.get("content", []))
        if discussion:
            record["discussion"] = discussion
        return "endpoint", record

    if "properties" in by_kind:
        props = []
        for section in by_kind["properties"]:
            for item in section.get("items", []):
                entry = {"name": item.get("name"), "required": bool(item.get("required")), "type": type_of(item.get("type"))}
                entry.update(constraints(item.get("attributes")))
                if item.get("deprecated"):
                    entry["deprecated"] = True
                for extra in ("readOnly", "introducedVersion"):
                    if item.get(extra) is not None:
                        entry[extra] = item.get(extra)
                text = prose(item.get("content"))
                if text:
                    entry["description"] = text
                props.append(entry)
        record["properties"] = sorted(props, key=lambda p: p["name"] or "")
        return "object", record

    if "possibleValues" in by_kind:
        record["values"] = [v.get("name") for v in by_kind["possibleValues"][0].get("values", [])]
        return "enum", record

    return "other", record


def crawl(root: str) -> dict:
    """Every page under /documentation/<root>/ reachable from the root's references."""
    prefix = f"/documentation/{root}"
    start = fetch(prefix)
    if start is None:
        raise SystemExit(f"no DocC root at {prefix}")
    version = (start.get("metadata", {}).get("platforms") or [{}])[0].get("introducedAt", "unknown")
    pages, queue, seen = {}, [], {prefix}

    def enqueue(page):
        for ref in (page.get("references") or {}).values():
            url = ref.get("url") if isinstance(ref, dict) else None
            if isinstance(url, str) and url.lower().startswith(prefix + "/") and url.lower() not in seen:
                seen.add(url.lower())
                queue.append(url.lower())

    enqueue(start)
    while queue:
        if len(pages) >= MAX_PAGES:
            raise SystemExit(f"{root}: more than {MAX_PAGES} pages; raise MAX_PAGES after checking why")
        url = queue.pop(0)
        page = fetch(url)
        if page is None:
            continue
        pages[url[len(prefix) + 1:]] = page
        enqueue(page)
    return {"version": version, "pages": pages}


def manifest(scope: str, root: str, crawled: dict, examples_dir: Path | None) -> dict:
    endpoints, objects, enums = [], {}, {}
    for slug in sorted(crawled["pages"]):
        page = crawled["pages"][slug]
        kind, record = parse_page(page, slug)
        if kind == "endpoint":
            examples = []
            for listing in code_listings(page.get("primaryContentSections", [])):
                body = json_in(listing["code"])
                if body is None:
                    continue
                role = "request" if (listing["tab"] or "").lower().startswith("request") else "response"
                examples.append(role)
                if examples_dir is not None:
                    count = examples.count(role)
                    suffix = f".{count}" if count > 1 else ""
                    out = examples_dir / scope / f"{slug.replace('/', '_')}.{role}{suffix}.json"
                    out.parent.mkdir(parents=True, exist_ok=True)
                    out.write_text(json.dumps(body, indent=2, ensure_ascii=True) + "\n")  # Apple's key order, as written
            record["examples"] = sorted(examples)
            endpoints.append(record)
        elif kind == "object":
            objects[record["title"] or slug] = record
        elif kind == "enum":
            enums[record["title"] or slug] = record
    endpoints.sort(key=lambda e: (e["path"], e["method"]))
    return {
        "source": f"https://{HOST}/documentation/{root}",
        "scope": scope,
        "version": crawled["version"],
        "generator": "scripts/apple_contracts.py",
        "counts": {"endpoints": len(endpoints), "objects": len(objects), "enums": len(enums)},
        "endpoints": endpoints,
        "objects": dict(sorted(objects.items())),
        "enums": dict(sorted(enums.items())),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--out", type=Path, required=True, help="Contracts/apple")
    parser.add_argument("--examples", type=Path, help="Tests/Fixtures/docc")
    parser.add_argument("--scope", choices=sorted(ROOTS), action="append", help="default: both")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    for scope in args.scope or sorted(ROOTS):
        root = ROOTS[scope]
        if args.examples is not None:
            for old in (args.examples / scope).glob("*.json"):
                old.unlink()
        crawled = crawl(root)
        if not re.fullmatch(r"[0-9]{1,3}(\.[0-9]{1,3}){0,2}", str(crawled["version"])):
            raise SystemExit(f"{scope}: the page's version {crawled['version']!r} isn't a version number")
        result = manifest(scope, root, crawled, args.examples)
        for old in args.out.glob(f"{scope}-*.json"):
            old.unlink()
        path = args.out / f"{scope}-{result['version']}.json"
        path.write_text(json.dumps(result, indent=1, sort_keys=False, ensure_ascii=True) + "\n")
        print(f"{scope}: {result['counts']} → {path}", file=sys.stderr)
    if not args.scope:
        path = args.out / "guides.json"
        path.write_text(json.dumps(guides(), indent=1, sort_keys=False, ensure_ascii=True) + "\n")
        print(f"guides: {len(GUIDES)} → {path}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
