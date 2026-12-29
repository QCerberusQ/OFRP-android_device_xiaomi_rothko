# OrangeFox build settings for rothko; read by OrangeFox's build script, ignored by TWRP builds
if [ "$FOX_BUILD_DEVICE" = rothko ]; then
	# recovery lives in vendor_boot (fragment "recovery"), virtual A/B
	export FOX_VENDOR_BOOT_RECOVERY=1
	# OrangeFox's own ramdisk-only install stays off: magiskboot cannot repack the zstd ramdisk fragments.
	# The files in installer/ go into the zip; fox_vbpatch.sh there does it instead and needs zstd in recovery
	export FOX_INSTALLER_VENDOR_BOOT_RAMDISK_INSTALL=0
	export FOX_PORTS_INSTALLER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/installer"
	export FOX_USE_ZSTD_BINARY=1
	export FOX_AB_DEVICE=1
	export FOX_VIRTUAL_AB_DEVICE=1
	export FOX_USE_BASH_SHELL=1
	export FOX_USE_TAR_BINARY=1
	export FOX_USE_SED_BINARY=1
	export OF_MAINTAINER=QCerberusQ
	export FOX_BUILD_TYPE=Beta
fi
