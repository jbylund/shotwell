#!/bin/bash
# Build a self-contained shotwell-fork .deb inside the builder image
# (.github/deb/Dockerfile: Ubuntu 26.04 plus valac 0.56.19, gexiv2 0.16 and glycin 2.2
# in /usr/local). Called by .github/deb/build.sh; reads the source from /src and
# writes the package to /out.
#
# The package installs to /opt/shotwell-fork, with its own gexiv2 and glycin (Ubuntu's are
# too old), and conflicts with the distribution's shotwell package. It shares the user's
# library and settings with a distribution Shotwell.
#
# Env: VERSION_SUFFIX (for example +composite.8449041e), ARCH (default: dpkg's).
set -euo pipefail
trap 'echo "build-deb.sh: line $LINENO failed: $BASH_COMMAND" >&2' ERR

PREFIX=/opt/shotwell-fork
SRC=${SRC:-/src}
OUT=${OUT:-/out}
ARCH=${ARCH:-$(dpkg --print-architecture)}
work=$(mktemp -d)
stage=$work/stage

cp -a "$SRC" "$work/src"
meson setup "$work/build" "$work/src" \
    --prefix="$PREFIX" --libdir=lib --buildtype=release \
    -Dinstall_apport_hook=false \
    -Dc_link_args="-Wl,-rpath,$PREFIX/lib" >&2
DESTDIR=$stage ninja -C "$work/build" install >&2

upstream_version=$(meson introspect "$work/build" --projectinfo | jq -r .version)
version="$(echo "$upstream_version" | sed 's/\.alpha/~alpha/')${VERSION_SUFFIX:-}"

# Bundle gexiv2 and glycin (built into /usr/local by the image).
mkdir -p "$stage$PREFIX/lib" "$stage$PREFIX/libexec" "$stage$PREFIX/share"
cp -a /usr/local/lib/*/libgexiv2-0.16.so* /usr/local/lib/*/libglycin-2.so* "$stage$PREFIX/lib/"
cp -a /usr/local/libexec/glycin-loaders "$stage$PREFIX/libexec/"
cp -a /usr/local/share/glycin-loaders "$stage$PREFIX/share/"
sed -i "s#/usr/local#$PREFIX#g" "$stage$PREFIX"/share/glycin-loaders/2+/conf.d/*.conf

# The real binary hides behind a wrapper that points the process at the bundled data.
mv "$stage$PREFIX/bin/shotwell" "$stage$PREFIX/bin/shotwell.bin"
cat > "$stage$PREFIX/bin/shotwell" <<WRAP
#!/bin/sh
export XDG_DATA_DIRS="$PREFIX/share:\${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
export GLYCIN_DATA_DIR="$PREFIX/share"
exec "$PREFIX/bin/shotwell.bin" "\$@"
WRAP
chmod 755 "$stage$PREFIX/bin/shotwell"

# Launcher, menu entry and icons for the desktop.
mkdir -p "$stage/usr/bin"
ln -s "$PREFIX/bin/shotwell" "$stage/usr/bin/shotwell"
for dir in applications icons metainfo; do
    [ -d "$stage$PREFIX/share/$dir" ] || continue
    (cd "$stage$PREFIX/share/$dir" && find . -type f) | while read -r f; do
        mkdir -p "$stage/usr/share/$dir/$(dirname "$f")"
        ln -s "$PREFIX/share/$dir/$f" "$stage/usr/share/$dir/$f"
    done
done

# Depends: the packages that own the libraries the bundled binaries need, apart from
# the bundled ones.
depends=$(find "$stage$PREFIX" -type f \( -perm -u+x -o -name '*.so*' \) \
    | while read -r f; do readelf -d "$f" 2>/dev/null; done \
    | sed -n 's/.*Shared library: \[\(.*\)\]/\1/p' | sort -u \
    | while read -r soname; do
        [ -e "$stage$PREFIX/lib/$soname" ] && continue
        path=$(ldconfig -p | awk -v s="$soname" '$1==s && $0 !~ /usr\/local/ && !found {print $NF; found=1}')
        # A library that no package owns (nothing found, or only the bundled copy) adds no dependency.
        if [ -n "$path" ]; then
            dpkg -S "$(realpath "$path")" 2>/dev/null | cut -d: -f1 | cut -d: -f1 || true
        fi
    done | sort -u | paste -sd, | sed 's/,/, /g')
extra="libglib2.0-bin, desktop-file-utils, bubblewrap, glycin-loaders, shared-mime-info, gstreamer1.0-plugins-good, gstreamer1.0-libav, adwaita-icon-theme"

mkdir -p "$stage/DEBIAN"
cat > "$stage/DEBIAN/control" <<CTL
Package: shotwell-fork
Version: $version
Architecture: $ARCH
Maintainer: Joe Bylund <joseph.bylund@gmail.com>
Section: graphics
Priority: optional
Depends: $depends, $extra
Conflicts: shotwell
Provides: shotwell
Description: Shotwell with the composite performance branches and XXH3 hashing
 A personal build of Shotwell: GNOME master plus the open performance branches
 and the XXH3 content-hash migration, with gexiv2 0.16 and glycin 2.2 bundled in
 $PREFIX. It is not an upstream release.
CTL
cat > "$stage/DEBIAN/postinst" <<'POST'
#!/bin/sh
set -e
glib-compile-schemas /opt/shotwell-fork/share/glib-2.0/schemas
update-desktop-database -q /usr/share/applications || true
exit 0
POST
chmod 755 "$stage/DEBIAN/postinst"

mkdir -p "$OUT"
deb="$OUT/shotwell-fork_${version}_${ARCH}.deb"
dpkg-deb --root-owner-group --build "$stage" "$deb" >&2
echo "$deb"
