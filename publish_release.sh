#!/bin/bash
# Publish ROM and BakaSU AnyKernel3 artifacts to GitHub Releases via gh CLI
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=config.sh
source "${SCRIPT_DIR}/config.sh"

TEMPLATE_FILE="${SCRIPT_DIR}/templates/release_notes.md"
CHANGELOG_FILE="${SCRIPT_DIR}/templates/changelog.md"
SECURITY_PATCH_HELPER="${SCRIPT_DIR}/lib/security_patch.py"
REPO="${GH_RELEASE_REPO:-gonicdroid/android_manifest}"
ARTIFACTS_DIR=""
REPO_DIR=""
ROM_TAG=""
ANDROID_VER="Unknown"
DATE_STR=$(date +%Y%m%d)
RELEASE_TAG=""
RELEASE_TITLE=""
SELINUX_MODE="Default"
EXTRA_FLAGS=()
IS_DRAFT="yes"
DRY_RUN="no"

usage() {
    cat << EOF
Usage: $(basename "$0") --dir <path> --rom-tag <tag> [options]

Required options:
  --dir <path>            Directory containing .zip artifacts to upload
  --rom-tag <tag>         ROM tag (e.g. LOS24.0, LOS23.2, LOS22.2, LOS21.0, LOS20.0, LOS19.1, Qassa)

Optional flags:
  --android-ver <ver>     Android version tag (e.g. A17, A16, A15, A14, A13, A12, A11, A10)
  --date <YYYYMMDD>       Build date string (default: today)
  --tag <git-tag>         GitHub release tag (default: <rom-tag>-<date>)
  --title <title>         GitHub release title (default: <rom-tag> (<android-ver>) - <date>)
  --selinux <mode>        SELinux mode label (default: Default)
  --repo-dir <path>       Optional Android source tree for local security patch detection
  --changelog <path>      Optional manual changelog file (default: templates/changelog.md)
  --repo <owner/repo>     Target GitHub repository (default: ${REPO})
  --draft                 Create release as draft (default)
  --publish               Publish release immediately (disable draft mode)
  --prerelease            Mark release as prerelease
  --dry-run               Print tag, assets, and rendered notes without publishing
  -h, --help              Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dir)
            ARTIFACTS_DIR="$2"
            shift 2
            ;;
        --rom-tag)
            ROM_TAG="$2"
            shift 2
            ;;
        --android-ver)
            ANDROID_VER="$2"
            shift 2
            ;;
        --date)
            DATE_STR="$2"
            shift 2
            ;;
        --tag)
            RELEASE_TAG="$2"
            shift 2
            ;;
        --title)
            RELEASE_TITLE="$2"
            shift 2
            ;;
        --selinux)
            SELINUX_MODE="$2"
            shift 2
            ;;
        --repo-dir)
            REPO_DIR="$2"
            shift 2
            ;;
        --changelog)
            CHANGELOG_FILE="$2"
            shift 2
            ;;
        --repo)
            REPO="$2"
            shift 2
            ;;
        --draft)
            IS_DRAFT="yes"
            shift
            ;;
        --publish)
            IS_DRAFT="no"
            shift
            ;;
        --prerelease)
            EXTRA_FLAGS+=("--prerelease")
            shift
            ;;
        --dry-run)
            DRY_RUN="yes"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo -e "${RED}Error: Unknown argument '$1'.${NC}" >&2
            usage >&2
            exit 1
            ;;
    esac
done

if [ -z "$ARTIFACTS_DIR" ] || [ -z "$ROM_TAG" ]; then
    echo -e "${RED}Error: --dir and --rom-tag are required.${NC}" >&2
    usage >&2
    exit 1
fi

if [ ! -d "$ARTIFACTS_DIR" ]; then
    echo -e "${RED}Error: Artifacts directory not found: '$ARTIFACTS_DIR'.${NC}" >&2
    exit 1
fi

if [ ! -f "$TEMPLATE_FILE" ]; then
    echo -e "${RED}Error: Release notes template not found: '$TEMPLATE_FILE'.${NC}" >&2
    exit 1
fi

if ! command -v gh >/dev/null 2>&1; then
    echo -e "${RED}Error: GitHub CLI ('gh') is not installed.${NC}" >&2
    exit 1
fi

ANDROID_NUM="${ANDROID_VER#A}"
REPART_PATTERN="Repart_*aosp10*.zip"
if [[ "$ANDROID_NUM" =~ ^[0-9]+$ ]] && [ "$ANDROID_NUM" -ge 14 ]; then
    REPART_PATTERN="Repart_*aosp14*.zip"
fi

