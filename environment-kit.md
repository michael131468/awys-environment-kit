# Plan: `awys-environment-kit`

Implementation plan for a **standalone repository**, separate from the `awys`
monorepo. Written to be handed to a fresh session with no prior context.

---

## 1. Context

AWYS ("Agentic Workflow Your Stuff") is a self-hosted system for defining and
running agentic workflows. One of its features is **Environments**: containers
that agents run inside, with a fixed set of tools, skills, and context assets.

The AWYS backend is a FastAPI service that runs *as a container*. Building
container images from inside a container requires privileged access (a mounted
container socket, DinD, or rootless BuildKit with userns setup) — all of which
are awkward and, given that users supply their own Containerfiles, a code
execution risk.

**The resolution: AWYS never builds anything.** Users define environments as
git repositories built by ordinary CI (or locally with podman), pushed to an
OCI registry. The AWYS backend only *inventories* the resulting images.

This plan covers the kit that makes that easy. The backend-side inventory
feature is separate work in the `awys` repo and is **not** part of this plan;
see §9 for the contract it depends on.

### The base image

All AWYS environments are built on top of **`awys-base-image`**, which combines:

- **Fedora** (upstream) — the base OS
- **Pi** — the agentic harness that provides the agent runtime

This base image lives in this repository (`containers/awys-base-image/`) and is
built and pushed by the kit's CI. Environment authors write Containerfiles that
`FROM` this image, adding their specific tools, skills, and configuration.

The base image reference is hardcoded in each environment's Containerfile —
users pin to a specific version tag and update manually when upgrading. See
§3.1 for details.

### Decisions already made — do not relitigate

| Decision | Rationale |
|---|---|
| Forge-agnostic core; **no build logic in CI YAML** | Self-hosters use GitHub, GitLab, Forgejo, or no forge. YAML logic can't be tested locally and can't be ported. |
| **The registry is the integration point**, not the forge | One integration in AWYS instead of per-forge API clients and tokens. Works with hand-built images. |
| Metadata travels as **OCI image labels** | Self-describing images; AWYS needs no sidecar database of build metadata. |
| Must work with **zero CI** | `awys-env build && awys-env push` with plain podman is the baseline. CI is a thin wrapper over the same entrypoint. |
| Shared CI ships as **versioned includes**, not copied files | Template repos are copy-once and drift; a bug becomes unfixable in every downstream fork. |
| **Separate repo** from `awys` | Different audience, different release cadence, users will fork it. |

### Non-goals

- No build *service*, job queue, or log streaming — that design was rejected.
- No privileged container runtime anywhere in AWYS.
- No GitHub/GitLab API integration (no forge tokens in the backend).
- Not a general-purpose container build tool. It builds AWYS environments.

---

## 2. What the kit is

A repo providing:

1. **The Pi harness base image** — Fedora + Pi agentic harness, built and
   published by this repo. This is the foundation all environments extend.
2. **A manifest format** (`awys-environment.yaml`) describing an environment.
3. **`awys-env`** — a POSIX shell entrypoint: `validate`, `build`, `push`,
   `init`, `register`.
4. **A GitHub reusable workflow** and **a GitLab CI/CD component**, both thin
   wrappers calling `awys-env`.
5. **An example environment** that the kit's own CI builds as a smoke test.

### Distribution: kit + `init`, not a template repo

GitHub template repositories cannot be subdirectories, and "Use this template"
copies the whole repo — including the kit's own machinery. Rather than split
into two repos, `awys-env init` scaffolds a new environment into the current
directory.

A separate thin template repo can be added later if there's demand for the
"Use this template" button. Don't build it now.

---

## 3. Repo layout

