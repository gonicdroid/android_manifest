#!/bin/bash
# Non-interactive CI/Cloud build orchestrator for Exynos 7870 ROMs and BakaSU AnyKernel3
set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load shared configuration and kernel config helpers
# shellcheck source=config.sh
CI_USE_CCACHE="${USE_CCACHE:-0}"
source "${SCRIPT_DIR}/config.sh"
# shellcheck source=lib/kconfig.sh
source "${SCRIPT_DIR}/lib/kconfig.sh"

if [ "$EUID" -eq 0 ]; then
    echo -e "${RED}Error: No ejecutes este script con sudo/root.${NC}" >&2
    exit 1
fi

# Defaults optimized for ephemeral cloud releases
BRANCH=""
REPO_DIR=""
DOCKER_IMAGE="${DOCKER_IMAGE:-$DOCKER_IMAGE_DEFAULT}"
DOCKER_BIN="${DOCKER_BIN:-docker}"
CERTS_HOST_DIR="${CERTS_HOST_DIR:-}"
USE_CCACHE="$CI_USE_CCACHE"
BUILD_TARGET="rom_signed"
BUILD_BAKASU="yes"
REPO_SYNC="no"
CLEAN_MODE="none"
SELINUX_OPC="1" # 1=Enforcing, 2=Permissive, 3=Default
PUBLISH_RELEASE="yes"
DATE_STR="${DATE_STR:-$(date +%Y%m%d)}"
DEVICES_CSV=$(IFS=','; echo "${DEVICES[*]}")

usage() {
    cat << EOF
Usage: $(basename "$0") --branch <branch> --repo-dir <path> [options]

Required:
  --branch <name>         lineage-23.2 | lineage-22.2 | lineage-21.0 | lineage-20.0 | lineage-19.1 | lineage-18.1 | lineage-17.1 | qassa
  --repo-dir <path>       Path to synced Android source tree

Options:
  --certs-dir <path>      Host path to signing keys (mounted RO to .android-certs, e.g. /dev/shm/keys)
  --image <image>         Docker image to use (default: ${DOCKER_IMAGE})
  --target <mode>         rom_signed | rom_bacon | ksu_anykernel (default: rom_signed)
  --clean <mode>          none | installclean | clean (default: none)
  --selinux <1|2|3>       1=Enforcing, 2=Permissive, 3=Keep current (default: 1)
  --sync                  Run repo sync (wipes Samsung dirs first)
  --no-bakasu             Skip standalone BakaSU AnyKernel3 pass
  --no-release            Skip GitHub Release publishing
  --date <YYYYMMDD>       Override build date string (default: today)
  -h, --help              Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --branch)      BRANCH="$2"; shift 2 ;;
        --repo-dir)    REPO_DIR="$2"; shift 2 ;;
        --certs-dir)   CERTS_HOST_DIR="$2"; shift 2 ;;
        --image)       DOCKER_IMAGE="$2"; shift 2 ;;
        --target)      BUILD_TARGET="$2"; shift 2 ;;
        --clean)       CLEAN_MODE="$2"; shift 2 ;;
        --selinux)     SELINUX_OPC="$2"; shift 2 ;;
        --date)        DATE_STR="$2"; shift 2 ;;
        --sync)        REPO_SYNC="yes"; shift ;;
        --no-bakasu)   BUILD_BAKASU="no"; shift ;;
        --no-release)  PUBLISH_RELEASE="no"; shift ;;
        -h|--help)     usage; exit 0 ;;
        *)             echo -e "${RED}Error: Argumento desconocido '$1'.${NC}" >&2; usage >&2; exit 1 ;;
    esac
done

if [ -z "$BRANCH" ] || [ -z "$REPO_DIR" ]; then
    echo -e "${RED}Error: --branch y --repo-dir son obligatorios.${NC}" >&2
    usage >&2
    exit 1
fi

