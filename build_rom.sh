#!/bin/bash
# Modular batch build orchestrator for Exynos 7870 ROMs and BakaSU AnyKernel3
set -e
if [ "$EUID" -eq 0 ]; then
    echo -e "${RED}Error: No ejecutes este script con sudo/root.${NC}"
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load shared configuration and kernel config helpers
# shellcheck source=config.sh
source "${SCRIPT_DIR}/config.sh"
# shellcheck source=lib/kconfig.sh
source "${SCRIPT_DIR}/lib/kconfig.sh"

DATE_STR=$(date +%Y%m%d)
DEVICES_CSV=$(IFS=','; echo "${DEVICES[*]}")
FORCE_RELEASE="no"

for arg in "$@"; do
    case "$arg" in
        --release)
            FORCE_RELEASE="yes"
            ;;
        -h|--help)
            echo "Usage: $(basename "$0") [--release]"
            echo "  --release   Enable GitHub Release publishing by default for queued jobs"
            exit 0
            ;;
    esac
done

# Check GH Auth for releases
gh auth status

# Helper to invoke the unified Docker build container
run_docker_build() {
    local container_name="$1"
    local repo_dir="$2"
    local docker_image="$3"
    local job_out_dir="$4"
    local rom_prefix="$5"
    local zip_prefix="$6"
    local sign_mode="$7"
    local build_target="$8"
    local clean_mode="$9"

    mkdir -p "$job_out_dir"

    local -a docker_args=(
        docker run -it --rm \
        --name "$container_name" \
        --hostname "$DOCKER_HOSTNAME" \
        --shm-size="$DOCKER_SHM_SIZE" \
        -e "USE_CCACHE=$USE_CCACHE" \
        -e "NINJA_JOBS=$NINJA_JOBS" \
        -e "NINJA_ARGS=$NINJA_ARGS" \
        -e BUILD_HOSTNAME="$BUILD_HOSTNAME" \
        -e KBUILD_BUILD_HOST="$KBUILD_BUILD_HOST" \
        -e KBUILD_BUILD_USER="$KBUILD_BUILD_USER" \
        -e KBUILD_BUILD_VERSION="$KBUILD_BUILD_VERSION" \
        -v "${repo_dir}:/home/builder/android" \
        -v "${job_out_dir}:/home/builder/output" \
        -v "${DOCKER_STEPS_SCRIPT}:/tmp/docker_build_steps.sh:ro" \
        -v /etc/localtime:/etc/localtime:ro \
    )
    if [ "$build_target" == "rom_signed" ] && [ ! -f "${repo_dir}/.android-certs/releasekey.x509.pem" ]; then
        if [ -f "${HOME}/.android-certs/releasekey.x509.pem" ]; then
            echo -e "${CYAN}>> Montando certificados de firma desde ${HOME}/.android-certs (read-only)...${NC}"
            docker_args+=(-v "${HOME}/.android-certs:/tmp/host-certs:ro")
        else
            echo -e "${RED}Error: No se encontraron certificados en ${repo_dir}/.android-certs ni en ${HOME}/.android-certs.${NC}" >&2
            return 1
        fi
    fi
    if [ "$USE_CCACHE" = "1" ]; then
        docker_args+=(-v "${CCACHE_HOST_DIR}:/home/builder/.ccache")
    fi
    docker_args+=(
        "$docker_image" \
        /bin/bash -c "/tmp/docker_build_steps.sh '$rom_prefix' '$zip_prefix' '$sign_mode' '$build_target' '$clean_mode' '$DATE_STR' '$DEVICES_CSV'"
    )
    "${docker_args[@]}"
}

# -------------------------------------------------------------------------
# Interactive batch queue planner
# -------------------------------------------------------------------------
QUEUE=()
QUEUE_DESC=()

