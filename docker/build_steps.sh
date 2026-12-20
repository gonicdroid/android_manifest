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
    CERTS_DIR=$(mktemp -d /tmp/signing_certs.XXXXXX)
    chmod 700 "$CERTS_DIR"
    trap 'rm -rf "$CERTS_DIR"' EXIT
    cp -a "${SRC_CERTS_DIR}/." "$CERTS_DIR/"
    chmod -R u+w "$CERTS_DIR"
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
if [ -n "${NINJA_ARGS:-}" ]; then
    export NINJA_ARGS
else
    unset NINJA_ARGS
fi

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
    echo " DEVICE: $DEVICE (Target: $BUILD_TARGET | Sign: $SIGN_MODE)"
    echo "================================================="

    if [ -f "vendor/lineage/vars/aosp_target_release" ] && [ "$ROM_PREFIX" == "lineage" ]; then
        breakfast "${DEVICE}" user
    else
        breakfast "${ROM_PREFIX}_${DEVICE}-user"
    fi

    if [ "$BUILD_TARGET" == "ksu_anykernel" ]; then
        echo ">> Cleaning previous kernel build objects ($DEVICE)..."
        rm -rf "$OUT/obj/KERNEL_OBJ"

        echo ">> Building bootimage (Image + dt.img)..."
        mka -j"${NINJA_JOBS}" bootimage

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
    fi
done
