#!/bin/bash
# Dev build launcher (userdebug + insecure ADB)
set -e

DEV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLS_ROOT="$(cd "${DEV_DIR}/.." && pwd)"

# shellcheck source=../config.sh
source "${TOOLS_ROOT}/config.sh"
# shellcheck source=../lib/kconfig.sh
source "${TOOLS_ROOT}/lib/kconfig.sh"

DEVICE="j7xelte"

usage() {
    cat << EOF
Usage: $(basename "$0") [--device <codename> | <codename>]

Options:
  --device <codename>   Target device codename (default: j7xelte)
  -h, --help            Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --device)
            if [ -z "${2:-}" ]; then
                echo -e "${RED}Error: --device requiere un codename.${NC}" >&2
                usage >&2
                exit 1
            fi
            DEVICE="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo -e "${RED}Error: Argumento desconocido '$1'.${NC}" >&2
            usage >&2
            exit 1
            ;;
        *)
            DEVICE="$1"
            shift
            ;;
    esac
done

DATE_STR=$(date +%Y%m%d)
DEV_STEPS_SCRIPT="${DEV_DIR}/dev_build_steps.sh"

echo -e "${CYAN}====================================================${NC}"
echo -e "${CYAN}   DEV BUILD: ${DEVICE} (userdebug + ADB inseguro)    ${NC}"
echo -e "${CYAN}====================================================${NC}"
echo "1) LineageOS 24.0 (Android 17)"
echo "2) LineageOS 23.2 (Android 16)"
echo "3) LineageOS 22.2 (Android 15)"
echo "4) LineageOS 21.0 (Android 14)"
echo "5) LineageOS 20.0 (Android 13)"
echo "6) LineageOS 19.1 (Android 12)"
echo "7) LineageOS 18.1 (Android 11)"
echo "8) LineageOS 17.1 (Android 10)"
echo "9) Qassa (Android 10)"
echo "10) Salir"
echo ""
read -p "Selecciona la base [1-10]: " rom_opc

case $rom_opc in
    1)
        REPO_DIR="/home/gonic/lineage_24"
        ROM_PREFIX="lineage"
        ROM_TAG="LOS24.0"
        ZIP_PREFIX="lineage-24.0"
        ANDROID_VER="A17"
        ;;
    2)
        REPO_DIR="/home/gonic/lineage_23"
        ROM_PREFIX="lineage"
        ROM_TAG="LOS23.2"
        ZIP_PREFIX="lineage-23.2"
        ANDROID_VER="A16"
        ;;
    3)
        REPO_DIR="/home/gonic/lineage_22"
        ROM_PREFIX="lineage"
        ROM_TAG="LOS22.2"
        ZIP_PREFIX="lineage-22.2"
        ANDROID_VER="A15"
        ;;
    4)
        REPO_DIR="/home/gonic/lineage_21"
        ROM_PREFIX="lineage"
        ROM_TAG="LOS21.0"
        ZIP_PREFIX="lineage-21.0"
        ANDROID_VER="A14"
        ;;
    5)
        REPO_DIR="/home/gonic/lineage_20"
        ROM_PREFIX="lineage"
        ROM_TAG="LOS20.0"
        ZIP_PREFIX="lineage-20.0"
        ANDROID_VER="A13"
        ;;
    6)
        REPO_DIR="/home/gonic/lineage_19"
        ROM_PREFIX="lineage"
        ROM_TAG="LOS19.1"
        ZIP_PREFIX="lineage-19.1"
        ANDROID_VER="A12"
        ;;
    7)
        REPO_DIR="/home/gonic/lineage_18"
        ROM_PREFIX="lineage"
        ROM_TAG="LOS18.1"
        ZIP_PREFIX="lineage-18.1"
        ANDROID_VER="A11"
        ;;
    8)
        REPO_DIR="/home/gonic/lineage_17"
        ROM_PREFIX="lineage"
        ROM_TAG="LOS17.1"
        ZIP_PREFIX="lineage-17.1"
        ANDROID_VER="A10"
        ;;
    9)
        REPO_DIR="/home/gonic/qassa"
        ROM_PREFIX="qassa"
        ROM_TAG="Qassa"
        ZIP_PREFIX="qassa"
        ANDROID_VER="A10"
        ;;
    10)
        echo "Operación cancelada."
        exit 0
        ;;
    *)
        echo -e "${RED}Opción inválida.${NC}"
        exit 1
        ;;
