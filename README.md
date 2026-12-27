# ohm A2DP fix for Sailfish OS

A patched build of the stock package `ohm-plugin-accessories`, for the Commodore Callback 8020 (f671) on Sailfish OS 5.3.0.27, aarch64. Do not install it on another device or OS version.

> [!WARNING]
> This replaces a system package and could break your phone. Install it at your own risk. There is no warranty, and going back to stock is not tested.

## Why

Sometimes a Bluetooth headset is connected, but the sound still comes out of the phone's speaker.

This is a bug in Sailfish OS. When the phone loses one small piece of information about the headset, such as its battery level, it acts as if the whole headset is gone. It then has nowhere to send the music except the speaker.

This fix makes the phone forget the headset only when the headset is really gone.

### Details

In ohm-plugins-misc 1.14.0, the accessories plugin forgets a headset when BlueZ removes any one of its D-Bus interfaces, such as `Battery1`. The A2DP route is then unavailable.

`fix.patch` makes the plugin forget a device only when `Device1` is removed, and a transport only when `MediaTransport1` is removed. It is [upstream PR #11](https://github.com/sailfishos/ohm-plugins-misc/pull/11) by Michal Kasík, against tag 1.14.0.

## Get the RPM

Either download it or build it.

### Download

Get the `.rpm` from the [latest release](https://github.com/msheiny/sailfish-ohm-a2dp-fix/releases/latest). GitHub Actions builds it from this repository. Then go to [Install](#install).

### Build from source

Needs rootless podman, git and network access.

1. Build the SDK image, once: `sdk/build.sh`. This also needs 7z, python3, curl and bzcat. It downloads Jolla's SDK 5.1.0.11 to `~/.cache/sfos-sdk`, checks the SHA-256 sums, and creates `localhost/sfos-sdk:5.1.0.11-aarch64` (about 9 GB). The image contains Jolla's SDK under Jolla's licence: do not push it to a registry.
2. Build the RPM: `./build.sh`

The result is `out/ohm-plugin-accessories-1.14.0-1.14.1.jolla.1.a2dpfix.aarch64.rpm`.

`build.sh` changes two lines of the upstream spec, for this package only:

- **Release `1.14.1.jolla.1.a2dpfix`** sorts above the stock `1.14.1.jolla`, so the package installs as an update, and below `1.14.2.jolla`, so a later stock release replaces it.
- **`Requires: ohm-plugins-misc = 1.14.0-1.14.1.jolla`** pins the stock main package on the phone. The upstream spec requires a main package with this package's own version and release, which does not exist.

## Install

Copy the RPM to the phone. In a terminal on the phone, in the folder with the RPM:

    devel-su pkcon install-local ohm-plugin-accessories-1.14.0-1.14.1.jolla.1.a2dpfix.aarch64.rpm
    devel-su systemctl restart ohmd

This replaces the stock package. **Never `pkcon remove` it**: `droid-config-f671-policy-settings` depends on it.

## Check

    rpm -q ohm-plugin-accessories
    systemctl status ohmd

The first prints a release ending in `a2dpfix`; the second shows `active (running)`. Then disconnect and reconnect the headset and play music: it should come from the headset.

## Go back to stock

Not tested. Replace the package with the stock RPM; do not remove it first.

    curl -O https://releases.jolla.com/releases/5.3.0.27/jolla/aarch64/oss/aarch64/ohm-plugin-accessories-1.14.0-1.14.1.jolla.aarch64.rpm
    devel-su rpm -U --oldpackage ohm-plugin-accessories-1.14.0-1.14.1.jolla.aarch64.rpm
    devel-su systemctl restart ohmd

## After an OS update

Run `rpm -q ohm-plugin-accessories ohm-plugins-misc`.

- **No `a2dpfix` in the output:** the update installed the stock package. If it includes PR #11, nothing is left to do. If not, and headset audio fails again, update the commit in `build.sh`, the release and pin, and `fix.patch` if it no longer applies, then rebuild. Do not reinstall the old RPM.
- **`a2dpfix` still there:** `ohm-plugins-misc` is still `1.14.0-1.14.1.jolla` and the fix is in place.

If the update stops on a dependency conflict that names `ohm-plugins-misc`, go back to stock and retry.

## Tested

- Shokz OpenRun Pro 2 reconnects on this phone with this package.
- Not tested: going back to stock, a real OS update.

## Licence

ohm-plugins-misc and `fix.patch` are LGPL 2.1; see `COPYING` in the [upstream source](https://github.com/sailfishos/ohm-plugins-misc).
