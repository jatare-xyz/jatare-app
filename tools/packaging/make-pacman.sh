#!/usr/bin/env bash
#
# Сборка пакета для pacman (.pkg.tar.zst) из готового staging-дерева.
#
# makepkg не используем: собираем формат напрямую (.PKGINFO + .MTREE + tar.zst).
# Так пакет собирается из готового бандла за одну команду, без build-пользователя
# и без исходников.
#
# Использование:
#   VERSION=0.2.0 BUILD=1 STAGING=/path DIST=/path tools/packaging/make-pacman.sh
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=common.sh
source "$HERE/common.sh"

: "${VERSION:?VERSION не задан}"
: "${BUILD:=1}"
: "${STAGING:?STAGING не задан}"
: "${DIST:?DIST не задан}"

need bsdtar
need zstd

PKGVER="$(pacman_version)"
PKGREL="$BUILD"
BUILDDATE="${SOURCE_DATE_EPOCH:-$(date +%s)}"
SIZE="$(du -sb "$STAGING" | awk '{print $1}')"
OUT="$DIST/${PACKAGE_NAME}-${PKGVER}-${PKGREL}-x86_64.pkg.tar.zst"

# .PKGINFO — метаданные пакета в формате makepkg.
PKGINFO="$STAGING/.PKGINFO"
{
  echo "pkgname = $PACKAGE_NAME"
  echo "pkgbase = $PACKAGE_NAME"
  echo "pkgver = $PKGVER-$PKGREL"
  echo "pkgdesc = $SUMMARY"
  echo "url = $HOMEPAGE"
  echo "builddate = $BUILDDATE"
  echo "packager = $MAINTAINER <$MAINTAINER_EMAIL>"
  echo "size = $SIZE"
  echo "arch = x86_64"
  echo "license = $LICENSE_ID"
  for dep in $PACMAN_DEPS; do
    echo "depend = $dep"
  done
  echo "backup = usr/share/polkit-1/actions/xyz.jatare.tunnel.policy"
} > "$PKGINFO"

# .INSTALL — скрипты (обновление кэшей после установки/удаления, управление
# сервисом демона туннеля).
INSTALL="$STAGING/.INSTALL"
cat > "$INSTALL" <<'EOF'
post_install() {
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor 2>/dev/null || true
  update-desktop-database -q 2>/dev/null || true
  if command -v systemctl >/dev/null 2>&1; then
    systemctl daemon-reload >/dev/null 2>&1 || true
    systemctl enable --now jatare-helper.service >/dev/null 2>&1 || true
  fi
}
post_upgrade() {
  post_install
}
pre_remove() {
  if command -v systemctl >/dev/null 2>&1; then
    systemctl stop jatare-helper.service >/dev/null 2>&1 || true
    systemctl disable jatare-helper.service >/dev/null 2>&1 || true
  fi
}
post_remove() {
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor 2>/dev/null || true
  update-desktop-database -q 2>/dev/null || true
  if command -v systemctl >/dev/null 2>&1; then
    systemctl daemon-reload >/dev/null 2>&1 || true
  fi
}
EOF

# .MTREE — дерево файлов с контрольными суммами (формат makepkg).
MTREE_OPTS='!all,use-set,type,uid,gid,mode,time,size,md5,sha256,link'
( cd "$STAGING"
  bsdtar -czf .MTREE --format=mtree --options="$MTREE_OPTS" \
    .PKGINFO .INSTALL opt usr )

# Архив: метаданные первыми, затем полезная нагрузка; всё root:root.
echo "== сборка .pkg.tar.zst =="
( cd "$STAGING"
  bsdtar -cf - --uid 0 --gid 0 --uname root --gname root \
    .PKGINFO .INSTALL .MTREE opt usr | zstd -c -T0 -19 > "$OUT" )

write_sha256 "$OUT"
log "$(basename "$OUT")"
