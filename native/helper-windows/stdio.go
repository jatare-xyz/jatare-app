//go:build windows

/* SPDX-License-Identifier: MIT
 *
 * Jatare: режим stdin/stdout helper'а (Windows) — для отладки и ручных проверок.
 *
 * Тот же построчный JSON-протокол, что и у службы, но транспорт — stdin/stdout.
 * Туннель живёт, пока открыт stdin: закрытие потока (приложение упало) —
 * helper получает EOF и сворачивает туннель.
 */

package main

import (
	"bufio"
	"encoding/json"
	"os"
)

func runStdio() {
	t := &tunnel{}
	defer t.down()

	scanner := bufio.NewScanner(os.Stdin)
	scanner.Buffer(make([]byte, 0, 64*1024), 1024*1024)
	out := bufio.NewWriter(os.Stdout)

	reply := func(r response) {
		data, _ := json.Marshal(r)
		out.Write(data)
		out.WriteByte('\n')
		out.Flush()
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
		if !handleCommand(t, &req, reply) {
			return
		}
	}
	t.down()
}

// handleCommand выполняет одну команду. Возвращает false, если нужно завершить
// сессию (команда `quit`).
func handleCommand(t *tunnel, req *request, reply func(response)) bool {
	switch req.Cmd {
	case "up":
		if err := t.up(req); err != nil {
			reply(response{OK: false, Error: err.Error()})
			return true
		}
		reply(response{OK: true, State: "up", SessionName: t.session(), TunnelAddress: t.address()})
	case "down":
		t.down()
		reply(response{OK: true, State: "down"})
	case "stats":
		rx, tx, hs := t.stats()
		reply(response{OK: true, RxBytes: rx, TxBytes: tx, LastHandshakeMs: hs})
	case "state":
		reply(response{OK: true, State: t.state(), SessionName: t.session(), TunnelAddress: t.address()})
	case "quit":
		t.down()
		reply(response{OK: true})
		return false
	default:
		reply(response{OK: false, Error: "неизвестная команда: " + req.Cmd})
	}
	return true
}
