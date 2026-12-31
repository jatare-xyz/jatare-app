# Jatare — мобильное приложение

VPN-клиент сервиса [jatare.xyz](https://jatare.xyz) на протоколе
**AmneziaWG 3.1**. Работает на Android, Linux (десктоп), Windows и macOS;
остальные платформы — позже.

Приложение повторяет фирменный стиль сайта: чернильный `#17171C`, коралловый
акцент `#FF5A36`, тёплая бумага `#F7F5F2`, шрифты Inter и Inter Display,
скруглённые «пилюли» и карточки.

## Что уже работает

- **Вход через Telegram.** Приложение открывает бота по deep-link, затем
  опрашивает статус и получает токен устройства. Тот же аккаунт, что и в боте.
- **Список серверов.** Флаги, каскады, статус доступности, рекомендуемый
  сервер первым.
- **Подключение.** Нативное ядро `amneziawg-go`: на Android — через
  `VpnService`, на Linux — через постоянный привилегированный helper-демон
  (systemd-сервис), на Windows — через службу `jatare-helper` (Wintun),
  на macOS — через launchd-демон `xyz.jatare.helper` (utun).
  Статистика трафика и рукопожатия.
- **Трей (Linux/Windows/macOS).** Значок в трее показывает состояние и
  меняется на лету; меню — «Показать окно», «Подключить»/«Отключить», «Выход».
  Закрытие окна сворачивает приложение в трей, а туннель продолжает работать
  (его держит служба/демон).
- **Аккаунт.** Профиль, состояние подписки, тарифы, выход.
- **Автозапуск и автоподключение (Linux/Windows/macOS).** В профиле можно
  включить запуск приложения при входе в систему (свёрнутым в трей) и
  автоматическое подключение к VPN при запуске. Обе настройки по умолчанию
  выключены.
- **ОС устройства.** Приложение сообщает свою операционную систему (`android`,
  `linux`, `windows`, `macos`) при входе и отдельным запросом — за клиентом
  хранится список всех ОС, с которых он заходил (видно в админке и в
  `GET /api/v1/me` → `devices`).

## Архитектура

```
Flutter (UI, состояние)              lib/
  │ MethodChannel / EventChannel (Android)
  │ Unix-сокет JSON (Linux, Windows)   lib/tunnel/
  ▼
Нативный слой
  Android (Kotlin)                     android/app/src/main/kotlin/xyz/jatare/app/
    VpnService + foreground-сервис     tunnel/TunnelService.kt
    управление туннелем                tunnel/TunnelManager.kt
    мост во Flutter                    tunnel/TunnelPlugin.kt
  Linux (Go, демон)                    native/helper-linux/
    systemd-сервис jatare-helper       TUN + маршруты + DNS под root
    сокет /run/jatare/tunnel.sock      доступ по SO_PEERCRED
  Windows (Go, служба)                 native/helper-windows/
    служба jatare-helper (Wintun)      адрес/маршруты/DNS под LocalSystem
    сокет %ProgramData%\Jatare\tunnel.sock
  macOS (Go, launchd-демон)            native/helper-macos/
    демон xyz.jatare.helper (utun)     адрес/маршруты/DNS под root
    сокет /var/run/jatare/tunnel.sock  доступ по getpeereid(2)
  │ JNI (Android)
  ▼
Ядро AmneziaWG (Go)                    native/libwg-go/  (Android)
  libwg-go.so в jniLibs/<abi>/         собирается tools/build-native.sh
```

Стек Flutter: Riverpod (состояние), go_router (навигация),
flutter_secure_storage (токен), http (API), tray_manager + window_manager
(трей и сворачивание окна на Linux/Windows/macOS), dbus (проверка хоста трея на
Linux).

Сервер: Django REST Framework, `/api/v1/` в репозитории `jatare`.
Документация API — <https://jatare.xyz/api/docs/>.

## Сборка

### Требования

- Flutter (канал stable)
- **JDK 21** для Gradle. Более новые JDK (например, 27) Gradle пока не
  поддерживает — сборка падает с «Unsupported class file major version».
- Android SDK: platform 36, build-tools 36, NDK 28.2.13676358
- Go 1.25+ **с патчем `CLOCK_BOOTTIME`** (см. `tools/README.md`) — чтобы
  таймеры туннеля переживали сон устройства, как в официальном клиенте AmneziaWG
- Для Linux: GTK 3, CMake, Ninja, `clang`, `pkg-config`, `libsecret`
  (Secret Service), `libcurl` (транспорт крэш-репортов sentry-native) и
  `pkexec` (polkit) — см. «Linux» ниже.
- Для Windows: **Visual Studio** с «Desktop development with C++» (для
  `flutter build windows`) и **Go 1.26+** (для сборки helper-службы). Сборка
  идёт только на Windows — см. «Windows» ниже.

### Нативная библиотека (Android)

```bash
tools/build-native.sh
```

Скрипт собирает `libwg-go.so` под каждую ABI и кладёт в
`android/app/src/main/jniLibs/<abi>/`. После этого Gradle пакует их в APK.

### Приложение

```bash
flutter pub get

# Android
flutter build apk --release --target-platform android-arm64,android-x64

# Linux
flutter build linux --release

# Windows (только на Windows)
flutter build windows --release
```

APK — в `build/app/outputs/flutter-apk/`, десктопная сборка — в
`build/linux/x64/release/bundle/` (Linux) и
`build/windows/x64/runner/Release/` (Windows). Для сборки без Go-тулчейна
готовые `libwg-go.so` (Android) и `jatare-helper`/`jatare-helper.exe`
(Linux/Windows) уже закоммичены.

Готовый бандл Windows (каталог `Release/`) — это ещё не продукт для
пользователя; из него собирается MSI-установщик, см. «Установщик для Windows».

### Пакеты для Linux (одной командой)

`.deb`, `.rpm`, пакет pacman и `.AppImage` собираются одной командой с указанием
версии. По умолчанию — в контейнере (Debian 12) ради совместимости по glibc.

```bash
tools/build-linux.sh --version 0.2.0            # все форматы
tools/build-linux.sh --version 0.2.0 --build 5  # + build-number
tools/build-linux.sh --version 0.2.0 --formats deb,rpm
tools/build-linux.sh --version 0.2.0 --native   # без docker
```

Артефакты — в `dist/<версия>/`. Подробности — `tools/packaging/README.md`.

### Все платформы одной командой

Собрать Linux-пакеты, Android-APK и Windows-установщик в один каталог
`dist/<версия>/` с общей версией:

```bash
tools/build-all.sh --version 0.2.0                 # Linux-пакеты + APK
tools/build-all.sh --version 0.2.0 --build 5       # + build-number
tools/build-all.sh --version 0.2.0 --platforms android
tools/build-all.sh --version 0.2.0 --platforms windows
tools/build-all.sh --version 0.2.0 --linux-native  # Linux без docker
tools/build-all.sh --version 0.2.0 --check         # перед сборкой analyze+test
```

### Релиз (CI в GitHub Actions)

Все платформы собираются автоматически в GitHub Actions
(`.github/workflows/build.yml`). Достаточно поставить тег и запушить его:

```bash
git tag v0.4.0
git push origin v0.4.0
```

Workflow прогонит `flutter analyze`/`flutter test`, соберёт APK (Android),
Linux-пакеты (`.deb`, `.rpm`, `.pkg.tar.zst`, `.AppImage`) и Windows-установщик
(`.msi`) и приложит их вместе с контрольными суммами `.sha256` к **GitHub
Release** с тем же тегом. Версия берётся из имени тега (`v0.4.0` → `0.4.0`),
build-number — из номера прогона Actions.

Ручной прогон без релиза — вкладка **Actions** → workflow `build` →
**Run workflow** (указать версию). Артефакты будут доступны в самом прогоне,
Release при этом не создаётся.

Локальный `tools/build-all.sh` остаётся для быстрых итераций и отладки
(см. ниже).

### Подпись релизного APK

Android устанавливает обновление поверх приложения только если подписи
совпадают. Поэтому **все релизы должны подписываться одним и тем же ключом**:
если каждый прогон CI подписывает APK свежесгенерированным debug-ключом,
самообновление из приложения не сработает — система ответит «Приложение не
установлено» (несовпадение подписи).

Ключ хранится вне репозитория (в `.gitignore`): `android/jatare-release.jks` +
`android/key.properties` (пути — относительно `android/`):

```properties
storeFile=jatare-release.jks
storePassword=…
keyAlias=jatare
keyPassword=…
```

**CI** собирает `key.properties` и keystore из GitHub-секретов репозитория
(`Settings` → `Secrets and variables` → `Actions`):

| Секрет | Что содержит |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | `base64 -w0 android/jatare-release.jks` |
| `ANDROID_KEYSTORE_PASSWORD` | пароль хранилища (`storePassword`) |
| `ANDROID_KEY_ALIAS` | `jatare` |
| `ANDROID_KEY_PASSWORD` | пароль ключа (`keyPassword`) |

Если `ANDROID_KEYSTORE_BASE64` не задан (форк, ручной прогон без секретов),
шаг подписи пропускается, и APK подписывается debug-ключом — собрать и
проверить можно, но обновить релизную сборку таким APK нельзя.

Новый ключ создаётся один раз (и **навсегда сохраняется** — потеря ключа
означает, что обновления перестанут устанавливаться, потребуется переустановка):

```bash
keytool -genkeypair -v \
  -keystore android/jatare-release.jks \
  -alias jatare -keyalg RSA -keysize 4096 -validity 10950 \
  -dname "CN=Jatare, O=Jatare, C=RU"
base64 -w0 android/jatare-release.jks   # → секрет ANDROID_KEYSTORE_BASE64
```

Локальная сборка с этим ключом (положив `key.properties` рядом с keystore)
подпишется им же; без `key.properties` — debug-ключом.


### Linux

На десктопе TUN-устройство и настройка маршрутов требуют прав root, поэтому
туннель вынесен в отдельный привилегированный helper (`native/helper-linux`).
Основной режим — **постоянный демон**: helper запущен системным сервисом
systemd (`jatare-helper.service`, root) и слушает Unix-сокет
`/run/jatare/tunnel.sock`. Приложение (GUI) подключается к сокету от имени
пользователя — **пароль не спрашивается**. Доступ решает сам демон по
`SO_PEERCRED`: UID подключающегося сверяется со списком разрешённых
(`/etc/jatare/allowed-uids`, пишется при установке).

Так закрытие окна **не** роняет туннель — демон продолжает его держать, а
приложение сворачивается в трей. «Выход» в трее опускает туннель и завершает
GUI; при логауте туннель тоже опускается (подписка на logind D-Bus).

Если systemd нет — приложение откатывается на старый путь: запускает helper
через `pkexec` (пароль), туннель живёт, пока открыто приложение.

```bash
tools/build-helper-linux.sh          # собрать helper (нужен Go)
flutter build linux --release        # собрать приложение
sudo tools/install-linux.sh          # системная установка (сервис + политика)
./build/linux/x64/release/bundle/jatare_app
```

Требуется установленный polkit (`pkexec`) и запущенный агент аутентификации
(GNOME/KDE и т. п.) — для fallback-пути и разовой установки. DNS настраивается
через `systemd-resolved` (`resolvectl`) или `resolvconf`, если он есть. Трей —
StatusNotifierItem по D-Bus; если хоста нет (GNOME без расширения AppIndicator),
приложение работает без трея, а закрытие окна завершает процесс.

### Автозапуск и автоподключение (Linux/Windows)

В профиле (экран «Аккаунт», раздел «Запуск») есть два переключателя. Оба **по
умолчанию выключены** и включаются только явным действием пользователя:

- **Запускать при входе в систему** — приложение стартует при входе, свёрнутым
  в трей (VPN продолжает работать); окно открывается из меню трея.
- **Подключаться автоматически** — туннель поднимается сам при запуске
  приложения (в том числе при автозапуске), если пользователь вошёл и подписка
  активна.

Запись автозапуска создаётся в системе, а не во внутреннем хранилище, поэтому
её видно и можно снять и штатными средствами ОС:

- **Linux** — файл `~/.config/autostart/jatare.desktop` (XDG Autostart). В
  AppImage `Exec` ведёт на сам образ (переменная `APPIMAGE`), а не на временный
  каталог распаковки.
- **Windows** — значение `jatare` в ключе реестра
  `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` (то же, что показывает
  «Диспетчер задач → Автозагрузка»); права администратора не нужны.
- **macOS** — LaunchAgent `~/Library/LaunchAgents/xyz.jatare.jatare_app.plist`
  (`RunAtLoad`); права администратора не нужны.

Система запускает приложение с аргументом `--autostart`: по нему оно понимает,
что окно сразу показывать не нужно. Логика — `lib/app/autostart.dart` и
`lib/app/autoconnect.dart`; настройки — `lib/state/autostart.dart`.

### Windows

На Windows TUN-устройство (Wintun) и настройка маршрутов/DNS требуют прав
администратора, поэтому туннель вынесен в отдельный привилегированный helper
(`native/helper-windows`). Основной режим — **служба Windows** `jatare-helper`
(LocalSystem, автозапуск), которая живёт постоянно и слушает Unix-сокет
`%ProgramData%\Jatare\tunnel.sock`. Приложение (GUI) подключается к сокету от
имени обычного пользователя — **пароль не спрашивается**.

Служба устанавливается один раз: при первом подключении, если сокета нет,
приложение повышает права через UAC (`Start-Process -Verb RunAs`) и запускает
`jatare-helper install-service`. Helper и `wintun.dll` копируются в
`%ProgramFiles%\Jatare\`. Так закрытие окна **не** роняет туннель — служба
продолжает его держать, а приложение сворачивается в трей. «Выход» в трее
опускает туннель и завершает GUI.

Ядро — то же `amneziawg-go`, что на Android и Linux, поэтому все параметры
обфускации AmneziaWG 3.1 работают как есть. Петля трафика к серверу исключается
привязкой UDP-сокетов ядра к физическому интерфейсу (`BindSocketToInterface`) —
аналог `fwmark` на Linux.

```bash
tools/build-helper-windows.sh        # собрать helper (нужен Go 1.26+)
flutter build windows --release      # собрать приложение
tools/build-windows-installer.sh --version 0.6.0   # собрать MSI-установщик (WiX v3)
# служба ставится установщиком; при ручном запуске бандла — при первом
# подключении (через UAC), как раньше
```

Требуется Windows 10 (сборка 17063+, для AF_UNIX-сокетов) и установленный
драйвер Wintun (кладётся в бандл и ставится вместе со службой). Трей —
системный (`Shell_NotifyIcon`). Установщик проверяет версию ОС по номеру
сборки из реестра (`HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\CurrentBuildNumber`),
а не по свойству `VersionNT` — последнее ненадёжно на Windows 10/11.

**Диагностика.** Служба пишет лог в `%ProgramData%\Jatare\helper.log`, сокет —
`%ProgramData%\Jatare\tunnel.sock`. Если после установки служба не запустилась
(`Get-Service jatare-helper` не `Running`), приложение уходит в
непривилегированный fallback и падает при создании TUN с
«Access is denied» — переустановите MSI. Служба должна запускаться сразу при
установке (`ServiceControl Start="install"`), а её ImagePath обязан включать
аргумент `service`.

### macOS

На macOS TUN-устройство (utun) и настройка маршрутов/DNS требуют прав root,
поэтому туннель вынесен в отдельный привилегированный helper
(`native/helper-macos`). Основной режим — **launchd-демон** `xyz.jatare.helper`
(root, автозапуск), который живёт постоянно и слушает Unix-сокет
`/var/run/jatare/tunnel.sock`. Приложение (GUI) подключается к сокету от имени
обычного пользователя — **пароль не спрашивается**.

Демон устанавливается один раз: при первом подключении, если сокета нет,
приложение повышает права через `osascript … with administrator privileges` и
запускает `jatare-helper install-helper --uid <uid>`. Helper копируется в
`/Library/PrivilegedHelperTools/xyz.jatare.helper`, plist — в
`/Library/LaunchDaemons/`. Так закрытие окна **не** роняет туннель — демон
продолжает его держать, а приложение сворачивается в трей. «Выход» в трее
опускает туннель и завершает GUI.

Ядро — то же `amneziawg-go`, что на Android/Linux/Windows, поэтому все
параметры обфускации AmneziaWG 3.1 работают как есть. Петля трафика к серверу
исключается пиновым host-маршрутом к IP сервера через физический шлюз
(`route add -host <ip> <gateway>`) — аналог `fwmark` на Linux и
`BindSocketToInterface` на Windows.

```bash
tools/build-helper-macos.sh          # собрать helper (нужен Go 1.25+; кросс-компиляция с Linux тоже работает)
flutter build macos --release        # собрать приложение (только на macOS)
tools/build-macos.sh --version 0.9.0 # .dmg с ad-hoc подписью (только на macOS)
```

**Ad-hoc подпись (без Developer ID).** `.dmg` собирается и подписывается
ad-hoc (`codesign -s -`) — сертификат Apple Developer не нужен. На Apple Silicon
ad-hoc подпись обязательна (неподписанный бинарник не запускается), на Intel —
желательна. Обратная сторона: Gatekeeper покажет предупреждение при первом
запуске. Его снимают вручную — «Правый клик → Открыть» либо

```bash
xattr -dr com.apple.quarantine /Applications/jatare_app.app
```

Это описано на странице скачивания на сайте. Если позже появится Developer ID,
вся обвязка добавляется поверх без переделок (меняется сертификат в `codesign`
и добавляется шаг нотаризации).

Трей — строка меню (`NSStatusItem`, через `tray_manager`). Автозапуск —
LaunchAgent `~/Library/LaunchAgents/xyz.jatare.jatare_app.plist` (`RunAtLoad`).

### Иконки и сплэш

Иконка приложения и знак для сплэша генерируются из фирменных SVG:

```bash
tools/build-icons.sh   # требуется rsvg-convert
```

Исходники — `assets/brand/*.svg`, результат — `android/app/src/main/res/`.
Скрипт собирает legacy-растры, adaptive-иконку (Android 8+) и монохромный
слой для тематических значков (Android 13+). Если иконка «пропала» — скорее
всего `flutter create` перезаписал `ic_launcher.png`; прогоните скрипт.

## Структура

```
lib/
  api/         клиент REST API и модели
  app/         роутер, трей, жизненный цикл окна, автозапуск, автоподключение
  screens/     экраны (вход, главный, серверы, аккаунт)
  state/       провайдеры Riverpod (сессия, серверы, туннель, настройки запуска)
  theme/       фирменный стиль, логотип
  tunnel/      фасад туннеля, платформенные бэкенды, сборка UAPI-конфига
  widgets/     переиспользуемые элементы (кнопки, карточки, метки)
assets/
  brand/       исходные SVG знака, иконок и сплэша
  tray/        значки трея (генерируются tools/build-icons.sh)
  fonts/       шрифты Inter и Inter Display
android/       нативный слой Android (Kotlin) и Gradle-проект
linux/         обвязка Flutter для Linux (GTK, CMake)
windows/       обвязка Flutter для Windows (Win32, CMake)
  third_party/wintun/  драйвер TUN (wintun.dll) для Windows
native/
  libwg-go/        ядро amneziawg-go (Go) и JNI-прослойка (Android)
  helper-linux/    привилегированный helper/демон туннеля (Go, Linux)
  helper-windows/  привилегированная служба туннеля (Go, Windows)
tools/         сборка нативных компонентов и иконок
  build-linux.sh   упаковка Linux в .deb/.rpm/pacman/AppImage
  build-windows.sh сборка Windows-бандла в .zip
  build-all.sh     сборка всех платформ (Linux + Android + Windows) в dist/
  packaging/       скрипты и шаблоны упаковки
```

## Лицензия

Приложение распространяется по лицензии **MIT** — см. файл [`LICENSE`](LICENSE).
Метаданные пакетов (deb/rpm/pacman/AppStream) получают SPDX-идентификатор `MIT`
(значение `LICENSE_ID`, можно переопределить при сборке).

## Лицензии стороннего кода

- `amneziawg-go` — MIT (`amnezia-vpn/amneziawg-go`).
- Обвязка туннеля написана по образцу `amnezia-vpn/amneziawg-android`
  (Apache-2.0); файлы `native/libwg-go/*` сохраняют заголовки лицензии.
- `wireguard-windows` (`tunnel/winipcfg`, MIT) — утилиты настройки сетевого
  интерфейса Windows; `wintun.dll` — проприетарная, но свободно
  распространяемая (Wintun Prebuilt Binaries License, см.
  `windows/third_party/wintun/LICENSE.txt`).
- Шрифты Inter — SIL Open Font License (`assets/fonts/LICENSE.txt`).
