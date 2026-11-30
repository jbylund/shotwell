# usage: run.sh BUILD SECONDS -> start shotwell with commit-metadata on, trace log
set -e
BUILD=$1; SECS=${2:-40}
export HOME=/work/r5048/home XDG_CONFIG_HOME=/work/r5048/home/.config XDG_CACHE_HOME=/work/r5048/home/.cache XDG_DATA_HOME=/work/r5048/home/.local/share XDG_RUNTIME_DIR=/work/r5048/runtime
export GSETTINGS_BACKEND=keyfile GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1
mkdir -p $XDG_CONFIG_HOME/glib-2.0/settings
grep -rh "commit-metadata" -B0 /dev/null || true
printf "[org/gnome/shotwell/preferences/files]\ncommit-metadata=true\n" > $XDG_CONFIG_HOME/glib-2.0/settings/keyfile
weston --backend=headless --renderer=pixman --socket=wb --idle-time=0 >/work/r5048/weston.log 2>&1 &
W=$!; sleep 2
export WAYLAND_DISPLAY=wb GDK_BACKEND=wayland G_MESSAGES_DEBUG=all SHOTWELL_LOG=1 SHOTWELL_LOG_FILE=:console:
timeout $SECS dbus-run-session -- /builds/$BUILD/build/src/shotwell --datadir=/work/r5048/data --no-runtime-monitoring --no-startup-progress > /work/r5048/run.log 2>&1 || true
kill $W
echo "lines: $(wc -l < /work/r5048/run.log)"
grep -c "Completed writing" /work/r5048/run.log || true
grep -c "photos to dirty list" /work/r5048/run.log || true
grep -E "dirty list|Completed writing|Unable" /work/r5048/run.log | head -30
