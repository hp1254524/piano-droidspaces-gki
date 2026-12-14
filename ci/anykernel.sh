properties() { '
kernel.string=piano GKI 6.6.118 | Droidspaces 7.2.0 | SukiSU | NTSYNC | Gunyah
do.devicecheck=1
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=1
device.name1=piano
'; }

BLOCK=boot
IS_SLOT_DEVICE=1
RAMDISK_COMPRESSION=auto
PATCH_VBMETA_FLAG=0

. tools/ak3-core.sh

[ "$(getprop ro.vendor.build.version.incremental)" = 'OS4.0.6.0.XPYCN' ] ||
  abort 'This build requires the piano OS4.0.6.0.XPYCNXM vendor image.'

split_boot
flash_boot
