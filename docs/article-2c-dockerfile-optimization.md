# Dockerfile Optimization: Layer Caching and Fast Builds

I understood Docker immutability. I knew what Kernel Gateway was. I had the architecture planned out. Time to build the Dockerfile.

First attempt:

```dockerfile
FROM jupyter/minimal-notebook:python-3.11

COPY . /app
RUN pip install -r requirements.txt
RUN pip install jupyter-kernel-gateway

CMD ["jupyter", "kernelgateway", "--port=8888"]
```

Build time: 65 seconds.

I tested it. It worked. Then I realized I forgot to install nginx for the CORS proxy. Added one line:

```dockerfile
RUN apt-get update && apt-get install -y nginx
```

Rebuilt: 65 seconds again.

Changed nginx config. Rebuilt: 65 seconds.

Added scipy to requirements.txt. Rebuilt: 65 seconds.

**Every tiny change triggered a full rebuild**. Nothing was cached. I was reinstalling every package, every time.

This is when I learned about **Docker layer caching**—and why the order of instructions in a Dockerfile matters as much as the instructions themselves[^1].

## Understanding Docker Layers

Docker images aren't monolithic blobs. They're built in **layers**, like a stack of transparent sheets. Each Dockerfile instruction creates a new layer[^2].

```
Dockerfile                    →    Layers

FROM jupyter/minimal-notebook →    Layer 1: Base image (850 MB)
RUN apt-get install nginx     →    Layer 2: + nginx (45 MB)
COPY requirements.txt .       →    Layer 3: + requirements.txt (1 KB)
RUN pip install -r ...        →    Layer 4: + Python packages (300 MB)
COPY nginx.conf /etc/nginx/   →    Layer 5: + nginx config (5 KB)

                                   Final image: 1.2 GB
```

Each layer is **immutable and cached**. When you rebuild, Docker checks each layer:

1. Has this instruction changed?
2. Have any files it depends on changed?
3. If no → use cached layer
4. If yes → rebuild this layer **and all layers after it**

That last point is critical: **once caching breaks, all subsequent layers rebuild**.

### Why My First Dockerfile Was Slow

```dockerfile
FROM jupyter/minimal-notebook:python-3.11

COPY . /app          # ← This copies EVERYTHING
RUN pip install -r requirements.txt
```

Every time I changed **any file** (nginx.conf, README.md, even a comment), the `COPY . /app` layer invalidated. Docker then rebuilt the `pip install` layer, even though requirements.txt hadn't changed.

**Result**: 60-second pip install on every build, even for unrelated changes.

## The Optimization: Order Matters

The key insight: **Put slow, infrequently-changing steps early. Put fast, frequently-changing steps late**[^3].

**Bad order** (slow rebuilds):

```dockerfile
COPY . /app                          # Changes often → cache breaks
RUN pip install -r requirements.txt  # Slow, but depends on above
```

**Good order** (fast rebuilds):

```dockerfile
COPY requirements.txt /app/          # Changes rarely
RUN pip install -r requirements.txt  # Slow, but cached when possible
COPY . /app                          # Changes often, but fast
```

With this order:
- Edit code file → only COPY layer rebuilds → 2 seconds
- Edit requirements.txt → pip install layer rebuilds → 60 seconds

**The principle**: Minimize cache invalidation by ordering from least-frequently-changed to most-frequently-changed.

## My Actual Dockerfile: Line by Line

Here's the final Dockerfile from my project with detailed explanations:

```dockerfile
FROM jupyter/minimal-notebook:python-3.11
```

**Line 1: Choose base image**

I'm starting from `jupyter/minimal-notebook` instead of plain `python:3.11` because it includes[^4]:
- Python 3.11
- Jupyter packages (base libraries, not full Lab)
- Common scientific stack (numpy, pandas)
- A non-root user (`jovyan`)
- Conda environment setup

