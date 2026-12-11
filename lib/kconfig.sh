#!/bin/bash
# Kernel defconfig helper functions (KSU/BakaSU and SELinux)

# Set a Kconfig option to 'y' or '# CONFIG_... is not set'
update_kconfig() {
    local key="$1"
    local val="$2"
    local file="$3"

    if [ "$val" == "y" ]; then
        if grep -q -E "^#?[[:space:]]*${key}(=|[[:space:]])" "$file"; then
            sed -i -E "s/^#?[[:space:]]*${key}(=.*|[[:space:]]+is not set.*)/${key}=y/" "$file"
        else
            echo "${key}=y" >> "$file"
        fi
    else
        if grep -q -E "^#?[[:space:]]*${key}(=|[[:space:]])" "$file"; then
            sed -i -E "s/^#?[[:space:]]*${key}(=.*|[[:space:]]+is not set.*)/# ${key} is not set/" "$file"
        else
            echo "# ${key} is not set" >> "$file"
        fi
    fi
}

# Toggle BakaSU / KernelSU flags across target defconfigs
set_ksu_defconfigs() {
    local mode="$1" # "on" or "off"
    local configs_dir="$2"
    shift 2
    local defconfigs=("$@")

    for defconf in "${defconfigs[@]}"; do
        local file_path="$configs_dir/$defconf"
        [ ! -f "$file_path" ] && continue
        if [ "$mode" == "on" ]; then
            update_kconfig "CONFIG_KSU" "y" "$file_path"
            update_kconfig "CONFIG_KSU_MANUAL_HOOK" "y" "$file_path"
            update_kconfig "CONFIG_OVERLAY_FS" "y" "$file_path"
        else
            update_kconfig "CONFIG_KSU" "not_set" "$file_path"
            update_kconfig "CONFIG_KSU_MANUAL_HOOK" "not_set" "$file_path"
        fi
    done
}

# Configure SELinux mode in defconfigs (Android 13+ requires SELINUX_DEVELOP=y when enforcing)
set_selinux_defconfigs() {
    local selinux_mode="$1" # 1=enforcing, 2=permissive, 3=keep
    local android_ver="$2"  # e.g. A13, A12, A11, A10
    local configs_dir="$3"
    shift 3
    local defconfigs=("$@")

    [ "$selinux_mode" == "3" ] && return 0

    for defconf in "${defconfigs[@]}"; do
        local file_path="$configs_dir/$defconf"
        [ ! -f "$file_path" ] && continue
        case "$selinux_mode" in
            1)
                if [ "${android_ver#A}" -ge 13 ] 2>/dev/null; then
                    update_kconfig "CONFIG_SECURITY_SELINUX_DEVELOP" "y" "$file_path"
                    update_kconfig "CONFIG_SECURITY_SELINUX_ALWAYS_ENFORCE" "not_set" "$file_path"
                else
                    update_kconfig "CONFIG_SECURITY_SELINUX_DEVELOP" "not_set" "$file_path"
                    update_kconfig "CONFIG_SECURITY_SELINUX_ALWAYS_ENFORCE" "y" "$file_path"
                fi
                update_kconfig "CONFIG_SECURITY_SELINUX_NEVER_ENFORCE" "not_set" "$file_path"
                ;;
            2)
                update_kconfig "CONFIG_SECURITY_SELINUX_DEVELOP" "y" "$file_path"
                update_kconfig "CONFIG_SECURITY_SELINUX_ALWAYS_ENFORCE" "not_set" "$file_path"
                update_kconfig "CONFIG_SECURITY_SELINUX_NEVER_ENFORCE" "y" "$file_path"
                ;;
        esac
    done
}
