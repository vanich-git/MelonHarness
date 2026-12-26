#!/usr/bin/env python3
"""Helper for porting DeepSeek Harness (DSH) releases into Melon Harness.

Usage:
  Scripts/dsh_upstream.py check
      Show the latest DSH release next to the local app version.
  Scripts/dsh_upstream.py releases [--since TAG]
      List DSH releases (optionally only newer than TAG).
  Scripts/dsh_upstream.py notes [TAG]
      Print the release notes of TAG (default: latest release).
  Scripts/dsh_upstream.py tools [TAG] [--catalog-file PATH]
      Compare DSH's generated tool catalog at TAG with Melon Harness's
      canonical tool names.
  Scripts/dsh_upstream.py sync [TAG] [--catalog-file PATH] [--no-version]
      One-step update for a new DSH release: save the catalog snapshot,
      regenerate DSHToolSchemas.swift, set the app version from the tag,
      write Design/dsh-baseline.json and print the porting checklist.

Network: public GitHub API/raw content only, no token required.
"""
from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import plistlib
import re
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = "deepseek-ai/deepseek-harness"
API = f"https://api.github.com/repos/{REPO}"
RAW = f"https://raw.githubusercontent.com/{REPO}"
USER_AGENT = "MelonHarness-Upstream-Helper"
BASELINE = ROOT / "Design" / "dsh-baseline.json"
SNAPSHOT = ROOT / "Design" / "dsh-tool-catalog.md"
GEN_SCRIPT = ROOT / "Scripts" / "gen_dsh_tool_schemas.py"
PLIST_PATH = ROOT / "MelonHarnessV2" / "Support" / "Info.plist"

# Dynamic DSH tools that are not headings in docs/tool-catalog.md but are part
# of the 0.3.0 model contract. Keep this list when DSH adds more.
DYNAMIC_TOOLS = ["cua_run_code", "subagent_fork"]


def get_text(url: str, timeout: int = 30) -> str:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.read().decode("utf-8")


def get_json(url: str):
    return json.loads(get_text(url))


def local_version() -> str:
    with PLIST_PATH.open("rb") as handle:
        data = plistlib.load(handle)
    return str(data.get("CFBundleShortVersionString", "0"))


def local_tools() -> list[str]:
    source = (ROOT / "MelonHarnessV2" / "Services" / "ToolSchemas.swift").read_text(encoding="utf-8")
    match = re.search(r"static let canonicalNames:\s*\[String\]\s*=\s*\[(.*?)\]", source, re.S)
    if not match:
        raise SystemExit("could not find canonicalNames in ToolSchemas.swift")
    return re.findall(r'"([^"]+)"', match.group(1))


def releases() -> list[dict]:
    return get_json(f"{API}/releases?per_page=100")


def release_by_tag(tag: str) -> dict:
    try:
        return get_json(f"{API}/releases/tags/{tag}")
    except urllib.error.HTTPError as error:
        if error.code == 404:
            raise SystemExit(f"release not found: {tag}")
        raise


def latest_release() -> dict:
    items = releases()
    if not items:
        raise SystemExit("no releases returned by GitHub")
    return items[0]


def normalize_tag(tag: str) -> str:
    prefix = "dsh-v"
    return tag[len(prefix):] if tag.startswith(prefix) else tag


def app_version_from_tag(tag: str) -> str:
    """dsh-v0.3.0-rc.5 -> 0.3.0-rc5 (the version format used by Melon Harness)."""
    version = normalize_tag(tag)
    version = re.sub(r"-rc\.(\d+)$", r"-rc\1", version)
    return version


def version_parts(text: str):
    text = text.strip().lstrip("vV")
    text = text.split("+", 1)[0]
    core, _, pre = text.partition("-")
    numbers = []
    for piece in core.split("."):
        try:
            numbers.append(int(piece))
        except ValueError:
            numbers.append(0)
    while len(numbers) < 3:
        numbers.append(0)
    return numbers, pre


def version_compare(left: str, right: str) -> int:
    left_nums, left_pre = version_parts(left)
    right_nums, right_pre = version_parts(right)
    if left_nums != right_nums:
        return 1 if left_nums > right_nums else -1
    if left_pre == right_pre:
        return 0
    if not left_pre:
        return 1
    if not right_pre:
        return -1

    def tokens(pre: str) -> list[str]:
        result = []
        for identifier in pre.split("."):
            for piece in re.findall(r"\d+|[^\d]+", identifier):
                result.append(piece)
        return result

    left_tokens, right_tokens = tokens(left_pre), tokens(right_pre)
    for index in range(max(len(left_tokens), len(right_tokens))):
        if index >= len(left_tokens):
            return -1
        if index >= len(right_tokens):
            return 1
        l, r = left_tokens[index], right_tokens[index]
        if l.isdigit() and r.isdigit():
            if int(l) != int(r):
                return 1 if int(l) > int(r) else -1
        elif l != r:
            return 1 if l > r else -1
    return 0


def catalog_ref(tag: str) -> str:
    return tag if tag.startswith("dsh-v") else f"dsh-v{tag}"


