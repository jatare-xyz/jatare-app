//go:build windows

/* SPDX-License-Identifier: MIT
 *
 * Jatare: точка входа привилегированного helper'а туннеля для Windows.
 *
 * Подкоманды:
 *   service            — режим службы Windows (запускается SCM, LocalSystem);
 *   install-service    — установка/обновление службы (нужны права админа);
 *   uninstall-service  — удаление службы;
 *   install-helper     — алиас install-service (совместимость с Linux);
 *   без подкоманды     — режим stdin/stdout (отладка вручную).
 *
 * Основной режим — служба: она живёт постоянно и слушает Unix-сокет
 * %ProgramData%\Jatare\tunnel.sock, к которому GUI подключается без пароля.
 */

package main

import (
	"fmt"
	"os"

	"golang.org/x/sys/windows/svc"
)

func main() {
	if len(os.Args) > 1 {
		switch os.Args[1] {
		case "service":
			if err := runService(); err != nil {
				fmt.Fprintf(os.Stderr, "service: %v\n", err)
				os.Exit(1)
			}
			return
		case "install-service", "install-helper":
			if err := installService(); err != nil {
				fmt.Fprintf(os.Stderr, "install-service: %v\n", err)
				os.Exit(1)
			}
			return
		case "uninstall-service":
			if err := uninstallService(); err != nil {
				fmt.Fprintf(os.Stderr, "uninstall-service: %v\n", err)
				os.Exit(1)
			}
			return
		}
	}

	// Подкоманда не распознана (или её нет). Если процесс запущен SCM —
	// значит служба установлена с «пустым» ImagePath (без аргумента `service`,
	// как делал MSI до исправления) или иным способом без аргументов. В этом
	// случае обязаны поднимать службу, иначе SCM будет считать её зависшей, а
	// приложение — уходить в непривилегированный fallback (и падать с
	// «Access is denied» при создании TUN).
	if isWindowsService() {
		if err := runService(); err != nil {
			fmt.Fprintf(os.Stderr, "service: %v\n", err)
			os.Exit(1)
		}
		return
	}

	// Режим stdin/stdout (отладка): приложение запускает helper напрямую и
	// общается построчным JSON. Служба этот путь не использует.
	runStdio()
}

// isWindowsService сообщает, запущен ли процесс диспетчером служб (SCM).
// Best-effort: при любой ошибке считаем, что это не служба.
func isWindowsService() bool {
	isService, err := svc.IsWindowsService()
	return err == nil && isService
}
