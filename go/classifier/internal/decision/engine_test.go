package decision

import (
	"testing"

	"cellguard/go/classifier/internal/model"
)

func TestViolationByErrorRate(t *testing.T) {
	engine := NewDefaultEngine()

	resp := engine.Classify(testReq(0.20, 200, 0.5))
	if !resp.IsViolation {
		t.Fatalf("expected violation")
	}
}

func TestViolationByLatency(t *testing.T) {
	engine := NewDefaultEngine()

	resp := engine.Classify(testReq(0.01, 900, 0.8))
	if !resp.IsViolation {
		t.Fatalf("expected violation by latency")
	}
}

func TestHealthy(t *testing.T) {
	engine := NewDefaultEngine()

	resp := engine.Classify(testReq(0.01, 200, 0.9))
	if resp.IsViolation {
		t.Fatalf("unexpected violation")
	}
}

func TestBoundaryThresholds(t *testing.T) {
	engine := NewDefaultEngine()
	cases := []struct {
		name      string
		errRate   float64
		latency   int
		budget    float64
		violation bool
	}{
		{"error rate at threshold", 0.12, 100, 0.5, true},
		{"error rate under threshold", 0.119, 100, 0.5, false},
		{"latency at threshold", 0.01, 800, 0.5, true},
		{"latency under threshold", 0.01, 799, 0.5, false},
		{"budget exhausted", 0.01, 100, 0, true},
		{"budget just remaining", 0.01, 100, 0.0001, false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			resp := engine.Classify(testReq(tc.errRate, tc.latency, tc.budget))
			if resp.IsViolation != tc.violation {
				t.Fatalf("violation=%v", resp.IsViolation)
			}
			if resp.DecisionTrace.DecisionID == "" {
				t.Fatal("missing decision id")
			}
			if _, ok := resp.DecisionTrace.Thresholds["max_error_rate"]; !ok {
				t.Fatal("missing threshold trace")
			}
			if tc.violation {
				if resp.Action != "alert" || resp.Reason != "burning_error_budget" {
					t.Fatalf("action=%s reason=%s", resp.Action, resp.Reason)
				}
			} else if resp.Action != "noop" || resp.Reason != "healthy" {
				t.Fatalf("action=%s reason=%s", resp.Action, resp.Reason)
			}
		})
	}
}

func testReq(errRate float64, latency int, budget float64) model.ClassifyRequest {
	return model.ClassifyRequest{
		ErrorRate:       errRate,
		P95LatencyMS:    latency,
		BudgetRemaining: budget,
	}
}
