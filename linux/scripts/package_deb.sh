#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUNDLE="${1:-${ROOT}/build/linux/x64/release/bundle}"
VERSION="${2:-1.0.1}"
OUT_DIR="${3:-${ROOT}/build/linux/deb}"
ARCH="amd64"

if [[ ! -x "${BUNDLE}/notes" ]]; then
  echo "Сборка не найдена: ${BUNDLE}/notes" >&2
  echo "Сначала выполните: flutter build linux --release" >&2
  exit 1
fi

STAGE="$(mktemp -d)"
PKG_ROOT="${STAGE}/notes_${VERSION}_${ARCH}"
mkdir -p \
  "${PKG_ROOT}/DEBIAN" \
  "${PKG_ROOT}/opt/notes" \
  "${PKG_ROOT}/usr/bin" \
  "${PKG_ROOT}/usr/share/applications" \
  "${PKG_ROOT}/usr/share/icons/hicolor/256x256/apps" \
  "${PKG_ROOT}/usr/share/icons/hicolor/512x512/apps"

cp -a "${BUNDLE}/." "${PKG_ROOT}/opt/notes/"
ln -s /opt/notes/notes "${PKG_ROOT}/usr/bin/notes"

ICON_SRC="${ROOT}/assets/icon/notes_icon.png"
if [[ ! -f "${ICON_SRC}" ]]; then
  ICON_SRC="${BUNDLE}/data/notes.png"
fi
if command -v convert >/dev/null 2>&1; then
  convert "${ICON_SRC}" -resize 256x256 "${PKG_ROOT}/usr/share/icons/hicolor/256x256/apps/notes.png"
  convert "${ICON_SRC}" -resize 512x512 "${PKG_ROOT}/usr/share/icons/hicolor/512x512/apps/notes.png"
else
  cp "${ICON_SRC}" "${PKG_ROOT}/usr/share/icons/hicolor/256x256/apps/notes.png"
  cp "${ICON_SRC}" "${PKG_ROOT}/usr/share/icons/hicolor/512x512/apps/notes.png"
fi

sed "s|@EXEC@|/opt/notes/notes|g" \
  "${ROOT}/linux/packaging/com.smelnikowww.notes.desktop.in" \
  > "${PKG_ROOT}/usr/share/applications/com.smelnikowww.notes.desktop"
chmod 644 "${PKG_ROOT}/usr/share/applications/com.smelnikowww.notes.desktop"

cat > "${PKG_ROOT}/DEBIAN/control" <<CONTROL
Package: notes
Version: ${VERSION}
Section: utils
Priority: optional
Architecture: ${ARCH}
Maintainer: Sergey Melnikov <smelnikov@aimc.io>
Depends: libgtk-3-0, libsecret-1-0, libjsoncpp25, liblzma5, libstdc++6, libglib2.0-0
Installed-Size: $(du -sk "${PKG_ROOT}/opt/notes" | cut -f1)
Description: Локальный-first трекер заметок
 Заметки в зашифрованном архиве Заметки.7z с синхронизацией через Git.
CONTROL

cat > "${PKG_ROOT}/DEBIAN/postinst" <<'POSTINST'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
fi
POSTINST
chmod 755 "${PKG_ROOT}/DEBIAN/postinst"

mkdir -p "${OUT_DIR}"
DEB_FILE="${OUT_DIR}/notes_${VERSION}_${ARCH}.deb"
dpkg-deb --root-owner-group --build "${PKG_ROOT}" "${DEB_FILE}"
echo "${DEB_FILE}"
