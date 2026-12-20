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

# postinst: регистрируем UID установившего пользователя (чтобы демон пускал
# его к сокету без пароля) и включаем systemd-сервис. Всё под проверкой
# systemctl — на системах без systemd просто пропускаем.
cat > "$DEB_ROOT/DEBIAN/postinst" <<'POSTINST'
#!/bin/sh
set -e

# Разрешаем текущему пользователю доступ к демону туннеля (SO_PEERCRED).
# SUDO_UID — при установке через sudo; иначе UID берём у владельца HOME.
# UID 0 (root) пропускаем: root и так разрешён всегда, а реальный пользователь
# зарегистрируется из приложения (pkexec install-service) при первом запуске.
uid="${SUDO_UID:-}"
if [ -z "$uid" ] && [ -n "$HOME" ]; then
  uid="$(stat -c '%u' "$HOME" 2>/dev/null || true)"
fi
if [ -n "$uid" ] && [ "$uid" != "0" ]; then
  mkdir -p /etc/jatare
  touch /etc/jatare/allowed-uids
  if ! grep -qx "$uid" /etc/jatare/allowed-uids; then
    echo "$uid" >> /etc/jatare/allowed-uids
  fi
  chmod 644 /etc/jatare/allowed-uids
fi

if command -v systemctl >/dev/null 2>&1; then
  systemctl daemon-reload || true
  systemctl enable --now jatare-helper.service || true
fi

exit 0
POSTINST
chmod 755 "$DEB_ROOT/DEBIAN/postinst"

# prerm: останавливаем и отключаем сервис перед удалением.
cat > "$DEB_ROOT/DEBIAN/prerm" <<'PRERM'
#!/bin/sh
set -e

if command -v systemctl >/dev/null 2>&1; then
  systemctl stop jatare-helper.service || true
  systemctl disable jatare-helper.service || true
fi

exit 0
PRERM
chmod 755 "$DEB_ROOT/DEBIAN/prerm"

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
