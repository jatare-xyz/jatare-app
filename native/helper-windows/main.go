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

	// Режим stdin/stdout (отладка): приложение запускает helper напрямую и
	// общается построчным JSON. Служба этот путь не использует.
	runStdio()
}
