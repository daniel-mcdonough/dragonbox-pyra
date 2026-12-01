#!/bin/bash
#
# pyra-crossbuild.sh — build Pyra armhf packages from source, on a PC.
#
#   ./pyra-crossbuild.sh ddx                 the omap5 X display driver
#   ./pyra-crossbuild.sh kernel              zImage, modules and dtbs
#   ./pyra-crossbuild.sh kernel bindeb-pkg   the same, as installable .debs
#   ./pyra-crossbuild.sh kernel-debug        a kernel that reports lockups
#   ./pyra-crossbuild.sh kernel-fix          the same, plus everything in patches/
#   ./pyra-crossbuild.sh kernel-c2           the fix kernel plus one experiment
#   ./pyra-crossbuild.sh kernel-freq         the fix kernel plus finer cpu steps
#   ./pyra-crossbuild.sh kernel-oc           the same, overclocked to 2 GHz
#   ./pyra-crossbuild.sh kernel-m4           the fix kernel plus the M4 stack
#   ./pyra-crossbuild.sh kernel-m4-uprobe    the same, plus user-space probes
#   ./pyra-crossbuild.sh kernel-m4-uprobe-kprobe  the same, first with 0033, plus PM debug
#   ./pyra-crossbuild.sh kernel-m4-kbdled    the same, with the keyboard light as an LED:
#                                            the shipped kernel. Every other kernel-*
#                                            target is a developer build
#   ./pyra-crossbuild.sh kernel-m4-kbdled-sched  the shipped m4-kbdled build plus
#                                            scheduler statistics (schedstat)
#   ./pyra-crossbuild.sh kernel-m4-kbdled-test   m4-kbdled exactly, under its own
#                                            release name, to try a change beside it
#   ./pyra-crossbuild.sh kernel-m4-kbdled-44k1   m4-kbdled without 0029 (44.1 kHz offered
#                                            again), to measure the AESS speed error
#   ./pyra-crossbuild.sh pyra-hacks [REF]    pyra-hacks from ../pyra-hacks, the pyra
#                                            integration branch unless REF says otherwise
#   ./pyra-crossbuild.sh pyrainput           funkeymonkey-pyrainput with patches/userspace/
#                                            funkeymonkey-pyrainput/, as 0.1.19+pyra2 (fix 29)
#   ./pyra-crossbuild.sh kernel-m4demo       the fix kernel plus the M4 stack and nothing else
#   ./pyra-crossbuild.sh kernel-jack         stock source plus the jack-detect work and nothing else
#
# PYRA_KERNELRELEASE=5.6.19-test builds a kernel that installs beside the stock
# one instead of over it. Set CONFIG_LOCALVERSION in the tree to match.
#
# These are real cross-compiles inside a throwaway Debian container, not qemu
# emulation, so a full kernel takes minutes rather than the hours it costs to
# build natively on the Pyra's two Cortex-A15s. Nothing is installed on the
# host beyond the container image, and the Pyra's rootfs is never touched.
#
# The work tree defaults to dragonbox-pyra-build beside this repository
# (../dragonbox-pyra-build from its top), deliberately outside it: the kernel
# source alone unpacks to about 1.5 GB. Override it with PYRA_BUILD_DIR. It
# used to default to ~/git/dragonbox-pyra-build, which went stale when the
# repositories moved and silently started a second tree with its own signing
# key.
#
# The container for the driver is trixie, matching the X server ABI on the
# card. The container for the kernel is bookworm, because 5.6 does not build
# with gcc 14 and bookworm's gcc 12 is what upstream used.
#
set -euo pipefail

# Resolved rather than assumed, because the patch set lives at the top of
# the repository and this script does not.
SELF_DIR=$(cd "$(dirname "$0")" && pwd)

REPO=https://packages.pyra-handheld.com/trixie
# Default: dragonbox-pyra-build beside this repository.
BUILD_DIR=${PYRA_BUILD_DIR:-$(cd "$SELF_DIR/../.." && pwd)/dragonbox-pyra-build}

# Only the .dsc hashes are pinned here. dpkg-source verifies the tarballs
# against the .dsc when it unpacks, so pinning the .dsc pins everything.
DDX_DSC=xserver-xorg-video-armsoc-omap5_0.6.dsc
DDX_SHA=d5b6586e54f24d73dca7415702a7c21113d90ca0f89d23556e8bad9aca6fa43b
KERNEL_DSC=linux-5.6.19-pyradef_5.6.19-pyradef-10.dsc
KERNEL_SHA=d42a933df6fa0836c836c6ba0c058cdebc260e8cc1812aba1645df3800774c6e

die() { echo "pyra-crossbuild: $*" >&2; exit 1; }