```
awys-environment-kit/
├── README.md
├── LICENSE
├── containers/                       # container definitions
│   └── awys-base-image/              # AWYS base image (Fedora + Pi)
│       ├── Containerfile             # FROM fedora:latest, installs Pi
│       ├── VERSION                   # semver for the base image
│       └── rootfs/                   # files to COPY into the image
│           └── ...
├── bin/
│   └── awys-env                      # single entrypoint, subcommands
├── lib/
│   ├── manifest.sh                   # parse + validate
│   └── labels.sh                     # manifest -> OCI labels
├── schema/
│   └── awys-environment.schema.json  # JSON Schema (editors + optional CI)
├── scaffold/                         # what `awys-env init` writes out
│   ├── awys-environment.yaml
│   ├── Containerfile                 # FROM awys-base-image:<version>
│   ├── skills/.gitkeep
│   └── README.md
├── examples/
│   └── python-dev/                   # FROM awys-base-image, adds Python tooling
├── templates/                        # GitLab components MUST live here
│   ├── build-base.yml                # reusable: build awys-base-image
│   └── build-environment.yml
├── .github/workflows/
│   ├── build-base.yml                # builds + pushes awys-base-image
│   ├── build-environment.yml         # reusable: on: workflow_call
│   └── ci.yml                        # the kit's own tests
└── tests/
    └── test_build.sh
```

---

## 3.1. The base image (`containers/awys-base-image/`)

The AWYS base image is the foundation for all AWYS environments. It is
built from this repository and published to the same registry as environments.

**Image name:** `awys-base-image` (e.g., `ghcr.io/OWNER/awys-base-image:1.0.0`)

**Contents:**

| Layer | What it provides |
|---|---|
| Fedora (upstream) | Base OS, dnf, coreutils, common shell tools |
| Pi agentic harness | The agent runtime — execution loop, tool dispatch, context management |

**What environments inherit:**

- A working shell environment (`/bin/sh`, `bash`, common POSIX tools)
- The Pi agent runtime, ready to execute workflows
- A non-root user for agent execution (security boundary)
- Standard paths for skills (`/opt/skills/`) and context assets (`/opt/context/`)

**Versioning:**

The base image version lives in `containers/awys-base-image/VERSION` (semver).
Tags produced:

- `:<version>` — from VERSION file
- `:<git-sha>` — short SHA
- `:latest` — on release builds only

Environment Containerfiles pin to a specific version:

```dockerfile
FROM ghcr.io/OWNER/awys-base-image:1.0.0
# Add environment-specific tools...
```

Users update the version manually when upgrading — no automatic floating tags.

---

## 4. The manifest — this is the contract

`awys-environment.yaml`, at the root of an environment repo:

```yaml
schemaVersion: 1

name: python-dev                    # ^[a-z0-9][a-z0-9-]{1,62}$
version: 0.1.0                      # semver
description: Python 3.12 with uv and pytest

# Freeform, surfaced in the AWYS UI for filtering.
tools:
  - python
  - uv
  - pytest
skills: []                          # skill names baked into the image

build:
  containerfile: Containerfile
  context: .
  args: {}                          # --build-arg passthrough
  platforms:                        # single-entry only for now, see §8
    - linux/amd64

registry:
  image: ghcr.io/OWNER/awys-env-python-dev   # repository, no tag
```

Required: `schemaVersion`, `name`, `version`, `registry.image`.
Everything else has defaults (`build.containerfile: Containerfile`,
`build.context: .`, `build.platforms: [linux/amd64]`).

`schemaVersion` is an integer and gates forward compatibility — the backend
must reject manifests whose version it doesn't recognise rather than guessing.

### Tags produced

Every build produces, on the `registry.image` repository:

- `:<version>` — from the manifest
- `:<git-sha>` — short SHA, or `unknown` outside a git checkout
- `:latest` — only when `--latest` is passed

### OCI labels

Standard, for registry UIs and general tooling:

| Label | Source |
|---|---|
| `org.opencontainers.image.title` | `name` |
| `org.opencontainers.image.description` | `description` |
| `org.opencontainers.image.version` | `version` |
| `org.opencontainers.image.source` | git remote URL, if any |
| `org.opencontainers.image.revision` | full git SHA, if any |
| `org.opencontainers.image.created` | RFC 3339 build timestamp |

AWYS-specific:

| Label | Value |
|---|---|
| `dev.awys.schema.version` | `"1"` |
| `dev.awys.environment.name` | `name` |
| `dev.awys.environment.tools` | JSON array as a string, e.g. `["python","uv"]` |
| `dev.awys.environment.skills` | JSON array as a string |
| `dev.awys.environment.manifest` | **base64 of the entire manifest YAML** |

