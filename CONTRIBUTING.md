# Contributing

Use Ruby 3.3.x with Bundler, PostgreSQL 16 or newer and Redis 7 or newer. If you use rbenv with another 3.3 release than the one in `.ruby-version`, set `RBENV_VERSION` first, because the Makefile calls `rbenv exec`. The UI is served by Rails. Node.js and npm are needed for browser capture, and Go 1.22 or newer is needed to work on the separate Go services. The disposable deploy proof also needs Docker and `busybox-static` (`/bin/busybox`).

## First checkout

Start PostgreSQL and Redis. Point `DATABASE_URL` at a disposable test database. The example assumes a local PostgreSQL role named `postgres` with permission to create a database. Substitute the credentials for your installation.

```bash
bundle install
export DATABASE_URL=postgres://postgres:postgres@localhost:5432/cellguard_test
export REDIS_URL=redis://localhost:6379/1
make proof
RAILS_ENV=test ALLOW_DEMO_ENDPOINTS=true CLASSIFIER_STUB=true bundle exec rails test
(cd go/classifier && go test ./... && go build ./...)
(cd go/agent-runner && go test ./... && go build ./...)
```

The proof rolls back its database transaction after the last assertion. Its JSON results remain at `artifacts/latest/proof.json`. The default xyOps adapter is a simulator. Tests use a local classifier stub.

## Dashboard and screenshots

Use a separate development database when exploring the demo. Seed it with synthetic records and start the server bound to loopback:

```bash
export DATABASE_URL=postgres://postgres:postgres@localhost:5432/cellguard_development
ALLOW_DEMO_ENDPOINTS=true CLASSIFIER_STUB=true bundle exec rails db:prepare
ALLOW_DEMO_ENDPOINTS=true CLASSIFIER_STUB=true bundle exec rails server -b 127.0.0.1 -p 3000
```

From another terminal, run `npm ci` and `BASE_URL=http://127.0.0.1:3000 node take-screenshots.js`. This captures the open dashboard, landing page and incident view at desktop and mobile sizes. For the locked dashboard, run `BASE_URL=http://127.0.0.1:3000 npm run screenshot:locked` against the same disposable demo. This injects synthetic failures before capture. For a terminal recording install asciinema 2.x and agg 1.x and run `bin/record-demo` with the test database settings from the quickstart.

## Pull requests

Describe the behavior change, add a regression assertion, and include the commands you ran. Update the claim ledger when a guarantee changes. Use synthetic data for screenshots and leave secrets, logs and local databases out of commits.