**Alternative I didn't choose**: `python:3.11-slim`
- Pros: Smaller base (122 MB vs 850 MB)
- Cons: Would need to manually install Jupyter, configure users, set up permissions

For my use case, the larger base saves dozens of configuration lines. The trade-off is worth it.

```dockerfile
USER root
WORKDIR /app
```

**Lines 3-4: Switch to root for system packages**

The base image runs as user `jovyan` (non-root). But I need to install nginx, which requires root.

`WORKDIR /app` sets the working directory for subsequent commands. All relative paths are now relative to `/app`.

```dockerfile
# Install nginx for CORS proxy
RUN apt-get update && \
    apt-get install -y nginx && \
    rm -rf /var/lib/apt/lists/*
```

**Lines 6-9: Install system packages**

**Why one RUN command?** Each RUN creates a layer. Combining commands reduces layers:

```dockerfile
# Bad: 3 layers
RUN apt-get update
RUN apt-get install -y nginx
RUN rm -rf /var/lib/apt/lists/*

# Good: 1 layer
RUN apt-get update && \
    apt-get install -y nginx && \
    rm -rf /var/lib/apt/lists/*
```

**Why `rm -rf /var/lib/apt/lists/*`?** The apt package lists are only needed during installation. Removing them reduces image size by ~40 MB.

**Why `&&` instead of `;`?** The `&&` operator means "only continue if previous command succeeded." If `apt-get update` fails, the build stops immediately. With `;`, it would continue and fail later, making debugging harder.

```dockerfile
# Copy dependencies first (for layer caching)
COPY requirements.txt .

# Install Python packages
RUN pip install --no-cache-dir -r requirements.txt
```

**Lines 11-15: Install Python dependencies**

**Critical optimization**: `COPY requirements.txt` happens **before** `RUN pip install`.

This creates a separate layer for the file copy. Docker checks: "Has requirements.txt changed?" If no, it uses the cached pip install layer (60 seconds saved).

**Why `--no-cache-dir`?** pip normally caches downloaded packages in `~/.cache/pip`. In a Docker image, this cache is never reused (each build is fresh), so it just wastes space. Disabling saves ~100 MB.

```dockerfile
# Install Jupyter Kernel Gateway (pinned version)
RUN pip install --no-cache-dir jupyter-kernel-gateway==2.5.2
```

**Lines 17-18: Install critical infrastructure**

**Why separate from requirements.txt?** Kernel Gateway is critical infrastructure—not an assignment dependency. By installing it separately, I make the version explicit and prevent accidental upgrades.

**Why pin the version?** `==2.5.2` ensures reproducibility. Thebe has compatibility requirements. Using `jupyter-kernel-gateway` (latest) could pull a breaking change.

**Real scenario**: Kernel Gateway 3.0 might change the API. By pinning to 2.5.2, I ensure my containers keep working even if a new version is released.

```dockerfile
# Copy configuration files
COPY nginx.conf /etc/nginx/nginx.conf
COPY start.sh /app/start.sh
RUN chmod +x /app/start.sh
```

**Lines 20-23: Add configuration**

These are the **last** COPY instructions, placed after all the slow package installations. These files change frequently during development, but the COPY is fast (~1 second).

**Volume mount trick**: In `docker-compose.yml`, I override nginx.conf with a volume mount:

```yaml
volumes:
  - ./nginx.conf:/etc/nginx/nginx.conf:ro
```

This means:
- The Dockerfile copies a default nginx.conf (image works standalone)
- docker-compose overrides it with a mount (development flexibility)

**Result**: Edit nginx.conf → `docker-compose restart` (5 sec), not `docker-compose build` (60 sec).

```dockerfile
EXPOSE 8888

USER root
CMD ["/app/start.sh"]
```

**Lines 25-28: Container runtime configuration**

`EXPOSE 8888` is **documentation only**. It doesn't actually open the port—that happens via `-p 8888:8888` in docker-compose.yml. But it tells users "this app expects port 8888."

