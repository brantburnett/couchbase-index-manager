# Agent Notes

Guidance for AI agents working in this repository, collected while testing it end to end.

## Layout

- `packages/couchbase-index-manager`: library (sync planning, index definitions, Couchbase access). Has the unit tests.
- `packages/couchbase-index-manager-cli`: CLI wrapper (`commander`, `@inquirer/confirm`). No unit tests; covered by the smoke test.
- `example/`: index definitions for the `beer-sample` and `travel-sample` buckets.
- `env/`: Docker Compose test cluster, helper scripts, smoke test, and `fixtures/` with modified definitions.
- Lerna (Nx) runs `build`, `lint`, and `test` across both packages from the root.

## Commands

```sh
npm ci
npm run build    # tsc for both packages
npm run lint     # eslint for both packages, then markdownlint on all *.md
npm test         # jest (library package only)
npm audit --omit=dev   # runtime dependencies, should report 0 vulnerabilities
```

Set `NX_NO_CLOUD=true` where outbound network is restricted. Lerna 10 otherwise attempts to reach
`cloud.nx.app`. The failure is harmless but noisy.

## End-to-end testing with Docker

Always verify behavior changes against a real cluster, not only with unit tests.

```sh
./env/down.sh && ./env/up.sh   # fresh 3 node cluster, about 75 seconds
./env/smoke-test.sh            # builds the image and runs every scenario, exits non-zero on failure
./env/exec.sh --no-build sync --dry-run beer-sample ./beer-sample   # ad hoc runs
```

- `smoke-test.sh` needs a fresh cluster every run. It mutates indexes and asserts on plans built from the
  sample bucket starting state. A second run on the same cluster fails.
- To compare against the previous release, build the old commit as a separate tag and pass `--image <tag>`.
  Expected differences should be limited to intentional fixes.
- `up.sh` waits for the cluster to rebalance, the sample buckets to load, and all sample indexes to be
  `Ready`. Do not skip the wait: sample loading is asynchronous and creates indexes, which changes sync plans.
- Node hostnames (`node1.cbindexmgr`, etc.) resolve only on the `cbindexmgr` Docker network. The host can
  reach only port 8091. The SDK also needs the data service ports, so run the CLI in a container on that
  network (the scripts do this), not from the host.
- REST checks: `docker exec cbindexmgr-node1-1 curl -sf -u Administrator:password http://localhost:8091/indexStatus`.
  The response contains nested objects (`partitionMap`). Parse it with `node`, not `grep`.

### Sandbox and proxy issues

- If `docker` reports it cannot connect to the daemon, start it: `dockerd > /tmp/dockerd.log 2>&1 &`.
- Behind a TLS-intercepting proxy, `npm ci` in `docker build` fails with `SELF_SIGNED_CERT_IN_CHAIN`.
  Pass the proxy CA as a BuildKit secret: `CA_BUNDLE=/path/to/ca.crt ./env/smoke-test.sh`, or
  `docker build --secret id=ca_bundle,src=/path/to/ca.crt .`. The Dockerfile sets `NODE_EXTRA_CA_CERTS`
  only when the secret is present.
- The published image is multi-platform (amd64, arm64). CI builds arm64 under QEMU, where Node.js 26 has
  crashed intermittently with SIGILL during `npm ci`. The Dockerfile therefore runs the `build` and `deps`
  stages on `$BUILDPLATFORM`, and installs the target's packages with `npm ci --ignore-scripts --cpu`. Only
  file copies run for the target platform. Keep Node.js out of target-platform `RUN` steps.
- To test arm64 locally, register QEMU (`docker run --privileged --rm tonistiigi/binfmt --install arm64`;
  first mount binfmt_misc at `/proc/sys/fs/binfmt_misc` if it is not mounted), then
  `docker buildx build --platform linux/amd64,linux/arm64 -t <tag> .` and `docker run --platform linux/arm64 <tag> --version`.
