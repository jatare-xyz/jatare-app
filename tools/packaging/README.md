# Упаковка Linux в пакеты

Сборка приложения в `.deb`, `.rpm`, пакет pacman (`.pkg.tar.zst`) и `.AppImage`
одной командой, с указанием версии.

## Быстрый старт

```bash
tools/build-linux.sh --version 0.2.0            # все форматы, в контейнере
tools/build-linux.sh --version 0.2.0 --build 5  # явный build-number (release/pkgrel)
tools/build-linux.sh --version 0.2.0 --formats deb,rpm
tools/build-linux.sh --version 0.2.0 --native   # без docker (быстро, glibc хоста)
tools/build-linux.sh --version 0.2.0 --no-build # переиспользовать готовый бандл
tools/build-linux.sh --version 0.2.0 --base ubuntu:22.04
```

Артефакты — в `dist/<версия>/`:

```
jatare_0.2.0_amd64.deb
jatare-0.2.0-1.x86_64.rpm
jatare-0.2.0-1-x86_64.pkg.tar.zst
Jatare-0.2.0-x86_64.AppImage
*.sha256
```

Версия берётся из `--version` (иначе — из `pubspec.yaml`), `--build` →
`release`/`pkgrel`. Значение `LICENSE_ID` (по умолчанию `proprietary`)
подставляется в метаданные.

## Почему контейнер

Сборка на текущей Arch-машине даёт glibc-планку 2.38 (плагины
`flutter_secure_storage`/runner), которая не запустится на Debian 12 (2.36) и
Ubuntu 22.04 (2.35). Поэтому по умолчанию сборка идёт в контейнере на
`debian:12` (glibc 2.36 → Debian 12+/Ubuntu 24.04+). Флаг `--base` меняет
базовый образ.

## Что ставится в систему

- `/opt/jatare/` — бандл приложения (`root:root`, не доступен на запись
  пользователю: важно для доверия `pkexec`).
- `/usr/bin/jatare` — симлинк на `/opt/jatare/jatare_app`.
- `/usr/lib/jatare/jatare-helper` — привилегированный helper туннеля.
- `/usr/share/polkit-1/actions/xyz.jatare.tunnel.policy` — polkit-действие
  (`auth_admin_keep`: подтверждение один раз за сессию).
- `.desktop`, AppStream metainfo, иконки hicolor (16…512 + scalable).

## Как устроено

- `build-linux.sh` — драйвер: разбирает флаги, при необходимости собирает образ
  и запускает сборку в контейнере, иначе (`--native`) работает на хосте.
- `common.sh` — версия, метаданные, сборка staging-дерева, sha256.
- `make-staging.sh` — раскладка файлов с путями установки (общая для форматов).
- `make-deb.sh` / `make-rpm.sh` / `make-pacman.sh` / `make-appimage.sh` —
  упаковка конкретного формата из staging.
- `container-build.sh` — сценарий внутри контейнера.
- `docker/Dockerfile` — образ сборщика.
- `templates/` — `.desktop`, AppStream metainfo, RPM spec, `AppRun`, polkit.
- `PKGBUILD` — для публикации в AUR (сборка из исходников через `makepkg`).

## AppImage и привилегированный helper

Внутри AppImage путь временный (`/tmp/.mount_…`), а polkit-политика привязана к
стабильному `/usr/lib/jatare/jatare-helper`. Поэтому при первом подключении
приложение через `pkexec` устанавливает helper и политику в систему (helper
вызывается с подкомандой `install-helper`). Дальше действует действие
`xyz.jatare.tunnel` с кэшированием пароля.

GTK не бандлится: `AppRun` только выставляет `LD_LIBRARY_PATH` на `usr/lib`,
GTK/курсоры берутся с хоста.

## Проверка артефактов

```bash
# glibc-планка (чем меньше, тем шире совместимость)
objdump -T build/linux/x64/release/bundle/jatare_app | grep -oE 'GLIBC_[0-9.]+' | sort -V | tail -1

# метаданные
dpkg-deb -I dist/0.2.0/*.deb
rpm -qip dist/0.2.0/*.rpm
pacman -Qip dist/0.2.0/*.pkg.tar.zst
```