`USER root`: Run start.sh as root. Why?
- nginx needs to bind to port 8888
- In containers, this is acceptable (isolation provides security)
- In production (Cloud Run), I'd use a non-root user with capabilities

`CMD ["/app/start.sh"]`: The command that runs when the container starts. My start.sh script starts both Kernel Gateway and nginx.

## Build Process Visualization

When you run `docker-compose build`, here's what happens:

```
Layer 1: FROM jupyter/minimal-notebook:python-3.11
  Status: Pull from Docker Hub (first time) or use local cache
  Size: 850 MB
  Cached: ✓ (base image rarely changes)

Layer 2: USER root + WORKDIR /app
  Status: Metadata only, no filesystem changes
  Size: 0 bytes
  Cached: ✓ (never changes)

Layer 3: RUN apt-get install nginx
  Status: Download nginx, install, clean up
  Size: +45 MB
  Cached: ✓ (Dockerfile unchanged)
  Time: 15 seconds (uncached), 0 seconds (cached)

Layer 4: COPY requirements.txt .
  Status: Copy file into image
  Size: +1 KB
  Cached: Only if requirements.txt unchanged
  Time: <1 second

Layer 5: RUN pip install -r requirements.txt
  Status: Download and install Python packages
  Size: +300 MB
  Cached: Only if Layer 4 cached
  Time: 55 seconds (uncached), 0 seconds (cached)
  ⚠️  THIS IS THE SLOW STEP

Layer 6: RUN pip install jupyter-kernel-gateway==2.5.2
  Status: Download and install Kernel Gateway
  Size: +5 MB
  Cached: ✓ (version pinned, unchanged)
  Time: 8 seconds (uncached), 0 seconds (cached)

Layer 7: COPY nginx.conf + start.sh
  Status: Copy configuration files
  Size: +5 KB
  Cached: ✗ (changes frequently)
  Time: <1 second

Final image: 1.2 GB
```

**Scenario 1: Edit nginx.conf**
- Layers 1-6: Cached (0 seconds)
- Layer 7: Rebuilt (1 second)
- **Total rebuild time: 1 second**

**Scenario 2: Add package to requirements.txt**
- Layers 1-4: Cached (0 seconds)
- Layer 5: Rebuilt (55 seconds)
- Layers 6-7: Rebuilt (9 seconds)
- **Total rebuild time: 64 seconds**

**Scenario 3: Fresh build (no cache)**
- All layers built from scratch
- **Total rebuild time: ~90 seconds**

## Container Registries: npm for Docker Images

Building images locally works for development. But for deployment, I need to:
1. Store the image somewhere permanent
2. Let deployment servers pull the image
3. Version images for rollbacks

**The solution**: Container registries[^5].

### The npm Analogy

If you've used npm, you already understand container registries:

**npm workflow**:
```bash
# Develop package locally
npm install dependencies
# Write code
npm run build

# Publish to registry
npm publish

# Others install
npm install your-package
```

**Docker workflow**:
```bash
# Build image locally
docker-compose build

# Publish to registry
docker push ghcr.io/username/assignment-1-runtime:latest

# Others pull
docker pull ghcr.io/username/assignment-1-runtime:latest
```

The pattern is identical: Build locally → Push to registry → Others download from registry.

### Docker Hub vs GitHub Container Registry (GHCR)

Two main registries exist:

**Docker Hub** (like npmjs.org)[^6]:
- Default registry
- Free for public images
- **Rate limits**: 100 pulls per 6 hours (anonymous), 200 pulls per 6 hours (free account)
- Separate from code repository

**GitHub Container Registry** (like GitHub Packages)[^7]:
- Integrated with GitHub
- Free for public images
- **No rate limits** for public images
- Lives alongside code
- Uses GitHub Actions for CI/CD

