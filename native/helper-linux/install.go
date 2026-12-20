/* SPDX-License-Identifier: MIT
 *
 * Jatare: установка helper'а, polkit-политики и systemd-сервиса.
 *
 * Две подкоманды:
 *   install-helper   — самоустановка (AppImage): копирует себя, политику и
 *                      systemd-юнит, записывает разрешённый UID, включает
 *                      сервис. Запускается через pkexec (root).
 *   install-service  — для пакетов: ставит только systemd-юнит и включает
 *                      сервис (helper и политика уже разложены пакетом).
 *
 * Всё идемпотентно: повторный запуск обновляет файлы и перезапускает сервис.
 */

package main

import (
	_ "embed"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
)

// Встроенный systemd-юнит — чтобы install-helper работал у AppImage, где рядом
// с бинарём нет системных файлов.
//
//go:embed jatare-helper.service
var systemdUnit []byte

const (
	// Куда systemd ставит юнит для системных сервисов.
	systemdUnitDir  = "/usr/lib/systemd/system"
	systemdUnitName = "jatare-helper.service"
	serviceName     = "jatare-helper"
)

// installSelf устанавливает helper, polkit-политику и systemd-сервис в
// систему. Запускается через pkexec (уже от root) при первом старте AppImage:
// сам AppImage живёт по временному пути, а pkexec требует стабильный путь для
// аннотации exec.path в политике. Пакеты (.deb/.rpm/pacman) кладут helper туда
// же напрямую и зовут install-service (без копирования себя).
func installSelf() error {
	if os.Geteuid() != 0 {
		return fmt.Errorf("нужны права root")
	}
	self, err := os.Executable()
	if err != nil {
		return fmt.Errorf("не удалось определить путь к себе: %w", err)
	}

	target := filepath.Join(installDir, helperName)
	if err := os.MkdirAll(installDir, 0o755); err != nil {
		return fmt.Errorf("каталог %s: %w", installDir, err)
	}

	// Копируем себя (а не создаём симлинк): pkexec должен видеть обычный файл,
	// которым не владеет непривилегированный пользователь. Пишем во временный
	// файл и переименовываем — так замена не падает с «text file busy», даже
	// если helper запущен из целевого пути (пакетная установка).
	data, err := os.ReadFile(self)
	if err != nil {
		return fmt.Errorf("чтение helper'а: %w", err)
	}
	if err := writeFileAtomic(target, data, installMode); err != nil {
		return fmt.Errorf("установка %s: %w", target, err)
	}
	fmt.Printf("helper установлен: %s\n", target)

	if err := installPolicy(); err != nil {
		return err
	}

	// UID установившего пользователя (pkexec выставляет PKEXEC_UID).
	if uid, ok := installerUID(); ok {
		if err := writeAllowedUIDs(uid); err != nil {
			fmt.Fprintf(os.Stderr, "предупреждение: не удалось записать UID %d: %v\n", uid, err)
		} else {
			fmt.Printf("разрешён UID: %d\n", uid)
		}
	} else {
		fmt.Fprintln(os.Stderr, "предупреждение: не удалось определить UID установившего пользователя")
	}

	return installServiceFiles()
}

// installServiceOnly ставит systemd-юнит и включает сервис, не копируя helper
// (пакетная установка: файлы уже на месте).
func installServiceOnly() error {
	if os.Geteuid() != 0 {
		return fmt.Errorf("нужны права root")
	}
	if _, err := os.Stat(filepath.Join(installDir, helperName)); err != nil {
		return fmt.Errorf("helper не найден в %s — сначала установите пакет", installDir)
	}
	if uid, ok := installerUID(); ok {
		if err := writeAllowedUIDs(uid); err != nil {
			fmt.Fprintf(os.Stderr, "предупреждение: не удалось записать UID %d: %v\n", uid, err)
		} else {
			fmt.Printf("разрешён UID: %d\n", uid)
		}
	}
	return installServiceFiles()
}

// installPolicy кладёт polkit-политику (fallback-путь через pkexec).
func installPolicy() error {
	if err := os.MkdirAll(policyDir, 0o755); err != nil {
		return fmt.Errorf("каталог %s: %w", policyDir, err)
	}
	policyPath := filepath.Join(policyDir, policyName)
	if err := os.WriteFile(policyPath, polkitPolicy, 0o644); err != nil {
		return fmt.Errorf("запись %s: %w", policyPath, err)
	}
	if err := os.Chmod(policyPath, 0o644); err != nil {
		return fmt.Errorf("chmod %s: %w", policyPath, err)
	}
	fmt.Printf("политика установлена: %s\n", policyPath)
	return nil
}

// installServiceFiles кладёт systemd-юнит, перечитывает конфиг и включает
// сервис. На системах без systemd просто предупреждаем (fallback — pkexec).
func installServiceFiles() error {
	if !systemdAvailable() {
		fmt.Fprintln(os.Stderr, "предупреждение: systemd не обнаружен — сервис не включён (будет путь через pkexec)")
		return nil
	}

	if err := os.MkdirAll(systemdUnitDir, 0o755); err != nil {
		return fmt.Errorf("каталог %s: %w", systemdUnitDir, err)
	}
	unitPath := filepath.Join(systemdUnitDir, systemdUnitName)
	if err := os.WriteFile(unitPath, systemdUnit, 0o644); err != nil {
		return fmt.Errorf("запись %s: %w", unitPath, err)
	}
	if err := os.Chmod(unitPath, 0o644); err != nil {
		return fmt.Errorf("chmod %s: %w", unitPath, err)
	}
	fmt.Printf("юнит установлен: %s\n", unitPath)

	ctl := systemctlPath()
	if out, err := run(ctl, "daemon-reload"); err != nil {
		fmt.Fprintf(os.Stderr, "systemctl daemon-reload: %v (%s)\n", err, out)
	}
	// enable --now: и автозапуск при загрузке, и запуск сейчас.
	if out, err := run(ctl, "enable", "--now", serviceName+".service"); err != nil {
		// Сервис мог уже быть запущен — пробуем перезапустить, чтобы подхватить
		// обновлённый helper/юнит.
		if out2, err2 := run(ctl, "restart", serviceName+".service"); err2 != nil {
			return fmt.Errorf("systemctl enable --now: %v (%s)", err2, out2)
		}
		fmt.Fprintf(os.Stderr, "systemctl enable --now: %v (%s), выполнен restart\n", err, out)
	}
	fmt.Printf("сервис включён: %s.service\n", serviceName)
	return nil
}

// installerUID определяет UID пользователя, запустившего установку (через
// pkexec или sudo).
func installerUID() (uint32, bool) {
	for _, name := range []string{"PKEXEC_UID", "SUDO_UID"} {
		if v := os.Getenv(name); v != "" {
			if uid, err := strconv.ParseUint(v, 10, 32); err == nil {
				return uint32(uid), true
			}
		}
	}
	return 0, false
}

// writeFileAtomic пишет файл через temp+rename (без «text file busy»).
func writeFileAtomic(path string, data []byte, mode os.FileMode) error {
	tmp := path + ".new"
	if err := os.WriteFile(tmp, data, mode); err != nil {
		return err
	}
	if err := os.Chmod(tmp, mode); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	if err := os.Chown(tmp, 0, 0); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return nil
}
