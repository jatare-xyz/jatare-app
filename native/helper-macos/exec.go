//go:build darwin

/* SPDX-License-Identifier: MIT
 *
 * Jatare: мелкие платформенные обёртки helper'а для macOS.
 */

package main

import (
	"io"
	"os"
	"os/exec"
)

// execCommand создаёт команду (обёртка, чтобы tunnel.go не импортировал
// os/exec напрямую — так проще подменять в тестах при необходимости).
func execCommand(name string, args ...string) *exec.Cmd {
	return exec.Command(name, args...)
}

// stderrWriter — поток для диагностических сообщений (не критичных).
func stderrWriter() io.Writer {
	return os.Stderr
}
