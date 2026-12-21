//go:build windows

/* SPDX-License-Identifier: MIT
 *
 * Jatare: привилегированный helper туннеля для Windows.
 *
 * TUN-устройство (Wintun) и настройка маршрутов/DNS требуют прав
 * администратора, поэтому работа с туннелем вынесена в отдельный
 * привилегированный процесс. Основной режим — **служба Windows**
 * (`jatare-helper`, LocalSystem), которая живёт постоянно и слушает
 * Unix-сокет `%ProgramData%\Jatare\tunnel.sock`. GUI подключается к сокету от
 * имени обычного пользователя — пароль спрашивается только один раз, при
 * установке службы.
 *
 * Протокол обмена — построчный JSON (см. protocol.go), тот же, что у Linux
 * helper'а (`native/helper-linux`): up/down/stats/state/quit.
 *
 * Ядро туннеля — `amneziawg-go` (то же, что на Android и Linux), поэтому все
 * параметры обфускации AmneziaWG 3.1 работают как есть. Петля трафика к серверу
 * исключается привязкой UDP-сокетов ядра к физическому интерфейсу
 * (`conn.BindSocketToInterface`) — аналог `fwmark` на Linux.
 */

package main

import (
	"fmt"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"sync"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
	"golang.org/x/sys/windows"
	"golang.zx2c4.com/wireguard/windows/tunnel/winipcfg"
)

// luidDevice — устройство Wintun, умеющее сообщать свой LUID (идентификатор
// интерфейса). `tun.Device` этого метода не имеет — приводим к типу.
type luidDevice interface {
	LUID() uint64
}

// tunnel — состояние поднятого туннеля.
type tunnel struct {
	mu sync.Mutex

	ifName string
	dev    *device.Device
	tunDev tun.Device
	luid   winipcfg.LUID

	// sessionName — подпись сервера, переданная GUI при `up`. Нужна, чтобы
	// после перезапуска GUI (а служба продолжает жить) восстановить подпись
	// активного сервера — иначе UI показал бы «Не подключено» без названия.
	sessionName string

	// tunnelAddress — IP-адрес интерфейса туннеля (`10.8.3.3/32`), переданный
	// GUI при `up`. Как и sessionName, восстанавливается после перезапуска GUI.
	tunnelAddress string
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
		ifName = "Jatare"
	}

	mtu := req.MTU
	if mtu <= 0 {
		mtu = 1280
	}

	// Физический интерфейс, через который уходит трафик к серверу, определяем
	// ДО установки маршрута по умолчанию через туннель — иначе получим LUID
	// самого туннеля и зациклим трафик.
	physIndex4, physIndex6 := physicalInterfaceIndex(req.Config)

	tunDev, err := tun.CreateTUN(ifName, mtu)
	if err != nil {
		return fmt.Errorf("не удалось создать TUN: %w", err)
	}
	if realName, err := tunDev.Name(); err == nil && realName != "" {
		ifName = realName
	}

	ld, ok := tunDev.(luidDevice)
	if !ok {
		tunDev.Close()
		return fmt.Errorf("не удалось получить идентификатор интерфейса")
	}
	luid := winipcfg.LUID(ld.LUID())

	logger := device.NewLogger(device.LogLevelError, fmt.Sprintf("(%s) ", ifName))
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

	// Привязываем UDP-сокеты ядра к физическому интерфейсу: тогда после
	// установки маршрута по умолчанию пакеты к серверу всё равно уйдут мимо
	// туннеля (иначе — петля).
	bindSocketToInterface(dev, physIndex4, physIndex6)

	t.dev = dev
	t.tunDev = tunDev
	t.luid = luid
	t.ifName = ifName
	t.sessionName = req.SessionName
	t.tunnelAddress = firstAddress(req.Addresses)

	if err := t.configure(req); err != nil {
		t.downLocked()
		return err
	}
	return nil
}

// configure настраивает адрес, MTU, маршруты и DNS на интерфейсе.
func (t *tunnel) configure(req *request) error {
	var addrs4, addrs6 []netip.Prefix
	for _, a := range req.Addresses {
		p, err := netip.ParsePrefix(strings.TrimSpace(a))
		if err != nil {
			continue
		}
		if p.Addr().Is4() {
			addrs4 = append(addrs4, p)
		} else {
			addrs6 = append(addrs6, p)
		}
	}
	if len(addrs4) > 0 {
		if err := t.luid.SetIPAddressesForFamily(windows.AF_INET, addrs4); err != nil {
			return fmt.Errorf("адреса IPv4: %w", err)
		}
	}
	if len(addrs6) > 0 {
		if err := t.luid.SetIPAddressesForFamily(windows.AF_INET6, addrs6); err != nil {
			return fmt.Errorf("адреса IPv6: %w", err)
		}
	}

	var routes4, routes6 []*winipcfg.RouteData
	for _, r := range req.Routes {
		p, err := netip.ParsePrefix(strings.TrimSpace(r))
		if err != nil {
			continue
		}
		rd := &winipcfg.RouteData{Destination: p.Masked()}
		if p.Addr().Is4() {
			rd.NextHop = netip.IPv4Unspecified()
			routes4 = append(routes4, rd)
		} else {
			rd.NextHop = netip.IPv6Unspecified()
			routes6 = append(routes6, rd)
		}
	}
	if len(routes4) > 0 {
		if err := t.luid.SetRoutesForFamily(windows.AF_INET, routes4); err != nil {
			return fmt.Errorf("маршруты IPv4: %w", err)
		}
	}
	if len(routes6) > 0 {
		if err := t.luid.SetRoutesForFamily(windows.AF_INET6, routes6); err != nil {
			return fmt.Errorf("маршруты IPv6: %w", err)
		}
	}

	t.setInterfaceParams(windows.AF_INET, req.MTU, len(routes4) > 0)
	t.setInterfaceParams(windows.AF_INET6, req.MTU, len(routes6) > 0)
	t.setDNS(req.DNS)
	return nil
}

