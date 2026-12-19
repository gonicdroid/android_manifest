#!/bin/bash
# Modular TWRP 12.1 build orchestrator for Exynos 7870
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load shared configuration
# shellcheck source=config.sh
source "${SCRIPT_DIR}/config.sh"

if [ "$EUID" -eq 0 ]; then
    echo -e "${RED}Error: No ejecutes este script con sudo/root.${NC}" >&2
    exit 1
fi

DATE_STR=$(date +%Y%m%d)
DEVICES_ARG=""

usage() {
    cat << EOF
Usage: $(basename "$0") [options]

Options:
  --repo-dir <path>       Path to TWRP source tree (default: ${TWRP_REPO_DIR})
  --devices <csv>         Comma-separated target devices (skips prompt, e.g. on7xreflte)
  -h, --help              Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --repo-dir)
            if [ -z "${2:-}" ]; then
                echo -e "${RED}Error: --repo-dir requiere una ruta.${NC}" >&2
                usage >&2
                exit 1
            fi
            TWRP_REPO_DIR="$2"
            shift 2
            ;;
        --devices)
            if [ -z "${2:-}" ]; then
                echo -e "${RED}Error: --devices requiere al menos un dispositivo.${NC}" >&2
                usage >&2
                exit 1
            fi
            DEVICES_ARG="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo -e "${RED}Error: Argumento desconocido '$1'.${NC}" >&2
            usage >&2
            exit 1
            ;;
    esac
done

if [ ! -d "$TWRP_REPO_DIR" ]; then
    echo -e "${RED}Error: El directorio $TWRP_REPO_DIR no existe.${NC}" >&2
    exit 1
fi

if [ ! -x "$DOCKER_TWRP_STEPS_SCRIPT" ]; then
    echo -e "${RED}Error: No se encontró el script ejecutable $DOCKER_TWRP_STEPS_SCRIPT.${NC}" >&2
    exit 1
fi

# Auto-detect TWRP version from variables.h
TWRP_VERSION=""
if [ -f "$TWRP_REPO_DIR/bootable/recovery/variables.h" ]; then
    TWRP_VERSION=$(grep -m1 'TW_MAIN_VERSION_STR' "$TWRP_REPO_DIR/bootable/recovery/variables.h" | sed -E 's/.*"([^"]+)".*/\1/' || true)
fi
TWRP_VERSION="${TWRP_VERSION:-3.7.1_12}"

# Helper to invoke the unified Docker build container
run_docker_twrp_build() {
    local container_name="$1"
    local repo_dir="$2"
    local docker_image="$3"
    local job_out_dir="$4"
    local clean_mode="$5"
    local date_str="$6"
    local devices_csv="$7"
    local twrp_version="$8"
    local pack_tar="$9"

    mkdir -p "$job_out_dir"

    local -a docker_args=(docker run --rm)
    if [ -t 0 ]; then
        docker_args+=(-it)
    fi

    docker_args+=(
        --name "$container_name"
        --hostname "$DOCKER_HOSTNAME"
        --shm-size="$DOCKER_SHM_SIZE"
        -e "USE_CCACHE=$USE_CCACHE"
        -e "NINJA_JOBS=$NINJA_JOBS"
        -e "NINJA_ARGS=$NINJA_ARGS"
        -e BUILD_HOSTNAME="$BUILD_HOSTNAME"
        -e KBUILD_BUILD_HOST="$KBUILD_BUILD_HOST"
        -e KBUILD_BUILD_USER="$KBUILD_BUILD_USER"
        -e KBUILD_BUILD_VERSION="$KBUILD_BUILD_VERSION"
        -v "${repo_dir}:/home/builder/android"
        -v "${job_out_dir}:/home/builder/output"
        -v "${DOCKER_TWRP_STEPS_SCRIPT}:/tmp/docker_build_twrp_steps.sh:ro"
        -v /etc/localtime:/etc/localtime:ro
    )
    if [ "$USE_CCACHE" = "1" ]; then
        docker_args+=(-v "${CCACHE_HOST_DIR}:/home/builder/.ccache")
    fi
    docker_args+=(
        "$docker_image"
        /bin/bash -c "/tmp/docker_build_twrp_steps.sh '$clean_mode' '$date_str' '$devices_csv' '$twrp_version' '$pack_tar'"
    )
    "${docker_args[@]}"
}

