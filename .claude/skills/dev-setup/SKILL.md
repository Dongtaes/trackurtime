---
name: dev-setup
description: Set TrackUrTime up on a new machine — pinned Flutter SDK, the apt (Linux Mint/X11) and dnf (Fedora/GNOME/Wayland) toolchain package lists, the mandatory build_runner step, and the Android SDK path. Use when bootstrapping a fresh checkout or a new dev box, or when a build fails at the CMake/configure step.
---

# Setting up on a new machine


This project has been set up on two machines with different desktops. The
apt/Cinnamon/X11 instructions below are the original Linux Mint box. For the
Fedora 42 / GNOME / Wayland box, see "Fedora 42 + GNOME/Wayland" underneath.

```bash
# 1. Flutter SDK 3.47.1 stable (Dart 3.13.1). Not from apt/snap.
mkdir -p ~/development && cd ~/development
curl -fL -O https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.47.1-stable.tar.xz
tar -xf flutter_linux_3.47.1-stable.tar.xz && rm flutter_linux_3.47.1-stable.tar.xz
export PATH="$HOME/development/flutter/bin:$PATH"   # add to ~/.zshrc

# 2. Linux desktop toolchain + the two platform-integration libraries.
sudo apt-get install -y clang cmake ninja-build libgtk-3-dev liblzma-dev \
  libayatana-appindicator3-dev libxss-dev

# 3. Dependencies and generated code. *.g.dart is gitignored, so this step is
#    mandatory before anything compiles.
cd <repo> && flutter pub get && dart run build_runner build

# 4. Verify.
flutter analyze && flutter test        # expect: no issues, 101 tests passing
dart run tool/check_platform.dart      # X11IdleMonitor on X11, MutterIdleMonitor
                                       # on GNOME/Wayland; supported: true either way
```

`libayatana-appindicator3-dev` is needed for the tray and `libxss-dev` for idle
detection. Both are build-time requirements, not just runtime.

### Fedora 42 + GNOME/Wayland

Same SDK step. Different package names, and one extra package the original
list missed because `hotkey_manager` had never been compiled:

```bash
sudo dnf install -y clang cmake ninja-build pkgconf-pkg-config gtk3-devel \
  xz-devel libayatana-appindicator-gtk3-devel libXScrnSaver-devel \
  mesa-libGL-devel keybinder3-devel
```

`keybinder3-devel` (`libkeybinder-3.0-dev` on Debian/Ubuntu) is mandatory:
`hotkey_manager` fails at the CMake configure step without it, so the build
cannot even start.

If `flutter build linux` dies with `file INSTALL cannot find
build/native_assets/linux`, `mkdir -p build/native_assets/linux` and rebuild.
It is a Flutter tool bug that only bites after `build/` is deleted.