command -v docker >/dev/null || die "docker is not installed"
docker info >/dev/null 2>&1 || die "cannot talk to the docker daemon"

# Fetch a source package and its .dsc, and verify the .dsc against the hash
# above. Files already present are left alone, so a second run is cheap.
fetch() {
	local dsc=$1 want=$2 dir=$3 f got
	mkdir -p "$dir"
	cd "$dir"
	[ -f "$dsc" ] || curl -fsS --retry 3 -O "$REPO/$dsc" || die "cannot fetch $dsc"
	got=$(sha256sum "$dsc" | cut -d' ' -f1)
	[ "$got" = "$want" ] || die "$dsc has the wrong sha256: $got"
	# The .dsc lists its own tarballs; take the filenames off the end of the
	# Checksums-Sha256 stanza and fetch any that are missing.
	for f in $(awk '/^Checksums-Sha256:/{s=1;next} /^[^ ]/{s=0} s{print $3}' "$dsc"); do
		[ -f "$f" ] || curl -fsS --retry 3 -O "$REPO/$f" || die "cannot fetch $f"
	done
}

# Run a build inside a container, with this user owning whatever comes out.
# The platform is the docker host's own: a tag such as debian:trixie can be
# left pointing at an armhf image by an unrelated pull, and the build would then
# run under qemu instead of cross-compiling.
PLATFORM=$(docker version -f '{{.Server.Os}}/{{.Server.Arch}}')
run() {
	local image=$1 dir=$2 script=$3
	docker run --rm --platform "$PLATFORM" -v "$dir":/src -w /src "$image" bash -euo pipefail -c "
		export DEBIAN_FRONTEND=noninteractive
		$script
		chown -R $(id -u):$(id -g) /src
	"
}

