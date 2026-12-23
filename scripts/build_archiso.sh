#!/usr/bin/env bash
# =============================================================================
#  scripts/build_archiso.sh - build prismOS Arch (archiso live ISO)
# -----------------------------------------------------------------------------
#  This is the archiso-based path, independent from the ChromiumOS build in
#  scripts/build_iso.sh. It builds a macOS-like Xfce live system from the
#  official Arch repositories and needs no ChromiumOS checkout.
#
#  Usage:
#    sudo ./scripts/build_archiso.sh [--out-dir DIR] [--work-dir DIR]
#                                    [--skip-themes] [--verbose]
#    ./scripts/build_archiso.sh --check     static checks, no root, no Arch
#
#  Output (default): output/archiso/prismos-<date>-x86_64.iso (+ .sha256, .info)
#
#  WhiteSur themes (GTK/Xfwm4, icons, cursors) are downloaded at build time
#  from exact pinned commits and staged into archiso/profile/airootfs/usr/share
#  (those generated directories are gitignored).
# =============================================================================
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE_DIR="${REPO_ROOT}/archiso/profile"
AIROOTFS="${PROFILE_DIR}/airootfs"
OUT_DIR="${REPO_ROOT}/output/archiso"
WORK_DIR=""
CHECK_ONLY=0
SKIP_THEMES=0
VERBOSE=0
CHECKS_PASSED=0
STAGE_TMP=""
FETCHED_DIR=""

# --- pinned WhiteSur commits (change deliberately, then re-test the ISO) ----
GTK_THEME_REPO="vinceliuice/WhiteSur-gtk-theme"
GTK_THEME_REF="d5782652d412137e26fb8ff55b55a5572e4c6995"
ICON_THEME_REPO="vinceliuice/WhiteSur-icon-theme"
ICON_THEME_REF="73d8040da51a9ed74e47c7366e7e9ff437601a5c"
CURSOR_THEME_REPO="vinceliuice/WhiteSur-cursors"
CURSOR_THEME_REF="e190baf618ed95ee217d2fd45589bd309b37672b"
THEME_CACHE="${PRISMOS_ARCHISO_THEME_CACHE:-${XDG_CACHE_HOME:-${HOME:-/root}/.cache}/prismos-archiso-themes}"

log()  { printf '[build_archiso] %s\n' "$*"; }
warn() { printf '[build_archiso] WARNING: %s\n' "$*" >&2; }

# In GitHub Actions, emit ::error:: workflow commands so the failure text is
# visible in the check-run annotations (the job log itself needs a login).
gh_error() {
    local msg="$1"
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
        msg="${msg//%/%25}"
        msg="${msg//$'\r'/}"
        msg="${msg//$'\n'/%0A}"
        printf '::error title=build_archiso::%s\n' "${msg}"
    fi
}

die() {
    printf '[build_archiso] ERROR: %s\n' "$*" >&2
    gh_error "$*"
    exit 1
}

# Like die(), but also prints and publishes the tail of a captured log file.
fail_with_log() { # fail_with_log <message> <logfile>
    local message="$1" logfile="$2" tailtext=""
    if [[ -f "${logfile}" ]]; then
        tailtext="$(tail -n 50 "${logfile}" 2>/dev/null || true)"
    fi
    [[ -n "${tailtext}" ]] && printf '%s\n' "${tailtext}" >&2
    printf '[build_archiso] ERROR: %s\n' "${message}" >&2
    if [[ -n "${GITHUB_ACTIONS:-}" && -n "${tailtext}" ]]; then
        local combined="${message}"$'\n'"${tailtext}"
        local escaped="${combined//%/%25}"
        escaped="${escaped//$'\r'/}"
        escaped="${escaped//$'\n'/%0A}"
        printf '::error title=build_archiso::%s\n' "${escaped}"
    else
        gh_error "${message}"
    fi
    exit 1
}

cleanup() {
    if [[ -n "${STAGE_TMP}" && -d "${STAGE_TMP}" ]]; then
        rm -rf -- "${STAGE_TMP}"
    fi
}
trap cleanup EXIT

