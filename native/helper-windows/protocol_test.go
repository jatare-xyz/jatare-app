/* SPDX-License-Identifier: MIT
 *
 * Тесты чистого протокола helper'а для Windows (работают на любой платформе).
 */

package main

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestEndpointFromUAPI(t *testing.T) {
	cases := []struct {
		name   string
		config string
		want   string
	}{
		{
			name:   "простой конфиг",
			config: "private_key=abc\npublic_key=def\nendpoint=1.2.3.4:51820\n",
			want:   "1.2.3.4:51820",
		},
		{
			name:   "имя хоста",
			config: "endpoint=ru2.srv.jatare.xyz:47300",
			want:   "ru2.srv.jatare.xyz:47300",
		},
		{
			name:   "нет endpoint",
			config: "private_key=abc\n",
			want:   "",
		},
		{
			name:   "пробелы по краям",
			config: "  endpoint= 10.0.0.1:1234  \n",
			want:   "10.0.0.1:1234",
		},
		{
			name:   "пустой конфиг",
			config: "",
			want:   "",
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := endpointFromUAPI(tc.config); got != tc.want {
				t.Fatalf("endpointFromUAPI() = %q, ожидалось %q", got, tc.want)
			}
		})
	}
}

func TestResponseJSONShape(t *testing.T) {
	// Пустые поля не должны попадать в JSON (omitempty) — GUI различает
	// отсутствие поля и его нулевое значение.
	r := response{OK: true, State: "up", SessionName: "DE1"}
	data, err := json.Marshal(r)
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{`"ok":true`, `"state":"up"`, `"sessionName":"DE1"`} {
		if !strings.Contains(string(data), want) {
			t.Fatalf("в JSON нет %s: %s", want, data)
		}
	}
	for _, notWant := range []string{`"error"`, `"rxBytes"`, `"txBytes"`} {
		if strings.Contains(string(data), notWant) {
			t.Fatalf("в JSON неожиданно есть %s: %s", notWant, data)
		}
	}
}
