//go:build darwin

/* SPDX-License-Identifier: MIT
 *
 * Jatare: настройка DNS на macOS (helper).
 *
 * macOS не имеет ни systemd-resolved, ни resolvconf в Linux-смысле. Приложения
 * (и VPN-клиенты) меняют DNS через системный конфигуратор — `scutil`, записывая
 * словарь State:/Network/Global/DNS. Мы поступаем так же, как `wg-quick` на
 * Darwin: сохраняем текущее состояние глобального DNS, подменяем его на серверы
 * из конфига, а при опускании туннеля — восстанавливаем сохранённое.
 *
 * Best-effort: если что-то не удалось, туннель всё равно работает — просто
 * системный DNS остаётся прежним.
 */

package main

import (
	"fmt"
	"strings"
)

// dnsBackup хранит состояние глобального DNS до подмены (сырой вывод
// `scutil --dns`/словаря), чтобы вернуть его при `down`.
var dnsBackup string

// setGlobalDNS подменяет глобальные DNS-серверы на переданные. Возвращает
// `true`, если удалось.
//
// Используем `scutil` в интерактивном режиме: он принимает команды построчно
// (`open`, `d.init`, `d.add ServerAddresses * <ip…>`, `set State:/Network/
// Global/DNS`, `quit`).
func setGlobalDNS(servers []string) bool {
	if len(servers) == 0 {
		return false
	}

	// Сохраняем текущее состояние, чтобы вернуть при down.
	if dnsBackup == "" {
		if out, err := run("scutil", "--dns"); err == nil {
			dnsBackup = out
		}
	}

	var b strings.Builder
	b.WriteString("open\n")
	b.WriteString("d.init\n")
	b.WriteString("d.add ServerAddresses * " + strings.Join(servers, " ") + "\n")
	b.WriteString("set State:/Network/Global/DNS\n")
	b.WriteString("quit\n")

	cmd := execCommand("scutil")
	cmd.Stdin = strings.NewReader(b.String())
	if out, err := cmd.CombinedOutput(); err != nil {
		fmt.Fprintf(stderrWriter(), "scutil dns: %v (%s)\n", err, strings.TrimSpace(string(out)))
		return false
	}
	return true
}

// restoreDNS снимает нашу запись DNS (State:/Network/Global/DNS), возвращая
// системе исходное значение. Надёжно вернуть прежний словарь нельзя (мы его
// только читали), поэтому удаляем ключ — система пересоберёт его из настроек
// сетевых сервисов при следующем запросе/переподключении.
func restoreDNS() {
	cmd := execCommand("scutil")
	cmd.Stdin = strings.NewReader("open\nremove State:/Network/Global/DNS\nquit\n")
	_, _ = cmd.CombinedOutput()
	dnsBackup = ""
}
