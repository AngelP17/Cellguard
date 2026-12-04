package agents

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"cellguard/go/agent-runner/internal/railsclient"
)

func TestBudgetGuardChaosAndHealing(t *testing.T) {
	var posts []string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet && r.URL.Path == "/api/release-gate/check" {
			if r.URL.Query().Get("shard") == "locked" {
				w.WriteHeader(http.StatusLocked)
				_, _ = w.Write([]byte(`{"allowed":false}`))
				return
			}
			if r.URL.Query().Get("shard") == "broken" {
				http.Error(w, "down", http.StatusBadGateway)
				return
			}
			w.WriteHeader(http.StatusOK)
			_, _ = w.Write([]byte(`{"allowed":true}`))
			return
		}
		body, _ := io.ReadAll(r.Body)
		posts = append(posts, r.URL.Path+" "+string(body))
		w.WriteHeader(http.StatusAccepted)
	}))
	defer server.Close()
	client := railsclient.New(server.URL)

	open := &BudgetGuard{Rails: client, Shard: "open"}
	if err := open.Run(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(posts) != 0 {
		t.Fatalf("open gate posted %v", posts)
	}

	locked := &BudgetGuard{Rails: client, Shard: "locked"}
	if err := locked.Run(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(posts) != 1 || !strings.Contains(posts[0], "/api/agents/incident_response/run") || !strings.Contains(posts[0], `"shard":"locked"`) {
		t.Fatalf("locked posts = %v", posts)
	}

	broken := &BudgetGuard{Rails: client, Shard: "broken"}
	if err := broken.Run(context.Background()); err == nil || !strings.Contains(err.Error(), "502") {
		t.Fatalf("broken gate error = %v", err)
	}

	idle := &ChaosOrchestrator{Rails: client, Shard: "open", Duration: 15, EnabledByEnv: false}
	if err := idle.Run(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(posts) != 1 {
		t.Fatalf("disabled chaos posted %v", posts)
	}

	chaos := &ChaosOrchestrator{Rails: client, Shard: "open", Duration: 15, EnabledByEnv: true}
	if err := chaos.Run(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(posts) != 2 || !strings.Contains(posts[1], "/api/chaos/partition") || !strings.Contains(posts[1], `"duration_seconds":15`) {
		t.Fatalf("chaos posts = %v", posts)
	}

	healer := &Healer{Rails: client}
	if err := healer.Run(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(posts) != 3 || !strings.Contains(posts[2], "/api/chaos/heal") {
		t.Fatalf("heal posts = %v", posts)
	}

	down := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "no", http.StatusServiceUnavailable)
	}))
	defer down.Close()
	if err := (&Healer{Rails: railsclient.New(down.URL)}).Run(context.Background()); err == nil {
		t.Fatal("expected healer error")
	}
}