The last one matters: the full manifest rides along in the image, so the
backend can parse any field without the kit and backend having to agree on a
new label every time the schema grows. The flat labels above it exist for
human readability in registry UIs. Manifests are small; label size is not a
practical concern.

---

## 5. `awys-env` CLI

POSIX `sh` (not bash-only). Dependencies, checked up front with a clear error:

- `yq` (v4, mikefarah) — YAML parsing
- `podman` **or** `docker` — auto-detected, `podman` preferred
- `git` — optional; absent or non-repo degrades gracefully

```
awys-env init [--name NAME] [DIR]      scaffold a new environment
awys-env validate [-f MANIFEST]        structural validation, exit 1 on failure
awys-env build    [-f MANIFEST] [--latest] [--tag EXTRA]
awys-env push     [-f MANIFEST] [--latest]
awys-env register [-f MANIFEST] --url URL --token TOKEN
```

Notes:

- `build` and `push` are separate so CI can build on PRs without pushing.
- `build` runs `validate` first.
- All commands accept `-f/--manifest`, defaulting to `./awys-environment.yaml`.
- `register` POSTs the image reference to an AWYS instance (§9). It is the
  last phase and can be stubbed until the backend endpoint exists.
- Exit non-zero with a message on stderr for every failure path. CI depends on
  this.

### Validation scope

Shell-level structural checks only: required fields present, `name` matches
the regex, `version` is semver, `registry.image` has no tag, the referenced
Containerfile exists. Ship the JSON Schema for editor integration and offer an
*optional* CI step using `check-jsonschema`, but do not make Python a hard
dependency of `build`.

---

## 6. CI wrappers

Both are thin. If either grows conditional logic, that logic belongs in
`awys-env` instead.

### GitHub reusable workflow

`.github/workflows/build-environment.yml`, `on: workflow_call`.

Inputs: `manifest` (default `awys-environment.yaml`), `push` (bool, default
`true`), `latest` (bool, default `false`), `registry` (default `ghcr.io`).
Secrets: `registry_username`, `registry_password`, `awys_token` (optional).

Steps: checkout (`fetch-depth: 0` for tags) → install `yq` → registry login →
`awys-env build` → `awys-env push` (when `push`) → `awys-env register` (when
`awys_token` set).

Consumed as:

```yaml
jobs:
  build:
    uses: OWNER/awys-environment-kit/.github/workflows/build-environment.yml@v1
    secrets: inherit
```

### GitLab CI/CD component

`templates/build-environment.yml`, declaring `spec:inputs` mirroring the
GitHub inputs. Runs in an image with podman + yq. Consumed as:

```yaml
include:
  - component: $CI_SERVER_FQDN/OWNER/awys-environment-kit/build-environment@v1
```

Both must be tagged `v1` and that tag moved on compatible releases — users pin
to it.

---

## 7. Implementation phases

Each phase should end green and committed. Phases 0–1 establish the base image;
phases 2–6 build the environment tooling; phases 7–10 add CI and docs.

**Phase 0 — Repo bootstrap**
Init repo, LICENSE, README skeleton, `shellcheck` config. Copy §1's decision
table into the README so the reasoning survives.

**Phase 1 — Base image**
Create `containers/awys-base-image/Containerfile` (FROM fedora, install Pi
agentic harness), `containers/awys-base-image/VERSION`, and any
`containers/awys-base-image/rootfs/` files needed. The base image must be
buildable with plain `podman build`.
*Done when:* `podman build -t awys-base-image:local containers/awys-base-image/`
succeeds and the
resulting image can run `pi --version` (or equivalent smoke test).

**Phase 2 — Manifest**
Write `schema/awys-environment.schema.json` and the `scaffold/` files. Write
`examples/python-dev/` as a real, buildable environment that FROMs the base.
*Done when:* the example manifest validates against the schema with
`check-jsonschema`.