def parse_catalog_tools(text: str) -> list[str]:
    seen: list[str] = []
    for name in re.findall(r"^### `([^`]+)`", text, re.M):
        if name not in seen:
            seen.append(name)
    return seen


def fetch_catalog(tag: str) -> str:
    return get_text(f"{RAW}/{catalog_ref(tag)}/docs/tool-catalog.md")


def dsh_tools(tag: str) -> list[str]:
    return parse_catalog_tools(fetch_catalog(tag))


def load_baseline() -> dict:
    if not BASELINE.exists():
        return {}
    try:
        return json.loads(BASELINE.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}


def baseline_tag() -> str:
    return str(load_baseline().get("tag", ""))


def set_plist_version(version: str) -> tuple[str, bool]:
    old = local_version()
    if old == version:
        return old, False
    text = PLIST_PATH.read_text(encoding="utf-8")
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        pattern = rf"(<key>{key}</key>\s*<string>)[^<]*(</string>)"
        text, count = re.subn(pattern, lambda match: match.group(1) + version + match.group(2), text, count=1)
        if count != 1:
            raise SystemExit(f"could not update {key} in {PLIST_PATH}")
    PLIST_PATH.write_text(text, encoding="utf-8")
    return old, True


def cmd_check(_args) -> int:
    latest = latest_release()
    tag = latest.get("tag_name", "")
    version = normalize_tag(tag)
    mine = local_version()
    comparison = version_compare(version, mine)
    print(f"Melon Harness: {mine}")
    print(f"DeepSeek Harness latest: {version} ({tag}, {latest.get('published_at', '?')})")
    print(f"Release page: {latest.get('html_url', '?')}")
    if comparison > 0:
        print("Status: DSH is newer — run `Scripts/dsh_upstream.py sync` and port the user-facing changes.")
    elif comparison == 0:
        print("Status: versions match.")
    else:
        print("Status: local version is ahead of the latest DSH release.")
    return 0


def cmd_releases(args) -> int:
    items = releases()
    since_version = None
    if args.since:
        since = release_by_tag(catalog_ref(args.since))
        since_version = normalize_tag(since.get("tag_name", args.since))
    for item in items:
        tag = item.get("tag_name", "")
        version = normalize_tag(tag)
        if since_version and version_compare(version, since_version) <= 0:
            continue
        title = (item.get("name") or tag).replace("\n", " ")
        print(f"{version:18} {item.get('published_at', '')}  {item.get('html_url', '')}  {title}")
    return 0


def cmd_notes(args) -> int:
    release = release_by_tag(catalog_ref(args.tag)) if args.tag else latest_release()
    print(f"# {release.get('tag_name')} ({release.get('published_at')})")
    print(release.get("html_url", ""))
    print()
    print(release.get("body", ""))
    return 0


def cmd_tools(args) -> int:
    if args.catalog_file:
        text = Path(args.catalog_file).read_text(encoding="utf-8")
        tag = args.tag or "local-catalog"
        upstream = parse_catalog_tools(text)
    else:
        tag = args.tag or baseline_tag() or latest_release().get("tag_name", "")
        upstream = dsh_tools(tag)
    local = local_tools()
    upstream_all = list(upstream)
    for dynamic in DYNAMIC_TOOLS:
        if dynamic not in upstream_all:
            upstream_all.append(dynamic)
    upstream_set, local_set = set(upstream), set(local)
    all_upstream_set = set(upstream_all)
    missing = sorted(upstream_set - local_set)
    extra = sorted(local_set - all_upstream_set)
    dynamic_covered = sorted(set(DYNAMIC_TOOLS) & local_set)
    print(f"Reference: {REPO} @ {catalog_ref(tag) if tag != 'local-catalog' else tag}")
    print(f"DSH catalog tools: {len(upstream)} · dynamic: {len(DYNAMIC_TOOLS)} · total: {len(upstream_all)}")
    print(f"Melon Harness canonical tools: {len(local)} · dynamic covered: {', '.join(dynamic_covered) or '—'}")
    print(f"Common catalog: {len(upstream_set & local_set)} · DSH-only: {len(missing)} · Melon-only: {len(extra)}")
    print()
    print("DSH-only (not exposed by Melon Harness under the same name):")
    for name in missing:
        print(f"  - {name}")
    if not missing:
        print("  (none)")
    print()
    print("Melon-only (dynamic DSH tools and native additions):")
    for name in extra:
        print(f"  - {name}")
    if not extra:
        print("  (none)")
    return 0


