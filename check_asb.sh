#!/bin/bash
# Check recently merged LineageOS ASB security patches across lineage-17.1..lineage-24.x
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
    cat << EOF
Usage: $(basename "$0") [options]

Check recently merged LineageOS ASB / Security String changes on review.lineageos.org.

Options:
  --hours <N>       Lookback window in hours (default: 24)
  --days <N>        Lookback window in days (overrides --hours)
  --latest          Show the latest merged ASB update per branch regardless of age
  --branch <name>   Filter to a specific branch (e.g. lineage-23.2)
  -h, --help        Show this help message and exit
EOF
}

for arg in "$@"; do
    case "$arg" in
        -h|--help)
            usage
            exit 0
            ;;
    esac
done

exec python3 "${SCRIPT_DIR}/lib/security_patch.py" check "$@"
