#!/bin/bash
# Dynamic AnyKernel3 packager for BakaSU (Exynos 7870)
set -e

GREEN='\033[0;32m'
CYAN='\033[0;36m'
RED='\033[0;31m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AK3_BASE="${SCRIPT_DIR}/AnyKernel3-master"
OUTPUT_DIR="/home/gonic/output"
DATE_STR=$(date +%Y%m%d)
DEVICE=""
ANDROID_VER=""
KERNEL_BIN=""
DT_IMG=""

usage() {
    cat << EOF
Usage: $(basename "$0") --device <name> --android-ver <ver> --kernel <path> --dt <path> [options]

Required options:
  --device <name>         Target device codename (e.g. j7xelte, j7velte, on7xelte, on7xreflte)
  --android-ver <ver>     Android version tag (e.g. A17, A16, A15, A14, A13, A12, A11, A10)
  --kernel <path>         Path to compiled kernel binary (Image / kernel)
  --dt <path>             Path to compiled device tree image (dt.img)

Optional flags:
  --output-dir <dir>      Output directory (default: /home/gonic/output)
  --ak3-base <dir>        AnyKernel3 template directory (default: ${AK3_BASE})
  --date <YYYYMMDD>       Date suffix for zip filename (default: today)
  -h, --help              Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --device)
            DEVICE="$2"
            shift 2
            ;;
        --android-ver)
            ANDROID_VER="$2"
            shift 2
            ;;
        --kernel)
            KERNEL_BIN="$2"
            shift 2
            ;;
        --dt)
            DT_IMG="$2"
            shift 2
            ;;
        --output-dir)
            OUTPUT_DIR="$2"
            shift 2
            ;;
        --ak3-base)
            AK3_BASE="$2"
            shift 2
            ;;
        --date)
            DATE_STR="$2"
            shift 2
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

if [ -z "$DEVICE" ] || [ -z "$ANDROID_VER" ] || [ -z "$KERNEL_BIN" ] || [ -z "$DT_IMG" ]; then
    echo -e "${RED}Error: Missing required arguments.${NC}" >&2
    usage >&2
    exit 1
fi

if [ ! -d "$AK3_BASE" ]; then
    echo -e "${RED}Error: AnyKernel3 base directory not found at '$AK3_BASE'.${NC}" >&2
    exit 1
fi

if [ ! -f "$KERNEL_BIN" ]; then
    echo -e "${RED}Error: Kernel binary not found at '$KERNEL_BIN'.${NC}" >&2
    exit 1
fi

if [ ! -f "$DT_IMG" ]; then
    echo -e "${RED}Error: dt.img not found at '$DT_IMG'.${NC}" >&2
    exit 1
fi

mkdir -p "$OUTPUT_DIR"

# Stage AnyKernel3 in an isolated temp directory and ensure cleanup on exit
TEMP_AK3=$(mktemp -d "/tmp/ak3_build_${DEVICE}.XXXXXX")
trap 'rm -rf "$TEMP_AK3"' EXIT

cp -r "$AK3_BASE/." "$TEMP_AK3/"
chmod -R u+w "$TEMP_AK3"
cp "$KERNEL_BIN" "$TEMP_AK3/Image"
cp "$DT_IMG" "$TEMP_AK3/dt.img"

case "$DEVICE" in
    on7xreflte)
        DEVICE_NAME1="on7xreflte"
        DEVICE_NAME2="on7xrefltexx"
        DEVICE_NAME3="on7xreflteub"
        DEVICE_NAME4="on7xreflteins"
        DEVICE_NAME5="on7xrefltedd"
        ;;
    *)
        DEVICE_NAME1="${DEVICE}"
        DEVICE_NAME2="${DEVICE}xx"
        DEVICE_NAME3="${DEVICE%elte}"
        DEVICE_NAME4=""
        DEVICE_NAME5=""
        ;;
esac

# Generate dynamic anykernel.sh properties
cat << AK_EOF > "$TEMP_AK3/anykernel.sh"
### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers

### AnyKernel setup
# global properties
properties() { '
kernel.string=Klaxo - BakaSU - ${DEVICE} - ${ANDROID_VER} - ${DATE_STR}
do.devicecheck=1
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=${DEVICE_NAME1}
device.name2=${DEVICE_NAME2}
device.name3=${DEVICE_NAME3}
device.name4=${DEVICE_NAME4}
device.name5=${DEVICE_NAME5}
supported.versions=10 - 99
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

### AnyKernel install
## boot files attributes
boot_attributes() {
set_perm_recursive 0 0 755 644 \$RAMDISK/*;
set_perm_recursive 0 0 750 750 \$RAMDISK/init* \$RAMDISK/sbin;
} # end attributes

# boot shell variables
BLOCK=boot;
IS_SLOT_DEVICE=0;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

. tools/ak3-core.sh;

dump_boot;
write_boot;
## end boot install
AK_EOF

FINAL_ZIP_NAME="Klaxo_BakaSU_${DEVICE}_${ANDROID_VER}_${DATE_STR}.zip"
FINAL_ZIP_PATH="$OUTPUT_DIR/$FINAL_ZIP_NAME"

rm -f "$FINAL_ZIP_PATH"

echo -e "${CYAN}>> Packing AnyKernel3 for ${DEVICE} (${ANDROID_VER})...${NC}"
(cd "$TEMP_AK3" && zip -r9 "$FINAL_ZIP_PATH" * -x "*.git*" "README.md" "*placeholder" > /dev/null)

echo -e "${GREEN}>> ZIP created: $FINAL_ZIP_PATH${NC}"
