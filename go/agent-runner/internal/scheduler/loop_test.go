package scheduler

import (
	"context"
	"errors"
	"testing"
	"time"

	"cellguard/go/agent-runner/internal/agent"
)

type stubAgent struct {
	name  string
	calls int
	err   error
}

func (s *stubAgent) Name() string { return s.name }

func (s *stubAgent) Run(context.Context) error {
	s.calls++
	return s.err
}

func TestTickRunsEveryAgentAfterAFailure(t *testing.T) {
	first := &stubAgent{name: "budget_guard", err: errors.New("boom")}
	second := &stubAgent{name: "healing"}
	loop := &Loop{Agents: []agent.Agent{first, second}, Concurrency: 2}
	loop.runTick(context.Background())
	if first.calls != 1 || second.calls != 1 {
		t.Fatalf("calls = %d %d", first.calls, second.calls)
	}
}

func TestRunReturnsWhenCancelled(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	done := make(chan struct{})
	go func() {
		(&Loop{Agents: []agent.Agent{&stubAgent{name: "budget_guard"}}, Every: time.Hour}).Run(ctx)
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("scheduler did not stop")
	}
}
