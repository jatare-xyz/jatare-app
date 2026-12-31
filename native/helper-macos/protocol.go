/* SPDX-License-Identifier: MIT
 *
 * Jatare: общий протокол обмена с GUI (helper для macOS).
 *
 * GUI и привилегированный helper говорят построчным JSON — тот же протокол,
 * что и у Linux/Windows-хелперов (`native/helper-linux`, `native/helper-windows`):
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

import (
	"strconv"
	"strings"
)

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
// конфига. Нужен, чтобы до установки маршрута по умолчанию определить адрес
// сервера и поставить на него «пиновый» маршрут через физический шлюз — иначе
// WireGuard зациклится (трафик к серверу уйдёт в собственный туннель).
func endpointFromUAPI(config string) string {
	for _, line := range strings.Split(config, "\n") {
		line = strings.TrimSpace(line)
		if v, ok := strings.CutPrefix(line, "endpoint="); ok {
			return strings.TrimSpace(v)
		}
	}
	return ""
}

// firstAddress выбирает первый непустой адрес из списка адресов интерфейса.
func firstAddress(addresses []string) string {
	for _, a := range addresses {
		if a = strings.TrimSpace(a); a != "" {
			return a
		}
	}
	return ""
}

// splitCIDR делит `10.8.3.3/32` на адрес и длину префикса.
func splitCIDR(cidr string) (addr, prefix string) {
	if i := strings.Index(cidr, "/"); i >= 0 {
		return cidr[:i], cidr[i+1:]
	}
	return cidr, ""
}

// parseUIDArg достаёт `--uid <n>` из аргументов. Возвращает 0, если не задан.
func parseUIDArg(args []string) uint32 {
	for i := 0; i < len(args)-1; i++ {
		if args[i] == "--uid" {
			if v, err := strconv.ParseUint(args[i+1], 10, 32); err == nil {
				return uint32(v)
			}
		}
	}
	return 0
}