usage() {
    cat <<'EOF'
prismOS Arch - archiso build script

Usage:
  sudo ./scripts/build_archiso.sh [OPTIONS]
  ./scripts/build_archiso.sh --check [--verbose]

Options:
  --out-dir DIR     Output directory (default: output/archiso)
  --work-dir DIR    mkarchiso work directory; must not exist yet
                    (default: a fresh directory under $TMPDIR, removed at the end)
  --skip-themes     Reuse the WhiteSur themes already staged in
                    archiso/profile/airootfs (no network, faster rebuilds)
  --check           Run the static profile checks and exit (no root needed,
                    works on any Linux distribution)
  --verbose         Print every passed check (with --check)
  -h, --help        Show this help

Build host requirements (inside the Arch container or an Arch machine):
  pacman -S --needed archiso openssl sassc glib2 libxml2 imagemagick gtk-update-icon-cache sudo which

Result:
  output/archiso/prismos-<YYYY.MM.DD>-x86_64.iso
  output/archiso/prismos-<YYYY.MM.DD>-x86_64.iso.sha256
  output/archiso/prismos-<YYYY.MM.DD>-x86_64.iso.info
  output/archiso/build-archiso-<timestamp>.log
EOF
}

# -----------------------------------------------------------------------------
#  Static checks (safe everywhere: no root, no Arch tools required)
# -----------------------------------------------------------------------------
ok() {
    CHECKS_PASSED=$((CHECKS_PASSED + 1))
    if (( VERBOSE )); then
        printf '  ok  %s\n' "$*"
    fi
}

