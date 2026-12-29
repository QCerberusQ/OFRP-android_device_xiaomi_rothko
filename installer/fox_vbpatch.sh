#!/system/bin/sh
# Puts OrangeFox into the ROM's own vendor_boot: only the recovery ramdisk fragment is replaced. The ROM's
# platform fragment (first-stage modules), dtb and cmdline stay; the platform fragment is only recompressed
# from lz4 to zstd, because both fragments do not fit the 64 MiB partition otherwise.
#
# fox_vbpatch.sh install <OrangeFox image> <vendor_boot> <slot> [magiskboot]   patch both slots (OrangeFox zip)
# fox_vbpatch.sh reflash <vendor_boot> <slot> [magiskboot]                     patch the other slot (after a ROM install)
#   <vendor_boot>: partition path without the slot suffix; <slot>: suffix of the booted slot, _a or _b
# exit code: 0 done, 1 stopped, 3 (install) neither slot holds a ROM image, nothing written
#   (not 2: the shell itself returns 2 when it cannot read this script)
#
# The image is taken apart here, not with magiskboot: the magiskboot in OrangeFox differs from the one on the
# build host in options and file names. It only unpacks lz4. No awk, no numbers above 2^31 (toybox, mksh).

# stock ramdisks of up to 55.7 MB are known to load; an old lz4 image with 65 MB bootlooped
MAX_RAMDISK=55500000

say() { echo "$*"; }

stop() {
	say "STOPPED: $*"
	exit 1
}

cleanup() {
	[ -n "$TMP" ] || return
	umount "$TMP/vendor" 2>/dev/null
	rm -rf "$TMP"
}

# u32 <file> <offset>: little-endian number
u32() { od -An -tu4 -j "$2" -N 4 "$1" | tr -d ' \n'; }

# be32 <file> <offset>: big-endian number
be32() {
	set -- $(od -An -tu1 -j "$2" -N 4 "$1")
	echo $(($1 * 16777216 + $2 * 65536 + $3 * 256 + $4))
}

# magic <file> <offset>: 4 bytes in hex
magic() { od -An -tx1 -j "$2" -N 4 "$1" | tr -d ' \n'; }

# bytes <file> <offset> <count>
bytes() { tail -c "+$(($2 + 1))" "$1" 2>/dev/null | head -c "$3"; }

# octal <number>...: one printf escape per byte
octal() { printf '\\%03o' "$@"; }

# put_le / put_be <file> <offset> <number>: overwrite 4 bytes
put_le() {
	printf "$(octal $(($3 % 256)) $(($3 / 256 % 256)) $(($3 / 65536 % 256)) $(($3 / 16777216)))" |
		dd of="$1" bs=1 seek="$2" conv=notrunc 2>/dev/null
}
put_be() {
	printf "$(octal $(($3 / 16777216)) $(($3 / 65536 % 256)) $(($3 / 256 % 256)) $(($3 % 256)))" |
		dd of="$1" bs=1 seek="$2" conv=notrunc 2>/dev/null
}

size_of() { stat -c %s "$1"; }
part_size() { [ -b "$1" ] && blockdev --getsize64 "$1" || size_of "$1"; }
round_up() { echo $((($1 + page - 1) / page * page)); }

# pad <file>: fill with zeros up to the next page
pad() {
	local size=$(size_of "$1")
	local fill=$(($(round_up "$size") - size))
	[ "$fill" = 0 ] || head -c "$fill" /dev/zero >> "$1"
}

# read_image <image>: sets kind (fox = our full image, rom = ROM image, unknown) and the layout variables
read_image() {
	kind=unknown
	[ "$(bytes "$1" 0 8 | tr -d '\0')" = VNDRBOOT ] || return
	[ "$(u32 "$1" 8)" = 4 ] || return
	page=$(u32 "$1" 12)
	[ "$page" = 4096 ] || return
	# two fragments: platform (type 1) first, recovery (type 2) right behind it
	[ "$(u32 "$1" 2116)" = 2 ] || return
	ramdisk_size=$(u32 "$1" 24)
	ramdisk=$(round_up "$(u32 "$1" 2096)")
	dtb_size=$(u32 "$1" 2100)
	dtb=$((ramdisk + $(round_up "$ramdisk_size")))
	table_size=$(u32 "$1" 2112)
	entry=$(u32 "$1" 2120)
	table=$((dtb + $(round_up "$dtb_size")))
	bootconfig_size=$(u32 "$1" 2124)
	bootconfig=$((table + $(round_up "$table_size")))
	end=$((bootconfig + $(round_up "$bootconfig_size")))
	[ "$end" -gt 0 ] && [ "$end" -lt "$(part_size "$1")" ] || return
	platform_size=$(u32 "$1" "$table")
	recovery_size=$(u32 "$1" $((table + entry)))
	[ "$(u32 "$1" $((table + 4)))" = 0 ] && [ "$(u32 "$1" $((table + 8)))" = 1 ] || return
	[ "$(u32 "$1" $((table + entry + 4)))" = "$platform_size" ] && [ "$(u32 "$1" $((table + entry + 8)))" = 2 ] || return
	[ $((platform_size + recovery_size)) = "$ramdisk_size" ] || return
	# the AVB data behind the image names the build it came from
	if has_text "$1" twrp_rothko; then kind=fox; else kind=rom; fi
}

