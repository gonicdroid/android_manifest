# Local release changelog template
#
# Copy this file to `templates/changelog.md` (which is gitignored) and edit it
# before running a build or `publish_release.sh`.
#
# Rules:
# - Lines starting with `#` and blank lines are ignored.
# - Plain lines (before any `[SECTION]` header) apply to ALL releases.
# - Optional `[ALL]` and `[<ROM_TAG>]` headers scope bullets for batch builds
#   (matching is case-insensitive, e.g. `[LOS24.0]`, `[LOS23.2]`, `[LOS18.1]`).
# - Lines without a leading `- ` or `* ` are automatically prefixed with `- `.
# - If no manual entries match the current ROM, a generic sync note is added
#   automatically below the detected Security Patch line.

# Applies to all releases:
- on7xelte, on7xreflte: Fix Video Recording bug

# Optional ROM-specific sections:
# [LOS24.0]
# - Updated MindTheGapps minimal recommendation
#
# [LOS23.2]
# - Minor device tree cleanup
