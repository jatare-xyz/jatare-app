/* SPDX-License-Identifier: MIT
 *
 * Jatare: режим демона привилегированного helper'а для Linux.
 *
 * В этом режиме helper запускается системным сервисом systemd
 * (jatare-helper.service, root) и живёт постоянно, слушая Unix-сокет
 * /run/jatare/tunnel.sock. Приложение (GUI) подключается к сокету от имени
 * пользователя и говорит по тому же построчному JSON-протоколу, что и в
 * старом режиме stdin/stdout (`up`/`down`/`stats`/`state`/`quit`).
 *
 * Доступ решает SO_PEERCRED: демон читает UID подключающегося процесса
 * (credentials ядра, подделать нельзя) и сверяет его со списком разрешённых
 * UID, записанным при установке. Так «без пароля» работает для владельца, но
 * не «для всех» — сам файл сокета доступен на подключение всем (0666).
 *
 * Жизнью процесса управляет systemd: SIGINT/SIGTERM не завершают демон
 * немедленно, а аккуратно опускают туннель и выходят. На остановку сервиса и
 * на логаут/shutdown (через logind D-Bus) туннель опускается.
 */

package main

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/godbus/dbus/v5"
)

const (
	// Каталог времени выполнения: его создаёт systemd (RuntimeDirectory=jatare).
	// На случай запуска без systemd создаём сами.
	runtimeDir = "/run/jatare"

	// Unix-сокет демона. Права 0666 — подключиться может любой локальный
	// пользователь, но демон пустит только тех, чей UID в списке разрешённых.
	socketPath = runtimeDir + "/tunnel.sock"

	// Файл со списком разрешённых UID (по одному в строке). Пишется при
	// установке (install-helper/install-service) из UID установившего
	// пользователя. Читается на каждое подключение — правка не требует
	// перезапуска сервиса.
	allowedUIDsPath = "/etc/jatare/allowed-uids"

	socketMode = 0o666
)

// allowedUIDsFile — путь к списку разрешённых UID. Переменная (а не константа),
// чтобы тесты могли подставить временный файл.
var allowedUIDsFile = allowedUIDsPath

// daemon держит туннель и обслуживает подключения к сокету.
type daemon struct {
	tunnel *tunnel

	// uidMu защищает кэш разрешённых UID. Файл читается на каждое
	// подключение; кэш не нужен, но если файла нет — ведём себя консервативно
	// (никого не пускаем, кроме root).
	mu sync.Mutex
}

// runDaemon — точка входа режима `daemon`.
func runDaemon() error {
	if os.Geteuid() != 0 {
		return fmt.Errorf("демон нужно запускать от root (systemd)")
	}

	// Создаём каталог и снимаем «протухший» сокет от прошлого запуска.
	if err := os.MkdirAll(runtimeDir, 0o755); err != nil {
		return fmt.Errorf("каталог %s: %w", runtimeDir, err)
	}
	if fi, err := os.Stat(socketPath); err == nil {
		if fi.Mode()&os.ModeSocket != 0 {
			_ = os.Remove(socketPath)
		} else {
			return fmt.Errorf("%s существует и не является сокетом", socketPath)
		}
	}

	listener, err := net.Listen("unix", socketPath)
	if err != nil {
		return fmt.Errorf("не удалось открыть сокет %s: %w", socketPath, err)
	}
	defer listener.Close()

	// Права на сокет: подключение разрешено всем, доступ решает SO_PEERCRED.
	if err := os.Chmod(socketPath, socketMode); err != nil {
		return fmt.Errorf("chmod %s: %w", socketPath, err)
	}

	d := &daemon{tunnel: &tunnel{}}

	// Туннель опускается при выходе из демона (остановка сервиса, ошибка).
	defer d.tunnel.down()

	// systemd шлёт SIGTERM при остановке сервиса; на логаут/shutdown ловим
	// через logind (см. watchLogind). Оба пути опускают туннель.
	stop := make(chan struct{})
	var stopOnce sync.Once
	requestStop := func(reason string) {
		stopOnce.Do(func() {
			log.Printf("остановка: %s", reason)
			close(stop)
		})
	}

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)
	go func() {
		sig := <-sigCh
		requestStop("сигнал " + sig.String())
	}()

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go watchLogind(ctx, requestStop)

	// Закрываем слушатель при остановке — Accept разблокируется.
	go func() {
		<-stop
		cancel()
		_ = listener.Close()
	}()

	log.Printf("демон запущен, сокет %s", socketPath)

	// Каждое соединение обслуживаем отдельно; состояние туннеля защищено
	// мутексом внутри tunnel.
	var wg sync.WaitGroup
	for {
		conn, err := listener.Accept()
		if err != nil {
			select {
			case <-stop:
				wg.Wait()
				log.Printf("демон остановлен")
				return nil
			default:
			}
			// Временная ошибка Accept — продолжаем.
			if ne, ok := err.(net.Error); ok && ne.Timeout() {
				continue
			}
			return fmt.Errorf("Accept: %w", err)
		}

		wg.Add(1)
		go func(c net.Conn) {
			defer wg.Done()
			d.serveConn(c)
		}(conn)
	}
}

