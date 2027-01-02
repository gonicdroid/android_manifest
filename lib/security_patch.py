#!/usr/bin/env python3
"""Detect LineageOS security patch / ASB status and check recent ASB updates."""

from __future__ import annotations

import argparse
import datetime as dt
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from typing import Any

ROM_BRANCH_MAP: dict[str, tuple[str, str]] = {
    "LOS24.0": ("lineage-24.0", "vendor_lineage"),
    "LOS23.2": ("lineage-23.2", "vendor_lineage"),
    "LOS22.2": ("lineage-22.2", "build_release"),
    "LOS21.0": ("lineage-21.0", "build_release"),
    "LOS20.0": ("lineage-20.0", "legacy"),
    "LOS19.1": ("lineage-19.1", "legacy"),
    "LOS18.1": ("lineage-18.1", "legacy"),
    "LOS17.1": ("lineage-17.1", "legacy"),
}

LINEAGE_BRANCH_RE = re.compile(r"^lineage-(17|18|19|20|21|22|23|24)\.")
TEXTPROTO_PATCH_RE = re.compile(r'string_value:\s*"(\d{4}-\d{2}-\d{2})"')
MK_PATCH_RE = re.compile(r"PLATFORM_SECURITY_PATCH\s*:=\s*(\d{4}-\d{2}-\d{2})")
BUMP_PATCH_RE = re.compile(r"Bump Security String to (\d{4}-\d{2}-\d{2})", re.IGNORECASE)
ASB_MONTH_RE = re.compile(r"(\d{4}-\d{2})\s+ASB", re.IGNORECASE)
CVE_RE = re.compile(r"CVE-\d{4}-\d{4,}", re.IGNORECASE)

GERRIT_PROJECTS = (
    "LineageOS/android",
    "LineageOS/android_vendor_lineage",
    "LineageOS/android_build_release",
)


def warn(msg: str) -> None:
    print(f"Warning: {msg}", file=sys.stderr)


def parse_gerrit_json(raw: str) -> list[dict[str, Any]]:
    idx = raw.find("[")
    if idx == -1:
        raise ValueError("Unexpected Gerrit response format (missing JSON array).")
    data = json.loads(raw[idx:])
    if not isinstance(data, list):
        raise ValueError("Unexpected Gerrit response payload.")
    return data


def query_gerrit(
    query: str,
    limit: int = 20,
    options: tuple[str, ...] = (),
    timeout: int = 15,
) -> list[dict[str, Any]]:
    params: list[tuple[str, str]] = [("n", str(limit)), ("q", query)]
    for opt in options:
        params.append(("o", opt))
    url = "https://review.lineageos.org/changes/?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"User-Agent": "android-tools/security-patch"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        raw = resp.read().decode("utf-8", errors="replace")
    return parse_gerrit_json(raw)


def query_github_commits(repo: str, branch: str, per_page: int = 15, timeout: int = 15) -> list[dict[str, Any]]:
    endpoint = f"repos/{repo}/commits?sha={urllib.parse.quote(branch)}&per_page={per_page}"
    gh_bin = shutil.which("gh")
    if gh_bin:
        proc = subprocess.run(
            [gh_bin, "api", endpoint],
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
        if proc.returncode == 0:
            data = json.loads(proc.stdout)
            if isinstance(data, list):
                return data
    url = f"https://api.github.com/{endpoint}"
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": "android-tools/security-patch",
            "Accept": "application/vnd.github+json",
        },
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        data = json.loads(resp.read().decode("utf-8", errors="replace"))
    if not isinstance(data, list):
        return []
    return data


def parse_gerrit_timestamp(ts: str) -> dt.datetime | None:
    if not ts:
        return None
    # Format: "2027-01-01 13:57:16.000000000"
    base = ts.split(".")[0].strip()
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S"):
        try:
            return dt.datetime.strptime(base, fmt).replace(tzinfo=dt.timezone.utc)
        except ValueError:
            continue
    return None


