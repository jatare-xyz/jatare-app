/* SPDX-License-Identifier: MIT
 *
 * Jatare: общий протокол обмена с GUI (helper для Windows).
 *
 * GUI и привилегированный helper говорят построчным JSON — тот же протокол,
 * что и у Linux-helper'а (`native/helper-linux`):
 *
 *   up     — поднять туннель (config — UAPI-строка ядра amneziawg-go);
 *   down   — опустить туннель;
 *   stats  — трафик и время рукопожатия;
 *   state  — состояние + подпись активного сервера;
 *   quit   — завершить сессию.
 *
 * Здесь только типы и чистые функции — без привязки к ОС, чтобы их можно было
 * покрыть тестами на любой платформе (`go test`).
 */

package main

import "strings"

// request — команда от приложения.
type request struct {
	Cmd         string   `json:"cmd"`
	IfName      string   `json:"ifname"`
	Config      string   `json:"config"`
	Addresses   []string `json:"addresses"`
	DNS         []string `json:"dns"`
	Routes      []string `json:"routes"`
	MTU         int      `json:"mtu"`
	SessionName string   `json:"sessionName"`
}

// response — ответ helper'а.
type response struct {
	OK              bool   `json:"ok"`
	Error           string `json:"error,omitempty"`
	State           string `json:"state,omitempty"`
	SessionName     string `json:"sessionName,omitempty"`
	TunnelAddress   string `json:"tunnelAddress,omitempty"`
	RxBytes         int64  `json:"rxBytes,omitempty"`
	TxBytes         int64  `json:"txBytes,omitempty"`
	LastHandshakeMs int64  `json:"lastHandshakeMs,omitempty"`
}

// endpointFromUAPI вытаскивает адрес узла (`endpoint=host:port`) из UAPI-строки
// конфига. Нужен, чтобы до установки маршрута по умолчанию определить физический
// интерфейс, через который уходит трафик к серверу (иначе WireGuard зациклится).
func endpointFromUAPI(config string) string {
	for _, line := range strings.Split(config, "\n") {
		line = strings.TrimSpace(line)
		if v, ok := strings.CutPrefix(line, "endpoint="); ok {
			return strings.TrimSpace(v)
		}
	}
	return ""
}
