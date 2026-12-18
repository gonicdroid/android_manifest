#!/bin/bash
# Shared configuration for Exynos 7870 Android build tools

# Terminal colors
GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

CONFIG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLS_DIR="${TOOLS_DIR:-$CONFIG_DIR}"
AK3_BASE="${TOOLS_DIR}/AnyKernel3-master"
AK3_PACKER="${TOOLS_DIR}/pack_anykernel3.sh"
RELEASE_PUBLISHER="${TOOLS_DIR}/publish_release.sh"
DOCKER_STEPS_SCRIPT="${TOOLS_DIR}/docker/build_steps.sh"
DOCKER_TWRP_STEPS_SCRIPT="${TOOLS_DIR}/docker/build_twrp_steps.sh"
TWRP_REPO_DIR="${TWRP_REPO_DIR:-/home/gonic/twrp_12.1}"
CCACHE_HOST_DIR="${CCACHE_HOST_DIR:-$HOME/ccache_android}"
OUTPUT_DIR="${OUTPUT_DIR:-$HOME/output}"

# Docker settings
USE_CCACHE="${USE_CCACHE:-1}"
DOCKER_IMAGE_DEFAULT="android-builder"
DOCKER_HOSTNAME="${DOCKER_HOSTNAME:-${BUILD_HOSTNAME:-gonicrzn}}"
DOCKER_BUILD_USER="${DOCKER_BUILD_USER:-${KBUILD_BUILD_USER:-gonic}}"
BUILD_HOSTNAME="${BUILD_HOSTNAME:-$DOCKER_HOSTNAME}"
KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-$DOCKER_HOSTNAME}"
KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-$DOCKER_BUILD_USER}"
export KBUILD_BUILD_VERSION="${KBUILD_BUILD_VERSION:-1}"
DOCKER_SHM_SIZE="4g"

# Target devices & kernel defconfigs
DEVICES=("j7xelte" "j7velte" "on7xelte" "on7xreflte")
#DEVICES=("j7xelte")
KERNEL_REL_DIR="kernel/samsung/exynos7870"
TARGET_DEFCONFIGS=(
    "exynos7870-j7xelte_defconfig"
    "exynos7870-j7velte_defconfig"
    "exynos7870-on7xelte_defconfig"
    "exynos7870-on7xreflte_defconfig"
)

# Directories wiped before repo sync to prevent rebase conflicts
SAMSUNG_SYNC_CLEAN_DIRS=(
    "device/samsung"
    "hardware/samsung"
    "hardware/samsung-slsi"
    "hardware/samsung_slsi-linaro"
    "vendor/samsung"
    "kernel/samsung"
)

# GitHub Releases target (used in Stage 3)
GH_RELEASE_REPO="gonicdroid/android_manifest"