**Phase 3 — `validate`**
`bin/awys-env` skeleton with subcommand dispatch, dependency preflight, and
`lib/manifest.sh`.
*Done when:* valid manifests exit 0; each of the six failure modes in §5 exits
1 with a distinct message. Cover with `tests/test_build.sh`.

**Phase 4 — `build`**
`lib/labels.sh` computes the §4 label set. Invoke the detected engine with
`--label`, `--build-arg`, `--platform`, and the tag list.
*Done when:* `awys-env build -f examples/python-dev/awys-environment.yaml`
produces a local image, and `podman inspect` shows every expected label with
`dev.awys.environment.manifest` decoding back to the original YAML.

**Phase 5 — `push`**
Push all computed tags. No login handling — that is the caller's job.
*Done when:* verified against a local `registry:2` container.

**Phase 6 — `init`**
Copy `scaffold/`, substituting name and a placeholder registry path. The
scaffold Containerfile FROMs `awys-base-image` with a placeholder version.
*Done when:* `awys-env init --name demo /tmp/demo && cd /tmp/demo &&
awys-env validate` passes.

**Phase 7 — GitHub CI (base image)**
Add `build-base.yml` workflow that builds and pushes `awys-base-image` on
changes to `containers/awys-base-image/`. Triggers on push to main and manual
dispatch.
*Done when:* the base image lands in GHCR.

**Phase 8 — GitHub CI (environments)**
The reusable workflow, plus the kit's own `ci.yml` running shellcheck, the
test script, and a real build of `examples/python-dev`.
*Done when:* the kit's CI is green and the example environment image lands in GHCR.

**Phase 9 — GitLab component**
Port both workflows. Only the YAML differs.
*Done when:* validated against a GitLab instance, or the component lints
cleanly if none is available — say which.

**Phase 10 — `register`**
Blocked on the backend endpoint. Implement against §9's contract, behind a
clear "backend endpoint not yet available" error if unimplemented.

**Phase 11 — Docs**
README: quickstart (local, no CI), the base image reference, the manifest
reference, the label table, both CI snippets, and how AWYS consumes the result.

---

## 8. Open questions — raise, don't guess

1. **Pi installation.** How is Pi installed in the base image? Options:
   - Binary release from a URL (specify release URL or use latest?)
   - Built from source in a multi-stage build
   - Installed via package manager (if Pi publishes RPMs/DNF repo)
   Confirm the installation method before implementing Phase 1.
2. **Base image registry.** Where does `awys-base-image` get published?
   Same GHCR namespace as environments, or a dedicated location?
3. **Multi-arch.** `build.platforms` is a list, but multi-arch needs manifest
   lists and `podman manifest` orchestration. Phases 1–7 assume single-arch and
   should **error** if more than one platform is listed, rather than silently
   building one. Confirm before designing further.
4. **Registry default.** The example targets `ghcr.io`. Should `init` prompt,
   or leave a placeholder that fails validation until edited? Latter is safer.
5. **Skills.** `skills: []` is in the manifest and labels, but how skills are
   *materialised* into the image is undefined — the Containerfile author's job
   today. If AWYS gains a skill format, this needs revisiting.
6. **Signing.** cosign/sigstore signing of pushed images is plausibly wanted
   for a self-hosted tool, but is out of scope here.

---

## 9. Contract with the AWYS backend

Not implemented by this plan — recorded so the kit builds against something
stable. The backend work lives in the `awys` repo.

**Backend responsibilities:** given an image reference, pull its config blob,
read the `dev.awys.*` labels, base64-decode `dev.awys.environment.manifest`,
and store an `Environment` row keyed by image reference and digest. Reject
unrecognised `dev.awys.schema.version` values.

**Discovery, in implementation order:**

1. Manual add by image reference (always required; no config)
2. `awys-env register` — CI posts the reference after a successful push
3. Registry catalog polling — reconciliation for out-of-band images

**Registration endpoint** (backend, to be built):

```
POST /environments/register
Authorization: Bearer <token>
{"image": "ghcr.io/owner/awys-env-python-dev:0.1.0"}
```

Idempotent on `(image, digest)`. Returns the stored environment record.
