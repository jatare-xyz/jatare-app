//go:build darwin

/* SPDX-License-Identifier: MIT
 *
 * Jatare: режим launchd-демона helper'а туннеля для macOS.
 *
 * Демон (`xyz.jatare.helper`, root) запускается launchd, живёт постоянно и
 * слушает Unix-сокет `/var/run/jatare/tunnel.sock`. Приложение (GUI)
 * подключается к сокету от имени пользователя и говорит по тому же построчному
 * JSON-протоколу, что и в режиме stdin/stdout (`up`/`down`/`stats`/`state`/
 * `quit`).
 *
 * Доступ решает `getpeereid(2)`: демон читает UID подключающегося процесса
 * (credentials ядра, подделать нельзя) и сверяет его со списком разрешённых
 * UID, записанным при установке. Так «без пароля» работает для владельца, но не
 * «для всех». Сам файл сокета доступен на подключение всем (0666) — отказ
 * выдаёт демон.
 *
 * На SIGTERM/SIGINT (остановка launchd) туннель аккуратно опускается.
 */

package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"log"
	"net"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"

	"golang.org/x/sys/unix"
)

const (
	// Каталог времени выполнения. launchd его не создаёт — создаём сами.
	runtimeDir = "/var/run/jatare"

	// Unix-сокет демона. Права 0666 — подключиться может любой локальный
	// пользователь, но демон пустит только тех, чей UID в списке разрешённых.
	socketPath = runtimeDir + "/tunnel.sock"

	// Файл со списком разрешённых UID (по одному в строке). Пишется при
	// установке из UID установившего пользователя. Читается на каждое
	// подключение — правка не требует перезапуска демона.
	allowedUIDsPath = "/etc/jatare/allowed-uids"

	socketMode = 0o666
)

// allowedUIDsFile — путь к списку разрешённых UID (переменная для тестов).
var allowedUIDsFile = allowedUIDsPath

// daemon держит туннель и обслуживает подключения к сокету.
type daemon struct {
	tunnel *tunnel
}

// runDaemon — точка входа режима `daemon`.
func runDaemon() error {
	if os.Geteuid() != 0 {
		return fmt.Errorf("демон нужно запускать от root (launchd)")
	}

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

	if err := os.Chmod(socketPath, socketMode); err != nil {
		return fmt.Errorf("chmod %s: %w", socketPath, err)
	}

	d := &daemon{tunnel: &tunnel{}}
	defer d.tunnel.down()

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

	go func() {
		<-stop
		_ = listener.Close()
	}()

	log.Printf("демон запущен, сокет %s", socketPath)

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
	if !uidAllowed(uid) {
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
func uidAllowed(uid uint32) bool {
	if uid == 0 {
		return true
	}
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

// peerUID читает UID подключающегося процесса через getpeereid(2) —
// аналог SO_PEERCRED на Linux. Ядро отдаёт credentials, подделать нельзя.
func peerUID(conn net.Conn) (uint32, error) {
	unixConn, ok := conn.(*net.UnixConn)
	if !ok {
		return 0, fmt.Errorf("соединение не Unix")
	}
	raw, err := unixConn.SyscallConn()
	if err != nil {
		return 0, err
	}
	var (
		xucred  *unix.Xucred
		sockErr error
	)
	err = raw.Control(func(fd uintptr) {
		xucred, sockErr = unix.GetsockoptXucred(int(fd), unix.SOL_LOCAL, unix.LOCAL_PEERCRED)
	})
	if err != nil {
		return 0, err
	}
	if sockErr != nil {
		return 0, sockErr
	}
	return xucred.Uid, nil
}

// replyTo отвечает клиенту одним сообщением (для отказов до входа в цикл).
func replyTo(conn net.Conn, r response) {
	data, _ := json.Marshal(r)
	_, _ = conn.Write(append(data, '\n'))
}

// writeAllowedUIDs записывает список разрешённых UID (при установке).
// Дополняет существующие записи, не дублирует.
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
	sortNumeric(lines)

	content := strings.Join(lines, "\n") + "\n"
	tmp := allowedUIDsFile + ".new"
	if err := os.WriteFile(tmp, []byte(content), 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, allowedUIDsFile)
}

// sortNumeric сортирует строки-числа по возрастанию (список UID короткий).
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
