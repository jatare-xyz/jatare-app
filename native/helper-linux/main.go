/* SPDX-License-Identifier: MIT
 *
 * Jatare: привилегированный помощник для Linux.
 *
 * Два режима работы:
 *
 *  1. `daemon` — основной. Запускается системным сервисом systemd
 *     (jatare-helper.service, root), живёт постоянно и слушает Unix-сокет
 *     /run/jatare/tunnel.sock. GUI подключается к сокету от имени
 *     пользователя; доступ проверяется по SO_PEERCRED (см. daemon.go).
 *
 *  2. Без подкоманды — старый режим stdin/stdout: helper запускается
 *     непривилегированным приложением через `pkexec` (polkit). Это fallback
 *     для систем без systemd. Общается с приложением построчно JSON-командами
 *     и живёт, пока открыт stdin: если приложение упало — helper получает EOF
 *     и сворачивает туннель.
 *
 * В обоих режимах helper держит единственный туннель AmneziaWG: создаёт
 * TUN-устройство, настраивает адрес, маршруты и DNS, поднимает ядро
 * amneziawg-go.
 *
 * Почему отдельный процесс, а не cgo внутри Flutter: приложению root не нужен
 * (GUI и хранилище токена должны работать от пользователя), а TUN и маршруты
 * требуют CAP_NET_ADMIN.
 *
 * Установка (см. install.go): `install-helper` (AppImage — кладёт helper,
 * политику и systemd-юнит) и `install-service` (пакеты — только юнит).
 */

package main