// serveConn проверяет UID клиента и обслуживает его команды.
func (d *daemon) serveConn(conn net.Conn) {
	defer conn.Close()

	uid, err := peerUID(conn)
	if err != nil {
		log.Printf("не удалось определить UID клиента: %v", err)
		return
	}
	if !d.uidAllowed(uid) {
		log.Printf("отказ в подключении: UID %d не разрешён", uid)
		replyTo(conn, response{OK: false, Error: "доступ запрещён"})
		return
	}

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
		if !d.handle(req, reply) {
			return
		}
	}
}

// handle выполняет одну команду. Возвращает false, если соединение нужно
// закрыть (команда `quit`).
func (d *daemon) handle(req request, reply func(response)) bool {
	switch req.Cmd {
	case "up":
		if err := d.tunnel.up(&req); err != nil {
			reply(response{OK: false, Error: err.Error()})
			return true
		}
		reply(response{OK: true, State: "up", SessionName: d.tunnel.session(), TunnelAddress: d.tunnel.address()})
	case "down":
		d.tunnel.down()
		reply(response{OK: true, State: "down"})
	case "stats":
		rx, tx, hs := d.tunnel.stats()
		reply(response{OK: true, RxBytes: rx, TxBytes: tx, LastHandshakeMs: hs})
	case "state":
		reply(response{OK: true, State: d.tunnel.state(), SessionName: d.tunnel.session(), TunnelAddress: d.tunnel.address()})
	case "quit":
		// В режиме демона `quit` (его шлёт GUI при выходе приложения)
		// опускает туннель: «Выход» в трее = отключить VPN.
		d.tunnel.down()
		reply(response{OK: true})
		return false
	default:
		reply(response{OK: false, Error: "неизвестная команда: " + req.Cmd})
	}
	return true
}

// uidAllowed сверяет UID клиента со списком разрешённых (файл
// allowedUIDsPath). Root разрешён всегда. Если файла нет — разрешён только
// root: так демон, поднятый вручную без установки, не пускает никого лишнего.
func (d *daemon) uidAllowed(uid uint32) bool {
	if uid == 0 {
		return true
	}
	d.mu.Lock()
	defer d.mu.Unlock()

	data, err := os.ReadFile(allowedUIDsFile)
	if err != nil {
		return false
	}
	want := strconv.FormatUint(uint64(uid), 10)
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		if line == want {
			return true
		}
	}
	return false
}

// peerUID читает UID подключающегося процесса через SO_PEERCRED — ядро
// отдаёт credentials, подделать их нельзя.
func peerUID(conn net.Conn) (uint32, error) {
	unixConn, ok := conn.(*net.UnixConn)
	if !ok {
		return 0, fmt.Errorf("соединение не Unix")
	}
	raw, err := unixConn.SyscallConn()
	if err != nil {
		return 0, err
	}
	var cred *syscall.Ucred
	var sockErr error
	err = raw.Control(func(fd uintptr) {
		cred, sockErr = syscall.GetsockoptUcred(int(fd), syscall.SOL_SOCKET, syscall.SO_PEERCRED)
	})
	if err != nil {
		return 0, err
	}
	if sockErr != nil {
		return 0, sockErr
	}
	return cred.Uid, nil
}

// replyTo отвечает клиенту одним сообщением (для отказов до входа в цикл).
func replyTo(conn net.Conn, r response) {
	data, _ := json.Marshal(r)
	_, _ = conn.Write(append(data, '\n'))
}