**Why I chose GHCR**:
1. **No rate limits**: Won't hit pull limits during development
2. **GitHub Actions integration**: Build and push in same workflow
3. **Permissions sync**: Uses GitHub repo permissions automatically
4. **Visibility**: Images listed on GitHub profile

For a personal project, GHCR is simpler and free. For enterprise, Docker Hub or private registries (AWS ECR, Google Artifact Registry) make more sense.

### The Complete CI/CD Workflow

Here's how code becomes a deployed container:

```
┌─────────────────────────────────────────┐
│  1. Developer (Me)                      │
│     - Edit requirements.txt             │
│     - Add scipy for model comparison    │
│     - Git commit + push to GitHub       │
└─────────────────────────────────────────┘
                 │
                 │ Push triggers webhook
                 ↓
┌─────────────────────────────────────────┐
│  2. GitHub Actions                      │
│     - Detects push to main branch       │
│     - Checks out code                   │
│     - Runs: docker build                │
│     - Tags: latest, sha-abc123          │
└─────────────────────────────────────────┘
                 │
                 │ docker push
                 ↓
┌─────────────────────────────────────────┐
│  3. GitHub Container Registry (GHCR)    │
│     - Receives image layers             │
│     - Stores: ghcr.io/user/image:latest │
│     - Stores: ghcr.io/user/image:sha123 │
│     - Image size: 1.2 GB                │
└─────────────────────────────────────────┘
                 │
                 │ docker pull (deployment)
                 ↓
┌─────────────────────────────────────────┐
│  4. Google Cloud Run                    │
│     - Pulls latest image from GHCR      │
│     - Deploys new revision              │
│     - Routes traffic to new containers  │
│     - Scales 0→N based on demand        │
└─────────────────────────────────────────┘
```

**The automation**: I push code. Everything else happens automatically. No manual builds. No manual deployments.

**Rollback capability**: If a deployment breaks, I can instantly deploy an earlier image:

```bash
gcloud run deploy assignment-1-runtime \
  --image ghcr.io/username/assignment-1-runtime:sha-abc123
```

Every git commit has a corresponding Docker image. Complete deployment history.

## Development Best Practices: What I Learned

After dozens of rebuild cycles and deployment iterations, here are the patterns that made Docker development tolerable:

### 1. Helper Scripts Save Time

Instead of typing long docker-compose commands repeatedly, create shortcuts:

`docker-helper.sh`:
```bash
#!/bin/bash

case "$1" in
  rebuild)
    echo "🔨 Rebuilding image and restarting..."
    docker-compose build && docker-compose down && docker-compose up -d
    docker-compose logs -f
    ;;
  restart)
    echo "♻️  Restarting container..."
    docker-compose restart
    ;;
  logs)
    docker-compose logs -f
    ;;
  shell)
    docker-compose exec assignment-1-runtime /bin/bash
    ;;
  *)
    echo "Usage: ./docker-helper.sh {rebuild|restart|logs|shell}"
    ;;
esac
```

**Time saved**: ~30 seconds per operation. Over 50 rebuilds, that's 25 minutes saved.

### 2. Volume Mounts for Configuration

```yaml
volumes:
  - ./nginx.conf:/etc/nginx/nginx.conf:ro
```

Edit nginx.conf → `./docker-helper.sh restart` → 5 seconds.

Without volume mount → `./docker-helper.sh rebuild` → 60 seconds.

### 3. .dockerignore for Faster Builds

Create `.dockerignore`:

```
.git/
.env
__pycache__/
*.pyc
node_modules/
.DS_Store
*.md
```

**Effect**: Excludes files from the build context. Speeds up `COPY . /app` operations and reduces image size.

**Example**: Without `.dockerignore`, the `.git` directory (50 MB) gets copied into every layer that includes `COPY .`. With it, only necessary files copy.

### 4. Multi-Stage Builds (Future Optimization)

For production, I could reduce image size with multi-stage builds:

