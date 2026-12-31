#!/bin/bash
# In-container Android build runner (mounted read-only at /tmp/docker_build_steps.sh)
set -e

ROM_PREFIX="$1"
ZIP_PREFIX="$2"
SIGN_MODE="$3"
BUILD_TARGET="$4"
CLEAN_MODE="$5"
DATE_STR="${6:-$(date +%Y%m%d)}"
DEVICES_CSV="${7:-j7xelte,j7velte,on7xelte,on7xreflte}"
BUILD_BAKASU="${8:-no}"
ANDROID_VER="${9:-}"

KERNEL_REL_DIR="${KERNEL_REL_DIR:-kernel/samsung/exynos7870}"
KERNEL_CONFIGS_DIR="/home/builder/android/${KERNEL_REL_DIR}/arch/arm64/configs"
KCONFIG_HELPER="/tmp/kconfig.sh"
AK3_PACKER="/tmp/pack_anykernel3.sh"
AK3_BASE="/tmp/AnyKernel3-master"

WORK_CERTS_DIR=""
ACTIVE_KSU_DEFCONFIG=""

cleanup() {
    if [ -n "$ACTIVE_KSU_DEFCONFIG" ] && type set_ksu_defconfigs >/dev/null 2>&1; then
        echo ">> [CLEANUP] Reverting CONFIG_KSU in ${ACTIVE_KSU_DEFCONFIG}..."
        set_ksu_defconfigs "off" "$KERNEL_CONFIGS_DIR" "$ACTIVE_KSU_DEFCONFIG" || true
        ACTIVE_KSU_DEFCONFIG=""
    fi
    if [ -n "$WORK_CERTS_DIR" ] && [ -d "$WORK_CERTS_DIR" ]; then
        rm -rf "$WORK_CERTS_DIR"
    fi
}
trap cleanup EXIT

if [ "$BUILD_TARGET" == "ksu_anykernel" ] || [ "$BUILD_BAKASU" == "yes" ]; then
    if [ ! -f "$KCONFIG_HELPER" ] || [ ! -x "$AK3_PACKER" ] || [ ! -d "$AK3_BASE" ]; then
        echo ">> [ERROR] Missing BakaSU/AnyKernel3 mounts ($KCONFIG_HELPER / $AK3_PACKER / $AK3_BASE)." >&2
        exit 1
    fi
    if [ -z "$ANDROID_VER" ]; then
        echo ">> [ERROR] ANDROID_VER is required when building BakaSU AnyKernel3." >&2
        exit 1
    fi
    # shellcheck disable=SC1091
    source "$KCONFIG_HELPER"
fi

SRC_CERTS_DIR="/home/builder/android/.android-certs"
if [ -f "/tmp/host-certs/releasekey.x509.pem" ]; then
    SRC_CERTS_DIR="/tmp/host-certs"
fi
CERTS_DIR="$SRC_CERTS_DIR"
if [ "$BUILD_TARGET" == "rom_signed" ]; then
    if [ ! -f "${SRC_CERTS_DIR}/releasekey.x509.pem" ]; then
        echo ">> [ERROR] Signing certificates not found in ${SRC_CERTS_DIR}." >&2
        exit 1
    fi
    WORK_CERTS_DIR=$(mktemp -d /tmp/signing_certs.XXXXXX)
    chmod 700 "$WORK_CERTS_DIR"
    cp -a "${SRC_CERTS_DIR}/." "$WORK_CERTS_DIR/"
    chmod -R u+w "$WORK_CERTS_DIR"
    CERTS_DIR="$WORK_CERTS_DIR"
fi
CONTAINER_OUT_DIR="/home/builder/output"
CLEAN_DONE=0

# Configure ccache when enabled and deterministic host/user metadata.
export USE_CCACHE="${USE_CCACHE:-1}"
if [ "$USE_CCACHE" = "1" ]; then
    export CCACHE_EXEC=/usr/bin/ccache
    export CCACHE_DIR=/home/builder/.ccache
    export CCACHE_COMPRESS=1
    export CCACHE_COMPRESSLEVEL=2
    ccache -M 100G
else
    unset CCACHE_EXEC CCACHE_DIR CCACHE_COMPRESS CCACHE_COMPRESSLEVEL
