#!/usr/bin/env bash
#
# Сборка .rpm из готового staging-дерева через rpmbuild.
#
# Использование:
#   VERSION=0.2.0 BUILD=1 STAGING=/path DIST=/path tools/packaging/make-rpm.sh
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=common.sh
source "$HERE/common.sh"

: "${VERSION:?VERSION не задан}"
: "${BUILD:=1}"
: "${STAGING:?STAGING не задан}"
: "${DIST:?DIST не задан}"

need rpmbuild

RPM_VERSION="$(rpm_version)"
TOP="$DIST/.rpmbuild"
rm -rf "$TOP"
mkdir -p "$TOP"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS}

# Спека из шаблона с подстановкой метаданных.
SPEC="$TOP/SPECS/$PACKAGE_NAME.spec"
sed -e "s#@PACKAGE_NAME@#$PACKAGE_NAME#g" \
    -e "s#@VERSION@#$RPM_VERSION#g" \
    -e "s#@BUILD@#$BUILD#g" \
    -e "s#@SUMMARY@#$SUMMARY#g" \
    -e "s#@LICENSE@#$LICENSE_ID#g" \
    -e "s#@HOMEPAGE@#$HOMEPAGE#g" \
    -e "s#@MAINTAINER@#$MAINTAINER#g" \
    -e "s#@MAINTAINER_EMAIL@#$MAINTAINER_EMAIL#g" \
  "$PACKAGING_DIR/templates/rpm/jatare.spec" > "$SPEC"

echo "== сборка .rpm =="
# QA_RPATHS: страховка на случай нестандартного RPATH у бандленных библиотек
# (основной случай уже нормализован в staging, см. common.sh: fix_rpaths).
QA_RPATHS=$(( 0x0001|0x0002|0x0008|0x0010 )) \
rpmbuild -bb \
  --define "_topdir $TOP" \
  --define "_jatare_staging $STAGING" \
  --define "_binary_payload w9.xzdio" \
  "$SPEC" >/dev/null

RPM_FILE="$(find "$TOP/RPMS" -name '*.rpm' | head -1)"
[ -n "$RPM_FILE" ] || die "rpmbuild не создал пакет"
cp "$RPM_FILE" "$DIST/"
OUT="$DIST/$(basename "$RPM_FILE")"
write_sha256 "$OUT"
rm -rf "$TOP"
log "$(basename "$OUT")"
