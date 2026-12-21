# Сборка нативных компонентов

Туннель везде работает на ядре
[amneziawg-go](https://github.com/amnezia-vpn/amneziawg-go) (MIT). Обвязка
различается по платформам:

- **Android** — ядро собирается как C-разделяемая библиотека (`c-shared`) и
  подключается к Kotlin через JNI (см. ниже).
- **Linux** — ядро встраивается в отдельный привилегированный helper
  (`native/helper-linux`). Основной режим — постоянный systemd-сервис-демон,
  который слушает Unix-сокет и принимает команды от GUI (см. «Helper для
  Linux»); есть и старый режим через `pkexec` (fallback).
- **Windows** — ядро встраивается в привилегированную службу
  (`native/helper-windows`, Wintun), которая слушает Unix-сокет и принимает
  команды от GUI (см. «Служба для Windows»).

## Android: `libwg-go.so`

### Быстрый старт

```bash
tools/build-native.sh
```

Переменные окружения:

| Переменная          | По умолчанию                                          |
|---------------------|-------------------------------------------------------|
| `GO_BIN`            | `/mnt/Storage/toolchain/go/go/bin/go`                 |
| `ANDROID_NDK_HOME`  | `/mnt/Storage/Android/Sdk/ndk/28.2.13676358`          |

Скрипт собирает `libwg-go.so` под ABI `arm64-v8a` и `x86_64` и раскладывает в
`android/app/src/main/jniLibs/<abi>/`.

## Helper для Linux: `jatare-helper`

TUN и маршруты требуют root, поэтому на Linux ядро живёт в helper'е. Он
собирается статически (`CGO_ENABLED=0`) и коммитится рядом с исходниками, чтобы
`flutter build linux` не требовал Go-тулчейна.

```bash
tools/build-helper-linux.sh          # GOARCH по умолчанию — текущая машина
tools/build-helper-linux.sh arm64    # явно
```

Результат — `native/helper-linux/jatare-helper`; `flutter build linux` кладёт
его в бандл рядом с приложением (см. `linux/CMakeLists.txt`). Установка на
систему — `tools/install-linux.sh` (требует root).

### Режимы helper'а

- `jatare-helper daemon` — постоянный демон: слушает
  `/run/jatare/tunnel.sock`, пускает по `SO_PEERCRED` (список разрешённых UID в
  `/etc/jatare/allowed-uids`), опускает туннель на логаут/выключение (logind
  D-Bus). Запускается systemd-сервисом `jatare-helper.service`.
- без подкоманды — старый режим stdin/stdout через `pkexec` (fallback без
  systemd).
- `install-helper` — самоустановка (AppImage): helper + политика + юнит +
  сервис.
- `install-service` — для пакетов: только юнит и включение сервиса.

Тесты: `go test ./...` в `native/helper-linux` (протокол демона, доступ по UID).
Go-модуль требует `github.com/godbus/dbus/v5`.

## Служба для Windows: `jatare-helper.exe`

На Windows TUN (Wintun) и настройка маршрутов/DNS требуют прав администратора,
поэтому ядро живёт в привилегированной службе. Helper собирается статически
(`CGO_ENABLED=0`) и коммитится рядом с исходниками, чтобы `flutter build
windows` не требовал Go-тулчейна.

```bash
tools/build-helper-windows.sh        # GOARCH=amd64, только на Windows
```

Результат — `native/helper-windows/jatare-helper.exe`; `flutter build windows`
кладёт его в бандл рядом с приложением (см. `windows/CMakeLists.txt`). Сборка
идёт **на Windows** (как и само приложение — нужен Visual Studio).

### Режимы helper'а

- `service` — постоянная служба: слушает
  `%ProgramData%\Jatare\tunnel.sock` (AF_UNIX), опускает туннель при остановке
  службы. Запускается SCM (`jatare-helper`, LocalSystem, автозапуск).
- без подкоманды — режим stdin/stdout (отладка).
- `install-service` — копирует helper и `wintun.dll` в `%ProgramFiles%\Jatare\`,
  создаёт/обновляет службу и запускает её (нужны права администратора).
- `uninstall-service` — останавливает и удаляет службу.

Требуется `wintun.dll` (драйвер TUN) — лежит в
`windows/third_party/wintun/wintun.dll` и попадает в бандл.

Тесты: `go test ./...` в `native/helper-windows` (чистый протокол — работает на
любой платформе). Go-модуль требует `golang.zx2c4.com/wireguard/windows`
(`tunnel/winipcfg`).

## Упаковка Linux в пакеты

Одной командой собираются `.deb`, `.rpm`, `.pkg.tar.zst` (pacman) и `.AppImage`
с указанием версии. По умолчанию — в контейнере (Debian 12), чтобы артефакты
запускались на системах с glibc старее, чем у хоста-Arch.

```bash
tools/build-linux.sh --version 0.2.0            # все форматы, в контейнере
tools/build-linux.sh --version 0.2.0 --build 5  # явный build-number
tools/build-linux.sh --version 0.2.0 --formats deb,rpm
tools/build-linux.sh --version 0.2.0 --native   # без docker (glibc хоста)
tools/build-linux.sh --version 0.2.0 --base ubuntu:22.04
```

Артефакты — в `dist/<версия>/`. Подробности — в `tools/packaging/README.md`.

## Сборка всех платформ одной командой

`tools/build-all.sh` собирает всё, что мы поддерживаем (**Linux**, **Android**,
**Windows**), в общий каталог `dist/<версия>/` с контрольными суммами. Версия и
build-number задаются один раз и используются всеми платформами; Linux-часть
делегируется в `build-linux.sh`, Windows — в `build-windows.sh` (бандл + MSI).

```bash
tools/build-all.sh --version 0.2.0                 # Linux-пакеты + APK
tools/build-all.sh --version 0.2.0 --build 5       # + build-number
tools/build-all.sh --version 0.2.0 --platforms android
tools/build-all.sh --version 0.2.0 --platforms linux --formats deb,rpm
tools/build-all.sh --version 0.2.0 --platforms windows
tools/build-all.sh --version 0.2.0 --linux-native  # Linux без docker
tools/build-all.sh --version 0.2.0 --check         # перед сборкой analyze+test
```

Артефакты в `dist/<версия>/`:

```
jatare_0.2.0_amd64.deb
jatare-0.2.0-5.x86_64.rpm
jatare-0.2.0-5-x86_64.pkg.tar.zst
Jatare-0.2.0-x86_64.AppImage
jatare-0.2.0-5-android.apk
jatare-0.2.0-5-windows-x64.msi
*.sha256
```

Android собирается как `flutter build apk --release` (ABI `arm64-v8a` +
`x86_64`), Windows — как `flutter build windows --release` + WiX (только на
Windows, см. «Установщик для Windows»). Пути к тулчейну (Flutter, Android SDK,
JDK 21, Gradle/pub-кэши) берутся из переменных окружения с теми же значениями по
умолчанию, что в «Окружении сборки» плана; их можно переопределить перед
запуском.

## Установщик для Windows (MSI, WiX)

Windows-сборка — это не просто бандл, а **установщик** `jatare-<версия>-<build>-
windows-x64.msi`. Пользователь ставит приложение как обычную программу:

- файлы — в `%ProgramFiles%\Jatare\`;
- привилегированная служба туннеля `jatare-helper` (LocalSystem, автозапуск)
  ставится и запускается прямо во время установки — при подключении к VPN пароль
  (UAC) больше не спрашивается; при удалении служба снимается;
- ярлык **Jatare** в меню «Пуск» и запись в «Установка и удаление программ» с
  версией и деинсталлятором.

```bash
tools/build-windows-installer.sh --version 0.6.0            # из готового бандла
tools/build-windows-installer.sh --version 0.6.0 --build 5
tools/build-windows.sh --version 0.6.0                      # сборка бандла + MSI
tools/build-all.sh --version 0.6.0 --platforms windows      # то же в dist/
```

Требуется **WiX Toolset v3** (`candle.exe`/`light.exe`). На windows-раннере
GitHub Actions он предустановлен; локально — установить
<https://wixtoolset.org/> (v3.14). Сборка идёт только на Windows (нужен Visual
Studio). Обновление версий — через `MajorUpgrade` (UpgradeCode постоянный,
ProductCode на каждую сборку свой); откат на более старую версию запрещён.

Исходники установщика — `tools/packaging/windows/`:

- `Product.wxs` — сам продукт: каталоги, служба, ярлык, функция, локализация;
- `Bundle.ru-ru.wxl` — русские строки мастера;
- `license.rtf` — лицензионное соглашение (сгенерировано из `LICENSE`);
- `harvest-bundle.py` — генерирует список файлов бандла (по `Component` на файл
  с детерминированными GUID).


## Патч Go: `CLOCK_BOOTTIME`

Официальный клиент AmneziaWG патчит рантайм Go, заменяя `CLOCK_MONOTONIC` на
`CLOCK_BOOTTIME` в `nanotime`. Без этого таймеры WireGuard «замирают» во время
сна устройства: телефон разбудили — а рукопожатие не переустановилось.

Патч применяется к исходникам Go (файлы `src/runtime/sys_linux_*.s`).
Готовый скрипт — `tools/patch-go.sh`. Применять один раз к свежей установке Go:

```bash
tools/patch-go.sh /path/to/go
```

Go пересоберёт затронутый рантайм сам при следующей сборке.

Если патч не применять — туннель работает, но возможны проблемы с
переустановкой сессии после долгого сна устройства.