run_checks() {
    local f

    # 1. required files
    local required=(
        profiledef.sh packages.x86_64 pacman.conf
        syslinux/syslinux.cfg syslinux/archiso_sys.cfg syslinux/archiso_head.cfg
        syslinux/archiso_sys-linux.cfg syslinux/archiso_tail.cfg
        efiboot/loader/loader.conf efiboot/loader/entries/01-prismos.conf
        airootfs/etc/hostname airootfs/etc/passwd airootfs/etc/shadow
        airootfs/etc/sysusers.d/prismos.conf airootfs/etc/sudoers.d/10-prismos
        airootfs/etc/mkinitcpio.conf.d/archiso.conf airootfs/etc/systemd/zram-generator.conf
        airootfs/etc/lightdm/lightdm.conf airootfs/etc/lightdm/lightdm-gtk-greeter.conf
        airootfs/etc/pam.d/lightdm-autologin
        airootfs/usr/local/bin/prismos-first-login
        airootfs/usr/local/bin/prismos-install
        airootfs/usr/local/bin/prismos-about
        airootfs/usr/local/bin/prismos-launchpad
        airootfs/usr/share/icons/prismos-menu.svg
        airootfs/usr/share/icons/hicolor/scalable/apps/prismos-installer.svg
        airootfs/usr/share/icons/hicolor/scalable/apps/prismos-logo.svg
        airootfs/usr/share/icons/hicolor/scalable/apps/prismos-launchpad.svg
        airootfs/usr/share/backgrounds/prismos/wallpaper.svg
        airootfs/usr/share/backgrounds/prismos/wallpaper-dark.svg
        airootfs/usr/share/backgrounds/prismos/wallpaper-flow.png
        airootfs/usr/share/backgrounds/prismos/wallpaper-flow-dark.png
        airootfs/usr/share/prismos/rofi/prismos.rasi
        airootfs/usr/share/prismos/rofi/launchpad.rasi
        airootfs/usr/share/applications/prismos-install.desktop
        airootfs/usr/share/applications/prismos-about.desktop
        airootfs/usr/share/applications/prismos-launchpad.desktop
        airootfs/etc/skel/Desktop/installa-prismos.desktop
    )
    for f in "${required[@]}"; do
        [[ -f "${PROFILE_DIR}/${f}" ]] || die "missing profile file: archiso/profile/${f}"
    done
    ok "required profile files (${#required[@]})"

    # 2. shell syntax
    local sh
    for sh in \
        "${PROFILE_DIR}/profiledef.sh" \
        "${AIROOTFS}/usr/local/bin/prismos-first-login" \
        "${AIROOTFS}/usr/local/bin/prismos-install" \
        "${AIROOTFS}/usr/local/bin/prismos-about" \
        "${AIROOTFS}/usr/local/bin/prismos-launchpad"; do
        bash -n "${sh}" || die "bash syntax error: ${sh#${REPO_ROOT}/}"
    done
    ok "bash syntax"

    # 3. package list and mandatory packages
    local pkg_count
    pkg_count="$(grep -cEv '^[[:space:]]*(#|$)' "${PROFILE_DIR}/packages.x86_64" || true)"
    [[ "${pkg_count}" -ge 20 ]] || die "packages.x86_64 looks truncated (${pkg_count} packages)"
    for f in linux-lts mkinitcpio mkinitcpio-archiso syslinux base networkmanager lightdm lightdm-gtk-greeter plank rofi xfce4-panel xfce4-whiskermenu-plugin firefox inter-font grub efibootmgr rsync zenity arch-install-scripts parole pragha orage catfish gst-libav; do
        grep -qx "${f}" "${PROFILE_DIR}/packages.x86_64" || die "mandatory package missing from packages.x86_64: ${f}"
    done
    local dupes
    dupes="$(grep -vE '^[[:space:]]*(#|$)' "${PROFILE_DIR}/packages.x86_64" | sort | uniq -d | tr '\n' ' ')"
    [[ -z "${dupes}" ]] || die "duplicate packages in packages.x86_64: ${dupes}"
    ok "package list (${pkg_count} packages, no duplicates)"

    # 4. kernel image names consistent with the kernel package
    grep -q '^linux-lts$' "${PROFILE_DIR}/packages.x86_64" || die "linux-lts missing"
    grep -q 'vmlinuz-linux-lts' "${PROFILE_DIR}/syslinux/archiso_sys-linux.cfg" || die "BIOS boot: vmlinuz-linux-lts missing"
    grep -q 'initramfs-linux-lts.img' "${PROFILE_DIR}/syslinux/archiso_sys-linux.cfg" || die "BIOS boot: initramfs-linux-lts.img missing"
    grep -q 'vmlinuz-linux-lts' "${PROFILE_DIR}/efiboot/loader/entries/01-prismos.conf" || die "UEFI boot: vmlinuz-linux-lts missing"
    grep -q 'initramfs-linux-lts.img' "${PROFILE_DIR}/efiboot/loader/entries/01-prismos.conf" || die "UEFI boot: initramfs-linux-lts.img missing"
    ok "boot entries match linux-lts"

    # 5. XML and SVG well-formedness (Xfconf channels, menu icon, wallpapers)
    if command -v python3 >/dev/null 2>&1; then
        python3 - "${AIROOTFS}" <<'PY' || die "invalid XML or SVG file (details above)"
import pathlib, sys, xml.etree.ElementTree as ET
root = pathlib.Path(sys.argv[1])
bad, count = [], 0
for pattern in ("*.xml", "*.svg"):
    for path in root.rglob(pattern):
        count += 1
        try:
            ET.parse(path)
        except Exception as exc:  # noqa: BLE001
            bad.append(f"{path.relative_to(root)}: {exc}")
if bad:
    print("\n".join(bad), file=sys.stderr)
    sys.exit(1)
print(f"  ok  XML/SVG well-formed ({count} files)", file=sys.stderr)
PY
        ok "XML/SVG well-formed"
    elif command -v xmllint >/dev/null 2>&1; then
        while IFS= read -r -d '' f; do
            xmllint --noout "${f}" || die "invalid XML or SVG: ${f}"
        done < <(find "${AIROOTFS}" -type f \( -name '*.xml' -o -name '*.svg' \) -print0)
        ok "XML/SVG well-formed (xmllint)"
    else
        warn "neither python3 nor xmllint found: XML/SVG well-formedness not checked"
    fi

    # 6. live user, password policy, autologin
    grep -q '^prismos:x:1000:1000:.*:/home/prismos:/bin/bash$' "${AIROOTFS}/etc/passwd" || die "passwd: prismos entry missing or wrong"
    grep -q '^prismos:!' "${AIROOTFS}/etc/shadow" || die "shadow: prismos password is not locked"
    grep -qx 'g prismos 1000' "${AIROOTFS}/etc/sysusers.d/prismos.conf" || die "sysusers drop-in: prismos group missing"
    local lightdm_conf="${AIROOTFS}/etc/lightdm/lightdm.conf"
    grep -q '^autologin-user=prismos$' "${lightdm_conf}" || die "lightdm.conf: autologin-user not set to prismos"
    grep -q '^autologin-user-timeout=0$' "${lightdm_conf}" || die "lightdm.conf: autologin-user-timeout=0 missing"
    grep -q '^autologin-session=xfce$' "${lightdm_conf}" || die "lightdm.conf: autologin-session=xfce missing"
    grep -q '^user-session=xfce$' "${lightdm_conf}" || die "lightdm.conf: user-session=xfce missing"
    grep -q '^greeter-session=lightdm-gtk-greeter$' "${lightdm_conf}" || die "lightdm.conf: greeter-session missing"
    # Without session-wrapper LightDM uses the upstream default "lightdm-session",
    # which does not exist on Arch: the autologin session dies and the greeter is shown.
    grep -q '^session-wrapper=/etc/lightdm/Xsession$' "${lightdm_conf}" || die "lightdm.conf: session-wrapper=/etc/lightdm/Xsession missing (autologin would fall back to the greeter)"
    grep -q 'pam_permit.so' "${AIROOTFS}/etc/pam.d/lightdm-autologin" || die "lightdm-autologin PAM: pam_permit.so missing"
    grep -q 'NOPASSWD: ALL' "${AIROOTFS}/etc/sudoers.d/10-prismos" || die "sudoers drop-in: NOPASSWD rule missing"
    ok "user prismos, locked password, LightDM autologin, passwordless sudo"

    # 7. cross-references between skel configuration and staged files
    local skel="${AIROOTFS}/etc/skel"
    grep -q '/usr/share/icons/prismos-menu.svg' "${skel}/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml" || die "panel XML: prismOS menu icon not referenced"
    grep -q '/usr/share/prismos/rofi/prismos.rasi' "${skel}/.config/rofi/config.rasi" || die "rofi config: theme path missing"
    local desktop_xml="${skel}/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml"
    grep -q '/usr/share/backgrounds/prismos/wallpaper-flow.png' "${desktop_xml}" || die "desktop XML: default wallpaper not referenced"
    grep -q 'name="style" type="int" value="2"' "${desktop_xml}" || die "desktop XML: desktop icon style (files) not enabled"
    grep -q '/usr/share/backgrounds/prismos/wallpaper-flow.png' "${AIROOTFS}/etc/lightdm/lightdm-gtk-greeter.conf" || die "greeter config: wallpaper not referenced"
    grep -q 'wallpaper-flow.png' "${AIROOTFS}/usr/local/bin/prismos-first-login" || die "first-login helper: default wallpaper not referenced"
    grep -q '/usr/local/bin/prismos-first-login' "${skel}/.config/autostart/prismos-first-login.desktop" || die "autostart: first-login helper not referenced"
    grep -q 'Theme=WhiteSur-Light' "${skel}/.config/plank/dock1/settings" || die "plank settings: WhiteSur-Light theme not selected"
    grep -q '/usr/local/bin/prismos-launchpad' "${skel}/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-keyboard-shortcuts.xml" || die "keyboard shortcuts: Launchpad (Super+A) not bound"
    grep -q '/usr/share/prismos/rofi/launchpad.rasi' "${AIROOTFS}/usr/local/bin/prismos-launchpad" || die "launchpad: rofi theme path missing"
    ok "skel configuration cross-references"

    # 7b. application entries and the desktop installer icon point at existing scripts
    local entry exec_path
    for entry in \
        "${AIROOTFS}/usr/share/applications/prismos-install.desktop" \
        "${AIROOTFS}/usr/share/applications/prismos-about.desktop" \
        "${AIROOTFS}/usr/share/applications/prismos-launchpad.desktop" \
        "${AIROOTFS}/etc/skel/Desktop/installa-prismos.desktop"; do
        [[ -f "${entry}" ]] || die "missing desktop entry: ${entry#${AIROOTFS}/}"
        exec_path="$(sed -n 's/^Exec=//p' "${entry}" | head -n1)"
        [[ -n "${exec_path}" && -x "${AIROOTFS}${exec_path}" ]] || die "desktop entry ${entry#${AIROOTFS}/}: Exec target missing or not executable: ${exec_path}"
        grep -q '^Type=Application$' "${entry}" || die "desktop entry ${entry#${AIROOTFS}/}: Type=Application missing"
        grep -q '^Name=' "${entry}" || die "desktop entry ${entry#${AIROOTFS}/}: Name missing"
        grep -q '^Icon=' "${entry}" || die "desktop entry ${entry#${AIROOTFS}/}: Icon missing"
    done
    grep -q '/usr/local/bin/prismos-install' "${skel}/Desktop/installa-prismos.desktop" || die "desktop icon: installer not referenced"
    ok "desktop entries and desktop installer icon"

    # 8. dock launchers reference desktop files shipped by the package list
    local launcher desktop
    for launcher in "${skel}"/.config/plank/dock1/launchers/*.dockitem; do
        desktop="$(sed -n 's|^Launcher=file:///usr/share/applications/||p' "${launcher}")"
        [[ -n "${desktop}" ]] || continue
        case "${desktop}" in
            firefox.desktop) grep -qx firefox "${PROFILE_DIR}/packages.x86_64" || die "dock: firefox.desktop but firefox is not in packages.x86_64" ;;
            thunar.desktop) grep -qx thunar "${PROFILE_DIR}/packages.x86_64" || die "dock: thunar.desktop but thunar is not in packages.x86_64" ;;
            xfce4-terminal.desktop) grep -qx xfce4-terminal "${PROFILE_DIR}/packages.x86_64" || die "dock: xfce4-terminal.desktop but package missing" ;;
            org.xfce.mousepad.desktop) grep -qx mousepad "${PROFILE_DIR}/packages.x86_64" || die "dock: mousepad.desktop but package missing" ;;
            org.xfce.ristretto.desktop) grep -qx ristretto "${PROFILE_DIR}/packages.x86_64" || die "dock: ristretto.desktop but package missing" ;;
            atril.desktop) grep -qx atril "${PROFILE_DIR}/packages.x86_64" || die "dock: atril.desktop but package missing" ;;
            xfce-settings-manager.desktop) grep -qx xfce4-settings "${PROFILE_DIR}/packages.x86_64" || die "dock: settings desktop but xfce4-settings missing" ;;
            prismos-launchpad.desktop) [[ -f "${AIROOTFS}/usr/share/applications/prismos-launchpad.desktop" ]] || die "dock: launchpad desktop entry missing" ;;
            *) die "dock: unchecked desktop entry ${desktop} in $(basename "${launcher}")" ;;
        esac
    done
    ok "dock launchers match packages"

    # 9. file_permissions targets exist in airootfs (mkarchiso would warn)
    for f in /etc/shadow /etc/sudoers.d/10-prismos /usr/local/bin/prismos-first-login \
             /usr/local/bin/prismos-install /usr/local/bin/prismos-about /usr/local/bin/prismos-launchpad \
             /etc/skel/Desktop/installa-prismos.desktop; do
        [[ -e "${AIROOTFS}${f}" ]] || die "file_permissions target missing in airootfs: ${f}"
    done
    ok "file_permissions targets"

    # 10. theme pins
    local sha
    for sha in "${GTK_THEME_REF}" "${ICON_THEME_REF}" "${CURSOR_THEME_REF}"; do
        [[ "${sha}" =~ ^[0-9a-f]{40}$ ]] || die "theme pin is not a 40-char commit SHA: ${sha}"
    done
    ok "theme pins (40-char commit SHAs)"

    # 11. disk installer wiring: offline copy, partition tools, BIOS + UEFI GRUB
    local installer="${AIROOTFS}/usr/local/bin/prismos-install"
    local needle
    for needle in '/run/archiso/airootfs' 'sfdisk' 'mkfs.ext4' 'mkfs.vfat' 'genfstab' \
                  'rsync' 'arch-chroot' 'mkinitcpio -P' 'grub-install --target=i386-pc' \
                  'grub-install --target=x86_64-efi' 'grub-mkconfig' 'systemctl enable lightdm.service' \
                  '/usr/lib/modules/*/vmlinuz' '/boot/vmlinuz-linux-lts'; do
        grep -qF -- "${needle}" "${installer}" || die "prismos-install: expected step missing: ${needle}"
    done
    for f in grub efibootmgr rsync zenity arch-install-scripts dosfstools e2fsprogs archlinux-keyring pacman-mirrorlist; do
        grep -qx "${f}" "${PROFILE_DIR}/packages.x86_64" || die "prismos-install needs package missing from packages.x86_64: ${f}"
    done
    ok "disk installer (offline copy, BIOS + UEFI GRUB)"
}