def detect_local(repo_dir: str, kind: str) -> tuple[str | None, str | None]:
    security_patch: str | None = None
    asb: str | None = None

    if kind == "vendor_lineage":
        pattern = os.path.join(
            repo_dir,
            "vendor",
            "lineage",
            "release",
            "flag_values",
            "*",
            "RELEASE_PLATFORM_SECURITY_PATCH.textproto",
        )
        dates: list[str] = []
        for path in glob.glob(pattern):
            try:
                with open(path, "r", encoding="utf-8", errors="replace") as f:
                    dates.extend(TEXTPROTO_PATCH_RE.findall(f.read()))
            except OSError:
                continue
        if dates:
            security_patch = max(dates)
    elif kind == "build_release":
        pattern = os.path.join(
            repo_dir,
            "build",
            "release",
            "flag_values",
            "*",
            "RELEASE_PLATFORM_SECURITY_PATCH.textproto",
        )
        dates = []
        for path in glob.glob(pattern):
            try:
                with open(path, "r", encoding="utf-8", errors="replace") as f:
                    dates.extend(TEXTPROTO_PATCH_RE.findall(f.read()))
            except OSError:
                continue
        if dates:
            security_patch = max(dates)
    else:
        mk_path = os.path.join(repo_dir, "build", "make", "core", "version_defaults.mk")
        if os.path.isfile(mk_path):
            try:
                with open(mk_path, "r", encoding="utf-8", errors="replace") as f:
                    match = MK_PATCH_RE.search(f.read())
                if match:
                    security_patch = match.group(1)
            except OSError:
                pass

    if kind != "other":
        manifests_dir = os.path.join(repo_dir, ".repo", "manifests")
        if os.path.isdir(manifests_dir):
            try:
                proc = subprocess.run(
                    ["git", "-C", manifests_dir, "log", "-n", "20", "--format=%s"],
                    capture_output=True,
                    text=True,
                    timeout=10,
                    check=False,
                )
                if proc.returncode == 0:
                    asb_months: list[str] = []
                    for line in proc.stdout.splitlines():
                        if "ASB" in line.upper():
                            asb_months.extend(ASB_MONTH_RE.findall(line))
                    if asb_months:
                        asb = max(asb_months)
            except (OSError, subprocess.SubprocessError):
                pass

    return security_patch, asb


def detect_remote_gerrit(branch: str) -> tuple[str | None, str | None]:
    security_patch: str | None = None
    asb: str | None = None

    projects_q = " OR ".join(f"project:{p}" for p in GERRIT_PROJECTS)
    query = (
        f'status:merged branch:{branch} ({projects_q}) '
        f'(message:"Bump Security String" OR message:"ASB")'
    )
    changes = query_gerrit(query, limit=20)
    for change in changes:
        subject = change.get("subject", "")
        if not security_patch:
            m_patch = BUMP_PATCH_RE.search(subject)
            if m_patch:
                security_patch = m_patch.group(1)
        if not asb and "ASB" in subject.upper():
            m_asb = ASB_MONTH_RE.search(subject)
            if m_asb:
                asb = m_asb.group(1)
        if security_patch and asb:
            break
    return security_patch, asb


def detect_remote_github(branch: str, kind: str) -> tuple[str | None, str | None]:
    security_patch: str | None = None
    asb: str | None = None

    if kind == "vendor_lineage":
        bump_repo = "LineageOS/android_vendor_lineage"
    elif kind == "build_release":
        bump_repo = "LineageOS/android_build_release"
    else:
        bump_repo = None

    if bump_repo:
        try:
            commits = query_github_commits(bump_repo, branch, per_page=15)
            for item in commits:
                msg = (item.get("commit") or {}).get("message", "").splitlines()[0]
                m_patch = BUMP_PATCH_RE.search(msg)
                if m_patch:
                    security_patch = m_patch.group(1)
                    break
        except Exception:
            pass

    try:
        commits = query_github_commits("LineageOS/android", branch, per_page=15)
        for item in commits:
            msg = (item.get("commit") or {}).get("message", "").splitlines()[0]
            if "ASB" in msg.upper():
                m_asb = ASB_MONTH_RE.search(msg)
                if m_asb:
                    asb = m_asb.group(1)
                    break
    except Exception:
        pass

    return security_patch, asb


def format_markdown(kind: str, security_patch: str | None, asb: str | None) -> str:
    if kind in ("vendor_lineage", "build_release"):
        if security_patch:
            return f"- **Security Patch:** `{security_patch}`"
        if asb:
            return f"- **Security Patch:** LineageOS `{asb}` ASB"
        return ""
    if kind == "legacy":
        if security_patch and asb:
            return f"- **Security Patch:** `{security_patch}` (LineageOS `{asb}` ASB backports)"
        if asb:
            return f"- **Security Patch:** LineageOS `{asb}` ASB backports"
        if security_patch:
            return f"- **Security Patch:** `{security_patch}`"
        return ""
    # other
    if security_patch:
        return f"- **Security Patch:** `{security_patch}`"
    return ""