if [ ! -d "$REPO_DIR" ]; then
    echo -e "${RED}Error: El directorio $REPO_DIR no existe.${NC}" >&2
    exit 1
fi

case "$BRANCH" in
    lineage-23.2)
        ROM_PREFIX="lineage"; ROM_TAG="LOS23.2"; ZIP_PREFIX="lineage-23.2"; SIGN_MODE="a12"; ANDROID_VER="A16" ;;
    lineage-22.2)
        ROM_PREFIX="lineage"; ROM_TAG="LOS22.2"; ZIP_PREFIX="lineage-22.2"; SIGN_MODE="a12"; ANDROID_VER="A15" ;;
    lineage-21.0)
        ROM_PREFIX="lineage"; ROM_TAG="LOS21.0"; ZIP_PREFIX="lineage-21.0"; SIGN_MODE="a12"; ANDROID_VER="A14" ;;
    lineage-20.0)
        ROM_PREFIX="lineage"; ROM_TAG="LOS20.0"; ZIP_PREFIX="lineage-20.0"; SIGN_MODE="a12"; ANDROID_VER="A13" ;;
    lineage-19.1)
        ROM_PREFIX="lineage"; ROM_TAG="LOS19.1"; ZIP_PREFIX="lineage-19.1"; SIGN_MODE="a12"; ANDROID_VER="A12" ;;
    lineage-18.1)
        ROM_PREFIX="lineage"; ROM_TAG="LOS18.1"; ZIP_PREFIX="lineage-18.1"; SIGN_MODE="legacy"; ANDROID_VER="A11" ;;
    lineage-17.1)
        ROM_PREFIX="lineage"; ROM_TAG="LOS17.1"; ZIP_PREFIX="lineage-17.1"; SIGN_MODE="legacy"; ANDROID_VER="A10" ;;
    qassa)
        ROM_PREFIX="qassa";   ROM_TAG="Qassa";   ZIP_PREFIX="qassa";        SIGN_MODE="legacy"; ANDROID_VER="A10" ;;
    *)
        echo -e "${RED}Error: Rama no soportada '$BRANCH'.${NC}" >&2
        exit 1 ;;
esac

if [ "$BUILD_TARGET" == "ksu_anykernel" ]; then
    BUILD_BAKASU="no"
fi

# Validate prerequisites early (fail fast before burning cloud minutes)
if [ "$PUBLISH_RELEASE" == "yes" ]; then
    if [ ! -x "$RELEASE_PUBLISHER" ]; then
        echo -e "${RED}Error: No se encontró $RELEASE_PUBLISHER.${NC}" >&2
        exit 1
    fi
    gh auth status >/dev/null
fi

if [ ! -x "$DOCKER_STEPS_SCRIPT" ]; then
    echo -e "${RED}Error: No se encontró el script ejecutable $DOCKER_STEPS_SCRIPT.${NC}" >&2
    exit 1
fi

if [ "$BUILD_TARGET" == "rom_signed" ] && [ -n "$CERTS_HOST_DIR" ] && [ ! -d "$CERTS_HOST_DIR" ]; then
    echo -e "${RED}Error: No se encontró el directorio de certificados '$CERTS_HOST_DIR'.${NC}" >&2
    exit 1
fi

if [ "$BUILD_TARGET" == "ksu_anykernel" ] || [ "$BUILD_BAKASU" == "yes" ]; then
    if [ ! -d "$AK3_BASE" ] || [ ! -x "$AK3_PACKER" ]; then
        echo -e "${RED}Error: Faltan dependencias de AnyKernel3 ($AK3_BASE / $AK3_PACKER).${NC}" >&2
        exit 1
    fi
fi

