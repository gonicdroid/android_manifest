#!/bin/bash
# In-container dev build runner (userdebug + WITH_ADB_INSECURE=true)
set -e

ROM_PREFIX="$1"
ZIP_PREFIX="$2"
CLEAN_MODE="${3:-none}"
DEV_ACTION="${4:-bacon}"
DEVICE="${5:-j7xelte}"
CONTAINER_OUT_DIR="/home/builder/output"

export USE_CCACHE="${USE_CCACHE:-1}"
if [ "$USE_CCACHE" = "1" ]; then
    export CCACHE_EXEC=/usr/bin/ccache
    export CCACHE_DIR=/home/builder/.ccache
    export CCACHE_COMPRESS=1
    export CCACHE_COMPRESSLEVEL=6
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

# Disable ADB RSA authentication on userdebug builds
export WITH_ADB_INSECURE=true

mkdir -p "$CONTAINER_OUT_DIR"
cd /home/builder/android
source build/envsetup.sh

echo "================================================="
echo " DEV BUILD: ${DEVICE} (userdebug | ADB insecure)"
echo "================================================="

if [ -f "vendor/lineage/vars/aosp_target_release" ] && [ "$ROM_PREFIX" == "lineage" ]; then
    breakfast "${DEVICE}" userdebug
else
    breakfast "${ROM_PREFIX}_${DEVICE}-userdebug"
fi

if [ "$CLEAN_MODE" == "clean" ]; then
    echo ">> Running mka clean..."
    mka clean
elif [ "$CLEAN_MODE" == "installclean" ]; then
    echo ">> Running mka installclean..."
    mka installclean
fi

if [ "$DEV_ACTION" == "shell" ]; then
    RC_FILE="/tmp/dev_bashrc_$$"
    cat << RC_EOF > "$RC_FILE"
[ -f ~/.bashrc ] && source ~/.bashrc
export USE_CCACHE="${USE_CCACHE}"
if [ "\$USE_CCACHE" = "1" ]; then
    export CCACHE_EXEC=/usr/bin/ccache
    export CCACHE_DIR=/home/builder/.ccache
    export CCACHE_COMPRESS=1
    export CCACHE_COMPRESSLEVEL=6
else
    unset CCACHE_EXEC CCACHE_DIR CCACHE_COMPRESS CCACHE_COMPRESSLEVEL
fi
export BUILD_HOSTNAME="${BUILD_HOSTNAME}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST}"
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER}"
export KBUILD_BUILD_VERSION="${KBUILD_BUILD_VERSION}"
export WITH_TIDY=false
export ALLOW_LOCAL_TIDY_TRUE=false
export WITH_ADB_INSECURE=true
export NINJA_JOBS="${NINJA_JOBS}"
if [ -n "${NINJA_ARGS:-}" ]; then
    export NINJA_ARGS="${NINJA_ARGS}"
else
    unset NINJA_ARGS
fi
cd /home/builder/android
source build/envsetup.sh >/dev/null
if [ -f "vendor/lineage/vars/aosp_target_release" ] && [ "$ROM_PREFIX" == "lineage" ]; then
    breakfast "${DEVICE}" userdebug >/dev/null
else
    breakfast "${ROM_PREFIX}_${DEVICE}-userdebug" >/dev/null
fi
echo ">> Entorno DEV listo: ${ROM_PREFIX}_${DEVICE}-userdebug (WITH_ADB_INSECURE=true)"
echo ">> Ejemplos: mka -j"${NINJA_JOBS}" bacon | mka bootimage | mka SystemUI | exit"
RC_EOF
    exec /bin/bash --rcfile "$RC_FILE"
fi

mka -j"${NINJA_JOBS}" bacon

BACON_ZIP=$(ls -t "$OUT"/${ZIP_PREFIX}-*-"${DEVICE}"*.zip 2>/dev/null | head -n 1 || true)
if [ -n "$BACON_ZIP" ] && [ -f "$BACON_ZIP" ]; then
    cp -f "$BACON_ZIP" "$CONTAINER_OUT_DIR/"
    echo ">> Dev ROM zip copied to $CONTAINER_OUT_DIR/$(basename "$BACON_ZIP")"
fi
