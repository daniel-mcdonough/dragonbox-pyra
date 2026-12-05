#!/bin/bash
#
# pyra-llama-build.sh — cross-build llama.cpp's llama-bench, and tinymembench,
# for the Pyra, on a PC.
#
#   ./pyra-llama-build.sh            both llama-bench builds and tinymembench
#
# Two llama-bench builds come out, because the comparison is the point:
#
#   default/llama-bench   Debian's armhf baseline (ARMv7, VFPv3-D16, no NEON)
#   tuned/llama-bench     -mcpu=cortex-a15 -mfpu=neon-vfpv4, NEON and FMA on
#
# ggml adds no flags of its own for 32-bit ARM: with GGML_NATIVE=OFF it builds
# with exactly what CMAKE_C_FLAGS says, so the default build really is scalar.
# docs/llama-cpp.md has the measurements.
#
# A real cross-compile in a throwaway debian:trixie container (the card's
# release, so glibc and libstdc++ match), not qemu. Nothing is installed on the
# host beyond the image, and the Pyra is never touched. The binaries link
# libgomp, libstdc++ and libc dynamically; all three are on the card.
#
# The work tree defaults to dragonbox-pyra-build/llama beside this repository,
# as pyra-crossbuild.sh does. Override it with PYRA_BUILD_DIR. LLAMA_REF picks
# another llama.cpp commit; the default is the one that was measured.
#
set -euo pipefail

SELF_DIR=$(cd "$(dirname "$0")" && pwd)
BUILD_DIR=${PYRA_BUILD_DIR:-$(cd "$SELF_DIR/../.." && pwd)/dragonbox-pyra-build}/llama

LLAMA_REPO=https://github.com/ggml-org/llama.cpp
LLAMA_REF=${LLAMA_REF:-e339c7d31d5c8eeba9d874277289071a4600c6f3}
TMB_REPO=https://github.com/ssvb/tinymembench
TMB_REF=a2cf6d7e382e3aea1eb39173174d9fa28cad15f3

TUNED="-mcpu=cortex-a15 -mfpu=neon-vfpv4 -mfloat-abi=hard -mfp16-format=ieee"

die() { echo "pyra-llama-build: $*" >&2; exit 1; }

command -v docker >/dev/null || die "docker is not installed"
docker info >/dev/null 2>&1 || die "cannot talk to the docker daemon"

# Check out one commit of a repository, fetching only that commit.
checkout() {
	local repo=$1 ref=$2 dir=$3
	[ -d "$dir/.git" ] || git init -q "$dir"
	git -C "$dir" fetch -q --depth 1 "$repo" "$ref" || die "cannot fetch $ref from $repo"
	git -C "$dir" checkout -q --detach FETCH_HEAD
}

mkdir -p "$BUILD_DIR"
checkout "$LLAMA_REPO" "$LLAMA_REF" "$BUILD_DIR/llama.cpp"
checkout "$TMB_REPO" "$TMB_REF" "$BUILD_DIR/tinymembench"

# The host's own platform, for the reason pyra-crossbuild.sh gives: a
# debian:trixie tag left pointing at an armhf image would run under qemu.
PLATFORM=$(docker version -f '{{.Server.Os}}/{{.Server.Arch}}')
docker run --rm --platform "$PLATFORM" -v "$BUILD_DIR":/src -w /src debian:trixie bash -euo pipefail -c '
	export DEBIAN_FRONTEND=noninteractive
	dpkg --add-architecture armhf
	apt-get update -qq
	apt-get install -y -qq --no-install-recommends \
		crossbuild-essential-armhf cmake make >/dev/null
	export CC=arm-linux-gnueabihf-gcc CXX=arm-linux-gnueabihf-g++

	# llama-cli is not a target once the server is off; llama-bench is all
	# the measurement needs.
	build() {
		cmake -S llama.cpp -B build-$1 -DCMAKE_BUILD_TYPE=Release \
			-DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=armv7l \
			-DGGML_NATIVE=OFF -DBUILD_SHARED_LIBS=OFF \
			-DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF \
			-DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_SERVER=OFF \
			-DCMAKE_C_FLAGS="$2" -DCMAKE_CXX_FLAGS="$2" >cmake-$1.log
		cmake --build build-$1 -j"$(nproc)" --target llama-bench >make-$1.log 2>&1
		mkdir -p $1 && cp build-$1/bin/llama-bench $1/
	}
	build default ""
	build tuned "'"$TUNED"'"

	make -C tinymembench clean >/dev/null
	make -C tinymembench CC=$CC CFLAGS="-O2 '"$TUNED"'" >make-tinymembench.log 2>&1
	chown -R '"$(id -u):$(id -g)"' /src
'
echo
ls -la "$BUILD_DIR"/default/llama-bench "$BUILD_DIR"/tuned/llama-bench "$BUILD_DIR"/tinymembench/tinymembench