while true; do
    echo -e "${CYAN}====================================================${NC}"
    echo -e "${CYAN}   Configuración de Trabajo #$((${#QUEUE[@]} + 1))                     ${NC}"
    echo -e "${CYAN}====================================================${NC}"
    echo "1) LineageOS 23.2 (Android 16)"
    echo "2) LineageOS 22.2 (Android 15)"
    echo "3) LineageOS 21.0 (Android 14)"
    echo "4) LineageOS 20.0 (Android 13)"
    echo "5) LineageOS 19.1 (Android 12)"
    echo "6) LineageOS 18.1 (Android 11)"
    echo "7) LineageOS 17.1 (Android 10)"
    echo "8) Qassa (Android 10)"
    echo "9) Cancelar y Salir"
    echo ""
    read -p "Selecciona la base [1-9]: " rom_opc

    case $rom_opc in
        1)
            REPO_DIR="/home/gonic/lineage_23"
            DOCKER_IMAGE="$DOCKER_IMAGE_DEFAULT"
            ROM_PREFIX="lineage"
            ROM_TAG="LOS23.2"
            ZIP_PREFIX="lineage-23.2"
            SIGN_MODE="a12"
            ANDROID_VER="A16"
            ;;
        2)
            REPO_DIR="/home/gonic/lineage_22"
            DOCKER_IMAGE="$DOCKER_IMAGE_DEFAULT"
            ROM_PREFIX="lineage"
            ROM_TAG="LOS22.2"
            ZIP_PREFIX="lineage-22.2"
            SIGN_MODE="a12"
            ANDROID_VER="A15"
            ;;
        3)
            REPO_DIR="/home/gonic/lineage_21"
            DOCKER_IMAGE="$DOCKER_IMAGE_DEFAULT"
            ROM_PREFIX="lineage"
            ROM_TAG="LOS21.0"
            ZIP_PREFIX="lineage-21.0"
            SIGN_MODE="a12"
            ANDROID_VER="A14"
            ;;
        4)
            REPO_DIR="/home/gonic/lineage_20"
            DOCKER_IMAGE="$DOCKER_IMAGE_DEFAULT"
            ROM_PREFIX="lineage"
            ROM_TAG="LOS20.0"
            ZIP_PREFIX="lineage-20.0"
            SIGN_MODE="a12"
            ANDROID_VER="A13"
            ;;
        5)
            REPO_DIR="/home/gonic/lineage_19"
            DOCKER_IMAGE="$DOCKER_IMAGE_DEFAULT"
            ROM_PREFIX="lineage"
            ROM_TAG="LOS19.1"
            ZIP_PREFIX="lineage-19.1"
            SIGN_MODE="a12"
            ANDROID_VER="A12"
            ;;
        6)
            REPO_DIR="/home/gonic/lineage_18"
            DOCKER_IMAGE="$DOCKER_IMAGE_DEFAULT"
            ROM_PREFIX="lineage"
            ROM_TAG="LOS18.1"
            ZIP_PREFIX="lineage-18.1"
            SIGN_MODE="legacy"
            ANDROID_VER="A11"
            ;;
        7)
            REPO_DIR="/home/gonic/lineage_17"
            DOCKER_IMAGE="$DOCKER_IMAGE_DEFAULT"
            ROM_PREFIX="lineage"
            ROM_TAG="LOS17.1"
            ZIP_PREFIX="lineage-17.1"
            SIGN_MODE="legacy"
            ANDROID_VER="A10"
            ;;
        8)
            REPO_DIR="/home/gonic/qassa"
            DOCKER_IMAGE="$DOCKER_IMAGE_DEFAULT"
            ROM_PREFIX="qassa"
            ROM_TAG="Qassa"
            ZIP_PREFIX="qassa"
            SIGN_MODE="legacy"
            ANDROID_VER="A10"
            ;;
        9)
            echo "Operación cancelada."
            exit 0
            ;;
        *)
            echo -e "${RED}Opción inválida.${NC}"
            continue
            ;;
    esac

    if [ ! -d "$REPO_DIR" ]; then
        echo -e "${RED}Error: El directorio $REPO_DIR no existe.${NC}"
        continue
    fi

    echo ""
    echo -e "${CYAN}----------------------------------------------------${NC}"
    echo -e "${CYAN}    Tipo de Tarea para ${ROM_TAG}                    ${NC}"
    echo -e "${CYAN}----------------------------------------------------${NC}"
    echo "1) Compilar ROM completa con 'mka bacon'"
    echo "2) Compilar ROM completa oficial (target-files + firmado)"
    echo "3) Compilar únicamente BakaSU (AnyKernel3 zip)"
    echo ""
    read -p "Selecciona una opción [1-3]: " task_opc

    case $task_opc in
        1) BUILD_TARGET="rom_bacon" ;;
        2) BUILD_TARGET="rom_signed" ;;
        3) BUILD_TARGET="ksu_anykernel" ;;
        *) echo -e "${RED}Opción inválida.${NC}"; continue ;;
    esac

    # Optional separate BakaSU AnyKernel3 pass after ROM build
    BUILD_BAKASU="no"
    if [ "$BUILD_TARGET" == "rom_bacon" ] || [ "$BUILD_TARGET" == "rom_signed" ]; then
        echo ""
        read -p "¿Generar también AnyKernel3 con BakaSU al finalizar ${ROM_TAG}? (s/N): " bakasu_opc
        case $bakasu_opc in
            [sS][iI]|[sS]) BUILD_BAKASU="yes" ;;
            *) BUILD_BAKASU="no" ;;
        esac
    fi

    # Optional pre-build repo sync (wipes Samsung trees to avoid rebase conflicts)
    REPO_SYNC="no"
    echo ""
    read -p "¿Deseas ejecutar 'repo sync' antes de compilar ${ROM_TAG}? (borrará carpetas samsung) (s/N): " sync_opc
    case $sync_opc in
        [sS][iI]|[sS]) REPO_SYNC="yes" ;;
        *) REPO_SYNC="no" ;;
    esac

    # Optional clean step
    CLEAN_MODE="none"
    if [ "$BUILD_TARGET" == "rom_bacon" ] || [ "$BUILD_TARGET" == "rom_signed" ]; then
        echo ""
        echo -e "${CYAN}----------------------------------------------------${NC}"
        echo -e "${CYAN}    Limpieza previa del entorno (${ROM_TAG})        ${NC}"
        echo -e "${CYAN}----------------------------------------------------${NC}"
        echo "1) No limpiar (Incremental rápido)"
        echo "2) mka clean (Borra todo out/, recompila desde cero)"
        echo "3) mka installclean (Borra staging/imágenes, conserva objetos)"
        echo ""
        read -p "Selecciona una opción [1-3]: " clean_opc

        case $clean_opc in
            1) CLEAN_MODE="none" ;;
            2) CLEAN_MODE="clean" ;;
            3) CLEAN_MODE="installclean" ;;
            *) echo -e "${YELLOW}Opción no reconocida. Se mantiene incremental.${NC}"; CLEAN_MODE="none" ;;
        esac
    fi

    # SELinux configuration
    echo ""
    echo -e "${CYAN}----------------------------------------------------${NC}"
    echo -e "${CYAN}    Estado de SELinux para el Kernel (${ROM_TAG})   ${NC}"
    echo -e "${CYAN}----------------------------------------------------${NC}"
    echo "1) Enforcing (Producción)"
    echo "2) Permissive (Debug)"
    echo "3) Mantener configuración actual"
    echo ""
    read -p "Selecciona SELinux [1-3]: " selinux_opc

    case $selinux_opc in
        1|2|3) ;;
        *) selinux_opc="3" ;;
    esac

    # Optional GitHub Release publishing
    PUBLISH_RELEASE="no"
    if [ "$FORCE_RELEASE" == "yes" ]; then
        PUBLISH_RELEASE="yes"
    else
        echo ""
        read -p "¿Publicar en GitHub Releases (${GH_RELEASE_REPO}) al finalizar ${ROM_TAG}? (s/N): " rel_opc
        case $rel_opc in
            [sS][iI]|[sS]) PUBLISH_RELEASE="yes" ;;
            *) PUBLISH_RELEASE="no" ;;
        esac
    fi

    # Pack job tuple (pipe-delimited)
    JOB_ENTRY="${REPO_DIR}|${DOCKER_IMAGE}|${ROM_PREFIX}|${ROM_TAG}|${ZIP_PREFIX}|${SIGN_MODE}|${BUILD_TARGET}|${CLEAN_MODE}|${selinux_opc}|${REPO_SYNC}|${ANDROID_VER}|${BUILD_BAKASU}|${PUBLISH_RELEASE}"
    QUEUE+=("$JOB_ENTRY")
    QUEUE_DESC+=("[${ROM_TAG}] Modo: ${BUILD_TARGET} | BakaSU: ${BUILD_BAKASU} | Sync: ${REPO_SYNC} | Clean: ${CLEAN_MODE} | SELinux: ${selinux_opc} | Release: ${PUBLISH_RELEASE}")

    echo ""
    echo -e "${GREEN}>> Trabajo agregado a la cola con éxito.${NC}"
    echo ""
    read -p "¿Deseas concatenar otra compilación a la cola? (s/N): " add_more
    case $add_more in
        [sS][iI]|[sS]) ;;
        *) break ;;
    esac
