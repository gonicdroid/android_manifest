# {{ROM_TAG}} ({{ANDROID_VER}}) — Exynos 7870 (`{{DATE_STR}}`)

Builds for Samsung Galaxy Exynos 7870 (`{{DEVICES}}`).

- **Build Date:** `{{DATE_STR}}`
- **Sign:** Signed.
- **Android Version:** `{{ANDROID_VER}}`
- **Kernel SELinux:** `{{SELINUX_MODE}}`
- **Root / KernelSU:** Official ROM zips are clean (no root pre-installed). Flash the matching `Klaxo_BakaSU_*` AnyKernel3 zip separately if you want BakaSU. Or just use latest Magisk.
- **Recovery (REQUIRED):** [TWRP 3.7.1_12 - 26122026](https://github.com/Exynos7870-Revived-Beta/Releases/releases/tag/twrp-3.7.1-12.0-20261226)

## Downloads

{{ARTIFACTS_TABLE}}

## SHA-256 Checksums

```text
{{SHA256_BLOCK}}
```

## Flashing Notes
- **Pre-requisites:** Latest stock firmware recommended.
- **GApps (optional):** [BiTGApps](https://bitgapps.io/) (Core > ARM > matching Android version).
- **Root (optional):** `Klaxo_BakaSU_*` + `BakaSU_*.apk`, or latest [Magisk](https://github.com/topjohnwu/Magisk/releases).

1. Boot into recovery and back up **EFS & Modem** (recommended).
2. *(First time / if not repartitioned)* Flash `{{REPART_ZIP}}` (recovery will auto-reboot).
3. Format Data (`yes`), then wipe **System, Cache, Dalvik, Vendor, Data, and Internal Storage**.
4. Flash the ROM zip for your device (`j7xelte`, `j7velte`, `on7xelte`, or `on7xreflte`).
5. *(Optional)* Flash `Klaxo_BakaSU_<device>_{{ANDROID_VER}}_{{DATE_STR}}.zip` (and install `BakaSU_*.apk` after boot) or Magisk for root.
6. *(Optional)* Flash GApps.
7. Reboot and wait ~2m.