// setInterfaceParams выставляет MTU и (для маршрута по умолчанию) нулевую
// метрику, чтобы туннель имел приоритет над физическими интерфейсами.
func (t *tunnel) setInterfaceParams(family winipcfg.AddressFamily, mtu int, defaultRoute bool) {
	ipif, err := t.luid.IPInterface(family)
	if err != nil {
		return
	}
	if mtu > 0 {
		ipif.NLMTU = uint32(mtu)
	}
	if defaultRoute {
		ipif.UseAutomaticMetric = false
		ipif.Metric = 0
	}
	// Отключаем автоконфигурацию — адрес выдаём статически.
	ipif.RouterDiscoveryBehavior = winipcfg.RouterDiscoveryDisabled
	ipif.DadTransmits = 0
	ipif.ManagedAddressConfigurationSupported = false
	ipif.OtherStatefulConfigurationSupported = false
	_ = ipif.Set()
}

// setDNS прописывает DNS-серверы на интерфейсе туннеля.
func (t *tunnel) setDNS(servers []string) {
	var v4, v6 []netip.Addr
	for _, s := range servers {
		s = strings.TrimSpace(s)
		if s == "" {
			continue
		}
		a, err := netip.ParseAddr(s)
		if err != nil {
			continue
		}
		if a.Is4() {
			v4 = append(v4, a)
		} else {
			v6 = append(v6, a)
		}
	}
	if len(v4) > 0 {
		_ = t.luid.SetDNS(windows.AF_INET, v4, nil)
	}
	if len(v6) > 0 {
		_ = t.luid.SetDNS(windows.AF_INET6, v6, nil)
	}
}

// down сворачивает туннель и возвращает систему в исходное состояние.
func (t *tunnel) down() {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.downLocked()
}

func (t *tunnel) downLocked() {
	if t.dev == nil && t.luid == 0 {
		return
	}

	// Сначала снимаем маршруты/DNS/адреса, пока интерфейс ещё существует.
	if t.luid != 0 {
		_ = t.luid.FlushRoutes(windows.AF_INET)
		_ = t.luid.FlushRoutes(windows.AF_INET6)
		_ = t.luid.FlushDNS(windows.AF_INET)
		_ = t.luid.FlushDNS(windows.AF_INET6)
		_ = t.luid.FlushIPAddresses(windows.AF_INET)
		_ = t.luid.FlushIPAddresses(windows.AF_INET6)
	}

	if t.dev != nil {
		t.dev.Close()
		t.dev = nil
	}
	t.tunDev = nil
	t.luid = 0
	t.ifName = ""
	t.sessionName = ""
	t.tunnelAddress = ""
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

// physicalInterfaceIndex определяет индекс физического интерфейса, через который
// система отправила бы пакет на адрес узла (endpoint). Возвращает индексы для
// IPv4 и IPv6 (один из них будет нулевым).
func physicalInterfaceIndex(config string) (uint32, uint32) {
	ep := endpointFromUAPI(config)
	if ep == "" {
		return 0, 0
	}
	host, _, err := net.SplitHostPort(ep)
	if err != nil {
		host = ep
	}
	addr, err := netip.ParseAddr(strings.TrimSpace(host))
	if err != nil {
		return 0, 0
	}
	if addr.Is4() {
		var idx uint32
		sa := &windows.SockaddrInet4{Addr: addr.As4()}
		if err := windows.GetBestInterfaceEx(sa, &idx); err != nil {
			return 0, 0
		}
		return idx, 0
	}
	var idx uint32
	sa := &windows.SockaddrInet6{Addr: addr.As16()}
	if err := windows.GetBestInterfaceEx(sa, &idx); err != nil {
		return 0, 0
	}
	return 0, idx
}

// bindSocketToInterface привязывает UDP-сокеты ядра к физическому интерфейсу.
func bindSocketToInterface(dev *device.Device, idx4, idx6 uint32) {
	bind, ok := dev.Bind().(conn.BindSocketToInterface)
	if !ok {
		return
	}
	if idx4 != 0 {
		_ = bind.BindSocketToInterface4(idx4, false)
	}
	if idx6 != 0 {
		_ = bind.BindSocketToInterface6(idx6, false)
	}
}
