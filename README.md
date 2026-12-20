# Jatare — мобильное приложение

VPN-клиент сервиса [jatare.xyz](https://jatare.xyz) на протоколе
**AmneziaWG 3.1**. Работает на Android и Linux (десктоп); остальные платформы —
позже.

Приложение повторяет фирменный стиль сайта: чернильный `#17171C`, коралловый
акцент `#FF5A36`, тёплая бумага `#F7F5F2`, шрифты Inter и Inter Display,
скруглённые «пилюли» и карточки.

## Что уже работает

- **Вход через Telegram.** Приложение открывает бота по deep-link, затем
  опрашивает статус и получает токен устройства. Тот же аккаунт, что и в боте.
- **Список серверов.** Флаги, каскады, статус доступности, рекомендуемый
  сервер первым.
- **Подключение.** Нативное ядро `amneziawg-go`: на Android — через
  `VpnService`, на Linux — через привилегированный helper (pkexec).
  Статистика трафика и рукопожатия.
- **Аккаунт.** Профиль, состояние подписки, тарифы, выход.
- **ОС устройства.** Приложение сообщает свою операционную систему (`android`,
  `linux`) при входе и отдельным запросом — за клиентом хранится список всех ОС,
  с которых он заходил (видно в админке и в `GET /api/v1/me` → `devices`).

## Архитектура

```
Flutter (UI, состояние)              lib/
  │ MethodChannel / EventChannel (Android)
  │ stdin/stdout JSON (Linux)          lib/tunnel/
  ▼
Нативный слой
  Android (Kotlin)                     android/app/src/main/kotlin/xyz/jatare/app/
    VpnService + foreground-сервис     tunnel/TunnelService.kt
    управление туннелем                tunnel/TunnelManager.kt
    мост во Flutter                    tunnel/TunnelPlugin.kt
  Linux (Go, helper)                   native/helper-linux/
    TUN + маршруты + DNS под root      jatare-helper (запускается через pkexec)
  │ JNI (Android)
  ▼
Ядро AmneziaWG (Go, c-shared)          native/libwg-go/
  libwg-go.so в jniLibs/<abi>/         собирается tools/build-native.sh
```

Стек Flutter: Riverpod (состояние), go_router (навигация),
flutter_secure_storage (токен), http (API).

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
  (Secret Service) и `pkexec` (polkit) — см. «Linux» ниже.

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
```

APK — в `build/app/outputs/flutter-apk/`, десктопная сборка — в
`build/linux/x64/release/bundle/`. Для сборки без Go-тулчейна готовые
`libwg-go.so` (Android) и `jatare-helper` (Linux) уже закоммичены.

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

Собрать Linux-пакеты и Android-APK в один каталог `dist/<версия>/` с общей
версией:

```bash
tools/build-all.sh --version 0.2.0                 # Linux-пакеты + APK
tools/build-all.sh --version 0.2.0 --build 5       # + build-number
tools/build-all.sh --version 0.2.0 --platforms android
tools/build-all.sh --version 0.2.0 --linux-native  # Linux без docker
tools/build-all.sh --version 0.2.0 --check         # перед сборкой analyze+test
```

### Linux

На десктопе TUN-устройство и настройка маршрутов требуют прав root, поэтому
туннель вынесен в отдельный привилегированный helper (`native/helper-linux`).
Приложение запускает его через `pkexec` (polkit): пользователь один раз
подтверждает запрос, после чего helper держит туннель и общается с приложением
по stdin/stdout JSON-командами. GUI и хранилище токена при этом работают от
обычного пользователя. Если приложение закрыть, helper получит EOF и свернёт
туннель.

```bash
tools/build-helper-linux.sh          # собрать helper (нужен Go)
flutter build linux --release        # собрать приложение
./build/linux/x64/release/bundle/jatare_app
```

Требуется установленный polkit (`pkexec`) и запущенный агент аутентификации
(GNOME/KDE и т. п.). DNS настраивается через `systemd-resolved` (`resolvectl`)
или `resolvconf`, если он есть.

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
  app/         роутер
  screens/     экраны (вход, главный, серверы, аккаунт)
  state/       провайдеры Riverpod (сессия, серверы, туннель)
  theme/       фирменный стиль, логотип
  tunnel/      фасад туннеля, платформенные бэкенды, сборка UAPI-конфига
  widgets/     переиспользуемые элементы (кнопки, карточки, метки)
assets/
  brand/       исходные SVG знака, иконок и сплэша
  fonts/       шрифты Inter и Inter Display
android/       нативный слой Android (Kotlin) и Gradle-проект
linux/         обвязка Flutter для Linux (GTK, CMake)
native/
  libwg-go/      ядро amneziawg-go (Go) и JNI-прослойка (Android)
  helper-linux/  привилегированный helper туннеля (Go, Linux)
tools/         сборка нативных компонентов и иконок
  build-linux.sh   упаковка Linux в .deb/.rpm/pacman/AppImage
  build-all.sh     сборка всех платформ (Linux + Android) в dist/
  packaging/       скрипты и шаблоны упаковки
```

## Лицензии стороннего кода

- `amneziawg-go` — MIT (`amnezia-vpn/amneziawg-go`).
- Обвязка туннеля написана по образцу `amnezia-vpn/amneziawg-android`
  (Apache-2.0); файлы `native/libwg-go/*` сохраняют заголовки лицензии.
- Шрифты Inter — SIL Open Font License (`assets/fonts/LICENSE.txt`).