done

if [ ${#QUEUE[@]} -eq 0 ]; then
    echo "No hay trabajos en la cola. Saliendo..."
    exit 0
fi

# -------------------------------------------------------------------------
# Plan summary and confirmation
# -------------------------------------------------------------------------
echo ""
echo -e "${CYAN}====================================================${NC}"
echo -e "${CYAN}     RESUMEN DEL PLAN DE COMPILACIÓN NOCTURNA       ${NC}"
echo -e "${CYAN}====================================================${NC}"
idx=1
for desc in "${QUEUE_DESC[@]}"; do
    echo -e "${YELLOW}$idx)${NC} $desc"
    ((idx++))
done
echo ""
echo -e "${GREEN}Dispositivos objetivo: ${DEVICES[*]}${NC}"
echo -e "${GREEN}Ninja: -j${NINJA_JOBS}${NINJA_ARGS:+ ${NINJA_ARGS}}${NC}"
echo -e "${GREEN}Carpeta de salida: ${OUTPUT_DIR}/<ROM_TAG>-${DATE_STR}/${NC}"
echo -e "${GREEN}Se ejecutarán ${#QUEUE[@]} tareas en serie sin pausas.${NC}"
read -p "Presiona ENTER para comenzar el lote nocturno (o Ctrl+C para abortar)..."

# -------------------------------------------------------------------------
# Sequential queue execution
# -------------------------------------------------------------------------
job_num=1
for job in "${QUEUE[@]}"; do
    IFS='|' read -r REPO_DIR DOCKER_IMAGE ROM_PREFIX ROM_TAG ZIP_PREFIX SIGN_MODE BUILD_TARGET CLEAN_MODE selinux_opc REPO_SYNC ANDROID_VER BUILD_BAKASU PUBLISH_RELEASE <<< "$job"

    JOB_OUTPUT_DIR="${OUTPUT_DIR}/${ROM_TAG}-${DATE_STR}"
    KERNEL_DIR="${REPO_DIR}/${KERNEL_REL_DIR}"
    CONFIGS_DIR="${KERNEL_DIR}/arch/arm64/configs"

    echo ""
    echo -e "${CYAN}####################################################${NC}"
    echo -e "${CYAN}  EJECUTANDO TAREA $job_num de ${#QUEUE[@]}: $ROM_TAG ($BUILD_TARGET)${NC}"
    echo -e "${CYAN}####################################################${NC}"

    # 1. Optional repo sync with Samsung directory cleanup
    if [ "$REPO_SYNC" == "yes" ]; then
        echo -e "${CYAN}>> Eliminando carpetas Samsung antes de repo sync en $REPO_DIR...${NC}"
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

    # 2. Ensure kernel git submodules (KernelSU/BakaSU) are initialized
    if [ -f "$KERNEL_DIR/.gitmodules" ] && [ ! -f "$KERNEL_DIR/KernelSU/kernel/Kconfig" ]; then
        echo -e "${CYAN}>> Inicializando submódulos del kernel (KernelSU/BakaSU)...${NC}"
        (cd "$KERNEL_DIR" && git submodule update --init --recursive)
    fi

    # 3. Validate build scripts and AnyKernel3 prerequisites
    if [ ! -x "$DOCKER_STEPS_SCRIPT" ]; then
        echo -e "${RED}Error: No se encontró el script ejecutable $DOCKER_STEPS_SCRIPT.${NC}"
        exit 1
    fi

    if [ "$BUILD_TARGET" == "ksu_anykernel" ] || [ "$BUILD_BAKASU" == "yes" ]; then
        if [ ! -d "$AK3_BASE" ]; then
            echo -e "${RED}Error: No se encontró AnyKernel3 en $AK3_BASE.${NC}"
            exit 1
        fi
        if [ ! -x "$AK3_PACKER" ]; then
            echo -e "${RED}Error: No se encontró el script ejecutable $AK3_PACKER.${NC}"
            exit 1
        fi
    fi

    if [ "$PUBLISH_RELEASE" == "yes" ] && [ ! -x "$RELEASE_PUBLISHER" ]; then
        echo -e "${RED}Error: No se encontró el script ejecutable $RELEASE_PUBLISHER.${NC}"
        exit 1
    fi

    # 4. Configure defconfigs (clean for official ROM, enabled for standalone BakaSU)
    if [ "$BUILD_TARGET" == "ksu_anykernel" ]; then
        echo -e "${CYAN}>> Activando BakaSU (CONFIG_KSU) y OverlayFS en defconfigs...${NC}"
        set_ksu_defconfigs "on" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"
    else
        echo -e "${CYAN}>> Asegurando defconfigs limpios (sin CONFIG_KSU) para la ROM...${NC}"
        set_ksu_defconfigs "off" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"
    fi

    set_selinux_defconfigs "$selinux_opc" "$ANDROID_VER" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"

    # 5. Primary Docker build pass
    echo -e "${GREEN}>> Lanzando compilación en contenedor para $ROM_TAG...${NC}"
    if ! run_docker_build "builder_${ROM_TAG}" "$REPO_DIR" "$DOCKER_IMAGE" "$JOB_OUTPUT_DIR" \
        "$ROM_PREFIX" "$ZIP_PREFIX" "$SIGN_MODE" "$BUILD_TARGET" "$CLEAN_MODE"; then
        if [ "$BUILD_TARGET" == "ksu_anykernel" ]; then
            echo -e "${YELLOW}>> Revirtiendo CONFIG_KSU en defconfigs tras fallo...${NC}"
            set_ksu_defconfigs "off" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"
        fi
        exit 1
    fi

    if [ "$BUILD_TARGET" == "ksu_anykernel" ]; then
        echo -e "${CYAN}>> Revirtiendo CONFIG_KSU en defconfigs...${NC}"
        set_ksu_defconfigs "off" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"
    fi

    # 6. Optional second pass: standalone BakaSU kernel after ROM build
    if [ "$BUILD_BAKASU" == "yes" ]; then
        echo ""
        echo -e "${CYAN}>> Iniciando compilación de Kernel con BakaSU para $ROM_TAG...${NC}"
        set_ksu_defconfigs "on" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"

        if ! run_docker_build "builder_${ROM_TAG}_bakasu" "$REPO_DIR" "$DOCKER_IMAGE" "$JOB_OUTPUT_DIR" \
            "$ROM_PREFIX" "$ZIP_PREFIX" "$SIGN_MODE" "ksu_anykernel" "$CLEAN_MODE"; then
            echo -e "${YELLOW}>> Revirtiendo CONFIG_KSU en defconfigs tras fallo...${NC}"
            set_ksu_defconfigs "off" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"
            exit 1
        fi

        echo -e "${CYAN}>> Revirtiendo CONFIG_KSU en defconfigs para mantener el repo limpio...${NC}"
        set_ksu_defconfigs "off" "$CONFIGS_DIR" "${TARGET_DEFCONFIGS[@]}"
    fi

    # 7. Package AnyKernel3 zips for BakaSU
    if [ "$BUILD_TARGET" == "ksu_anykernel" ] || [ "$BUILD_BAKASU" == "yes" ]; then
        echo -e "${CYAN}>> Generando paquetes AnyKernel3 con BakaSU para $ROM_TAG ($ANDROID_VER)...${NC}"
        for DEVICE in "${DEVICES[@]}"; do
            [ ! -d "$REPO_DIR/device/samsung/$DEVICE" ] && continue
            OUT_DIR="$REPO_DIR/out/target/product/$DEVICE"
            KERNEL_BIN="$OUT_DIR/kernel"
            DT_IMG="$OUT_DIR/dt.img"

            if [ ! -f "$KERNEL_BIN" ] || [ ! -f "$DT_IMG" ]; then
                echo -e "${RED}Error: Faltan artefactos para $DEVICE en $OUT_DIR. Saltando zip.${NC}"
                continue
            fi

            "$AK3_PACKER" \
                --device "$DEVICE" \
                --android-ver "$ANDROID_VER" \
                --kernel "$KERNEL_BIN" \
                --dt "$DT_IMG" \
                --output-dir "$JOB_OUTPUT_DIR" \
                --ak3-base "$AK3_BASE" \
                --date "$DATE_STR"
        done
    fi

    # 8. Optional GitHub Release publishing
    if [ "$PUBLISH_RELEASE" == "yes" ]; then
        case "$selinux_opc" in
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

    echo -e "${GREEN}>> Tarea #$job_num completada. Artefactos en: $JOB_OUTPUT_DIR${NC}"
    ((job_num++))
done

echo ""
echo -e "${GREEN}====================================================${NC}"
echo -e "${GREEN}  ¡Todas las compilaciones han finalizado con éxito!${NC}"
echo -e "${GREEN}====================================================${NC}"
