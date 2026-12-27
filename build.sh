#!/usr/bin/env bash
# Build the patched ohm-plugin-accessories RPM into out/.
#
# Usage: ./build.sh
# Needs: podman, git, network access, and the SDK image from sdk/build.sh.
# Env:   IMAGE  SDK image to build in (default: the one sdk/build.sh creates)
#
# Steps:
#   1. Fetch the upstream source at a fixed commit and apply fix.patch (host).
#   2. Edit the spec, build the RPMs and check the result (SDK container).
#   3. Copy the one RPM we want to out/.
set -euo pipefail

# --- Settings ----------------------------------------------------------------

url=https://github.com/sailfishos/ohm-plugins-misc
commit=56a3057bed520c16a1d4be8631f67f8c7ebe9d0d # tag 1.14.0
image=${IMAGE:-localhost/sfos-sdk:5.1.0.11-aarch64}
here=$(cd "$(dirname "$0")" && pwd)

podman image exists "$image" || { echo "missing image $image: run sdk/build.sh" >&2; exit 1; }

# --- 1. Patched source, in a temporary directory -----------------------------

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# init + fetch, because `git clone` cannot take a bare commit ID.
git init -q "$work/src"
git -C "$work/src" fetch -q --depth 1 "$url" "$commit"
git -C "$work/src" checkout -q --detach "$commit"
git -C "$work/src" apply "$here/fix.patch"

# Clear old RPMs so out/ only holds the result of this run.
mkdir -p "$here/out"
rm -f "$here"/out/*.rpm

# --- 2. Build in the SDK container -------------------------------------------

# keep-id maps the host user to the container's mersdk user (1000), so mersdk
# can write to /out and the host user owns the result.
# :Z relabels the mounts for SELinux; /src is read-only.
# The script between the EOF markers runs inside the container. The quotes in
# <<'EOF' stop the host shell from expanding its variables.
podman run --rm -i --userns=keep-id:uid=1000,gid=1000 \
    -v "$work/src:/src:ro,Z" -v "$here/out:/out:Z" "$image" bash -ls <<'EOF'
set -euo pipefail
target=SailfishOS-5.1.0.11-aarch64.default
# Sorts above the stock 1.14.1.jolla and below the next stock 1.14.2.jolla.
release=1.14.1.jolla.1.a2dpfix
# The stock main package on the phone, which this package installs next to.
pin='ohm-plugins-misc = 1.14.0-1.14.1.jolla'

# /src is read-only and the build writes to its tree, so work on a copy.
cp -r /src ~/b
cd ~/b

# In the spec section of ohm-plugin-accessories, replace the Requires line that
# follows Summary with our Release and pinned Requires. The other packages in
# the spec keep theirs. Fails if the section does not look as expected.
RELEASE=$release PIN=$pin perl -0pi -e '
    s/(%package -n ohm-plugin-accessories\nSummary:[^\n]*\n)Requires:[^\n]*\n/$1Release:    $ENV{RELEASE}\nRequires:   $ENV{PIN}\n/
        or die "spec: accessories package not found\n"' rpm/ohm-plugins-misc.spec

# build-init prepares the tree; build installs build dependencies and compiles.
# </dev/null: this script arrives on stdin, and mb2 would otherwise consume it.
# --no-fix-version: use the version in the spec, not one derived from git tags.
mb2 -t $target build-init </dev/null
mb2 -t $target --no-fix-version build </dev/null

# --- 3. Check the pin and export ---------------------------------------------

# The build makes every ohm-plugins-misc package; only this one leaves.
rpm=ohm-plugin-accessories-1.14.0-$release.aarch64.rpm
rpm -qp --requires "RPMS/$rpm" | grep -qxF "$pin"
cp "RPMS/$rpm" /out/
EOF

ls -l "$here"/out/*.rpm
