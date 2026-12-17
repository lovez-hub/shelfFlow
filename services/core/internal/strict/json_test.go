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