# Helper to invoke the unified Docker build container (non-interactive safe)
run_docker_build() {
    local container_name="$1"
    local target_mode="$2"
    local clean_arg="$3"

    mkdir -p "$JOB_OUTPUT_DIR"

    local -a docker_args=(
        "$DOCKER_BIN" run --rm
        --name "$container_name"
        --hostname "$DOCKER_HOSTNAME"
        --shm-size="$DOCKER_SHM_SIZE"
        -e "USE_CCACHE=$USE_CCACHE"
        -e "NINJA_JOBS=$NINJA_JOBS"
        -e "NINJA_ARGS=$NINJA_ARGS"
        -e "BUILD_HOSTNAME=$BUILD_HOSTNAME"
        -e "KBUILD_BUILD_HOST=$KBUILD_BUILD_HOST"
        -e "KBUILD_BUILD_USER=$KBUILD_BUILD_USER"
        -e "KBUILD_BUILD_VERSION=$KBUILD_BUILD_VERSION"
        -v "${REPO_DIR}:/home/builder/android"
        -v "${JOB_OUTPUT_DIR}:/home/builder/output"
        -v "${DOCKER_STEPS_SCRIPT}:/tmp/docker_build_steps.sh:ro"
        -v /etc/localtime:/etc/localtime:ro
    )

    if [ -n "$CERTS_HOST_DIR" ]; then
        docker_args+=(-v "${CERTS_HOST_DIR}:/tmp/host-certs:ro")
    fi

    if [ "$USE_CCACHE" = "1" ]; then
        docker_args+=(-v "${CCACHE_HOST_DIR}:/home/builder/.ccache")
    fi

    docker_args+=(
        "$DOCKER_IMAGE"
        /bin/bash -c "/tmp/docker_build_steps.sh '$ROM_PREFIX' '$ZIP_PREFIX' '$SIGN_MODE' '$target_mode' '$clean_arg' '$DATE_STR' '$DEVICES_CSV'"
    )

    "${docker_args[@]}"
}

JOB_OUTPUT_DIR="${OUTPUT_DIR}/${ROM_TAG}-${DATE_STR}"
KERNEL_DIR="${REPO_DIR}/${KERNEL_REL_DIR}"
CONFIGS_DIR="${KERNEL_DIR}/arch/arm64/configs"

echo -e "${CYAN}====================================================${NC}"
echo -e "${CYAN}  CI BUILD: ${ROM_TAG} (${BRANCH}) | Target: ${BUILD_TARGET}${NC}"
echo -e "${CYAN}  BakaSU: ${BUILD_BAKASU} | SELinux: ${SELINUX_OPC} | Release: ${PUBLISH_RELEASE}${NC}"
echo -e "${CYAN}  CCACHE: ${USE_CCACHE} | Ninja: -j${NINJA_JOBS}${NINJA_ARGS:+ ${NINJA_ARGS}} | Output: ${JOB_OUTPUT_DIR}${NC}"
echo -e "${CYAN}====================================================${NC}"

# 1. Optional repo sync
if [ "$REPO_SYNC" == "yes" ]; then
    echo -e "${CYAN}>> Eliminando carpetas Samsung antes de repo sync...${NC}"
    for rel_dir in "${SAMSUNG_SYNC_CLEAN_DIRS[@]}"; do
        rm -rf "${REPO_DIR:?}/${rel_dir}"
    done
    for device in "${DEVICES[@]}"; do
        kernel_obj_dir="${REPO_DIR}/out/target/product/${device}/obj/KERNEL_OBJ"
        if [ -d "$kernel_obj_dir" ]; then
            echo -e "${CYAN}>> Eliminando KERNEL_OBJ: $kernel_obj_dir${NC}"
            rm -rf "$kernel_obj_dir"
        fi
    done
    echo -e "${CYAN}>> Ejecutando repo sync en $REPO_DIR...${NC}"
    (cd "$REPO_DIR" && repo sync -c --no-clone-bundle --force-sync --no-tags -j"$(nproc)")
fi

