//go:build darwin

/* SPDX-License-Identifier: MIT
 *
 * Jatare: установка и удаление launchd-демона helper'а туннеля для macOS.
 *
 * `install-helper` (нужны права root — запускается через
 * `osascript ... with administrator privileges`, см. GUI):
 *   * копирует helper в стабильный системный путь
 *     `/Library/PrivilegedHelperTools/xyz.jatare.helper`;
 *   * кладёт launchd-plist в `/Library/LaunchDaemons/xyz.jatare.helper.plist`;
 *   * записывает UID установившего пользователя в `/etc/jatare/allowed-uids`
 *     (передаётся аргументом `--uid <uid>`), чтобы демон пускал его к сокету
 *     без пароля;
 *   * загружает и запускает демон (`launchctl bootstrap system …`).
 *
 * Привилегированный бинарник лежит по стабильному пути, которым не владеет
 * непривилегированный пользователь — это важно для доверия к демону.
 */

package main

import (
	"fmt"
	"os"
	"path/filepath"
)

const (
	// Идентификатор демона (совпадает с Label в plist и именем файла).
	daemonLabel = "xyz.jatare.helper"

	// Стабильный путь helper'а после установки.
	helperInstallPath = "/Library/PrivilegedHelperTools/" + daemonLabel

	// Путь launchd-plist.
	plistPath = "/Library/LaunchDaemons/" + daemonLabel + ".plist"
)

// plistContent — содержимое launchd-plist демона. KeepAlive держит демон
// запущенным; RunAtLoad поднимает при загрузке системы.
const plistContent = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>` + daemonLabel + `</string>
    <key>ProgramArguments</key>
    <array>
        <string>` + helperInstallPath + `</string>
        <string>daemon</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>StandardErrorPath</key>
    <string>/var/log/jatare-helper.log</string>
    <key>StandardOutPath</key>
    <string>/var/log/jatare-helper.log</string>
</dict>
</plist>
`

// installSelf устанавливает helper и launchd-демон. uid — UID пользователя,
// которому разрешён доступ к сокету (передаётся GUI через `--uid`).
func installSelf(uid uint32) error {
	if os.Geteuid() != 0 {
		return fmt.Errorf("нужны права root")
	}

	self, err := os.Executable()
	if err != nil {
		return fmt.Errorf("не удалось определить путь к себе: %w", err)
	}

	// Копируем helper в стабильный путь (temp+rename — замена не падает, если
	// демон уже запущен из целевого файла).
	data, err := os.ReadFile(self)
	if err != nil {
		return fmt.Errorf("чтение helper'а: %w", err)
	}
	if err := os.MkdirAll(filepath.Dir(helperInstallPath), 0o755); err != nil {
		return fmt.Errorf("каталог %s: %w", filepath.Dir(helperInstallPath), err)
	}
	if err := writeFileAtomic(helperInstallPath, data, 0o755); err != nil {
		return fmt.Errorf("установка %s: %w", helperInstallPath, err)
	}
	fmt.Printf("helper установлен: %s\n", helperInstallPath)

	// Записываем разрешённый UID.
	if uid != 0 {
		if err := writeAllowedUIDs(uid); err != nil {
			fmt.Fprintf(os.Stderr, "предупреждение: не удалось записать UID %d: %v\n", uid, err)
		}
	}

	// Кладём plist.
	if err := writeFileAtomic(plistPath, []byte(plistContent), 0o644); err != nil {
		return fmt.Errorf("установка %s: %w", plistPath, err)
	}
	fmt.Printf("plist установлен: %s\n", plistPath)

	if err := restartDaemon(); err != nil {
		return err
	}
	fmt.Println("демон установлен и запущен:", daemonLabel)
	return nil
}

// uninstallSelf останавливает и удаляет демон, helper и plist.
func uninstallSelf() error {
	if os.Geteuid() != 0 {
		return fmt.Errorf("нужны права root")
	}
	_, _ = run("launchctl", "bootout", "system/"+daemonLabel)
	_ = os.Remove(plistPath)
	_ = os.Remove(helperInstallPath)
	_ = os.Remove(socketPath)
	fmt.Println("демон удалён")
	return nil
}

// restartDaemon перезагружает демон через launchctl: снимает прежний (если был)
// и загружает заново. Не критично, если bootout падает — демона могло не быть.
func restartDaemon() error {
	_, _ = run("launchctl", "bootout", "system/"+daemonLabel)
	if _, err := run("launchctl", "bootstrap", "system", plistPath); err != nil {
		return fmt.Errorf("не удалось загрузить демон: %w", err)
	}
	_, _ = run("launchctl", "kickstart", "-k", "system/"+daemonLabel)
	return nil
}

// parseUIDArg достаёт `--uid <n>` из аргументов — реализация в protocol.go
// (общая, тестируемая на любой платформе).

// writeFileAtomic пишет файл через temp+rename.
func writeFileAtomic(path string, data []byte, mode os.FileMode) error {
	tmp := path + ".new"
	if err := os.WriteFile(tmp, data, mode); err != nil {
		return err
	}
	if err := os.Chmod(tmp, mode); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return nil
}