# contains <text>: is the text in the binary data on stdin? NULs become line ends, grep can stop at them
contains() { tr '\0' '\n' | grep -q -F "$1"; }

# has_text <image> <text>: is the text in the AVB data? Needs read_image first
has_text() { tail -c "+$((end + 1))" "$1" 2>/dev/null | contains "$2"; }

# take_fox <image>: save the OrangeFox fragment of this image
take_fox() {
	read_image "$1"
	[ "$kind" != unknown ] || stop "$1 is not an OrangeFox image"
	bytes "$1" $((ramdisk + platform_size)) "$recovery_size" > "$TMP/fox"
	zstd -dcq "$TMP/fox" 2>/dev/null | contains orangefox.vendor_boot.recovery || stop "no OrangeFox in $1"
	zstd -tq "$TMP/fox" 2>/dev/null || stop "the OrangeFox ramdisk in $1 is damaged"
	fox_size=$(size_of "$TMP/fox")
}

# patch_image <ROM image> <new image>
patch_image() {
	local rom="$1" new="$2" raw="$TMP/raw" platform="$TMP/platform" vbmeta_at vbmeta_size size old
	read_image "$rom"
	say "Reading the ROM's vendor_boot ($(basename "$rom"))"
	bytes "$rom" "$ramdisk" "$platform_size" > "$platform"
	case "$(magic "$platform" 0)" in
	02214c18)
		say "Recompressing the ROM's drivers, this can take a minute"
		mv "$platform" "$platform.lz4"
		"$MAGISKBOOT" decompress "$platform.lz4" "$raw" > /dev/null 2>&1 || stop "cannot unpack the ROM's ramdisk"
		zstd -19 -T0 -q -f "$raw" -o "$platform" || stop "cannot compress the ROM's ramdisk"
		;;
	28b52ffd)
		# patched before: already zstd
		zstd -dcq "$platform" > "$raw" || stop "the ROM's ramdisk is damaged"
		;;
	*) stop "unknown compression in the ROM's ramdisk" ;;
	esac
	# complete, and really the part with the first-stage modules?
	tail -c 4096 "$raw" | contains 'TRAILER!!!' || stop "the ROM's ramdisk is incomplete"
	contains lib/modules/modules.load < "$raw" || stop "the ROM's ramdisk has no modules"

	size=$(size_of "$platform")
	[ $((size + fox_size)) -le $MAX_RAMDISK ] || stop "ramdisk too big: $((size + fox_size)) bytes, limit $MAX_RAMDISK"

	# header, ramdisk, dtb, fragment table, bootconfig; everything but the ramdisk as in the ROM
	bytes "$rom" 0 "$ramdisk" > "$new"
	cat "$platform" "$TMP/fox" >> "$new"
	pad "$new"
	bytes "$rom" "$dtb" $((end - dtb)) >> "$new"
	put_le "$new" 24 $((size + fox_size))
	old=$((table - dtb + ramdisk + $(round_up $((size + fox_size)))))
	put_le "$new" "$old" "$size"
	put_le "$new" $((old + entry)) "$fox_size"
	put_le "$new" $((old + entry + 4)) "$size"

	# AVB data (vbmeta behind the image, footer in the last 64 bytes)
	local total=$(part_size "$rom") body=$(size_of "$new")
	if [ "$(magic "$rom" $((total - 64)))" = 41564266 ]; then
		vbmeta_at=$(be32 "$rom" $((total - 40)))
		vbmeta_size=$(be32 "$rom" $((total - 32)))
		bytes "$rom" "$vbmeta_at" "$vbmeta_size" >> "$new"
	fi
	[ "$(size_of "$new")" -le $((total - 64)) ] || stop "the new image does not fit the partition"
	head -c $((total - 64 - $(size_of "$new"))) /dev/zero >> "$new"
	bytes "$rom" $((total - 64)) 64 >> "$new"
	if [ -n "$vbmeta_at" ]; then
		put_be "$new" $((total - 48)) "$body"
		put_be "$new" $((total - 40)) "$body"
	fi

	check_image "$rom" "$new" "$raw" "$total"
	rm -f "$raw" "$platform" "$platform.lz4"
}

