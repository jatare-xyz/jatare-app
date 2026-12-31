//go:build darwin

/* SPDX-License-Identifier: MIT
 *
 * Jatare: привилегированный helper туннеля для macOS.
 *
 * TUN-устройство (utun) и настройка маршрутов/DNS требуют прав root, поэтому
 * работа с туннелем вынесена в отдельный привилегированный процесс. Основной
 * режим — **launchd-демон** (`xyz.jatare.helper`, root), который живёт постоянно
 * и слушает Unix-сокет `/var/run/jatare/tunnel.sock`. GUI подключается к сокету
 * от имени обычного пользователя — пароль спрашивается только один раз, при
 * установке демона.
 *
 * Протокол обмена — построчный JSON (см. protocol.go), тот же, что у Linux- и
 * Windows-хелперов: up/down/stats/state/quit.
 *
 * Ядро туннеля — `amneziawg-go` (то же, что на Android/Linux/Windows), поэтому
 * все параметры обфускации AmneziaWG 3.1 работают как есть.
 *
 * Петля трафика к серверу исключается так же, как в `wg-quick` на macOS: перед
 * установкой маршрута по умолчанию на интерфейс туннеля ставим «пиновый»
 * host-маршрут к IP сервера через физический шлюз, а при опускании — снимаем.
 */

package main

