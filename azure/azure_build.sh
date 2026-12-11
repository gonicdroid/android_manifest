#!/usr/bin/env bash
set -euo pipefail

BRANCH="${1:?Uso: $0 <rama> (ej: lineage-19.1)}"

LOCATION="${LOCATION:-newzealandnorth}"
VM_SIZE="${VM_SIZE:-Standard_E4as_v4}"
DOCKER_IMAGE="ghcr.io/gonicdroid/android-builder:latest"
TOOLS_REPO="https://github.com/gonicdroid/android_manifest.git"
LOCAL_KEYS_DIR="$HOME/.android-certs"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${SCRIPT_DIR}/../.env"

if [ -f "$ENV_FILE" ]; then
  set -a
  source "$ENV_FILE"
  set +a
fi

GH_TOKEN_VALUE="${GH_TOKEN:?Exportá GH_TOKEN antes de correr o definilo en .env}"

if [ ! -d "$LOCAL_KEYS_DIR" ]; then
  echo "Error: No existe $LOCAL_KEYS_DIR" >&2
  exit 1
fi

TS=$(date +%Y%m%d-%H%M)
RG_NAME="rg-build-${BRANCH//./-}-${TS}"
VM_NAME="vm-aosp-${TS}"
ADMIN_USER="builder"
BUILD_LAUNCHED=0

cleanup_on_failure() {
  local exit_code=$?
  if [ "$BUILD_LAUNCHED" -eq 0 ] && [ -n "${RG_NAME:-}" ]; then
    echo ""
    echo "==> [TRAP] Fallo detectado (código $exit_code) antes de lanzar el build. Eliminando RG: $RG_NAME..." >&2
    az group delete --name "$RG_NAME" --yes --no-wait 2>/dev/null || true
  fi
}

echo "==> Creando Resource Group: $RG_NAME en $LOCATION"
az group create --name "$RG_NAME" --location "$LOCATION" --output none
trap cleanup_on_failure EXIT

echo "==> Creando VM $VM_SIZE + Disco OS 64GB (P6 gratis) + Disco Datos 512GB (P20)..."
VM_IP=$(az vm create \
  --resource-group "$RG_NAME" \
  --name "$VM_NAME" \
  --location "$LOCATION" \
  --image Ubuntu2404 \
  --size "$VM_SIZE" \
  --admin-username "$ADMIN_USER" \
  --generate-ssh-keys \
  --os-disk-size-gb 64 \
  --storage-sku Premium_LRS \
  --data-disk-sizes-gb 512 \
  --assign-identity \
  --scope "/subscriptions/$(az account show --query id -o tsv)/resourceGroups/$RG_NAME" \
  --role Contributor \
  --query publicIpAddress -o tsv)

echo "==> VM lista en IP: $VM_IP. Esperando SSH..."
until ssh -o StrictHostKeyChecking=no -o ConnectTimeout=5 "$ADMIN_USER@$VM_IP" "true" 2>/dev/null; do
  sleep 5
done

echo "==> Subiendo claves privadas a RAM (/dev/shm/keys) y runner..."
ssh -o StrictHostKeyChecking=no "$ADMIN_USER@$VM_IP" "mkdir -p /dev/shm/keys"
scp -o StrictHostKeyChecking=no -r "$LOCAL_KEYS_DIR/"* "$ADMIN_USER@$VM_IP:/dev/shm/keys/"
scp -o StrictHostKeyChecking=no "${SCRIPT_DIR}/remote_runner.sh" "$ADMIN_USER@$VM_IP:~/remote_runner.sh"

ssh -o StrictHostKeyChecking=no "$ADMIN_USER@$VM_IP" \
  "umask 077 && printf 'GH_TOKEN=%s\n' '$GH_TOKEN_VALUE' > /dev/shm/env.list && chmod +x ~/remote_runner.sh"

echo "==> Lanzando compilación en sesión tmux desatendida..."
ssh -o StrictHostKeyChecking=no "$ADMIN_USER@$VM_IP" \
  "tmux new-session -d -s build \"~/remote_runner.sh '$RG_NAME' '$BRANCH' '$DOCKER_IMAGE' '$TOOLS_REPO' 2>&1 | tee ~/build.log\""

BUILD_LAUNCHED=1
trap - EXIT

echo ""
echo "========================================================"
echo " Build en curso en $VM_IP (RG: $RG_NAME)"
echo " Ver progreso en vivo:"
echo "   ssh $ADMIN_USER@$VM_IP -t 'tmux attach -t build'"
echo "========================================================"