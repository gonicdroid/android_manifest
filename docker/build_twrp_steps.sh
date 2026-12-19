#!/bin/bash
# In-container TWRP 12.1 build runner (mounted read-only at /tmp/docker_build_twrp_steps.sh)
set -e

CLEAN_MODE="${1:-none}"
DATE_STR="${2:-$(date +%Y%m%d)}"
DEVICES_CSV="${3:-j7xelte,j7velte,on7xelte,on7xreflte}"
TWRP_VERSION="${4:-3.7.1_12}"
PACK_TAR="${5:-yes}"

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
export ALLOW_MISSING_DEPENDENCIES=true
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
    echo " DEVICE: $DEVICE (TWRP ${TWRP_VERSION} | Clean: $CLEAN_MODE)"
    echo "================================================="

    lunch "twrp_${DEVICE}-eng"

    if [ "$CLEAN_MODE" == "kernel" ]; then
        echo ">> Cleaning previous kernel build objects ($DEVICE)..."
        rm -rf "$OUT/obj/KERNEL_OBJ"
    elif [ "$CLEAN_DONE" -eq 0 ]; then
        if [ "$CLEAN_MODE" == "clean" ]; then
            echo ">> Running mka clean..."
            mka clean
        elif [ "$CLEAN_MODE" == "installclean" ]; then
            echo ">> Running mka installclean..."
            mka installclean
        fi
        CLEAN_DONE=1
    fi

    mka -j"${NINJA_JOBS}" recoveryimage

    if [ ! -f "$OUT/recovery.img" ]; then
        echo ">> [ERROR] Expected $OUT/recovery.img not found after build for $DEVICE." >&2
        exit 1
    fi

    OUT_BASENAME="twrp-${TWRP_VERSION}-${DEVICE}-${DATE_STR}"
    OUT_IMG="${CONTAINER_OUT_DIR}/${OUT_BASENAME}.img"
    cp -f "$OUT/recovery.img" "$OUT_IMG"
    echo ">> Copied recovery image to $OUT_IMG"

    if [ "$PACK_TAR" == "yes" ]; then
        OUT_TAR="${CONTAINER_OUT_DIR}/${OUT_BASENAME}.tar"
        tar -H ustar -C "$OUT" -cf "$OUT_TAR" recovery.img
        echo ">> Created Odin tar package at $OUT_TAR"
    fi
done
