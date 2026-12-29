#!/bin/bash
# Applies the rothko patches to an OrangeFox fox_16.0 source tree. Safe to run more than once:
# a patch that is already applied is skipped, one that does not apply stops the build.
# Usage: bash device/xiaomi/rothko/patches/apply.sh [source tree, default: current directory]

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
top=$(cd "${1:-.}" && pwd) || exit 1

# build_make/0001 compresses the vendor ramdisk with this exact binary
if [ ! -x /usr/bin/zstd ]; then
	echo "apply.sh: /usr/bin/zstd not found (install zstd); build_make/0001 needs it" >&2
	exit 1
fi

status=0
for patch in "$here"/*/*.patch; do
	dir=$(basename "$(dirname "$patch")")
	case "$dir" in
		bootable_recovery) project=bootable/recovery ;;
		build_make) project=build/make ;;
		system_core) project=system/core ;;
		system_vold) project=system/vold ;;
		vendor_recovery) project=vendor/recovery ;;
		*) echo "apply.sh: no project known for $dir" >&2; exit 1 ;;
	esac
	name="$dir/$(basename "$patch")"
	if [ ! -d "$top/$project" ]; then
		echo "apply.sh: $top/$project is missing ($name)" >&2
		status=1
	elif git -C "$top/$project" apply --reverse --check "$patch" 2>/dev/null; then
		echo "already applied: $name"
	elif git -C "$top/$project" apply --check "$patch"; then
		git -C "$top/$project" apply "$patch" && echo "applied: $name" || status=1
	else
		echo "apply.sh: $name does not apply to $project" >&2
		status=1
	fi
done
exit $status