def cmd_detect(args: argparse.Namespace) -> int:
    rom_tag = args.rom_tag.strip()
    branch, kind = ROM_BRANCH_MAP.get(rom_tag, (None, "other"))
    if branch is None:
        # Case-insensitive fallback lookup
        for key, val in ROM_BRANCH_MAP.items():
            if key.lower() == rom_tag.lower():
                branch, kind = val
                break

    security_patch: str | None = None
    asb: str | None = None
    source = "none"

    repo_dir = args.repo_dir
    has_local = bool(repo_dir and os.path.isdir(repo_dir))
    if has_local:
        security_patch, asb = detect_local(repo_dir, kind)
        if security_patch or asb:
            source = "local"

    need_remote = (
        not args.offline
        and branch is not None
        and (not has_local or (kind == "legacy" and not asb))
    )

    if need_remote and branch is not None:
        rem_patch: str | None = None
        rem_asb: str | None = None
        try:
            rem_patch, rem_asb = detect_remote_gerrit(branch)
        except Exception as exc:
            warn(f"Gerrit lookup failed for {branch}: {exc}")
            try:
                rem_patch, rem_asb = detect_remote_github(branch, kind)
            except Exception as gh_exc:
                warn(f"GitHub fallback lookup failed for {branch}: {gh_exc}")

        if not security_patch and rem_patch:
            security_patch = rem_patch
            source = "local+remote" if source == "local" else "remote"
        if not asb and rem_asb:
            asb = rem_asb
            source = "local+remote" if source == "local" else "remote"

    if args.format == "json":
        print(
            json.dumps(
                {
                    "rom_tag": rom_tag,
                    "branch": branch,
                    "kind": kind,
                    "security_patch": security_patch,
                    "asb": asb,
                    "source": source,
                },
                indent=2,
            )
        )
    else:
        line = format_markdown(kind, security_patch, asb)
        if line:
            print(line)
    return 0


def branch_sort_key(branch: str) -> tuple[int, int, str]:
    m = re.match(r"^lineage-(\d+)\.(\d+)", branch)
    if m:
        return (-int(m.group(1)), -int(m.group(2)), branch)
    return (0, 0, branch)


def fetch_asb_changes(branch_filter: str | None, limit: int = 100) -> list[dict[str, Any]]:
    projects_q = " OR ".join(f"project:{p}" for p in GERRIT_PROJECTS)
    base_q = f'status:merged ({projects_q}) (message:"Bump Security String" OR message:"ASB")'

    if branch_filter:
        q = f"{base_q} branch:{branch_filter}"
        return query_gerrit(
            q,
            limit=limit,
            options=("CURRENT_REVISION", "CURRENT_COMMIT"),
            timeout=20,
        )

    # Query without regex branch operator to avoid Gerrit 400 errors; filter client-side.
    # Fetch a generous limit so older cm-* backports don't crowd out lineage-17..24 entries.
    changes = query_gerrit(
        base_q,
        limit=max(limit, 100),
        options=("CURRENT_REVISION", "CURRENT_COMMIT"),
        timeout=20,
    )
    filtered = [c for c in changes if LINEAGE_BRANCH_RE.match(c.get("branch", ""))]
    return filtered


