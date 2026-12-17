// Package strict decodes JSON commands without merging duplicate keys or coercing numbers.
package strict

import (
	"bytes"
	"encoding/json"
	"errors"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"
)

var errInvalid = errors.New("invalid JSON document")

func Decode(body []byte) (any, error) {
	if !utf8.Valid(body) || !json.Valid(body) {
		return nil, errInvalid
	}
	dec := json.NewDecoder(bytes.NewReader(body))
	dec.UseNumber()
	return value(dec, 0)
}

func value(dec *json.Decoder, depth int) (any, error) {
	if depth > 64 {
		return nil, errInvalid
	}
	token, err := dec.Token()
	if err != nil {
		return nil, err
	}
	switch token {
	case json.Delim('{'):
		obj := make(map[string]any)
		for dec.More() {
			key, err := dec.Token()
			if err != nil {
				return nil, err
			}
			k, ok := key.(string)
			if !ok || strings.ContainsRune(k, 0) {
				return nil, errInvalid
			}
			if _, duplicate := obj[k]; duplicate {
				return nil, errInvalid
			}
			obj[k], err = value(dec, depth+1)
			if err != nil {
				return nil, err
			}
		}
		_, err = dec.Token()
		return obj, err
	case json.Delim('['):
		arr := make([]any, 0)
		for dec.More() {
			v, err := value(dec, depth+1)
			if err != nil {
				return nil, err
			}
			arr = append(arr, v)
		}
		_, err = dec.Token()
		return arr, err
	default:
		// PostgreSQL text and JSONB cannot represent U+0000.
		if s, ok := token.(string); ok && strings.ContainsRune(s, 0) {
			return nil, errInvalid
		}
		return token, nil
	}
}

func Integer(v any) (int, bool) {
	n, ok := v.(json.Number)
	if !ok {
		return 0, false
	}
	i, err := strconv.Atoi(n.String())
	return i, err == nil
}

func Only(o map[string]any, keys ...string) bool {
	for k := range o {
		if !slices.Contains(keys, k) {
			return false
		}
	}
	return true
}

func Exact(o map[string]any, keys ...string) bool {
	return len(o) == len(keys) && Only(o, keys...)
}
