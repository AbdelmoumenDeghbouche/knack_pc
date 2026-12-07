#!/usr/bin/env bash
# Starts the AppImage's launcher on a virtual display and checks it is still running after a few
# seconds: a missing glibc version or library stops it at import (#291). Run as root in a fresh
# container of the distro to check; it installs Xvfb and a font, as a desktop has them
# (.github/workflows/linux-appimage.yml).
# Usage: smoke-test.sh path/to/knack-x86_64.AppImage
set -euo pipefail
appimage=$(readlink -f -- "$1")
if command -v apt-get >/dev/null; then
    apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xvfb fonts-dejavu-core ca-certificates >/dev/null
elif command -v dnf >/dev/null; then
    dnf install -y -q xorg-x11-server-Xvfb dejavu-sans-fonts >/dev/null
elif command -v zypper >/dev/null; then
    zypper -nq install xorg-x11-server-Xvfb dejavu-fonts >/dev/null
elif command -v pacman >/dev/null; then
    pacman -Sy --noconfirm --needed xorg-server-xvfb ttf-dejavu >/dev/null
fi
grep -m1 PRETTY_NAME /etc/os-release
ldd --version | sed -n 1p  # head would end ldd with SIGPIPE (pipefail)
work=$(mktemp -d)
cd "$work"
"$appimage" --appimage-extract >/dev/null
Xvfb :99 -screen 0 1280x800x24 >/dev/null 2>&1 &
export DISPLAY=:99 HOME=$work
sleep 2
status=0
timeout 15 squashfs-root/AppRun > launcher.log 2>&1 || status=$?
cat launcher.log
if [[ $status != 124 ]] || grep -qE 'GLIBC_|ImportError|Traceback' launcher.log; then
    echo "FAIL: the launcher exited ($status) instead of staying open" >&2
    exit 1
fi
echo "OK: the launcher stayed open"
# #33: HTTPS from the launcher (update check, requests). The bundled OpenSSL alone, then through AppRun.
cat > "$work/https.py" <<'PY'
import ssl, urllib.error, urllib.request
print('OpenSSL looks in', ssl.get_default_verify_paths().openssl_cafile)
try:
    urllib.request.urlopen(urllib.request.Request('https://github.com/', method='HEAD',
                                                  headers={'User-Agent': 'smoke-test'}), timeout=30).close()
except urllib.error.HTTPError as answer:  # any HTTP answer: the certificate check passed (a rate limit is no failure)
    print('HTTP', answer.code)
print('OK: HTTPS works')
PY
squashfs-root/usr/share/gow3/gow3-launcher --script "$work/https.py" 2>&1 | tail -2 || true
squashfs-root/AppRun --script "$work/https.py" || { echo 'FAIL: no HTTPS from the launcher' >&2; exit 1; }