def cmd_check(args: argparse.Namespace) -> int:
    hours = args.days * 24 if args.days is not None else args.hours
    now = dt.datetime.now(dt.timezone.utc)
    cutoff = now - dt.timedelta(hours=hours)

    try:
        changes = fetch_asb_changes(args.branch, limit=100)
    except (urllib.error.URLError, TimeoutError, ValueError, OSError) as exc:
        print(f"Error: Failed to query LineageOS Gerrit API: {exc}", file=sys.stderr)
        return 1

    entries: list[dict[str, Any]] = []
    seen_branches: set[str] = set()

    for change in changes:
        branch = change.get("branch", "")
        if not args.branch and not LINEAGE_BRANCH_RE.match(branch):
            continue
        if args.branch and branch != args.branch:
            continue

        merged_raw = change.get("submitted") or change.get("updated") or ""
        merged_dt = parse_gerrit_timestamp(merged_raw)
        if not args.latest:
            if merged_dt is None or merged_dt < cutoff:
                continue
        else:
            if branch in seen_branches:
                continue
            seen_branches.add(branch)

        project = change.get("project", "")
        number = change.get("_number")
        subject = (change.get("subject") or "").strip()
        rev = change.get("current_revision") or ""
        short_sha = rev[:7] if rev else ""
        revisions = change.get("revisions") or {}
        commit_msg = ""
        if rev and rev in revisions:
            commit_msg = ((revisions[rev].get("commit") or {}).get("message")) or ""

        cves = sorted({m.upper() for m in CVE_RE.findall(commit_msg)})
        change_type = (
            "Security String Bump"
            if "bump security string" in subject.lower()
            else "ASB Backports / Forks"
        )
        merged_str = merged_dt.strftime("%Y-%m-%d %H:%M") if merged_dt else merged_raw[:16]
        ref_parts = []
        if number is not None:
            ref_parts.append(f"#{number}")
        if short_sha:
            ref_parts.append(f"`{short_sha}`")
        ref_str = " / ".join(ref_parts) if ref_parts else "-"
        link = f"https://review.lineageos.org/c/{project}/+/{number}" if number is not None else ""
        desc = subject.replace("|", "\\|")

        entries.append(
            {
                "branch": branch,
                "project": project,
                "desc": desc,
                "ref": ref_str,
                "merged": merged_str,
                "merged_dt": merged_dt or dt.datetime.min.replace(tzinfo=dt.timezone.utc),
                "type": change_type,
                "link": link,
                "cves": cves,
            }
        )

    if not entries:
        window_label = f"{args.days} days" if args.days is not None else f"{hours} hours"
        scope = args.branch if args.branch else "lineage-17.1..lineage-24.x"
        print(
            f"No new LineageOS ASB security patches detected in the last {window_label} across {scope}."
        )
        print("Tip: Run with `--days 30` or `--latest` to inspect older merged updates.")
        return 0

    if args.latest:
        entries.sort(key=lambda e: branch_sort_key(e["branch"]))
        print("Latest merged LineageOS ASB / Security String update per branch:")
    else:
        entries.sort(key=lambda e: e["merged_dt"], reverse=True)
        window_label = f"{args.days} days" if args.days is not None else f"{hours} hours"
        scope = args.branch if args.branch else "lineage-17.1..lineage-24.x"
        print(f"LineageOS ASB security patches merged in the last {window_label} ({scope}):")

    print("")
    print("| Branch | Repository | Description | Gerrit / Commit | Merged (UTC) | Type | Link |")
    print("| :--- | :--- | :--- | :--- | :--- | :--- | :--- |")
    all_cves: list[tuple[str, list[str]]] = []
    for e in entries:
        link_cell = f"[Gerrit]({e['link']})" if e["link"] else "-"
        print(
            f"| `{e['branch']}` | `{e['project']}` | {e['desc']} | {e['ref']} | {e['merged']} | {e['type']} | {link_cell} |"
        )
        if e["cves"]:
            all_cves.append((e["branch"], e["cves"]))

    if all_cves:
        print("")
        print("CVEs mentioned:")
        for br, cves in all_cves:
            print(f"- `{br}`: {', '.join(cves)}")

    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="LineageOS security patch / ASB detector and checker."
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_detect = sub.add_parser("detect", help="Detect security patch / ASB state for a ROM tag.")
    p_detect.add_argument("--rom-tag", required=True, help="ROM tag (e.g. LOS24.0, LOS23.2, LOS18.1)")
    p_detect.add_argument("--repo-dir", help="Optional local Android source tree path")
    p_detect.add_argument("--offline", action="store_true", help="Disable remote Gerrit/GitHub fallback")
    p_detect.add_argument(
        "--format",
        choices=("markdown", "json"),
        default="markdown",
        help="Output format (default: markdown)",
    )
    p_detect.set_defaults(func=cmd_detect)

    p_check = sub.add_parser(
        "check",
        help="Check recently merged LineageOS ASB security patches across lineage-17.1..24.x.",
    )
    p_check.add_argument("--hours", type=int, default=24, help="Lookback window in hours (default: 24)")
    p_check.add_argument("--days", type=int, help="Lookback window in days (overrides --hours)")
    p_check.add_argument(
        "--latest",
        action="store_true",
        help="Show the latest merged ASB / Security String entry per branch regardless of age",
    )
    p_check.add_argument("--branch", help="Filter to a specific LineageOS branch (e.g. lineage-23.2)")
    p_check.set_defaults(func=cmd_check)

    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