# Discover available Samsung devices in TWRP tree
AVAILABLE_DEVICES=()
if [ -d "$TWRP_REPO_DIR/device/samsung" ]; then
    for dev_path in "$TWRP_REPO_DIR"/device/samsung/*/; do
        [ -d "$dev_path" ] || continue
        AVAILABLE_DEVICES+=("$(basename "$dev_path")")
    done
fi

# -------------------------------------------------------------------------
# Interactive build planner
# -------------------------------------------------------------------------
SELECTED_DEVICES=()
if [ -n "$DEVICES_ARG" ]; then
    IFS=',' read -ra SELECTED_DEVICES <<< "$DEVICES_ARG"
else
    while true; do
        echo -e "${CYAN}====================================================${NC}"
        echo -e "${CYAN}   Configuración de Compilación TWRP (${TWRP_VERSION}) ${NC}"
        echo -e "${CYAN}====================================================${NC}"
        echo "1) Dispositivos de config.sh (${DEVICES[*]}) [Por defecto]"
        echo "2) Seleccionar un dispositivo específico"
        echo "3) Todos los dispositivos disponibles en twrp_12.1/device/samsung/"
        echo ""
        read -p "Selecciona una opción [1-3] (Enter = 1): " dev_opc
        dev_opc="${dev_opc:-1}"

        case "$dev_opc" in
            1)
                SELECTED_DEVICES=("${DEVICES[@]}")
                break
                ;;
            2)
                if [ ${#AVAILABLE_DEVICES[@]} -eq 0 ]; then
                    echo -e "${RED}Error: No se encontraron dispositivos en $TWRP_REPO_DIR/device/samsung/.${NC}" >&2
                    exit 1
                fi
                echo ""
                echo -e "${CYAN}Dispositivos disponibles en twrp_12.1:${NC}"
                idx=1
                for dev in "${AVAILABLE_DEVICES[@]}"; do
                    echo "  ${idx}) ${dev}"
                    ((idx++))
                done
                echo ""
                read -p "Selecciona el número del dispositivo [1-${#AVAILABLE_DEVICES[@]}]: " single_idx
                if [[ "$single_idx" =~ ^[0-9]+$ ]] && [ "$single_idx" -ge 1 ] && [ "$single_idx" -le "${#AVAILABLE_DEVICES[@]}" ]; then
                    SELECTED_DEVICES=("${AVAILABLE_DEVICES[$((single_idx - 1))]}")
                    break
                else
                    echo -e "${RED}Selección inválida.${NC}"
                fi
                ;;
            3)
                if [ ${#AVAILABLE_DEVICES[@]} -eq 0 ]; then
                    echo -e "${RED}Error: No se encontraron dispositivos en $TWRP_REPO_DIR/device/samsung/.${NC}" >&2
                    exit 1
                fi
                SELECTED_DEVICES=("${AVAILABLE_DEVICES[@]}")
                break
                ;;
            *)
                echo -e "${RED}Opción inválida.${NC}"
                ;;
        esac
    done
fi

if [ ${#SELECTED_DEVICES[@]} -eq 0 ]; then
    echo -e "${RED}Error: No hay dispositivos seleccionados.${NC}" >&2
    exit 1
fi

SELECTED_DEVICES_CSV=$(IFS=','; echo "${SELECTED_DEVICES[*]}")

# Optional pre-build repo sync
REPO_SYNC="no"
echo ""
read -p "¿Deseas ejecutar 'repo sync' antes de compilar TWRP? (s/N): " sync_opc
case "$sync_opc" in
    [sS][iI]|[sS]) REPO_SYNC="yes" ;;
    *) REPO_SYNC="no" ;;
esac

# Optional clean step
echo ""
echo -e "${CYAN}----------------------------------------------------${NC}"
echo -e "${CYAN}    Limpieza previa del entorno (TWRP ${TWRP_VERSION}) ${NC}"
echo -e "${CYAN}----------------------------------------------------${NC}"
echo "1) No limpiar (Incremental rápido)"
echo "2) mka clean (Borra todo out/, recompila desde cero)"
echo "3) mka installclean (Borra staging/imágenes, conserva objetos)"
echo "4) Limpiar solo KERNEL_OBJ (Recompila kernel + dtb.img)"
echo ""
read -p "Selecciona una opción [1-4] (Enter = 1): " clean_opc
clean_opc="${clean_opc:-1}"

case "$clean_opc" in
    1) CLEAN_MODE="none" ;;
    2) CLEAN_MODE="clean" ;;
    3) CLEAN_MODE="installclean" ;;
    4) CLEAN_MODE="kernel" ;;
    *) echo -e "${YELLOW}Opción no reconocida. Se mantiene incremental.${NC}"; CLEAN_MODE="none" ;;
esac

# Optional Odin .tar packaging
PACK_TAR="yes"
echo ""
read -p "¿Generar también .tar flasheable por Odin? (S/n): " tar_opc
case "$tar_opc" in
    [nN]|[nN][oO]) PACK_TAR="no" ;;
    *) PACK_TAR="yes" ;;
esac

JOB_OUTPUT_DIR="${OUTPUT_DIR}/TWRP-${DATE_STR}"

# -------------------------------------------------------------------------
# Plan summary and confirmation
# -------------------------------------------------------------------------
echo ""
echo -e "${CYAN}====================================================${NC}"
echo -e "${CYAN}        RESUMEN DE COMPILACIÓN TWRP                 ${NC}"
echo -e "${CYAN}====================================================${NC}"
echo -e "Repo:         ${GREEN}${TWRP_REPO_DIR}${NC}"
echo -e "Versión TWRP: ${GREEN}${TWRP_VERSION}${NC}"
echo -e "Dispositivos: ${GREEN}${SELECTED_DEVICES[*]}${NC}"
echo -e "Repo Sync:    ${YELLOW}${REPO_SYNC}${NC}"
echo -e "Limpieza:     ${YELLOW}${CLEAN_MODE}${NC}"
echo -e "Odin (.tar):  ${YELLOW}${PACK_TAR}${NC}"
echo -e "Ninja:        ${YELLOW}-j${NINJA_JOBS}${NINJA_ARGS:+ ${NINJA_ARGS}}${NC}"
echo -e "CCACHE:       ${YELLOW}${USE_CCACHE}${NC}"
echo -e "Salida:       ${GREEN}${JOB_OUTPUT_DIR}/${NC}"
echo ""
read -p "Presiona ENTER para comenzar (o Ctrl+C para abortar)..."

# -------------------------------------------------------------------------
# Execution
# -------------------------------------------------------------------------
if [ "$REPO_SYNC" == "yes" ]; then
    echo -e "${CYAN}>> Eliminando carpetas Samsung antes de repo sync en $TWRP_REPO_DIR...${NC}"
    for rel_dir in "${SAMSUNG_SYNC_CLEAN_DIRS[@]}"; do
        rm -rf "${TWRP_REPO_DIR:?}/${rel_dir}"
    done

    if [ -e "$TWRP_REPO_DIR/bootable/recovery/.git" ]; then
        echo -e "${CYAN}>> Revirtiendo parches locales en bootable/recovery antes de repo sync...${NC}"
        git -C "$TWRP_REPO_DIR/bootable/recovery" checkout -- .
        git -C "$TWRP_REPO_DIR/bootable/recovery" clean -fd
    fi

    for device in "${SELECTED_DEVICES[@]}"; do
        kernel_obj_dir="${TWRP_REPO_DIR}/out/target/product/${device}/obj/KERNEL_OBJ"
        if [ -d "$kernel_obj_dir" ]; then
            echo -e "${CYAN}>> Eliminando KERNEL_OBJ: $kernel_obj_dir${NC}"
            rm -rf "$kernel_obj_dir"
        fi
    done

    echo -e "${CYAN}>> Ejecutando repo sync en $TWRP_REPO_DIR...${NC}"
    (cd "$TWRP_REPO_DIR" && repo sync -c --no-clone-bundle --force-sync --no-tags -j"$(nproc)")
fi

echo -e "${GREEN}>> Lanzando compilación TWRP en contenedor (${DOCKER_IMAGE_DEFAULT})...${NC}"
run_docker_twrp_build "builder_TWRP" "$TWRP_REPO_DIR" "$DOCKER_IMAGE_DEFAULT" "$JOB_OUTPUT_DIR" \
    "$CLEAN_MODE" "$DATE_STR" "$SELECTED_DEVICES_CSV" "$TWRP_VERSION" "$PACK_TAR"

echo ""
echo -e "${GREEN}====================================================${NC}"
echo -e "${GREEN}  ¡Compilación TWRP completada con éxito!           ${NC}"
echo -e "${GREEN}====================================================${NC}"
echo -e "${GREEN}Artefactos generados en ${JOB_OUTPUT_DIR}:${NC}"
ls -lh "$JOB_OUTPUT_DIR"
