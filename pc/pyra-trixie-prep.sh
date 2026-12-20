#!/usr/bin/env bash
# Apply the thirty-nine known fixes to a freshly-written Debian 13 (trixie) Pyra SD card.
# Run against the MOUNTED rootfs partition, with the boot partition mounted at
# its /boot, before the card's first boot.
#
#   sudo mount /dev/sdX2 /mnt && sudo mount /dev/sdX1 /mnt/boot
#   sudo ./pyra-trixie-prep.sh [--kernel FILE]
#                              [--backlight FILE | --no-backlight]
#                              [--settings FILE | --no-settings]
#                              [--sound FILE | --no-sound] [--set-password]
#                              [--ssh-key FILE.pub] [--grow-on-boot] [--release]
#                              /mnt [username]
#
# Fix 2 creates the user and asks for its password. A user the image already
# has keeps its password unless --set-password is given: the vendor image ships
# a 'pyra' account whose password is not documented. --ssh-key authorises that
# public key for the user. Both are off unless asked for.
# It also locks root, whose password in the vendor image is 'root'.
#
# Fix 19 installs the shipped kernel, 5.6.19-m4-kbdled, and makes it what the
# card boots. With no option it offers to download the published release asset
# and checks it against the SHA-256 pinned below; --kernel FILE uses a tarball
# you already have (a download, or ./pc/pyra-crossbuild.sh kernel-m4-kbdled).
# There is no stock-only card: without one of the two, prep stops before it
# writes anything. The stock 5.6.19-pyradef stays in boot slot l0 as the
# fallback.
#
# Fix 22 installs pyra-backlight (a brightness applet for the screen and the
# keyboard light, and pyra-idle-dim) with the image's own dpkg. With no option
# it downloads the published .deb and checks it against the SHA-256 pinned
# below. --backlight FILE
# uses a .deb you have (pyra-backlight's ./build-deb.sh makes one);
# --no-backlight leaves it out.
#
# Fix 26 installs pyra-settings (the Pyra's own settings app) and the
# pyra-hacks fork its volume wheel and Performance pages need (0.38+pyra6, which carries fixes
# 6, 7, 12 and 35, fixes 12 and 35 then standing aside, and keeps a CPU ceiling set in
# /etc/default/pyra-thermal), and a dpkg hook that warns if a
# package run replaces the fork. With no option it downloads the pinned
# pyra-settings release (v0.19). --settings FILE uses a .deb you
# have (pyra-settings' build makes one); --no-settings leaves both out. It needs
# fix 22's pyra-backlight.
#
# Fix 27 installs pyra-sound (the sound tray icon, which hides MATE's). With no
# option it downloads the pinned release (v0.4); --sound FILE uses a .deb you
# have; --no-sound leaves it out.
#
# Fix 29 installs funkeymonkey-pyrainput 0.1.19+pyra2, the input daemon's
# plugin rebuilt with patches/userspace/funkeymonkey-pyrainput/ and its systemd
# unit (pc/pyra-crossbuild.sh pyrainput builds the same file), and a dpkg hook
# that warns if a package run replaces it. With no option it downloads the
# pinned release; --pyrainput FILE uses a .deb you have; --no-pyrainput leaves
# the vendor's 0.1.19 (fix 3 still gives it a unit).
#
# Fix 30 installs pyra-touch-calibrate (a touchscreen calibration for the
# libinput driver, which xinput_calibrator is not) with a menu entry in place
# of xinput_calibrator's, and a udev rule that gives the touchscreen back the
# kernel fuzz libinput's rule takes away.
#
# Fix 31 installs pyra-info (the facts a bug report needs) and writes
# /etc/dragonbox-pyra-prep, which records the prep's commit, the date and the
# kernel (its tag and its /proc/version banner), so pyra-info can say how the
# card was made and pyra-release-check can tell whether that kernel is running.
#
# Fix 32 installs python3-apt, which the DBP Installer needs, with the image's
# dpkg: it and the two packages it depends on that the image lacks are
# downloaded from Debian and checked against the SHA-256s pinned below. It
# makes /dragonbox/packages and /dragonbox/appdata the user's, and links
# ~/dragonbox to /dragonbox, so the Installer's default target registers.
#
# Fix 33 installs pyra-first-boot and its unit, which ask for the user's
# password in an X window on the first boot, before the greeter, when
# /var/lib/dragonbox-pyra/first-boot-password names the user. Only --release
# writes that file, so on any other card the unit does nothing.
#
# Fix 34 sets GSK_RENDERER=cairo in /etc/environment: GTK 4's GL renderer
# crashes on the Pyra, which took zenity (DBP launchers' messages) and the
# menu's Volume Control with it.
#
# Fix 36 sets update_initramfs=all, so the initramfs-tools trigger an apt
# upgrade fires rebuilds the shipped kernel's initrd too, not only the stock
# one, whose version sorts higher.
#
# --grow-on-boot adds pyra-grow-root to fix 14's initrds: on its first boot
# the card checks its capacity and grows the rootfs to fill itself, so no PC
# grow is needed. Off by default. docs/grow-rootfs.md.
#
# --release makes an image to share rather than a card of your own, and asks
# nothing. The user 'pyra' has no password: it is locked, and fix 33 asks for
# one on the first boot, before the greeter, so the first login (and the login
# keyring it creates) uses the user's own. Fix 23 then removes the ssh host keys and the machine-id
# whatever they are, not only the vendor's, and systemd's random seed and
# credential secret go too, so no two cards share them. It refuses --set-password,
# --ssh-key, another username, an authorised ssh key on the image or a
# NOPASSWD sudo rule for all commands: start from the vendor image instead.
# (The vendor's own rule for pyrainputctl alone stays.)
#
# Fixes 14, 19, 20, 22, 24, 26, 27, 28, 29 and 32 run the image's own tools in
# a chroot, so a PC that is not armhf needs qemu-user with binfmt registered.
#
# Idempotent: safe to re-run. Verifies its assumptions against the image
# instead of trusting them blindly.
#
# Fix 23 removes the vendor image's ssh host keys and machine-id, which every
# card written from it shares; the card makes its own on its first boot. A
# card's own (one that has booted since) are kept, so a re-run doesn't change
# them.
#
# Fix 21 patches the SGX driver's /usr/lib/libpvrDRI3WSEGL.so (a double close
# that corrupts game saves) and refuses an image whose copy is not the known
# stock build, before anything is written. A dpkg hook (pyra-wsegl-guard)
# re-applies it after a package run puts the stock build back.
#
# Fix 28 makes the Fn symbols work: it patches pyra-config-xorg's X keymap
# (diverted with dpkg-divert, so a package run keeps the fix) with the patch in
# patches/userspace/pyra-config-xorg, and gives the console the same symbols
# through console-setup's remap.inc. It refuses a keymap that is neither the
# known stock file nor already fixed, before anything is written.
#
# Fixes 5 and 6 use files that live in device/ in the repository, and fix 28
# one in patches/, so run this from a checkout rather than copying the script
# somewhere on its own.

set -euo pipefail

die()  { printf '\e[31mERROR\e[0m  %s\n' "$*" >&2; exit 1; }
warn() { printf '\e[33mWARN\e[0m   %s\n' "$*" >&2; }
ok()   { printf '\e[32mOK\e[0m     %s\n' "$*"; }
info() { printf '\e[36mINFO\e[0m   %s\n' "$*"; }

KERNEL_MODE=ask         # ask: offer the download (or stop); file: --kernel
KERNEL_FILE=
BACKLIGHT_MODE=auto     # auto: the pinned download if there is one; file: --backlight; none: --no-backlight
BACKLIGHT_FILE=
SETTINGS_MODE=auto      # auto: the pinned download if there is one; file: --settings; none: --no-settings
SETTINGS_FILE=
SOUND_MODE=auto         # auto: the pinned download; file: --sound; none: --no-sound
SOUND_FILE=
PYRAINPUT_MODE=auto     # auto: the pinned download; file: --pyrainput; none: --no-pyrainput
PYRAINPUT_FILE=
SET_PASSWORD=no
SSH_KEY=
GROW_ON_BOOT=no
RELEASE=no
ARGS=()
while [[ $# -gt 0 ]]; do
    case $1 in
    --kernel)    [[ $# -ge 2 ]] || die "--kernel needs a tarball"
                 KERNEL_MODE=file; KERNEL_FILE=$2; shift 2 ;;
    --kernel=*)  KERNEL_MODE=file; KERNEL_FILE=${1#--kernel=}; shift ;;
    --backlight) [[ $# -ge 2 ]] || die "--backlight needs a .deb"
                 BACKLIGHT_MODE=file; BACKLIGHT_FILE=$2; shift 2 ;;
    --backlight=*) BACKLIGHT_MODE=file; BACKLIGHT_FILE=${1#--backlight=}; shift ;;
    --no-backlight) BACKLIGHT_MODE=none; shift ;;
    --settings)  [[ $# -ge 2 ]] || die "--settings needs a .deb"
                 SETTINGS_MODE=file; SETTINGS_FILE=$2; shift 2 ;;
    --settings=*) SETTINGS_MODE=file; SETTINGS_FILE=${1#--settings=}; shift ;;
    --no-settings) SETTINGS_MODE=none; shift ;;
    --sound)     [[ $# -ge 2 ]] || die "--sound needs a .deb"
                 SOUND_MODE=file; SOUND_FILE=$2; shift 2 ;;
    --sound=*)   SOUND_MODE=file; SOUND_FILE=${1#--sound=}; shift ;;
    --no-sound)  SOUND_MODE=none; shift ;;
    --pyrainput) [[ $# -ge 2 ]] || die "--pyrainput needs a .deb"
                 PYRAINPUT_MODE=file; PYRAINPUT_FILE=$2; shift 2 ;;
    --pyrainput=*) PYRAINPUT_MODE=file; PYRAINPUT_FILE=${1#--pyrainput=}; shift ;;
    --no-pyrainput) PYRAINPUT_MODE=none; shift ;;
    --set-password) SET_PASSWORD=yes; shift ;;
    --ssh-key)   [[ $# -ge 2 ]] || die "--ssh-key needs a public key file"
                 SSH_KEY=$2; shift 2 ;;
    --ssh-key=*) SSH_KEY=${1#--ssh-key=}; shift ;;
    --grow-on-boot) GROW_ON_BOOT=yes; shift ;;
    --release)   RELEASE=yes; shift ;;
    -*)          die "unknown option: $1" ;;
    *)           ARGS+=("$1"); shift ;;
    esac
done
ROOT=${ARGS[0]:-}
USERNAME=${ARGS[1]:-pyra}
GROUPS_WANTED="sudo video audio netdev plugdev bluetooth dialout input render games cdrom floppy"

[[ -n $ROOT ]] || die "usage: $0 [--kernel FILE] [--backlight FILE | --no-backlight] [--settings FILE | --no-settings] [--sound FILE | --no-sound] [--set-password] [--ssh-key FILE.pub] [--grow-on-boot] [--release] /path/to/mounted/rootfs [username]"
[[ $EUID -eq 0 ]] || die "must run as root (it writes into $ROOT and chowns files)"
[[ -d $ROOT/etc && -d $ROOT/usr && -d $ROOT/var ]] || die "$ROOT does not look like a rootfs"

# --ssh-key takes one public key, checked before anything is written. A private
# key is refused: it must never be copied onto a card.
SSH_KEY_LINE=
if [[ -n $SSH_KEY ]]; then
    [[ -r $SSH_KEY ]] || die "fix2: no key file at $SSH_KEY"
    grep -q 'PRIVATE KEY' "$SSH_KEY" && die "fix2: $SSH_KEY is a private key; pass the .pub file"
    [[ $(grep -cv '^[[:space:]]*$' "$SSH_KEY") -eq 1 ]] || die "fix2: $SSH_KEY must hold exactly one public key"
    # Type and key only: the comment is often user@host or an email address,
    # which has no business on a card.
    SSH_KEY_LINE=$(grep -v '^[[:space:]]*$' "$SSH_KEY" | awk '{print $1, $2}')
    [[ $SSH_KEY_LINE == ssh-*\ * || $SSH_KEY_LINE == ecdsa-*\ * || $SSH_KEY_LINE == sk-*\ * ]] ||
        die "fix2: $SSH_KEY does not start with a key type (ssh-ed25519, ssh-rsa, ...)"
    if command -v ssh-keygen >/dev/null; then
        ssh-keygen -l -f "$SSH_KEY" >/dev/null 2>&1 || die "fix2: $SSH_KEY is not a public key ssh-keygen can read"
    fi
fi

# Sanity: is this actually a Debian trixie armhf Pyra image, and not, say, your own /?
[[ $(realpath "$ROOT") != "/" ]] || die "refusing to operate on the host root filesystem"
if [[ -r $ROOT/etc/os-release ]]; then
    . <(grep -E '^(ID|VERSION_CODENAME)=' "$ROOT/etc/os-release")
    info "target: ${ID:-?} ${VERSION_CODENAME:-?}"
    [[ ${VERSION_CODENAME:-} == trixie ]] || warn "codename is '${VERSION_CODENAME:-unknown}', not trixie — continuing anyway"
fi
DRIDIR=$ROOT/usr/lib/arm-linux-gnueabihf/dri
[[ -d $DRIDIR ]] || die "no $DRIDIR — is this an armhf rootfs?"

# --release: everything it refuses is checked here, before anything is written.
# A shared image must carry nobody's access, so an image that already has some
# is refused rather than cleaned: what else it carries is unknown.
if [[ $RELEASE == yes ]]; then
    [[ $SET_PASSWORD == no ]] || die "release: --set-password conflicts with --release (the password is 'pyra')"
    [[ -z $SSH_KEY ]] || die "release: --ssh-key conflicts with --release (a shared image authorises no key)"
    [[ $USERNAME == pyra ]] || die "release: the release image's user is 'pyra', not '$USERNAME'"
    for h in "$(awk -F: '$1=="pyra"{print $6}' "$ROOT/etc/passwd")" /root; do
        [[ -n $h && -s $ROOT$h/.ssh/authorized_keys ]] &&
            die "release: $h/.ssh/authorized_keys exists in the image; start from the vendor image"
    done
    [[ -e $ROOT/etc/sudoers.d/90-pyra-nopasswd ]] &&
        die "release: /etc/sudoers.d/90-pyra-nopasswd exists in the image; start from the vendor image"
    # The vendor's /etc/sudoers.d/pyrainput allows one command without a
    # password and stays; a rule for every command is passwordless root.
    if NOPW=$(grep -sHnE '^[^#]*NOPASSWD:.*\<ALL\>' "$ROOT/etc/sudoers" "$ROOT"/etc/sudoers.d/*); then
        die "release: the image has a NOPASSWD sudo rule for all commands; start from the vendor image:
${NOPW//$ROOT/}"
    fi
    command -v chage >/dev/null || die "release: no chage on this host; install shadow-utils"
    info "release: making an image to share; prep asks nothing"
fi

# Fix 5 copies these rather than embedding them, so the repository stays the
# single source of truth for the rescue logic. Check them here, before anything
# has been written, so a missing payload cannot leave a half-fixed card.
SCRIPTDIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# Fix 5 installs two files onto the device. They live with the rest of the
# device payloads rather than beside this script, so that there is exactly one
# copy of each in the repository and no chance of the two drifting apart.
PAYLOADS=$SCRIPTDIR/../device
USB3503_SRC=$PAYLOADS/pyra-usb3503-rescue
USB3503_UNIT_SRC=$PAYLOADS/pyra-usb3503-rescue.service
for f in "$USB3503_SRC" "$USB3503_UNIT_SRC"; do
    [[ -r $f ]] || die "fix5: $(basename "$f") not found (looked in $PAYLOADS)"
done

# Fix 6 does not copy a file. It transforms one that is already on the card,
# and it calls the device script to do it so that the transformation has
# exactly one implementation in the repository rather than two that can drift.
THERMAL_FIX=$PAYLOADS/pyra-thermal-fix.sh
[[ -x $THERMAL_FIX ]] || die "fix6: pyra-thermal-fix.sh not found or not executable (looked in $PAYLOADS)"

# Fix 7 transforms the same file, immediately after fix 6 and through the same
# --emit-patched door, for the same reason: one implementation of the change.
LADDER_FIX=$PAYLOADS/pyra-thermal-ladder.sh
[[ -x $LADDER_FIX ]] || die "fix7: pyra-thermal-ladder.sh not found or not executable (looked in $PAYLOADS)"

# Fix 8 does not transform anything: it writes three new files. It goes through
# the same kind of door for the same reason — one implementation, two callers.
CHARGE_FIX=$PAYLOADS/pyra-charge-current.sh
[[ -x $CHARGE_FIX ]] || die "fix8: pyra-charge-current.sh not found or not executable (looked in $PAYLOADS)"

AUDIO_FIX=$PAYLOADS/pyra-audio-route.sh
[[ -x $AUDIO_FIX ]] || die "fix9: pyra-audio-route.sh not found or not executable (looked in $PAYLOADS)"

GREETER_FIX=$PAYLOADS/pyra-greeter-audio.sh
[[ -x $GREETER_FIX ]] || die "fix10: pyra-greeter-audio.sh not found or not executable (looked in $PAYLOADS)"

SGX_FIX=$PAYLOADS/pyra-sgx-init.sh
[[ -x $SGX_FIX ]] || die "fix11: pyra-sgx-init.sh not found or not executable (looked in $PAYLOADS)"

WHEEL_FIX=$PAYLOADS/pyra-volumed/install.sh
[[ -x $WHEEL_FIX ]] || die "fix12: pyra-volumed/install.sh not found or not executable (looked in $PAYLOADS)"

GLES_SRC=$PAYLOADS/pyra-gles
[[ -r $GLES_SRC ]] || die "fix13: pyra-gles not found (looked in $PAYLOADS)"

KBDLIGHT_SRC=$PAYLOADS/pyra-kbdlight.sh
[[ -x $KBDLIGHT_SRC ]] || die "fix15: pyra-kbdlight.sh not found or not executable (looked in $PAYLOADS)"
KBDLIGHT_DROPIN_SRC=$PAYLOADS/etc/systemd/system/pyrainput.service.d/pyra-kbdlight.conf
[[ -r $KBDLIGHT_DROPIN_SRC ]] || die "fix15: pyrainput.service.d/pyra-kbdlight.conf not found (looked in $PAYLOADS)"
# Fix 20's override, and the image's schema directory it compiles into.
SCHEMA_DIR=usr/share/glib-2.0/schemas
KBDMATE_SRC=$PAYLOADS/$SCHEMA_DIR/99_pyra_kbdlight.gschema.override
[[ -r $KBDMATE_SRC ]] || die "fix20: 99_pyra_kbdlight.gschema.override not found (looked in $PAYLOADS)"
[[ -e $ROOT/$SCHEMA_DIR/org.mate.power-manager.gschema.xml ]] ||
    die "fix20: the image has no org.mate.power-manager schema (mate-power-manager)"
# Fix 22's default panel: the vendor's layout with the brightness applet added.
PANEL_LAYOUT_SRC=$PAYLOADS/usr/share/mate-panel/layouts/pyra-backlight.layout
PANEL_OVERRIDE_SRC=$PAYLOADS/$SCHEMA_DIR/99_pyra_panel.gschema.override
for f in "$PANEL_LAYOUT_SRC" "$PANEL_OVERRIDE_SRC"; do
    [[ -r $f ]] || die "fix22: $(basename "$f") not found (looked in $PAYLOADS)"
done
# Fix 24's override: shut down, not hibernate, at critical battery.
POWER_OVERRIDE_SRC=$PAYLOADS/$SCHEMA_DIR/99_pyra_power.gschema.override
[[ -r $POWER_OVERRIDE_SRC ]] || die "fix24: 99_pyra_power.gschema.override not found (looked in $PAYLOADS)"
# Fix 25's two files: hide the ukui polkit agent, skip mate-session's GL check.
UKUI_HIDE=etc/xdg/pyra/autostart/polkit-ukui-authentication-agent-1.desktop
NOACCEL=etc/X11/Xsession.d/56pyra_mate-no-accel-check
for f in "$UKUI_HIDE" "$NOACCEL"; do
    [[ -r $PAYLOADS/$f ]] || die "fix25: $(basename "$f") not found (looked in $PAYLOADS)"
done
# Fix 37's ld.so file and fix 39's lightdm file.
[[ -r $PAYLOADS/etc/ld.so.conf.d/02_pyra-gl4es.conf ]] || die "fix37: 02_pyra-gl4es.conf not found (looked in $PAYLOADS)"
[[ -r $PAYLOADS/etc/lightdm/lightdm.conf.d/91-pyra-xorg-glx.conf ]] ||
    die "fix39: 91-pyra-xorg-glx.conf not found (looked in $PAYLOADS)"
# Fix 38's mpv default.
[[ -r $PAYLOADS/etc/mpv/mpv.conf ]] || die "fix38: mpv.conf not found (looked in $PAYLOADS)"
# Hiding the ukui agent is only safe with MATE's own agent there to take over,
# and the flag the snippet adds must be one this mate-session knows.
[[ -r $ROOT/etc/xdg/autostart/polkit-mate-authentication-agent-1.desktop ]] ||
    die "fix25: the image has no mate-polkit autostart entry; hiding ukui-polkit would leave no polkit agent"
# GOption keeps the long name without its dashes; --help adds them.
grep -qaF disable-acceleration-check "$ROOT/usr/bin/mate-session" 2>/dev/null ||
    die "fix25: the image's mate-session has no --disable-acceleration-check option"
# Fix 28 patches pyra-config-xorg's keymap with the patch in the repository
# and appends a fragment to console-setup's remap.inc. A keymap that is
# neither the known stock file nor already fixed stops prep here.
FN_XKB=/usr/share/X11/xkb/symbols/pyra
FN_XKB_DIST=$FN_XKB.dist
FN_XKB_PATCH=$SCRIPTDIR/../patches/userspace/pyra-config-xorg/0001-fn-d-and-fn-apostrophe-not-alt-r-t-accents.patch
FN_XKB_STOCK_SHA256=1125b26a7ed6599c7c8558f20ac1b3d886e55684565e8435443840841aa033a0   # pyra-config-xorg 0.38, 0.39
FN_XKB_FIXED_SHA256=19030823f8cc776b63dc070db1d1e1ba4b3f9d850a3b7e6323b58cf855466db7
FN_KMAP_SRC=$PAYLOADS/etc/console-setup/pyra-fn.kmap
FN_REMAP=/etc/console-setup/remap.inc
FN_KMAP_CACHE=/etc/console-setup/cached_UTF-8_del.kmap.gz
[[ -r $FN_XKB_PATCH ]] || die "fix28: $(basename "$FN_XKB_PATCH") not found (looked in patches/userspace/pyra-config-xorg)"
[[ -r $FN_KMAP_SRC ]] || die "fix28: pyra-fn.kmap not found (looked in $PAYLOADS/etc/console-setup)"
command -v patch >/dev/null || die "fix28: this PC has no 'patch' (the keymap fix applies the repository's patch)"
fn_sha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
if [[ -e $ROOT$FN_XKB_DIST ]]; then
    [[ $(fn_sha "$ROOT$FN_XKB_DIST") == "$FN_XKB_STOCK_SHA256" ]] ||
        die "fix28: $FN_XKB_DIST is not the known stock keymap of pyra-config-xorg 0.39; start from the vendor image"
    case $(fn_sha "$ROOT$FN_XKB") in
    "$FN_XKB_FIXED_SHA256"|"$FN_XKB_STOCK_SHA256"|"") ;;
    *) die "fix28: $FN_XKB is neither the stock nor the fixed keymap; start from the vendor image" ;;
    esac
else
    [[ $(fn_sha "$ROOT$FN_XKB") == "$FN_XKB_STOCK_SHA256" ]] ||
        die "fix28: $FN_XKB is not the known stock keymap of pyra-config-xorg 0.39; start from the vendor image"
fi
[[ -r $ROOT$FN_REMAP ]] || die "fix28: the image has no $FN_REMAP (console-setup-linux)"
grep -qx 'CHARMAP="UTF-8"' "$ROOT/etc/default/console-setup" 2>/dev/null ||
    die "fix28: the image's /etc/default/console-setup does not set CHARMAP=\"UTF-8\"; fix 28 rebuilds ${FN_KMAP_CACHE##*/}"
