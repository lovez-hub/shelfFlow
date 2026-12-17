package strict

import (
	"regexp"
	"strings"
)

var clientID = regexp.MustCompile("^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")

func UUID(value any) (string, bool) {
	s, _ := value.(string)
	id := strings.ToLower(s)
	return id, clientID.MatchString(id)
}

func FormKey(key string) bool { return key == "dairy" || key == "produce" }