```dockerfile
# Stage 1: Build dependencies
FROM jupyter/minimal-notebook:python-3.11 AS builder
COPY requirements.txt .
RUN pip install --user -r requirements.txt

# Stage 2: Runtime
FROM jupyter/minimal-notebook:python-3.11
COPY --from=builder /home/jovyan/.local /home/jovyan/.local
COPY nginx.conf /etc/nginx/nginx.conf
```

**Benefit**: Build artifacts (pip cache, build tools) don't make it into the final image. Reduces size by ~200-300 MB.

**Trade-off**: Slightly more complex Dockerfile. For my use case (1.2 GB is acceptable), the simplicity of single-stage is worth it.

## What We Built

The complete containerized ML comparison architecture:

```
┌────────────────────────────────────────┐
│  Docker Image (1.2 GB)                 │
│  ghcr.io/user/assignment-1-runtime     │
│                                        │
│  ┌──────────────────────────────────┐ │
│  │  nginx (Port 8888)               │ │
│  │  - CORS proxy                    │ │
│  │  - WebSocket upgrade handling    │ │
│  │  - Configured via volume mount   │ │
│  └──────────────────────────────────┘ │
│              │                         │
│              ↓                         │
│  ┌──────────────────────────────────┐ │
│  │  Kernel Gateway (Port 8889)      │ │
│  │  - Locked to localhost           │ │
│  │  - API endpoints                 │ │
│  │  - Kernel management             │ │
│  └──────────────────────────────────┘ │
│              │                         │
│              ↓                         │
│  ┌──────────────────────────────────┐ │
│  │  Python Kernel (IPython)         │ │
│  │  - scikit-learn, pandas, numpy   │ │
│  │  - Code execution                │ │
│  │  - State management              │ │
│  └──────────────────────────────────┘ │
└────────────────────────────────────────┘
```

**What we achieved**:
- ✓ Layer caching optimization (60-second rebuilds → 1-second for config changes)
- ✓ Container registry integration (GHCR)
- ✓ CI/CD automation (push code → auto-deploy)
- ✓ Reproducible environment (same image everywhere)
- ✓ Isolated execution (no dependency conflicts)
- ✓ Production-ready (deployable to Cloud Run)

**What we learned**:
- Docker layer order matters for caching
- Separate frequently-changing files from dependencies
- Container registries work like package registries
- Volume mounts enable fast iteration
- Dockerfile optimization can save minutes per build

## Next Steps: Production Deployment

We have optimized Docker images building in seconds. They're stored in GHCR. CI/CD automatically builds and publishes them.

But they're not deployed yet. Running locally is one thing. Running in production—handling authentication, HTTPS, scaling, monitoring, costs—is another.

The foundation is solid. The container works. The build is optimized. Now we need to deploy it to Google Cloud Run and make it production-ready.

---

## References

[^1]: Matthias, K., & Kane, S. P. (2018). *Docker: Up & Running*. O'Reilly Media. Chapter 3 covers layer caching and optimization strategies.

[^2]: Docker Inc. (2024). "Dockerfile Best Practices." *docs.docker.com*. Official guide to Dockerfile optimization and layer management.

[^3]: Miell, I., & Sayers, A. H. (2019). *Docker in Practice*. Manning Publications. Chapter 4 covers advanced Dockerfile techniques for faster builds.

[^4]: Jupyter Development Team. (2024). "Docker Stacks Documentation." *jupyter-docker-stacks.readthedocs.io*. Documentation for official Jupyter Docker images.

[^5]: Docker Inc. (2024). "Docker Registry Documentation." *docs.docker.com*. Official documentation on container registries and image distribution.

[^6]: Docker Inc. (2024). "Docker Hub Quickstart." *docs.docker.com/docker-hub*. Docker Hub features, limitations, and rate limits.

[^7]: GitHub. (2024). "Working with the Container Registry." *GitHub Docs*. GHCR documentation, authentication, and GitHub Actions integration.