# -----------------------------------------------------------------------------
#  Theme staging (build time, pinned archives, staged into the profile airootfs)
# -----------------------------------------------------------------------------
fetch_theme() { # fetch_theme <gitHub owner/repo> <commit-sha> <cache-name>; sets FETCHED_DIR
    local repo="$1" ref="$2" name="$3"
    local tarball="${THEME_CACHE}/${name}-${ref:0:12}.tar.gz"
    mkdir -p "${THEME_CACHE}"
    if [[ ! -s "${tarball}" ]]; then
        log "downloading ${repo}@${ref:0:12}"
        curl -fsSL --retry 3 --retry-delay 2 -o "${tarball}.part" \
            "https://github.com/${repo}/archive/${ref}.tar.gz" \
            || die "download failed: ${repo}@${ref}"
        mv -f "${tarball}.part" "${tarball}"
    fi
    local dest
    dest="$(mktemp -d "${STAGE_TMP}/src-${name}.XXXXXX")"
    tar -xzf "${tarball}" -C "${dest}" || die "cannot extract ${tarball}"
    FETCHED_DIR="$(find "${dest}" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    [[ -n "${FETCHED_DIR}" && -d "${FETCHED_DIR}" ]] || die "unexpected archive layout: ${tarball}"
}

stage_themes() {
    command -v curl >/dev/null 2>&1 || die "curl is required to download the WhiteSur themes"
    STAGE_TMP="$(mktemp -d "${TMPDIR:-/tmp}/prismos-themes.XXXXXX")"
    local gtk_src icon_src cursor_src
    local share="${AIROOTFS}/usr/share"
    local themes_dest="${share}/themes"
    local icons_dest="${share}/icons"
    local logf="${STAGE_TMP}/theme-install.log"
    # WhiteSur's installer sets MY_USERNAME from SUDO_USER / logname / USER and
    # runs under `set -Eeo pipefail`. In containers (no SUDO_USER, no login name,
    # USER unset) the empty name makes `getent passwd ""` fail and the script
    # exits silently before printing anything. It also calls `setterm -cursor`
    # (through start_animation) and `clear` in its error reporter, which abort
    # the script when TERM is unset or dumb. Pin a valid account (root inside the
    # build container, the sudo caller on a desktop) and a usable TERM.
    local theme_env=(env "SUDO_USER=${SUDO_USER:-root}" "USER=${USER:-root}" "TERM=xterm")

    # --- WhiteSur GTK / Xfwm4 / Plank themes: light + dark, normal opacity ----
    fetch_theme "${GTK_THEME_REPO}" "${GTK_THEME_REF}" whitesur-gtk
    gtk_src="${FETCHED_DIR}"
    rm -rf -- "${themes_dest}/WhiteSur-Light" "${themes_dest}/WhiteSur-Dark"
    mkdir -p "${themes_dest}"
    log "installing WhiteSur GTK/Xfwm4 themes (Light + Dark, sassc)"
    if ! ( cd "${gtk_src}" && "${theme_env[@]}" bash ./install.sh -d "${themes_dest}" -c light -c dark -o normal -a normal -t default -s standard ) >"${logf}" 2>&1; then
        fail_with_log "WhiteSur-gtk-theme install.sh failed (last 50 log lines follow)" "${logf}"
    fi
    local variant
    for variant in Light Dark; do
        [[ -f "${themes_dest}/WhiteSur-${variant}/gtk-3.0/gtk.css" ]] || fail_with_log "WhiteSur-${variant}: gtk-3.0/gtk.css was not produced (log tail follows)" "${logf}"
        [[ -f "${themes_dest}/WhiteSur-${variant}/xfwm4/themerc" ]] || die "WhiteSur-${variant}: xfwm4 theme was not produced"
        [[ -f "${themes_dest}/WhiteSur-${variant}/plank/dock.theme" ]] || die "WhiteSur-${variant}: plank theme was not produced"
    done

    # --- WhiteSur icons (default accent/theme variant) ------------------------
    fetch_theme "${ICON_THEME_REPO}" "${ICON_THEME_REF}" whitesur-icon
    icon_src="${FETCHED_DIR}"
    rm -rf -- "${icons_dest}/WhiteSur" "${icons_dest}/WhiteSur-light" "${icons_dest}/WhiteSur-dark"
    mkdir -p "${icons_dest}"
    log "installing WhiteSur icon theme"
    if ! ( cd "${icon_src}" && "${theme_env[@]}" bash ./install.sh -d "${icons_dest}" -t default ) >"${logf}" 2>&1; then
        fail_with_log "WhiteSur-icon-theme install.sh failed (last 50 log lines follow)" "${logf}"
    fi
    [[ -f "${icons_dest}/WhiteSur/index.theme" ]] || die "WhiteSur icon theme: index.theme was not produced"

    # --- WhiteSur cursors (shipped prebuilt in dist/) -------------------------
    fetch_theme "${CURSOR_THEME_REPO}" "${CURSOR_THEME_REF}" whitesur-cursors
    cursor_src="${FETCHED_DIR}"
    [[ -d "${cursor_src}/dist" ]] || die "WhiteSur-cursors: dist/ missing in ${cursor_src}"
    rm -rf -- "${icons_dest}/WhiteSur-cursors"
    mkdir -p "${icons_dest}/WhiteSur-cursors"
    cp -a -- "${cursor_src}/dist/." "${icons_dest}/WhiteSur-cursors/"
    [[ -f "${icons_dest}/WhiteSur-cursors/cursor.theme" || -f "${icons_dest}/WhiteSur-cursors/index.theme" ]] \
        || die "WhiteSur-cursors: cursor.theme/index.theme missing"

    # --- Plank dock themes (system directory read by Plank) -------------------
    local plank_dest="${share}/plank/themes"
    mkdir -p "${plank_dest}/WhiteSur-Light" "${plank_dest}/WhiteSur-Dark"
    install -m 0644 "${themes_dest}/WhiteSur-Light/plank/dock.theme" "${plank_dest}/WhiteSur-Light/dock.theme"
    install -m 0644 "${themes_dest}/WhiteSur-Dark/plank/dock.theme" "${plank_dest}/WhiteSur-Dark/dock.theme"

    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -f -t "${icons_dest}/WhiteSur" >/dev/null 2>&1 || true
    fi
    log "themes staged in archiso/profile/airootfs/usr/share"
}