# 2. Initialize kernel submodules (KernelSU/BakaSU)
if [ -f "$KERNEL_DIR/.gitmodules" ] && [ ! -f "$KERNEL_DIR/KernelSU/kernel/Kconfig" ]; then
    echo -e "${CYAN}>> Inicializando submódulos del kernel (KernelSU/BakaSU)...${NC}"
    (cd "$KERNEL_DIR" && git submodule update --init --recursive)
fi

# 3. Configure defconfigs
if [ "$BUILD_TARGET" == "ksu_anykernel" ]; then
    set_ksu_defconfigs "on" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"
else
    set_ksu_defconfigs "off" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"
fi
set_selinux_defconfigs "$SELINUX_OPC" "$ANDROID_VER" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"

# 4. Primary Docker build pass
echo -e "${GREEN}>> Lanzando compilación principal para $ROM_TAG...${NC}"
if ! run_docker_build "ci_${ROM_TAG}" "$BUILD_TARGET" "$CLEAN_MODE"; then
    [ "$BUILD_TARGET" == "ksu_anykernel" ] && set_ksu_defconfigs "off" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"
    exit 1
fi
[ "$BUILD_TARGET" == "ksu_anykernel" ] && set_ksu_defconfigs "off" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"

# 5. Optional second pass: standalone BakaSU kernel
if [ "$BUILD_BAKASU" == "yes" ]; then
    echo -e "${CYAN}>> Iniciando compilación de Kernel con BakaSU para $ROM_TAG...${NC}"
    set_ksu_defconfigs "on" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"
    if ! run_docker_build "ci_${ROM_TAG}_bakasu" "ksu_anykernel" "none"; then
        set_ksu_defconfigs "off" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"
        exit 1
    fi
    set_ksu_defconfigs "off" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"
fi

# 6. Package AnyKernel3 zips
if [ "$BUILD_TARGET" == "ksu_anykernel" ] || [ "$BUILD_BAKASU" == "yes" ]; then
    echo -e "${CYAN}>> Generando paquetes AnyKernel3 con BakaSU...${NC}"
    for DEVICE in "${DEVICES[@]}"; do
        [ ! -d "$REPO_DIR/device/samsung/$DEVICE" ] && continue
        OUT_DIR="$REPO_DIR/out/target/product/$DEVICE"
        if [ ! -f "$OUT_DIR/kernel" ] || [ ! -f "$OUT_DIR/dt.img" ]; then
            echo -e "${RED}Error: Faltan artefactos para $DEVICE en $OUT_DIR. Saltando zip.${NC}" >&2
            continue
        fi
        "$AK3_PACKER" \
            --device "$DEVICE" \
            --android-ver "$ANDROID_VER" \
            --kernel "$OUT_DIR/kernel" \
            --dt "$OUT_DIR/dt.img" \
            --output-dir "$JOB_OUTPUT_DIR" \
            --ak3-base "$AK3_BASE" \
            --date "$DATE_STR"
    done
fi

# 7. Publish GitHub Release
if [ "$PUBLISH_RELEASE" == "yes" ]; then
    case "$SELINUX_OPC" in
        1) SELINUX_LABEL="Enforcing" ;;
        2) SELINUX_LABEL="Permissive" ;;
        *) SELINUX_LABEL="Default" ;;
    esac

    echo -e "${CYAN}>> Publicando release ${ROM_TAG}-${DATE_STR} en ${GH_RELEASE_REPO} (draft)...${NC}"
    "$RELEASE_PUBLISHER" \
        --dir "$JOB_OUTPUT_DIR" \
        --rom-tag "$ROM_TAG" \
        --android-ver "$ANDROID_VER" \
        --date "$DATE_STR" \
        --selinux "$SELINUX_LABEL" \
        --repo "$GH_RELEASE_REPO" \
        --draft
fi

echo -e "${GREEN}>> CI Build finalizado con éxito. Artefactos en: $JOB_OUTPUT_DIR${NC}"
