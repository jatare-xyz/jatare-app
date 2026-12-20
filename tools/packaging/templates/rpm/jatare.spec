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
/usr/share/applications/xyz.jatare.jatare_app.desktop
/usr/share/metainfo/xyz.jatare.jatare_app.metainfo.xml
/usr/share/icons/hicolor/*/apps/jatare.png
/usr/share/icons/hicolor/scalable/apps/jatare.svg

%changelog
* Sun Dec 20 2026 @MAINTAINER@ <@MAINTAINER_EMAIL@> - @VERSION@-@BUILD@
- Сборка @VERSION@