build_ddx() {
	local dir=$BUILD_DIR/ddx
	fetch "$DDX_DSC" "$DDX_SHA" "$dir"
	run debian:trixie "$dir" '
		sed -i "s/^Types: deb$/Types: deb deb-src/" /etc/apt/sources.list.d/debian.sources
		dpkg --add-architecture armhf
		apt-get update -qq
		apt-get install -y --no-install-recommends \
			build-essential crossbuild-essential-armhf dpkg-dev devscripts
		rm -rf build
		dpkg-source -x '"$DDX_DSC"' build
		cd build
		apt-get build-dep -y -a armhf .
		dpkg-buildpackage -aarmhf -us -uc -b -j$(nproc)
	'
	echo
	ls -la "$dir"/*.deb
}

# pyra-hacks has no public upstream repository; ../pyra-hacks rebuilds
# its history from the released source packages and carries each change on a
# branch (README.pyra.md there). This builds one ref of it as armhf debs. The
# ref is exported with git archive, so uncommitted edits are not built.
PYRA_HACKS_REPO=${PYRA_HACKS_REPO:-$SELF_DIR/../../pyra-hacks}
build_pyra_hacks() {
	local ref=${1:-pyra}
	local dir=$BUILD_DIR/pyra-hacks
	git -C "$PYRA_HACKS_REPO" rev-parse --verify -q "$ref^{commit}" >/dev/null ||
		die "no ref $ref in $PYRA_HACKS_REPO"
	rm -rf "$dir/src"
	mkdir -p "$dir/src"
	git -C "$PYRA_HACKS_REPO" archive "$ref" | tar -x -C "$dir/src"
	run debian:trixie "$dir" '
		dpkg --add-architecture armhf
		apt-get update -qq
		apt-get install -y --no-install-recommends \
			build-essential crossbuild-essential-armhf dpkg-dev devscripts >/dev/null
		cd src
		apt-get build-dep -y -a armhf . >/dev/null
		dpkg-buildpackage -aarmhf -us -uc -b -j$(nproc)
	'
	echo
	echo "built from $ref ($(git -C "$PYRA_HACKS_REPO" rev-parse --short "$ref")):"
	ls -la "$dir"/*.deb
}

# funkeymonkey-pyrainput 0.1.19 with patches/userspace/funkeymonkey-pyrainput/
# applied, as 0.1.19+pyra2 (prep's fix 29). It build-depends on
# funkeymonkey-dev, which only the Pyra repository has, so that .deb is pinned
# too and installed by hand. systemd-dev is added to Build-Depends: trixie moved
# systemd.pc there from systemd, and without it CMake skips the unit, which is
# why the vendor's trixie build has none (fix 3). The changelog entry's date is
# fixed, so dpkg's SOURCE_DATE_EPOCH, and with it the .deb, stays the same from
# one build to the next.
PYRAINPUT_DSC=funkeymonkey-pyrainput_0.1.19.dsc
PYRAINPUT_SHA=898e5703232eeb543d4b0dfd37a000951501419873bd35bd6d7c0b245a0424e2
FKM_DEV_DEB=funkeymonkey-dev_0.1.2_all.deb
FKM_DEV_SHA=48c30ff0ad97d1c306d599f4112ef61c6f81069023f0e17e6a65b6679fedef4d
PYRAINPUT_VERSION=0.1.19+pyra2
PYRAINPUT_DATE='Thu, 26 Nov 2026 12:00:00 +0000'
build_pyrainput() {
	local dir=$BUILD_DIR/pyrainput got p
	fetch "$PYRAINPUT_DSC" "$PYRAINPUT_SHA" "$dir"
	rm -rf "$dir/patches" "$dir"/funkeymonkey-pyrainput*.deb "$dir"/*.buildinfo "$dir"/*.changes
	[ -f "$FKM_DEV_DEB" ] || curl -fsS --retry 3 -O "$REPO/$FKM_DEV_DEB" || die "cannot fetch $FKM_DEV_DEB"
	got=$(sha256sum "$FKM_DEV_DEB" | cut -d' ' -f1)
	[ "$got" = "$FKM_DEV_SHA" ] || die "$FKM_DEV_DEB has the wrong sha256: $got"
	mkdir -p "$dir/patches"
	for p in "$SELF_DIR"/../patches/userspace/funkeymonkey-pyrainput/*.patch; do
		cp "$p" "$dir/patches/"
	done
	run debian:trixie "$dir" '
		dpkg --add-architecture armhf
		apt-get update -qq
		apt-get install -y --no-install-recommends \
			build-essential crossbuild-essential-armhf dpkg-dev devscripts >/dev/null
		# dpkg-shlibdeps reads the armhf libraries the .so links against.
		apt-get install -y --no-install-recommends ./'"$FKM_DEV_DEB"' \
			libc6:armhf libstdc++6:armhf libgcc-s1:armhf >/dev/null
		rm -rf build
		dpkg-source -x '"$PYRAINPUT_DSC"' build
		cd build
		for p in ../patches/*.patch; do
			echo "applying ${p##*/}"
			patch -p1 --no-backup-if-mismatch < "$p"
		done
		sed -i "s/^\(Build-Depends:.*\), systemd$/\1, systemd-dev/" debian/control
		grep -q "^Build-Depends:.*systemd-dev" debian/control
		{
			printf "%s\n\n" "funkeymonkey-pyrainput ('"$PYRAINPUT_VERSION"') unstable; urgency=medium"
			printf "%s\n" "  * dragonbox-pyra build: brightness-key defaults before the config file"
			printf "%s\n" "    (0001), nub axes back to 0 inside the deadzone (0002), the key names"
			printf "%s\n" "    for Usr1, Fn+Usr1, Fn+Esc and d-pad right (0003), a known rumble"
			printf "%s\n" "    effect updated in place instead of erased and uploaded again (0004),"
			printf "%s\n\n" "    and systemd-dev in Build-Depends so the systemd unit is installed again."
			printf "%s\n\n" " -- dragonbox-pyra <noreply@invalid>  '"$PYRAINPUT_DATE"'"
			cat debian/changelog
		} > debian/changelog.new
		mv debian/changelog.new debian/changelog
		apt-get build-dep -y -a armhf . >/dev/null
		DEB_BUILD_OPTIONS=nocheck dpkg-buildpackage -aarmhf -us -uc -b -j$(nproc)
	'
	echo
	ls -la "$dir"/*.deb
	sha256sum "$dir"/funkeymonkey-pyrainput_*_armhf.deb
}

build_kernel() {
	local dir=$BUILD_DIR/kernel
	local target=${*:-zImage modules dtbs}
	# A test kernel should install alongside the stock one rather than over
	# it. Set PYRA_KERNELRELEASE, and set CONFIG_LOCALVERSION in the tree to
	# match, and the two live side by side in /boot and /lib/modules.
	local KRELEASE=${PYRA_KERNELRELEASE:-5.6.19-pyradef}
	fetch "$KERNEL_DSC" "$KERNEL_SHA" "$dir"
	# Unpack once. Later runs build the tree in place, so an edit to one
	# file costs one recompile and not a fresh 195 MB unpack.
	[ -d "$dir/src" ] || run debian:bookworm "$dir" '
		apt-get update -qq
		apt-get install -y --no-install-recommends dpkg-dev >/dev/null
		dpkg-source -x '"$KERNEL_DSC"' src
	'
	run debian:bookworm "$dir" '
		apt-get update -qq
		apt-get install -y --no-install-recommends \
			crossbuild-essential-armhf bc rsync kmod cpio bison flex \
			libssl-dev libyaml-dev openssl dpkg-dev debhelper >/dev/null
		cd src
		export ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
		export KERNELRELEASE='"$KRELEASE"' KBUILD_BUILD_VERSION=10
		make olddefconfig
		make -j$(nproc) '"$target"'
	'
	echo
	ls -la "$dir"/src/arch/arm/boot/zImage "$dir"/*.deb 2>/dev/null || true
}

# Two more kernels are built beside the stock one. They share everything but
# what they carry:
#
#   kernel-debug   5.6.19-softlockup   stock source, plus a lockup detector
#   kernel-fix     5.6.19-fix          the same, plus everything in patches/
#   kernel-c2      5.6.19-c2           the fix set plus experiments/c2-idle
#   kernel-freq    5.6.19-freq         the fix set plus the intermediate OPPs
#   kernel-oc      5.6.19-oc           kernel-freq plus the overclock OPPs
#   kernel-m4      5.6.19-m4           the fix set plus remoteproc for the M4s,
#                                      the AESS series and the intermediate OPPs
#   kernel-m4demo  5.6.19-m4demo       the fix set plus remoteproc for the M4s,
#                                      and nothing else: the kernel the M4 demo
#                                      kit ships (docs/m4-demo.md)
#   kernel-jack    5.6.19-jack         stock source plus experiments/jack-detect
#                                      and nothing else, so the stock bookworm
#                                      card can test it as a clean A/B
#   kernel-m4-uprobe  5.6.19-m4-uprobe     kernel-m4 plus UPROBE_EVENTS, so that
#                                      `perf probe -x <lib> <fn>` can count calls
#                                      into user-space code. The m4 config has
#                                      FTRACE and KPROBE_EVENTS but not this.
#
# kernel-m4 carries 0007 as well, so that the thermal daemon's frequency cap
# has the same eleven steps to land on that kernel-freq gave it. It takes 0007
# alone and never the directory: 0008 raises the ceiling to 2 GHz on voltages
# measured on a unit with soldered heatsink and replaced thermal interface, and
# that is the last thing to put under a kernel that also runs the IPU.
#
# The last four are experiments and are meant to be bootable beside the fix
# kernel rather than instead of it, which is why each has its own release name
# and its own source tree. See improvements.md item 12 for c2,
# experiments/thermals-and-frequency/README.md for freq and oc, and
# docs/m4-ipu.md for m4.
#
# kernel-freq and kernel-oc are deliberately separate. The first adds five
# frequency steps below the part's 1.5 GHz rating at the voltages the board
# already uses either side of them, and changes no ceiling. The second raises
# the ceiling to 2 GHz on voltages measured on somebody else's unit. Only one
# of those is worth building to answer a question about the governor.
#
# The stock config has no lockup detector of any kind, which is why two hangs
# that pinned a core for minutes produced no kernel message at all. Both of
# these turn that on: same source, same compiler, same everything else.
#
# Each installs BESIDE the stock kernel under its own release name, so the
# stock one stays bootable and stays the default. See building.md.
#
#   $1  release suffix, also the tarball name
#   $2  directories of patches to apply, space separated, empty for none.
#       They are gathered into one directory and applied in name order, so a
#       patch meant to go last has to sort last.
#   $3  source directory under the work tree, one per variant so that a
#       patched tree never leaks into an unpatched build
#   $4  extra config symbols, space separated, empty for none. NAME builds
#       it in, NAME=m builds it as a module, -NAME turns it off. Each is
#       checked afterwards, because olddefconfig silently drops anything
#       whose dependencies are unmet and can select a disabled one back on.
#   $5  patch file names to leave out of the gathered set, space separated,
#       empty for none: to try a set without one of its patches. Each must
#       be in the set, so a renamed patch fails instead of silently staying.
build_kernel_variant() {
	local suffix=$1 patchdirs=$2 srcdir=$3 extracfg=${4:-} drop=${5:-} pd
	local dir=$BUILD_DIR/kernel
	fetch "$KERNEL_DSC" "$KERNEL_SHA" "$dir"
	rm -rf "$dir/patches"
	if [ -n "$patchdirs" ]; then
		mkdir -p "$dir/patches"
		for pd in $patchdirs; do
			if [ -f "$pd" ]; then
				# A single patch, for an experiment that ships
				# more than one and is meant to be taken in
				# parts rather than whole.
				cp "$pd" "$dir/patches/"
			elif [ -d "$pd" ]; then
				ls "$pd"/*.patch >/dev/null 2>&1 || die "no patches in $pd"
				cp "$pd"/*.patch "$dir/patches/"
			else
				die "no such patch or directory: $pd"
			fi
		done
	fi
	for pd in $drop; do
		[ -f "$dir/patches/$pd" ] || die "$pd is not in the patch set"
		rm "$dir/patches/$pd"
	done
	[ -d "$dir/$srcdir" ] || run debian:bookworm "$dir" '
		apt-get update -qq
		apt-get install -y --no-install-recommends dpkg-dev >/dev/null
		dpkg-source -x '"$KERNEL_DSC"' '"$srcdir"'
	'
	run debian:bookworm "$dir" '
		export SUFFIX='"$suffix"'
		export EXTRACFG='"'$extracfg'"'
		apt-get update -qq
		apt-get install -y --no-install-recommends \
			crossbuild-essential-armhf bc rsync kmod cpio bison flex \
			libssl-dev libyaml-dev openssl dpkg-dev debhelper patch >/dev/null
		cd '"$srcdir"'
		export ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
		export KERNELRELEASE=5.6.19-$SUFFIX KBUILD_BUILD_VERSION=10

		# Apply the patch set, if there is one. A rebuild must not fail
		# just because the tree is already patched, so record what has
		# been applied and skip those.
		#
		# The obvious test -- "does it reverse cleanly?" -- is wrong
		# for a series. 0013 edits omap-abe-twl6040.c and 0016 edits
		# it again; once both are in, 0013 no longer applies forward
		# OR reverse, because its context has moved. That is a correct
		# tree failing the check, and it is what a stamp file avoids.
		stamp=.patches-applied
		touch $stamp
		for p in ../patches/*.patch; do
			[ -e "$p" ] || break
			b=$(basename $p)
			if grep -qxF "$b" $stamp; then
				echo "  already  $b"
			elif patch -p1 --dry-run --forward --silent <"$p" >/dev/null 2>&1; then
				patch -p1 --forward --silent <"$p"
				echo "$b" >> $stamp
				echo "  applied  $b"
			elif patch -p1 --dry-run --reverse --silent <"$p" >/dev/null 2>&1; then
				# An already-patched tree from before the stamp
				# existed. Record it so this costs one pass.
				echo "$b" >> $stamp
				echo "  already  $b (stamped)"
			else
				echo "  FAIL     $b does not apply"; exit 1
			fi
		done

		# Keep the untouched config recoverable.
		[ -f .config.stock ] || cp .config .config.stock

		# SOFTLOCKUP_DETECTOR depends on DEBUG_KERNEL, which the Pyra
		# config leaves off, and selects LOCKUP_DETECTOR itself.
		# GENERIC_IRQ_DEBUGFS costs nothing at runtime and is the only
		# way to read the enable depth of an interrupt, which is what
		# separates a driver that stopped talking from one switched off
		# by an unbalanced disable_irq.
		scripts/config --file .config \
			--enable  DEBUG_KERNEL \
			--enable  SOFTLOCKUP_DETECTOR \
			--disable BOOTPARAM_SOFTLOCKUP_PANIC \
			--enable  DETECT_HUNG_TASK \
			--disable BOOTPARAM_HUNG_TASK_PANIC \
			--enable  GENERIC_IRQ_DEBUGFS \
			--set-val DEFAULT_HUNG_TASK_TIMEOUT 30 \
			--set-str LOCALVERSION "-$SUFFIX" \
			--disable DEBUG_PREEMPT \
			--disable RCU_TRACE \
			--disable SCHED_DEBUG \
			--disable DEBUG_MISC
		for opt in $EXTRACFG; do
			case "$opt" in
			-*)  scripts/config --file .config --disable "${opt#-}" ;;
			*=m) scripts/config --file .config --module "${opt%=m}" ;;
			*)   scripts/config --file .config --enable "$opt" ;;
			esac
		done
		make olddefconfig

		# DEBUG_KERNEL turns several other debug options on by default,
		# and DEBUG_PREEMPT in particular costs real time on every
		# preempt_disable. This kernel exists to catch a timing race, so
		# anything that perturbs timing is the last thing it wants. The
		# four disables above put those back; check they held.
		for opt in DEBUG_PREEMPT RCU_TRACE SCHED_DEBUG DEBUG_MISC; do
			grep -q "^CONFIG_${opt}=y" .config \
				&& { echo "  FAIL CONFIG_${opt} came back on"; exit 1; } \
				|| echo "  ok   CONFIG_${opt} off, no added overhead"
		done

		# olddefconfig silently drops anything whose dependencies are
		# unmet, so check rather than assume.
		fail=0
		for opt in DEBUG_KERNEL LOCKUP_DETECTOR SOFTLOCKUP_DETECTOR DETECT_HUNG_TASK \
			   GENERIC_IRQ_DEBUGFS ${EXTRACFG//=m/}; do
			if [ "${opt#-}" != "$opt" ]; then
				if grep -qE "^CONFIG_${opt#-}=(y|m)" .config; then
					echo "  FAIL CONFIG_${opt#-} is still on"; fail=1
				else
					echo "  ok   CONFIG_${opt#-} off"
				fi
			elif grep -qE "^CONFIG_${opt}=(y|m)" .config; then
				echo "  ok   $(grep -E "^CONFIG_${opt}=" .config)"
			else
				echo "  FAIL CONFIG_${opt} did not stick"; fail=1
			fi
		done
		for opt in BOOTPARAM_SOFTLOCKUP_PANIC BOOTPARAM_HUNG_TASK_PANIC; do
			grep -q "^CONFIG_${opt}=y" .config \
				&& { echo "  FAIL CONFIG_${opt} is on, it would panic"; fail=1; } \
				|| echo "  ok   CONFIG_${opt} off, it will warn not panic"
		done
		[ "$fail" = 0 ] || exit 1

		make -j$(nproc) zImage modules dtbs

		# Stage everything the Pyra needs, laid out so it unpacks
		# straight over / without disturbing the stock kernel. The
		# initrd is deliberately not here: it has to be generated on
		# the device, against the device'"'"'s own userspace.
		rm -rf ../staging
		mkdir -p ../staging/boot/dtb/linux-image-5.6.19-$SUFFIX
		make INSTALL_MOD_PATH=../staging INSTALL_MOD_STRIP=1 modules_install
		# modules_install writes to staging/lib/modules. Debian trixie is
		# usr-merged, where /lib is a symlink to usr/lib, and GNU tar
		# extracting an archive that contains a ./lib/ DIRECTORY entry
		# deletes that symlink and creates a real directory in its place.
		# Every binary on the system then loses its interpreter at
		# /lib/ld-linux-armhf.so.3 and nothing can start, including the
		# shell you would need to fix it. So stage under usr/lib, which
		# is where the files actually live, and never ship a ./lib/
		# entry at all.
		mkdir -p ../staging/usr
		mv ../staging/lib ../staging/usr/lib
		cp arch/arm/boot/zImage ../staging/boot/vmlinuz-5.6.19-$SUFFIX
		cp System.map ../staging/boot/System.map-5.6.19-$SUFFIX
		cp .config ../staging/boot/config-5.6.19-$SUFFIX
		cp arch/arm/boot/dts/*.dtb ../staging/boot/dtb/linux-image-5.6.19-$SUFFIX/
		# The modules tree'"'"'s build/source symlinks point into this
		# container and would dangle on the Pyra.
		rm -f ../staging/usr/lib/modules/5.6.19-$SUFFIX/build \
		      ../staging/usr/lib/modules/5.6.19-$SUFFIX/source
		cd ..
		tar czf $SUFFIX-kernel.tar.gz -C staging .
		if tar tzf $SUFFIX-kernel.tar.gz | grep -qx "./lib/"; then
			echo "REFUSING: the tarball contains a ./lib/ entry, which"
			echo "would destroy the usr-merge symlink on extraction."
			exit 1
		fi
		echo "staged $(du -sh staging | cut -f1), tarball $(du -h $SUFFIX-kernel.tar.gz | cut -f1)"
	'
	echo
	echo "built:   $dir/$srcdir/arch/arm/boot/zImage  (5.6.19-$suffix)"
	echo "install: $dir/$suffix-kernel.tar.gz"
	echo "symbols: $dir/$srcdir/vmlinux, for resolving addresses from a lockup report"
}

OPP_DIR=$SELF_DIR/../experiments/thermals-and-frequency

build_kernel_debug() { build_kernel_variant softlockup "" src; }
build_kernel_fix()   { build_kernel_variant fix "$SELF_DIR/../patches" src-fix; }
build_kernel_c2()    { build_kernel_variant c2 \
	"$SELF_DIR/../patches $SELF_DIR/../experiments/c2-idle" src-c2; }
build_kernel_freq()  { build_kernel_variant freq \
	"$SELF_DIR/../patches $OPP_DIR/0007-arm-dts-omap5-add-the-intermediate-opps.patch" src-freq; }
build_kernel_oc()    { build_kernel_variant oc \
	"$SELF_DIR/../patches $OPP_DIR" src-oc; }
# The AESS series rides along with the M4 kernel because l1 is the only test
# slot on the device and both are wanted in the same boot. Without the aess
# directory here a clean tree would build an "audio kernel" with none of the
# audio work in it, which is exactly what it did until now -- 0013..0023 had
# only ever been hand-applied in src-m4.
M4_PATCHES="$SELF_DIR/../patches $OPP_DIR/0007-arm-dts-omap5-add-the-intermediate-opps.patch \
	 $SELF_DIR/../experiments/m4-ipu $SELF_DIR/../experiments/aess"
M4_CONFIG="REMOTEPROC OMAP_REMOTEPROC=m OMAP2PLUS_MBOX RPMSG RPMSG_VIRTIO RPMSG_CHAR=m VIRTIO"
build_kernel_m4()    { build_kernel_variant m4 "$M4_PATCHES" src-m4 \
	"$M4_CONFIG"; }
# The M4 stack alone, for other people's Pyras. kernel-m4 is this machine's
# everyday kernel and carries the AESS audio path and the intermediate OPPs
# because l1 is the only test slot; handing that to someone who only wants to
# see the M4s run would change their audio and their frequency table too, and
# any trouble with either would be reported as trouble with the M4s.
build_kernel_m4demo() { build_kernel_variant m4demo \
	"$SELF_DIR/../patches $SELF_DIR/../experiments/m4-ipu" src-m4demo \
	"$M4_CONFIG"; }
# The jack-detect work on the stock source alone (experiments/jack-detect).
# Not on the fix set: the first test is on the stock bookworm card, where the
# only difference from what it boots every day should be the patch under test.
build_kernel_jack() { build_kernel_variant jack \
	"$SELF_DIR/../experiments/jack-detect" src-jack; }
# The m4 kernel with user-space probes, for profiling a game: glibc malloc and
# similar hot library calls cannot be counted without them, and user-space
# unwinding does not work on this stack. Nothing else differs from kernel-m4.
build_kernel_m4_uprobe() { build_kernel_variant m4-uprobe \
	"$M4_PATCHES" src-m4-uprobe "$M4_CONFIG UPROBE_EVENTS UPROBES"; }
# kernel-m4-uprobe, first built after patches/0033 existed, so kprobes cannot
# BUG() in the optprobe code (docs/building.md, patch 7). PM_ADVANCED_DEBUG
# (which needs PM_DEBUG; on this board that only turns enable_off_mode from a
# gta04 check into a variable, both 0, and adds pm-debug.c)
# adds power/runtime_usage to sysfs, the runtime-PM reference count, which is
# what the GPU idle-power work (experiments/gpu-power/) needs to read.
# Its own name and tree so the m4-uprobe build stays what it was.
build_kernel_m4_uprobe_kprobe() { build_kernel_variant m4-uprobe-kprobe \
	"$M4_PATCHES" src-m4-uprobe-kprobe \
	"$M4_CONFIG UPROBE_EVENTS UPROBES PM_DEBUG PM_ADVANCED_DEBUG"; }

# kernel-m4-uprobe-kprobe with the keyboard light declared as an LED
# (pyra::kbd_backlight) instead of a second backlight, so that desktop
# software finds only the panel in /sys/class/backlight
# (experiments/kbd-led, reports/pyra-kernel-kbd-backlight.md). It moves the
# keyboard light's sysfs path, so userspace that hard-codes
# /sys/class/backlight/keyboard-backlight stops reaching it on this kernel.
#
# It also carries 0034 (experiments/gpu-power), which lets the SGX power
# domain go off at idle. That fix ran on the device as a separately built
# module in updates/ from 2026-09-26; building it in makes this kernel what
# the device actually runs. 0034 alone, not the directory, which holds the
# measurement scripts as well.
#
# And the headphone jack (experiments/jack-detect, 0037 and 0038): the
# TS3A227E reports the jack instead of the TWL6040. They sort after the AESS
# series and apply on top of it.
#
# FW_LOADER_USER_HELPER_FALLBACK is off: with it on, a firmware file missing
# from the initramfs (the USB LAN adapter's, at boot) waits 60 s for a sysfs
# upload nobody makes, and the root mount waits behind it (shape B of the late
# root mount, troubleshooting.md). Fix 14's pyra-fw-nofallback hook sets the
# same at runtime and stays for the stock kernel.
M4_KBDLED_PATCHES="$M4_PATCHES $SELF_DIR/../experiments/gpu-power/0034-pvrsgx-let-the-sgx-power-domain-go-off-at-idle.patch \
	 $SELF_DIR/../experiments/kbd-led $SELF_DIR/../experiments/jack-detect"
M4_KBDLED_CONFIG="$M4_CONFIG UPROBE_EVENTS UPROBES PM_DEBUG PM_ADVANCED_DEBUG"
# What users asked for in the forum review, from kernel-5.6.19-r4 on
# (docs/kernel-notes.md section 8): the AF_ALG sockets cryptsetup benchmark
# needs, UVC webcams, and per-task I/O counters for iotop. All modules except
# MEDIA_USB_SUPPORT (a menu) and the three taskstats symbols, which are bool.
M4_KBDLED_ASKED="CRYPTO_USER_API_HASH=m CRYPTO_USER_API_SKCIPHER=m \
	MEDIA_USB_SUPPORT USB_VIDEO_CLASS=m TASKSTATS TASK_XACCT TASK_IO_ACCOUNTING"
build_kernel_m4_kbdled() { build_kernel_variant m4-kbdled \
	"$M4_KBDLED_PATCHES" src-m4-kbdled \
	"$M4_KBDLED_CONFIG $M4_KBDLED_ASKED -FW_LOADER_USER_HELPER_FALLBACK"; }

# The shipped kernel (kernel-m4-kbdled, release r5 since 2026-11-30; before that
# the 2026-10-29 #10 build with the firmware fallback on) plus scheduler
# statistics, for measuring games: SCHED_INFO gives /proc/<pid>/task/<tid>/schedstat
# (time on the CPU, run-queue delay, timeslices; always on), and SCHEDSTATS the
# rest of the accounting, off at runtime: 5.6 has no kernel.sched_schedstats
# sysctl without SCHED_DEBUG, so it takes the schedstats=enable boot parameter.
# Same patches and config otherwise, so a game's numbers on it compare with the
# shipped kernel's. SCHED_DEBUG stays off as in every variant here. A developer
# build: the undervolt module needs its own build for it
# (experiments/undervolt/build-module.sh with PYRA_KERNEL_SUFFIX=m4-kbdled-sched).
build_kernel_m4_kbdled_sched() { build_kernel_variant m4-kbdled-sched \
	"$M4_KBDLED_PATCHES" src-m4-kbdled-sched \
	"$M4_KBDLED_CONFIG $M4_KBDLED_ASKED -FW_LOADER_USER_HELPER_FALLBACK SCHEDSTATS SCHED_INFO"; }

# The shipped kernel, built exactly as kernel-m4-kbdled builds it, but released
# as 5.6.19-m4-kbdled-test. A change to the patches can then be installed into a
# spare slot and tried beside the shipped kernel, which stays the fallback;
# pyra-install-debug-kernel.sh refuses to install over a running release of the
# same name. Its own source tree, so a patch tried here never leaks into the
# shipped build's tree.
build_kernel_m4_kbdled_test() { build_kernel_variant m4-kbdled-test \
	"$M4_KBDLED_PATCHES" src-m4-kbdled-test \
	"$M4_KBDLED_CONFIG $M4_KBDLED_ASKED -FW_LOADER_USER_HELPER_FALLBACK"; }

# The shipped kernel without 0029, so the AESS playback front ends offer
# 44.1 kHz again. It exists to measure what a 44.1 kHz stream on hw: actually
# does (reports/letux-aess-44k1.md): 0026 and 0030 stay in, so their faults
# don't mix into the result. Not for everyday use: 44.1 kHz on it is the very
# thing under test.
build_kernel_m4_kbdled_44k1() { build_kernel_variant m4-kbdled-44k1 \
	"$M4_KBDLED_PATCHES" src-m4-kbdled-44k1 \
	"$M4_KBDLED_CONFIG $M4_KBDLED_ASKED -FW_LOADER_USER_HELPER_FALLBACK" \
	0029-asoc-ti-aess-do-not-advertise-44-1-khz.patch; }

case "${1:-}" in
	ddx)          shift; build_ddx ;;
	pyra-hacks)   shift; build_pyra_hacks "$@" ;;
	pyrainput)    shift; build_pyrainput ;;
	kernel)       shift; build_kernel "$@" ;;
	kernel-debug) shift; build_kernel_debug ;;
	kernel-fix)   shift; build_kernel_fix ;;
	kernel-c2)    shift; build_kernel_c2 ;;
	kernel-freq)  shift; build_kernel_freq ;;
	kernel-oc)    shift; build_kernel_oc ;;
	kernel-m4)    shift; build_kernel_m4 ;;
	kernel-m4-uprobe) shift; build_kernel_m4_uprobe ;;
	kernel-m4-uprobe-kprobe) shift; build_kernel_m4_uprobe_kprobe ;;
	kernel-m4-kbdled) shift; build_kernel_m4_kbdled ;;
	kernel-m4-kbdled-sched) shift; build_kernel_m4_kbdled_sched ;;
	kernel-m4-kbdled-test) shift; build_kernel_m4_kbdled_test ;;
	kernel-m4-kbdled-44k1) shift; build_kernel_m4_kbdled_44k1 ;;
	kernel-m4demo) shift; build_kernel_m4demo ;;
	kernel-jack)  shift; build_kernel_jack ;;
	*)            die "usage: $0 ddx | pyra-hacks [REF] | pyrainput | kernel [make target...] | kernel-debug | kernel-fix | kernel-c2 | kernel-freq | kernel-oc | kernel-m4 | kernel-m4-uprobe | kernel-m4-uprobe-kprobe | kernel-m4-kbdled | kernel-m4-kbdled-sched | kernel-m4-kbdled-test | kernel-m4-kbdled-44k1 | kernel-m4demo | kernel-jack" ;;
esac
