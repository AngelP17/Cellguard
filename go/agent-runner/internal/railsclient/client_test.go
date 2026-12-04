package railsclient

import (
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestReleaseGateAndPostJSON(t *testing.T) {
	var posted string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/release-gate/check":
			if r.URL.Query().Get("shard") != "shard-a" {
				t.Errorf("shard = %s", r.URL.Query().Get("shard"))
			}
			w.WriteHeader(http.StatusLocked)
			_, _ = w.Write([]byte(`{"allowed":false}`))
		case "/api/agents/incident_response/run":
			body, _ := io.ReadAll(r.Body)
			posted = string(body)
			if r.Header.Get("Content-Type") != "application/json" {
				t.Errorf("content type = %s", r.Header.Get("Content-Type"))
			}
			w.WriteHeader(http.StatusAccepted)
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := New(server.URL)
	code, body, err := client.GetReleaseGate("shard-a")
	if err != nil {
		t.Fatal(err)
	}
	if code != http.StatusLocked || !strings.Contains(string(body), `"allowed":false`) {
		t.Fatalf("gate = %d %s", code, body)
	}
	if err := client.PostJSON("/api/agents/incident_response/run", map[string]any{"shard": "shard-a"}); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(posted, `"shard":"shard-a"`) {
		t.Fatalf("posted body = %s", posted)
	}

	fail := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "nope", http.StatusInternalServerError)
	}))
	defer fail.Close()
	if err := New(fail.URL).PostJSON("/api/chaos/heal", map[string]any{}); err == nil || !strings.Contains(err.Error(), "500") {
		t.Fatalf("expected post error, got %v", err)
	}
}
