# Running the ARTEX panel on Wasmer Edge

This fork can deploy the ARTEX **panel** (the Go server with the embedded web UI)
to [Wasmer Edge](https://docs.wasmer.io/edge) as a WASIX WebAssembly app with a
managed PostgreSQL database. Agents do not run on Wasmer: read "What does not run
on Wasmer" before you deploy.

## What is in the repository

| File | Purpose |
| --- | --- |
| `wasmer/build.sh` | Builds `dist/wasmer/artex.wasm` (frontend, patched dependencies, `GOOS=wasip1 GOARCH=wasm`). |
| `wasmer/patches/` | Build-constraint fixes for `norma` (no process groups, no PTY) and `vt10x`, applied to a scratch copy at build time. `go.mod` is not changed for them. |
| `wasmer.toml` | The Wasmer package: the module, the `artex` command, the built-in skills at `/app/skills`. |
| `app.yaml` | The Wasmer Edge app: arguments, environment, managed Postgres, volumes. |
| `.github/workflows/wasmer.yml` | CI: a WASI compile check on every change, and a manual build (and optional deploy). |
| `traffic/sqlite_driver*.go` | The traffic index uses `ncruces/go-sqlite3` in the WASI build, because `modernc.org/sqlite` has no WebAssembly port. Native builds are unchanged. |
| `config/config.go` | `ARTEX_PG_WASMER_DB=1` reads the `DB_*` variables Wasmer injects for its managed database. |

## Toolchain

Stock Go compiles `GOOS=wasip1`, but its WASI port has no sockets, so the panel
could not listen or reach PostgreSQL. Wasmer's WASIX fork of Go,
[wasix-org/go](https://github.com/wasix-org/go), adds them. `go.mod` requires Go
1.26.11 and the fork's tagged releases are 1.25.5, so the build uses the fork's
`wasix-cgo-1.27.0` branch, pinned to a commit in `.github/workflows/wasmer.yml`.
This is also why the build does not go through Wasmer's Anybuild Go recipe, which
selects the 1.25 compiler.

## Deploying

### One-time account steps (yours, not automated)

1. Create a Wasmer account and install the CLI: <https://docs.wasmer.io/install>.
2. Create an access token in the Wasmer dashboard (user settings, access tokens).
3. In this GitHub repository, add the token as the Actions secret `WASMER_TOKEN`,
   and your Wasmer user or namespace as the Actions variable `WASMER_OWNER`.
4. Enable GitHub Actions on the fork (Actions tab) if it is still disabled.

### From GitHub Actions

Run the **wasmer** workflow manually (Actions, wasmer, Run workflow) with
`deploy` checked. It builds the WASIX toolchain, the frontend and
`artex.wasm`, then runs `wasmer deploy`. Without `deploy` it only uploads
`artex.wasm` as an artifact.

### From your machine

```bash
# 1. Build the WASIX Go toolchain once (needs any Go >= 1.24 to bootstrap).
git clone --branch wasix-cgo-1.27.0 https://github.com/wasix-org/go ~/go-wasix
(cd ~/go-wasix/src && GOTOOLCHAIN=local ./make.bash)

# 2. Build the module (Node 22 for the frontend).
GO=~/go-wasix/bin/go wasmer/build.sh

# 3. Deploy.
wasmer login
wasmer deploy --owner <your-wasmer-namespace>
```

### After the first deploy

- **Setup token.** As with Docker, the first visit to `/setup` asks for the
  one-time token printed at startup. Read it with
  `wasmer app logs <namespace>/artex` and look for `Setup token`.
- **Secrets.** Set the LLM key and anything else from `.env.example` as app
  secrets (`wasmer app secrets create ...` or the dashboard), for example
  `ANTHROPIC_API_KEY`. Do not put them in `app.yaml`, which is committed.
- **Data.** Task files, transcripts and the traffic index live on the
  `artex-data` volume, the JWT and secret keys on `artex-keys`. The database is
  Wasmer's managed PostgreSQL.

## What does not run on Wasmer

ARTEX is built around disposable Docker workers that run real tools (nmap,
nuclei, sqlmap, a browser) behind per-task egress proxies. None of that exists in
a WASIX instance: there is no Docker socket, no Linux userland, no raw sockets and
no way to start native binaries. The Wasmer app is therefore the panel only:

- `ARTEX_SANDBOX=required` stays on. The panel starts, serves the UI and API, and
  **refuses to start tasks** until an `artex-runner` is reachable. A runner can
  run on any Docker host you control (`ARTEX_RUNNER_URL`, `ARTEX_RUNNER_TOKEN` as
  app secrets), but it then has to be reachable from Wasmer over the internet,
  and the runner holds the Docker socket: put it behind TLS and a private
  network or tunnel, never on a bare public port. This split layout has not been
  tested; workers also cannot reach the panel's recording proxy (next item).
- **No traffic recording proxy** (`-proxy=` in `app.yaml`): Wasmer routes HTTP to
  one port, so `:8788` and the browser extension capture are off.
- **No agent isolation self-test.** It checks that agent processes run under a
  separate uid, and WASIX has no users, so `app.yaml` sets
  `ARTEX_ALLOW_UNISOLATED=1`. The startup log prints the degraded-isolation
  banner. This is acceptable only because no agent process runs in the instance
  (`ARTEX_SANDBOX=required`). Do not set `ARTEX_SANDBOX=off` on Wasmer.
- **No full-text body search** in the traffic index: the WASI SQLite build has no
  FTS5, and ARTEX falls back to metadata search, as it already does for any
  driver without FTS5.
- Skills under `/app/skills` come from the package and are read-only; changing
  them means a new deploy.
- Stdio MCP servers, the shared browser, Ghidra, ADB and the JEPA sidecar are
  separate services or processes and are not part of the Wasmer app.

## Known limits

- The WASIX build has been compile-checked and its startup was run to the
  database connection under a stock WASI runtime. It has not yet been run on
  Wasmer Edge itself; the first deploy is the first real test.
- `scaling.mode: single_concurrency` is what Wasmer's Anybuild sets for every Go
  app on WASIX. Wasmer does not document it further. The panel keeps sessions,
  the scheduler and live task streams in memory, so if Wasmer runs several
  instances at once, expect logins or live views to drop between them.
- `wasmer/patches/` pins small edits to `norma` and `vt10x`. When `go.mod` bumps
  either module, `wasmer/build.sh` fails if a patch no longer applies; refresh it
  then.
