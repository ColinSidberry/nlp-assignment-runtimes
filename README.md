# NLP Assignment Runtimes

Containerized Python execution environments for Northeastern NLP course assignments. Each assignment runs in an isolated Docker container with Jupyter Kernel Gateway, deployed to Google Cloud Run.

## Overview

This repository is the **backend runtime layer** in a three-repository system for interactive NLP assignment viewing:

```
┌─────────────────────────────────────────┐
│  GitHub: nlp-assignments                │
│  requirements.txt for each assignment   │
└─────────────────┬───────────────────────┘
                  │ Backend reads requirements
                  ▼
┌─────────────────────────────────────────┐
│  Backend: nlp-assignment-runtimes       │
│  (THIS REPO)                            │
│  ├── assignment-1-bayes/                │
│  │   ├── Dockerfile                     │
│  │   └── requirements.txt               │
│  ├── assignment-2-neural/               │
│  └── assignment-3-ngrams/               │
└─────────────────┬───────────────────────┘
                  │ CI/CD builds Docker images
                  ▼
┌─────────────────────────────────────────┐
│  Google Cloud Run                       │
│  ├── assignment-1-runtime.run.app       │
│  ├── assignment-2-runtime.run.app       │
│  └── assignment-3-runtime.run.app       │
└─────────────────┬───────────────────────┘
                  │ WebSocket connections
                  ▼
┌─────────────────────────────────────────┐
│  Frontend: nlp-assignment-viewer        │
│  Sends code cells for execution         │
└─────────────────────────────────────────┘
```

## Architecture

### Three-Repository System

