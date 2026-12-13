#!/usr/bin/env bash
set -euo pipefail
export LANG=C.UTF-8 LC_ALL=C.UTF-8
RG_NAME="$1"
BRANCH="$2"
DOCKER_IMAGE="$3"
TOOLS_REPO="$4"

# --- KILL-SWITCH: se ejecuta SIEMPRE al salir (éxito, error o timeout) ---
cleanup_and_destroy() {
  local exit_code=$?
  echo "[KILL-SWITCH] Finalizando con código $exit_code. Eliminando Resource Group: $RG_NAME"
  rm -rf /dev/shm/keys /dev/shm/env.list
  az login --identity --output none || true
  if [ "$exit_code" -ne 0 ] && [ -f "$HOME/build.log" ]; then
  tail -n 2500 "$HOME/build.log" > /tmp/build-error.log
  GH_TOKEN=$(cut -d= -f2- /dev/shm/env.list) gh release create "failed-${BRANCH}-$(date +%Y%m%d-%H%M)" \
    /tmp/build-error.log \
    --repo gonicdroid/android_manifest \
    --draft \
    --title "Build Failed: ${BRANCH} (exit ${exit_code})" \
    --notes "Fallo automático (código ${exit_code}). Últimas 2500 líneas adjuntas." || true
fi
  az group delete --name "$RG_NAME" --yes --no-wait || true
}
trap cleanup_and_destroy EXIT

# Cargar GH_TOKEN desde RAM
set -a
source /dev/shm/env.list
set +a

echo "[1/6] Instalando Docker, zip, gh CLI y Azure CLI..."
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y -qq docker.io curl git git-lfs ca-certificates zip python3 tmux

# Permitir usar docker sin sudo en esta VM efímera
sudo chmod 666 /var/run/docker.sock

# Instalar GitHub CLI (gh)
curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | sudo dd of=/usr/share/keyrings/githubcli-archive-keyring.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null
sudo apt-get update -qq && sudo apt-get install -y -qq gh

# Instalar Azure CLI (necesario para el kill-switch)
curl -sL https://aka.ms/InstallAzureCLIDeb | sudo bash >/dev/null

echo "[2/6] Formateando disco de 512 GB en /workspace (ext4 sin journal)..."
DATA_DISK=$(readlink -f /dev/disk/azure/scsi1/lun0)
sudo mkfs.ext4 -F -O ^has_journal "$DATA_DISK"
sudo mkdir -p /workspace
sudo mount -o noatime,nodiratime,discard "$DATA_DISK" /workspace
sudo chown -R "$USER:$USER" /workspace

echo "[3/6] Clonando android-tools (rama build-tools) desde $TOOLS_REPO..."
git clone --depth=1 -b build-tools "$TOOLS_REPO" /workspace/tools
chmod +x /workspace/tools/*.sh /workspace/tools/docker/*.sh

echo "[4/6] Bajando imagen Docker: $DOCKER_IMAGE..."
docker pull "$DOCKER_IMAGE"

echo "[5/6] Sincronizando árbol ($BRANCH) con depth=1..."
git config --global user.name "gonicdroid"
git config --global user.email "gonicdroid@users.noreply.github.com"
git config --global color.ui false
mkdir -p /workspace/src/.repo/local_manifests
cd /workspace/src

curl -fsSL https://storage.googleapis.com/git-repo-downloads/repo -o /workspace/repo
chmod +x /workspace/repo

/workspace/repo init -u https://github.com/LineageOS/android.git -b "$BRANCH" --depth=1 --git-lfs
git clone --depth=1 -b "$BRANCH" https://github.com/gonicdroid/android_manifest.git /workspace/manifest_tmp
cp /workspace/manifest_tmp/*.xml /workspace/src/.repo/local_manifests/
rm -rf /workspace/manifest_tmp

/workspace/repo sync -c -j8 --force-sync --no-clone-bundle --no-tags

echo "[6/6] Ejecutando build_ci.sh (timeout 18h)..."
timeout 18h env OUTPUT_DIR=/workspace/output \
  /workspace/tools/build_ci.sh \
    --branch "$BRANCH" \
    --repo-dir /workspace/src \
    --certs-dir /dev/shm/keys \
    --image "$DOCKER_IMAGE"

echo "[OK] Build y release completados."
