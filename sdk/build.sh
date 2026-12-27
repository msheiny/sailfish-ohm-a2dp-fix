#!/usr/bin/env bash
# Build the Sailfish OS SDK image with an aarch64 target.
# The result contains Jolla's SDK: keep it local, never push it.
#
# Usage: sdk/build.sh
# Needs: rootless podman, 7z, python3, curl, bzcat.
# Env:   IMAGE   name of the resulting image
#        SDK_DL  download directory (also holds the temporary tars)
#
# Jolla ships the SDK as three archives:
#   sdk      the Platform SDK root filesystem, which becomes the base image
#   tooling  i486 build tools that run on the host CPU
#   target   the aarch64 system to compile against
#
# Steps:
#   1. Download the archives and check their SHA-256 sums.
#   2. Unpack them to plain tars with IDs that rootless podman accepts.
#   3. Import the sdk tar as an image and add the build user (Containerfile).
#   4. Install tooling and target in a container, and commit it as the image.
set -euo pipefail

# --- Settings ----------------------------------------------------------------

version=5.1.0.11
image=${IMAGE:-localhost/sfos-sdk:$version-aarch64}
raw=localhost/sfos-sdk-raw:$version   # sdk tar, imported as is
base=localhost/sfos-sdk-base:$version # raw + Containerfile
dl=${SDK_DL:-$HOME/.cache/sfos-sdk}
url=https://releases.sailfishos.org/sdk
here=$(cd "$(dirname "$0")" && pwd)

# Make dl absolute: podman reads a relative -v source as a volume name.
mkdir -p "$dl"
dl=$(cd "$dl" && pwd)

# --- 1. Download -------------------------------------------------------------

# Download a file unless it is already in $dl, then check its sum either way.
# The .part name keeps an interrupted download from passing as a finished one.
fetch() { # <url path> <sha256>
    local file=$dl/${1##*/}
    if [[ ! -e $file ]]; then
        curl -fL -o "$file.part" "$url/$1"
        mv "$file.part" "$file"
    fi
    echo "$2  $file" | sha256sum -c -
}

sdk=Sailfish_OS-$version-Platform_SDK_Chroot-i486.tar.bz2
tooling=Sailfish_OS-$version-Sailfish_SDK_Tooling-i486.tar.7z
target=Sailfish_OS-$version-Sailfish_SDK_Target-aarch64.tar.7z

fetch "installers/3.13.5/$sdk" 7b2c351b888f6a3d1a9ff8ced5a341805d87b14f056f00e391c15e194b786e4f
fetch "targets/$tooling" 477e31e028b79fada3511f0b4bfa56a329537ced6d7e1653a4f9b543184811b8
fetch "targets/$target" b0425395468254ebaaead29b477d29e446f8dbe7c1ec1c3ac7d80b82757deadc

# --- Cleanup on exit ---------------------------------------------------------

# Both start empty, so cleanup only touches what this run has created.
tmp=
container=
cleanup() {
    if [[ -n $container ]]; then podman rm -f -t 0 "$container" >/dev/null || true; fi
    if [[ -n $tmp ]]; then rm -rf "$tmp"; fi
}
trap cleanup EXIT

# In $dl and not /tmp: the unpacked tars take several GB.
tmp=$(mktemp -d "$dl/build.XXXXXX")

# --- 2. Unpack ---------------------------------------------------------------

# Rewrites owner IDs that rootless podman cannot map; see normalise.py.
normalise() { python3 -I "$here/normalise.py"; }

# Unpack all three in parallel. Wait for each PID separately, because a plain
# `wait` ignores failures; wait for all of them before giving up.
pids=()
bzcat "$dl/$sdk" | normalise >"$tmp/sdk.tar" & pids+=($!)
7z x -so "$dl/$tooling" | normalise >"$tmp/tooling.tar" & pids+=($!)
7z x -so "$dl/$target" | normalise >"$tmp/target.tar" & pids+=($!)
failed=0
for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
((!failed)) || { echo "unpacking failed" >&2; exit 1; }

# The container user reads the tars through the mount.
chmod 755 "$tmp"
chmod 644 "$tmp"/*.tar

# --- 3. Base image -----------------------------------------------------------

# The Containerfile starts FROM $raw and adds the mersdk user.
podman import "$tmp/sdk.tar" "$raw"
podman build -t "$base" -f "$here/Containerfile" "$here"

# --- 4. Install tooling and target -------------------------------------------

# A long-running container to run the install steps in. A `podman build` would
# copy the tars into image layers; a mount does not.
# label=disable lets the container read the mount under SELinux.
container=sfos-sdk-build-$$-$RANDOM
podman run -d --name "$container" --security-opt label=disable \
    -v "$tmp:/tars:ro" "$base" sleep infinity >/dev/null

run() { podman exec "$container" bash -lc "$1"; }
# The target builds on the tooling, so the tooling comes first.
run "sdk-assistant -y create SailfishOS-$version /tars/tooling.tar"
run "sdk-assistant -y create SailfishOS-$version-aarch64 /tars/target.tar"
# Drop cached packages to keep them out of the image.
run "sudo sh -c 'rm -rf /var/cache/zypp/packages/* /srv/mer/*/*/var/cache/zypp/packages/*'"

# Commit with a login shell as the command; it would otherwise be `sleep`.
podman stop -t 0 "$container" >/dev/null
podman commit -c 'CMD ["/bin/bash","-l"]' "$container" "$image"
