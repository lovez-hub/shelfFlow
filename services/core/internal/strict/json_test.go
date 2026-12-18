package strict

import (
	"encoding/json"
	"testing"
)

func TestDecode(t *testing.T) {
	for _, input := range []string{
		`{"a":1,"a":2}`, `{"a":[{"z":true,"\u007a":false}]}`, `{} {}`, `null X`,
		`{"a":}`, `{"text":"\u0000"}`, string([]byte{'"', 255, '"'}),
	} {
		if _, err := Decode([]byte(input)); err == nil {
			t.Errorf("accepted %q", input)
		}
	}
	if n, err := Decode([]byte("1.0")); err != nil || n != json.Number("1.0") {
		t.Errorf("lost numeric type %v %v", n, err)
	}
}

func TestUnicodeEscapes(t *testing.T) {
	for _, tt := range []struct {
		name  string
		body  string
		valid bool
	}{
		{"lone high surrogate", `{"label":"\ud83d"}`, false},
		{"lone low surrogate", `{"\uDE80":"value"}`, false},
		{"reversed pair", `["\uDE80\uD83D"]`, false},
		{"two high surrogates", `"\uD83D\uD800"`, false},
		{"split pair", `["\ud83d","\ude80"]`, false},
		{"valid pair", `"\ud83d\uDE80"`, true},
		{"escaped backslash", `"\\ud800"`, true},
		{"replacement character", `"\uFFFD"`, true},
		{"raw text", `"Поставка 🚀"`, true},
	} {
		t.Run(tt.name, func(t *testing.T) {
			if _, err := Decode([]byte(tt.body)); (err == nil) != tt.valid {
				t.Fatalf("Decode(%s) returned %v, want valid=%t", tt.body, err, tt.valid)
			}
		})
	}
}