shopt -s nullglob
ZIP_FILES=("$ARTIFACTS_DIR"/*.zip)
TEMPLATE_APKS=("${SCRIPT_DIR}/templates"/*.apk)
TEMPLATE_ZIPS=("${SCRIPT_DIR}/templates"/${REPART_PATTERN})
shopt -u nullglob

REPART_ZIP_NAME="Repart_arm32_aosp10_gonic.zip"
if [ ${#TEMPLATE_ZIPS[@]} -gt 0 ]; then
    REPART_ZIP_NAME=$(basename "${TEMPLATE_ZIPS[0]}")
fi

if [ ${#ZIP_FILES[@]} -eq 0 ]; then
    echo -e "${RED}Error: No .zip files found in '$ARTIFACTS_DIR'.${NC}" >&2
    exit 1
fi

HAS_BAKASU="no"
HAS_ROM="no"
for zip_path in "${ZIP_FILES[@]}"; do
    if [[ "$(basename "$zip_path")" == Klaxo_BakaSU_* ]]; then
        HAS_BAKASU="yes"
    else
        HAS_ROM="yes"
    fi
done

UPLOAD_FILES=("${ZIP_FILES[@]}")
if [ "$HAS_ROM" == "yes" ] && [ ${#TEMPLATE_ZIPS[@]} -gt 0 ]; then
    UPLOAD_FILES+=("${TEMPLATE_ZIPS[@]}")
fi
if [ "$HAS_BAKASU" == "yes" ] && [ ${#TEMPLATE_APKS[@]} -gt 0 ]; then
    UPLOAD_FILES+=("${TEMPLATE_APKS[@]}")
fi

RELEASE_TAG="${RELEASE_TAG:-${ROM_TAG}-${DATE_STR}}"
RELEASE_TITLE="${RELEASE_TITLE:-${ROM_TAG} (${ANDROID_VER}) - ${DATE_STR}}"
DEVICES_STR=$(IFS=', '; echo "${DEVICES[*]}")
VOLTE_WIP=" - VoLTE (WIP)"

# Select GApps recommendation based on ROM / Android version
if [[ "$ROM_TAG" == LOS24* ]] || { [[ "$ANDROID_NUM" =~ ^[0-9]+$ ]] && [ "$ANDROID_NUM" -ge 17 ]; }; then
    GAPPS_NOTE='[MindTheGapps - Minimal](https://github.com/gonicdroid/MindTheGapps_minimal/releases) (Download latest `MindTheGapps-17.0.0-arm-*.zip`).'
else
    GAPPS_NOTE='[BiTGApps](https://bitgapps.io/) (Core > ARM > matching Android version).'
fi

# Detect security patch / ASB status (best-effort, non-fatal)
SECURITY_PATCH_LINE=""
if [ -f "$SECURITY_PATCH_HELPER" ]; then
    DETECT_ARGS=("--rom-tag" "$ROM_TAG")
    if [ -n "$REPO_DIR" ]; then
        DETECT_ARGS+=("--repo-dir" "$REPO_DIR")
    fi
    SECURITY_PATCH_LINE=$(python3 "$SECURITY_PATCH_HELPER" detect "${DETECT_ARGS[@]}" || true)
fi

# Build Markdown table and SHA-256 checksums
ARTIFACTS_TABLE="| File | Type | Size |"$'\n'"| :--- | :--- | :--- |"
SHA256_BLOCK=""

for asset_path in "${UPLOAD_FILES[@]}"; do
    fname=$(basename "$asset_path")
    fsize=$(du -h "$asset_path" | cut -f1)
    fhash=$(sha256sum "$asset_path" | awk '{print $1}')

    if [[ "$fname" == Klaxo_BakaSU_* ]]; then
        ftype="Kernel (AnyKernel3 + BakaSU)"
    elif [[ "$fname" == Repart_* ]]; then
        ftype="Repartition Zip"
    elif [[ "$fname" == *.apk ]]; then
        ftype="Manager APK (BakaSU)"
    else
        ftype="ROM"
    fi

    ARTIFACTS_TABLE+=$'\n'"| \`${fname}\` | ${ftype} | ${fsize} |"
    if [ -n "$SHA256_BLOCK" ]; then
        SHA256_BLOCK+=$'\n'
    fi
    SHA256_BLOCK+="${fhash}  ${fname}"
done

NOTES_FILE=$(mktemp "/tmp/release_notes_${ROM_TAG}.XXXXXX.md")
trap 'rm -f "$NOTES_FILE"' EXIT

# Render template safely using Python to avoid sed delimiter/newline issues
python3 - "$TEMPLATE_FILE" "$NOTES_FILE" \
    "$ROM_TAG" "$ANDROID_VER" "$DATE_STR" "$SELINUX_MODE" \
    "$DEVICES_STR" "$ARTIFACTS_TABLE" "$SHA256_BLOCK" "$VOLTE_WIP" "$REPART_ZIP_NAME" \
    "$CHANGELOG_FILE" "$SECURITY_PATCH_LINE" "$GAPPS_NOTE" << 'PY_EOF'
import os
import re
import sys

tpl_path, out_path = sys.argv[1], sys.argv[2]
rom_tag = sys.argv[3]
changelog_path = sys.argv[12]
security_patch_line = sys.argv[13].strip()
gapps_note = sys.argv[14]

SECTION_RE = re.compile(r"^\[([^\]]+)\]\s*$")


def load_manual_changelog(path: str, target_tag: str) -> list[str]:
    if not path or not os.path.isfile(path):
        return []
    entries: list[str] = []
    current_section: str | None = None
    target_lower = target_tag.strip().lower()
    with open(path, "r", encoding="utf-8", errors="replace") as cf:
        for raw_line in cf:
            line = raw_line.strip()
            if not line or line.startswith("#"):
                continue
            m_sec = SECTION_RE.match(line)
            if m_sec:
                current_section = m_sec.group(1).strip().lower()
                continue
            if current_section is None or current_section == "all" or current_section == target_lower:
                if not line.startswith("- ") and not line.startswith("* "):
                    line = f"- {line}"
                entries.append(line)
    return entries


manual_lines = load_manual_changelog(changelog_path, rom_tag)
changelog_lines: list[str] = []
if security_patch_line:
    changelog_lines.append(security_patch_line)
if manual_lines:
    changelog_lines.extend(manual_lines)
else:
    if rom_tag.upper().startswith("LOS"):
        changelog_lines.append("- Synced with latest LineageOS sources.")
    else:
        changelog_lines.append("- Synced with latest sources.")
changelog_block = "\n".join(changelog_lines)

replacements = {
    "{{ROM_TAG}}": rom_tag,
    "{{ANDROID_VER}}": sys.argv[4],
    "{{DATE_STR}}": sys.argv[5],
    "{{SELINUX_MODE}}": sys.argv[6],
    "{{DEVICES}}": sys.argv[7],
    "{{ARTIFACTS_TABLE}}": sys.argv[8],
    "{{SHA256_BLOCK}}": sys.argv[9],
    "{{VOLTE_WIP}}": sys.argv[10],
    "{{REPART_ZIP}}": sys.argv[11],
    "{{CHANGELOG_BLOCK}}": changelog_block,
    "{{GAPPS_NOTE}}": gapps_note,
}

with open(tpl_path, "r", encoding="utf-8") as f:
    content = f.read()

for key, val in replacements.items():
    content = content.replace(key, val)

with open(out_path, "w", encoding="utf-8") as f:
    f.write(content)
PY_EOF

if [ "$IS_DRAFT" == "yes" ]; then
    EXTRA_FLAGS+=("--draft")
fi

if [ "$DRY_RUN" == "yes" ]; then
    echo -e "${CYAN}=== DRY-RUN GITHUB RELEASE ===${NC}"
    echo "Repo:  $REPO"
    echo "Tag:   $RELEASE_TAG"
    echo "Title: $RELEASE_TITLE"
    echo "Draft: $IS_DRAFT"
    echo "Files (${#UPLOAD_FILES[@]}):"
    for z in "${UPLOAD_FILES[@]}"; do
        echo "  - $z"
    done
    echo ""
    echo "--- Rendered Release Notes ---"
    cat "$NOTES_FILE"
    exit 0
fi

if ! gh auth status >/dev/null 2>&1; then
    echo -e "${RED}Error: 'gh' is not authenticated. Run 'gh auth login' first.${NC}" >&2
    exit 1
fi

if gh release view "$RELEASE_TAG" --repo "$REPO" >/dev/null 2>&1; then
    echo -e "${YELLOW}>> Release '$RELEASE_TAG' already exists in '$REPO'. Uploading/updating assets...${NC}"
    gh release upload "$RELEASE_TAG" "${UPLOAD_FILES[@]}" --repo "$REPO" --clobber
    gh release edit "$RELEASE_TAG" --repo "$REPO" --title "$RELEASE_TITLE" --notes-file "$NOTES_FILE"
else
    if [ "$IS_DRAFT" == "yes" ]; then
        echo -e "${CYAN}>> Creating GitHub Release '$RELEASE_TAG' in '$REPO' (draft)...${NC}"
    else
        echo -e "${CYAN}>> Creating GitHub Release '$RELEASE_TAG' in '$REPO'...${NC}"
    fi
    gh release create "$RELEASE_TAG" "${UPLOAD_FILES[@]}" \
        --repo "$REPO" \
        --title "$RELEASE_TITLE" \
        --notes-file "$NOTES_FILE" \
        "${EXTRA_FLAGS[@]}"
fi

if [ "$IS_DRAFT" == "yes" ]; then
    echo -e "${GREEN}>> Draft release ready: https://github.com/${REPO}/releases (tag: ${RELEASE_TAG})${NC}"
else
    echo -e "${GREEN}>> Release published: https://github.com/${REPO}/releases/tag/${RELEASE_TAG}${NC}"
fi
