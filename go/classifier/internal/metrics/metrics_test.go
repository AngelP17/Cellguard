package metrics

import (
	"testing"

	dto "github.com/prometheus/client_model/go"
)

func TestRecordDecisionIncrementsViolationCounter(t *testing.T) {
	before := counterValue("true")
	RecordDecision(true)
	after := counterValue("true")
	if after != before+1 {
		t.Fatalf("violation counter = %v, want %v", after, before+1)
	}

	healthyBefore := counterValue("false")
	RecordDecision(false)
	healthyAfter := counterValue("false")
	if healthyAfter != healthyBefore+1 {
		t.Fatalf("healthy counter = %v, want %v", healthyAfter, healthyBefore+1)
	}
}

func counterValue(label string) float64 {
	var metric dto.Metric
	if err := decisionsTotal.WithLabelValues(label).Write(&metric); err != nil {
		panic(err)
	}
	return metric.GetCounter().GetValue()
}