import (
	"bufio"
	_ "embed"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"strconv"
	"strings"
	"sync"
	"syscall"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

// Встроенная polkit-политика: helper устанавливает её рядом с собой при
// самоустановке (см. installSelf), чтобы pkexec запускал его по стабильному
// пути /usr/lib/jatare/jatare-helper с понятным диалогом.
//
//go:embed xyz.jatare.tunnel.policy
var polkitPolicy []byte

// request — команда от приложения.
type request struct {
	Cmd         string   `json:"cmd"`
	IfName      string   `json:"ifname"`
	Config      string   `json:"config"`
	Addresses   []string `json:"addresses"`
	DNS         []string `json:"dns"`
	Routes      []string `json:"routes"`
	MTU         int      `json:"mtu"`
	SessionName string   `json:"sessionName"`
}

// response — ответ помощника.
type response struct {
	OK              bool   `json:"ok"`
	Error           string `json:"error,omitempty"`
	State           string `json:"state,omitempty"`
	SessionName     string `json:"sessionName,omitempty"`
	TunnelAddress   string `json:"tunnelAddress,omitempty"`
	RxBytes         int64  `json:"rxBytes,omitempty"`
	TxBytes         int64  `json:"txBytes,omitempty"`
	LastHandshakeMs int64  `json:"lastHandshakeMs,omitempty"`
}

const (
	// Диапазон таблиц маршрутизации для «всего трафика». Берём как wg-quick,
	// чтобы маркированный сокет ядра не попал обратно в туннель.
	baseTable = 51820
	maxTable  = 51900

	// Каталог системной установки helper'а и polkit-политики. Тот же путь
	// используют пакеты (.deb/.rpm/pacman); AppImage ставит helper сюда сам.
	installDir  = "/usr/lib/jatare"
	policyDir   = "/usr/share/polkit-1/actions"
	policyName  = "xyz.jatare.tunnel.policy"
	helperName  = "jatare-helper"
	installMode = 0o755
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

	// tunnelAddress — IP-адрес интерфейса туннеля (например, `10.8.3.3/32`),
	// переданный GUI при `up`. Как и sessionName, восстанавливается после
	// перезапуска GUI, чтобы UI мог показать адрес подключённого интерфейса.
	tunnelAddress string

	table  int
	haveV4 bool
	haveV6 bool
	dnsSet bool
}

// run выполняет команду `ip` (или другую) и возвращает объединённый вывод.
func run(name string, args ...string) (string, error) {
	if name == "" {
		return "", fmt.Errorf("команда не найдена")
	}
	cmd := exec.Command(name, args...)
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

// ip запускает `ip <proto> <args...>`.
func ip(proto string, args ...string) error {
	full := append([]string{proto}, args...)
	_, err := run("ip", full...)
	return err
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
		ifName = "jatare0"
	}
	if len(ifName) > 15 {
		return fmt.Errorf("слишком длинное имя интерфейса: %s", ifName)
	}

	// Если интерфейс с таким именем уже есть — он нам не принадлежит.
	if _, err := run("ip", "link", "show", "dev", ifName); err == nil {
		return fmt.Errorf("интерфейс %s уже существует", ifName)
	}

	mtu := req.MTU
	if mtu <= 0 {
		mtu = 1280
	}

	tunDev, err := tun.CreateTUN(ifName, mtu)
	if err != nil {
		return fmt.Errorf("не удалось создать TUN: %w", err)
	}

	// Реальное имя интерфейса может отличаться (ядро могло добавить суффикс).
	realName, err := tunDev.Name()
	if err != nil || realName == "" {
		realName = ifName
	}

	logger := device.NewLogger(device.LogLevelError, fmt.Sprintf("(%s) ", realName))
	dev := device.NewDevice(tunDev, conn.NewDefaultBind(), logger)

	// Маркируем сокеты ядра, если трафик идёт «через всё»: маркированный
	// сокет не попадёт в таблицу туннеля и не зациклится.
	table, haveV4, haveV6 := 0, false, false
	for _, r := range req.Routes {
		if strings.HasSuffix(strings.TrimSpace(r), "/0") {
			table = findTable()
			if strings.Contains(r, ":") {
				haveV6 = true
			} else {
				haveV4 = true
			}
		}
	}
	if table == 0 {
		table = findTable()
	}

	config := req.Config
	if !strings.HasSuffix(config, "\n") {
		config += "\n"
	}
	config = fmt.Sprintf("fwmark=%d\n", table) + config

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
	t.table = table
	t.haveV4 = haveV4
	t.haveV6 = haveV6

	// Настраиваем интерфейс. При ошибке — сворачиваем всё, чтобы не оставить
	// половинчатое состояние.
	if err := t.configure(req, realName, mtu); err != nil {
		t.downLocked()
		return err
	}
	return nil
}

// configure настраивает адрес, MTU, DNS и маршруты на интерфейсе.
func (t *tunnel) configure(req *request, ifName string, mtu int) error {
	if err := ip("-4", "link", "set", "mtu", strconv.Itoa(mtu), "up", "dev", ifName); err != nil {
		return err
	}
	for _, addr := range req.Addresses {
		addr = strings.TrimSpace(addr)
		if addr == "" {
			continue
		}
		proto := "-4"
		if strings.Contains(addr, ":") {
			proto = "-6"
		}
		if err := ip(proto, "address", "add", addr, "dev", ifName); err != nil {
			return err
		}
	}

	// Маршруты. Для /0 — политика маршрутизации с fwmark (как в wg-quick).
	v4Default, v6Default := false, false
	for _, route := range req.Routes {
		route = strings.TrimSpace(route)
		if route == "" {
			continue
		}
		proto := "-4"
		if strings.Contains(route, ":") {
			proto = "-6"
		}
		if strings.HasSuffix(route, "/0") {
			if err := t.addDefaultRoute(proto, ifName, route); err != nil {
				return err
			}
			if proto == "-6" {
				v6Default = true
			} else {
				v4Default = true
			}
			continue
		}
		if err := ip(proto, "route", "add", route, "dev", ifName); err != nil {
			return err
		}
	}
	t.haveV4 = t.haveV4 || v4Default
	t.haveV6 = t.haveV6 || v6Default

	t.setDNS(ifName, req.DNS)
	return nil
}

// addDefaultRoute настраивает маршрут по умолчанию через туннель, не зацикливая
// собственный трафик ядра (fwmark).
func (t *tunnel) addDefaultRoute(proto, ifName, route string) error {
	if err := ip(proto, "rule", "add", "not", "fwmark", strconv.Itoa(t.table), "table", strconv.Itoa(t.table)); err != nil {
		return err
	}
	if err := ip(proto, "rule", "add", "table", "main", "suppress_prefixlength", "0"); err != nil {
		return err
	}
	return ip(proto, "route", "add", route, "dev", ifName, "table", strconv.Itoa(t.table))
}

// setDNS настраивает DNS через systemd-resolved (resolvectl), если он есть,
// иначе — через resolvconf. Ошибки не критичны: туннель уже работает.
func (t *tunnel) setDNS(ifName string, servers []string) {
	clean := make([]string, 0, len(servers))
	for _, s := range servers {
		if s = strings.TrimSpace(s); s != "" {
			clean = append(clean, s)
		}
	}
	if len(clean) == 0 {
		return
	}
	if _, err := exec.LookPath("resolvectl"); err == nil {
		if _, err := run("resolvectl", append([]string{"dns", ifName}, clean...)...); err != nil {
			fmt.Fprintf(os.Stderr, "resolvectl dns: %v\n", err)
			return
		}
		if _, err := run("resolvectl", "domain", ifName, "~."); err != nil {
			fmt.Fprintf(os.Stderr, "resolvectl domain: %v\n", err)
		}
		t.dnsSet = true
		return
	}
	if _, err := exec.LookPath("resolvconf"); err == nil {
		input := ""
		for _, s := range clean {
			input += "nameserver " + s + "\n"
		}
		cmd := exec.Command("resolvconf", "-a", ifName)
		cmd.Stdin = strings.NewReader(input)
		if out, err := cmd.CombinedOutput(); err != nil {
			fmt.Fprintf(os.Stderr, "resolvconf: %v (%s)\n", err, strings.TrimSpace(string(out)))
			return
		}
		t.dnsSet = true
	}
}

// unsetDNS снимает настройки DNS, выставленные setDNS.
func (t *tunnel) unsetDNS(ifName string) {
	if !t.dnsSet {
		return
	}
	if _, err := exec.LookPath("resolvectl"); err == nil {
		_, _ = run("resolvectl", "revert", ifName)
	} else if _, err := exec.LookPath("resolvconf"); err == nil {
		_, _ = run("resolvconf", "-d", ifName, "-f")
	}
	t.dnsSet = false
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

	// Сначала снимаем маршруты и правила, пока интерфейс ещё существует.
	if t.haveV4 {
		t.removeDefaultRoute("-4", ifName)
	}
	if t.haveV6 {
		t.removeDefaultRoute("-6", ifName)
	}
	t.unsetDNS(ifName)

	if t.dev != nil {
		t.dev.Close()
		t.dev = nil
	}
	t.tunDev = nil

	// Удаляем интерфейс (TUN закроется вместе с ним).
	if ifName != "" {
		_, _ = run("ip", "link", "delete", "dev", ifName)
	}
	t.ifName = ""
	t.table = 0
	t.haveV4 = false
	t.haveV6 = false
	t.sessionName = ""
	t.tunnelAddress = ""
}

func (t *tunnel) removeDefaultRoute(proto, ifName string) {
	table := strconv.Itoa(t.table)
	_, _ = run("ip", proto, "route", "flush", "table", table)
	for {
		out, err := run("ip", proto, "rule", "show")
		if err != nil {
			break
		}
		found := false
		for _, line := range strings.Split(out, "\n") {
			if strings.Contains(line, "lookup "+table) {
				if _, err := run("ip", proto, "rule", "delete", "table", table); err == nil {
					found = true
				}
				break
			}
		}
		if !found {
			break
		}
	}
	for {
		out, err := run("ip", proto, "rule", "show")
		if err != nil {
			break
		}
		if !strings.Contains(out, "from all lookup main suppress_prefixlength 0") {
			break
		}
		if _, err := run("ip", proto, "rule", "delete", "table", "main", "suppress_prefixlength", "0"); err != nil {
			break
		}
	}
	_ = ifName
}

// findTable подбирает свободный номер таблицы маршрутизации.
func findTable() int {
	for table := baseTable; table < maxTable; table++ {
		v4, err4 := run("ip", "-4", "route", "show", "table", strconv.Itoa(table))
		v6, err6 := run("ip", "-6", "route", "show", "table", strconv.Itoa(table))
		if err4 == nil && err6 == nil && v4 == "" && v6 == "" {
			return table
		}
	}
	return baseTable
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
func firstAddress(addresses []string) string {
	for _, a := range addresses {
		if a = strings.TrimSpace(a); a != "" {
			return a
		}
	}
	return ""
}

// installSelf и installServiceOnly живут в install.go.

func main() {
	// Подкоманды управления.
	if len(os.Args) > 1 {
		switch os.Args[1] {
		case "daemon":
			if err := runDaemon(); err != nil {
				fmt.Fprintf(os.Stderr, "daemon: %v\n", err)
				os.Exit(1)
			}
			return
		case "install-helper":
			// Самоустановка (AppImage): helper + политика + systemd-сервис.
			if err := installSelf(); err != nil {
				fmt.Fprintf(os.Stderr, "install-helper: %v\n", err)
				os.Exit(1)
			}
			return
		case "install-service":
			// Для пакетов: только systemd-юнит и включение сервиса.
			if err := installServiceOnly(); err != nil {
				fmt.Fprintf(os.Stderr, "install-service: %v\n", err)
				os.Exit(1)
			}
			return
		}
	}

	// Старый режим stdin/stdout (fallback через pkexec).
	// Игнорируем SIGINT/SIGTERM — ими управляет только родитель (через EOF).
	signal.Ignore(syscall.SIGINT, syscall.SIGTERM, syscall.SIGHUP)

	t := &tunnel{}
	defer t.down()

	// При выходе родителя (EOF на stdin) сворачиваем туннель.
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

		switch req.Cmd {
		case "up":
			if err := t.up(&req); err != nil {
				reply(response{OK: false, Error: err.Error()})
				continue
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
			return
		default:
			reply(response{OK: false, Error: "неизвестная команда: " + req.Cmd})
		}
	}

	// EOF: приложение закрыло поток — сворачиваемся.
	t.down()
}