fi
export BUILD_HOSTNAME="${BUILD_HOSTNAME:-gonicrzn}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-gonicrzn}"
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-gonic}"
export KBUILD_BUILD_VERSION="${KBUILD_BUILD_VERSION:-1}"
export WITH_TIDY=false
export ALLOW_LOCAL_TIDY_TRUE=false
NINJA_JOBS="${NINJA_JOBS:-$(nproc)}"
if [ -n "${NINJA_ARGS:-}" ] && [ -d /home/builder/android/build/soong/siso_config ]; then
    # Siso (Android 17+) does not support Ninja's -l load-average flag
    NINJA_ARGS="$(printf '%s\n' "$NINJA_ARGS" | sed -E 's/(^|[[:space:]])-l[[:space:]]*[0-9]+(\.[0-9]+)?//g; s/^[[:space:]]+//; s/[[:space:]]+$//')"
    echo ">> [Siso] Removed unsupported -l flag from NINJA_ARGS (using -j${NINJA_JOBS}${NINJA_ARGS:+ ${NINJA_ARGS}})"
fi
if [ -n "${NINJA_ARGS:-}" ]; then
    export NINJA_ARGS
else
    unset NINJA_ARGS
fi

build_and_pack_bakasu() {
    local device="$1"
    local defconf="exynos7870-${device}_defconfig"

    echo ">> [BakaSU] Enabling CONFIG_KSU in ${defconf}..."
    ACTIVE_KSU_DEFCONFIG="$defconf"
    set_ksu_defconfigs "on" "$KERNEL_CONFIGS_DIR" "$defconf"

    echo ">> [BakaSU] Cleaning previous kernel build objects ($device)..."
    rm -rf "$OUT/obj/KERNEL_OBJ"

    echo ">> [BakaSU] Building bootimage (Image + dt.img) for $device..."
    mka -j"${NINJA_JOBS}" bootimage

    if [ ! -f "$OUT/kernel" ] || [ ! -f "$OUT/dt.img" ]; then
        echo ">> [ERROR] Missing kernel/dt.img for $device in $OUT." >&2
        exit 1
    fi

    echo ">> [BakaSU] Packing AnyKernel3 zip for $device ($ANDROID_VER)..."
    "$AK3_PACKER" \
        --device "$device" \
        --android-ver "$ANDROID_VER" \
        --kernel "$OUT/kernel" \
        --dt "$OUT/dt.img" \
        --output-dir "$CONTAINER_OUT_DIR" \
        --ak3-base "$AK3_BASE" \
        --date "$DATE_STR"

    echo ">> [BakaSU] Reverting CONFIG_KSU in ${defconf}..."
    set_ksu_defconfigs "off" "$KERNEL_CONFIGS_DIR" "$defconf"
    ACTIVE_KSU_DEFCONFIG=""

    echo ">> [BakaSU] Cleaning BakaSU kernel residue ($device)..."
    rm -rf "$OUT/obj/KERNEL_OBJ" "$OUT/kernel" "$OUT/boot.img" "$OUT/dt.img"
}

mkdir -p "$CONTAINER_OUT_DIR"
cd /home/builder/android
source build/envsetup.sh

IFS=',' read -ra DEVICE_LIST <<< "$DEVICES_CSV"

