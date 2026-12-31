/* SPDX-License-Identifier: MIT
 *
 * Jatare: тесты чистых функций протокола helper'а для macOS.
 *
 * Без привязки к ОС — гоняются на любой платформе (`go test`).
 */

package main

import "testing"

func TestEndpointFromUAPI(t *testing.T) {
	cases := []struct {
		name   string
		config string
		want   string
	}{
		{
			name:   "обычный конфиг",
			config: "private_key=abc\nendpoint=ru2.srv.jatare.xyz:47300\n",
			want:   "ru2.srv.jatare.xyz:47300",
		},
		{
			name:   "с отступами",
			config: "private_key=abc\n  endpoint=1.2.3.4:51820\n",
			want:   "1.2.3.4:51820",
		},
		{
			name:   "нет endpoint",
			config: "private_key=abc\n",
			want:   "",
		},
		{
			name:   "IPv6 в скобках",
			config: "endpoint=[2001:db8::1]:51820\n",
			want:   "[2001:db8::1]:51820",
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := endpointFromUAPI(tc.config); got != tc.want {
				t.Errorf("endpointFromUAPI() = %q, want %q", got, tc.want)
			}
		})
	}
}

func TestSplitCIDR(t *testing.T) {
	cases := []struct {
		in         string
		wantAddr   string
		wantPrefix string
	}{
		{"10.8.3.3/32", "10.8.3.3", "32"},
		{"10.8.3.3", "10.8.3.3", ""},
		{"::1/128", "::1", "128"},
	}
	for _, tc := range cases {
		addr, prefix := splitCIDR(tc.in)
		if addr != tc.wantAddr || prefix != tc.wantPrefix {
			t.Errorf("splitCIDR(%q) = (%q, %q), want (%q, %q)",
				tc.in, addr, prefix, tc.wantAddr, tc.wantPrefix)
		}
	}
}

func TestFirstAddress(t *testing.T) {
	if got := firstAddress([]string{"", "  ", "10.8.3.3/32"}); got != "10.8.3.3/32" {
		t.Errorf("firstAddress() = %q, want %q", got, "10.8.3.3/32")
	}
	if got := firstAddress([]string{"", "  "}); got != "" {
		t.Errorf("firstAddress() = %q, want пусто", got)
	}
}

func TestParseUIDArg(t *testing.T) {
	cases := []struct {
		args []string
		want uint32
	}{
		{[]string{"--uid", "501"}, 501},
		{[]string{"--other", "x", "--uid", "1000"}, 1000},
		{[]string{}, 0},
		{[]string{"--uid"}, 0},
		{[]string{"--uid", "abc"}, 0},
	}
	for _, tc := range cases {
		if got := parseUIDArg(tc.args); got != tc.want {
			t.Errorf("parseUIDArg(%v) = %d, want %d", tc.args, got, tc.want)
		}
	}
}
