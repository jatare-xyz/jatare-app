//go:build windows

/* SPDX-License-Identifier: MIT
 *
 * Jatare: режим службы Windows helper'а туннеля.
 *
 * Служба (`jatare-helper`, LocalSystem, автозапуск) живёт постоянно и слушает
 * Unix-сокет `%ProgramData%\Jatare\tunnel.sock`. GUI подключается к сокету от
 * имени обычного пользователя — **пароль не спрашивается**.
 *
 * Windows 10 (сборка 17063+) поддерживает AF_UNIX-сокеты, а Go — пакет
 * `net` с сетью `unix`; это позволяет переиспользовать ровно тот же транспорт
 * и протокол, что и на Linux, без правки Dart-клиента.
 *
 * Доступ: сам файл сокета создаётся с DACL, разрешающей всем пользователям
 * (`WinWorldSid`) подключение, но не запись/удаление; содержимое сокета —
 * построчный JSON. Туннель всё равно один на систему: команды сериализуются
 * мьютексом внутри tunnel.
 */

package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"log"
	"net"
	"os"
	"path/filepath"
	"sync"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/svc"
)

const (
	// Каталог данных службы (доступен на чтение всем): сокет и лог.
	dataDirName = "Jatare"
	socketName  = "tunnel.sock"
)

// serviceName — имя службы в SCM.
const serviceName = "jatare-helper"

// dataDir возвращает каталог данных (`%ProgramData%\Jatare`).
func dataDir() string {
	base := os.Getenv("ProgramData")
	if base == "" {
		base = `C:\ProgramData`
	}
	return filepath.Join(base, dataDirName)
}

// socketPath — путь Unix-сокета службы.
func socketPath() string {
	return filepath.Join(dataDir(), socketName)
}

// jatareService реализует svc.Handler.
type jatareService struct {
	tunnel *tunnel

	mu       sync.Mutex
	listener net.Listener
	stopped  chan struct{}
}

// Execute — цикл службы: поднимаем сокет, обслуживаем подключения, ждём Stop.
func (s *jatareService) Execute(args []string, r <-chan svc.ChangeRequest, changes chan<- svc.Status) (svcSpecificEC bool, exitCode uint32) {
	const accepted = svc.AcceptStop | svc.AcceptShutdown
	changes <- svc.Status{State: svc.StartPending}

	if s.tunnel == nil {
		s.tunnel = &tunnel{}
	}
	s.stopped = make(chan struct{})

	if err := s.startListener(); err != nil {
		log.Printf("не удалось открыть сокет: %v", err)
		return true, 1
	}
	defer s.shutdown()

	changes <- svc.Status{State: svc.Running, Accepts: accepted}
	log.Printf("служба запущена, сокет %s", socketPath())

	for {
		c := <-r
		switch c.Cmd {
		case svc.Interrogate:
			changes <- c.CurrentStatus
		case svc.Stop, svc.Shutdown:
			log.Printf("остановка службы")
			changes <- svc.Status{State: svc.StopPending}
			return false, 0
		}
	}
}

// startListener открывает Unix-сокет и запускает обслуживание подключений.
func (s *jatareService) startListener() error {
	if err := os.MkdirAll(dataDir(), 0o755); err != nil {
		return fmt.Errorf("каталог %s: %w", dataDir(), err)
	}
	path := socketPath()

	// Снимаем «протухший» сокет от прошлого запуска. На Windows AF_UNIX-сокет —
	// это reparse-точка, и Go не всегда помечает её как ModeSocket, поэтому
	// просто пытаемся удалить уже существующий путь.
	if _, err := os.Stat(path); err == nil {
		if err := os.Remove(path); err != nil {
			return fmt.Errorf("не удалось убрать старый сокет %s: %w", path, err)
		}
	}

	listener, err := net.Listen("unix", path)
	if err != nil {
		return fmt.Errorf("не удалось открыть сокет %s: %w", path, err)
	}

	// Разрешаем подключение всем пользователям (доступ к самому туннелю
	// сериализуется и не даёт выйти за пределы VPN-конфига).
	if err := allowAllOnSocket(path); err != nil {
		log.Printf("предупреждение: не удалось выставить права на сокет: %v", err)
	}

	s.mu.Lock()
	s.listener = listener
	s.mu.Unlock()

	go s.acceptLoop(listener)
	return nil
}