for DEVICE in "${DEVICE_LIST[@]}"; do
    if [ ! -d "device/samsung/${DEVICE}" ]; then
        echo ">> [WARN] device/samsung/${DEVICE} not found in this tree. Skipping..."
        continue
    fi

    echo "================================================="
    echo " DEVICE: $DEVICE (Target: $BUILD_TARGET | BakaSU: $BUILD_BAKASU | Sign: $SIGN_MODE)"
    echo "================================================="

    if [ -f "vendor/lineage/vars/aosp_target_release" ] && [ "$ROM_PREFIX" == "lineage" ]; then
        breakfast "${DEVICE}" user
    else
        breakfast "${ROM_PREFIX}_${DEVICE}-user"
    fi

    if [ "$BUILD_TARGET" == "ksu_anykernel" ]; then
        build_and_pack_bakasu "$DEVICE"

    elif [ "$BUILD_TARGET" == "rom_bacon" ]; then
        if [ "$CLEAN_MODE" == "clean" ] && [ "$CLEAN_DONE" -eq 0 ]; then
            echo ">> Running mka clean..."
            mka clean
            CLEAN_DONE=1
        elif [ "$CLEAN_MODE" == "installclean" ]; then
            echo ">> Running mka installclean ($DEVICE)..."
            mka installclean
        fi
        mka -j"${NINJA_JOBS}" bacon

        # Copy final bacon zip into shared output directory
        BACON_ZIP=$(ls -t "$OUT"/${ZIP_PREFIX}-*-"${DEVICE}".zip 2>/dev/null | head -n 1 || true)
        if [ -n "$BACON_ZIP" ] && [ -f "$BACON_ZIP" ]; then
            cp -f "$BACON_ZIP" "$CONTAINER_OUT_DIR/"
            echo ">> Copied ROM zip to $CONTAINER_OUT_DIR/$(basename "$BACON_ZIP")"
        fi

        if [ "$BUILD_BAKASU" == "yes" ]; then
            build_and_pack_bakasu "$DEVICE"
        fi

    elif [ "$BUILD_TARGET" == "rom_signed" ]; then
        if [ "$CLEAN_MODE" == "clean" ] && [ "$CLEAN_DONE" -eq 0 ]; then
            echo ">> Running mka clean..."
            mka clean
            CLEAN_DONE=1
        elif [ "$CLEAN_MODE" == "installclean" ]; then
            echo ">> Running mka installclean ($DEVICE)..."
            mka installclean
        fi
        rm -rf "$OUT/obj/PACKAGING/target_files_intermediates" "$OUT/signed-target_files-${DEVICE}.zip"
        mka -j"${NINJA_JOBS}" target-files-package otatools

        TARGET_FILES_ZIP=$(ls -t "$OUT"/obj/PACKAGING/target_files_intermediates/*-target_files*.zip 2>/dev/null | head -n 1 || true)
        if [ -z "$TARGET_FILES_ZIP" ] || [ ! -f "$TARGET_FILES_ZIP" ]; then
            echo ">> [ERROR] Target files zip not found for $DEVICE in $OUT/obj/PACKAGING/target_files_intermediates" >&2
            exit 1
        fi
        SIGNED_TARGET_ZIP="$OUT/signed-target_files-${DEVICE}.zip"
        FINAL_OTA_NAME="${ZIP_PREFIX}-${DATE_STR}-UNOFFICIAL-${DEVICE}-signed.zip"
        FINAL_OTA_PATH="${CONTAINER_OUT_DIR}/${FINAL_OTA_NAME}"

        if [ "$SIGN_MODE" == "a12" ]; then
            echo ">> Signing APKs and APEXes (Android 12+)..."
            sign_target_files_apks \
                -o -d "$CERTS_DIR" \
                "$TARGET_FILES_ZIP" \
                "$SIGNED_TARGET_ZIP"

            echo ">> Generating flashable OTA package (Android 12+)..."
            ota_from_target_files \
                -k "$CERTS_DIR/releasekey" \
                --block \
                "$SIGNED_TARGET_ZIP" \
                "$FINAL_OTA_PATH"
        else
            echo ">> Signing APKs (Legacy A10/A11)..."
            ./build/make/tools/releasetools/sign_target_files_apks \
                -p out/host/linux-x86 \
                -o -d "$CERTS_DIR" "$TARGET_FILES_ZIP" "$SIGNED_TARGET_ZIP"

            echo ">> Generating flashable OTA package (Legacy A10/A11)..."
            ./build/make/tools/releasetools/ota_from_target_files \
                -p out/host/linux-x86 \
                -k "$CERTS_DIR/releasekey" --block "$SIGNED_TARGET_ZIP" "$FINAL_OTA_PATH"
        fi

        echo ">> Signed OTA generated: $FINAL_OTA_PATH"
        echo ">> Removing intermediate target-files staging and zips ($DEVICE) to free disk space..."
        rm -rf "$OUT/obj/PACKAGING/target_files_intermediates" "$SIGNED_TARGET_ZIP"

        if [ "$BUILD_BAKASU" == "yes" ]; then
            build_and_pack_bakasu "$DEVICE"
        fi
    fi
done