# -----------------------------------------------------------------------------
#  Build
# -----------------------------------------------------------------------------
require_build_tools() {
    (( EUID == 0 )) || die "mkarchiso needs root (loop mounts and chroot). Use sudo, a privileged archlinux container, or the GitHub Actions workflow. '--check' works without root."
    [[ -f "${PROFILE_DIR}/profiledef.sh" ]] || die "profile not found: ${PROFILE_DIR}"
    local missing=()
    local c
    for c in mkarchiso pacstrap mksquashfs xorriso mkfs.fat mmd mcopy openssl tar curl; do
        command -v "${c}" >/dev/null 2>&1 || missing+=("${c}")
    done
    if (( SKIP_THEMES == 0 )); then
        for c in sassc glib-compile-resources xmllint magick gtk-update-icon-cache sudo; do
            command -v "${c}" >/dev/null 2>&1 || missing+=("${c}")
        done
    fi
    if (( ${#missing[@]} > 0 )); then
        printf '[build_archiso] ERROR: missing build tools: %s\n' "${missing[*]}" >&2
        printf '  On Arch:  sudo pacman -S --needed archiso openssl sassc glib2 libxml2 imagemagick gtk-update-icon-cache sudo which\n' >&2
        printf '  In CI:    .github/workflows/build-archiso.yml installs them in archlinux:base-devel\n' >&2
        exit 1
    fi
}

build_iso() {
    require_build_tools

    if (( SKIP_THEMES == 0 )); then
        stage_themes
    else
        log "--skip-themes: reusing themes already staged in archiso/profile/airootfs"
        [[ -f "${AIROOTFS}/usr/share/themes/WhiteSur-Light/gtk-3.0/gtk.css" ]] \
            || die "--skip-themes given but WhiteSur themes are not staged yet"
        [[ -f "${AIROOTFS}/usr/share/icons/WhiteSur/index.theme" ]] \
            || die "--skip-themes given but WhiteSur icons are not staged yet"
    fi

    mkdir -p "${OUT_DIR}"
    OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
    if [[ -z "${WORK_DIR}" ]]; then
        WORK_DIR="${TMPDIR:-/tmp}/prismos-archiso-work.$$"
    fi
    [[ ! -e "${WORK_DIR}" ]] || die "--work-dir must not exist (mkarchiso -r creates and deletes it): ${WORK_DIR}"

    local log_file="${OUT_DIR}/build-archiso-$(date -u +%Y%m%d-%H%M%S).log"
    log "profile : ${PROFILE_DIR}"
    log "work dir: ${WORK_DIR}"
    log "output  : ${OUT_DIR}"

    local rc=0
    set +e
    mkarchiso -v -r -w "${WORK_DIR}" -o "${OUT_DIR}" "${PROFILE_DIR}" 2>&1 | tee "${log_file}"
    rc="${PIPESTATUS[0]}"
    set -e
    (( rc == 0 )) || die "mkarchiso failed (exit ${rc}); full log: ${log_file}"

    local iso
    iso="$(find "${OUT_DIR}" -maxdepth 1 -type f -name 'prismos-*.iso' -printf '%T@ %p\n' | sort -n | tail -n1 | cut -d' ' -f2-)"
    [[ -n "${iso}" && -f "${iso}" ]] || die "mkarchiso finished but no prismos-*.iso was found in ${OUT_DIR}"

    local iso_name sha size pkg_count
    iso_name="$(basename "${iso}")"
    sha="$(sha256sum "${iso}" | awk '{print $1}')"
    size="$(stat -c '%s' "${iso}")"
    pkg_count="$(grep -cEv '^[[:space:]]*(#|$)' "${PROFILE_DIR}/packages.x86_64" || true)"
    ( cd "${OUT_DIR}" && printf '%s  %s\n' "${sha}" "${iso_name}" > "${iso_name}.sha256" )
    {
        echo "name=${iso_name}"
        echo "sha256=${sha}"
        echo "size_bytes=${size}"
        echo "built=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "profile=archiso/profile"
        echo "kernel=linux-lts"
        echo "desktop=Xfce 4.20 + WhiteSur (GTK3, x86-64 baseline), installer=prismos-install (BIOS+UEFI)"
        echo "packages=${pkg_count}"
        echo "git_commit=$(git -C "${REPO_ROOT}" rev-parse --short HEAD 2>/dev/null || echo unknown)"
        echo "themes=WhiteSur-gtk@${GTK_THEME_REF:0:12} WhiteSur-icon@${ICON_THEME_REF:0:12} WhiteSur-cursors@${CURSOR_THEME_REF:0:12}"
    } > "${iso}.info"

    log "ISO ready: ${iso}"
    log "size     : ${size} bytes"
    log "SHA-256  : ${sha}"
    log "checksum : ${iso}.sha256"
}

# -----------------------------------------------------------------------------
#  Main
# -----------------------------------------------------------------------------
while (( $# > 0 )); do
    case "$1" in
        --out-dir)
            [[ $# -ge 2 ]] || die "--out-dir needs a value"
            OUT_DIR="$2"
            shift 2
            ;;
        --work-dir)
            [[ $# -ge 2 ]] || die "--work-dir needs a value"
            WORK_DIR="$2"
            shift 2
            ;;
        --skip-themes)
            SKIP_THEMES=1
            shift
            ;;
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --verbose)
            VERBOSE=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "unknown option '$1' (see --help)"
            ;;
    esac
done

run_checks
if (( CHECK_ONLY )); then
    printf 'archiso profile check: OK (%d checks)\n' "${CHECKS_PASSED}"
    exit 0
fi

build_iso