- Compose `command:` blocks wrap scripts in `bash -c "..."`. A literal `"` inside must be written `\"`,
  or it ends the outer string. Use `curl -f` in retry loops, or HTTP errors count as success.

### Behaviors that look like bugs but are expected

- Reading definitions from stdin (`-`) forces non-interactive mode, so the plan is not printed.
- `ALTER INDEX ... move` runs asynchronously on the server. The sync finishes before the move does, so an
  immediate re-sync may still plan the same `Move`. Poll for up to about a minute.
- Sync never drops indexes that are not in the definitions. Drops happen only via `lifecycle.drop` or
  lowered `manual_replica` counts. `--safe` removes drops and unsafe updates from the plan.
- The `--build-timeout` value is ignored (default used) when it is not a whole number.

## CI workflow

- `.github/workflows/build.yml` runs `test` (Node.js matrix, lint on 26), then `docker` and `npm` in parallel.
- Branch protection requires a check named `build`. The `build` job is a gate that fails when any other job
  fails or is skipped. Keep its name, and add new jobs to its `needs`.
- npm publishing uses trusted publishing (OIDC), configured on npmjs.com for this workflow file name. Do not
  rename the file or add an npm token.
- The workflow grants no default token permissions. Each job declares its own.
- Docker Hub login uses the `DOCKER_USERNAME` and `DOCKER_PASSWORD` secrets. Docker Hub OIDC requires an
  organization, and the image is published under a personal namespace.

## Dependency and toolchain constraints

- Supported Node.js lines are 22, 24, and 26 (CI tests all three). The Docker image and devcontainer use 26.
- The library package keeps CommonJS-compatible runtime dependencies (`chalk` 4, `js-yaml` 5) so it can be
  `require`d by consumers on any supported Node version. Do not move it to ESM-only packages such as
  `chalk` 5+ without changing the module format.
- The CLI uses ESM-only packages (`commander` 15, `@inquirer/confirm`) through Node's `require(esm)`. Its
  `engines` field follows `@inquirer/confirm` (`^22.22.2 || ^24.15.0 || >=26.0.0`).
- TypeScript is pinned to `~6.0`, because `typescript-eslint` supports `<6.1.0`. Check its peer range
  before upgrading TypeScript.
- Babel 8 (Jest transform only) requires Node `>=22.18` for development.
- Root `package.json` `overrides` pin patched `glob`, `minimatch`, `semver`, and `katex` for transitive
  dependencies of lerna, jest, and markdownlint. Patched `tar` is pinned for couchbase's `cmake-js` only.
  Remove each one once upstream ships a fixed range, then re-run `npm audit`, the build, the tests, and the smoke test.
- Never override `tar` globally. `tar` 8 changed `tar.x()` without `file` to return a Promise instead of a
  stream, which breaks `pacote` and `lerna` (they require `tar` 7). Until they support `tar` 8, a full
  `npm audit` reports `tar` (high) through `lerna`. That is development tooling only; `npm audit --omit=dev` is clean.
- Before adding an override across a major version, check that every consumer still works with the API it
  calls. `npm ls <pkg>` lists the consumers.
- `index-manager.ts` imports the SDK's internal `couchbase/dist/httpexecutor`. Check it still exists after
  every Couchbase SDK upgrade, and run the smoke test (it exercises `/indexStatus` and `/pools/default`).

## Code gotchas

- TypeScript 6 enables `strict` by default and target ES2023 enables `useDefineForClassFields`. Fields on
  `IndexDefinition` are assigned dynamically by `applyOverride`, so they use `declare`. Making them regular
  fields would define every optional field as `undefined` on each instance.
- Couchbase SDK errors (for example `AuthenticationFailureError`) can have an `undefined` `stack`. Print
  `err.stack ?? err`.
- lodash `isArrayLike` returns `true` for strings. Use `typeof path === 'string'` checks for path arguments.
- `tsc` compiles `*.spec.ts` into `dist/` as well, so spec files must type-check (for example, full `SyncOptions` objects).