// watchLogind подписывается на сигналы logind (org.freedesktop.login1) и
// просит остановиться при завершении сеанса пользователя (SessionRemoved) и
// при подготовке системы к выключению/перезагрузке (PrepareForShutdown).
// Best-effort: если D-Bus/logind недоступен, просто ничего не делаем — демон
// всё равно опустит туннель при остановке сервиса.
func watchLogind(ctx context.Context, stop func(string)) {
	conn, err := dbus.SystemBus()
	if err != nil {
		log.Printf("logind: системный D-Bus недоступен: %v", err)
		return
	}
	defer conn.Close()

	// SessionRemoved(sessionId, sessionObject)
	if err := conn.AddMatchSignal(
		dbus.WithMatchInterface("org.freedesktop.login1.Manager"),
		dbus.WithMatchMember("SessionRemoved"),
	); err != nil {
		log.Printf("logind: подписка на SessionRemoved: %v", err)
	}
	// PrepareForShutdown(active)
	if err := conn.AddMatchSignal(
		dbus.WithMatchInterface("org.freedesktop.login1.Manager"),
		dbus.WithMatchMember("PrepareForShutdown"),
	); err != nil {
		log.Printf("logind: подписка на PrepareForShutdown: %v", err)
	}

	ch := make(chan *dbus.Signal, 16)
	conn.Signal(ch)

	for {
		select {
		case <-ctx.Done():
			return
		case sig := <-ch:
			if sig == nil {
				continue
			}
			switch sig.Name {
			case "org.freedesktop.login1.Manager.SessionRemoved":
				stop("logind: сеанс завершён (логаут)")
			case "org.freedesktop.login1.Manager.PrepareForShutdown":
				active := true
				if len(sig.Body) > 0 {
					if b, ok := sig.Body[0].(bool); ok {
						active = b
					}
				}
				if active {
					stop("logind: система завершает работу")
				}
			}
		}
	}
}

// writeAllowedUIDs записывает список разрешённых UID (используется при
// установке). Дополняет уже существующие записи, не дублирует.
func writeAllowedUIDs(uids ...uint32) error {
	if err := os.MkdirAll(filepath.Dir(allowedUIDsFile), 0o755); err != nil {
		return err
	}

	existing := map[string]bool{}
	if data, err := os.ReadFile(allowedUIDsFile); err == nil {
		for _, line := range strings.Split(string(data), "\n") {
			line = strings.TrimSpace(line)
			if line != "" {
				existing[line] = true
			}
		}
	}
	for _, uid := range uids {
		existing[strconv.FormatUint(uint64(uid), 10)] = true
	}

	lines := make([]string, 0, len(existing))
	for line := range existing {
		lines = append(lines, line)
	}
	// Стабильный порядок: числовая сортировка.
	sortNumeric(lines)

	content := strings.Join(lines, "\n") + "\n"
	tmp := allowedUIDsFile + ".new"
	if err := os.WriteFile(tmp, []byte(content), 0o644); err != nil {
		return err
	}
	if err := os.Chmod(tmp, 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, allowedUIDsFile)
}

// sortNumeric сортирует строки-числа по возрастанию (сортировка вставками —
// список UID короткий).
func sortNumeric(items []string) {
	for i := 1; i < len(items); i++ {
		for j := i; j > 0; j-- {
			a, errA := strconv.Atoi(items[j-1])
			b, errB := strconv.Atoi(items[j])
			if errA != nil || errB != nil || a <= b {
				break
			}
			items[j-1], items[j] = items[j], items[j-1]
		}
	}
}

// runningUnderSystemd сообщает, запущен ли процесс под systemd (по переменной
// окружения INVOCATION_ID или JOURNAL_STREAM). Нужно, чтобы понять, доступен
// ли systemctl для управления сервисом.
func systemctlPath() string {
	for _, p := range []string{"/usr/bin/systemctl", "/bin/systemctl"} {
		if _, err := os.Stat(p); err == nil {
			return p
		}
	}
	if p, err := exec.LookPath("systemctl"); err == nil {
		return p
	}
	return ""
}

// systemdAvailable сообщает, есть ли systemd как рабочий init (а не только
// бинарь systemctl, который бывает и на не-systemd системах).
func systemdAvailable() bool {
	if _, err := os.Stat("/run/systemd/system"); err != nil {
		return false
	}
	return systemctlPath() != ""
}

// waitSocketReady ждёт появления сокета демона (после `systemctl start`).
func waitSocketReady(timeout time.Duration) bool {
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if _, err := os.Stat(socketPath); err == nil {
			return true
		}
		time.Sleep(100 * time.Millisecond)
	}
	return false
}