// shutdown закрывает слушатель, ждёт завершения обслуживающих горутин и
// опускает туннель.
func (s *jatareService) shutdown() {
	s.mu.Lock()
	listener := s.listener
	s.listener = nil
	s.mu.Unlock()

	if listener != nil {
		_ = listener.Close()
	}
	if s.stopped != nil {
		<-s.stopped
	}
	s.tunnel.down()
}

// acceptLoop принимает подключения и обслуживает каждое в отдельной горутине.
func (s *jatareService) acceptLoop(listener net.Listener) {
	defer close(s.stopped)
	var wg sync.WaitGroup
	defer wg.Wait()

	for {
		conn, err := listener.Accept()
		if err != nil {
			return
		}
		wg.Add(1)
		go func(c net.Conn) {
			defer wg.Done()
			s.serveConn(c)
		}(conn)
	}
}

// serveConn обслуживает одно подключение построчным JSON-протоколом.
func (s *jatareService) serveConn(conn net.Conn) {
	defer conn.Close()

	scanner := bufio.NewScanner(conn)
	scanner.Buffer(make([]byte, 0, 64*1024), 1024*1024)
	writer := bufio.NewWriter(conn)

	reply := func(r response) {
		data, _ := json.Marshal(r)
		writer.Write(data)
		writer.WriteByte('\n')
		writer.Flush()
	}

	for scanner.Scan() {
		line := scanner.Bytes()
		if len(line) == 0 {
			continue
		}
		var req request
		if err := json.Unmarshal(line, &req); err != nil {
			reply(response{OK: false, Error: "неверная команда: " + err.Error()})
			continue
		}
		if !handleCommand(s.tunnel, &req, reply) {
			return
		}
	}
}

// runService запускает helper как службу Windows.
func runService() error {
	// Служба не имеет консоли, и stderr отбрасывается — без файла лога сбой
	// запуска (например, занятый сокет) неотлаживаем. Пишем в
	// %ProgramData%\Jatare\helper.log (best-effort: при ошибке остаётся stderr).
	setupServiceLog()
	return svc.Run(serviceName, &jatareService{tunnel: &tunnel{}})
}

// setupServiceLog направляет лог службы в файл `%ProgramData%\Jatare\helper.log`.
func setupServiceLog() {
	dir := dataDir()
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return
	}
	f, err := os.OpenFile(filepath.Join(dir, "helper.log"),
		os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644)
	if err != nil {
		return
	}
	log.SetOutput(f)
}

// allowAllOnSocket выставляет на файл сокета DACL, разрешающую всем
// аутентифицированным пользователям подключаться (generic read/write), но не
// менять права и не удалять объект.
func allowAllOnSocket(path string) error {
	// SDDL: Everyone (WD) — чтение/запись (для подключения к сокету),
	// SYSTEM (SY) и Administrators (BA) — полный доступ.
	const sddl = "D:(A;;GRGW;;;WD)(A;;GA;;;SY)(A;;GA;;;BA)"
	sd, err := windows.SecurityDescriptorFromString(sddl)
	if err != nil {
		return err
	}
	dacl, _, err := sd.DACL()
	if err != nil {
		return err
	}
	return windows.SetNamedSecurityInfo(
		path,
		windows.SE_FILE_OBJECT,
		windows.DACL_SECURITY_INFORMATION|windows.PROTECTED_DACL_SECURITY_INFORMATION,
		nil, nil, dacl, nil,
	)
}