esac

if [ ! -d "$REPO_DIR" ]; then
    echo -e "${RED}Error: El directorio $REPO_DIR no existe.${NC}"
    exit 1
fi

echo ""
echo "1) Compilar ROM completa (mka bacon)"
echo "2) Abrir shell interactivo en Docker con entorno cargado"
read -p "Selecciona modo [1-2]: " mode_opc
case $mode_opc in
    2) DEV_ACTION="shell" ;;
    *) DEV_ACTION="bacon" ;;
esac

CLEAN_MODE="none"
if [ "$DEV_ACTION" == "bacon" ]; then
    echo ""
    echo "1) No limpiar (Incremental rápido)"
    echo "2) mka installclean"
    echo "3) mka clean"
    read -p "Limpieza previa [1-3]: " clean_opc
    case $clean_opc in
        2) CLEAN_MODE="installclean" ;;
        3) CLEAN_MODE="clean" ;;
        *) CLEAN_MODE="none" ;;
    esac
fi

echo ""
echo "1) Enforcing"
echo "2) Permissive (Debug)"
echo "3) Mantener configuración actual"
read -p "Estado de SELinux [1-3]: " selinux_opc
case $selinux_opc in
    1|2|3) ;;
    *) selinux_opc="3" ;;
esac

CONFIGS_DIR="${REPO_DIR}/${KERNEL_REL_DIR}/arch/arm64/configs"
set_ksu_defconfigs "off" "$CONFIGS_DIR" "exynos7870-${DEVICE}_defconfig"
set_selinux_defconfigs "$selinux_opc" "$ANDROID_VER" "$CONFIGS_DIR" "exynos7870-${DEVICE}_defconfig"

JOB_OUT_DIR="${OUTPUT_DIR}/dev-${ROM_TAG}-${DATE_STR}"
mkdir -p "$JOB_OUT_DIR"

echo ""
echo -e "${GREEN}>> Iniciando entorno DEV para ${ROM_TAG} (${DEVICE}-userdebug, WITH_ADB_INSECURE=true, Ninja: -j${NINJA_JOBS}${NINJA_ARGS:+ ${NINJA_ARGS}})...${NC}"
DOCKER_ARGS=(
    sudo docker run -it --rm \
    --name "dev_builder_${ROM_TAG}" \
    --hostname "$DOCKER_HOSTNAME" \
    --shm-size="$DOCKER_SHM_SIZE" \
    -e "USE_CCACHE=$USE_CCACHE" \
    -e "NINJA_JOBS=$NINJA_JOBS" \
    -e "NINJA_ARGS=$NINJA_ARGS" \
    -e BUILD_HOSTNAME="$BUILD_HOSTNAME" \
    -e KBUILD_BUILD_HOST="$KBUILD_BUILD_HOST" \
    -e KBUILD_BUILD_USER="$KBUILD_BUILD_USER" \
    -e KBUILD_BUILD_VERSION="$KBUILD_BUILD_VERSION" \
    -v "${REPO_DIR}:/home/builder/android" \
    -v "${JOB_OUT_DIR}:/home/builder/output" \
    -v "${DEV_STEPS_SCRIPT}:/tmp/dev_build_steps.sh:ro" \
    -v /etc/localtime:/etc/localtime:ro \
)
if [ "$USE_CCACHE" = "1" ]; then
    DOCKER_ARGS+=(-v "${CCACHE_HOST_DIR}:/home/builder/.ccache")
fi
DOCKER_ARGS+=(
    "$DOCKER_IMAGE_DEFAULT" \
    /bin/bash -c "/tmp/dev_build_steps.sh '$ROM_PREFIX' '$ZIP_PREFIX' '$CLEAN_MODE' '$DEV_ACTION' '$DEVICE'"
)
"${DOCKER_ARGS[@]}"

echo -e "${GREEN}>> Finalizado. Salida (si compilaste bacon): ${JOB_OUT_DIR}${NC}"