import (
	"fmt"
	"net"
	"strconv"
	"strings"
	"sync"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

// tunnel — состояние поднятого туннеля.
type tunnel struct {
	mu sync.Mutex

	ifName string
	dev    *device.Device
	tunDev tun.Device

	// sessionName — подпись сервера, переданная GUI при `up`. Нужна, чтобы
	// после перезапуска GUI (а демон продолжает жить) восстановить подпись
	// активного сервера — иначе UI показал бы «Не подключено» без названия.
	sessionName string

	// tunnelAddress — IP-адрес интерфейса туннеля (`10.8.3.3/32`), переданный
	// GUI при `up`. Как и sessionName, восстанавливается после перезапуска GUI.
	tunnelAddress string

	// Маршруты/DNS, которые мы поставили, чтобы аккуратно снять их при `down`.
	routes    []string // маршруты, добавленные через интерфейс туннеля
	hostRoute string   // пиновый маршрут к IP сервера через физический шлюз
	dnsSet    bool
}

// run выполняет команду и возвращает объединённый вывод.
func run(name string, args ...string) (string, error) {
	cmd := execCommand(name, args...)
	out, err := cmd.CombinedOutput()
	text := strings.TrimSpace(string(out))
	if err != nil {
		if text == "" {
			text = err.Error()
		}
		return text, fmt.Errorf("%s %s: %s", name, strings.Join(args, " "), text)
	}
	return text, nil
}

// up поднимает туннель по конфигу из приложения.
func (t *tunnel) up(req *request) error {
	t.mu.Lock()
	defer t.mu.Unlock()

	if t.dev != nil {
		return fmt.Errorf("туннель уже поднят")
	}

	ifName := req.IfName
	if ifName == "" {
		ifName = "utun"
	}

	mtu := req.MTU
	if mtu <= 0 {
		mtu = 1280
	}

	tunDev, err := tun.CreateTUN(ifName, mtu)
	if err != nil {
		return fmt.Errorf("не удалось создать TUN: %w", err)
	}

	// На macOS имя utun выдаёт ядро (utun0, utun1, …), запрошенное имя — лишь
	// подсказка. Реальное имя берём у устройства.
	realName, err := tunDev.Name()
	if err != nil || realName == "" {
		realName = ifName
	}

	logger := device.NewLogger(device.LogLevelError, fmt.Sprintf("(%s) ", realName))
	dev := device.NewDevice(tunDev, conn.NewDefaultBind(), logger)

	config := req.Config
	if !strings.HasSuffix(config, "\n") {
		config += "\n"
	}
	if err := dev.IpcSet(config); err != nil {
		dev.Close()
		return fmt.Errorf("ядро отвергло конфиг: %w", err)
	}
	if err := dev.Up(); err != nil {
		dev.Close()
		return fmt.Errorf("не удалось поднять ядро: %w", err)
	}

	t.dev = dev
	t.tunDev = tunDev
	t.ifName = realName
	t.sessionName = req.SessionName
	t.tunnelAddress = firstAddress(req.Addresses)

	// Настраиваем интерфейс. При ошибке — сворачиваем всё, чтобы не оставить
	// половинчатое состояние.
	if err := t.configure(req, realName, mtu); err != nil {
		t.downLocked()
		return err
	}
	return nil
}

// configure настраивает адрес, MTU, маршруты и DNS на интерфейсе.
func (t *tunnel) configure(req *request, ifName string, mtu int) error {
	// Адрес и MTU. На macOS адрес задаётся через ifconfig, а не `ip addr`.
	// utun — point-to-point: у него «локальный» адрес (наш) и «удалённый»
	// (peer). AmneziaWG/WireGuard используют адрес из конфига как локальный;
	// peer выставляем в тот же адрес (сеть /32) — маршрутизацией управляем
	// вручную.
	first := firstAddress(req.Addresses)
	if first == "" {
		return fmt.Errorf("не задан адрес интерфейса туннеля")
	}
	local, _ := splitCIDR(first)
	if local == "" {
		return fmt.Errorf("некорректный адрес интерфейса: %s", first)
	}
	if err := t.ifconfig(ifName, local, local, mtu); err != nil {
		return err
	}

	// Пиновый маршрут к серверу через физический шлюз — до маршрута по
	// умолчанию, иначе трафик к серверу уйдёт в туннель (петля).
	t.pinServerRoute(req.Config)

	// Маршруты. Для /0 — маршрут по умолчанию через туннель.
	for _, route := range req.Routes {
		route = strings.TrimSpace(route)
		if route == "" {
			continue
		}
		if err := t.addRoute(route, ifName); err != nil {
			return err
		}
		t.routes = append(t.routes, route)
	}

	t.setDNS(req.DNS)
	return nil
}

// ifconfig поднимает интерфейс, задаёт адрес (local/peer) и MTU.
func (t *tunnel) ifconfig(ifName, local, peer string, mtu int) error {
	// `ifconfig utunN inet <local> <peer> mtu <mtu> up`.
	if _, err := run("ifconfig", ifName, "inet", local, peer, "mtu", strconv.Itoa(mtu), "up"); err != nil {
		return fmt.Errorf("не удалось настроить интерфейс: %w", err)
	}
	return nil
}

// addRoute добавляет маршрут через интерфейс туннеля. Для маршрута по
// умолчанию (`0.0.0.0/0`, `::/0`) используется `default` вместо CIDR.
func (t *tunnel) addRoute(route, ifName string) error {
	dest := route
	switch route {
	case "0.0.0.0/0":
		dest = "default"
	case "::/0":
		dest = "default"
	}
	if _, err := run("route", "-n", "add", dest, "-interface", ifName); err != nil {
		return fmt.Errorf("не удалось добавить маршрут %s: %w", route, err)
	}
	return nil
}

// pinServerRoute ставит host-маршрут к IP сервера через текущий шлюз по
// умолчанию, чтобы трафик к серверу не уходил в собственный туннель.
func (t *tunnel) pinServerRoute(config string) {
	ep := endpointFromUAPI(config)
	if ep == "" {
		return
	}
	host, _, err := net.SplitHostPort(ep)
	if err != nil {
		host = ep
	}
	host = strings.TrimSpace(host)
	if net.ParseIP(host) == nil {
		return
	}

	// Шлюз и физический интерфейс маршрута по умолчанию.
	gw, gwIf := defaultGateway(host)
	if gw == "" && gwIf == "" {
		return
	}

	args := []string{"-n", "add", "-host", host}
	if gw != "" {
		args = append(args, gw)
	}
	if gwIf != "" {
		args = append(args, "-ifscope", gwIf)
	}
	if _, err := run("route", args...); err != nil {
		// Пиновый маршрут — оптимизация против петли; если не удался,
		// продолжаем (маршрут к серверу может быть достижим и так).
		fmt.Fprintf(stderrWriter(), "pinServerRoute: %v\n", err)
		return
	}
	t.hostRoute = host
}

// setDNS прописывает DNS-серверы через `networksetup` на всех активных сетевых
// сервисах. Ошибки не критичны: туннель уже работает.
func (t *tunnel) setDNS(servers []string) {
	clean := make([]string, 0, len(servers))
	for _, s := range servers {
		if s = strings.TrimSpace(s); s != "" {
			clean = append(clean, s)
		}
	}
	if len(clean) == 0 {
		return
	}
	// Основной путь — scutil (State:/Network/Global/DNS). Он проще и не
	// зависит от имён сетевых сервисов, но требует перезаписи словаря.
	if setGlobalDNS(clean) {
		t.dnsSet = true
	}
}

// down сворачивает туннель и возвращает систему в исходное состояние.
func (t *tunnel) down() {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.downLocked()
}

func (t *tunnel) downLocked() {
	if t.dev == nil && t.ifName == "" {
		return
	}
	ifName := t.ifName

	// Снимаем маршруты и пиновый маршрут, пока интерфейс ещё существует.
	for _, route := range t.routes {
		dest := route
		switch route {
		case "0.0.0.0/0", "::/0":
			dest = "default"
		}
		_, _ = run("route", "-n", "delete", dest, "-interface", ifName)
	}
	if t.hostRoute != "" {
		_, _ = run("route", "-n", "delete", "-host", t.hostRoute)
	}
	if t.dnsSet {
		restoreDNS()
	}

	if t.dev != nil {
		t.dev.Close()
		t.dev = nil
	}
	t.tunDev = nil

	// utun закрывается вместе с дескриптором ядра (dev.Close), отдельного
	// `ip link delete` на macOS нет.
	t.ifName = ""
	t.sessionName = ""
	t.tunnelAddress = ""
	t.routes = nil
	t.hostRoute = ""
	t.dnsSet = false
}

// stats читает статистику из ядра через UAPI get.
func (t *tunnel) stats() (rx, tx, handshakeMs int64) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.dev == nil {
		return 0, 0, 0
	}
	config, err := t.dev.IpcGet()
	if err != nil {
		return 0, 0, 0
	}
	for _, line := range strings.Split(config, "\n") {
		switch {
		case strings.HasPrefix(line, "rx_bytes="):
			if v, err := strconv.ParseInt(strings.TrimPrefix(line, "rx_bytes="), 10, 64); err == nil {
				rx += v
			}
		case strings.HasPrefix(line, "tx_bytes="):
			if v, err := strconv.ParseInt(strings.TrimPrefix(line, "tx_bytes="), 10, 64); err == nil {
				tx += v
			}
		case strings.HasPrefix(line, "last_handshake_time_sec="):
			if v, err := strconv.ParseInt(strings.TrimPrefix(line, "last_handshake_time_sec="), 10, 64); err == nil && v > 0 {
				handshakeMs = v * 1000
			}
		}
	}
	return rx, tx, handshakeMs
}