| Repository | Role | Technology | Hosting |
|------------|------|------------|---------|
| **[nlp-assignments](https://github.com/YOUR_USERNAME/nlp-assignments)** | Stores notebooks and dependencies | Jupyter, Python | GitHub |
| **[nlp-assignment-viewer](https://github.com/YOUR_USERNAME/nlp-assignment-viewer)** | Interactive web viewer | React, Vite, Thebe | Vercel |
| **[nlp-assignment-runtimes](https://github.com/YOUR_USERNAME/nlp-assignment-runtimes)** (this repo) | Python execution environments | Docker, Jupyter Kernel Gateway | Google Cloud Run |

## Design Philosophy

### One Backend Per Assignment

Each assignment gets its own isolated runtime environment:

**Benefits**:
- ✅ Clean dependency isolation (no version conflicts)
- ✅ Independent scaling and versioning
- ✅ Easy debugging and maintenance
- ✅ Each assignment evolves independently

**Architecture Pattern**:
```
Frontend Route              Backend Service
──────────────────         ───────────────────────────
/bayes-sentiment      →    assignment-1-runtime.run.app
/neural-networks      →    assignment-2-runtime.run.app
/n-gram-models        →    assignment-3-runtime.run.app
```

## Repository Structure

```
nlp-assignment-runtimes/
├── README.md
├── scripts/
│   └── new-assignment.sh         # Template script for new assignments
│
├── assignment-1-bayes/
│   ├── Dockerfile                # Container definition
│   ├── requirements.txt          # Python dependencies
│   ├── nginx.conf                # CORS proxy configuration
│   └── .github/
│       └── workflows/
│           └── deploy.yml        # CI/CD pipeline
│
├── assignment-2-neural/
│   ├── Dockerfile
│   ├── requirements.txt
│   └── ...
│
└── assignment-3-ngrams/
    ├── Dockerfile
    ├── requirements.txt
    └── ...
```

## Role in the System

This backend infrastructure:

### 1. Provides Execution Environments
- Isolated Python kernels for each assignment
- Pre-installed dependencies (scikit-learn, pandas, pytorch, etc.)
- Jupyter Kernel Gateway for WebSocket communication

### 2. Handles Code Execution
- Receives code snippets from frontend via WebSocket
- Executes in dedicated Python kernel
- Returns outputs (text, errors, plots)
- Maintains kernel session state

### 3. Manages CORS and Security
- Nginx reverse proxy for CORS headers
- Allows frontend domain for cross-origin requests
- Authenticated access to Google Cloud Run

## Technology Stack

| Layer | Technology | Purpose |
|-------|------------|---------|
| **Container** | Docker | Package runtime environment |
| **Base Image** | jupyter/minimal-notebook:python-3.11 | Python + Jupyter |
| **Kernel Gateway** | Jupyter Kernel Gateway | WebSocket API for code execution |
| **Reverse Proxy** | Nginx | CORS handling |
| **CI/CD** | GitHub Actions | Auto-build and push images |
| **Registry** | GitHub Container Registry (GHCR) | Store Docker images |
| **Hosting** | Google Cloud Run | Serverless container hosting |

## Setup

### Prerequisites

1. **Docker** (for local testing):
   ```bash
   docker --version
   # Should output: Docker version 20.x or higher
   ```

2. **Google Cloud CLI** (for deployment):
   ```bash
   # macOS
   brew install google-cloud-sdk

   # Login and configure
   gcloud auth login
   gcloud config set project YOUR_PROJECT_ID
   ```

3. **Enable Google Cloud APIs**:
   ```bash
   gcloud services enable run.googleapis.com
   gcloud services enable containerregistry.googleapis.com
   ```

## Creating a New Assignment Runtime

### Option 1: Using Template Script (Recommended)

```bash
./scripts/new-assignment.sh 2 neural
```

This creates:
- `assignment-2-neural/` directory
- Dockerfile (copied from template)
- requirements.txt (placeholder)
- GitHub Actions workflow

### Option 2: Manual Setup

1. **Create directory structure**:
   ```bash
   mkdir -p assignment-2-neural/.github/workflows
   ```

2. **Create `assignment-2-neural/Dockerfile`**:
   ```dockerfile
   FROM jupyter/minimal-notebook:python-3.11

   USER root
   WORKDIR /app

   # Copy dependencies
   COPY requirements.txt .

   # Install Python packages
   RUN pip install --no-cache-dir -r requirements.txt

   # Install Jupyter Kernel Gateway
   RUN pip install --no-cache-dir jupyter-kernel-gateway

   # Install and configure Nginx for CORS
   RUN apt-get update && apt-get install -y nginx && \
       rm -rf /var/lib/apt/lists/*

   COPY nginx.conf /etc/nginx/nginx.conf

   # Switch back to notebook user
   USER $NB_UID

   EXPOSE 8888

   # Start both Nginx and Kernel Gateway
   CMD service nginx start && \
       jupyter kernelgateway \
       --KernelGatewayApp.ip=127.0.0.1 \
       --KernelGatewayApp.port=8889 \
       --KernelGatewayApp.allow_origin='*'
   ```

3. **Create `assignment-2-neural/requirements.txt`**:
   ```txt
   # Assignment 2 dependencies
   jupyter-kernel-gateway==2.5.2
   numpy==1.24.3
   pandas==2.0.3
   torch==2.0.1
   scikit-learn==1.3.0
   ```

4. **Create `assignment-2-neural/nginx.conf`**:
   ```nginx
   events {
       worker_connections 1024;
   }

   http {
       server {
           listen 8888;
           server_name _;

           location / {
               if ($request_method = 'OPTIONS') {
                   add_header 'Access-Control-Allow-Origin' '*';
                   add_header 'Access-Control-Allow-Methods' 'GET, POST, OPTIONS, DELETE';
                   add_header 'Access-Control-Allow-Headers' '*';
                   add_header 'Access-Control-Max-Age' 1728000;
                   add_header 'Content-Type' 'text/plain; charset=utf-8';
                   add_header 'Content-Length' 0;
                   return 204;
               }

               add_header 'Access-Control-Allow-Origin' '*' always;
               add_header 'Access-Control-Allow-Methods' 'GET, POST, OPTIONS, DELETE' always;
               add_header 'Access-Control-Allow-Headers' '*' always;

               proxy_pass http://127.0.0.1:8889;
               proxy_http_version 1.1;
               proxy_set_header Upgrade $http_upgrade;
               proxy_set_header Connection "upgrade";
               proxy_set_header Host $host;
               proxy_set_header X-Real-IP $remote_addr;
           }
       }
   }
   ```

5. **Create GitHub Actions workflow** (`.github/workflows/deploy-assignment-2.yml`):
   ```yaml
   name: Build and Push Assignment 2 Runtime

   on:
     push:
       branches: [main]
       paths:
         - 'assignment-2-neural/**'
     workflow_dispatch:

   env:
     REGISTRY: ghcr.io
     IMAGE_NAME: ${{ github.repository }}/assignment-2-runtime

   jobs:
     build-and-push:
       runs-on: ubuntu-latest
       permissions:
         contents: read
         packages: write

       steps:
         - name: Checkout code
           uses: actions/checkout@v3

         - name: Log in to GitHub Container Registry
           uses: docker/login-action@v2
           with:
             registry: ${{ env.REGISTRY }}
             username: ${{ github.actor }}
             password: ${{ secrets.GITHUB_TOKEN }}

         - name: Extract metadata
           id: meta
           uses: docker/metadata-action@v4
           with:
             images: ${{ env.REGISTRY }}/${{ env.IMAGE_NAME }}
             tags: |
               type=sha,prefix={{branch}}-
               type=raw,value=latest,enable={{is_default_branch}}

         - name: Build and push Docker image
           uses: docker/build-push-action@v4
           with:
             context: ./assignment-2-neural
             push: true
             tags: ${{ steps.meta.outputs.tags }}
             labels: ${{ steps.meta.outputs.labels }}
   ```

## Testing Locally

### 1. Build Docker Image
```bash
cd assignment-1-bayes
docker build -t assignment-1-runtime .
```

### 2. Run Container
```bash
docker run -p 8888:8888 assignment-1-runtime
```

### 3. Test Kernel API
```bash
# Check API availability
curl http://localhost:8888/api

# List kernels
curl http://localhost:8888/api/kernels

# Create a new kernel
curl -X POST http://localhost:8888/api/kernels
```

### 4. Test with Frontend
```bash
# In nlp-assignment-viewer repository
npm run dev
# Navigate to assignment page and activate Thebe
```

## Deployment

### Deploy to Google Cloud Run

1. **Login to GHCR**:
   ```bash
   echo $GITHUB_TOKEN | docker login ghcr.io -u YOUR_USERNAME --password-stdin
   ```

2. **Deploy container**:
   ```bash
   gcloud run deploy assignment-1-runtime \
     --image ghcr.io/YOUR_USERNAME/nlp-assignment-runtimes/assignment-1-runtime:latest \
     --platform managed \
     --region us-west2 \
     --allow-unauthenticated \
     --port 8888 \
     --memory 2Gi \
     --cpu 2 \
     --timeout 300 \
     --max-instances 3 \
     --min-instances 0
   ```

3. **Get service URL**:
   ```bash
   gcloud run services describe assignment-1-runtime \
     --platform managed \
     --region us-west2 \
     --format 'value(status.url)'

   # Example output: https://assignment-1-runtime-102959943408.us-west2.run.app
   ```

4. **Test deployment**:
   ```bash
   RUNTIME_URL="https://assignment-1-runtime-102959943408.us-west2.run.app"
   curl $RUNTIME_URL/api/kernels
   ```

### Update Existing Deployment

```bash
# Pull latest image
docker pull ghcr.io/YOUR_USERNAME/nlp-assignment-runtimes/assignment-1-runtime:latest

# Deploy update
gcloud run deploy assignment-1-runtime \
  --image ghcr.io/YOUR_USERNAME/nlp-assignment-runtimes/assignment-1-runtime:latest \
  --region us-west2
```

## CI/CD Pipeline

GitHub Actions automatically builds and publishes Docker images:

**Trigger**: Push to `main` branch with changes in `assignment-X-*/` directory

**Process**:
1. Checkout code
2. Login to GHCR
3. Build Docker image
4. Tag with commit SHA and `latest`
5. Push to GitHub Container Registry

**Monitor**:
```bash
# View workflow runs
gh run list

# View specific run logs
gh run view <run-id>
```

## Monitoring & Optimization

### View Cloud Run Logs
```bash
gcloud logging read "resource.type=cloud_run_revision AND resource.labels.service_name=assignment-1-runtime" \
  --limit 50 \
  --format json
```

### Configure Auto-Scaling
```bash
gcloud run services update assignment-1-runtime \
  --min-instances 0 \
  --max-instances 3 \
  --concurrency 5
```

### Optimize Docker Image Size
Use multi-stage builds:
```dockerfile
FROM jupyter/minimal-notebook:python-3.11 as builder
COPY requirements.txt .
RUN pip install --user -r requirements.txt

FROM jupyter/minimal-notebook:python-3.11
COPY --from=builder /home/jovyan/.local /home/jovyan/.local
# ... rest of Dockerfile
```

### Cost Monitoring

**Cloud Run Free Tier**:
- 2 million requests/month
- 360,000 GB-seconds memory
- 180,000 vCPU-seconds

**Check usage**:
```bash
gcloud run services describe assignment-1-runtime \
  --format="value(status.traffic)"
```

## Troubleshooting

### Kernel Connection Fails

**Symptoms**: Frontend shows "Failed to connect to kernel"

**Solutions**:
1. Verify Cloud Run service is running:
   ```bash
   gcloud run services list --region us-west2
   ```
2. Test kernel endpoint:
   ```bash
   curl https://assignment-1-runtime-xyz.run.app/api
   ```
3. Check logs for errors:
   ```bash
   gcloud logging read "resource.type=cloud_run_revision" --limit 20
   ```
4. Verify CORS configuration in `nginx.conf`

### Docker Build Fails

**Symptoms**: GitHub Actions workflow fails during build

**Solutions**:
1. Test build locally:
   ```bash
   cd assignment-X-name
   docker build -t test-build .
   ```
2. Check `requirements.txt` for invalid packages
3. Verify base image exists: `jupyter/minimal-notebook:python-3.11`
4. Review GitHub Actions logs for specific error

### Container Crashes on Startup

**Symptoms**: Cloud Run service shows "unhealthy" status

**Solutions**:
1. Check container logs:
   ```bash
   gcloud logging read "resource.type=cloud_run_revision" --limit 50
   ```
2. Verify port 8888 is exposed in Dockerfile
3. Test container locally:
   ```bash
   docker run -p 8888:8888 assignment-X-runtime
   ```
4. Check if dependencies install correctly

### High Latency or Timeouts

**Symptoms**: Code execution takes too long or times out

**Solutions**:
1. Increase memory/CPU allocation:
   ```bash
   gcloud run services update assignment-X-runtime \
     --memory 4Gi \
     --cpu 4
   ```
2. Increase timeout:
   ```bash
   gcloud run services update assignment-X-runtime --timeout 600
   ```
3. Use pre-warming (set `--min-instances 1`)
4. Optimize code in assignment notebooks

## Related Repositories

- **[nlp-assignments](https://github.com/YOUR_USERNAME/nlp-assignments)** - Notebook and data storage
- **[nlp-assignment-viewer](https://github.com/YOUR_USERNAME/nlp-assignment-viewer)** - Frontend interface

## Security Best Practices

- Never commit API keys or tokens to this repository
- Use environment variables for sensitive configuration
- Keep CORS restrictive (specific frontend domains)
- Regularly update dependencies for security patches
- Use `--allow-unauthenticated` cautiously (consider IAM for production)

## License

MIT
