#!/bin/sh
# Run device/pyra-release-check on a Pyra over ssh and show its report.
#
#   ./pyra-release-check.sh [--info FILE] [--sudo] pyra@192.168.0.10
#   PYRA_HOST=pyra@192.168.0.10 ./pyra-release-check.sh --info pyra-trixie-release-<commit>.info
#
#   --info FILE   the release's .info, checked against the card (prep commit,
#                 release flag, user, package versions). Without it those
#                 checks SKIP.
#   --sudo        run the check as root through sudo, which asks for the
#                 card's password on this terminal. Without it the root-only
#                 checks SKIP unless the card's sudo needs no password.
#
# The check and the .info are copied into a mktemp directory on the Pyra,
# run from there and removed afterwards; the check itself changes nothing.
# Exits with the check's status: 0 nothing failed, 1 something failed.

# $DIR comes from mktemp on the Pyra and is expanded here on purpose.
# shellcheck disable=SC2029
set -eu

HERE=$(cd -- "$(dirname -- "$0")" && pwd)
CHECK=$HERE/../device/pyra-release-check
HOST=${PYRA_HOST:-}
INFO=
SUDO=

usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }
die()   { echo "pyra-release-check: $*" >&2; exit 2; }

while [ $# -gt 0 ]; do
	case $1 in
	--info) [ $# -ge 2 ] || die "--info needs a file"; INFO=$2; shift 2 ;;
	--sudo) SUDO=sudo; shift ;;
	-h|--help) usage ;;
	-*) echo "unknown option: $1" >&2; usage 2 ;;
	*) HOST=$1; shift ;;
	esac
done

[ -n "$HOST" ] || die "no host: pass one or set PYRA_HOST"
[ -r "$CHECK" ] || die "$CHECK not found"
[ -z "$INFO" ] || [ -r "$INFO" ] || die "cannot read $INFO"

DIR=$(ssh "$HOST" 'mktemp -d /tmp/pyra-release-check.XXXXXX') || die "ssh to $HOST failed"
trap 'ssh "$HOST" "rm -rf $DIR" || true' EXIT
ssh "$HOST" "cat > $DIR/pyra-release-check" < "$CHECK"
ARGS=
if [ -n "$INFO" ]; then
	ssh "$HOST" "cat > $DIR/release.info" < "$INFO"
	ARGS="--info $DIR/release.info"
fi
# -t only for --sudo, so sudo can ask for the password here.
set +e
if [ -n "$SUDO" ]; then
	ssh -t "$HOST" "sudo bash $DIR/pyra-release-check $ARGS"
else
	ssh "$HOST" "bash $DIR/pyra-release-check $ARGS"
fi
RC=$?
set -e
exit "$RC"
