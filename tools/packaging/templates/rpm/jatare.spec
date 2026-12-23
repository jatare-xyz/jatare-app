Name:           @PACKAGE_NAME@
Version:        @VERSION@
Release:        @BUILD@%{?dist}
Summary:        @SUMMARY@

License:        @LICENSE@
URL:            @HOMEPAGE@
Vendor:         @MAINTAINER@

# Приложение не зависит от системных GTK/glib по именам пакетов напрямую,
# но требует их во время работы; helper вызывает `ip` (iproute2) и pkexec.
Requires:       gtk3
Requires:       libsecret
Requires:       polkit
Requires:       iproute2
# Постоянный демон туннеля — systemd-сервис.
Requires:       systemd
Requires:       libX11
Requires:       libXi
# Транспорт sentry-native (крэш-репорты) — линкуется в libsentry.so.
Requires:       libcurl

Requires(post): systemd
Requires(preun): systemd

# Не тянем системные зависимости автоматически из бандленных библиотек
# (движок Flutter, плагины) — они приватные.
AutoReqProv:    no

# Отключаем debuginfo: движок и плагины общие между приложениями, отдельные
# debug-пакеты с одинаковыми .build-id конфликтуют.
%global debug_package %{nil}
%global _build_id_links none

%description
@SUMMARY@
Jatare — клиент VPN-сервиса jatare.xyz на протоколе AmneziaWG.
Вход через Telegram или ВКонтакте, список серверов, подключение
в один клик и статистика трафика.

%install
cp -a %{_jatare_staging}/. %{buildroot}/

%files
/usr/share/polkit-1/actions/xyz.jatare.tunnel.policy
/opt/jatare
/usr/bin/jatare
/usr/lib/jatare
/usr/lib/systemd/system/jatare-helper.service
/usr/share/applications/xyz.jatare.jatare_app.desktop
/usr/share/metainfo/xyz.jatare.jatare_app.metainfo.xml
/usr/share/icons/hicolor/*/apps/jatare.png
/usr/share/icons/hicolor/scalable/apps/jatare.svg

%post
# Разрешаем установившему пользователю доступ к демону туннеля.
if [ -n "$SUDO_UID" ] && [ "$SUDO_UID" != "0" ]; then
  mkdir -p /etc/jatare
  touch /etc/jatare/allowed-uids
  grep -qx "$SUDO_UID" /etc/jatare/allowed-uids || echo "$SUDO_UID" >> /etc/jatare/allowed-uids
  chmod 644 /etc/jatare/allowed-uids
fi
if command -v systemctl >/dev/null 2>&1; then
  systemctl daemon-reload >/dev/null 2>&1 || :
  systemctl enable --now jatare-helper.service >/dev/null 2>&1 || :
fi

%preun
if [ "$1" = 0 ] && command -v systemctl >/dev/null 2>&1; then
  systemctl stop jatare-helper.service >/dev/null 2>&1 || :
  systemctl disable jatare-helper.service >/dev/null 2>&1 || :
fi

%changelog
* Sun Dec 20 2026 @MAINTAINER@ <@MAINTAINER_EMAIL@> - @VERSION@-@BUILD@
- Сборка @VERSION@
