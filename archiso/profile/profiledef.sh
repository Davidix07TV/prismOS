#!/usr/bin/env bash
# shellcheck disable=SC2034
# =============================================================================
#  prismOS Arch - archiso profile definition
# -----------------------------------------------------------------------------
#  Lightweight, macOS-like live system for x86-64 hardware.
#  Separate from the ChromiumOS-based prismOS build: nothing in this directory
#  touches overlays/, kernel/ or scripts/build_iso.sh.
# =============================================================================

iso_name="prismos"
iso_label="PRISMOS_$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y%m)"
iso_publisher="prismOS <https://github.com/Davidix07TV/prismOS>"
iso_application="prismOS Arch - macOS-like Xfce live system with disk installer"
iso_version="$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y.%m.%d)"
install_dir="prismos"
buildmodes=('iso')
bootmodes=('bios.syslinux'
           'uefi.systemd-boot')
arch="x86_64"
pacman_conf="pacman.conf"

# SquashFS: xz with the x86 branch filter and a 1 MiB dictionary keeps the ISO
# small while staying acceptable on dual-core laptops from 2010-2012.
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'xz' '-Xbcj' 'x86' '-b' '1M' '-Xdict-size' '1M')

# Quiet boot: no kernel log flood over the desktop login.
kernel_params_x86_64="quiet"

file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/etc/sudoers.d/10-prismos"]="0:0:440"
  ["/usr/local/bin/prismos-first-login"]="0:0:755"
  ["/usr/local/bin/prismos-install"]="0:0:755"
  ["/usr/local/bin/prismos-about"]="0:0:755"
  ["/usr/local/bin/prismos-launchpad"]="0:0:755"
  # The desktop launcher must be executable so xfdesktop/Thunar runs it.
  ["/etc/skel/Desktop/installa-prismos.desktop"]="0:0:755"
)