# Fix 21 runs the device script on the image, so the patch has one
# implementation. A library it doesn't know stops prep here, before fix 1.
WSEGL_FIX=$PAYLOADS/pyra-wsegl-fdfix.sh
[[ -x $WSEGL_FIX ]] || die "fix21: pyra-wsegl-fdfix.sh not found or not executable (looked in $PAYLOADS)"
for f in pyra-wsegl-guard etc/dpkg/dpkg.cfg.d/pyra-wsegl-guard; do
    [[ -r $PAYLOADS/$f ]] || die "fix21: $f not found (looked in $PAYLOADS)"
done
WSEGL_STATE=$("$WSEGL_FIX" --root "$ROOT" status 2>&1 | head -1) || true
case ${WSEGL_STATE##*: } in
stock|fixed) ;;
*) die "fix21: $WSEGL_STATE
       Fix 21 patches only the known stock build of dri3wsegl-pyra 0.4; start from the vendor image" ;;
esac
# Fix 2 locks root; these drop-ins keep the emergency and rescue shells working.
SULOGIN_UNITS="emergency rescue"
for u in $SULOGIN_UNITS; do
    [[ -r $PAYLOADS/etc/systemd/system/$u.service.d/pyra-sulogin-force.conf ]] \
        || die "fix2: $u.service.d/pyra-sulogin-force.conf not found (looked in $PAYLOADS)"
done
# Fix 23's unit makes the host keys on the first boot, with the image's ssh-keygen.
HOSTKEYS_UNIT_SRC=$PAYLOADS/pyra-ssh-hostkeys.service
[[ -r $HOSTKEYS_UNIT_SRC ]] || die "fix23: pyra-ssh-hostkeys.service not found (looked in $PAYLOADS)"
[[ -x $ROOT/usr/bin/ssh-keygen ]] || die "fix23: the image has no /usr/bin/ssh-keygen to make host keys on the first boot"
# Fix 30's three files, "source destination-directory mode". The tool calls
# libXi through ctypes and draws with GTK 3, so the image must have both.
TOUCH_FILES="pyra-touch-calibrate:/usr/local/bin:0755
usr/local/share/applications/xinput_calibrator.desktop:/usr/local/share/applications:0644
etc/udev/rules.d/91-pyra-touch-fuzz.rules:/etc/udev/rules.d:0644"
for spec in $TOUCH_FILES; do
    [[ -r $PAYLOADS/${spec%%:*} ]] || die "fix30: ${spec%%:*} not found (looked in $PAYLOADS)"
done
for f in usr/lib/arm-linux-gnueabihf/libXi.so.6 usr/lib/arm-linux-gnueabihf/libX11.so.6 \
         usr/lib/arm-linux-gnueabihf/girepository-1.0/Gtk-3.0.typelib usr/lib/python3/dist-packages/gi/__init__.py; do
    [[ -e $ROOT/$f ]] || die "fix30: the image has no /$f, which pyra-touch-calibrate needs"
done
# Fix 31's tool.
INFO_SRC=$PAYLOADS/pyra-info
[[ -r $INFO_SRC ]] || die "fix31: pyra-info not found (looked in $PAYLOADS)"
# Fix 33's tool and unit. The tool runs under the image's xinit with GTK 3
# (fix 30 checks the image has it) and sets the password with chpasswd.
FIRSTBOOT_SRC=$PAYLOADS/pyra-first-boot
FIRSTBOOT_UNIT_SRC=$PAYLOADS/pyra-first-boot.service
FIRSTBOOT_PENDING=/var/lib/dragonbox-pyra/first-boot-password
[[ -r $FIRSTBOOT_SRC ]] || die "fix33: pyra-first-boot not found (looked in $PAYLOADS)"
[[ -r $FIRSTBOOT_UNIT_SRC ]] || die "fix33: pyra-first-boot.service not found (looked in $PAYLOADS)"
for f in usr/bin/xinit usr/sbin/chpasswd usr/bin/passwd usr/bin/chvt usr/bin/python3; do
    [[ -x $ROOT/$f ]] || die "fix33: the image has no /$f, which pyra-first-boot needs"
done

GOVTUNE_SRC=$PAYLOADS/pyra-governor-tune.sh
GOVTUNE_UNIT_SRC=$PAYLOADS/pyra-governor-tune.service
[[ -x $GOVTUNE_SRC ]] || die "fix16: pyra-governor-tune.sh not found or not executable (looked in $PAYLOADS)"
[[ -r $GOVTUNE_UNIT_SRC ]] || die "fix16: pyra-governor-tune.service not found (looked in $PAYLOADS)"

# Fix 17 copies seven files and makes one link through the select script's
# --link door, which pyra-install-helpers.sh uses too. "name destination mode".
AUDIOSEL_SRC=$PAYLOADS/pyra-audio-select.sh
[[ -x $AUDIOSEL_SRC ]] || die "fix17: pyra-audio-select.sh not found or not executable (looked in $PAYLOADS)"
AUDIOSEL_FILES="pyra-audio-select.sh /usr/local/sbin 0755
pyra-audio-select.service /etc/systemd/system 0644
pulse/zz-pyra-aess.conf /usr/local/share/pyra-audio 0644
pulse/pyra-aess.pa /etc/pulse 0644
pulse/alsa-mixer/profile-sets/pyra-aess.conf /etc/pulse/pyra-alsa-mixer/profile-sets 0644
pulse/alsa-mixer/paths/pyra-speaker.conf /usr/share/pulseaudio/alsa-mixer/paths 0644
pulse/alsa-mixer/paths/pyra-headphones.conf /usr/share/pulseaudio/alsa-mixer/paths 0644"
while read -r src _ _; do
    [[ -r $PAYLOADS/$src ]] || die "fix17: $src not found (looked in $PAYLOADS)"
done <<<"$AUDIOSEL_FILES"

KEYPAD_SRC=$PAYLOADS/pyra-keypad-rescue
[[ -x $KEYPAD_SRC ]] || die "fix18: pyra-keypad-rescue not found or not executable (looked in $PAYLOADS)"

HOOK_SRC=$PAYLOADS/etc/initramfs-tools/scripts/init-top
HOOKS="pyra-fw-nofallback pyra-settle-nudge"
for h in $HOOKS; do
    [[ -r $HOOK_SRC/$h ]] || die "fix14: $h not found (looked in $HOOK_SRC)"
