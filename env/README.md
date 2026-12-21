# Testing Environments

This folder contains a Docker Compose file and scripts which create a three node
Couchbase Server cluster for testing couchbase-index-manager end to end. The cluster
runs the data, index, and query services on every node, and loads the `beer-sample`
and `travel-sample` buckets.

The default image is `couchbase:enterprise-8.0.0`. Any version may be selected by
passing a version number (`7.6.5`) or a full image name (`couchbase/server:7.6.5`).

## Bash (Linux, macOS, WSL)

```sh
./env/up.sh                 # start the cluster in the background and wait until it is ready
./env/exec.sh sync beer-sample ./beer-sample   # build the image and run against the cluster
./env/exec.sh --no-build sync --dry-run travel-sample ./travel-sample
./env/smoke-test.sh         # build the image and run the end to end smoke tests
./env/down.sh               # stop the cluster and delete its volumes
```

`exec.sh` mounts the [example](../example) folder at `/example` (the working directory)
and adds the connection options for the test cluster automatically.

`smoke-test.sh` requires a freshly started cluster, because it mutates indexes and asserts
on plans generated from the sample bucket starting state. Run `./env/down.sh && ./env/up.sh`
before each run. It uses the definitions in [example](../example) and the modified
definitions in [fixtures](./fixtures) to exercise create, update, drop, resize, and move.

If Docker builds run behind a TLS-intercepting proxy, set `CA_BUNDLE` to the path of a
CA bundle and it is passed to `docker build` as a secret.

The Couchbase web console is available at <http://localhost:8091> (Administrator/password).

## PowerShell

### Starting the Environment

```powershell
./env/Up.ps1 8.0.0
```

For an image other than Enterprise from the "couchbase" registry:

```powershell
./env/Up.ps1 couchbase/server:7.6.5
```

### Running couchbase-index-manager

In another shell window:

```powershell
./env/Exec.ps1 sync beer-sample ./beer-sample
```

### Stopping the Environment

First, press CTRL+C to stop the containers, then:

```powershell
./env/Down.ps1 8.0.0
```
