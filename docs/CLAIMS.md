# Claim ledger

The proof uses Rails, PostgreSQL and synthetic job observations. Status describes the scope of the cited command or test. A simulated success is evidence for that configuration only.

| Claim | Evidence | Status |
| --- | --- | --- |
| The release gate returns HTTP 423 for the degraded shard and HTTP 200 after enough fresh healthy observations. | `make proof`, steps `degradation`, `locked` and `reopened`; `app/controllers/api/release_gates_controller.rb#check`. | Proven in the simulated request path |
| A remediation can be linked to the original incident and its audit record. | `simulated_remediation` and `audit` in `test/integration/gate_proof_test.rb`; `app/services/xyops/remediation_runner.rb`. | Proven for the simulator |
| The local demo requires a running xyOps server or paid service. | `XyopsConnection.ensure_default_stub!`, `Xyops::Client#trigger_remediation!`, and the gate proof run without an external endpoint. | Refuted for the local demo; a live xyOps integration needs its own server and credentials |
| The four named agents exist and can be dispatched by scheduled work. | `app/agents/{budget_guard,chaos_orchestrator,incident_response,healing}_agent.rb`, `config/sidekiq.yml` (60-second tick), `AgentSchedulerJob` and `test/services/agent_schedule_test.rb`. | Proven for dispatch of enabled agents; worker wall-clock timing is not tested |
| Agents autonomously fix every locked gate. | `app/agents/healing_agent.rb` checks safety and approval; `AgentConfig::DEFAULTS` disables automatic healing and chaos. | Unproven; the proof supplies a simulator result and synthetic recovery traffic |
| Every privileged operation has an immutable cross-system audit trail. | `Api::RequestAudit#audit_request!` rescues failed inserts; `AuditLog` has validations but no immutable storage or independent signature. | Unproven; the proof checks specific database rows |
| The gate prevents arbitrary external deployments. | `GET /api/release-gate/check`; `.github/workflows/deploy-gated.yml` prints a demonstration message. | Partly proven; a deployment system must honor the decision |
| Both Go services build and their test commands run on PRs. | `.github/workflows/go-services.yml`, `go/classifier` and `go/agent-runner`. Run `go test ./...` and `go build ./...` in each module. | Proven by the Go CI checks; packages with no tests only receive compilation coverage |
| Remote remediation, hosted production operation and cloud cost are verified by local CI. | `test/services/xyops_client_test.rb` uses a simulator and injected HTTP responses. The deployment and game-day guides describe optional integrations. | Unproven; no benchmark or cost guarantee |
| The operations dashboard and incident views render local data. | `take-screenshots.js` requires visible page content and captures the running Rails app with Playwright. | Proven for the captured simulator dataset |
