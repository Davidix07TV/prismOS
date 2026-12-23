# prismOS Arch — macOS-like Xfce live and installable ISO built with archiso

A second, **independent** build path in the same repository. It uses
[archiso](https://wiki.archlinux.org/title/Archiso) and the official Arch Linux
repositories to produce a macOS-like desktop that runs live from DVD/USB and
can install itself to an internal disk with one desktop icon. It does not touch
the ChromiumOS sources (`overlays/`, `kernel/`, `scripts/build_iso.sh`).

Why it exists: the ChromiumOS build needs a ~100 GB checkout, a `cros_sdk`
chroot, 150 GB of free disk and 8–15 hours, so free GitHub-hosted runners cannot
build it. The archiso path needs no ChromiumOS tree and no compilation: the
[`build-archiso`](../.github/workflows/build-archiso.yml) workflow builds the ISO
in a privileged `archlinux` container on a standard `ubuntu-latest` runner and
uploads it as a workflow artifact.

---

## 1. What the image contains

| Layer | Choice |
|---|---|
| Base | Arch Linux x86-64, kernel **linux-lts**, zram swap (`zram-generator`, zstd) |
| Desktop | **Xfce 4.20** on X11 (GTK3), `xfwm4` compositing, no Qt / KDE / GNOME desktop |
| Theme | **WhiteSur** Light (GTK, Xfwm4, Plank), WhiteSur icons, WhiteSur cursors, Inter font |
| Menu bar | Top panel: prismOS menu (Whisker) on the left; volume, battery, tray, clock on the right |
| Dock | **Plank**, bottom, centred, always visible, WhiteSur dock theme, pinned apps + Launchpad + Trash |
| Spotlight | **rofi** (`Super+Space`) with a rounded translucent dark theme |
| Launchpad | **rofi** app grid (`Super+A`, dock icon) with a six-column icon layout |
| Login | **LightDM** + GTK greeter (WhiteSur + wallpaper), autologin as `prismos` |
| Apps | Firefox, Thunar, Terminal, Mousepad, Ristretto, Atril, Galculator, Xarchiver, Parole (video), Pragha (music), Orage (calendar), Catfish (file search), Settings |
| Installer | Desktop icon and menu entry **“Installa prismOS”**: offline copy of the live system to a disk, GRUB for BIOS + UEFI |
| About | Menu entry **“Informazioni su prismOS”** (macOS “About This Mac”-style hardware summary) |
| System | NetworkManager applet, PipeWire + WirePlumber, Bluetooth (blueman), polkit-gnome |
| Wallpaper | Original “flow” PNG artwork (`wallpaper-flow.png`, light + dark `wallpaper-flow-dark.png`) plus vector “folded dunes” SVGs; no Apple artwork |

Live user: `prismos` (UID/GID 1000), autologin without password, passwordless
`sudo` (`/etc/sudoers.d/10-prismos`). `root` has a locked password. In the live
session everything runs from RAM: changes are lost at reboot. The installed
system keeps the same desktop and the same autologin user.

Original files live in [`archiso/profile/`](../archiso/profile/):

- `profiledef.sh`, `packages.x86_64`, `pacman.conf`
- `syslinux/` (BIOS menu) and `efiboot/` (UEFI systemd-boot entry)
- `airootfs/` — `/etc` overrides (passwd, shadow, LightDM, PAM, sysusers, sudoers,
  mkinitcpio-archiso, zram, systemd unit links), `/etc/skel` Xfce/xfconf/Plank/rofi
  configuration, the `Desktop/installa-prismos.desktop` icon, the first-login
  helper, the installer (`prismos-install`), About (`prismos-about`), Launchpad
  (`prismos-launchpad`), desktop entries, icons and wallpapers.

---

## 2. Hardware and CPU notes

- **Target**: x86-64 PCs with BIOS or UEFI, 1 GB RAM minimum (2 GB recommended),
  Intel Gen5 / Ironlake (2010–2012 laptops), AMD and NVIDIA GPUs via the standard
  Xorg drivers. `xf86-video-intel`, `xf86-video-ati`, `xf86-video-amdgpu`,
  `xf86-video-nouveau`, `xf86-video-vesa`, Mesa and `libva-intel-driver` are included.
- **No Qt 6 desktop, no KDE Plasma, no LXQt**: Qt 6.10+ upstream binaries moved
  to the x86-64-v2 baseline (SSE4.2 + POPCNT), which the CPUs targeted by prismOS
  (Pentium P6100, Celeron P4500) do not have. Arch itself still builds official
  packages for the plain x86-64 baseline, and the whole desktop here is the
  GTK3/Xfce stack, so it is designed to run on those CPUs. The installer dialogs
  use `zenity` (GTK4 + libadwaita libraries, no Qt).
- **Honest caveat**: the static checks and CI cannot execute the ISO on a real
  SSE4.2-less CPU, and the assistant cannot run the installer in a VM. Test on
  the actual target machine before relying on it, and open an issue if a
  package breaks the floor.
- **Filesystem of the live system**: SquashFS (`xz` + x86 BCJ filter, 1 MiB
  dictionary), initramfs compressed with `xz -9e`.

---

## 3. Build

### 3.1 GitHub Actions (no Linux machine needed)

The [`build-archiso`](../.github/workflows/build-archiso.yml) workflow runs on
every push to `main` / `arena/**` and on manual dispatch:

1. `validate` — bash syntax and `scripts/build_archiso.sh --check --verbose`
   on `ubuntu-latest` (fast, unprivileged).
2. `build` — `archlinux:base-devel` container with `--privileged` on
   `ubuntu-latest`: installs `archiso`, theme build dependencies, runs
   `scripts/build_archiso.sh`, uploads the ISO.
3. Download the result from **Actions → build-archiso → run → Artifacts**:
   `prismOS-arch-<run_number>` contains `prismos-<date>-x86_64.iso`,
   `.sha256` and `.info` (retention: 7 days).

### 3.2 On an Arch Linux machine

```bash
sudo pacman -S --needed archiso openssl sassc glib2 libxml2 imagemagick gtk-update-icon-cache sudo which
sudo ./scripts/build_archiso.sh
```

### 3.3 From any Linux with Docker (Arch container, privileged)

```bash
docker run --rm --privileged -v "$PWD:/repo" -w /repo archlinux:base-devel bash -c '
  pacman-key --init && pacman-key --populate archlinux && \
  pacman -Syu --noconfirm --needed archiso openssl sassc glib2 libxml2 imagemagick gtk-update-icon-cache sudo which && \
  ./scripts/build_archiso.sh --out-dir /repo/output/archiso'
```

`mkarchiso` needs loop devices, mounts and chroot, hence `--privileged`.
Generated theme files are written into `archiso/profile/airootfs/usr/share/...`
(gitignored); as root inside the container they stay owned by root on the host.

### 3.4 Static checks everywhere (no root, no Arch tools)

```bash
./scripts/build_archiso.sh --check --verbose
```

Checks: required profile files, shell syntax (all scripts), package list
(mandatory packages, duplicates), boot entries matching `linux-lts`, XML/SVG
well-formedness of all Xfconf channels, menu icon and wallpapers, `prismos` user
+ locked password + autologin + PAM + sudoers, cross-references between skel
configs and staged files, desktop entries and the desktop installer icon against
the scripts they launch, dock launchers against the package list,
`file_permissions` targets, theme commit pins, and the installer wiring
(offline copy, partition tools, BIOS + UEFI GRUB, required packages).

### 3.5 What `scripts/build_archiso.sh` does

| Step | Action |
|---|---|
| 1 | Static checks (same as `--check`) |
| 2 | Downloads WhiteSur themes from GitHub **pinned to exact commits** (cached in `~/.cache/prismos-archiso-themes`, override with `PRISMOS_ARCHISO_THEME_CACHE`) |
| 3 | Stages them into `airootfs/usr/share`: WhiteSur Light + Dark (GTK, Xfwm4, Plank), WhiteSur icons, WhiteSur cursors, Plank dock themes |
| 4 | Runs `mkarchiso -v -r -w <work> -o <out> archiso/profile` (the `-r` work dir must not exist beforehand) |
| 5 | Writes `<iso>.sha256` and `<iso>.info`, prints size and SHA-256 |

Options: `--out-dir DIR` (default `output/archiso`), `--work-dir DIR`,
`--skip-themes` (reuse already staged themes, no network), `--check`,
`--verbose`, `-h|--help`.

The pinned theme commits are variables at the top of `scripts/build_archiso.sh`
(`GTK_THEME_REF`, `ICON_THEME_REF`, `CURSOR_THEME_REF`). Update them
deliberately and rebuild.

Output files:

| Path | Content |
|---|---|
| `output/archiso/prismos-<date>-x86_64.iso` | bootable live + installable ISO (BIOS + UEFI) |
| `output/archiso/prismos-<date>-x86_64.iso.sha256` | checksum (`sha256sum -c`) |
| `output/archiso/prismos-<date>-x86_64.iso.info` | size, commit, package count, theme pins |
| `output/archiso/build-archiso-<timestamp>.log` | complete mkarchiso log |

---

## 4. Flash, first boot and live session

```bash
sha256sum -c prismos-*-x86_64.iso.sha256
sudo dd if=prismos-*-x86_64.iso of=/dev/sdX bs=8M status=progress conv=fsync
```

From Windows: balenaEtcher ("Flash from file") or Rufus in **DD image mode**.
The boot menu has one entry ("prismOS Arch live desktop") for BIOS and one for
UEFI; `quiet` is passed to the kernel. LightDM logs in `prismos` automatically
and Xfce starts with the macOS-like session (first-login wallpaper helper runs
once from autostart).

Useful shortcuts and commands in the live session:

- `Super+Space` — Spotlight-style launcher (rofi); `Super+A` — Launchpad grid.
- `Print` — full screenshot; `Ctrl+Alt+T` — terminal.
- Right-click the desktop → *Desktop Settings* to change wallpaper.
- *Settings → Appearance* switches to the included `WhiteSur-Dark` theme (dark
  wallpaper: `/usr/share/backgrounds/prismos/wallpaper-flow-dark.png`).
- Menu → *Informazioni su prismOS* shows kernel, CPU, memory and graphics.
- `sudo pacman -S <pkg>` works (passwordless) but is **not** persistent live.

### 4.1 Install prismOS on the internal disk

Double-click the **“Installa prismOS”** icon on the desktop (also in the
application menu). The installer works **offline** from the live session:

1. Pick the target disk from a list (the live USB/DVD disk is hidden on
   purpose; mounted disks are refused). The disk must be at least 6 GiB.
2. Confirm the warning: **all data on the selected whole disk is erased**.
3. The installer partitions, formats, copies and configures the system with a
   progress window. Typical time in a VM: 1–3 minutes.
4. At the end, choose **“Riavvia ora”**, remove the ISO/USB and boot from the
   disk (BIOS or UEFI, matching the firmware mode used at install time).

What it does:

| Step | Detail |
|---|---|
| Partitioning | UEFI: GPT with a 1 GiB FAT32 ESP mounted at `/efi` + ext4 root (`/boot` stays on ext4). BIOS: MBR with one bootable ext4 partition |
| Copy | `rsync` of the live SquashFS (`/run/archiso/airootfs`) to the disk — no package downloads |
| fstab | `genfstab -U` (UUIDs) |
| Kernel and initramfs | The live image keeps `/boot` empty (the kernel stays on the ISO), so the installer copies `/usr/lib/modules/<kver>/vmlinuz` to `/boot/vmlinuz-linux-lts`; it removes the live `archiso` mkinitcpio drop-in, writes the standard hook set and runs `mkinitcpio -P` |
| Services | Enables `lightdm`, `NetworkManager`, `bluetooth`, `systemd-timesyncd`; new `machine-id`; `/etc/hosts` |
| Bootloader | **GRUB**: `grub-install --efi-directory=/efi` for `x86_64-efi` (NVRAM entry `prismOS` + `EFI/BOOT/BOOTX64.EFI` fallback) or `i386-pc` (MBR), then `grub-mkconfig` with a 3 s menu, `quiet` boot and distributor `prismOS` |
| Accounts | Same as live: autologin as `prismos`, locked password, passwordless `sudo`; set one with `passwd` if you want password prompts |

The installer log is `/tmp/prismos-install.log` (kept in the live session).
The desktop icon stays on the installed desktop, so the installer can be started
again from the installed system (not needed for normal use).

---

## 5. Limitations and next steps

- **Installer scope**: whole-disk only. No dual boot (the selected disk is
  erased completely), no manual partitioning, no LUKS encryption, no disk swap
  (zram is used), one user (`prismos`). Other disks are not touched. BIOS mode
  uses an MBR partition table, so disks larger than 2 TB need UEFI mode.
- **Offline copy**: the installed system is the live image itself, so it has no
  local package cache; updates need network (`sudo pacman -Syu`).
- **Locale**: `C.UTF-8` (English UI, as in the upstream releng ISO). Only the
  `C.UTF-8` locale is guaranteed to exist; Firefox and GTK handle UTF-8 content.
  Installer and About dialogs use Italian labels.
- **One browser**: Firefox. Substitute `chromium` in `packages.x86_64` if needed.
- **Theme updates** are manual: bump the commit pins, rebuild, re-test.
- **Verified scope**: the ISO builds in CI and the static checks pass; the
  desktop and the installer must be tested in a VM or on real hardware (the
  assistant has no VM here). The installed system boots with GRUB in the same
  firmware mode used during installation.
- **Natural next steps**: persistent storage (overlay) for the live session,
  optional dual-boot/partition selection, and an ISA scan of the built rootfs
  with `scripts/verify_legacy_cpu.sh`-style checks.

---

## 6. Troubleshooting

| Symptom | Cause | Remedy |
|---|---|---|
| Build fails: missing tool | Build host lacks archiso or theme deps | `sudo pacman -S --needed archiso openssl sassc glib2 libxml2 imagemagick gtk-update-icon-cache sudo which` |
| Build fails: `package not found` | Arch rolling renamed/dropped a package | update `archiso/profile/packages.x86_64`, run `--check` |
| `mkarchiso` permission / loop errors | not root or container not privileged | use `sudo`, or `--privileged` on the Arch container |
| Black screen at X start | GPU driver / compositing issue | at boot add `nomodeset`; disable compositing in *Settings → Window Manager Tweaks* |
| Greeter asks for a password instead of automatic login | LightDM user session failed to start (missing `session-wrapper` falls back to the non-existent `lightdm-session`) | keep `session-wrapper=/etc/lightdm/Xsession` in `lightdm.conf` (`--check` enforces it); inspect `journalctl -b -u lightdm` |
| No wallpaper at first login | monitor name not pre-seeded | log out/in (autostart helper sets it) or right-click desktop → *Desktop Settings* |
| No desktop icons / installer icon missing | desktop icon style not set to files | *Desktop Settings → Icons* style **Default**; check `~/Desktop/installa-prismos.desktop` |
| Installer icon does nothing | launcher lost its executable bit or the session is not live | `chmod +x ~/Desktop/installa-prismos.desktop`; `prismos-install` from a terminal shows the error |
| Installer list is empty | no writable disk (the live USB disk is hidden) or disks are read-only | attach/partition an internal or virtual disk (≥ 6 GiB); in VirtualBox create a VDI/VMDK disk |
| Installer refuses the disk | a partition of that disk is mounted/in use | unmount it, then reopen the installer |
| Installer fails during copy/initramfs/GRUB | disk error, full disk, unsupported firmware state | read `/tmp/prismos-install.log`; reboot and retry, or test in a VM |
| Installed system does not boot (firmware boot menu) | firmware mode differs from the install mode (BIOS vs UEFI) or the NVRAM entry is missing | enable/disable EFI to match; the UEFI install also writes `EFI/BOOT/BOOTX64.EFI` as fallback |
| GRUB rescue prompt after install | bootloader install was interrupted | reinstall from the live ISO (the whole disk is rewritten) |
| No dock | Plank did not start | run `plank &`, check `~/.config/autostart/plank.desktop` |
| `Super+Space` / `Super+A` do nothing | shortcut conflict | *Settings → Keyboard → Application Shortcuts*: bind `rofi -show drun -show-icons` and `/usr/local/bin/prismos-launchpad` |
| No Wi-Fi icon | NetworkManager applet not started | `nm-applet &`; check `systemctl status NetworkManager` |
| Dock theme looks grey/solid | Plank theme missing or compositing off | verify `/usr/share/plank/themes/WhiteSur-Light/dock.theme`, enable compositing |

---

## 7. Credits and licences

prismOS code and configuration in this repository are MIT (see `LICENSE`). The
image built from this profile contains third-party Arch packages and, staged at
build time, the themes by vinceliuice:
[WhiteSur-gtk-theme](https://github.com/vinceliuice/WhiteSur-gtk-theme),
[WhiteSur-icon-theme](https://github.com/vinceliuice/WhiteSur-icon-theme) and
[WhiteSur-cursors](https://github.com/vinceliuice/WhiteSur-cursors), each under
its own licence (see the `COPYING`/`LICENSE` files in those projects). The
wallpapers, app icons and the menu glyph in `archiso/profile/` are original
prismOS artwork; no macOS wallpapers, logos or trademarks are included.
