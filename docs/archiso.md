# prismOS Arch — macOS-like Xfce live ISO built with archiso

A second, **independent** build path in the same repository. It uses
[archiso](https://wiki.archlinux.org/title/Archiso) and the official Arch Linux
repositories to produce a macOS-like live desktop, and it does not touch the
ChromiumOS sources (`overlays/`, `kernel/`, `scripts/build_iso.sh`).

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
| Desktop | **Xfce 4.20** on X11 (GTK3), `xfwm4` compositing, no Qt / KDE / GNOME |
| Theme | **WhiteSur** Light (GTK, Xfwm4, Plank), WhiteSur icons, WhiteSur cursors, Inter font |
| Menu bar | Top panel: prismOS menu (Whisker) on the left; volume, battery, tray, clock on the right |
| Dock | **Plank**, bottom, centred, always visible, WhiteSur dock theme, pinned apps + Trash |
| Spotlight | **rofi** (`Super+Space`) with a rounded translucent dark theme |
| Login | **LightDM** + GTK greeter (WhiteSur + wallpaper), autologin as `prismos` |
| Apps | Firefox, Thunar, Terminal, Mousepad, Ristretto, Atril, Galculator, Xarchiver, Settings |
| System | NetworkManager applet, PipeWire + WirePlumber, Bluetooth (blueman), polkit-gnome |
| Wallpaper | Original vector artwork (`wallpaper.svg`, light + dark variants); no Apple artwork |

Live user: `prismos` (UID/GID 1000), autologin without password, passwordless
`sudo` (`/etc/sudoers.d/10-prismos`). `root` has a locked password. Everything
runs from RAM: changes are lost at reboot.

Original files live in [`archiso/profile/`](../archiso/profile/):

- `profiledef.sh`, `packages.x86_64`, `pacman.conf`
- `syslinux/` (BIOS menu) and `efiboot/` (UEFI systemd-boot entry)
- `airootfs/` — `/etc` overrides (passwd, shadow, LightDM, PAM, sysusers, sudoers,
  mkinitcpio-archiso, zram, systemd unit links), `/etc/skel` Xfce/xfconf/Plank/rofi
  configuration, the first-login helper and the wallpapers.

---

## 2. Hardware and CPU notes

- **Target**: x86-64 PCs with BIOS or UEFI, 1 GB RAM minimum (2 GB recommended),
  Intel Gen5 / Ironlake (2010–2012 laptops), AMD and NVIDIA GPUs via the standard
  Xorg drivers. `xf86-video-intel`, `xf86-video-ati`, `xf86-video-amdgpu`,
  `xf86-video-nouveau`, `xf86-video-vesa`, Mesa and `libva-intel-driver` are included.
- **No Qt 6, no KDE Plasma, no LXQt**: Qt 6.10+ upstream binaries moved to the
  x86-64-v2 baseline (SSE4.2 + POPCNT), which the CPUs targeted by prismOS
  (Pentium P6100, Celeron P4500) do not have. Arch itself still builds official
  packages for the plain x86-64 baseline, and the whole desktop here is the
  GTK3/Xfce stack, so it is designed to run on those CPUs.
- **Honest caveat**: the static checks and CI cannot execute the ISO on a real
  SSE4.2-less CPU. Arch is rolling: a future package could raise its baseline.
  Test on the actual target machine before relying on it, and open an issue if a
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

Checks: required profile files, shell syntax, package list (mandatory packages,
duplicates), boot entries matching `linux-lts`, XML/SVG well-formedness of all
Xfconf channels, menu icon and wallpapers, `prismos` user + locked password +
autologin + PAM + sudoers, cross-references between skel configs and staged
files, dock launchers against the package list, `file_permissions` targets and
theme commit pins.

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
| `output/archiso/prismos-<date>-x86_64.iso` | bootable live ISO (BIOS + UEFI) |
| `output/archiso/prismos-<date>-x86_64.iso.sha256` | checksum (`sha256sum -c`) |
| `output/archiso/prismos-<date>-x86_64.iso.info` | size, commit, package count, theme pins |
| `output/archiso/build-archiso-<timestamp>.log` | complete mkarchiso log |

---

## 4. Flash and first boot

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

- `Super+Space` — Spotlight-style launcher (rofi); `Print` — full screenshot.
- Right-click the desktop → *Desktop Settings* to change wallpaper.
- *Settings → Appearance* switches to the included `WhiteSur-Dark` theme (dark
  wallpaper: `/usr/share/backgrounds/prismos/wallpaper-dark.svg`).
- `sudo pacman -S <pkg>` works (passwordless) but is **not** persistent.

---

## 5. Limitations and next steps

- **Live only**: no disk installer and no persistence in this path yet. The
  ChromiumOS prismOS images remain the installable product; Waydroid, Wine and
  the edition system are not part of the archiso image.
- **Locale**: `C.UTF-8` (English UI, as in the upstream releng ISO). Only the
  `C.UTF-8` locale is guaranteed to exist; Firefox and GTK handle UTF-8 content.
- **One browser**: Firefox. Substitute `chromium` in `packages.x86_64` if needed.
- **Theme updates** are manual: bump the commit pins, rebuild, re-test.
- **Natural next steps**: an installer (Calamares or an `archinstall` wrapper),
  persistent storage (overlay), and an ISA scan of the built rootfs with
  `scripts/verify_legacy_cpu.sh`-style checks.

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
| No dock | Plank did not start | run `plank &`, check `~/.config/autostart/plank.desktop` |
| `Super+Space` does nothing | shortcut conflict | *Settings → Keyboard → Application Shortcuts*: bind `rofi -show drun -show-icons` |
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
wallpapers and the menu glyph in `archiso/profile/` are original prismOS
artwork; no macOS wallpapers, logos or trademarks are included.
