//go:build windows

/* SPDX-License-Identifier: MIT
 *
 * Jatare: установка и удаление службы helper'а туннеля для Windows.
 *
 * `install-service` (нужны права администратора):
 *   * копирует helper в стабильный системный путь
 *     `%ProgramFiles%\Jatare\jatare-helper.exe` (pkexec-аналог: привилегированный
 *     бинарник не должен лежать по временному пути);
 *   * создаёт/обновляет службу `jatare-helper` (LocalSystem, автозапуск);
 *   * запускает её.
 *
 * Вызывается GUI через UAC-повышение (ShellExecuteEx с verb=runas) один раз
 * за установку. Дальше служба уже принимает подключения к сокету без пароля.
 */

package main

import (
	"fmt"
	"os"
	"path/filepath"
	"time"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/svc"
	"golang.org/x/sys/windows/svc/mgr"
)

const (
	serviceDisplayName = "Jatare VPN Helper"
	serviceDescription = "Привилегированный помощник туннеля Jatare (AmneziaWG)."
	installDirName     = "Jatare"
	helperExeName      = "jatare-helper.exe"
	wintunDLLName      = "wintun.dll"
)

// installDir — каталог установки helper'а (`%ProgramFiles%\Jatare`).
func installDir() string {
	base := os.Getenv("ProgramFiles")
	if base == "" {
		base = `C:\Program Files`
	}
	return filepath.Join(base, installDirName)
}

// installedHelperPath — стабильный путь helper'а после установки.
func installedHelperPath() string {
	return filepath.Join(installDir(), helperExeName)
}

// installService копирует себя в системный путь и создаёт/обновляет службу.
func installService() error {
	if !isElevated() {
		return fmt.Errorf("нужны права администратора")
	}

	self, err := os.Executable()
	if err != nil {
		return fmt.Errorf("не удалось определить путь к себе: %w", err)
	}

	target := installedHelperPath()
	if err := os.MkdirAll(installDir(), 0o755); err != nil {
		return fmt.Errorf("каталог %s: %w", installDir(), err)
	}

	// Копируем себя (а не симлинк): служба должна запускаться со стабильного
	// пути, которым не владеет непривилегированный пользователь. Пишем через
	// временный файл и переименовываем — так замена не падает, если helper уже
	// запущен из целевого пути.
	if !samePath(self, target) {
		data, err := os.ReadFile(self)
		if err != nil {
			return fmt.Errorf("чтение helper'а: %w", err)
		}
		if err := writeFileAtomic(target, data, 0o755); err != nil {
			return fmt.Errorf("установка %s: %w", target, err)
		}
		fmt.Printf("helper установлен: %s\n", target)
	}

	// Рядом с helper'ом должна лежать wintun.dll — иначе ядро не загрузит
	// драйвер TUN. Копируем её из каталога, откуда запущен установщик.
	if err := installWintun(self); err != nil {
		return err
	}

	if err := ensureService(target); err != nil {
		return err
	}
	fmt.Println("служба установлена и запущена:", serviceName)
	return nil
}

// installWintun копирует wintun.dll рядом с helper'ом в системный каталог.
func installWintun(selfPath string) error {
	src := filepath.Join(filepath.Dir(selfPath), wintunDLLName)
	if _, err := os.Stat(src); err != nil {
		// Нет исходника — возможно, уже установлена в системный каталог.
		if _, err := os.Stat(filepath.Join(installDir(), wintunDLLName)); err == nil {
			return nil
		}
		return fmt.Errorf("не найден %s рядом с helper'ом", wintunDLLName)
	}
	data, err := os.ReadFile(src)
	if err != nil {
		return fmt.Errorf("чтение %s: %w", wintunDLLName, err)
	}
	target := filepath.Join(installDir(), wintunDLLName)
	if err := writeFileAtomic(target, data, 0o644); err != nil {
		return fmt.Errorf("установка %s: %w", target, err)
	}
	fmt.Printf("драйвер установлен: %s\n", target)
	return nil
}

