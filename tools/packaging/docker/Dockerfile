# Сборочный образ для Linux-пакетов Jatare.
#
# База — Debian 12 (glibc 2.36): собранные артефакты запускаются на Debian 12+ и
# Ubuntu 24.04+. Для Ubuntu 22.04 соберите с --base ubuntu:22.04.
#
# Внутри: Flutter-зависимости (GTK 3 dev, clang, cmake, ninja) и упаковочные
# инструменты (dpkg, rpm, libarchive/bsdtar, patchelf, zstd). appimagetool
# скачивается на этапе сборки AppImage (см. make-appimage.sh).

ARG BASE_IMAGE=debian:12
FROM ${BASE_IMAGE}

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
      # Сборка Flutter Linux (CMake + GTK + X11/Xi для плагинов трея).
      clang cmake ninja-build pkg-config \
      libgtk-3-dev libsecret-1-dev liblzma-dev libstdc++-12-dev \
      libx11-dev libxi-dev \
      # libcurl: транспорт sentry-native (крэш-репорты) на Linux.
      libcurl4-openssl-dev \
      # Упаковка.
      dpkg-dev rpm libarchive-tools patchelf zstd xz-utils file \
      fakeroot ca-certificates curl git unzip \
      # Иконки/десктоп (для .deb/.rpm скриптов и валидации).
      librsvg2-bin desktop-file-utils \
    && rm -rf /var/lib/apt/lists/*

# Git-репозиторий Flutter считает небезопасным владельцем в контейнере.
RUN git config --system --add safe.directory '*' || true

WORKDIR /work
