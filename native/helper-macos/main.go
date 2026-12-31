//go:build darwin

/* SPDX-License-Identifier: MIT
 *
 * Jatare: точка входа привилегированного helper'а туннеля для macOS.
 *
 * Подкоманды:
 *   daemon             — режим launchd-демона (запускается launchd, root);
 *   install-helper     — установка/обновление демона (нужны права root;
 *                        принимает `--uid <uid>` — кому разрешён сокет);
 *   uninstall-helper   — удаление демона;
 *   без подкоманды     — режим stdin/stdout (отладка вручную).
 *
 * Основной режим — демон: он живёт постоянно и слушает Unix-сокет
 * /var/run/jatare/tunnel.sock, к которому GUI подключается без пароля.
 */

package main

import (
	"fmt"
	"os"
)

func main() {
	if len(os.Args) > 1 {
		switch os.Args[1] {
		case "daemon":
			if err := runDaemon(); err != nil {
				fmt.Fprintf(os.Stderr, "daemon: %v\n", err)
				os.Exit(1)
			}
			return
		case "install-helper", "install-service":
			uid := parseUIDArg(os.Args[2:])
			if err := installSelf(uid); err != nil {
				fmt.Fprintf(os.Stderr, "install-helper: %v\n", err)
				os.Exit(1)
			}
			return
		case "uninstall-helper", "uninstall-service":
			if err := uninstallSelf(); err != nil {
				fmt.Fprintf(os.Stderr, "uninstall-helper: %v\n", err)
				os.Exit(1)
			}
			return
		}
	}

	// Режим stdin/stdout (отладка): приложение запускает helper напрямую и
	// общается построчным JSON. Демон этот путь не использует.
	runStdio()
}