// state возвращает "up" или "down".
func (t *tunnel) state() string {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.dev == nil {
		return "down"
	}
	return "up"
}

// session возвращает подпись активного сервера (пусто, если туннель опущен).
func (t *tunnel) session() string {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.dev == nil {
		return ""
	}
	return t.sessionName
}

// address возвращает IP-адрес интерфейса туннеля (пусто, если туннель опущен).
func (t *tunnel) address() string {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.dev == nil {
		return ""
	}
	return t.tunnelAddress
}

// firstAddress выбирает первый непустой адрес из списка адресов интерфейса.
// Реализация — в protocol.go (общая, тестируемая на любой платформе).

// defaultGateway возвращает шлюз и интерфейс маршрута по умолчанию для
// указанного IP (IPv4 или IPv6). Best-effort: при неудаче — пустые строки.
func defaultGateway(host string) (gw, ifName string) {
	family := "-inet"
	if strings.Contains(host, ":") {
		family = "-inet6"
	}
	// `route -n get <host>` печатает строки вида:
	//   gateway: 192.168.1.1
	//   interface: en0
	out, err := run("route", "-n", "get", family, host)
	if err != nil {
		out, err = run("route", "-n", "get", host)
		if err != nil {
			return "", ""
		}
	}
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		if v, ok := strings.CutPrefix(line, "gateway:"); ok {
			gw = strings.TrimSpace(v)
		}
		if v, ok := strings.CutPrefix(line, "interface:"); ok {
			ifName = strings.TrimSpace(v)
		}
	}
	return gw, ifName
}
