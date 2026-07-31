# Floor Control

[![CI](https://github.com/bumbens/Floor-Control-API/actions/workflows/ci.yml/badge.svg)](https://github.com/bumbens/Floor-Control-API/actions/workflows/ci.yml)

A floor control service for a push-to-talk radio group system, built for the Motorola
Interview Challenge (Option 2 - coding challenge).

Implements the REST API described in `openapi.yaml`: obtaining and releasing the floor
for a radio group, plus six bonus features (priority preemption, current-holder lookup,
automatic floor timeout, audit history, CI, and Kubernetes deployment).

## Architecture

- One Elixir `GenServer` process per group (`FloorControl.FloorServer`), holding the
  floor state (`holder`, `priority`, `history`, `timeout_token`) for that group only.
  `timeout_token` is a unique reference identifying the current grant, so a stale
  auto-release timer from an earlier grant can never release a later one. Requests to obtain
  or release the floor are messages to that process, so they are serialized by the
  process's own mailbox - no explicit locks are needed to avoid race conditions.
- `Registry` maps a `group_id` to its process; `DynamicSupervisor` creates a process for
  a group the first time it's needed and supervises it.
- `Plug.Router` + `Bandit` handle HTTP; `Jason` handles JSON encoding/decoding.

## Running with Docker

Build the image:

```
docker build -t floor_control .
```

Run it:

```
docker run -p 8080:8080 floor_control
```

The service listens on port 8080 by default. To use a different port:

```
docker run -p 9090:9090 -e PORT=9090 floor_control
```

## Running locally (without Docker)

Requires Elixir ~> 1.17.

```
mix deps.get
mix run --no-halt
```

## API examples

The examples below use Windows `cmd` syntax (a single line, with escaped quotes in
the JSON body). On macOS/Linux/PowerShell, the same requests work with normal
single-quoted JSON bodies and optional line continuations.

Obtain the floor:

```
curl -X POST http://localhost:8080/groups/group-alpha/floor -H "Content-Type: application/json" -d "{\"userId\": \"user-456\"}"
```

With a priority (bonus - higher priority preempts the current holder):

```
curl -X POST http://localhost:8080/groups/group-alpha/floor -H "Content-Type: application/json" -d "{\"userId\": \"user-456\", \"priority\": 5}"
```

Release the floor:

```
curl -X DELETE http://localhost:8080/groups/group-alpha/floor/user-456
```

Get the current holder (bonus):

```
curl http://localhost:8080/groups/group-alpha/floor
```

Get the floor's history for a group (bonus):

```
curl http://localhost:8080/groups/group-alpha/floor/history
```

## Bonus features implemented

- **Floor timeout** - the floor is automatically released 30 seconds after being
  obtained, unless released manually first. The duration is configurable via
  `config :floor_control, :floor_timeout_ms` (defaults to 30 000 ms); tests use
  this to shorten it.
- **List floor holder** - `GET /groups/:groupId/floor` returns the current holder and
  priority for a group.
- **Prioritized request** - `POST .../floor` accepts an optional `priority` field: a
  higher priority than the current holder's preempts the floor. Equal priority does
  not preempt (protects an in-progress transmission).
- **Audit history** - `GET /groups/:groupId/floor/history` returns the list of past
  floor grants for a group (most recent first).
- **CI** — tests run automatically on every push/PR via GitHub Actions
  (`.github/workflows/ci.yml`).
- **Kubernetes deployment** — manifests in `k8s/` for running the service on a local
  `kind` cluster; see "Running on Kubernetes" below.

## Known limitations / deliberate trade-offs

- **State is in-memory, single instance.** The floor state for each group lives only
  in that group's process memory - there's no database behind it. This means the
  design only works correctly with one running instance of the app. Running multiple
  copies at once (e.g. for scaling) would break the "one holder per group" guarantee,
  since each copy would have its own separate state, unaware of the others. Fixing
  this properly would mean moving the state somewhere shared (e.g. a database), which
  is out of scope for this task.
- **Identity and priority come from the request body/path, unvalidated against any
  auth system.** In production, `userId` and `priority` should come from a token issued
  by an authorization system rather than trusted client input. A concrete consequence:
  the preemption check only compares priority values, not identity - the same user can
  call `obtain` again with a higher `priority` and "preempt themselves," effectively
  self-escalating without any authorization check. This is a direct symptom of trusting
  client-supplied priority rather than a separate bug.
- **No push notifications.** The API is plain request/response. A preempted user only
  finds out via a subsequent GET or a failed DELETE - a production system would need a
  push channel (e.g. WebSockets/SSE) to notify clients in real time.
- **Process restart policy is `:temporary`.** Since state is in-memory only, restarting
  a crashed process would just come back empty, which would misrepresent the floor as
  free. Not auto-restarting is the more honest behavior.
- **GET does not distinguish "never used" from "currently empty."**
  `GET /groups/:id/floor` returns `200` with a `null` holder for a group that has never
  had any activity, the same as for a group that's simply empty right now — there's no
  separate registry of known groups to tell the two apart. A typo in `groupId` will
  silently look like an empty floor rather than a clear error.


## Running on Kubernetes (bonus, via kind)
 
Manifests are in `k8s/` (`deployment.yaml`, `service.yaml`). `replicas: 1` and
`strategy: Recreate` are deliberate — see "Known limitations" above.
 
```
kind create cluster --name floor-control
docker build -t floor_control:latest .
kind load docker-image floor_control:latest --name floor-control
kubectl apply -f k8s/deployment.yaml
kubectl apply -f k8s/service.yaml
kubectl port-forward service/floor-control 8080:8080
```
 
The API is then reachable at `http://localhost:8080`, same as with plain Docker.

## Tests

```
mix test
```

Tests also run automatically on every push and pull request via GitHub Actions
(`.github/workflows/ci.yml`).