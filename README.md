# awys-environment-kit

Template project for maintaining container definitions for AWYS (Agentic Workflow Your Stuff) environments.

## Overview

AWYS environments are containers that agents run inside, with a fixed set of tools, skills, and context assets. This kit provides:

1. **`containers/awys-base-image/`** - The foundation image (Fedora + Pi agentic harness) that all environments extend
2. **A pattern for defining your own environments** - Duplicate and customize for your needs

## Quick Start

### Building the Base Image

```sh
./build.sh awys-base-image
```

`build.sh` uses `podman` if present and falls back to `docker`. With no
arguments it builds every definition under `containers/`:

```sh
./build.sh                            # build everything, tagged :latest
./build.sh -t 1.0.0 awys-base-image   # tag a specific version
./build.sh --no-cache                 # rebuild from scratch
./build.sh --help                     # all options
```

Or invoke the engine directly:

```sh
podman build -t awys-base-image:latest containers/awys-base-image/
docker build -t awys-base-image:latest containers/awys-base-image/
```

### Running the Base Image

```sh
podman run -it --rm awys-base-image:latest
```

This drops you into the Pi agent runtime.

## Creating Your Own Environment

To create a custom environment, duplicate the base image pattern and extend it with your specific tools.

### Step 1: Create a New Directory

```sh
mkdir containers/my-python-env
```

### Step 2: Create a Containerfile

Create `containers/my-python-env/Containerfile`:

```dockerfile
FROM awys-base-image:latest

# Install your tools
RUN dnf install -y python3 python3-pip && dnf clean all

# Install Python packages
RUN pip3 install pytest requests

# Add custom skills or configuration
COPY skills/ /opt/skills/

WORKDIR /workspace
CMD ["pi"]
```

### Step 3: Build Your Environment

```sh
./build.sh my-python-env
```

Anything under `containers/` with a `Containerfile` is picked up automatically.

### Step 4: Run Your Environment

```sh
podman run -it --rm -v $(pwd):/workspace my-python-env:latest
```

## Example Environments

Here are some environment patterns you might create:

### Python Development

```dockerfile
FROM awys-base-image:latest
RUN dnf install -y python3 python3-pip git && dnf clean all
RUN pip3 install uv pytest black ruff
CMD ["pi"]
```

### Node.js Development

```dockerfile
FROM awys-base-image:latest
RUN dnf install -y nodejs24 git && dnf clean all
RUN npm install -g typescript eslint prettier
CMD ["pi"]
```

### Rust Development

```dockerfile
FROM awys-base-image:latest
RUN dnf install -y rust cargo git && dnf clean all
CMD ["pi"]
```

### Multi-Language

```dockerfile
FROM awys-base-image:latest
RUN dnf install -y python3 python3-pip nodejs24 git && dnf clean all
RUN pip3 install pytest && npm install -g typescript
CMD ["pi"]
```

## Directory Structure

```
awys-environment-kit/
├── README.md
├── build.sh                        # Builds anything under containers/
├── .github/workflows/
│   └── build-images.yml            # CI: builds, and publishes to GHCR
└── containers/                     # All container definitions live here
    ├── awys-base-image/            # Base image definition
    │   └── Containerfile           # Fedora + Pi
    └── my-custom-env/              # Your custom environment (create this)
        ├── Containerfile           # FROM awys-base-image + your tools
        └── skills/                 # Optional: custom skills
```

## Design Principles

| Principle | Rationale |
|-----------|-----------|
| **Images are built locally or in CI** | AWYS never builds containers - you control the build process |
| **Registry is the integration point** | Push images to any OCI registry, AWYS pulls from there |
| **Base image provides the agent runtime** | Environments only add tools - Pi handles agent execution |
| **Pin your versions** | Use specific tags (`awys-base-image:1.0.0`) not `:latest` in production |

## Base Image Contents

The `awys-base-image` provides:

| Component | Purpose |
|-----------|---------|
| Fedora 44 | Base OS with dnf, coreutils, shell tools |
| Node.js 24 | Runtime for Pi |
| Pi (`@earendil-works/pi-coding-agent`) | Agent runtime - execution loop, tool dispatch |

## Publishing to a Registry

### Manually

```sh
# Tag for your registry
podman tag my-python-env:latest ghcr.io/OWNER/awys-env-python:1.0.0

# Push
podman push ghcr.io/OWNER/awys-env-python:1.0.0
```

### With GitHub Actions

`.github/workflows/build-images.yml` builds every definition under
`containers/`, one matrix job each, and smoke-tests the result with
`pi --version` before anything is published. It picks up new directories
automatically - it asks `build.sh --list` what exists rather than hardcoding
names.

| Trigger | Behaviour |
|---------|-----------|
| Pull request | Build and smoke test only, no push |
| Push to the default branch | Build, smoke test, then push to GHCR |
| Manual run (`workflow_dispatch`) | Build; push only if you tick the `push` input |

Builds run on buildx with `cache-from/to: type=gha`, so layers are reused
across runs instead of reinstalling the toolchain every time. Tags come from
`docker/metadata-action`:

| Tag | When |
|-----|------|
| `sha-<short>` | Always |
| `<branch>` | Branch pushes |
| `pr-<number>` | Pull requests |
| `latest` | Default branch only |
| `<version>` | Pushing a semver git tag (e.g. `v1.0.0` -> `1.0.0`) |

`metadata-action` also stamps the standard `org.opencontainers.image.*` labels.
Authentication uses the built-in `GITHUB_TOKEN`, so no secrets need
configuring - but note that GHCR packages are **private on first publish**;
make the package public in its settings if AWYS pulls anonymously.

`build.sh` remains the local, zero-CI path: same Containerfiles, podman
instead of buildx.

## License

MIT