done
# --grow-on-boot: the grow script, the local-premount hook that runs it, and
# the initramfs-tools hook that copies it and its tools into the initrd.
# Destination (in the image) and source (in device/), mode 0755 each.
GROW_FILES=(
    usr/local/sbin/pyra-grow-root:pyra-grow-root
    etc/initramfs-tools/scripts/local-premount/pyra-grow-root:etc/initramfs-tools/scripts/local-premount/pyra-grow-root
    etc/initramfs-tools/hooks/pyra-grow-root:etc/initramfs-tools/hooks/pyra-grow-root
)
if [[ $GROW_ON_BOOT == yes ]]; then
    for g in "${GROW_FILES[@]}"; do
        [[ -r $PAYLOADS/${g#*:} ]] || die "grow-on-boot: ${g#*:} not found (looked in $PAYLOADS)"
    done
fi

# Fix 14 rebuilds each kernel's initrd with the image's own update-initramfs,
# run in a chroot, so two more things must hold before anything is written:
# the boot partition is mounted where the rootfs expects it, and this machine
# can run the image's armhf binaries (natively, or through qemu-user binfmt).
# Commands in the chroot get a clean environment with Debian's PATH: the
# caller's PATH may lack /usr/sbin (Arch's sudo does), where update-initramfs,
# depmod and ldconfig live, and its TMPDIR need not exist inside the image.
in_chroot() {
    chroot "$ROOT" /usr/bin/env -i HOME=/root LC_ALL=C \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin "$@"
}
compgen -G "$ROOT/boot/initrd.img-*" >/dev/null ||
    die "fix14: no initrd in $ROOT/boot — mount the card's boot partition (p1) at $ROOT/boot"
in_chroot /bin/true 2>/dev/null ||
    die "fix14: cannot run the image's armhf binaries in a chroot. Install qemu-user with binfmt
       (Debian/Ubuntu: qemu-user-static binfmt-support; Arch: qemu-user-static qemu-user-static-binfmt)"
in_chroot sh -c 'command -v update-initramfs && command -v lsinitramfs' >/dev/null 2>&1 ||
    die "fix14: the image has no update-initramfs or lsinitramfs (initramfs-tools)"
in_chroot sh -c 'command -v glib-compile-schemas && command -v gsettings' >/dev/null 2>&1 ||
    die "fix20: the image has no glib-compile-schemas or gsettings (libglib2.0-bin)"
if [[ $GROW_ON_BOOT == yes ]]; then
    for t in /usr/sbin/sfdisk /usr/bin/partx /usr/sbin/fsck.f2fs /usr/sbin/resize.f2fs; do
        [[ -e $ROOT$t ]] || die "grow-on-boot: the image has no $t, which the initrd needs to grow the card"
    done
fi

# Fix 19 runs the two device scripts that own a kernel install and the boot
# choice, so both must be here; and the tarball is found, downloaded and
# checked now, so a bad one stops prep before fix 1 has written anything.
KINSTALL_SRC=$PAYLOADS/pyra-install-debug-kernel.sh
KBOOT_SRC=$PAYLOADS/pyra-boot-kernel.sh
for f in "$KINSTALL_SRC" "$KBOOT_SRC"; do
    [[ -x $f ]] || die "fix19: $(basename "$f") not found or not executable (looked in $PAYLOADS)"
done
KERNEL_REL=5.6.19-m4-kbdled
KERNEL_SLOT=l5
# The published release asset: kernel-5.6.19-r5's m4-kbdled tarball, the
# SHA-256 of the file as published (it matches the release's SHA256SUMS). All
# three change together. The hash is what makes a download trustworthy: the
# script comes from the repository, so the hash travels with the source that
# names it.
KERNEL_TAG=kernel-5.6.19-r5
KERNEL_URL=https://github.com/daniel-mcdonough/dragonbox-pyra/releases/download/kernel-5.6.19-r5/m4-kbdled-kernel.tar.gz
KERNEL_SHA256=e4c80747c1a0fe4774768267e41b8d622b2c3b642bfb0d17c88784ecdf92848e
KERNEL_TMP=
STAGED_KERNEL=$ROOT/var/tmp/pyra-prep-kernel.tar.gz
# Fix 22's published .deb, the same way: pyra-backlight's v0.8 release asset,
# the SHA-256 of the file as published. All three change together.
BACKLIGHT_TAG=v0.8
BACKLIGHT_URL=https://github.com/daniel-mcdonough/pyra-backlight/releases/download/v0.8/pyra-backlight_0.8_all.deb
BACKLIGHT_SHA256=2c25bbf314fc6f3dbd9a27e83cf6567de3f64e46d01525e610a97d4d8430f87a
BACKLIGHT_TMP=
STAGED_BACKLIGHT=$ROOT/var/tmp/pyra-prep-backlight.deb
# The one package pyra-backlight needs that the vendor image lacks: the MATE
# panel applet's GObject bindings, Debian trixie's build, pinned by SHA-256.
# The pool drops it if a point release replaces mate-panel; snapshot.debian.org
# keeps it by its SHA-1 for good. A copy beside the pyra-backlight .deb is used
# instead, so a run can be offline.
GIR_PKG=gir1.2-matepanelapplet-4.0
GIR_DEB=gir1.2-matepanelapplet-4.0_1.27.1-4.1_armhf.deb
GIR_SHA256=5c75b6aae0881990a2555c83502d93d22fd3700265ba9eebaa5841de05dd5684
GIR_URLS=(https://deb.debian.org/debian/pool/main/m/mate-panel/$GIR_DEB
          https://snapshot.debian.org/file/97d67626deac4562a3475a7abe61638c3d84f2a9)
STAGED_GIR=
# Fix 26's two .debs, both release assets as published, by SHA-256: pyra-settings
# v0.19 and the pyra-hacks fork v0.38+pyra6. A copy of the fork beside the
# pyra-settings .deb is used instead, so a run with --settings can be offline.
SETTINGS_TAG=v0.19
SETTINGS_URL=https://github.com/daniel-mcdonough/pyra-settings/releases/download/v0.19/pyra-settings_0.19_all.deb
SETTINGS_SHA256=d0a62b055344d048b46f65f77cc0ed0340c400f63c9e7328da329b756c6496e9
SETTINGS_TMP=
STAGED_SETTINGS=$ROOT/var/tmp/pyra-prep-settings.deb
HACKS_VER=0.38+pyra6
HACKS_DEB=pyra-hacks_0.38+pyra6_armhf.deb
HACKS_URL=https://github.com/daniel-mcdonough/pyra-hacks/releases/download/v0.38%2Bpyra6/pyra-hacks_0.38%2Bpyra6_armhf.deb
HACKS_SHA256=bfcc6b049c081acc58be7f9195eea5e268e25cf00496d6ea0552e7197437477e
STAGED_HACKS=
# Fix 27's .deb, the release asset as published, by SHA-256.
SOUND_TAG=v0.4
SOUND_URL=https://github.com/daniel-mcdonough/pyra-sound/releases/download/v0.4/pyra-sound_0.4_all.deb
SOUND_SHA256=67f9aa94496f1a7a824e2c128cc32592c7a7d68a8d0fe11e7347f5e96619eb62
SOUND_TMP=
STAGED_SOUND=$ROOT/var/tmp/pyra-prep-sound.deb
# Fix 29's .deb, the release asset as published, by SHA-256. The build is
# reproducible: pc/pyra-crossbuild.sh pyrainput makes a file with this SHA-256.
PYRAINPUT_TAG=pyrainput-0.1.19+pyra2
PYRAINPUT_URL=https://github.com/daniel-mcdonough/dragonbox-pyra/releases/download/pyrainput-0.1.19%2Bpyra2/funkeymonkey-pyrainput_0.1.19%2Bpyra2_armhf.deb
PYRAINPUT_SHA256=f2e166bf9bb792ce2dbc997bdb229bc2a1617c6c3110f21f57430b9862783dbb
PYRAINPUT_TMP=
STAGED_PYRAINPUT=$ROOT/var/tmp/pyra-prep-pyrainput.deb
# Fix 32's three .debs: python3-apt and the two packages it depends on that the
# vendor image lacks, Debian trixie's builds, pinned by the SHA-256 in trixie's
# signed Packages index. The pool drops a version a point release replaces;
# snapshot.debian.org keeps each by its SHA-1 for good.
# "package pool-directory file sha256 snapshot-sha1"
APT_DEBS="python3-apt p/python-apt python3-apt_3.0.0_armhf.deb 543f00059db5d573ce9a89571636d8a4caba4736e2eae8c1d03bfc78948498e9 4da6aa399f5df171e160cb5fff9d2d2a6e434035
python-apt-common p/python-apt python-apt-common_3.0.0_all.deb 9aacb635fa04e01ab56a0af4869a034a94aadcd564d662a91048cd19fe7d6e0c d194b69b12867061610764d23f97b4017c624a75
distro-info-data d/distro-info-data distro-info-data_0.66+deb13u2_all.deb 91bf35d6efa2a12e0d81abea1819e87fef2d292899f41c40a7ee1085e92cba60 b48e5743ff5e39c3a4b442773a6d28cc89babb09"
APT_TMP=
APT_PKGS=()
APT_STAGED=()
cleanup() {
    [[ $(type -t chroot_unmount) == function ]] && chroot_unmount
    [[ -n $KERNEL_TMP ]] && rm -rf -- "$KERNEL_TMP"
    [[ -n $BACKLIGHT_TMP ]] && rm -rf -- "$BACKLIGHT_TMP"
    [[ -n $SETTINGS_TMP ]] && rm -rf -- "$SETTINGS_TMP"
    [[ -n $SOUND_TMP ]] && rm -rf -- "$SOUND_TMP"
    [[ -n $PYRAINPUT_TMP ]] && rm -rf -- "$PYRAINPUT_TMP"
    [[ -n $APT_TMP ]] && rm -rf -- "$APT_TMP"
    rm -f -- "$STAGED_KERNEL" "$STAGED_BACKLIGHT" "$STAGED_SETTINGS" "$STAGED_SOUND" "$STAGED_PYRAINPUT" \
        ${STAGED_GIR:+"$STAGED_GIR"} \
        ${STAGED_HACKS:+"$STAGED_HACKS"} \
        "${APT_STAGED[@]}"
}
trap cleanup EXIT

if [[ $KERNEL_MODE == ask ]]; then
    if [[ -z $KERNEL_URL || -z $KERNEL_SHA256 ]]; then
        warn "fix19: no kernel release is published yet, so there is nothing to download.
       Pass --kernel FILE (./pc/pyra-crossbuild.sh kernel-m4-kbdled builds one)."
        die "fix19: no kernel to install; nothing has been written"
    fi
    ans=y
    if [[ -t 0 && $RELEASE == no ]]; then
        printf 'Download the shipped kernel (%s, release %s) from\n  %s\nand install it? [Y/n] ' \
            "$KERNEL_REL" "$KERNEL_TAG" "$KERNEL_URL" >&2
        read -r ans || ans=n
    fi
    case ${ans:-y} in
    [Yy]*) command -v curl >/dev/null || die "fix19: the download needs curl on this PC"
           KERNEL_TMP=$(mktemp -d)
           KERNEL_FILE=$KERNEL_TMP/m4-kbdled-kernel.tar.gz
           info "fix19: downloading $KERNEL_URL"
           curl -fL --proto '=https' --tlsv1.2 -o "$KERNEL_FILE" "$KERNEL_URL" ||
               die "fix19: the download failed; nothing has been written"
           ;;
    *)     die "fix19: prep installs the shipped kernel on every card; pass --kernel FILE to use a tarball you have. Nothing has been written" ;;
    esac
fi
[[ -r $KERNEL_FILE ]] || die "fix19: no tarball at $KERNEL_FILE"
sum=$(sha256sum "$KERNEL_FILE" | cut -d' ' -f1)
KERNEL_SUM=$sum   # fix 31 records it; later fixes reuse $sum
if [[ -n $KERNEL_TMP ]]; then
    [[ $sum == "$KERNEL_SHA256" ]] ||
        die "fix19: the download's SHA-256 is $sum, not the pinned $KERNEL_SHA256. Not installing it."
    ok "fix19: the download matches the pinned SHA-256"
fi
LIST=$(tar tzf "$KERNEL_FILE") || die "fix19: $KERNEL_FILE is not a readable .tar.gz"
grep -qx "./boot/vmlinuz-$KERNEL_REL" <<<"$LIST" ||
    die "fix19: $KERNEL_FILE does not carry ./boot/vmlinuz-$KERNEL_REL; prep installs only the shipped kernel"
# The installer refuses this too, but by then fixes 1-18 are on the card.
grep -qx './lib/' <<<"$LIST" &&
    die "fix19: $KERNEL_FILE has a ./lib/ entry, which would replace the image's /lib symlink"
unset LIST
# Fix 31 records the kernel's banner, the line the running kernel prints as
# /proc/version: release, builder, compiler and build time, so a check on the
# card can tell this build from another one of the same release. The zImage
# holds it gzip-compressed after its decompressor; each gzip header in the file
# is tried until one decompresses to the banner. Read now, so a tarball it
# can't be read from stops prep before anything is written.
# gzip complains about the bytes after the payload and grep -m1 stops early, so
# the pipeline's status means nothing; its output decides.
kernel_banner() {
    local z=$1 off b
    for off in $(LC_ALL=C grep -abo $'\x1f\x8b\x08' "$z" | cut -d: -f1 || true); do
        # shellcheck disable=SC2337
        b=$(tail -c +$((off + 1)) "$z" | gzip -dc 2>/dev/null |
            LC_ALL=C grep -a -m1 -o "Linux version ${KERNEL_REL//./\\.} ([ -~]*" || true)
        [[ -n $b ]] && { printf '%s\n' "$b"; return 0; }
    done
    return 1
}
KERNEL_TMPZ=$(mktemp)
tar xzOf "$KERNEL_FILE" "./boot/vmlinuz-$KERNEL_REL" >"$KERNEL_TMPZ" || true
KERNEL_BUILD=$(kernel_banner "$KERNEL_TMPZ") || KERNEL_BUILD=
rm -f -- "$KERNEL_TMPZ"
[[ -n $KERNEL_BUILD ]] ||
    die "fix19: no 'Linux version $KERNEL_REL (...' banner in $KERNEL_FILE's vmlinuz (not a gzip zImage?); nothing has been written"
if [[ -z $KERNEL_TMP ]]; then
    if [[ -n $KERNEL_SHA256 && $sum == "$KERNEL_SHA256" ]]; then
        ok "fix19: $KERNEL_FILE is the published release $KERNEL_TAG"
    else
        info "fix19: $KERNEL_FILE is not the published release (a local build?); installing it as given"
    fi
fi

# Fix 22 installs a .deb with the image's dpkg, without apt: the vendor image
# has everything the package depends on except gir1.2-matepanelapplet-4.0,
# which is fetched pinned (GIR_* above) and installed with it. The .deb is
# found, downloaded and checked now,
# and its dependencies are looked up in the image, so a wrong file or a missing
# dependency stops prep before fix 1 has written anything. It is staged in the
# image's /var/tmp for the chroot's dpkg-deb, and removed on the way out.
# Prints each Depends entry of the .deb in $1 that the image does not satisfy.
# Packages named after it are being installed alongside, so they count as
# there. A virtual package counts when an installed package provides it.
# shellcheck disable=SC2016  # expanded by the chroot's sh, not here
BACKLIGHT_DEPCHECK='
deb=$1; shift
provided=$(dpkg-query -W -f="\${db:Status-Abbrev}|\${Provides}\n" | sed -n "s/^ii[^|]*|//p" |
    tr "," "\n" | sed "s/(.*//; s/[[:space:]]//g" | sort -u)
dpkg-deb -f "$deb" Depends | tr "," "\n" | while IFS= read -r dep; do
    dep=$(printf %s "$dep" | sed "s/^[[:space:]]*//; s/[[:space:]]*$//")
    [ -n "$dep" ] || continue
    met=no
    for alt in $(printf %s "$dep" | sed "s/[[:space:]]//g" | tr "|" " "); do
        name=${alt%%(*}; name=${name%%:*}
        for x in "$@"; do [ "$x" = "$name" ] && { met=yes; break; }; done
        [ "$met" = yes ] && break
        st=$(dpkg-query -W -f="\${db:Status-Abbrev}" "$name" 2>/dev/null) || st=
        case $st in
        ii*) ;;
        *) printf "%s\n" "$provided" | grep -qx "$name" && { met=yes; break; }; continue ;;
        esac
        c=$(printf %s "$alt" | sed -n "s/.*(\(.*\))$/\1/p")
        if [ -n "$c" ]; then
            op=$(printf %s "$c" | sed "s/[^<>=].*//"); ver=${c#"$op"}
            have=$(dpkg-query -W -f="\${Version}" "$name")
            dpkg --compare-versions "$have" "$op" "$ver" || continue
        fi
        met=yes; break
    done
    [ "$met" = yes ] || echo "  $dep"
done'
if [[ $BACKLIGHT_MODE == auto ]]; then
    if [[ -z $BACKLIGHT_URL || -z $BACKLIGHT_SHA256 ]]; then
        warn "fix22: no pyra-backlight release is pinned yet, so there is nothing to download, and
       the card gets no brightness applet or idle dimmer. Pass --backlight FILE
       (pyra-backlight's ./build-deb.sh builds one), or --no-backlight to leave it out."
        BACKLIGHT_MODE=none
    else
        command -v curl >/dev/null || die "fix22: the download needs curl on this PC"
        BACKLIGHT_TMP=$(mktemp -d)
        BACKLIGHT_FILE=$BACKLIGHT_TMP/pyra-backlight.deb
        info "fix22: downloading $BACKLIGHT_URL"
        curl -fL --proto '=https' --tlsv1.2 -o "$BACKLIGHT_FILE" "$BACKLIGHT_URL" ||
            die "fix22: the download failed; nothing has been written"
        sum=$(sha256sum "$BACKLIGHT_FILE" | cut -d' ' -f1)
        [[ $sum == "$BACKLIGHT_SHA256" ]] ||
            die "fix22: the download's SHA-256 is $sum, not the pinned $BACKLIGHT_SHA256. Not installing it."
        ok "fix22: the download matches the pinned SHA-256"
        BACKLIGHT_MODE=file
    fi
elif [[ $BACKLIGHT_MODE == none ]]; then
    warn "fix22: --no-backlight: pyra-backlight will not be installed"
fi
if [[ $BACKLIGHT_MODE == file ]]; then
    [[ -r $BACKLIGHT_FILE ]] || die "fix22: no .deb at $BACKLIGHT_FILE"
    if [[ -z $BACKLIGHT_TMP ]]; then
        sum=$(sha256sum "$BACKLIGHT_FILE" | cut -d' ' -f1)
        if [[ -n $BACKLIGHT_SHA256 && $sum == "$BACKLIGHT_SHA256" ]]; then
            ok "fix22: $BACKLIGHT_FILE is the published release $BACKLIGHT_TAG"
        else
            info "fix22: $BACKLIGHT_FILE is not the published release (a local build?); installing it as given"
        fi
    fi
    install -m 0644 -o 0 -g 0 "$BACKLIGHT_FILE" "$STAGED_BACKLIGHT"
    BL_DEB=${STAGED_BACKLIGHT#$ROOT}
    BL_PKG=$(in_chroot dpkg-deb -f "$BL_DEB" Package 2>/dev/null) ||
        die "fix22: $BACKLIGHT_FILE is not a .deb the image's dpkg-deb can read; nothing has been written"
    [[ $BL_PKG == pyra-backlight ]] ||
        die "fix22: $BACKLIGHT_FILE is the package '$BL_PKG', not pyra-backlight; nothing has been written"
    BL_VER=$(in_chroot dpkg-deb -f "$BL_DEB" Version)
    BL_WITH=()
    if [[ $(in_chroot dpkg-query -W -f='${db:Status-Abbrev}' "$GIR_PKG" 2>/dev/null) == ii* ]]; then
        ok "fix22: the image already has $GIR_PKG"
    else
        gir=$(dirname -- "$BACKLIGHT_FILE")/$GIR_DEB
        if [[ -r $gir ]]; then
            info "fix22: using $gir"
        else
            command -v curl >/dev/null || die "fix22: the image lacks $GIR_PKG, and fetching it needs curl on this PC"
            [[ -n $BACKLIGHT_TMP ]] || BACKLIGHT_TMP=$(mktemp -d)
            gir=$BACKLIGHT_TMP/$GIR_DEB
            for u in "${GIR_URLS[@]}"; do
                info "fix22: the image lacks $GIR_PKG; downloading $u"
                curl -fL --proto '=https' --tlsv1.2 -o "$gir" "$u" && break
                rm -f -- "$gir"
            done
            [[ -s $gir ]] || die "fix22: could not download $GIR_DEB; nothing has been written.
       Put it beside $BACKLIGHT_FILE to run without the network."
        fi
        sum=$(sha256sum "$gir" | cut -d' ' -f1)
        [[ $sum == "$GIR_SHA256" ]] ||
            die "fix22: $gir has SHA-256 $sum, not the pinned $GIR_SHA256. Not installing it."
        ok "fix22: $GIR_DEB matches the pinned SHA-256"
        STAGED_GIR=$ROOT/var/tmp/pyra-prep-$GIR_DEB
        install -m 0644 -o 0 -g 0 "$gir" "$STAGED_GIR"
        GIR_MISSING=$(in_chroot sh -c "$BACKLIGHT_DEPCHECK" sh "${STAGED_GIR#$ROOT}") ||
            die "fix22: could not read the dependencies of $GIR_DEB"
        [[ -z $GIR_MISSING ]] || die "fix22: the image lacks what $GIR_PKG depends on:
$GIR_MISSING
       Nothing has been written."
        BL_WITH=("${STAGED_GIR#$ROOT}")
    fi
    BL_MISSING=$(in_chroot sh -c "$BACKLIGHT_DEPCHECK" sh "$BL_DEB" "$GIR_PKG") ||
        die "fix22: could not read the dependencies of $BACKLIGHT_FILE"
    [[ -z $BL_MISSING ]] || die "fix22: the image lacks what pyra-backlight $BL_VER depends on, and prep adds only $GIR_PKG:
$BL_MISSING
       Nothing has been written."
    ok "fix22: pyra-backlight $BL_VER; the image has everything it depends on${BL_WITH:+, with $GIR_PKG added}"
fi

# Fix 26, the same way as fix 22: the pyra-settings .deb is found, downloaded
# and checked now, with the pyra-hacks fork it depends on, so a wrong file or a
# missing dependency stops prep before fix 1. The fork is skipped when the image
# already has it (or later); the vendor's 0.38 is replaced.
if [[ $SETTINGS_MODE == auto ]]; then
    if [[ -z $SETTINGS_URL || -z $SETTINGS_SHA256 ]]; then
        info "fix26: no pyra-settings release is pinned yet, so the card gets no settings app.
       Pass --settings FILE (pyra-settings' build makes one) to install it."
        SETTINGS_MODE=none
    elif [[ $BACKLIGHT_MODE == none ]]; then
        warn "fix26: pyra-settings needs pyra-backlight, which is left out; no settings app either"
        SETTINGS_MODE=none
    else
        command -v curl >/dev/null || die "fix26: the download needs curl on this PC"
        SETTINGS_TMP=$(mktemp -d)
        SETTINGS_FILE=$SETTINGS_TMP/pyra-settings.deb
        info "fix26: downloading $SETTINGS_URL"
        curl -fL --proto '=https' --tlsv1.2 -o "$SETTINGS_FILE" "$SETTINGS_URL" ||
            die "fix26: the download failed; nothing has been written"
        sum=$(sha256sum "$SETTINGS_FILE" | cut -d' ' -f1)
        [[ $sum == "$SETTINGS_SHA256" ]] ||
            die "fix26: the download's SHA-256 is $sum, not the pinned $SETTINGS_SHA256. Not installing it."
        ok "fix26: the download matches the pinned SHA-256"
        SETTINGS_MODE=file
    fi
elif [[ $SETTINGS_MODE == none ]]; then
    warn "fix26: --no-settings: pyra-settings will not be installed"
fi
if [[ $SETTINGS_MODE == file ]]; then
    [[ $BACKLIGHT_MODE == file ]] ||
        die "fix26: pyra-settings needs pyra-backlight, which --no-backlight leaves out; add --no-settings too"
    [[ -r $SETTINGS_FILE ]] || die "fix26: no .deb at $SETTINGS_FILE"
    for f in pyra-wheel-guard etc/dpkg/dpkg.cfg.d/pyra-wheel-guard; do
        [[ -r $PAYLOADS/$f ]] || die "fix26: $f not found (looked in $PAYLOADS)"
    done
    if [[ -z $SETTINGS_TMP ]]; then
        sum=$(sha256sum "$SETTINGS_FILE" | cut -d' ' -f1)
        if [[ -n $SETTINGS_SHA256 && $sum == "$SETTINGS_SHA256" ]]; then
            ok "fix26: $SETTINGS_FILE is the published release $SETTINGS_TAG"
        else
            info "fix26: $SETTINGS_FILE is not the published release (a local build?); installing it as given"
        fi
    fi
    install -m 0644 -o 0 -g 0 "$SETTINGS_FILE" "$STAGED_SETTINGS"
    ST_DEB=${STAGED_SETTINGS#$ROOT}
    ST_PKG=$(in_chroot dpkg-deb -f "$ST_DEB" Package 2>/dev/null) ||
        die "fix26: $SETTINGS_FILE is not a .deb the image's dpkg-deb can read; nothing has been written"
    [[ $ST_PKG == pyra-settings ]] ||
        die "fix26: $SETTINGS_FILE is the package '$ST_PKG', not pyra-settings; nothing has been written"
    ST_VER=$(in_chroot dpkg-deb -f "$ST_DEB" Version)
    ST_WITH=()
    have=$(in_chroot dpkg-query -W -f='${db:Status-Abbrev}|${Version}' pyra-hacks 2>/dev/null || true)
    if [[ $have == ii*'|'* ]] && in_chroot dpkg --compare-versions "${have#*|}" ge "$HACKS_VER"; then
        ok "fix26: the image already has pyra-hacks ${have#*|}"
    else
        hk=$(dirname -- "$SETTINGS_FILE")/$HACKS_DEB
        if [[ -r $hk ]]; then
            info "fix26: using $hk"
        else
            command -v curl >/dev/null || die "fix26: fetching the pyra-hacks fork needs curl on this PC"
            [[ -n $SETTINGS_TMP ]] || SETTINGS_TMP=$(mktemp -d)
            hk=$SETTINGS_TMP/$HACKS_DEB
            hv=${have#*|}
            info "fix26: the image has pyra-hacks ${hv:-(none)}; downloading $HACKS_URL"
            curl -fL --proto '=https' --tlsv1.2 -o "$hk" "$HACKS_URL" ||
                die "fix26: could not download $HACKS_DEB; nothing has been written.
       Put it beside $SETTINGS_FILE to run without the network."
        fi
        sum=$(sha256sum "$hk" | cut -d' ' -f1)
        [[ $sum == "$HACKS_SHA256" ]] ||
            die "fix26: $hk has SHA-256 $sum, not the pinned $HACKS_SHA256. Not installing it."
        ok "fix26: $HACKS_DEB matches the pinned SHA-256"
        STAGED_HACKS=$ROOT/var/tmp/pyra-prep-$HACKS_DEB
        install -m 0644 -o 0 -g 0 "$hk" "$STAGED_HACKS"
        HK_MISSING=$(in_chroot sh -c "$BACKLIGHT_DEPCHECK" sh "${STAGED_HACKS#$ROOT}") ||
            die "fix26: could not read the dependencies of $HACKS_DEB"
        [[ -z $HK_MISSING ]] || die "fix26: the image lacks what pyra-hacks $HACKS_VER depends on:
$HK_MISSING
       Nothing has been written."
        ST_WITH=("${STAGED_HACKS#$ROOT}")
    fi
    # dpkg itself checks the versions of these two when it installs.
    ST_MISSING=$(in_chroot sh -c "$BACKLIGHT_DEPCHECK" sh "$ST_DEB" pyra-hacks pyra-backlight) ||
        die "fix26: could not read the dependencies of $SETTINGS_FILE"
    [[ -z $ST_MISSING ]] || die "fix26: the image lacks what pyra-settings $ST_VER depends on:
$ST_MISSING
       Nothing has been written."
    ok "fix26: pyra-settings $ST_VER; the image has everything it depends on${ST_WITH:+, with pyra-hacks $HACKS_VER added}"
fi

# Fix 27, the same way: the pyra-sound .deb is found, downloaded and checked
# now. The vendor image has everything it depends on (python3-gi, GTK 3's
# GObject bindings, pactl, alsa-utils), so the image's dpkg installs it alone
# and no apt run or network is needed in the chroot.
if [[ $SOUND_MODE == auto ]]; then
    command -v curl >/dev/null || die "fix27: the download needs curl on this PC"
    SOUND_TMP=$(mktemp -d)
    SOUND_FILE=$SOUND_TMP/pyra-sound.deb
    info "fix27: downloading $SOUND_URL"
    curl -fL --proto '=https' --tlsv1.2 -o "$SOUND_FILE" "$SOUND_URL" ||
        die "fix27: the download failed; nothing has been written"
    sum=$(sha256sum "$SOUND_FILE" | cut -d' ' -f1)
    [[ $sum == "$SOUND_SHA256" ]] ||
        die "fix27: the download's SHA-256 is $sum, not the pinned $SOUND_SHA256. Not installing it."
    ok "fix27: the download matches the pinned SHA-256"
    SOUND_MODE=file
elif [[ $SOUND_MODE == none ]]; then
    warn "fix27: --no-sound: pyra-sound will not be installed; MATE's own sound icon stays"
fi
if [[ $SOUND_MODE == file ]]; then
    [[ -r $SOUND_FILE ]] || die "fix27: no .deb at $SOUND_FILE"
    if [[ -z $SOUND_TMP ]]; then
        sum=$(sha256sum "$SOUND_FILE" | cut -d' ' -f1)
        if [[ $sum == "$SOUND_SHA256" ]]; then
            ok "fix27: $SOUND_FILE is the published release $SOUND_TAG"
        else
            info "fix27: $SOUND_FILE is not the published release (a local build?); installing it as given"
        fi
    fi
    install -m 0644 -o 0 -g 0 "$SOUND_FILE" "$STAGED_SOUND"
    SO_DEB=${STAGED_SOUND#$ROOT}
    SO_PKG=$(in_chroot dpkg-deb -f "$SO_DEB" Package 2>/dev/null) ||
        die "fix27: $SOUND_FILE is not a .deb the image's dpkg-deb can read; nothing has been written"
    [[ $SO_PKG == pyra-sound ]] ||
        die "fix27: $SOUND_FILE is the package '$SO_PKG', not pyra-sound; nothing has been written"
    SO_VER=$(in_chroot dpkg-deb -f "$SO_DEB" Version)
    SO_MISSING=$(in_chroot sh -c "$BACKLIGHT_DEPCHECK" sh "$SO_DEB") ||
        die "fix27: could not read the dependencies of $SOUND_FILE"
    [[ -z $SO_MISSING ]] || die "fix27: the image lacks what pyra-sound $SO_VER depends on:
$SO_MISSING
       Nothing has been written."
    ok "fix27: pyra-sound $SO_VER; the image has everything it depends on"
fi

# Fix 29, the same way: the funkeymonkey-pyrainput .deb is found, downloaded
# and checked now. It depends on what the vendor's 0.1.19 does (funkeymonkey,
# libc6, libstdc++6, libgcc-s1), so the image's dpkg installs it alone.
if [[ $PYRAINPUT_MODE == auto ]]; then
    command -v curl >/dev/null || die "fix29: the download needs curl on this PC"
    PYRAINPUT_TMP=$(mktemp -d)
    PYRAINPUT_FILE=$PYRAINPUT_TMP/funkeymonkey-pyrainput.deb
    info "fix29: downloading $PYRAINPUT_URL"
    curl -fL --proto '=https' --tlsv1.2 -o "$PYRAINPUT_FILE" "$PYRAINPUT_URL" ||
        die "fix29: the download failed; nothing has been written"
    sum=$(sha256sum "$PYRAINPUT_FILE" | cut -d' ' -f1)
    [[ $sum == "$PYRAINPUT_SHA256" ]] ||
        die "fix29: the download's SHA-256 is $sum, not the pinned $PYRAINPUT_SHA256. Not installing it."
    ok "fix29: the download matches the pinned SHA-256"
    PYRAINPUT_MODE=file
elif [[ $PYRAINPUT_MODE == none ]]; then
    warn "fix29: --no-pyrainput: the vendor's funkeymonkey-pyrainput 0.1.19 stays (Usr1, Fn+Esc, d-pad right and the nub deadzone unfixed)"
fi
if [[ $PYRAINPUT_MODE == file ]]; then
    [[ -r $PYRAINPUT_FILE ]] || die "fix29: no .deb at $PYRAINPUT_FILE"
    if [[ -z $PYRAINPUT_TMP ]]; then
        sum=$(sha256sum "$PYRAINPUT_FILE" | cut -d' ' -f1)
        if [[ $sum == "$PYRAINPUT_SHA256" ]]; then
            ok "fix29: $PYRAINPUT_FILE is the published release $PYRAINPUT_TAG"
        else
            info "fix29: $PYRAINPUT_FILE is not the published release (a local build?); installing it as given"
        fi
    fi
    install -m 0644 -o 0 -g 0 "$PYRAINPUT_FILE" "$STAGED_PYRAINPUT"
    PI_DEB=${STAGED_PYRAINPUT#$ROOT}
    PI_PKG=$(in_chroot dpkg-deb -f "$PI_DEB" Package 2>/dev/null) ||
        die "fix29: $PYRAINPUT_FILE is not a .deb the image's dpkg-deb can read; nothing has been written"
    [[ $PI_PKG == funkeymonkey-pyrainput ]] ||
        die "fix29: $PYRAINPUT_FILE is the package '$PI_PKG', not funkeymonkey-pyrainput; nothing has been written"
    PI_VER=$(in_chroot dpkg-deb -f "$PI_DEB" Version)
    [[ $PI_VER == *+pyra* ]] ||
        die "fix29: $PYRAINPUT_FILE is funkeymonkey-pyrainput $PI_VER, not a +pyra build; nothing has been written"
    # Read whole first: grep -q leaving early would SIGPIPE dpkg-deb under pipefail.
    PI_LIST=$(in_chroot dpkg-deb -c "$PI_DEB") ||
        die "fix29: could not list the contents of $PYRAINPUT_FILE"
    grep -q '/systemd/system/pyrainput\.service$' <<<"$PI_LIST" ||
        die "fix29: funkeymonkey-pyrainput $PI_VER ships no systemd unit; nothing has been written"
    unset PI_LIST
    PI_MISSING=$(in_chroot sh -c "$BACKLIGHT_DEPCHECK" sh "$PI_DEB") ||
        die "fix29: could not read the dependencies of $PYRAINPUT_FILE"
    [[ -z $PI_MISSING ]] || die "fix29: the image lacks what funkeymonkey-pyrainput $PI_VER depends on:
$PI_MISSING
       Nothing has been written."
    ok "fix29: funkeymonkey-pyrainput $PI_VER; the image has everything it depends on"
fi

# Fix 32, the same way as fix 22's gir package: each of APT_DEBS the image
# lacks is downloaded, checked and staged now, and their dependencies looked up
# in the image, so a failed download or a missing dependency stops prep before
# fix 1. A package the image already has is skipped.
while read -r -u 3 pkg pool file sha256 sha1; do
    if [[ $(in_chroot dpkg-query -W -f='${db:Status-Abbrev}' "$pkg" 2>/dev/null) == ii* ]]; then
        ok "fix32: the image already has $pkg"
        continue
    fi
    command -v curl >/dev/null || die "fix32: the image lacks $pkg, and fetching it needs curl on this PC"
    [[ -n $APT_TMP ]] || APT_TMP=$(mktemp -d)
    for u in "https://deb.debian.org/debian/pool/main/$pool/$file" "https://snapshot.debian.org/file/$sha1"; do
        info "fix32: the image lacks $pkg; downloading $u"
        curl -fL --proto '=https' --tlsv1.2 -o "$APT_TMP/$file" "$u" && break
        rm -f -- "$APT_TMP/$file"
    done
    [[ -s $APT_TMP/$file ]] || die "fix32: could not download $file; nothing has been written"
    sum=$(sha256sum "$APT_TMP/$file" | cut -d' ' -f1)
    [[ $sum == "$sha256" ]] || die "fix32: $file has SHA-256 $sum, not the pinned $sha256. Not installing it."
    ok "fix32: $file matches the pinned SHA-256"
    APT_STAGED+=("$ROOT/var/tmp/pyra-prep-$file")
    install -m 0644 -o 0 -g 0 "$APT_TMP/$file" "${APT_STAGED[-1]}"
    APT_PKGS+=("$pkg")
done 3<<<"$APT_DEBS"
for s in "${APT_STAGED[@]}"; do
    APT_MISSING=$(in_chroot sh -c "$BACKLIGHT_DEPCHECK" sh "${s#$ROOT}" "${APT_PKGS[@]}") ||
        die "fix32: could not read the dependencies of ${s##*/pyra-prep-}"
    [[ -z $APT_MISSING ]] || die "fix32: the image lacks what ${s##*/pyra-prep-} depends on:
$APT_MISSING
       Nothing has been written."
done
[[ ${#APT_PKGS[@]} -eq 0 ]] || ok "fix32: ${APT_PKGS[*]}; the image has everything they depend on"


echo

########################################################################
# Fix 1 — Xorg 21.1.16 segfaults during GLX init
########################################################################
# The forum fix symlinks armsoc_dri.so at a mesa driver. That does not work
# and cannot work. Xorg builds the symbol it looks up from the DRI2 driver
# name the DDX reports, which xf86-video-armsoc hardcodes to "armsoc", so it
# asks libdril_dri.so for __driDriverGetExtensions_armsoc. Mesa 25's stub
# exports one entry point per driver name it was built for and "armsoc" is
# not one of them, so the target of the symlink is irrelevant.
#
# The armsoc probe failing is harmless; bookworm logs the same two lines. The
# segfault comes after it, in mesa's software GLX setup — see fix 39.
#
# Remove any symlink an earlier run of this script created: it does nothing,
# and leaving it makes the Xorg log harder to read.

if [[ -L $DRIDIR/armsoc_dri.so || -e $DRIDIR/armsoc_dri.so ]]; then
    rm -f "$DRIDIR/armsoc_dri.so"
    ok "fix1: removed the ineffective armsoc_dri.so (superseded by fix 39)"
else
    ok "fix1: no armsoc_dri.so present, nothing to remove"
fi

########################################################################
# Fix 4 — the lightdm data directory (its GLX half is now fix 39)
########################################################################
# Fix 4 used to turn the X server's GLX off to stop the startup segfault; fix
# 39 cures the segfault and turns GLX back on, and writes fix 4's file itself
# only when it can't.

# lightdm warns on every start if this is missing. Cosmetic, but noisy.
LDMDATA=$ROOT/var/lib/lightdm/data
if [[ -d $LDMDATA ]]; then
    ok "fix4: ${LDMDATA#$ROOT} already exists"
else
    mkdir -p "$LDMDATA"
    # uid/gid resolved against the target rootfs, not the host
    LDMUID=$(awk -F: '$1=="lightdm"{print $3}' "$ROOT/etc/passwd" 2>/dev/null || true)
    LDMGID=$(awk -F: '$1=="lightdm"{print $3}' "$ROOT/etc/group" 2>/dev/null || true)
    if [[ -n ${LDMUID:-} && -n ${LDMGID:-} ]]; then
        # Non-fatal: this is cosmetic, and must not abort before fixes 2 and 3.
        if chown "$LDMUID:$LDMGID" "$LDMDATA" && chmod 0750 "$LDMDATA"; then
            ok "fix4: created ${LDMDATA#$ROOT} owned by lightdm ($LDMUID:$LDMGID)"
        else
            warn "fix4: created ${LDMDATA#$ROOT} but could not set ownership"
        fi
    else
        warn "fix4: created ${LDMDATA#$ROOT} but no lightdm user in the image; left root-owned"
    fi
fi

########################################################################
# Fix 2 — pyra-first-run.sh powers the unit off
########################################################################
# It shows a zenity question whose cancel button is "Shutdown". In the bare
# xinit session the dialog gets no usable input, the script takes the cancel
# branch and calls poweroff. Mark it done, and create the user it would have.

# Verify the marker path rather than trusting the forum post.
FIRSTRUN=$(grep -rls 'first-run' "$ROOT/usr/bin" "$ROOT/usr/local/bin" "$ROOT/etc" \
             "$ROOT/usr/share/pyra" "$ROOT/usr/lib/systemd/system" 2>/dev/null | head -5 || true)
MARKER=""
if [[ -n $FIRSTRUN ]]; then
    info "fix2: first-run scripts found:"; sed "s|^$ROOT|  |" <<<"$FIRSTRUN"
    MARKER=$(grep -rhoE '/var/lib/pyra/[A-Za-z0-9._-]+' $FIRSTRUN 2>/dev/null | sort -u | head -1 || true)
    [[ -n $MARKER ]] && info "fix2: marker referenced by the script: $MARKER"
fi
if [[ -z $MARKER ]]; then
    MARKER=/var/lib/pyra/first-run.done
    warn "fix2: could not confirm the marker path from the image; using documented default $MARKER"
    warn "      if the wizard still runs, grep the real script for its guard condition"
fi
install -d -m 0755 "$ROOT$(dirname "$MARKER")"
: > "$ROOT$MARKER"
ok "fix2: touched $MARKER"

# --- create the user offline ------------------------------------------------
ask_password() {
    printf 'Password for %s (input hidden): ' "$USERNAME" >&2
    read -rs PW1; echo >&2
    printf 'Repeat: ' >&2
    read -rs PW2; echo >&2
    [[ $PW1 == "$PW2" && -n $PW1 ]] || die "fix2: passwords empty or did not match; $1"
    HASH=$(printf '%s' "$PW1" | openssl passwd -6 -stdin)
    unset PW1 PW2
    # chpasswd -e -R writes the hash without it ever hitting the process table.
    printf '%s:%s\n' "$USERNAME" "$HASH" | chpasswd -e -R "$ROOT"
    unset HASH
}
# --release: no password. A password that ships with the image is known to
# everyone, and one that is expired is changed only inside the first login,
# after pam_gnome_keyring has kept the old one for the login keyring (fix 33).
# So the user's is locked ('!', which no password matches) and the pending
# file names the user; pyra-first-boot asks for a password before the greeter.
# A user already locked with the file in place is left alone.
release_password() {
    local hash pend=$ROOT$FIRSTBOOT_PENDING
    hash=$(awk -F: -v u="$USERNAME" '$1==u{print $2}' "$ROOT/etc/shadow")
    if [[ $hash == '!' && -f $pend && ! -L $pend && $(<"$pend") == "$USERNAME" ]]; then
        ok "release: '$USERNAME' already has no password, to be chosen on the first boot"
        return
    fi
    [[ -L $ROOT/var/lib/dragonbox-pyra || -L $pend ]] && die "release: $FIRSTBOOT_PENDING or its directory is a link in the image"
    usermod -R "$ROOT" -p '!' "$USERNAME"
    # chage -d 0 from an older release run would expire the password chosen at the first boot.
    [[ $(awk -F: -v u="$USERNAME" '$1==u{print $3}' "$ROOT/etc/shadow") == 0 ]] && chage -R "$ROOT" -d -1 "$USERNAME"
    install -d -m 0755 -o 0 -g 0 "$ROOT/var/lib/dragonbox-pyra"
    rm -f -- "$pend"
    printf '%s\n' "$USERNAME" >"$pend"
    chmod 0600 "$pend"
    chown 0:0 "$pend"
    ok "release: '$USERNAME' has no password; pyra-first-boot asks for one on the first boot"
}
if grep -q "^${USERNAME}:" "$ROOT/etc/passwd"; then
    ok "fix2: user '$USERNAME' already exists"
    if [[ $RELEASE == yes ]]; then
        release_password
    elif [[ $SET_PASSWORD == yes ]]; then
        ask_password "the password is unchanged"
        ok "fix2: password set for '$USERNAME'"
    else
        info "fix2: its password is unchanged (the image's own 'pyra' password is not documented; --set-password sets one)"
    fi
else
    # Prefer shadow-utils' --root: it writes passwd/shadow/group/gshadow
    # consistently, honours the target's login.defs, and won't corrupt the
    # files the way appending lines by hand can.
    if command -v useradd >/dev/null && useradd --help 2>&1 | grep -q -- --root; then
        useradd --root "$ROOT" -m -s /bin/bash -c "" "$USERNAME"
        ok "fix2: created '$USERNAME' via useradd --root"
    else
        die "fix2: no useradd with --root support on this host; install shadow-utils"
    fi

    if [[ $RELEASE == yes ]]; then
        release_password
    else
        ask_password "user has NO password set"
        ok "fix2: password set for '$USERNAME'"
    fi
fi

# --- an ssh key, if one was given -------------------------------------------
if [[ -n $SSH_KEY_LINE ]]; then
    IFS=: read -r _ _ KUID KGID _ KHOME _ < <(grep "^${USERNAME}:" "$ROOT/etc/passwd")
    [[ -n $KHOME && -d $ROOT$KHOME ]] || die "fix2: '$USERNAME' has no home directory in the image for authorized_keys"
    AUTH=$ROOT$KHOME/.ssh/authorized_keys
    install -d -m 0700 -o "$KUID" -g "$KGID" "$ROOT$KHOME/.ssh"
    if [[ -e $AUTH ]] && grep -qxF "$SSH_KEY_LINE" "$AUTH"; then
        ok "fix2: the key is already authorised for '$USERNAME'"
    else
        printf '%s\n' "$SSH_KEY_LINE" >> "$AUTH"
        ok "fix2: authorised $(awk '{print $1}' <<<"$SSH_KEY_LINE") key for '$USERNAME' in ${AUTH#$ROOT}"
    fi
    chown "$KUID:$KGID" "$AUTH"
    chmod 0600 "$AUTH"
fi

# --- group membership -------------------------------------------------------
ADDED=(); SKIPPED=()
for g in $GROUPS_WANTED; do
    if grep -q "^${g}:" "$ROOT/etc/group"; then
        if grep "^${g}:" "$ROOT/etc/group" | cut -d: -f4 | tr ',' '\n' | grep -qx "$USERNAME"; then
            continue
        fi
        usermod --root "$ROOT" -aG "$g" "$USERNAME"
        ADDED+=("$g")
    else
        SKIPPED+=("$g")
    fi
done
[[ ${#ADDED[@]}   -gt 0 ]] && ok   "fix2: added to groups: ${ADDED[*]}"
[[ ${#SKIPPED[@]} -gt 0 ]] && info "fix2: groups absent from image, skipped: ${SKIPPED[*]}"
info "fix2: $USERNAME now in: $(grep -E "^[^:]+:[^:]*:[^:]*:.*\b${USERNAME}\b" "$ROOT/etc/group" | cut -d: -f1 | tr '\n' ' ')"

# --- root: locked, as the vendor's wizard left it ---------------------------
# The image's root password is 'root', on every card; the wizard's
# 'passwd -l root' is what hid it, and the wizard is off. The user gets root
# through sudo. A locked root makes sulogin refuse the emergency and rescue
# shells, so the drop-ins let it open them without a password.
if [[ $(awk -F: '$1=="root"{print $2}' "$ROOT/etc/shadow") == '!'* ]]; then
    ok "fix2: root is already locked"
else
    usermod -R "$ROOT" -L root
    ok "fix2: locked root (the image's root password is known)"
fi
for u in $SULOGIN_UNITS; do
    src=$PAYLOADS/etc/systemd/system/$u.service.d/pyra-sulogin-force.conf
    dst=$ROOT/etc/systemd/system/$u.service.d/pyra-sulogin-force.conf
    if [[ -e $dst ]] && cmp -s "$src" "$dst"; then
        ok "fix2: $u.service.d/pyra-sulogin-force.conf already up to date"
    else
        VERB=$([[ -e $dst ]] && echo updated || echo installed)
        install -d -m 0755 -o 0 -g 0 "$(dirname "$dst")"
        install -m 0644 -o 0 -g 0 "$src" "$dst"
        ok "fix2: $VERB $u.service.d/pyra-sulogin-force.conf (a root shell on a failed boot)"
    fi
done

########################################################################
# Fix 3 — funkeymonkey-pyrainput 0.1.19 (trixie) ships no systemd unit
########################################################################
# Packaging bug: the identical version in the bookworm repo has it. Without
# it the nubs (and the pyraInput keyboard/gamepad/mouse nodes) never appear.

UNIT=$ROOT/lib/systemd/system/pyrainput.service
[[ -d $ROOT/lib/systemd/system ]] || UNIT=$ROOT/usr/lib/systemd/system/pyrainput.service
[[ -d $(dirname "$UNIT") ]] || die "fix3: no systemd unit directory under $ROOT"

for f in /usr/sbin/funkeymonkey /usr/lib/funkeymonkey/libpyrainput.so; do
    [[ -e $ROOT$f ]] || warn "fix3: $f missing in the image — unit will fail until it exists"
done

# No package in the bookworm or trixie repo ships /etc/pyrainput.cfg, but
# libpyrainput logs "Could not open config file" without it and the unit is
# Restart=on-failure. An empty file is exactly what pyrainputctl creates on
# first use, and leaves the module on its built-in defaults.
if [[ -e $ROOT/etc/pyrainput.cfg ]]; then
    ok "fix3: /etc/pyrainput.cfg already present"
else
    : > "$ROOT/etc/pyrainput.cfg"
    chmod 0644 "$ROOT/etc/pyrainput.cfg"
    ok "fix3: created empty /etc/pyrainput.cfg"
fi

if [[ -e $UNIT ]]; then
    ok "fix3: $(sed "s|^$ROOT||" <<<"$UNIT") already present"
else
    cat > "$UNIT" <<'EOF'
[Unit]
Description=Pyra Input Deamon (funkeymonkey)
After=network.target
Documentation=https://dev.pyra-handheld.com/packages/funkeymonkey-pyrainput

[Service]
ExecStart=/usr/sbin/funkeymonkey -g -p /usr/lib/funkeymonkey/libpyrainput.so -r 0,1,2,3 -m nub0 -m nub1  -m "tca8418" -m "pyra-game-buttons" -X config=/etc/pyrainput.cfg
ExecReload=/bin/kill -USR1 $MAINPID
KillMode=process
Restart=on-failure

[Install]
WantedBy=multi-user.target
Alias=pyrainput.service
EOF
    chmod 0644 "$UNIT"
    ok "fix3: wrote $(sed "s|^$ROOT||" <<<"$UNIT")"
fi

# Enable it offline so you don't need a working session to do it by hand.
WANTS=$ROOT/etc/systemd/system/multi-user.target.wants
install -d -m 0755 "$WANTS"
if [[ -L $WANTS/pyrainput.service ]]; then
    ok "fix3: already enabled in multi-user.target"
else
    ln -s "$(sed "s|^$ROOT||" <<<"$UNIT")" "$WANTS/pyrainput.service"
    ok "fix3: enabled in multi-user.target"
fi

########################################################################
# Fix 5 — USB is dead after a warm reboot
########################################################################
# The on-board USB3503 hub is reset over i2c when its driver probes. After a
# warm reboot the reset GPIO is still deasserted from the previous boot, so
# the sequence is a no-op, the hub never connects, and everything behind it
# disappears — including the USB ethernet adapter, which is probably how you
# were talking to the machine. The EHCI controller and root hub come up
# normally, so it presents as dead hardware rather than an unreset hub.
#
# Rebinding the driver re-runs the reset from a known state. The rescue script
# checks the USB bus for the hub first, so on a cold boot it does nothing.
# This is a workaround: the real fix belongs in the driver or the device tree.

USB3503_DST=$ROOT/usr/local/sbin/pyra-usb3503-rescue
USB3503_UNIT=$ROOT/etc/systemd/system/pyra-usb3503-rescue.service

# Create only if absent: this image has /usr/local/sbin as 0755 root:root, but
# a Debian default of 2775 root:staff must not be silently re-moded.
[[ -d $ROOT/usr/local/sbin ]] || install -d -m 0755 "$ROOT/usr/local/sbin"
if [[ -e $USB3503_DST ]] && cmp -s "$USB3503_SRC" "$USB3503_DST"; then
    ok "fix5: ${USB3503_DST#$ROOT} already up to date"
else
    VERB=$([[ -e $USB3503_DST ]] && echo updated || echo installed)
    install -m 0755 -o 0 -g 0 "$USB3503_SRC" "$USB3503_DST"
    ok "fix5: $VERB ${USB3503_DST#$ROOT}"
fi

[[ -d $ROOT/etc/systemd/system ]] || install -d -m 0755 "$ROOT/etc/systemd/system"
if [[ -e $USB3503_UNIT ]] && cmp -s "$USB3503_UNIT_SRC" "$USB3503_UNIT"; then
    ok "fix5: ${USB3503_UNIT#$ROOT} already up to date"
else
    VERB=$([[ -e $USB3503_UNIT ]] && echo updated || echo installed)
    install -m 0644 -o 0 -g 0 "$USB3503_UNIT_SRC" "$USB3503_UNIT"
    ok "fix5: $VERB ${USB3503_UNIT#$ROOT}"
fi

# Enable it offline. The unit carries ConditionPathExists on the usb3503
# driver, so it is inert on anything that is not a Pyra. $WANTS was created by
# fix 3 above; set -u catches it if that ever stops being true.
if [[ -L $WANTS/pyra-usb3503-rescue.service ]]; then
    ok "fix5: already enabled in multi-user.target"
else
    ln -sf /etc/systemd/system/pyra-usb3503-rescue.service \
           "$WANTS/pyra-usb3503-rescue.service"
    ok "fix5: enabled in multi-user.target"
fi

########################################################################
# Fix 6 — the thermal daemon has never capped a frequency
########################################################################
# /usr/share/pyra/scripts/pyra-thermal.sh reads both temperature sensors every
# 20 seconds, decides a maximum CPU frequency, and applies it by calling
# cpufreq-set. That program is not installed and cannot be: it came from
# cpufrequtils, which is not in trixie and has no candidate version. So the
# call has failed on every cycle since the image's first boot, logging a line
# nobody reads, while the charging limit on the next line — a plain
# redirection, with no set -e to stop in between — has worked all along. The
# daemon has been managing the charger correctly and the CPU not at all.
#
# That leaves the kernel's step_wise governor as the only thing limiting
# frequency for heat, and on its own it is not enough: two cores of `7z b`
# take the machine seven degrees past its 100 C passive trip in under two
# minutes. With this fix the same load peaks at 84 C and the cap visibly moves.
#
# The replacement is a write to scaling_max_freq, which is all cpufreq-set -u
# ever did and needs nothing installed. The vendor's thermal ladder is left
# exactly as it is: the ladder is the vendor's policy, and only this one line
# was broken.
#
# This edits a file shipped by a package, in a location that is not a conffile,
# so a reinstall or upgrade of pyra-hacks reverts it. The dpkg hook installed
# after fix 7 puts it back, or says loudly that it cannot.

THERMAL_DST=$ROOT/usr/share/pyra/scripts/pyra-thermal.sh
[[ -f $THERMAL_DST ]] || die "fix6: no ${THERMAL_DST#$ROOT} on this card — is this a Pyra image?"

# --emit-patched writes the fixed form to stdout and changes nothing. An input
# that is already fixed comes back unchanged, so comparing decides whether
# there is anything to write and makes a re-run a no-op.
THERMAL_TMP=$(mktemp)
if ! "$THERMAL_FIX" --emit-patched "$THERMAL_DST" > "$THERMAL_TMP" 2>/dev/null; then
    rm -f "$THERMAL_TMP"
    die "fix6: ${THERMAL_DST#$ROOT} has no 'cpufreq-set -u' line to replace.
       Refusing to guess at a thermal daemon this was not written for."
fi

# Never leave a thermal daemon on the card that does not parse.
if ! bash -n "$THERMAL_TMP" 2>/dev/null; then
    rm -f "$THERMAL_TMP"
    die "fix6: the patched thermal daemon is not valid shell; nothing written"
fi

if cmp -s "$THERMAL_TMP" "$THERMAL_DST"; then
    ok "fix6: ${THERMAL_DST#$ROOT} already applies its frequency cap"
else
    # Keep the vendor's file alongside, once, so the card carries its own undo.
    [[ -e $THERMAL_DST.before-pyra-thermal-fix ]] \
        || cp -a "$THERMAL_DST" "$THERMAL_DST.before-pyra-thermal-fix"
    cat "$THERMAL_TMP" > "$THERMAL_DST"   # keep the vendor file's mode and owner
    ok "fix6: ${THERMAL_DST#$ROOT} now writes scaling_max_freq instead of calling cpufreq-set"
fi
rm -f "$THERMAL_TMP"

########################################################################
# Fix 7 — the thermal ladder itself
########################################################################
# Fix 6 made the daemon able to apply a decision. This one is about the
# decision, and about when it makes it. Five faults, none of them observable
# before fix 6, because until then nothing was applied:
#
#   The sensor the daemon calls the battery is bq27421-0, the fuel gauge,
#   reporting its own die temperature — the board it is soldered to, not the
#   cell. Its ladder starts capping at 44 C, which one core of ordinary work
#   reaches in half a minute, while the sensor that IS watching the SoC gives
#   up nothing below 77 C. Measured on a V5.3: the gauge rose 2.0 C within ten
#   seconds of one core being loaded, the ceiling fell to 1250 MHz with the
#   core at 70.6 C, and the core never reached its own first rung at all.
#
#   Neither ladder had hysteresis. Same run: the ceiling changed twelve times,
#   six of them oscillating between 1250 and 1000 MHz inside 116 seconds while
#   the gauge sat between 44.8 and 45.5 C.
#
#   setMaxFreq compares against the constant maxFreq rather than against the
#   cap already chosen, so the ladder that runs last wins whether or not it is
#   the more restrictive. The battery ladder runs last. With the core at 98 C,
#   asking for 250 MHz, and the board at an ordinary 44.5 C, asking for 1250,
#   the daemon picks 1250. That one is a loss of thermal protection and is
#   why this is here rather than left as a tuning preference: a card without
#   it is throttled when it should not be and unprotected when it should be.
#
#   The poll is every 20 seconds, and two cores flat out take this machine
#   from a 63 C idle to its 100 C passive trip in SIXTEEN. The daemon's next
#   look arrives after the trip rather than before it.
#
#   It reads core_thermal, but the passive trip is on cpu_thermal, and during
#   a fast ramp cpu_thermal leads it by up to 12 C. Even an instantaneous
#   daemon on core_thermal would first act with cpu_thermal already at 91 C.
#
# The last two only matter once the first is fixed, and that is the single
# most important thing about this fix. The broken ladder left the machine
# PERMANENTLY PRE-CAPPED — measured at 750 MHz, where two cores flat out peak
# at a harmless 74 C — so the daemon never needed to be quick. Correcting the
# ladder alone, with the poll and the sensor left as they were, measured 102 C
# on two cores with the ceiling never moving once: worse than the code it
# replaced. All of it together measures 87 C with the load running to
# completion. Do not split this fix up.
#
# The charging thresholds and currents are NOT touched.

if ! "$LADDER_FIX" --emit-patched "$THERMAL_DST" > "$THERMAL_TMP" 2>/dev/null; then
    rm -f "$THERMAL_TMP"
    die "fix7: the ladder in ${THERMAL_DST#$ROOT} is not the one this was written
       for. Refusing to guess at a thermal daemon this was not written for."
fi

if ! bash -n "$THERMAL_TMP" 2>/dev/null; then
    rm -f "$THERMAL_TMP"
    die "fix7: the patched thermal daemon is not valid shell; nothing written"
fi

if cmp -s "$THERMAL_TMP" "$THERMAL_DST"; then
    ok "fix7: ${THERMAL_DST#$ROOT} already has the corrected ladder"
else
    # A second backup, under its own name, so the two fixes undo independently
    # and in the order they were applied.
    [[ -e $THERMAL_DST.before-pyra-thermal-ladder ]] \
        || cp -a "$THERMAL_DST" "$THERMAL_DST.before-pyra-thermal-ladder"
    cat "$THERMAL_TMP" > "$THERMAL_DST"   # keep the vendor file's mode and owner
    ok "fix7: ${THERMAL_DST#$ROOT} no longer throttles on the fuel gauge, and takes the lower of its two ladders"
fi
rm -f "$THERMAL_TMP"

# Fixes 6 and 7 edit a file pyra-hacks owns, so any reinstall, upgrade or
# downgrade of that package puts the vendor's back. A dpkg post-invoke hook
# runs pyra-thermal-guard after every package run: it re-applies both fixes
# through the same two scripts, or warns on every run if they no longer
# recognise the new file. The two scripts go onto the card for it, which also
# gives the card the --check and --undo the docs point at.
for spec in pyra-thermal-fix.sh:/usr/local/sbin:0755 \
            pyra-thermal-ladder.sh:/usr/local/sbin:0755 \
            pyra-thermal-guard:/usr/local/sbin:0755 \
            etc/dpkg/dpkg.cfg.d/pyra-thermal-guard:/etc/dpkg/dpkg.cfg.d:0644; do
    IFS=: read -r src dir mode <<<"$spec"
    [[ -r $PAYLOADS/$src ]] || die "fix6/7: $src not found (looked in $PAYLOADS)"
    dst=$ROOT$dir/$(basename "$src")
    if [[ -e $dst ]] && cmp -s "$PAYLOADS/$src" "$dst"; then
        ok "fix6/7: ${dst#$ROOT} already up to date"
    else
        VERB=$([[ -e $dst ]] && echo updated || echo installed)
        [[ -d $ROOT$dir ]] || install -d -m 0755 "$ROOT$dir"
        install -m "$mode" -o 0 -g 0 "$PAYLOADS/$src" "$dst"
        ok "fix6/7: $VERB ${dst#$ROOT}"
    fi
done

########################################################################
# Fix 8 — the machine cannot charge while it runs
########################################################################
# A Pyra plugged into a charger loses charge. The bq24297's input current
# limit is never set by anything, so it stays at the 500 mA USB floor the chip
# powers up with. This machine draws about 620 mA at idle, so the battery
# covers the difference and drains with the cable in. Measured: -617 mA out of
# the battery at online=1 with power-good set, down to 21% before anyone
# looked at the right register. One write to max_current, and it charges at
# +476 mA mean over 899 seconds on the same supply and the same cable.
#
# Three things were supposed to set that limit and none of them do.
#
#   /lib/udev/rules.d/charging.rules names twl4030 in every rule that works —
#   the OMAP3/GTA04 charger, not the bq24297 this board has. The rules for the
#   right chip sit beneath them under the vendor's own comment, "this is
#   preparation for the Pyra but neither tested nor complete nor working".
#
#   Because those rules never ran, /dev/usb_max_current is not the symlink
#   they were meant to create. It is an ordinary file, made by the first thing
#   to write it as root — the thermal daemon, which puts its charge-current
#   decision there every poll. Nothing reads it. That half of the daemon has
#   never had an effect on any image.
#
#   The driver parses usb_input_current and adp_input_current out of the
#   device tree at probe and does not apply either.
#
# After a replug the chip's own D+/D- detection overwrites the limit 0.1-0.6 s
# after the plug event (3 A on an adapter, 500 mA when it finds no type), so
# the helper also starts a transient systemd-run job that re-checks it for ten
# seconds.
#
# This writes a rule in /etc/udev/rules.d, and a charging.rules there that
# masks the stock one of the same name in /lib without editing it. Unlike
# fixes 6 and 7 it edits no packaged file, so an upgrade will not silently
# revert it.
#
# It asserts a current rather than detecting one, because nothing here can:
# real BC1.2 detection means driving FORCE_DPDM in the charger's REG07 and
# belongs in the driver. The hardware backstop is VINDPM at 4.36 V. The
# default is 2000000, which is what this board's device tree already calls
# adp_input_current.
#
# It deliberately keeps the thermal daemon's charge ladder away from the
# working knob. That ladder reads the fuel gauge's die and caps at 500 mA
# above 44 C, and a Pyra idles with that sensor at 46-47 C. The stock rules'
# symlink is what would connect them, and it is a boot-order race: on
# 2026-10-22 the rule won, and the ladder flapped the limit between 1, 2 and
# 3 A while charging. The mask is what stops that. The pack is protected by
# the charger's TS pin, in hardware, either way.

# Emit into a staging root first and install only what differs, so a second
# run of this script writes nothing at all rather than rewriting four
# identical files with new timestamps.
CHARGE_STAGE=$(mktemp -d "${TMPDIR:-/tmp}/pyra-fix8.XXXXXX")
if ! CHARGE_FILES=$("$CHARGE_FIX" --emit-into "$CHARGE_STAGE" 2>&1); then
    rm -rf "$CHARGE_STAGE"
    die "fix8: could not generate the charge-current files:
       $CHARGE_FILES"
fi

# The helper runs under /bin/sh on the device. Check it parses as one here,
# before it goes on the card, rather than at the first plug event.
if ! sh -n "$CHARGE_STAGE/usr/local/sbin/pyra-charge-current-apply" 2>/dev/null; then
    rm -rf "$CHARGE_STAGE"
    die "fix8: the generated charge helper is not valid shell; nothing written"
fi

CHARGE_CHANGED=0
while read -r staged; do
    [[ -n $staged ]] || continue
    rel=${staged#$CHARGE_STAGE}
    dst=$ROOT$rel
    if [[ -e $dst ]] && cmp -s "$staged" "$dst"; then
        ok "fix8: ${rel} already in place"
        continue
    fi
    mkdir -p "$(dirname "$dst")"
    cat "$staged" > "$dst"
    chmod --reference="$staged" "$dst"
    ok "fix8: wrote ${rel}"
    CHARGE_CHANGED=1
done <<<"$CHARGE_FILES"
rm -rf "$CHARGE_STAGE"

if [[ $CHARGE_CHANGED -eq 1 ]]; then
    ok "fix8: the card will charge while running instead of draining on the cable"
fi

# ----------------------------------------------------------------------- fix 9
#
# The machine has no sound and never has. Nothing is broken: the TWL6040's four
# output routing controls ship reading Off, and Headset Playback Volume ships
# at its 0,0 floor, so the DACs are not connected to the amplifiers.
#
#   Handsfree Left/Right Playback   Off   -> speakers
#   Headset   Left/Right Playback   Off   -> headphones
#   Headset Playback Volume         0,0
#
# Everything upstream is healthy and always was — the card enumerates, the PCM
# reaches RUNNING with a moving hw_ptr, pactl shows three unmuted sinks at
# 0.00 dB. The samples were arriving on time at a disconnected DAC.
#
# The source is /var/lib/alsa/asound.state, which shipped holding that silence
# and is replayed on every boot. There is no UCM profile for this card to
# override it, and alsa-state.service is inactive, so nothing ever re-captured
# it; one bad snapshot has survived every boot since the image was built.
#
# This installs a udev rule numbered 95-, above the stock 90-alsa-restore, so
# it has the last word over that state file rather than depending on it.
#
# It sets the four routes but deliberately does NOT set Handsfree Playback
# Volume: that control belongs to pyra_volumed, which reads the encoder wheel
# on palmas-gpadc and writes Handsfree only. It sets a volume and never sets a
# route, which is why the wheel appeared dead — it was moving the speaker level
# behind a switched-off amplifier. Headset Playback Volume has no daemon behind
# it (the wheel does not reach the headphones at all) and is lifted only when
# found at zero, so a value the user chose survives.

AUDIO_STAGE=$(mktemp -d "${TMPDIR:-/tmp}/pyra-fix9.XXXXXX")
if ! AUDIO_FILES=$("$AUDIO_FIX" --emit-into "$AUDIO_STAGE" 2>&1); then
    rm -rf "$AUDIO_STAGE"
    die "fix9: could not generate the audio routing files:
       $AUDIO_FILES"
fi

# The helper runs under /bin/sh on the device, from udev. Check it parses as
# one here, before it goes on the card.
if ! sh -n "$AUDIO_STAGE/usr/local/sbin/pyra-audio-route-apply" 2>/dev/null; then
    rm -rf "$AUDIO_STAGE"
    die "fix9: the generated audio helper is not valid shell; nothing written"
fi

AUDIO_CHANGED=0
while read -r staged; do
    [[ -n $staged ]] || continue
    rel=${staged#$AUDIO_STAGE}
    dst=$ROOT$rel
    if [[ -e $dst ]] && cmp -s "$staged" "$dst"; then
        ok "fix9: ${rel} already in place"
        continue
    fi
    mkdir -p "$(dirname "$dst")"
    cat "$staged" > "$dst"
    chmod --reference="$staged" "$dst"
    ok "fix9: wrote ${rel}"
    AUDIO_CHANGED=1
done <<<"$AUDIO_FILES"
rm -rf "$AUDIO_STAGE"

if [[ $AUDIO_CHANGED -eq 1 ]]; then
    ok "fix9: the card will have sound on speakers and headphones from first boot"
fi

# ---------------------------------------------------------------------- fix 10
#
# On some boots the desktop comes up silent even with fix 9 applied, and stays
# silent for the whole session. Measured on the hardware it hit 2 of the 6
# boots on record:
#
#   15:59:38  card (L15) registers
#   15:59:45  user@105 — the lightdm greeter — starts
#   15:59:52  greeter pulseaudio STARTED, holding hw:CARD=L15
#   15:59:59  user@1000 starts
#   16:00:00  session pulseaudio FAILS: device busy
#   16:00:14  greeter pulseaudio stops — fourteen seconds too late
#
# The greeter runs a PulseAudio of its own, and pyra.pa opens the codec as a
# raw ALSA device with module-alsa-sink, which is an exclusive open. Whichever
# instance arrives first owns the card. When the greeter wins, the session
# daemon fails to load the sink, both remap sinks fail behind it, and the
# session is left on the silent auto_null fallback. PulseAudio never retries.
#
# The card cannot be shared instead: module-udev-detect would arbitrate it
# properly but cannot give the 4-channel open the Speakers/Headphones split
# depends on. So the second claimant is removed rather than taught to share.
# A login greeter on a handheld has no use for audio; the only usual consumer
# is an accessibility reader at the login prompt, which this image does not
# run. pyra-greeter-audio.sh --undo puts it back.
#
# ConditionUser=!lightdm is evaluated by each user's own systemd instance
# against the user it runs as, so one file in /etc/systemd/user skips the unit
# for the greeter and leaves every other user alone. It shadows the packaged
# unit in /usr/lib rather than editing it, so an upgrade will not revert it.

GREETER_STAGE=$(mktemp -d "${TMPDIR:-/tmp}/pyra-fix10.XXXXXX")
if ! GREETER_FILES=$("$GREETER_FIX" --emit-into "$GREETER_STAGE" 2>&1); then
    rm -rf "$GREETER_STAGE"
    die "fix10: could not generate the greeter drop-ins:
       $GREETER_FILES"
fi

GREETER_CHANGED=0
while read -r staged; do
    [[ -n $staged ]] || continue
    rel=${staged#$GREETER_STAGE}
    dst=$ROOT$rel
    if [[ -e $dst ]] && cmp -s "$staged" "$dst"; then
        ok "fix10: ${rel} already in place"
        continue
    fi
    mkdir -p "$(dirname "$dst")"
    cat "$staged" > "$dst"
    chmod --reference="$staged" "$dst"
    ok "fix10: wrote ${rel}"
    GREETER_CHANGED=1
done <<<"$GREETER_FILES"
rm -rf "$GREETER_STAGE"

if [[ $GREETER_CHANGED -eq 1 ]]; then
    ok "fix10: the greeter will not take the sound card from the session"
fi

# ---------------------------------------------------------------------- fix 11
#
# The DDK's udev rule runs `pvrsrvctl --start` on the pvrsrvkm *module* add
# event, which the kernel sends before the driver probes, so it races the
# creation of /dev/dri/card2. Measured: 4 of 10 loads came up with the SGX
# services initialised; the rest left every GL program failing with "Couldn't
# connect to services" until pvrsrvctl was run by hand. The fix starts them on
# the add event of the pvr DRM card instead, which comes after the services
# core is up, with the node already created. 20 of 20 loads, and the boot path,
# came up initialised. It shadows the DDK's rule by name from /etc/udev/rules.d
# rather than editing it.

SGX_STAGE=$(mktemp -d "${TMPDIR:-/tmp}/pyra-fix11.XXXXXX")
if ! SGX_FILES=$("$SGX_FIX" --emit-into "$SGX_STAGE" 2>&1); then
    rm -rf "$SGX_STAGE"
    die "fix11: could not generate the SGX init rule:
       $SGX_FILES"
fi

SGX_CHANGED=0
while read -r staged; do
    [[ -n $staged ]] || continue
    rel=${staged#$SGX_STAGE}
    dst=$ROOT$rel
    if [[ -e $dst ]] && cmp -s "$staged" "$dst"; then
        ok "fix11: ${rel} already in place"
        continue
    fi
    mkdir -p "$(dirname "$dst")"
    cat "$staged" > "$dst"
    chmod --reference="$staged" "$dst"
    ok "fix11: wrote ${rel}"
    SGX_CHANGED=1
done <<<"$SGX_FILES"
rm -rf "$SGX_STAGE"

if [[ $SGX_CHANGED -eq 1 ]]; then
    ok "fix11: GL will find the SGX services up on every boot, not about half of them"
fi

# ---------------------------------------------------------------------- fix 12
#
# The volume wheel is a tapered pot, and pyra-hacks' pyra_volumed reads it as
# a linear one into a control that is already in dB, so the lower half of the
# wheel is silent and the rest is too steep. This installs a replacement that
# maps the wheel through its measured taper. It is C, and this script builds
# nothing, so it goes on the card as source: on its first start the unit's
# runner compiles it with the image's own gcc (it needs only libc6-dev), and
# falls back to the packaged daemon if that fails. The package is untouched;
# a drop-in points its unit at the runner.

#
# Fix 26's pyra-hacks fork carries the same calibrated daemon in the package,
# and pyra-settings reads and writes the config only the fork's reads. With fix
# 26 installing, fix 12 stands aside: it writes nothing and removes what an
# earlier run wrote, so the packaged unit runs the fork's binary.
WHEEL_PATHS="/etc/systemd/system/pyra_volumed.service.d/calibrated.conf /usr/local/sbin/pyra-volumed-run
             /usr/local/bin/pyra_volumed /usr/local/src/pyra-volumed/pyra_volumed.c"
if [[ $SETTINGS_MODE == file ]]; then
    WHEEL_GONE=0
    for x in $WHEEL_PATHS; do
        [[ -e $ROOT$x ]] && { rm -f -- "$ROOT$x"; WHEEL_GONE=1; }
    done
    rmdir -- "$ROOT/etc/systemd/system/pyra_volumed.service.d" "$ROOT/usr/local/src/pyra-volumed" 2>/dev/null || true
    if [[ $WHEEL_GONE -eq 1 ]]; then
        ok "fix12: removed its files; the pyra-hacks fork (fix 26) carries the calibrated wheel"
    else
        ok "fix12: left to the pyra-hacks fork (fix 26), which carries the calibrated wheel"
    fi
else
WHEEL_STAGE=$(mktemp -d "${TMPDIR:-/tmp}/pyra-fix12.XXXXXX")
if ! WHEEL_FILES=$("$WHEEL_FIX" --emit-into "$WHEEL_STAGE" 2>&1); then
    rm -rf "$WHEEL_STAGE"
    die "fix12: could not generate the volume-wheel files:
       $WHEEL_FILES"
fi
[[ -x $ROOT/usr/bin/cc || -x $ROOT/usr/bin/gcc ]] ||
    warn "fix12: no gcc on the card; the packaged pyra_volumed will run until it is installed"
[[ -r $ROOT/usr/include/sound/asound.h ]] ||
    warn "fix12: no <sound/asound.h> on the card (libc6-dev / linux-libc-dev); the build will fail and fall back"

WHEEL_CHANGED=0
while read -r staged; do
    [[ -n $staged ]] || continue
    rel=${staged#$WHEEL_STAGE}
    dst=$ROOT$rel
    if [[ -e $dst ]] && cmp -s "$staged" "$dst"; then
        ok "fix12: ${rel} already in place"
        continue
    fi
    mkdir -p "$(dirname "$dst")"
    cat "$staged" > "$dst"
    chmod --reference="$staged" "$dst"
    ok "fix12: wrote ${rel}"
    WHEEL_CHANGED=1
done <<<"$WHEEL_FILES"
rm -rf "$WHEEL_STAGE"

if [[ $WHEEL_CHANGED -eq 1 ]]; then
    ok "fix12: the volume wheel will be built on first boot and map evenly in dB"
fi
fi

# ---------------------------------------------------------------------- fix 13
#
# Every Qt5 program renders nothing on this image. The SGX blob ships its GLES2
# as libGLESv2.so.1; Qt links glvnd's libGLESv2.so.2, which has no vendor for
# the blob's EGL context, so every GL call is a stub and nothing logs an error.
# pyra-gles runs a program with a one-symlink shim in front of glvnd. It is per
# program on purpose: a system-wide shim would hand the blob GLES2 programs
# that need glvnd's fallback. Nothing in the image's menus links Qt, so there
# is no launcher to wrap; this puts the wrapper on the path. docs/qt-gles.md.

GLES_DST=$ROOT/usr/local/bin/pyra-gles
if [[ -e $GLES_DST ]] && cmp -s "$GLES_SRC" "$GLES_DST"; then
    ok "fix13: /usr/local/bin/pyra-gles already in place"
else
    mkdir -p "$ROOT/usr/local/bin"
    cat "$GLES_SRC" > "$GLES_DST"
    chmod 0755 "$GLES_DST"
    chown 0:0 "$GLES_DST"
    ok "fix13: wrote /usr/local/bin/pyra-gles"
fi

# ---------------------------------------------------------------------- fix 14
#
# Some boots sit in the initramfs for 70-126 s before mounting root, with
# nothing on screen (docs/troubleshooting.md, "Root mounts a minute or two
# late"). Two init-top hooks fix the two causes: pyra-fw-nofallback stops the
# USB ethernet adapter's 60 s wait for firmware that is not there, and
# pyra-settle-nudge wakes a `udevadm settle` that slept through the end of the
# queue (the cause patches/0048 fixes in our kernels, but not in the stock one
# this card boots). A hook only runs once it is in the initrd, so each kernel's
# initrd is rebuilt in a chroot by the image's own update-initramfs, exactly as
# pyra-install-helpers.sh does on the device. An initrd that already lists both
# hooks and is newer than both is left alone, so a second run changes nothing.

HOOK_DIR=$ROOT/etc/initramfs-tools/scripts/init-top
mkdir -p "$HOOK_DIR"
for h in $HOOKS; do
    if [[ -e $HOOK_DIR/$h ]] && cmp -s "$HOOK_SRC/$h" "$HOOK_DIR/$h"; then
        ok "fix14: /etc/initramfs-tools/scripts/init-top/$h already in place"
    else
        cat "$HOOK_SRC/$h" > "$HOOK_DIR/$h"
        chmod 0755 "$HOOK_DIR/$h"
        chown 0:0 "$HOOK_DIR/$h"
        ok "fix14: wrote /etc/initramfs-tools/scripts/init-top/$h"
    fi
done
if [[ $GROW_ON_BOOT == yes ]]; then
    for g in "${GROW_FILES[@]}"; do
        dst=$ROOT/${g%%:*}
        src=$PAYLOADS/${g#*:}
        if [[ -e $dst ]] && cmp -s "$src" "$dst"; then
            ok "grow-on-boot: /${g%%:*} already in place"
        else
            mkdir -p "$(dirname "$dst")"
            install -m 0755 -o 0 -g 0 "$src" "$dst"
            ok "grow-on-boot: wrote /${g%%:*}"
        fi
    done
fi
GROW_NOTE=
[[ $GROW_ON_BOOT == yes ]] && GROW_NOTE=" and pyra-grow-root"

initrd_has_hooks() {    # /boot/initrd.img-REL (chroot path) -> true when current
    local h list
    list=$(in_chroot lsinitramfs "$1" 2>/dev/null) || return 1
    for h in $HOOKS; do
        [[ $HOOK_DIR/$h -nt $ROOT$1 ]] && return 1
        grep -qx "scripts/init-top/$h" <<<"$list" || return 1
    done
    if [[ $GROW_ON_BOOT == yes ]]; then
        for g in "${GROW_FILES[@]}"; do
            [[ $ROOT/${g%%:*} -nt $ROOT$1 ]] && return 1
        done
        grep -qx "scripts/local-premount/pyra-grow-root" <<<"$list" || return 1
        grep -qx "usr/sbin/pyra-grow-root" <<<"$list" || return 1
        grep -qx "usr/sbin/sfdisk" <<<"$list" || return 1
    fi
    return 0
}

CHROOT_MOUNTS=()
chroot_unmount() {
    local m
    for m in "${CHROOT_MOUNTS[@]}"; do umount "$m" 2>/dev/null || umount -l "$m"; done
    CHROOT_MOUNTS=()
}
chroot_mount() {        # lsinitramfs and update-initramfs want /proc, /sys and /dev
    local d
    [[ ${#CHROOT_MOUNTS[@]} -eq 0 ]] || return 0
    for d in proc sys dev; do
        mountpoint -q "$ROOT/$d" && continue
        mount --bind "/$d" "$ROOT/$d"
        CHROOT_MOUNTS=("$ROOT/$d" "${CHROOT_MOUNTS[@]}")
    done
}

chroot_mount
for initrd in "$ROOT"/boot/initrd.img-*; do
    rel=${initrd#$ROOT/boot/initrd.img-}
    if [[ ! -d $ROOT/lib/modules/$rel ]]; then
        warn "fix14: skipped /boot/initrd.img-$rel (no /lib/modules/$rel to build it from)"
        continue
    fi
    if initrd_has_hooks "/boot/initrd.img-$rel"; then
        ok "fix14: /boot/initrd.img-$rel already has both hooks$GROW_NOTE"
        continue
    fi
    need=$(( $(stat -c %s "$initrd") / 1024 + 2048 ))
    free=$(df -Pk "$ROOT/boot" | awk 'NR==2{print $4}')
    [[ $free -ge $need ]] ||
        die "fix14: $ROOT/boot has ${free} KB free, rebuilding initrd.img-$rel needs about ${need} KB"
    info "fix14: rebuilding /boot/initrd.img-$rel in the chroot (under qemu, most of a minute)"
    if ! out=$(in_chroot update-initramfs -u -k "$rel" 2>&1); then
        rm -f -- "$initrd.new"
        die "fix14: update-initramfs -u -k $rel failed in the chroot:
$out"
    fi
    initrd_has_hooks "/boot/initrd.img-$rel" ||
        die "fix14: /boot/initrd.img-$rel was rebuilt but does not list both hooks$GROW_NOTE"
    ok "fix14: rebuilt /boot/initrd.img-$rel with both hooks$GROW_NOTE"
done
chroot_unmount

# ---------------------------------------------------------------------- fix 15
#
# The Fn keyboard-brightness keys do nothing on 5.6.19-m4-kbdled. That kernel
# declares the keyboard light as an LED (pyra::kbd_backlight), and the command
# funkeymonkey runs for the keys, pyra-scripts' pyra-brightkey.sh, only knows
# /sys/class/backlight/keyboard-backlight. pyra-kbdlight.sh drives the LED in the
# same nine steps, and hands the key to the vendor script when there is no LED,
# so it is right on the stock kernel too and needs no check of which kernel the
# card boots. The keys reach it through /etc/pyrainput.cfg (fix 3 makes it),
# which no package ships, so a pyra-scripts upgrade cannot undo this. The script
# writes the two lines itself, as pyra-install-helpers.sh has it do on a device.
# funkeymonkey-pyrainput 0.1.19 drops those lines at start and only applies them
# on a reload, so a drop-in for pyrainput.service reloads it once at each start
# (pyra-kbdlight.sh --reload says how it avoids killing the daemon).

KBDLIGHT_DST=$ROOT/usr/local/sbin/pyra-kbdlight.sh
if [[ -e $KBDLIGHT_DST ]] && cmp -s "$KBDLIGHT_SRC" "$KBDLIGHT_DST"; then
    ok "fix15: /usr/local/sbin/pyra-kbdlight.sh already up to date"
else
    VERB=$([[ -e $KBDLIGHT_DST ]] && echo updated || echo installed)
    install -m 0755 -o 0 -g 0 "$KBDLIGHT_SRC" "$KBDLIGHT_DST"
    ok "fix15: $VERB /usr/local/sbin/pyra-kbdlight.sh"
fi
while read -r line; do
    case $line in
    *"left alone"*) warn "fix15: ${line#pyra-kbdlight: }" ;;
    *)              ok "fix15: ${line#pyra-kbdlight: } in /etc/pyrainput.cfg" ;;
    esac
done < <("$KBDLIGHT_SRC" --configure "$ROOT/etc/pyrainput.cfg" 2>&1)
KBDLIGHT_DROPIN=$ROOT/etc/systemd/system/pyrainput.service.d/pyra-kbdlight.conf
if [[ -e $KBDLIGHT_DROPIN ]] && cmp -s "$KBDLIGHT_DROPIN_SRC" "$KBDLIGHT_DROPIN"; then
    ok "fix15: pyrainput.service.d/pyra-kbdlight.conf already up to date"
else
    VERB=$([[ -e $KBDLIGHT_DROPIN ]] && echo updated || echo installed)
    install -d -m 0755 -o 0 -g 0 "$(dirname "$KBDLIGHT_DROPIN")"
    install -m 0644 -o 0 -g 0 "$KBDLIGHT_DROPIN_SRC" "$KBDLIGHT_DROPIN"
    ok "fix15: $VERB pyrainput.service.d/pyra-kbdlight.conf (reload at start)"
fi

# ---------------------------------------------------------------------- fix 16
#
# ondemand's sampling_down_factor is 1, so the governor drops the clock at the
# first idle sample and work that arrives in bursts pays the ramp back up on
# every unit. 10 takes 23% off burst latency for 5.4% more idle frequency
# (measured 2026-09-13, experiments/governor/README.md; the script's header has
# the numbers and why it sets only this one value). A sysfs write does not
# survive a reboot, so the unit applies it at boot. It is a oneshot that stays
# active: leaving ondemand resets the tunable (pyra-cpu-pin's header), and
# `systemctl restart` puts it back. Every kernel here, the stock one included,
# boots on ondemand; on any other governor the unit's condition skips it and
# the script exits 0, so it cannot fail the boot. Same two files, same paths
# as pyra-install-helpers.sh, which enables it the same way online.

GOVTUNE_DST=$ROOT/usr/local/sbin/pyra-governor-tune.sh
GOVTUNE_UNIT=$ROOT/etc/systemd/system/pyra-governor-tune.service
if [[ -e $GOVTUNE_DST ]] && cmp -s "$GOVTUNE_SRC" "$GOVTUNE_DST"; then
    ok "fix16: ${GOVTUNE_DST#$ROOT} already up to date"
else
    VERB=$([[ -e $GOVTUNE_DST ]] && echo updated || echo installed)
    install -m 0755 -o 0 -g 0 "$GOVTUNE_SRC" "$GOVTUNE_DST"
    ok "fix16: $VERB ${GOVTUNE_DST#$ROOT}"
fi
if [[ -e $GOVTUNE_UNIT ]] && cmp -s "$GOVTUNE_UNIT_SRC" "$GOVTUNE_UNIT"; then
    ok "fix16: ${GOVTUNE_UNIT#$ROOT} already up to date"
else
    VERB=$([[ -e $GOVTUNE_UNIT ]] && echo updated || echo installed)
    install -m 0644 -o 0 -g 0 "$GOVTUNE_UNIT_SRC" "$GOVTUNE_UNIT"
    ok "fix16: $VERB ${GOVTUNE_UNIT#$ROOT}"
fi
if [[ -L $WANTS/pyra-governor-tune.service ]]; then
    ok "fix16: already enabled in multi-user.target"
else
    ln -sf /etc/systemd/system/pyra-governor-tune.service \
           "$WANTS/pyra-governor-tune.service"
    ok "fix16: enabled in multi-user.target"
fi

# ---------------------------------------------------------------------- fix 17
#
# The audio DSP (AESS) path needs its own PulseAudio script, and the packaged
# pyra.pa is right only for the direct McPDM link: load the wrong one and the
# session gets auto_null, the "dummy output". Which one is right depends on
# the kernel that booted, so a file in /etc cannot choose. The daemon.conf
# that selects pyra-aess.pa sits behind a link into /run, which starts empty;
# pyra-audio-select.service fills it before the display manager on an AESS
# kernel (5.6.19-m4-kbdled) and leaves it dangling on any other, where
# PulseAudio skips it and the packaged pyra.conf and pyra.pa apply untouched.
# So on the stock 5.6.19-pyradef (slot l0), the stock audio is what plays. docs/audio.md, "Two paths, chosen by the kernel".
#
# Two of the files go in /usr/share/pulseaudio/alsa-mixer/paths, the only
# place PulseAudio 17 reads a profile set's paths from. The pulseaudio package
# owns that directory but not these files, and dpkg replaces or removes only
# files it owns, so an upgrade leaves them alone and they need no guard like
# fixes 6 and 7. Fix 9's helper sets the DSP mixers this path plays through;
# the paths carry no volume element, so the wheel (fix 12) is untouched.

while read -r src dir mode; do
    dst=$ROOT$dir/$(basename "$src")
    if [[ -e $dst ]] && cmp -s "$PAYLOADS/$src" "$dst"; then
        ok "fix17: ${dst#$ROOT} already up to date"
        continue
    fi
    VERB=$([[ -e $dst ]] && echo updated || echo installed)
    install -d -m 0755 "$ROOT$dir"
    install -m "$mode" -o 0 -g 0 "$PAYLOADS/$src" "$dst"
    ok "fix17: $VERB ${dst#$ROOT}"
done <<<"$AUDIOSEL_FILES"
LINKOUT=$("$AUDIOSEL_SRC" --link "$ROOT" 2>&1) ||
    die "fix17: could not make the daemon.conf.d link:
       $LINKOUT"
while read -r line; do
    case $line in
    same*) ok "fix17: link already in place: $(echo ${line#same})" ;;
    *)     ok "fix17: $(echo $line)" ;;
    esac
done <<<"$LINKOUT"
if [[ -L $WANTS/pyra-audio-select.service ]]; then
    ok "fix17: already enabled in multi-user.target"
else
    ln -sf /etc/systemd/system/pyra-audio-select.service \
           "$WANTS/pyra-audio-select.service"
    ok "fix17: enabled in multi-user.target"
fi

# ---------------------------------------------------------------------- fix 18
#
# The built-in keyboard can go dead with nothing logged. The TCA8418 holds its
# interrupt line asserted while it has events queued, the device tree calls
# the line edge triggered, and a key that lands between the driver's last
# FIFO read and its acknowledge leaves the line asserted with no new edge to
# come. patches/0006 fixes it in the kernel fix 19 installs; the stock
# 5.6.19-pyradef, which a card booted on l0 runs, does not carry it. pyra-keypad-rescue drains the queue and clears
# the status over i2c, run by hand from ssh or the touchscreen. A manual tool:
# no unit, nothing enabled. docs/troubleshooting.md, "Getting the keyboard
# back without that kernel".
#
# It needs i2cget and i2cset. The vendor image ships i2c-tools; prep installs
# no packages, so it only warns if an image lacks them.

KEYPAD_DST=$ROOT/usr/local/sbin/pyra-keypad-rescue
if [[ -e $KEYPAD_DST ]] && cmp -s "$KEYPAD_SRC" "$KEYPAD_DST"; then
    ok "fix18: ${KEYPAD_DST#$ROOT} already up to date"
else
    VERB=$([[ -e $KEYPAD_DST ]] && echo updated || echo installed)
    install -d -m 0755 "$ROOT/usr/local/sbin"
    install -m 0755 -o 0 -g 0 "$KEYPAD_SRC" "$KEYPAD_DST"
    ok "fix18: $VERB ${KEYPAD_DST#$ROOT}"
fi
for t in i2cget i2cset; do
    [[ -x $ROOT/usr/sbin/$t ]] ||
        warn "fix18: the image has no /usr/sbin/$t; pyra-keypad-rescue needs i2c-tools (apt install i2c-tools on the device)"
done

# ---------------------------------------------------------------------- fix 19
#
# The image boots the stock 5.6.19-pyradef, which has none of the kernel fixes:
# suspend, the nubs after resume, the keyboard (patches/0006), the jack, AESS
# audio, the keyboard light as an LED. The shipped kernel, 5.6.19-m4-kbdled,
# carries them (docs/building.md, "Which kernel ships"). Fix 19 installs it
# into user.cfg slot l5 and makes l5 the base, so the card boots it from the
# first boot; the distro kernel stays in linux.cfg as l0.
#
# The install is pyra-install-debug-kernel.sh, run in the chroot exactly as on
# the device, so there is one implementation of it: it guards /lib, depmod's
# the tree, writes the M4 modprobe.d blacklist before the initrd, builds the
# initrd (with fix 14's hooks, which are in place by now) and copies the stock
# append line into the entry. pyra-boot-kernel.sh then names l5 the base and
# makes it the default. Prep installs both scripts on every run: they are how
# a user changes kernels later.
#
# Fallback: a kernel that never reaches userspace can't be undone from the
# device. Put the card in a PC and change `default l5` to `default l0` in
# extlinux.conf on p1 (docs/troubleshooting.md, "The card does not boot
# after prep installed the kernel").

for s in "$KINSTALL_SRC" "$KBOOT_SRC"; do
    dst=$ROOT/usr/local/sbin/$(basename "$s")
    if [[ -e $dst ]] && cmp -s "$s" "$dst"; then
        ok "fix19: ${dst#$ROOT} already up to date"
    else
        VERB=$([[ -e $dst ]] && echo updated || echo installed)
        install -d -m 0755 "$ROOT/usr/local/sbin"
        install -m 0755 -o 0 -g 0 "$s" "$dst"
        ok "fix19: $VERB ${dst#$ROOT}"
    fi
done

EXTDIR=$ROOT/boot/extlinux
KMOD=$ROOT/usr/lib/modules/$KERNEL_REL
M4_CONF=$ROOT/etc/modprobe.d/pyra-m4-noautoboot.conf
slot_linux=$(awk -v want="label $KERNEL_SLOT" '$0 == want {f=1; next} /^label /{f=0}
    f && /^[[:space:]]*linux /{print $2; exit}' "$EXTDIR/user.cfg" 2>/dev/null || true)
# Installed means: the entry boots it, its files are there, the image is
# this tarball's, and a kernel with omap_remoteproc has the blacklist.
current=no
if [[ $slot_linux == "/vmlinuz-$KERNEL_REL" && -f $ROOT/boot/initrd.img-$KERNEL_REL && -d $KMOD ]] &&
   tar xzOf "$KERNEL_FILE" "./boot/vmlinuz-$KERNEL_REL" | cmp -s - "$ROOT/boot/vmlinuz-$KERNEL_REL"; then
    current=yes
    if find "$KMOD" -name 'omap_remoteproc.ko*' | grep -q . &&
       ! grep -qsx 'blacklist omap_remoteproc' "$M4_CONF"; then
        current=no
    fi
fi
if [[ $current == yes ]]; then
    ok "fix19: $KERNEL_REL is already installed in slot $KERNEL_SLOT"
else
    cp -- "$KERNEL_FILE" "$STAGED_KERNEL"
    chroot_mount
    info "fix19: installing $KERNEL_REL in the chroot (under qemu, a few minutes)"
    if ! out=$(in_chroot /usr/local/sbin/pyra-install-debug-kernel.sh \
            --slot "$KERNEL_SLOT" "${STAGED_KERNEL#$ROOT}" 2>&1); then
        die "fix19: pyra-install-debug-kernel.sh failed in the chroot:
$out"
    fi
    rm -f -- "$STAGED_KERNEL"
    ok "fix19: installed $KERNEL_REL into slot $KERNEL_SLOT, with its initrd"
fi
if grep -qsx 'blacklist omap_remoteproc' "$M4_CONF"; then
    ok "fix19: ${M4_CONF#$ROOT} keeps the M4s from starting at boot"
elif find "$KMOD" -name 'omap_remoteproc.ko*' | grep -q .; then
    die "fix19: $KERNEL_REL has omap_remoteproc but ${M4_CONF#$ROOT} was not written"
fi

base=$(tr -dc 'a-z0-9' 2>/dev/null < "$EXTDIR/pyra-base-label" || true)
def=$(awk '/^[[:space:]]*default /{print $2; exit}' "$EXTDIR/extlinux.conf")
if [[ $base == "$KERNEL_SLOT" && $def == "$KERNEL_SLOT" ]]; then
    ok "fix19: $KERNEL_SLOT is already the base and the default"
else
    chroot_mount
    in_chroot /usr/local/sbin/pyra-boot-kernel.sh base "$KERNEL_SLOT" --quiet ||
        die "fix19: pyra-boot-kernel.sh could not make $KERNEL_SLOT the base"
    in_chroot /usr/local/sbin/pyra-boot-kernel.sh stock --quiet ||
        die "fix19: pyra-boot-kernel.sh could not make $KERNEL_SLOT the default"
    ok "fix19: the card boots $KERNEL_REL ($KERNEL_SLOT is the base and the default; l0 is the stock kernel)"
fi
chroot_unmount

# ---------------------------------------------------------------------- fix 20
#
# On battery, MATE's power manager takes the keyboard light over: at every
# power change it replaces the level with half of its own 100 %, dims that by
# 75 % when idle, and puts its 50 % back at the next touch, so a level set with
# the Fn keys (fix 15) or an applet lasts until the next idle period. All of it
# hangs on kbd-backlight-battery-reduce (true by default); on AC the same steps
# hang on idle-dim-ac, false by default and in the image. A system override
# sets it false, so a user's own gsettings value still wins (measured
# 2026-10-31, docs/verification-log.md). The override needs the schemas
# recompiled; dpkg's glib trigger recompiles them with it after any package
# change, so no package can undo it.

KBDMATE_DST=$ROOT/$SCHEMA_DIR/$(basename "$KBDMATE_SRC")
if [[ -e $KBDMATE_DST ]] && cmp -s "$KBDMATE_SRC" "$KBDMATE_DST" &&
   [[ $ROOT/$SCHEMA_DIR/gschemas.compiled -nt $KBDMATE_DST ]]; then
    ok "fix20: ${KBDMATE_DST#$ROOT} already up to date"
else
    VERB=$([[ -e $KBDMATE_DST ]] && echo updated || echo installed)
    install -m 0644 -o 0 -g 0 "$KBDMATE_SRC" "$KBDMATE_DST"
    in_chroot glib-compile-schemas --strict "/$SCHEMA_DIR" ||
        die "fix20: glib-compile-schemas rejected the schemas with the override in place"
    ok "fix20: $VERB ${KBDMATE_DST#$ROOT} and recompiled the schemas"
fi
# Read back through the compiled schemas, with no user database in the way.
KBDMATE_VAL=$(in_chroot env GSETTINGS_BACKEND=memory \
    gsettings get org.mate.power-manager kbd-backlight-battery-reduce 2>/dev/null || true)
[[ $KBDMATE_VAL == false ]] ||
    die "fix20: kbd-backlight-battery-reduce reads '$KBDMATE_VAL' after the override, not false"
ok "fix20: MATE leaves the keyboard light alone on battery (kbd-backlight-battery-reduce false)"

# ---------------------------------------------------------------------- fix 21
#
# The SGX driver's X11 window system closes each buffer's dma-buf descriptor
# twice: libxcb closes it after sending it to X, and buffer destruction closes
# the stored number again. Whatever file got that number in between loses its
# descriptor; in Ship of Harkinian that was the log in nearly every run and once
# a save file. pyra-wsegl-fdfix.sh turns the second close() into two Thumb NOPs,
# checked against the stock and fixed SHA-256s, keeps the stock file as
# libpvrDRI3WSEGL.so.stock and replaces the library by rename. It goes onto
# the card too, for its status and rollback. dri3wsegl-pyra owns the library,
# so a reinstall of that package puts the stock build back; a dpkg post-invoke
# hook runs pyra-wsegl-guard after every package run, which re-patches it, warns
# on every run about a build it doesn't know, and leaves a rolled-back card
# alone.

if out=$("$WSEGL_FIX" --root "$ROOT" install 2>&1); then
    case $out in
    already*) ok "fix21: /usr/lib/libpvrDRI3WSEGL.so already patched" ;;
    *)        ok "fix21: patched /usr/lib/libpvrDRI3WSEGL.so (no double close); stock kept as libpvrDRI3WSEGL.so.stock" ;;
    esac
else
    die "fix21: pyra-wsegl-fdfix.sh could not patch the library:
$out"
fi
for spec in pyra-wsegl-fdfix.sh:/usr/local/sbin:0755 \
            pyra-wsegl-guard:/usr/local/sbin:0755 \
            etc/dpkg/dpkg.cfg.d/pyra-wsegl-guard:/etc/dpkg/dpkg.cfg.d:0644; do
    IFS=: read -r src dir mode <<<"$spec"
    [[ -r $PAYLOADS/$src ]] || die "fix21: $src not found (looked in $PAYLOADS)"
    dst=$ROOT$dir/$(basename "$src")
    if [[ -e $dst ]] && cmp -s "$PAYLOADS/$src" "$dst"; then
        ok "fix21: ${dst#$ROOT} already up to date"
    else
        VERB=$([[ -e $dst ]] && echo updated || echo installed)
        [[ -d $ROOT$dir ]] || install -d -m 0755 "$ROOT$dir"
        install -m "$mode" -o 0 -g 0 "$PAYLOADS/$src" "$dst"
        ok "fix21: $VERB ${dst#$ROOT}"
    fi
done

# ---------------------------------------------------------------------- fix 22
#
# MATE's brightness applet and its idle dimming both find the keyboard light
# first on the stock kernel, so the image ships MATE's screen dimming off and
# no brightness slider (procedure.md section 8). pyra-backlight names each
# device: its applet (on a new user's panel, below) sets the screen
# and keyboard light, and pyra-idle-dim, a user service its postinst enables
# for every user, dims the screen after org.mate.session idle-delay. The image's
# dpkg installs it in the chroot; that run fires the dpkg hooks of fixes 6, 7
# and 21, which find nothing to do. Installed means that version, configured.

if [[ $BACKLIGHT_MODE == file ]]; then
    have=$(in_chroot dpkg-query -W -f='${Version} ${db:Status-Abbrev}' pyra-backlight 2>/dev/null || true)
    if [[ $have == "$BL_VER ii"* ]]; then
        ok "fix22: pyra-backlight $BL_VER already installed"
    else
        chroot_mount
        info "fix22: installing pyra-backlight $BL_VER${BL_WITH:+ and $GIR_PKG} with the image's dpkg"
        if ! out=$(in_chroot dpkg -i "${BL_WITH[@]}" "$BL_DEB" 2>&1); then
            die "fix22: dpkg -i failed in the chroot:
$out"
        fi
        chroot_unmount
        ok "fix22: installed pyra-backlight $BL_VER (was: ${have:-not installed})"
    fi
    rm -f -- "$STAGED_BACKLIGHT" ${STAGED_GIR:+"$STAGED_GIR"}
    BL_WANTS=$ROOT/etc/systemd/user/default.target.wants/pyra-idle-dim.service
    [[ -L $BL_WANTS ]] || die "fix22: pyra-idle-dim.service is not enabled for users (no ${BL_WANTS#$ROOT})"
    ok "fix22: pyra-idle-dim.service is enabled for every user"
fi

# The default panel. MATE builds a user's panel from org.mate.panel
# default-layout at the first login, when the panel has no settings of its own
# (the vendor image has none for pyra). The vendor's override sets 'pyra'; ours
# sorts after it and names the same layout with the brightness applet added,
# right-stuck next to the notification area. Only with pyra-backlight
# installed: a layout naming a missing applet makes the panel complain at the
# first login. A user who has logged in keeps their own panel.
PANEL_LAYOUT_DST=$ROOT/usr/share/mate-panel/layouts/$(basename "$PANEL_LAYOUT_SRC")
PANEL_OVERRIDE_DST=$ROOT/$SCHEMA_DIR/$(basename "$PANEL_OVERRIDE_SRC")
if in_chroot dpkg-query -W -f='${db:Status-Abbrev}' pyra-backlight 2>/dev/null | grep -q '^ii'; then
    if cmp -s "$PANEL_LAYOUT_SRC" "$PANEL_LAYOUT_DST" && cmp -s "$PANEL_OVERRIDE_SRC" "$PANEL_OVERRIDE_DST" &&
       [[ $ROOT/$SCHEMA_DIR/gschemas.compiled -nt $PANEL_OVERRIDE_DST ]]; then
        ok "fix22: the default panel layout is already up to date"
    else
        install -m 0644 -o 0 -g 0 "$PANEL_LAYOUT_SRC" "$PANEL_LAYOUT_DST"
        install -m 0644 -o 0 -g 0 "$PANEL_OVERRIDE_SRC" "$PANEL_OVERRIDE_DST"
        in_chroot glib-compile-schemas --strict "/$SCHEMA_DIR" ||
            die "fix22: glib-compile-schemas rejected the schemas with the panel override in place"
        ok "fix22: installed the default panel layout and recompiled the schemas"
    fi
    PANEL_VAL=$(in_chroot env GSETTINGS_BACKEND=memory \
        gsettings get org.mate.panel default-layout 2>/dev/null || true)
    [[ $PANEL_VAL == "'pyra-backlight'" ]] ||
        die "fix22: org.mate.panel default-layout reads $PANEL_VAL after the override, not 'pyra-backlight'"
    ok "fix22: a new user's panel has the brightness applet next to the notification area"
else
    warn "fix22: pyra-backlight not installed; no brightness applet or idle dimmer"
    if [[ -e $PANEL_OVERRIDE_DST || -e $PANEL_LAYOUT_DST ]]; then
        rm -f -- "$PANEL_OVERRIDE_DST" "$PANEL_LAYOUT_DST"
        in_chroot glib-compile-schemas --strict "/$SCHEMA_DIR" ||
            die "fix22: glib-compile-schemas failed after removing the panel override"
        ok "fix22: removed the default panel layout, which names the missing applet"
    fi
fi

# ---------------------------------------------------------------------- fix 23
#
# The vendor image ships its ssh host keys and its machine-id, the same on
# every card written from it: anyone holding one card's private keys can pose
# as any other, and the machine-id (which network stacks can derive a DHCP
# client ID from) is the same on every card on a network. Fix 23 removes the
# vendor's and lets the first boot make the card's own. Debian's ssh.service
# does not make keys: its `sshd -t` fails with none. openssh-server's
# sshd-keygen.service would, but only on a systemd first boot
# (ConditionFirstBoot), and an empty /etc/machine-id is not one (machine-id(5)
# rule 4; skipped on a release card's first boot, 2026-11-19).
# pyra-ssh-hostkeys.service runs ssh-keygen -A before sshd on a card with no
# host key. An empty /etc/machine-id makes systemd write a new one on the next
# boot, with no first-boot steps. systemd-firstboot.service (it prompts on tty1
# for locale, keymap, timezone and root password) is masked anyway, in case a
# card ever boots with the file missing or `uninitialized`, which is a first
# boot.
#
# Only the vendor's are removed, recognised by the pins below (the SHA-256 of
# each public key's blob, and the machine-id itself), so a card that has booted
# since keeps its own across a re-run. --release removes whatever is there.
# After a card's first boot its host key differs from any other vendor card's
# at the same address, so ssh warns once (procedure.md section 4).
# Runs after fixes 19, 20 and 22, whose chroot runs could make keys.

VENDOR_HOSTKEY_SHA256=(
    8afea21d337129e9dd867412655b2ae64b77e31902ac828a586563e196d23adc   # rsa
    a8f167d3f1130406814faf10587f05e39cf4ab1bb822c7d15e80775f3071b560   # ecdsa
    945bc5a69d4c491903bd749a9e2455d9ee0cb1dcd1a237a0c60324757067abbe   # ed25519
)
VENDOR_MACHINE_ID=79a963ec48d841ac8059acf6d6c75649

HOSTKEYS_UNIT=$ROOT/etc/systemd/system/pyra-ssh-hostkeys.service
if [[ -e $HOSTKEYS_UNIT ]] && cmp -s "$HOSTKEYS_UNIT_SRC" "$HOSTKEYS_UNIT"; then
    ok "fix23: ${HOSTKEYS_UNIT#$ROOT} already up to date"
else
    install -m 0644 -o 0 -g 0 "$HOSTKEYS_UNIT_SRC" "$HOSTKEYS_UNIT"
    ok "fix23: installed ${HOSTKEYS_UNIT#$ROOT}"
fi
if [[ -L $WANTS/pyra-ssh-hostkeys.service ]]; then
    ok "fix23: pyra-ssh-hostkeys.service already enabled in multi-user.target"
else
    ln -sf /etc/systemd/system/pyra-ssh-hostkeys.service "$WANTS/pyra-ssh-hostkeys.service"
    ok "fix23: enabled pyra-ssh-hostkeys.service in multi-user.target"
fi

KEYS=$(compgen -G "$ROOT/etc/ssh/ssh_host_*" || true)
VENDOR_KEYS=no
for pub in "$ROOT"/etc/ssh/ssh_host_*_key.pub; do
    [[ -f $pub ]] || continue
    blob=$(awk '{print $2; exit}' "$pub" | base64 -d 2>/dev/null | sha256sum | cut -d' ' -f1)
    [[ " ${VENDOR_HOSTKEY_SHA256[*]} " == *" $blob "* ]] && VENDOR_KEYS=yes
done
if [[ -z $KEYS ]]; then
    ok "fix23: no ssh host keys in the image; the first boot makes them"
elif [[ $VENDOR_KEYS == yes || $RELEASE == yes ]]; then
    rm -f -- $KEYS
    ok "fix23: removed $(wc -l <<<"$KEYS") ssh host key files ($([[ $VENDOR_KEYS == yes ]] && echo "the vendor's, shared by every card" || echo "--release")); the first boot makes new ones"
else
    ok "fix23: the ssh host keys are this card's own, not the vendor's; kept"
fi

MID=$ROOT/etc/machine-id
MID_NOW=$(cat "$MID" 2>/dev/null || true)
if [[ -f $MID && -z $MID_NOW ]]; then
    ok "fix23: /etc/machine-id already empty"
elif [[ $MID_NOW == "$VENDOR_MACHINE_ID" || $RELEASE == yes ]]; then
    rm -f -- "$MID"
    install -m 0444 -o 0 -g 0 /dev/null "$MID"
    ok "fix23: emptied /etc/machine-id ($([[ $MID_NOW == "$VENDOR_MACHINE_ID" ]] && echo "the vendor's" || echo "--release")); the first boot writes a new one"
else
    ok "fix23: /etc/machine-id is this card's own, not the vendor's; kept"
fi
# D-Bus reads its own copy if there is one; Debian makes it a link. The
# vendor's is a file with the vendor's id. A card's own copy is left alone.
DMID=$ROOT/var/lib/dbus/machine-id
if [[ -e $DMID && ! -L $DMID ]] &&
   [[ $(cat "$DMID") == "$VENDOR_MACHINE_ID" || $RELEASE == yes || ! -s $MID ]]; then
    rm -f -- "$DMID"
    ln -s /etc/machine-id "$DMID"
    ok "fix23: /var/lib/dbus/machine-id is now a link to /etc/machine-id"
else
    ok "fix23: /var/lib/dbus/machine-id is $([[ -L $DMID ]] && echo "a link to $(readlink "$DMID")" || { [[ -e $DMID ]] && echo "this card's own" || echo absent; })"
fi

FB=$ROOT/etc/systemd/system/systemd-firstboot.service
if [[ $(readlink "$FB" 2>/dev/null) == /dev/null ]]; then
    ok "fix23: systemd-firstboot.service already masked"
else
    rm -f -- "$FB"
    ln -s /dev/null "$FB"
    ok "fix23: masked systemd-firstboot.service, so the first boot asks nothing on the console"
fi

# ---------------------------------------------------------------------- fix 24
#
# At critical battery MATE's power manager runs action-critical-battery,
# 'hibernate' by default, and these kernels cannot hibernate (logind's
# CanHibernate is "na"): MATE warns that the machine is about to hibernate,
# asks logind, and is refused. UPower acts at the same warning level and falls
# back from its HybridSleep to PowerOff, so the machine still goes down, but
# MATE's warning is wrong. A system override sets 'shutdown', so both ask for
# the same thing; a user's own gsettings value still wins. UPower.conf is left
# alone: it is a conffile, and its fallback already lands on PowerOff.

POWER_OVERRIDE_DST=$ROOT/$SCHEMA_DIR/$(basename "$POWER_OVERRIDE_SRC")
if [[ -e $POWER_OVERRIDE_DST ]] && cmp -s "$POWER_OVERRIDE_SRC" "$POWER_OVERRIDE_DST" &&
   [[ $ROOT/$SCHEMA_DIR/gschemas.compiled -nt $POWER_OVERRIDE_DST ]]; then
    ok "fix24: ${POWER_OVERRIDE_DST#$ROOT} already up to date"
else
    VERB=$([[ -e $POWER_OVERRIDE_DST ]] && echo updated || echo installed)
    install -m 0644 -o 0 -g 0 "$POWER_OVERRIDE_SRC" "$POWER_OVERRIDE_DST"
    in_chroot glib-compile-schemas --strict "/$SCHEMA_DIR" ||
        die "fix24: glib-compile-schemas rejected the schemas with the override in place"
    ok "fix24: $VERB ${POWER_OVERRIDE_DST#$ROOT} and recompiled the schemas"
fi
POWER_VAL=$(in_chroot env GSETTINGS_BACKEND=memory \
    gsettings get org.mate.power-manager action-critical-battery 2>/dev/null || true)
[[ $POWER_VAL == "'shutdown'" ]] ||
    die "fix24: action-critical-battery reads $POWER_VAL after the override, not 'shutdown'"
ok "fix24: MATE shuts down at critical battery (action-critical-battery 'shutdown')"
for k in action-sleep-type-battery action-sleep-type-ac; do
    POWER_VAL=$(in_chroot env GSETTINGS_BACKEND=memory \
        gsettings get org.mate.power-manager "$k" 2>/dev/null || true)
    [[ $POWER_VAL == "'suspend'" ]] ||
        die "fix24: $k reads $POWER_VAL after the override, not 'suspend'"
done
ok "fix24: idle sleep suspends (action-sleep-type-battery/-ac 'suspend')"

# ---------------------------------------------------------------------- fix 25
#
# A login sat about 35 s between the password and the panel. Two waits:
#
# The image has two polkit agents. network-manager-gnome wants
# "policykit-1-gnome | polkit-1-auth-agent", trixie has no policykit-1-gnome,
# and apt took ukui-polkit before it reached mate-polkit. ukui's autostart
# entry runs in MATE's Initialization phase but never registers with
# mate-session, which waits out the phase timeout, about 30 s, before it
# starts marco. An entry in /etc/xdg/pyra (first in XDG_CONFIG_DIRS, from
# pyra-config-desktop) hides it; mate-polkit is then the agent. The package
# stays, so an upgrade changes nothing. patches/userspace/pyra-meta-polkit
# fixes the image build itself.
#
# mate-session then checks for GL twice, about 6 s at login, though a run by
# hand takes 0.3 s (docs/fixes.md has what is known). The check always fails and
# nothing in MATE reads its result, so an Xsession.d snippet passes
# --disable-acceleration-check, but only to a plain mate-session: a user's
# own ~/.xsession is left alone.

for f in "$UKUI_HIDE" "$NOACCEL"; do
    if [[ -e $ROOT/$f ]] && cmp -s "$PAYLOADS/$f" "$ROOT/$f"; then
        ok "fix25: /$f already up to date"
    else
        VERB=$([[ -e $ROOT/$f ]] && echo updated || echo installed)
        install -D -m 0644 -o 0 -g 0 "$PAYLOADS/$f" "$ROOT/$f"
        ok "fix25: $VERB /$f"
    fi
done
sh -n "$ROOT/$NOACCEL" || die "fix25: /$NOACCEL does not parse"
XSM=$(readlink "$ROOT/etc/alternatives/x-session-manager" 2>/dev/null || true)
[[ ${XSM##*/} == mate-session* ]] ||
    warn "fix25: x-session-manager is ${XSM:-unset} on the image, not mate-session; the GL-check snippet will do nothing"
ok "fix25: logins skip ukui-polkit's 30 s timeout and mate-session's GL check"

# ---------------------------------------------------------------------- fix 26
#
# pyra-settings is a GTK app for what only the Pyra has (which buttons and the
# lid wake it, the lid and idle actions, the volume wheel). Its root helper runs
# through pkexec, and pyra-settings-apply.service, which its postinst enables,
# applies the saved choices at boot. It recommends the pyra-hacks fork, whose
# pyra_volumed reads /etc/pyra_volumed.conf; the fork also carries fixes 6 and 7
# (the hook that guards them finds nothing to change) and fix 12 (which stood
# aside above). One dpkg run installs both, in the chroot. The wake-button page
# needs patches/0053 in the kernel; on a kernel without it the app says so.

if [[ $SETTINGS_MODE == file ]]; then
    have=$(in_chroot dpkg-query -W -f='${Version} ${db:Status-Abbrev}' pyra-settings 2>/dev/null || true)
    if [[ $have == "$ST_VER ii"* && ${#ST_WITH[@]} -eq 0 ]]; then
        ok "fix26: pyra-settings $ST_VER already installed"
    else
        chroot_mount
        info "fix26: installing pyra-settings $ST_VER${ST_WITH:+ and pyra-hacks $HACKS_VER} with the image's dpkg"
        if ! out=$(in_chroot dpkg -i "${ST_WITH[@]}" "$ST_DEB" 2>&1); then
            die "fix26: dpkg -i failed in the chroot:
$out"
        fi
        chroot_unmount
        ok "fix26: installed pyra-settings $ST_VER (was: ${have:-not installed})"
    fi
    rm -f -- "$STAGED_SETTINGS" ${STAGED_HACKS:+"$STAGED_HACKS"}
    ST_WANTS=$ROOT/etc/systemd/system/multi-user.target.wants/pyra-settings-apply.service
    [[ -L $ST_WANTS ]] || die "fix26: pyra-settings-apply.service is not enabled (no ${ST_WANTS#$ROOT})"
    # The fork's thermal daemon must be one fixes 6 and 7 already find fixed,
    # or their dpkg hook would rewrite a packaged file on every package run.
    for fx in "$THERMAL_FIX" "$LADDER_FIX"; do
        "$fx" --emit-patched "$THERMAL_DST" 2>/dev/null | cmp -s - "$THERMAL_DST" ||
            die "fix26: the installed pyra-hacks' ${THERMAL_DST#$ROOT} is not one $(basename "$fx") finds fixed"
    done
    ok "fix26: pyra-settings is installed, applies its settings at boot, and pyra-hacks carries fixes 6, 7 and 12"
    # apt keeps the fork only while the vendor's repository has nothing above
    # it. A downgrade, or a vendor 0.39, would bring back the uncalibrated wheel
    # without a word, and fix 12 left no drop-in to fall back on. A dpkg hook
    # runs pyra-wheel-guard after every package run, which warns when that
    # happens. It goes in after the dpkg run above, so it never fires during prep.
    for spec in pyra-wheel-guard:/usr/local/sbin:0755 \
                etc/dpkg/dpkg.cfg.d/pyra-wheel-guard:/etc/dpkg/dpkg.cfg.d:0644; do
        IFS=: read -r src dir mode <<<"$spec"
        dst=$ROOT$dir/$(basename "$src")
        if [[ -e $dst ]] && cmp -s "$PAYLOADS/$src" "$dst"; then
            ok "fix26: ${dst#$ROOT} already up to date"
        else
            VERB=$([[ -e $dst ]] && echo updated || echo installed)
            install -m "$mode" -o 0 -g 0 "$PAYLOADS/$src" "$dst"
            ok "fix26: $VERB ${dst#$ROOT}"
        fi
    done
fi

# ---------------------------------------------------------------------- fix 27
#
# The vendor image shows MATE's own sound icon (mate-volume-control-status-icon),
# which knows nothing of the AESS sink's two outputs. pyra-sound is a tray icon
# for the Pyra: left click mutes, right click switches between the speakers and
# the headphones. Its package links a Hidden=true copy of MATE's autostart entry
# into /etc/xdg/pyra/autostart, which pyra-config-desktop's Xsession snippet puts
# before /etc/xdg in XDG_CONFIG_DIRS, so MATE's icon no longer starts. It needs
# an AESS kernel (sink 'aess', fix 19); the volume wheel on the headphones is
# pyra_volumed's, from fix 26's fork. Nothing in it is per machine, so --release
# keeps it.

SO_MASK=/etc/xdg/pyra/autostart/mate-volume-control-status-icon.desktop
if [[ $SOUND_MODE == file ]]; then
    have=$(in_chroot dpkg-query -W -f='${Version} ${db:Status-Abbrev}' pyra-sound 2>/dev/null || true)
    if [[ $have == "$SO_VER ii"* ]]; then
        ok "fix27: pyra-sound $SO_VER already installed"
    else
        chroot_mount
        info "fix27: installing pyra-sound $SO_VER with the image's dpkg"
        if ! out=$(in_chroot dpkg -i "$SO_DEB" 2>&1); then
            die "fix27: dpkg -i failed in the chroot:
$out"
        fi
        chroot_unmount
        ok "fix27: installed pyra-sound $SO_VER (was: ${have:-not installed})"
    fi
    rm -f -- "$STAGED_SOUND"
    # A link resolved inside the image, not on this PC.
    in_chroot grep -qx 'Hidden=true' "$SO_MASK" 2>/dev/null ||
        die "fix27: pyra-sound did not install its mask of MATE's sound icon ($SO_MASK)"
    grep -qs 'XDG_CONFIG_DIRS=/etc/xdg/pyra' "$ROOT/etc/X11/Xsession.d/65pyra_xdg-config" ||
        warn "fix27: the image has no /etc/X11/Xsession.d/65pyra_xdg-config (pyra-config-desktop); MATE's sound icon will show beside pyra-sound's"
    ok "fix27: pyra-sound starts at login and MATE's sound icon is masked"
fi

# ---------------------------------------------------------------------- fix 28
#
# The input daemon makes the Fn layer by sending spare keycodes (Fn+D is 197,
# Fn+' 196). Under X, pyra-config-xorg's keymap gives them their symbols, but
# the pc symbols also make 196 and 197 Alt: a key pressed before `_` or `:` is
# let go arrives as Alt+key, and Shift+Fn+D or Shift+Fn+' types nothing.
# Fn+R and Fn+T give the accents the other way round from the keycaps. The
# patch in patches/userspace/pyra-config-xorg fixes all three. The file is
# diverted (dpkg-divert, to pyra.dist) so a package run doesn't put the stock
# one back; X compiles the keymap at every start, so nothing is cached.
#
# On a tty, Debian's console keymap has nothing on most of those keycodes:
# Fn plus a letter in the top two rows, Fn+' and Fn+M type nothing. A fragment
# appended to remap.inc, which ckbcomp adds to every keymap it builds, gives
# them their keycap symbols; the cached keymap the boot loads is rebuilt with
# the image's setupcon, which rebuilds it only when it is missing or older
# than /etc/default/keyboard, so prep removes it first. docs/fixes.md.

if [[ $(in_chroot dpkg-divert --truename "$FN_XKB") == "$FN_XKB_DIST" ]]; then
    ok "fix28: $FN_XKB is already diverted to ${FN_XKB_DIST##*/}"
else
    in_chroot dpkg-divert --add --rename --divert "$FN_XKB_DIST" "$FN_XKB" >/dev/null ||
        die "fix28: dpkg-divert could not divert $FN_XKB"
    ok "fix28: diverted pyra-config-xorg's $FN_XKB to ${FN_XKB_DIST##*/}"
fi
if [[ $(fn_sha "$ROOT$FN_XKB") == "$FN_XKB_FIXED_SHA256" ]]; then
    ok "fix28: $FN_XKB already fixed"
else
    FN_TMP=$(mktemp)
    patch --no-backup-if-mismatch -s -o "$FN_TMP" "$ROOT$FN_XKB_DIST" <"$FN_XKB_PATCH" ||
        { rm -f -- "$FN_TMP"; die "fix28: the keymap patch does not apply to $FN_XKB_DIST"; }
    [[ $(fn_sha "$FN_TMP") == "$FN_XKB_FIXED_SHA256" ]] ||
        { rm -f -- "$FN_TMP"; die "fix28: the patched keymap's SHA-256 is not the pinned one"; }
    install -m 0644 -o 0 -g 0 "$FN_TMP" "$ROOT$FN_XKB"
    rm -f -- "$FN_TMP"
    ok "fix28: installed the fixed $FN_XKB"
fi
# Compile the keymap X builds at boot with the image's xkbcomp and read back
# the three keys.
FN_KM=$(in_chroot xkbcomp -w0 -xkb - - 2>/dev/null <<'EOF'
xkb_keymap {
    xkb_keycodes { include "evdev+aliases(qwerty)" };
    xkb_types    { include "complete" };
    xkb_compat   { include "complete" };
    xkb_symbols  { include "pc+pyra(pyra)+inet(evdev)" };
    xkb_geometry { include "pc(pc104)" };
};
EOF
) || die "fix28: the image's xkbcomp could not compile the Pyra keymap with the fixed file"
fn_key() { awk -v k="^ *key +<$1> +[{]" '$0 ~ k {p = 1} p {print} p && /};/ {exit}' <<<"$FN_KM" | tr -s ' \n' ' '; }
[[ $(fn_key META) == *"underscore, underscore"*"NoAction(), NoAction()"* ]] ||
    die "fix28: the compiled keymap's Fn+D (<META>) is not underscore without an action: $(fn_key META)"
[[ $(fn_key ALT) == *"colon, colon"*"NoAction(), NoAction()"* ]] ||
    die "fix28: the compiled keymap's Fn+' (<ALT>) is not colon without an action: $(fn_key ALT)"
[[ $(fn_key I154) == *"eacute, Eacute"* && $(fn_key I168) == *"egrave, Egrave"* ]] ||
    die "fix28: the compiled keymap's Fn+R/Fn+T are not é/è"
unset FN_KM
ok "fix28: X types _ and : with Fn+D and Fn+' (not Alt, also with Shift), é on Fn+R and è on Fn+T"

FN_BEGIN='# >>> pyra-fn: the Pyra Fn layer (dragonbox-pyra prep, fix 28)'
FN_END='# <<< pyra-fn'
# The image's own lines, without an earlier copy of the block (and without
# trailing blank lines, which $() drops), then the block.
FN_WANT=$(awk -v b="$FN_BEGIN" -v e="$FN_END" '$0 == b {s = 1} !s {print} $0 == e {s = 0}' "$ROOT$FN_REMAP")
FN_WANT+=$'\n\n'"$FN_BEGIN"$'\n'"$(cat "$FN_KMAP_SRC")"$'\n'"$FN_END"
if [[ $(cat "$ROOT$FN_REMAP") == "$FN_WANT" ]]; then
    ok "fix28: $FN_REMAP already carries the Fn fragment"
else
    VERB=$(grep -qxF "$FN_BEGIN" "$ROOT$FN_REMAP" && echo updated || echo appended)
    printf '%s\n' "$FN_WANT" >"$ROOT$FN_REMAP"
    ok "fix28: $VERB the Fn fragment in $FN_REMAP"
fi
fn_cache_ok() {
    [[ -r $ROOT$FN_KMAP_CACHE ]] &&
        ! grep '^keycode' "$FN_KMAP_SRC" | grep -vxFf <(zcat "$ROOT$FN_KMAP_CACHE" 2>/dev/null) | grep -q .
}
if fn_cache_ok; then
    ok "fix28: $FN_KMAP_CACHE already has the Fn keys"
else
    rm -f -- "$ROOT$FN_KMAP_CACHE"
    chroot_mount
    out=$(in_chroot setupcon --save-only 2>&1) ||
        { chroot_unmount; die "fix28: setupcon --save-only failed in the chroot:
$out"; }
    chroot_unmount
    fn_cache_ok || die "fix28: setupcon rebuilt $FN_KMAP_CACHE without the Fn keys"
    ok "fix28: rebuilt $FN_KMAP_CACHE with the Fn keys (the console loads it at boot)"
fi

# ---------------------------------------------------------------------- fix 29
#
# funkeymonkey-pyrainput 0.1.19 has three bugs patches/userspace/
# funkeymonkey-pyrainput/ fixes: the brightness-key settings in pyrainput.cfg
# wait for a reload (0001; fix 15's drop-in sends one), the nubs' gamepad axes
# keep their last value outside the deadzone when let go (0002), and four key
# names look up nothing, so Usr1, Fn+Usr1 and Fn+Esc send nothing and d-pad
# right never moves the gamepad's hat (0003). The vendor's trixie build also
# lacks its unit (fix 3). The rebuilt package carries all of it; it takes over
# the unit fix 3 wrote, which is byte-identical, and its postinst keeps it
# enabled. Nothing in it is per machine, so --release keeps it.

PI_UNIT=/usr/lib/systemd/system/pyrainput.service
if [[ $PYRAINPUT_MODE == file ]]; then
    have=$(in_chroot dpkg-query -W -f='${Version} ${db:Status-Abbrev}' funkeymonkey-pyrainput 2>/dev/null || true)
    if [[ $have == "$PI_VER ii"* ]]; then
        ok "fix29: funkeymonkey-pyrainput $PI_VER already installed"
    else
        chroot_mount
        info "fix29: installing funkeymonkey-pyrainput $PI_VER with the image's dpkg"
        if ! out=$(in_chroot dpkg -i "$PI_DEB" 2>&1); then
            die "fix29: dpkg -i failed in the chroot:
$out"
        fi
        chroot_unmount
        ok "fix29: installed funkeymonkey-pyrainput $PI_VER (was: ${have:-not installed})"
    fi
    rm -f -- "$STAGED_PYRAINPUT"
    [[ $(in_chroot dpkg-query -S "$PI_UNIT" 2>/dev/null) == "funkeymonkey-pyrainput: $PI_UNIT" ]] ||
        die "fix29: $PI_UNIT is not funkeymonkey-pyrainput's after the install"
    [[ -L $ROOT/etc/systemd/system/multi-user.target.wants/pyrainput.service ]] ||
        die "fix29: pyrainput.service is not enabled in multi-user.target"
    ok "fix29: funkeymonkey-pyrainput $PI_VER owns pyrainput.service, which stays enabled"
    # As fix 26's guard: a downgrade or a vendor 0.1.20 would bring the bugs
    # back without a word, and one built like the vendor's 0.1.19 would delete
    # the unit. The hook goes in after the dpkg run, so it never fires in prep.
    for spec in pyra-input-guard:/usr/local/sbin:0755 \
                etc/dpkg/dpkg.cfg.d/pyra-input-guard:/etc/dpkg/dpkg.cfg.d:0644; do
        IFS=: read -r src dir mode <<<"$spec"
        dst=$ROOT$dir/$(basename "$src")
        if [[ -e $dst ]] && cmp -s "$PAYLOADS/$src" "$dst"; then
            ok "fix29: ${dst#$ROOT} already up to date"
        else
            VERB=$([[ -e $dst ]] && echo updated || echo installed)
            install -m "$mode" -o 0 -g 0 "$PAYLOADS/$src" "$dst"
            ok "fix29: $VERB ${dst#$ROOT}"
        fi
    done
fi

# ---------------------------------------------------------------------- fix 30
#
# The menu's "Calibrate Touchscreen" runs xinput_calibrator, which knows only
# the evdev driver. X drives the TSC2007 with libinput, so nothing it prints
# changes anything. pyra-touch-calibrate fits libinput's calibration matrix,
# applies it through libXi (by ctypes: the image has no xinput and prep runs no
# apt) and saves it in an X config file of its own. An entry of the same name in
# /usr/local/share/applications, which comes before /usr/share in the session's
# XDG_DATA_DIRS, puts it in the menu instead.
#
# The pointer jitters with the stylus held still. The DT asks for a kernel fuzz
# of 5; libinput's 90-libinput-fuzz-override.rules sets it to 0, and libinput
# 1.28 does not use the value for a touchscreen. The rule here runs after it and
# puts the fuzz back. libinput then logs two "libinput bug: kernel fuzz of 5"
# lines each time it opens the touchscreen, and leaves the filtering to the
# kernel. Nothing here is per machine, so --release keeps all three.

for spec in $TOUCH_FILES; do
    IFS=: read -r src dir mode <<<"$spec"
    dst=$ROOT$dir/$(basename "$src")
    if [[ -e $dst ]] && cmp -s "$PAYLOADS/$src" "$dst"; then
        ok "fix30: ${dst#$ROOT} already up to date"
    else
        VERB=$([[ -e $dst ]] && echo updated || echo installed)
        install -D -m "$mode" -o 0 -g 0 "$PAYLOADS/$src" "$dst"
        ok "fix30: $VERB ${dst#$ROOT}"
    fi
done
grep -qs 'RUN{program}+="libinput-fuzz-to-zero' "$ROOT/usr/lib/udev/rules.d/90-libinput-fuzz-override.rules" ||
    warn "fix30: the image's libinput has no fuzz-to-zero rule; 91-pyra-touch-fuzz.rules will find nothing to put back"

# ---------------------------------------------------------------------- fix 31
#
# A bug report has to say which boards, kernel and packages it is about, and
# nothing on the vendor image says how a card was prepared. pyra-info prints
# both; the marker is the second half. It is data in key=value lines, which
# pyra-info reads as text. The commit is the checkout prep ran from ("-dirty"
# with uncommitted changes to tracked files, "unknown" outside git). The kernel
# is the release tag when fix 19's tarball matched the pin, else the tarball's
# SHA-256. kernel_build is that kernel's banner (read in fix 19), which the
# running kernel gives back as /proc/version: pyra-release-check compares the
# two. Nothing here is per machine, so --release keeps all of it.

dst=$ROOT/usr/local/bin/pyra-info
if [[ -e $dst ]] && cmp -s "$INFO_SRC" "$dst"; then
    ok "fix31: /usr/local/bin/pyra-info already up to date"
else
    VERB=$([[ -e $dst ]] && echo updated || echo installed)
    install -D -m 0755 -o 0 -g 0 "$INFO_SRC" "$dst"
    ok "fix31: $VERB /usr/local/bin/pyra-info"
fi
TOPDIR=$(cd -- "$SCRIPTDIR/.." && pwd)
# Prep runs as root in a checkout someone else owns, which git refuses without safe.directory.
if PREP_COMMIT=$(git -c safe.directory="$TOPDIR" -C "$TOPDIR" rev-parse --short=12 HEAD 2>/dev/null); then
    [[ -z $(git -c safe.directory="$TOPDIR" -C "$TOPDIR" status --porcelain --untracked-files=no 2>/dev/null) ]] ||
        PREP_COMMIT+=-dirty
else
    PREP_COMMIT=unknown
fi
if [[ -n $KERNEL_SHA256 && $KERNEL_SUM == "$KERNEL_SHA256" ]]; then
    PREP_KERNEL=$KERNEL_TAG
else
    PREP_KERNEL="local build, sha256 $KERNEL_SUM"
fi
MARKER_TEXT="# Written by dragonbox-pyra's pc/pyra-trixie-prep.sh (fix 31); pyra-info prints it.
prep=$PREP_COMMIT
date=$(date -u +%Y-%m-%d)
kernel=$PREP_KERNEL
kernel_build=$KERNEL_BUILD
release=$RELEASE"
dst=$ROOT/etc/dragonbox-pyra-prep
if [[ -f $dst ]] && cmp -s "$dst" <(printf '%s\n' "$MARKER_TEXT"); then
    ok "fix31: /etc/dragonbox-pyra-prep already up to date"
else
    VERB=$([[ -e $dst ]] && echo updated || echo wrote)
    rm -f -- "$dst"   # not through a link the image might have there
    printf '%s\n' "$MARKER_TEXT" >"$dst"
    chmod 0644 "$dst"
    chown 0:0 "$dst"
    ok "fix31: $VERB /etc/dragonbox-pyra-prep (prep $PREP_COMMIT, kernel $PREP_KERNEL, release $RELEASE)"
fi

# ---------------------------------------------------------------------- fix 32
#
# The DBP Installer (dbpInstaller_sebt3) bundles a Python 3.7 apt module whose
# compiled apt_pkg trixie's Python 3.13 can't load, so it falls back to the
# system's, from python3-apt. The image's dpkg installs it with the two
# packages it depends on that the image lacks. The Installer's default target,
# "RootFs", downloads into ~/dragonbox/packages, and dbpd looks for
# dragonbox/packages only at the root of each mounted filesystem. So the
# user's ~/dragonbox points at /dragonbox, which the user owns. A ~/dragonbox
# that holds files, or points elsewhere, is left alone. Nothing here is per
# machine, so --release keeps it.

if [[ ${#APT_STAGED[@]} -gt 0 ]]; then
    chroot_mount
    info "fix32: installing ${APT_PKGS[*]} with the image's dpkg"
    if ! out=$(in_chroot dpkg -i "${APT_STAGED[@]#$ROOT}" 2>&1); then
        die "fix32: dpkg -i failed in the chroot:
$out"
    fi
    chroot_unmount
    ok "fix32: installed ${APT_PKGS[*]}"
    rm -f -- "${APT_STAGED[@]}"
fi
in_chroot python3 -B -c 'import apt_pkg' 2>/dev/null ||
    die "fix32: the image's python3 cannot import apt_pkg after the install"
ok "fix32: the image's python3 imports apt_pkg"

IFS=: read -r _ _ DUID DGID _ DHOME _ < <(grep "^${USERNAME}:" "$ROOT/etc/passwd")
# realpath: a home that is an absolute link would resolve on this PC, not in the image.
[[ -n $DHOME && -d $ROOT$DHOME && $(realpath "$ROOT$DHOME") == "$(realpath "$ROOT")"/* ]] ||
    die "fix32: '$USERNAME' has no home directory inside the image"
for d in /dragonbox /dragonbox/packages /dragonbox/appdata; do
    [[ -L $ROOT$d ]] && die "fix32: $d is a link in the image; start from the vendor image"
    if [[ -d $ROOT$d && $(stat -c '%u:%g %a' "$ROOT$d") == "$DUID:$DGID 755" ]]; then
        ok "fix32: $d already there, $USERNAME's"
    else
        VERB=$([[ -d $ROOT$d ]] && echo "gave $USERNAME" || echo made)
        mkdir -p -- "$ROOT$d"
        chown "$DUID:$DGID" "$ROOT$d"
        chmod 0755 "$ROOT$d"
        ok "fix32: $VERB $d"
    fi
done
link=$ROOT$DHOME/dragonbox
if [[ -L $link ]]; then
    if [[ $(readlink -- "$link") == /dragonbox ]]; then
        ok "fix32: $DHOME/dragonbox already points at /dragonbox"
    else
        warn "fix32: $DHOME/dragonbox points at $(readlink -- "$link"), not /dragonbox; left alone (docs/dbp.md)"
    fi
elif [[ -d $link && -z $(find "$link" -mindepth 1 ! -type d -print -quit) ]]; then
    find "$link" -depth -type d -delete
    ln -s /dragonbox "$link"
    chown -h "$DUID:$DGID" "$link"
    ok "fix32: replaced the empty $DHOME/dragonbox with a link to /dragonbox"
elif [[ -e $link ]]; then
    warn "fix32: $DHOME/dragonbox holds files; left alone, so the DBP Installer's RootFs downloads won't register (docs/dbp.md)"
else
    ln -s /dragonbox "$link"
    chown -h "$DUID:$DGID" "$link"
    ok "fix32: linked $DHOME/dragonbox to /dragonbox"
fi

# ---------------------------------------------------------------------- fix 33
#
# --release used to ship the password 'pyra', expired. The greeter then changes
# it inside the first login, and pam_gnome_keyring loses the new one: its
# password step runs before pam_systemd has made XDG_RUNTIME_DIR, so it cannot
# find the keyring daemon and returns without starting one or stashing the new
# password. The session step then creates the login keyring with the old one
# it kept from the sign-in, so the keyring opened with 'pyra' (development log
# §R99, the r5 card's journal of 2026-11-21). Setting the password before the
# greeter avoids that path. pyra-first-boot does it in an X window, from the
# unit, when the pending file names the user; --release writes the file. The
# vendor's own wizard (fix 2) stays off: it makes a second user and powers off
# when a dialog fails.

dst=$ROOT/usr/local/sbin/pyra-first-boot
if [[ -e $dst ]] && cmp -s "$FIRSTBOOT_SRC" "$dst"; then
    ok "fix33: ${dst#$ROOT} already up to date"
else
    VERB=$([[ -e $dst ]] && echo updated || echo installed)
    install -D -m 0755 -o 0 -g 0 "$FIRSTBOOT_SRC" "$dst"
    ok "fix33: $VERB ${dst#$ROOT}"
fi
dst=$ROOT/etc/systemd/system/pyra-first-boot.service
if [[ -e $dst ]] && cmp -s "$FIRSTBOOT_UNIT_SRC" "$dst"; then
    ok "fix33: ${dst#$ROOT} already up to date"
else
    VERB=$([[ -e $dst ]] && echo updated || echo installed)
    install -m 0644 -o 0 -g 0 "$FIRSTBOOT_UNIT_SRC" "$dst"
    ok "fix33: $VERB ${dst#$ROOT}"
fi
GWANTS=$ROOT/etc/systemd/system/graphical.target.wants
if [[ $(readlink "$GWANTS/pyra-first-boot.service" 2>/dev/null) == /etc/systemd/system/pyra-first-boot.service ]]; then
    ok "fix33: pyra-first-boot.service already enabled in graphical.target"
else
    mkdir -p "$GWANTS"
    ln -sfn /etc/systemd/system/pyra-first-boot.service "$GWANTS/pyra-first-boot.service"
    ok "fix33: enabled pyra-first-boot.service in graphical.target"
fi
# A card prepared without --release from a release image, with --set-password:
# the user has a password now, so the first boot must not ask again.
if [[ $RELEASE != yes && -e $ROOT$FIRSTBOOT_PENDING ]] &&
   [[ $(awk -F: -v u="$USERNAME" '$1==u{print $2}' "$ROOT/etc/shadow") == '$'* ]]; then
    rm -f -- "$ROOT$FIRSTBOOT_PENDING"
    ok "fix33: '$USERNAME' has a password; removed $FIRSTBOOT_PENDING"
elif [[ -e $ROOT$FIRSTBOOT_PENDING ]]; then
    ok "fix33: the first boot asks for $(<"$ROOT$FIRSTBOOT_PENDING")'s password"
else
    ok "fix33: nothing pending; the unit does nothing on this card"
fi

# ---------------------------------------------------------------------- fix 34
#
# GTK 4 draws with its GL renderer unless told otherwise, and on this card it
# corrupts the heap before the first frame: zenity 4.1.90 (GTK 4.18.6) aborted
# 6/6, and 3/3 with GSK_RENDERER=ngl; pavucontrol 6.1 segfaults or aborts the
# same way. With GSK_RENDERER=cairo both draw (development log §R127, §R129).
# DBP launchers report missing data through zenity, and pavucontrol is the
# menu's Volume Control. pam_env reads /etc/environment for lightdm's session,
# ssh, su and the console, and systemd's user manager reads it through
# /usr/lib/environment.d/99-environment.conf, so menu launches and D-Bus
# activated programs get it too. GTK 3 does not read it. The vendor's file is
# empty; any other line in it stays.

ENV_FILE=$ROOT/etc/environment
ENV_NOTE="# dragonbox-pyra prep, fix 34: GTK 4's GL renderer crashes on the Pyra (docs/fixes.md)."
ENV_LINE=GSK_RENDERER=cairo
[[ -L $ENV_FILE ]] && die "fix34: /etc/environment is a link on the image; not writing through it"
if [[ -f $ENV_FILE ]] && grep -qxF "$ENV_NOTE" "$ENV_FILE" && grep -qxF "$ENV_LINE" "$ENV_FILE" &&
   [[ $(grep -c '^GSK_RENDERER=' "$ENV_FILE") -eq 1 ]]; then
    ok "fix34: /etc/environment already sets $ENV_LINE"
else
    KEEP=$(grep -vxF -e "$ENV_NOTE" "$ENV_FILE" 2>/dev/null | grep -v '^GSK_RENDERER=' || true)
    OLD=$(grep '^GSK_RENDERER=' "$ENV_FILE" 2>/dev/null | grep -vxF "$ENV_LINE" || true)
    [[ -z $OLD ]] || warn "fix34: /etc/environment had '$OLD'; replaced"
    { [[ -z $KEEP ]] || printf '%s\n' "$KEEP"; printf '%s\n%s\n' "$ENV_NOTE" "$ENV_LINE"; } >"$ENV_FILE.pyra-prep"
    chmod 0644 "$ENV_FILE.pyra-prep"
    chown 0:0 "$ENV_FILE.pyra-prep"
    mv -f -- "$ENV_FILE.pyra-prep" "$ENV_FILE"
    ok "fix34: /etc/environment sets $ENV_LINE"
fi
grep -qE '^session[[:space:]]+required[[:space:]]+pam_env\.so[[:space:]]+readenv=1[[:space:]]*$' "$ROOT/etc/pam.d/lightdm" 2>/dev/null ||
    warn "fix34: /etc/pam.d/lightdm does not read /etc/environment; the MATE session will not get $ENV_LINE"
[[ $(readlink "$ROOT/usr/lib/environment.d/99-environment.conf" 2>/dev/null) == /etc/environment ]] ||
    warn "fix34: /usr/lib/environment.d/99-environment.conf is not the link to /etc/environment; D-Bus activated programs will not get $ENV_LINE"

# ---------------------------------------------------------------------- fix 35
#
# pyra_volumed was WantedBy=sound.target only, and only udev starts
# sound.target, when the sound card appears at boot. "systemctl rescue" stops
# both, and "systemctl default" brings back graphical.target without them, so
# the wheel stayed dead until a reboot (the r6 card, 2026-11-27). The fork's
# unit is wanted by multi-user.target too from 0.38+pyra6, and its postinst
# makes the link. That is safe only because the fork's daemon (from 0.38+pyra4)
# exits until the card and the ADC are there and systemd restarts it; the
# vendor's waits for neither, so without the fork the wheel keeps the old
# behaviour. Fix 35 first shipped as a multi-user.target drop-in; a run here
# removes one an earlier run wrote.

VOL_WANTS=$ROOT/etc/systemd/system/multi-user.target.d/pyra-volumed.conf
if [[ -e $VOL_WANTS ]]; then
    rm -f -- "$VOL_WANTS"
    rmdir -- "$(dirname "$VOL_WANTS")" 2>/dev/null || true
    ok "fix35: removed ${VOL_WANTS#$ROOT}, which an earlier run wrote"
fi
if [[ $SETTINGS_MODE == file ]]; then
    VOL_LINK=$ROOT/etc/systemd/system/multi-user.target.wants/pyra_volumed.service
    if [[ $(readlink "$VOL_LINK" 2>/dev/null) == */systemd/system/pyra_volumed.service ]]; then
        ok "fix35: the pyra-hacks fork's unit is enabled in multi-user.target"
    else
        warn "fix35: no ${VOL_LINK#$ROOT}; the wheel will stay dead after rescue mode (pyra-hacks older than 0.38+pyra6?)"
    fi
else
    ok "fix35: left out; without the pyra-hacks fork (fix 26) the daemon must wait for sound.target"
fi

# ---------------------------------------------------------------------- fix 36
#
# A package that changes what goes into an initrd (udev, systemd, kmod, a hook)
# fires initramfs-tools' trigger, which runs "update-initramfs -u" with no -k.
# With update_initramfs=yes that rebuilds only the highest version by
# "linux-version sort", and 5.6.19-pyradef sorts above 5.6.19-m4-kbdled, so an
# apt upgrade rebuilt the stock kernel's initrd and left the one the card boots
# (fix 19) as prep made it (the r7 card, 2026-11-28). "all" rebuilds every
# kernel's initrd; on the Pyra the two take about 30 s. update-initramfs reads
# only this conffile, so the line is edited in place; dpkg keeps a changed
# conffile on an upgrade and asks only if the package changes it too.

UIC=$ROOT/etc/initramfs-tools/update-initramfs.conf
[[ -f $UIC && ! -L $UIC ]] || die "fix36: /etc/initramfs-tools/update-initramfs.conf is missing or a link on the image"
case $(grep -c '^update_initramfs=' "$UIC") in
0) die "fix36: /etc/initramfs-tools/update-initramfs.conf has no update_initramfs line" ;;
1) ;;
*) die "fix36: /etc/initramfs-tools/update-initramfs.conf has more than one update_initramfs line" ;;
esac
if grep -qx 'update_initramfs=all' "$UIC"; then
    ok "fix36: update-initramfs already rebuilds every kernel's initrd"
else
    OLD=$(grep '^update_initramfs=' "$UIC")
    sed 's/^update_initramfs=.*/update_initramfs=all/' "$UIC" >"$UIC.pyra-prep"
    chmod 0644 "$UIC.pyra-prep"
    chown 0:0 "$UIC.pyra-prep"
    mv -f -- "$UIC.pyra-prep" "$UIC"
    ok "fix36: update-initramfs rebuilds every kernel's initrd ('$OLD' was the highest version only)"
fi

# ---------------------------------------------------------------------- fix 37
#
# With GLX off (fix 4) mesa's libGL fails for every program that links it:
# glxinfo, glxgears, glmark2, an SDL2 window or renderer, a DBP started without
# the gl4es wrapper. gl4es does glX* itself and draws on the SGX, so its
# libGL.so.1 goes first in ld.so's cache: those programs then run on the SGX,
# and SDL2's default renderer goes from software to GL (development log §R149,
# gl4es.md "System-wide"). The links live in a directory prep owns, listed by
# 02_pyra-gl4es.conf; ldconfig reads ld.so.conf.d in name order, so it comes
# after the SGX blob's 01_ and before the multiarch directories. libGL.so is
# linked too, because glmark2 dlopens that name first and finds glvnd's once
# libgl-dev is installed. The X server's glx module links libGL.so.1 too; fix
# 39 gives the server glvnd's. Removing the file and running ldconfig gives
# mesa's libGL back.

GL4ES_LIB=/usr/lib/arm-linux-gnueabihf/gl4es/libGL.so.1
GL4ES_DIR=/usr/local/lib/pyra-gl4es
GL4ES_CONFS="etc/ld.so.conf.d/02_pyra-gl4es.conf"
if [[ ! -f $ROOT$GL4ES_LIB ]]; then
    warn "fix37: no $GL4ES_LIB in the image (libgl-gl4es-pyra missing?); libGL stays mesa's"
else
    mkdir -p "$ROOT$GL4ES_DIR"
    for n in libGL.so.1 libGL.so; do
        if [[ $(readlink "$ROOT$GL4ES_DIR/$n" 2>/dev/null) == "$GL4ES_LIB" ]]; then
            ok "fix37: $GL4ES_DIR/$n already links gl4es"
        else
            ln -sfn "$GL4ES_LIB" "$ROOT$GL4ES_DIR/$n"
            ok "fix37: $GL4ES_DIR/$n links gl4es"
        fi
    done
    # The same file device/pyra-install-helpers.sh puts on a card prepared
    # before this fix.
    for f in $GL4ES_CONFS; do
        if [[ -e $ROOT/$f ]] && cmp -s "$PAYLOADS/$f" "$ROOT/$f"; then
            ok "fix37: /$f already up to date"
        else
            VERB=$([[ -e $ROOT/$f ]] && echo updated || echo installed)
            install -D -m 0644 -o 0 -g 0 "$PAYLOADS/$f" "$ROOT/$f"
            ok "fix37: $VERB /$f"
        fi
    done
    # The first libGL.so.1 the image's cache lists is the one ld.so loads.
    gl_first() { in_chroot /sbin/ldconfig -p 2>/dev/null | awk -v n="$1" '$1==n{print $NF; exit}'; }
    if [[ $(gl_first libGL.so.1) == "$GL4ES_DIR/libGL.so.1" && $(gl_first libGL.so) == "$GL4ES_DIR/libGL.so" ]]; then
        ok "fix37: ld.so's cache already puts gl4es first"
    else
        in_chroot /sbin/ldconfig 2>/dev/null || die "fix37: the image's ldconfig failed"
        [[ $(gl_first libGL.so.1) == "$GL4ES_DIR/libGL.so.1" ]] ||
            die "fix37: after ldconfig the cache's libGL.so.1 is $(gl_first libGL.so.1), not gl4es"
        ok "fix37: ran ldconfig; libGL.so.1 is gl4es"
    fi
fi

# ---------------------------------------------------------------------- fix 38
#
# mpv is not in the image, but a user who installs it gets a player that
# segfaults on every file: its default output dies in lavapipe (Vulkan), and
# its EGL contexts die in the SGX blob or are refused by it. Its SDL output
# draws through gl4es (fix 37) on the SGX and plays 720p H.264 (0-9 of 600
# frames dropped); Xv plays too but swaps red and blue (development log §R155, gl4es.md "mpv").
# The vendor's mpv package ships only encoding-profiles.conf in /etc/mpv, so
# this file is no conffile of its, and ~/.config/mpv/mpv.conf overrides it.

MPV_CONF=etc/mpv/mpv.conf
if [[ -e $ROOT/$MPV_CONF ]] && cmp -s "$PAYLOADS/$MPV_CONF" "$ROOT/$MPV_CONF"; then
    ok "fix38: /$MPV_CONF already up to date"
else
    VERB=$([[ -e $ROOT/$MPV_CONF ]] && echo updated || echo installed)
    install -D -m 0644 -o 0 -g 0 "$PAYLOADS/$MPV_CONF" "$ROOT/$MPV_CONF"
    ok "fix38: $VERB /$MPV_CONF (vo=sdl)"
fi

# ---------------------------------------------------------------------- fix 39
#
# The X server's software GLX (DRISWRAST) loads mesa 25's swrast_dri.so, which
# dlopens "libEGL.so.1" to list its configs. ld.so finds the SGX blob's first
# (its 01_ ld.so.conf.d entry), whose eglGetProcAddress has no
# eglGetPlatformDisplayEXT, and mesa calls the NULL pointer: the "Segmentation
# fault at address 0x0" after the harmless armsoc AIGLX lines (development log
# §R164, fixes.md fix 39). Fix 4 hid it by turning GLX off, which left nothing
# a CPU fallback: Qt6 (Falkon), anything that missed gl4es. Here the X server
# alone gets glvnd's libEGL.so.1, and glvnd's libGL.so.1 for its glx module in
# place of gl4es (fix 37), through LD_LIBRARY_PATH in lightdm's xserver-command.
# Clients keep fix 37's order, so GL programs still get gl4es on the SGX. An X
# started without lightdm (startx) doesn't get the directory; fix 4's file
# would be needed there. Without glvnd's libraries in the image, GLX stays off.

XGLX_DIR=/usr/local/lib/pyra-xorg
XGLX_CONF=etc/lightdm/lightdm.conf.d/91-pyra-xorg-glx.conf
XGLX_OFF="etc/X11/xorg.conf.d/20-pyra-glx.conf etc/X11/xorg.conf.d/21-pyra-glx-module.conf"
MULTIARCH=/usr/lib/arm-linux-gnueabihf
if [[ -e $ROOT$MULTIARCH/libEGL.so.1 && -e $ROOT$MULTIARCH/libGL.so.1 ]]; then
    mkdir -p "$ROOT$XGLX_DIR"
    for n in libEGL.so.1 libGL.so.1; do
        if [[ $(readlink "$ROOT$XGLX_DIR/$n" 2>/dev/null) == "$MULTIARCH/$n" ]]; then
            ok "fix39: $XGLX_DIR/$n already links glvnd's"
        else
            ln -sfn "$MULTIARCH/$n" "$ROOT$XGLX_DIR/$n"
            ok "fix39: $XGLX_DIR/$n links glvnd's"
        fi
    done
    if [[ -e $ROOT/$XGLX_CONF ]] && cmp -s "$PAYLOADS/$XGLX_CONF" "$ROOT/$XGLX_CONF"; then
        ok "fix39: /$XGLX_CONF already up to date"
    else
        VERB=$([[ -e $ROOT/$XGLX_CONF ]] && echo updated || echo installed)
        install -D -m 0644 -o 0 -g 0 "$PAYLOADS/$XGLX_CONF" "$ROOT/$XGLX_CONF"
        ok "fix39: $VERB /$XGLX_CONF"
    fi
    # Fix 4's and fix 37's files, from an earlier run or an older card.
    for f in $XGLX_OFF; do
        if [[ -e $ROOT/$f ]]; then
            rm -f -- "$ROOT/$f"
            ok "fix39: removed /$f; the X server's GLX is on"
        else
            ok "fix39: no /$f; the X server's GLX is on"
        fi
    done
else
    warn "fix39: no glvnd libEGL.so.1/libGL.so.1 in the image; the X server's GLX stays off (fix 4)"
    mkdir -p "$ROOT/etc/X11/xorg.conf.d"
    cat > "$ROOT/etc/X11/xorg.conf.d/20-pyra-glx.conf" <<'EOF'
# dragonbox-pyra prep, fix 4 (docs/fixes.md): without glvnd's libEGL for the X
# server (fix 39), its software GLX setup finds the SGX blob's libEGL and
# segfaults. GLX off stops it running. DRI3 and Present are unaffected.
Section "Extensions"
    Option "GLX" "Disable"
EndSection
EOF
    chmod 0644 "$ROOT/etc/X11/xorg.conf.d/20-pyra-glx.conf"
    rm -f -- "$ROOT/$XGLX_CONF"
    ok "fix39: wrote /etc/X11/xorg.conf.d/20-pyra-glx.conf (GLX off)"
fi

# ------------------------------------------------------------------- release
#
# Last, so nothing after it can bring back what it removes. Fix 23 has removed
# the host keys and the machine-id. The random seed and the credential secret
# would also be the same on every card written from the image; systemd makes
# them when missing. (The vendor image has neither; a card that has booted has
# both.)
#
# The package lists are the vendor's snapshot. Debian drops superseded .debs
# from the mirror at each point release, so an install from lists months old
# fetches versions that are gone and 404s. Without lists apt says to run
# apt update instead. The lock and apt's own directories stay.

if [[ $RELEASE == yes ]]; then
    for f in /var/lib/systemd/random-seed /var/lib/systemd/credential.secret; do
        if [[ -e $ROOT$f ]]; then
            rm -f -- "$ROOT$f"
            ok "release: removed $f"
        else
            ok "release: no $f in the image"
        fi
    done
    LISTS=$(find "$ROOT/var/lib/apt/lists" "$ROOT/var/cache/apt" -maxdepth 2 -type f \
        \( -path '*/lists/*' ! -name lock -o -name '*pkgcache.bin' \) 2>/dev/null | wc -l)
    if (( LISTS > 0 )); then
        find "$ROOT/var/lib/apt/lists" "$ROOT/var/cache/apt" -maxdepth 2 -type f \
            \( -path '*/lists/*' ! -name lock -o -name '*pkgcache.bin' \) -delete
        ok "release: removed $LISTS apt package list and cache files"
    else
        ok "release: no apt package lists in the image"
    fi
fi

echo
sync
ok "done — unmount cleanly, then hold the power button until BOTH LEDs go green."
