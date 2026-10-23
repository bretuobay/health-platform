package security

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestLimiter(t *testing.T) {
	l := NewLimiter(60, 3) // 1/s, burst 3
	now := time.Now()
	for i := 0; i < 3; i++ {
		if !l.Allow("a", now) {
			t.Fatal("burst allowed")
		}
	}
	if l.Allow("a", now) {
		t.Fatal("4th immediate request must be limited")
	}
	if !l.Allow("b", now) {
		t.Fatal("keys are independent")
	}
	if !l.Allow("a", now.Add(1100*time.Millisecond)) {
		t.Fatal("refills over time")
	}
}

func TestHeaders(t *testing.T) {
	rec := httptest.NewRecorder()
	Headers(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {})).ServeHTTP(rec, httptest.NewRequest("GET", "/", nil))
	for _, h := range []string{"Strict-Transport-Security", "X-Content-Type-Options", "X-Frame-Options", "Cache-Control"} {
		if rec.Header().Get(h) == "" {
			t.Errorf("missing %s", h)
		}
	}
}
