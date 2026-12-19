# Сборка нативного ядра

Ядро туннеля — [amneziawg-go](https://github.com/amnezia-vpn/amneziawg-go)
(MIT). Оно собирается как C-разделяемая библиотека (`c-shared`) и
подключается к Kotlin через JNI.

## Быстрый старт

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
