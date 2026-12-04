package httpapi

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"cellguard/go/classifier/internal/decision"
)

func TestClassifyAndHealth(t *testing.T) {
	handler := &Handler{Engine: decision.NewDefaultEngine()}

	get := httptest.NewRequest(http.MethodGet, "/classify", nil)
	getRec := httptest.NewRecorder()
	handler.Classify(getRec, get)
	if getRec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("GET classify status = %d", getRec.Code)
	}

	bad := httptest.NewRequest(http.MethodPost, "/classify", strings.NewReader(`{"unknown":1}`))
	badRec := httptest.NewRecorder()
	handler.Classify(badRec, bad)
	if badRec.Code != http.StatusBadRequest {
		t.Fatalf("unknown field status = %d", badRec.Code)
	}

	body := `{"error_rate":0.5,"p95_latency_ms":100,"budget_remaining":0.4}`
	post := httptest.NewRequest(http.MethodPost, "/classify", strings.NewReader(body))
	postRec := httptest.NewRecorder()
	RequestLogMiddleware(http.HandlerFunc(handler.Classify)).ServeHTTP(postRec, post)
	if postRec.Code != http.StatusOK {
		t.Fatalf("classify status = %d body=%s", postRec.Code, postRec.Body.String())
	}
	if !strings.Contains(postRec.Body.String(), `"is_violation":true`) {
		t.Fatalf("body = %s", postRec.Body.String())
	}
	if postRec.Header().Get("Content-Type") != "application/json" {
		t.Fatalf("content type = %s", postRec.Header().Get("Content-Type"))
	}

	health := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	healthRec := httptest.NewRecorder()
	Healthz(healthRec, health)
	if healthRec.Code != http.StatusOK || healthRec.Body.String() != "ok" {
		t.Fatalf("healthz = %d %q", healthRec.Code, healthRec.Body.String())
	}

	healthPost := httptest.NewRequest(http.MethodPost, "/healthz", nil)
	healthPostRec := httptest.NewRecorder()
	Healthz(healthPostRec, healthPost)
	if healthPostRec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("POST healthz status = %d", healthPostRec.Code)
	}
}
