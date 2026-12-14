#!/usr/bin/env bash
set -euo pipefail

project=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
source_sha=a6a16c2570b259f917ddc3bbfadef7c64ee7e22c
clang_sha=62dc563017359bca29c4a08f5f27d8ecae763462
droidspaces_sha=cdadb9eb5d0f86aacffff60776333e6f6b73a30a
sukisu_sha=4af427006d570ab563d886fbe842a8ddeb1e890d
ak3_sha=41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1
ntsync_sha=38fec10eb60d687e30c8c6b5420d86e8149f7557
release=6.6.118-android15-8-ga6a16c2570b25-ds720-sukisu-ntsync-ext-4k
dist="$project/dist"
cd "$work"
mkdir -p common clang out ak3 "$dist"

git -C common init -q
git -C common -c http.version=HTTP/1.1 fetch --depth 1 https://android.googlesource.com/kernel/common "$source_sha"
git -C common checkout --detach -q FETCH_HEAD
test "$(git -C common rev-parse HEAD)" = "$source_sha"

patch_name=001.GKI-below-6.12-fix_sysvipc_kabi_6_7_8.patch
curl --fail --silent --show-error --location --retry 3 \
  "https://raw.githubusercontent.com/ravindu644/Droidspaces-OSS/$droidspaces_sha/Documentation/resources/kernel-patches/GKI/below-kernel-6.12/$patch_name" \
  -o "$patch_name"
# ACK added the CONFIG_RV block immediately after the reserved fields.
git -C common apply -C1 --check "$work/$patch_name"
git -C common apply -C1 "$work/$patch_name"

# The built-in driver can use the ACK hrtimer interface directly.
ntsync_source="https://raw.githubusercontent.com/torvalds/linux/$ntsync_sha"
for path in drivers/misc/ntsync.c include/uapi/linux/ntsync.h; do
  curl --fail --silent --show-error --location --retry 3 "$ntsync_source/$path" -o "common/$path"
done
curl --fail --silent --show-error --location --retry 3 "$ntsync_source/drivers/misc/Kconfig" \
  | awk '/^config NTSYNC$/ { found=1; print; next } found && /^[^[:space:]]/ { found=0 } found { print }' \
  > common/drivers/misc/ntsync.Kconfig
grep -qx 'config NTSYNC' common/drivers/misc/ntsync.Kconfig
sed -i '/^endmenu/i source "drivers/misc/ntsync.Kconfig"' common/drivers/misc/Kconfig
printf '\nobj-$(CONFIG_NTSYNC) += ntsync.o\n' >> common/drivers/misc/Makefile

git -C clang init -q
git -C clang remote add origin https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86
git -C clang -c http.version=HTTP/1.1 fetch --depth 1 --filter=blob:none origin "$clang_sha"
git -C clang sparse-checkout set --cone clang-r510928
git -C clang -c http.version=HTTP/1.1 checkout --detach -q FETCH_HEAD
test "$(git -C clang rev-parse HEAD)" = "$clang_sha"
export PATH="$work/clang/clang-r510928/bin:$PATH"
clang --version | tee clang-version.txt
grep -Fq 'Android (11368308,' clang-version.txt

# SukiSU-Nova (KernelSU fork). Pinned commit keeps the build reproducible;
# bump it deliberately when you want a newer SukiSU kernel driver.
git clone --filter=blob:none --no-checkout https://github.com/hp1254524/SukiSU-src-35192.git common/SukiSU
git -C common/SukiSU fetch --depth 1 origin "$sukisu_sha"
git -C common/SukiSU checkout --detach -q "$sukisu_sha"
test "$(git -C common/SukiSU rev-parse HEAD)" = "$sukisu_sha"
test -f common/SukiSU/kernel/Kbuild && test -f common/SukiSU/kernel/Kconfig
ln -s ../SukiSU/kernel common/drivers/kernelsu
printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> common/drivers/Makefile
sed -i '/^endmenu/i source "drivers/kernelsu/Kconfig"' common/drivers/Kconfig

