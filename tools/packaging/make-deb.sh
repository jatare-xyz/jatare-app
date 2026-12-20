#!/usr/bin/env bash
#
# Сборка .deb из готового staging-дерева.
#
# Использование (обычно вызывается из tools/build-linux.sh):
#   VERSION=0.2.0 BUILD=1 STAGING=/path DIST=/path tools/packaging/make-deb.sh
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=common.sh
source "$HERE/common.sh"

: "${VERSION:?VERSION не задан}"
: "${BUILD:=1}"
: "${STAGING:?STAGING не задан}"
: "${DIST:?DIST не задан}"

need dpkg-deb

DEB_VERSION="$(deb_version)"
OUT="$DIST/${PACKAGE_NAME}_${DEB_VERSION}_amd64.deb"

# Собираем из отдельной копии staging: каталог DEBIAN не должен попадать в
# другие форматы (staging общий).
DEB_ROOT="$DIST/.debroot"
rm -rf "$DEB_ROOT"
cp -a "$STAGING" "$DEB_ROOT"
# Копии metainfo/.desktop и пр. не нужны — оставляем как есть.

# Каталог DEBIAN с управляющими файлами.
mkdir -p "$DEB_ROOT/DEBIAN"
cat > "$DEB_ROOT/DEBIAN/control" <<EOF
Package: $PACKAGE_NAME
Version: $DEB_VERSION
Section: net
Priority: optional
Architecture: amd64
Maintainer: $MAINTAINER <$MAINTAINER_EMAIL>
Installed-Size: $(tree_size_kb "$DEB_ROOT")
Depends: $DEB_DEPS
Homepage: $HOMEPAGE
Description: $SUMMARY
 Jatare — клиент VPN-сервиса jatare.xyz на протоколе AmneziaWG.
 Вход через Telegram или ВКонтакте, список серверов, подключение
 в один клик и статистика трафика.
EOF

# Права: файлы под /opt/jatare — root:root, каталоги 755.
chmod 755 "$DEB_ROOT/DEBIAN"
find "$DEB_ROOT" -type d -exec chmod 755 {} +
chmod 755 "$DEB_ROOT/opt/jatare/$BINARY_NAME" \
         "$DEB_ROOT/usr/lib/jatare/jatare-helper"

echo "== сборка .deb =="
dpkg-deb --root-owner-group --build "$DEB_ROOT" "$OUT"
rm -rf "$DEB_ROOT"
write_sha256 "$OUT"
log "$(basename "$OUT")"