// ensureService создаёт или обновляет службу и запускает её.
func ensureService(exePath string) error {
	m, err := mgr.Connect()
	if err != nil {
		return fmt.Errorf("не удалось подключиться к SCM: %w", err)
	}
	defer m.Disconnect()

	// ImagePath обязан включать аргумент `service`: SCM запускает helper без
	// него, и тот уходит в отладочный режим stdin/stdout вместо службы. Именно
	// так ломался MSI до исправления — служба устанавливалась, но не отвечала.
	// Задаём путь и здесь, чтобы UpdateConfig приводил в порядок уже
	// установленную сломанную службу.
	binaryPath := fmt.Sprintf("\"%s\" service", exePath)

	cfg := mgr.Config{
		ServiceType:    windows.SERVICE_WIN32_OWN_PROCESS,
		StartType:      mgr.StartAutomatic,
		ErrorControl:   mgr.ErrorNormal,
		BinaryPathName: binaryPath,
		DisplayName:    serviceDisplayName,
		Description:    serviceDescription,
	}

	svcHandle, err := m.OpenService(serviceName)
	if err == nil {
		// Служба уже есть — обновляем конфигурацию и перезапускаем, чтобы
		// подхватить новый бинарник и починить ImagePath.
		defer svcHandle.Close()
		if err := svcHandle.UpdateConfig(cfg); err != nil {
			return fmt.Errorf("обновление конфигурации службы: %w", err)
		}
		_ = svcHandle.SetRecoveryActions(defaultRecoveryActions(), 0)
	} else {
		svcHandle, err = m.CreateService(serviceName, exePath, cfg, "service")
		if err != nil {
			return fmt.Errorf("создание службы: %w", err)
		}
		defer svcHandle.Close()
		_ = svcHandle.SetRecoveryActions(defaultRecoveryActions(), 0)
	}

	if err := restartService(svcHandle); err != nil {
		return err
	}
	return nil
}

// restartService запускает службу (перезапуская, если она уже запущена).
func restartService(s *mgr.Service) error {
	status, err := s.Query()
	if err == nil && status.State == svc.Running {
		if _, err := s.Control(svc.Stop); err != nil {
			return fmt.Errorf("остановка службы: %w", err)
		}
		waitForState(s, svc.Stopped)
	}
	if err := s.Start("service"); err != nil {
		return fmt.Errorf("запуск службы: %w", err)
	}
	return nil
}

// uninstallService останавливает и удаляет службу.
func uninstallService() error {
	if !isElevated() {
		return fmt.Errorf("нужны права администратора")
	}
	m, err := mgr.Connect()
	if err != nil {
		return fmt.Errorf("не удалось подключиться к SCM: %w", err)
	}
	defer m.Disconnect()

	s, err := m.OpenService(serviceName)
	if err != nil {
		fmt.Println("служба не установлена")
		return nil
	}
	defer s.Close()

	if status, err := s.Query(); err == nil && status.State == svc.Running {
		if _, err := s.Control(svc.Stop); err != nil {
			fmt.Fprintf(os.Stderr, "предупреждение: не удалось остановить службу: %v\n", err)
		} else {
			waitForState(s, svc.Stopped)
		}
	}
	if err := s.Delete(); err != nil {
		return fmt.Errorf("удаление службы: %w", err)
	}
	_ = os.Remove(socketPath())
	fmt.Println("служба удалена")
	return nil
}

// isElevated проверяет, запущен ли процесс с правами администратора.
func isElevated() bool {
	var sid *windows.SID
	err := windows.AllocateAndInitializeSid(
		&windows.SECURITY_NT_AUTHORITY, 2,
		windows.SECURITY_BUILTIN_DOMAIN_RID, windows.DOMAIN_ALIAS_RID_ADMINS,
		0, 0, 0, 0, 0, 0, &sid,
	)
	if err != nil {
		return false
	}
	defer windows.FreeSid(sid)
	token := windows.GetCurrentProcessToken()
	member, err := token.IsMember(sid)
	return err == nil && member
}

// samePath грубо сравнивает пути (регистронезависимо, как принято в Windows).
func samePath(a, b string) bool {
	return filepath.Clean(a) == filepath.Clean(b) ||
		equalFold(filepath.Clean(a), filepath.Clean(b))
}

func equalFold(a, b string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		ca, cb := a[i], b[i]
		if 'A' <= ca && ca <= 'Z' {
			ca += 'a' - 'A'
		}
		if 'A' <= cb && cb <= 'Z' {
			cb += 'a' - 'A'
		}
		if ca != cb {
			return false
		}
	}
	return true
}

// writeFileAtomic пишет файл через temp+rename.
func writeFileAtomic(path string, data []byte, mode os.FileMode) error {
	tmp := path + ".new"
	if err := os.WriteFile(tmp, data, mode); err != nil {
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return nil
}

// defaultRecoveryActions — перезапускать службу при сбое (как у WireGuard).
func defaultRecoveryActions() []mgr.RecoveryAction {
	return []mgr.RecoveryAction{
		{Type: mgr.ServiceRestart, Delay: 5 * time.Second},
		{Type: mgr.ServiceRestart, Delay: 10 * time.Second},
	}
}

// waitForState ждёт перехода службы в нужное состояние (недолго).
func waitForState(s *mgr.Service, want svc.State) {
	for i := 0; i < 100; i++ {
		status, err := s.Query()
		if err != nil || status.State == want {
			return
		}
		time.Sleep(100 * time.Millisecond)
	}
}