cp "$project/ci/piano.config" out/.config
cp "$project/ci/piano-stock-module-signing.pem" out/
required=(
  SYSVIPC POSIX_MQUEUE IPC_NS PID_NS DEVTMPFS NETFILTER_XT_MATCH_ADDRTYPE USER_NS
  IP6_NF_NAT IP6_NF_TARGET_MASQUERADE MACVLAN IP_NF_TARGET_REJECT IP6_NF_TARGET_REJECT
  NETFILTER_XT_TARGET_LOG NETFILTER_XT_MATCH_RECENT IP_SET IP_SET_HASH_IP IP_SET_HASH_NET
  NETFILTER_XT_SET TMPFS_POSIX_ACL TMPFS_XATTR NTSYNC KSU
  CHECKPOINT_RESTORE
  SQUASHFS SQUASHFS_ZLIB SQUASHFS_LZ4 SQUASHFS_XZ SQUASHFS_ZSTD
  GUNYAH GUNYAH_PLATFORM_HOOKS GUNYAH_IRQFD GUNYAH_IOEVENTFD VHOST_VSOCK
  VIRTIO_MMIO VIRTIO_INPUT VIRTIO_FS
  TCP_CONG_BBR NET_SCH_FQ NET_SCH_FQ_CODEL IOSCHED_BFQ MQ_IOSCHED_KYBER
  LRU_GEN LRU_GEN_ENABLED TRANSPARENT_HUGEPAGE UCLAMP_TASK CRYPTO_LZ4 CRYPTO_ZSTD LTO_CLANG_THIN
  MODVERSIONS MODULE_SIG_PROTECT TRIM_UNUSED_KSYMS ARM64_4K_PAGES
)
for option in "${required[@]}"; do
  common/scripts/config --file out/.config -e "$option"
done
# SukiSU: manual su mode on, KPM off (KPM needs KALLSYMS_ALL and adds risk)
common/scripts/config --file out/.config -e KSU_MANUAL_SU -d KPM
# Keep the official system_dlkm modules trusted by the replacement kernel.
common/scripts/config --file out/.config --set-str LOCALVERSION "${release#6.6.118}" \
  -d LOCALVERSION_AUTO --set-str SYSTEM_TRUSTED_KEYS piano-stock-module-signing.pem

# Match the upstream aarch64 KMI whitelist used by the running kernel.
mapfile -t kmi_lists < <(sed -n '/name = "aarch64_additional_kmi_symbol_lists"/,/visibility =/s/.*"\(android\/abi_gki_aarch64_[a-z0-9_]*\)".*/common\/\1/p' common/BUILD.bazel)
test "${#kmi_lists[@]}" -gt 20
awk '/^[[:space:]]*[[:alnum:]_]+[[:space:]]*$/ {print $1}' \
  common/android/abi_gki_aarch64 "${kmi_lists[@]}" | LC_ALL=C sort -u > out/abi_symbollist.raw
grep -qx module_layout out/abi_symbollist.raw
while read -r symbol _; do
  grep -Fxq "$symbol" out/abi_symbollist.raw || { echo "Missing KMI allowlist symbol: $symbol" >&2; exit 1; }
done < "$project/ci/piano-required-exports.tsv"

make_kernel=(make -C common "O=$work/out" ARCH=arm64 LLVM=1 LOCALVERSION=)
"${make_kernel[@]}" olddefconfig
for option in "${required[@]}"; do
  grep -qx "CONFIG_$option=y" out/.config || { echo "Missing CONFIG_$option=y" >&2; exit 1; }
done
grep -qx '# CONFIG_CFS_BANDWIDTH is not set' out/.config
grep -qx '# CONFIG_CGROUP_PIDS is not set' out/.config
grep -qx 'CONFIG_SYSTEM_TRUSTED_KEYS="piano-stock-module-signing.pem"' out/.config
"${make_kernel[@]}" -j"$(nproc)" Image modules | tee build.log
grep -iE -- '-- (KernelSU|SukiSU) version: [0-9]+' build.log | tee sukisu-version.txt
test "$(cat out/include/config/kernel.release)" = "$release"
test -s out/Module.symvers
awk '
  NR == FNR { expected[$1] = $2; next }
  $3 == "vmlinux" && $2 in expected && $1 == expected[$2] { delete expected[$2] }
  END {
    for (symbol in expected) print "Missing or incompatible vmlinux export: " symbol > "/dev/stderr"
    if (length(expected)) exit 1
  }
' "$project/ci/piano-required-exports.tsv" out/Module.symvers

curl --fail --silent --show-error --location --retry 3 \
  "https://codeload.github.com/osm0sis/AnyKernel3/tar.gz/$ak3_sha" | tar -xz --strip-components=1 -C ak3
cp out/arch/arm64/boot/Image ak3/
cp "$project/ci/anykernel.sh" ak3/
python3 - "$release" <<'PY'
import pathlib
import sys

image = pathlib.Path('ak3/Image').read_bytes()
assert image[56:60] == b'ARM\x64', 'Invalid ARM64 Image header'
assert f'Linux version {sys.argv[1]} '.encode() in image, 'Wrong kernel release'
assert len(image) < 96 * 1024 * 1024 - 8192, 'Image exceeds piano boot partition'
PY

zip_name="piano-OS4.0.6.0-Droidspaces7.2.0-SukiSU-NTSYNC-EXT-AK3.zip"
(cd ak3 && zip -qr "$dist/$zip_name" Image anykernel.sh META-INF tools LICENSE && zip -T "$dist/$zip_name")
cp out/Module.symvers "$dist/"
cp out/.config "$dist/kernel.config"
cp clang-version.txt "$dist/"
(cd "$dist" && sha256sum "$zip_name" > "$zip_name.sha256")
