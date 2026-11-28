# android_manifest

Local manifests for Samsung Exynos 7870 devices (`j7xelte`, `j7velte`).

## Branches

- `lineage-17.1`
- `lineage-18.1`
- `lineage-19.1`

## Usage

1. Initialize the LineageOS repository for the desired branch (replace `<branch>` with `lineage-17.1`, `lineage-18.1`, or `lineage-19.1`):

```bash
repo init -u https://github.com/LineageOS/android.git -b <branch>
```

2. Clone this repository into `.repo/local_manifests`:

```bash
git clone https://github.com/gonicdroid/android_manifest.git -b <branch> .repo/local_manifests
```

Alternatively, download the manifest file directly:

```bash
mkdir -p .repo/local_manifests
curl -o .repo/local_manifests/exy7870.xml https://raw.githubusercontent.com/gonicdroid/android_manifest/<branch>/exy7870.xml
```

3. Sync the sources:

```bash
repo sync -c -j$(nproc) --force-sync --no-clone-bundle --no-tags
```
