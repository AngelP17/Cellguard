# CellGuard

CellGuard evaluates job failures and error budgets, then tells a deployment caller whether a release can proceed.

**Maturity:** Local Rails prototype with a PostgreSQL-backed xyOps simulator. The gate returns a policy decision; the caller enforces it.

## 60-second quickstart

With the Ruby bundle installed and local PostgreSQL and Redis services running, use a dedicated test database:

```bash
export DATABASE_URL=postgres://postgres:postgres@localhost:5432/cellguard_test
export REDIS_URL=redis://localhost:6379/1
make proof
```

For first-time installation and the interactive dashboard, follow [CONTRIBUTING.md](CONTRIBUTING.md). No xyOps installation, cloud account or paid API is required for the proof.

## Proof

`make proof` exercises the Rails request stack in a test transaction. It checks an open gate, injects synthetic job failures, verifies the HTTP 423 response and its failed-job evidence, runs a simulated remediation, supplies fresh healthy job observations and verifies HTTP 200. It also checks the persisted audit actor, action and remediation run ID. Remediation alone does not erase prior job failures.

![Gate proof recorded in a local terminal](docs/media/gate.gif)

[Download the terminal recording](docs/media/gate.cast) · [Dashboard captured with simulated data](docs/media/dashboard-open.png) · [Claims and evidence](docs/CLAIMS.md)

![CellGuard dashboard with local simulator data](docs/media/dashboard-open.png)

Inspect `artifacts/latest/proof.json` for the outcome of each executed step. The Gate Proof workflow publishes this file on pull requests.

## Architecture

```mermaid
flowchart LR
    CI[Deployment caller] --> Gate[Rails gate endpoint]
    Gate --> Budget[PostgreSQL error budget]
    Eval[Evaluation endpoint] --> Budget
    Eval --> Classifier[Local classifier stub or Go service]
    Worker[Sidekiq scheduler] --> Jobs[Enabled agent jobs]
    Jobs --> Adapter[xyOps adapter]
    Adapter --> Sim[Local simulator]
    Adapter --> Remote[Configured xyOps server]
```

The gate request reads the current budget, refreshing stale evaluations. Evaluation and remediation write database records. The default classifier and simulator paths used by the proof run locally. The remote xyOps path needs a separately configured server and credentials. [Architecture](ARCHITECTURE.md) · [xyOps adapter](docs/xyops.md)

## Limitations

- The proof uses synthetic observations. It measures gate behavior, not recovery time on physical equipment.
- Audit rows are ordinary PostgreSQL records. Database writers can update or remove them. Some write failures are logged and the request continues.
- Scheduled agent dispatch requires a Sidekiq worker and Redis. Chaos is disabled by default. The proof invokes the simulator directly and does not partition a host or run a destructive drill.
- Hosting and operating a deployment can incur costs. CI exercises the local configuration; deployment to a particular cloud provider is a separate integration.

## Contributing

Start with the [contributor guide](CONTRIBUTING.md), the [claim ledger](docs/CLAIMS.md) and [good first issues](https://github.com/AngelP17/Cellguard/labels/good%20first%20issue). Security reports belong in the [private reporting process](SECURITY.md).
