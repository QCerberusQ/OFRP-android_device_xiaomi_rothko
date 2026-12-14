# OrangeFox Recovery device tree for Xiaomi 14T Pro (rothko)

- Source: OrangeFox `fox_16.0`
- Recovery lives in `vendor_boot` (header v4, A/B, Virtual A/B); the image is 64 MiB like the partition.
- `vendor_boot` has two ramdisk fragments, as on stock: the platform fragment holds what normal Android
  boots with (first-stage modules from `prebuilt/modules`, `rootdir/etc/fstab.*`, first-stage binaries),
  the `recovery` fragment holds OrangeFox.
- The modules in `prebuilt/modules` are the stock `vendor_boot` modules of the android14-11 KMI
  (kernel 6.1.157). HyperOS builds on the same KMI use the same symbol CRCs (checked for 301 against
  302/304), so one image is expected to work across them. A ROM with another KMI needs new modules.
  Exception: `system_heap.ko` is the HyperOS OS4.0.1.0 EEA build (6.1.162). OS4's `vendor_dlkm`
  `mtk_sec_heap.ko` needs its extra `is_sec_heap_dmabuf` export; without it the Mali GPU driver does
  not load and the system hangs at the boot logo.

## Build

The host needs `/usr/bin/zstd` (both fragments are zstd-compressed, see `patches/build_make`).

```sh
git clone https://gitlab.com/OrangeFox/sync.git
cd sync && ./orangefox_sync.sh --branch 16.0 --path ~/fox_16.0
git clone <this tree> ~/fox_16.0/device/xiaomi/rothko
cd ~/fox_16.0
bash device/xiaomi/rothko/patches/apply.sh
export FOX_BUILD_DEVICE=rothko
source build/envsetup.sh
lunch twrp_rothko-bp2a-eng
mka adbd vendorbootimage
```

## Patches

`patches/apply.sh` applies them to the synced source and skips those already applied.

| Patch | Why |
|---|---|
| `bootable_recovery/0001-gui-input-clamp-cursor` | the backup name field crashed the recovery when its text changed behind the cursor |
| `system_vold/0001-weaver-fail-fast-gatekeeper-fallback` | Weaver runs on the eSE, which recovery cannot reach; decryption falls back to Gatekeeper instead of waiting forever |
| `system_core/0001-recovery-permissive-without-cmdline` | recovery turns SELinux permissive itself, so the `vendor_boot` cmdline stays the stock one that Android boots with |
| `build_make/0001-compress-ramdisk-with-zstd` | with lz4 the ramdisks do not fit the 64 MiB `vendor_boot` |

## Install

Back up your own `vendor_boot` first. Then either `fastboot flash vendor_boot_a OrangeFox-*.img`
(and `_b`), or flash the OrangeFox zip from a recovery: it writes the whole image to both slots.

After a ROM install, OrangeFox copies the booted slot's `vendor_boot` (OrangeFox plus the platform
modules) to the updated slot, so it stays installed. Do this only with ROMs on the same KMI; for any
other ROM, turn off the reflash option in the OrangeFox settings before installing it.

## Credits

- [JonesqPacMan](https://github.com/JonesqPacMan/android_device_xiaomi_rothko_twrp): original rothko tree
- cogan17: TWRP/OrangeFox bring-up and the patches above
- OrangeFox Recovery Project, TeamWin Recovery Project

Maintainer: QCerberusQ
