/* SPDX-License-Identifier: MIT
 *
 * Тесты helper'а: протокол демона и доступ по SO_PEERCRED.
 *
 * Тесты не поднимают настоящий туннель (для этого нужны root и TUN): они
 * проверяют разбор команд, список разрешённых UID и то, что чужой UID
 * отсекается ещё до обработки команд.
 */

package main

import (
	"bufio"
	"encoding/json"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"testing"
)

// startTestDaemon поднимает демон на временном сокете со своим списком UID.
// Возвращает путь к сокету и функцию очистки.
func startTestDaemon(t *testing.T, allowed string) (string, func()) {
	t.Helper()

	dir := t.TempDir()
	sock := filepath.Join(dir, "tunnel.sock")

	uidFile := filepath.Join(dir, "allowed-uids")
	if allowed != "" {
		if err := os.WriteFile(uidFile, []byte(allowed), 0o644); err != nil {
			t.Fatalf("write uid file: %v", err)
		}
	}
	oldUIDFile := allowedUIDsFile
	allowedUIDsFile = uidFile

	listener, err := net.Listen("unix", sock)
	if err != nil {
		t.Fatalf("listen: %v", err)
	}

	d := &daemon{tunnel: &tunnel{}}
	done := make(chan struct{})
	go func() {
		defer close(done)
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			go d.serveConn(conn)
		}
	}()

	cleanup := func() {
		allowedUIDsFile = oldUIDFile
		_ = listener.Close()
		<-done
	}
	return sock, cleanup
}

// send читает один ответ на одну отправленную команду.
func send(t *testing.T, conn net.Conn, command map[string]any) map[string]any {
	t.Helper()
	data, _ := json.Marshal(command)
	if _, err := conn.Write(append(data, '\n')); err != nil {
		t.Fatalf("write: %v", err)
	}
	reader := bufio.NewReader(conn)
	line, err := reader.ReadBytes('\n')
	if err != nil {
		t.Fatalf("read: %v", err)
	}
	var reply map[string]any
	if err := json.Unmarshal(line, &reply); err != nil {
		t.Fatalf("unmarshal %q: %v", line, err)
	}
	return reply
}

func TestDaemonStateCommand(t *testing.T) {
	uid := os.Getuid()
	sock, cleanup := startTestDaemon(t, strconv.Itoa(uid)+"\n")
	defer cleanup()

	conn, err := net.Dial("unix", sock)
	if err != nil {
		t.Fatalf("dial: %v", err)
	}
	defer conn.Close()

	reply := send(t, conn, map[string]any{"cmd": "state"})
	if reply["ok"] != true {
		t.Fatalf("ожидался ok=true, получено %v", reply)
	}
	if reply["state"] != "down" {
		t.Fatalf("ожидался state=down, получено %v", reply["state"])
	}
}

func TestDaemonRejectsUnknownCommand(t *testing.T) {
	uid := os.Getuid()
	sock, cleanup := startTestDaemon(t, strconv.Itoa(uid)+"\n")
	defer cleanup()

	conn, err := net.Dial("unix", sock)
	if err != nil {
		t.Fatalf("dial: %v", err)
	}
	defer conn.Close()

	reply := send(t, conn, map[string]any{"cmd": "frobnicate"})
	if reply["ok"] != false {
		t.Fatalf("ожидался ok=false, получено %v", reply)
	}
}

func TestDaemonRejectsInvalidJSON(t *testing.T) {
	uid := os.Getuid()
	sock, cleanup := startTestDaemon(t, strconv.Itoa(uid)+"\n")
	defer cleanup()

	conn, err := net.Dial("unix", sock)
	if err != nil {
		t.Fatalf("dial: %v", err)
	}
	defer conn.Close()

	if _, err := conn.Write([]byte("not json\n")); err != nil {
		t.Fatalf("write: %v", err)
	}
	reader := bufio.NewReader(conn)
	line, err := reader.ReadBytes('\n')
	if err != nil {
		t.Fatalf("read: %v", err)
	}
	var reply map[string]any
	if err := json.Unmarshal(line, &reply); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if reply["ok"] != false {
		t.Fatalf("ожидался ok=false, получено %v", reply)
	}
}

func TestDaemonRejectsDisallowedUID(t *testing.T) {
	// Разрешён заведомо не наш UID: подключение должно быть отклонено.
	sock, cleanup := startTestDaemon(t, "4294967290\n")
	defer cleanup()

	conn, err := net.Dial("unix", sock)
	if err != nil {
		t.Fatalf("dial: %v", err)
	}
	defer conn.Close()

	reader := bufio.NewReader(conn)
	line, err := reader.ReadBytes('\n')
	if err != nil {
		t.Fatalf("read: %v", err)
	}
	var reply map[string]any
	if err := json.Unmarshal(line, &reply); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if reply["ok"] != false {
		t.Fatalf("ожидался отказ ok=false, получено %v", reply)
	}
}

func TestUIDAllowed(t *testing.T) {
	dir := t.TempDir()
	uidFile := filepath.Join(dir, "allowed-uids")
	os.WriteFile(uidFile, []byte("# комментарий\n1000\n1001\n"), 0o644)

	old := allowedUIDsFile
	allowedUIDsFile = uidFile
	defer func() { allowedUIDsFile = old }()

	d := &daemon{}
	if !d.uidAllowed(1000) {
		t.Error("UID 1000 должен быть разрешён")
	}
	if !d.uidAllowed(1001) {
		t.Error("UID 1001 должен быть разрешён")
	}
	if d.uidAllowed(1002) {
		t.Error("UID 1002 не должен быть разрешён")
	}
	if !d.uidAllowed(0) {
		t.Error("root всегда разрешён")
	}
}

func TestUIDAllowedWithoutFile(t *testing.T) {
	old := allowedUIDsFile
	allowedUIDsFile = filepath.Join(t.TempDir(), "missing")
	defer func() { allowedUIDsFile = old }()

	d := &daemon{}
	if !d.uidAllowed(0) {
		t.Error("root всегда разрешён")
	}
	if d.uidAllowed(1000) {
		t.Error("без файла обычный UID не должен быть разрешён")
	}
}

func TestWriteAllowedUIDsDeduplicates(t *testing.T) {
	dir := t.TempDir()
	old := allowedUIDsFile
	allowedUIDsFile = filepath.Join(dir, "allowed-uids")
	defer func() { allowedUIDsFile = old }()

	if err := writeAllowedUIDs(1000); err != nil {
		t.Fatalf("writeAllowedUIDs: %v", err)
	}
	if err := writeAllowedUIDs(1000, 1001); err != nil {
		t.Fatalf("writeAllowedUIDs: %v", err)
	}

	data, _ := os.ReadFile(allowedUIDsFile)
	want := "1000\n1001\n"
	if string(data) != want {
		t.Fatalf("ожидалось %q, получено %q", want, string(data))
	}
}
