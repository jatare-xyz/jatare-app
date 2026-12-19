# Jatare — мобильное приложение

VPN-клиент сервиса [jatare.xyz](https://jatare.xyz) на протоколе
**AmneziaWG 3.1**. Пока поддерживается Android; остальные платформы — позже.

Приложение повторяет фирменный стиль сайта: чернильный `#17171C`, коралловый
акцент `#FF5A36`, тёплая бумага `#F7F5F2`, шрифты Inter и Inter Display,
скруглённые «пилюли» и карточки.

## Что уже работает

- **Вход через Telegram.** Приложение открывает бота по deep-link, затем
  опрашивает статус и получает токен устройства. Тот же аккаунт, что и в боте.
- **Список серверов.** Флаги, каскады, статус доступности, рекомендуемый
  сервер первым.
- **Подключение.** Нативное ядро `amneziawg-go` через `VpnService`,
  foreground-сервис, статистика трафика и рукопожатия.
- **Аккаунт.** Профиль, состояние подписки, тарифы, выход.

## Архитектура

```
Flutter (UI, состояние)              lib/
  │ MethodChannel / EventChannel
  ▼
Android (Kotlin)                     android/app/src/main/kotlin/xyz/jatare/app/
  VpnService + foreground-сервис     tunnel/TunnelService.kt
  управление туннелем                tunnel/TunnelManager.kt
  мост во Flutter                    tunnel/TunnelPlugin.kt
  │ JNI
  ▼
Ядро AmneziaWG (Go, c-shared)        native/libwg-go/
  libwg-go.so в jniLibs/<abi>/       собирается tools/build-native.sh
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

### Нативная библиотека

```bash
tools/build-native.sh
```

Скрипт собирает `libwg-go.so` под каждую ABI и кладёт в
`android/app/src/main/jniLibs/<abi>/`. После этого Gradle пакует их в APK.

### Приложение

```bash
flutter pub get
flutter build apk --release --target-platform android-arm64,android-x64
```

Готовый APK — в `build/app/outputs/flutter-apk/`. Для сборки без Go-тулчейна
готовые `libwg-go.so` уже лежат в `jniLibs/` — коммитятся вместе с кодом.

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
  tunnel/      Dart-мост к нативному туннелю, сборка UAPI-конфига
  widgets/     переиспользуемые элементы (кнопки, карточки, метки)
assets/
  brand/       исходные SVG знака, иконок и сплэша
  fonts/       шрифты Inter и Inter Display
android/       нативный слой Android (Kotlin) и Gradle-проект
native/        исходники ядра amneziawg-go и JNI-прослойка
tools/         сборка нативной библиотеки и иконок
```

## Лицензии стороннего кода

- `amneziawg-go` — MIT (`amnezia-vpn/amneziawg-go`).
- Обвязка туннеля написана по образцу `amnezia-vpn/amneziawg-android`
  (Apache-2.0); файлы `native/libwg-go/*` сохраняют заголовки лицензии.
- Шрифты Inter — SIL Open Font License (`assets/fonts/LICENSE.txt`).