# check_image <ROM image> <new image> <raw platform> <partition size>: read the new image back
check_image() {
	local rom_dtb=$dtb rom_dtb_size=$dtb_size
	[ "$(size_of "$2")" = "$4" ] || stop "check failed: size"
	bytes "$1" 28 $((ramdisk - 28)) > "$TMP/rom_header"
	bytes "$2" 28 $((ramdisk - 28)) | cmp -s - "$TMP/rom_header" || stop "check failed: header"
	bytes "$1" "$rom_dtb" "$rom_dtb_size" > "$TMP/rom_dtb"
	read_image "$2"
	[ "$kind" = rom ] || stop "check failed: layout"
	bytes "$2" "$dtb" "$dtb_size" | cmp -s - "$TMP/rom_dtb" || stop "check failed: dtb"
	# through a file: in a pipe an error of zstd would go unnoticed
	bytes "$2" "$ramdisk" "$platform_size" | zstd -dcq > "$TMP/check" 2>/dev/null || stop "check failed: platform ramdisk"
	cmp -s "$TMP/check" "$3" || stop "check failed: platform ramdisk"
	rm -f "$TMP/check"
	bytes "$2" $((ramdisk + platform_size)) "$recovery_size" | cmp -s - "$TMP/fox" || stop "check failed: recovery ramdisk"
}

# write_slot <image> <partition>
write_slot() {
	say "Writing $(basename "$2")"
	blockdev --setrw "$2" 2>/dev/null
	dd if="$1" of="$2" bs=1048576 conv=notrunc 2>/dev/null || stop "cannot write $2"
	sync
	# read it back from the storage, not from the cache
	{ echo 3 > /proc/sys/vm/drop_caches; } 2>/dev/null
	cmp -s "$1" "$2" || stop "$2 does not read back correctly, do not reboot; flash it again"
}

# check_version <image>: after an OTA the other slot can still hold the previous ROM
check_version() {
	local version found
	mkdir -p "$TMP/vendor"
	mount -r "$(dirname "$BASE")/vendor" "$TMP/vendor" 2>/dev/null
	version=$(grep -m 1 '^ro.vendor.build.version.incremental=' "$TMP/vendor/build.prop" 2>/dev/null | cut -d= -f2)
	umount "$TMP/vendor" 2>/dev/null
	[ -n "$version" ] || stop "cannot read the version of the installed ROM"
	read_image "$1"
	has_text "$1" "$version" && return
	found=$(tail -c "+$((end + 1))" "$1" | tr -c 'A-Za-z0-9._:/-' '\n' | grep -m 1 '/.*:.*/')
	say "$(basename "$1") is from another ROM than the booted slot:"
	say "booted slot: $version"
	say "$(basename "$1"): ${found:-unknown}"
	say "If you have just installed a ROM, use 'Flash current OrangeFox' instead of this zip."
	say "Otherwise flash the vendor_boot of the booted ROM to $(basename "$1") with fastboot."
	stop "different ROM versions"
}

mode=$1
[ "$mode" = install ] && { FOX=$2; shift; }
BASE=$2
MAGISKBOOT=${4:-$(command -v magiskboot)}
case "$mode$3" in
install_a | reflash_a) current=${BASE}_a other=${BASE}_b ;;
install_b | reflash_b) current=${BASE}_b other=${BASE}_a ;;
*) stop "wrong arguments: $*" ;;
esac

read_image "$current"
current_kind=$kind
read_image "$other"
other_kind=$kind
say "$(basename "$current") (booted): $current_kind, $(basename "$other"): $other_kind"
[ "$current_kind" != unknown ] || stop "$(basename "$current") has an unknown layout"
[ "$other_kind" != unknown ] || stop "$(basename "$other") has an unknown layout"
[ "$mode$current_kind$other_kind" != installfoxfox ] || exit 3

command -v zstd > /dev/null || stop "zstd is missing: flash the new recovery.img with fastboot, boot it and try again"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/fox_vbpatch.XXXXXX") || stop "no temporary directory"
trap cleanup EXIT

if [ "$mode" = reflash ]; then
	take_fox "$current"
	if [ "$other_kind" = fox ]; then
		# no ROM image to keep there: copy the booted slot
		dd if="$current" of="$TMP/new" bs=1048576 2>/dev/null || stop "cannot read $current"
	else
		patch_image "$other" "$TMP/new"
	fi
	write_slot "$TMP/new" "$other"
else
	take_fox "$FOX"
	[ "$kind" = fox ] || stop "$FOX is not an OrangeFox image"
	if [ "$current_kind" = fox ]; then
		check_version "$other"
		patch_image "$other" "$TMP/new"
	else
		patch_image "$current" "$TMP/new"
	fi
	new_other=$TMP/new
	if [ "$current_kind$other_kind" = romrom ]; then
		new_other=$TMP/new_other
		patch_image "$other" "$new_other"
	fi
	# the booted slot last: if the other one fails, this one still boots
	write_slot "$new_other" "$other"
	write_slot "$TMP/new" "$current"
fi
say "Done: the ROM's vendor_boot is kept, only its recovery is OrangeFox"