def cmd_sync(args) -> int:
    if args.catalog_file:
        tag = args.tag or baseline_tag() or "dsh-v0.0.0-local"
        catalog_text = Path(args.catalog_file).read_text(encoding="utf-8")
    else:
        tag = args.tag or latest_release().get("tag_name", "")
        catalog_text = fetch_catalog(tag)
    if not tag.startswith("dsh-v"):
        tag = f"dsh-v{tag}"
    new_tools = parse_catalog_tools(catalog_text)
    if not new_tools:
        raise SystemExit("tool catalog is empty or has no `### ` headings")

    previous_baseline = load_baseline()
    previous_tag = str(previous_baseline.get("tag", ""))
    previous_tools = list(previous_baseline.get("catalogToolsList", []))
    if not previous_tools and SNAPSHOT.exists():
        previous_tools = parse_catalog_tools(SNAPSHOT.read_text(encoding="utf-8"))
    added = sorted(set(new_tools) - set(previous_tools)) if previous_tools else []
    removed = sorted(set(previous_tools) - set(new_tools)) if previous_tools else []

    SNAPSHOT.write_text(catalog_text, encoding="utf-8")
    catalog_sha = hashlib.sha256(catalog_text.encode("utf-8")).hexdigest()
    print(f"Catalog snapshot: {SNAPSHOT.relative_to(ROOT)} ({len(new_tools)} tools, sha256 {catalog_sha[:12]}…)")

    generated = subprocess.run(
        [sys.executable, str(GEN_SCRIPT), tag, "--catalog-file", str(SNAPSHOT)],
        cwd=str(ROOT),
        text=True,
        capture_output=True,
    )
    if generated.returncode != 0:
        print(generated.stdout)
        print(generated.stderr, file=sys.stderr)
        return generated.returncode
    print(generated.stdout.strip())

    app_version = app_version_from_tag(tag)
    if args.no_version:
        print(f"Info.plist: версия не изменена (--no-version, целевая {app_version})")
    else:
        old_version, changed = set_plist_version(app_version)
        if changed:
            print(f"Info.plist: версия {old_version} → {app_version}")
        else:
            print(f"Info.plist: версия уже {app_version}")

    local = local_tools()
    local_set = set(local)
    missing = [name for name in new_tools if name not in local_set]
    baseline = {
        "schema": 1,
        "tag": tag,
        "appVersion": app_version,
        "syncedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "catalogTools": len(new_tools),
        "dynamicTools": DYNAMIC_TOOLS,
        "canonicalTools": len(local),
        "catalogSHA256": catalog_sha,
        "catalogToolsList": new_tools,
    }
    BASELINE.write_text(json.dumps(baseline, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Baseline: {BASELINE.relative_to(ROOT)} ({previous_tag or 'new'} → {tag})")

    print()
    print("=== Отчёт синхронизации DSH ===")
    print(f"Было: {previous_tag or '—'} · стало: {tag} · версия приложения: {app_version}")
    print(f"Каталог: {len(new_tools)} инструментов · канонических у нас: {len(local)} · не хватает: {len(missing)}")
    if added:
        print("Новые имена в каталоге: " + ", ".join(added))
    if removed:
        print("Исчезли из каталога (оставить legacy-алиасами): " + ", ".join(removed))
    if missing:
        print("Нет в canonicalNames: " + ", ".join(missing))
    print()
    print("Что дальше:")
    print(f"  1. Прочитайте release notes: python3 Scripts/dsh_upstream.py notes {tag}")
    print("  2. Перенесите новые инструменты: canonicalNames/pluginMap/usageHints в ToolSchemas.swift,")
    print("     обработчики в ToolExecutor.swift/AppModel+HostTools.swift, legacy-алиасы при переименовании.")
    print("  3. Перенесите пользовательские функции и обновите UI/сервисы (см. Design/PORTING-DEEPSEEK-HARNESS.md).")
    print("  4. Обновите HarnessCompatibility.swift, Design/DEEPSEEK-HARNESS-<версия>-PARITY.md и README.md.")
    print("  5. Проверьте: python3 Scripts/dsh_upstream.py tools " + tag)
    print("  6. Соберите и прогоните тесты: ./Scripts/build.sh, self-test против Scripts/mock_melon_server.py,")
    print("     browser self-test, затем ./Scripts/release.sh и загрузите dist/release/ на melon.su.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="DeepSeek Harness upstream port helper")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("check").set_defaults(func=cmd_check)
    releases_parser = sub.add_parser("releases")
    releases_parser.add_argument("--since", help="only releases newer than this tag")
    releases_parser.set_defaults(func=cmd_releases)
    notes_parser = sub.add_parser("notes")
    notes_parser.add_argument("tag", nargs="?")
    notes_parser.set_defaults(func=cmd_notes)
    tools_parser = sub.add_parser("tools")
    tools_parser.add_argument("tag", nargs="?")
    tools_parser.add_argument("--catalog-file", help="read docs/tool-catalog.md from a local file")
    tools_parser.set_defaults(func=cmd_tools)
    sync_parser = sub.add_parser("sync")
    sync_parser.add_argument("tag", nargs="?")
    sync_parser.add_argument("--catalog-file", help="read docs/tool-catalog.md from a local file")
    sync_parser.add_argument("--no-version", action="store_true", help="do not update Info.plist version")
    sync_parser.set_defaults(func=cmd_sync)
    args = parser.parse_args()
    try:
        return args.func(args)
    except urllib.error.URLError as error:
        print(f"network error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
