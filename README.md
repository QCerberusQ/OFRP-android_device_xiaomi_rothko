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
  They are only used while the whole OrangeFox image is flashed. Once the zip has patched the ROM's own
  `vendor_boot` (see Install), Android and OrangeFox both run with the ROM's modules.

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
| `vendor_recovery/0001-installer-keep-rom-vendor-boot` | the zip replaces only the recovery ramdisk of the ROM's `vendor_boot` instead of the whole image |
| `bootable_recovery/0002-reflash-keep-rom-vendor-boot` | the reflash after a ROM install does the same with the new ROM's `vendor_boot` |

## Install

Keep a copy of your ROM's stock `vendor_boot` on the PC first. Then:

1. `fastboot flash vendor_boot recovery.img` (active slot only; `recovery.img` is in the zip)
2. boot to recovery and flash the OrangeFox zip. Do not stop after step 1: until the zip is flashed,
   Android would run with this image's modules instead of the ROM's.

`installer/fox_vbpatch.sh` takes the stock `vendor_boot` of the other slot, replaces its `recovery` fragment
with OrangeFox and writes the result to both slots. The ROM's modules, dtb and cmdline stay; the platform
fragment is only recompressed from lz4 to zstd to fit 64 MiB. It stops without writing when the other slot
holds another ROM version or an unknown image. Only when neither slot holds a ROM `vendor_boot` is the whole
image written, as before; flash the stock `vendor_boot` to the other slot and the zip again to change that.

After a ROM install, OrangeFox patches the new ROM's `vendor_boot` in the updated slot the same way.

To go back, flash the stock `vendor_boot` to both slots.

## Credits

- [JonesqPacMan](https://github.com/JonesqPacMan/android_device_xiaomi_rothko_twrp): original rothko tree
- cogan17: TWRP/OrangeFox bring-up and the patches above
- OrangeFox Recovery Project, TeamWin Recovery Project

Maintainer: QCerberusQ
