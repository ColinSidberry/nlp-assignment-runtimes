# Docker Immutability: When You Can't Just pip install

The WebSocket connection worked. CORS was configured. The nginx proxy routed traffic perfectly. I could load my first NLP assignment—a Bayes sentiment classifier—and see the notebook render in the browser.

Time to run the code.

I clicked "Run" on the first cell:

```python
import sklearn
from sklearn.naive_bayes import MultinomialNB
```

Error. `ModuleNotFoundError: No module named 'sklearn'`.

Right. The Docker container doesn't have scikit-learn yet. Easy fix. I opened a terminal into the running container:

```bash
docker exec -it assignment-1-bayes /bin/bash
```

Inside the container:

```bash
pip install scikit-learn
```

Installation completed successfully. I refreshed the browser, clicked "Run" again. Success! The import worked.

Perfect. I added a few more cells, compared different feature extraction approaches, shut down for the night.

The next morning, I started the container again:

```bash
docker-compose up -d
```

Loaded the notebook. Clicked "Run" on the same cell.

`ModuleNotFoundError: No module named 'sklearn'`.

**The package was gone.**

This is when I learned a fundamental truth about containers: **they are immutable snapshots, not live development environments**[^1].

## The Immutability Realization

I didn't fully understand what had happened. I installed scikit-learn. It worked. Where did it go?

**The answer**: When I ran `pip install` inside the running container, I modified the container's filesystem. But those changes only existed in that specific container instance. When I stopped the container (`docker-compose down`), those changes were discarded.

Starting the container again (`docker-compose up`) created a **fresh instance from the image**. The image didn't have scikit-learn. Therefore, the new container didn't either.

**The mental model shift**: Containers aren't virtual machines you modify. They're executable snapshots you recreate from scratch each time.

### Why This Design?

Containers are designed for **production deployment**, not iterative development[^2]. The immutability is a feature:

- **Reproducibility**: Every deployment uses identical code and dependencies
- **Isolation**: No dependency conflicts between projects
- **Auditability**: The image defines exactly what runs in production
- **Scalability**: Spin up 100 identical containers instantly

If containers were mutable, you could have "configuration drift"—each container subtly different from the others, making bugs impossible to reproduce.

**But for development**, this creates friction. The workflow that makes production reliable makes development slower.

## Traditional Development vs Docker Development

Let me contrast the two approaches to understand what changed.

### Traditional Python Development

```bash
# Create virtual environment
python -m venv venv
source venv/bin/activate

# Install initial dependencies
pip install jupyter numpy pandas

# Start working
jupyter notebook
```

Working along, I realize I need scikit-learn:

```bash
pip install scikit-learn  # 10 seconds
```

The package installs into the venv. Jupyter immediately has access. I continue working.

Later, I need matplotlib:

```bash
pip install matplotlib  # 8 seconds
```

Again, immediate access. The environment is **mutable**—I can modify it while working[^3].

**The workflow**: Install → Use → Repeat

### Docker Development

```bash
# Build image from Dockerfile
docker-compose build  # 60 seconds initial build

# Start container
docker-compose up -d
```

Working along, I realize I need scikit-learn. **I can't just `pip install` it** (or rather, I can, but it won't persist).

Instead:

```bash
# 1. Edit requirements.txt
echo "scikit-learn==1.5.2" >> requirements.txt

# 2. Rebuild the image
docker-compose build  # 60 seconds

# 3. Restart with new image
docker-compose down
docker-compose up -d
```

**Total time**: ~2 minutes for a dependency that took 10 seconds in traditional development.

Later, I need matplotlib. Same process:

```bash
echo "matplotlib==3.8.0" >> requirements.txt
docker-compose build  # 60 seconds
docker-compose down && docker-compose up -d
```

Another 2 minutes.

**The workflow**: Edit requirements → Rebuild image → Restart container → Test

**Time multiplier**: Docker development is roughly **12-13x slower** for dependency changes.

## The Development Loop

Here's the actual cycle I went through dozens of times while building my ML comparison tool:

```
┌─────────────────────────────────────────┐
│ 1. Realize I need a package             │
│    "Oh, I need scipy for statistical    │
│     tests to compare models"            │
└─────────────────────────────────────────┘
                 │
                 ↓
┌─────────────────────────────────────────┐
│ 2. Edit requirements.txt                │
│    Add: scipy==1.11.3                   │
└─────────────────────────────────────────┘
                 │
                 ↓
┌─────────────────────────────────────────┐
│ 3. Rebuild the Docker image             │
│    $ docker-compose build               │
│    [+] Building 58.3s                   │
│    => [5/6] COPY requirements.txt .     │
│    => [6/6] RUN pip install...          │
└─────────────────────────────────────────┘
                 │
                 ↓
┌─────────────────────────────────────────┐
│ 4. Restart containers                   │
│    $ docker-compose down                │
│    $ docker-compose up -d               │
│    Container started                    │
└─────────────────────────────────────────┘
                 │
                 ↓
┌─────────────────────────────────────────┐
│ 5. Test in browser                      │
│    from scipy import stats              │
│    ✓ Import works!                      │
└─────────────────────────────────────────┘
                 │
                 ↓
┌─────────────────────────────────────────┐
│ 6. Continue coding                      │
│    (Until I need another package...)    │
└─────────────────────────────────────────┘
```

**Measured timing**:
- Edit requirements.txt: 5 seconds
- `docker-compose build`: 55-65 seconds (depending on packages)
- `docker-compose down && up -d`: 10 seconds
- Test: 5 seconds

**Total**: ~85 seconds per dependency change, assuming nothing goes wrong.

Compare to traditional development: `pip install scipy` = 12 seconds.

### Why ML Comparisons Make This Worse

For my NLP assignments, each one needs different dependencies:

**Assignment 1** (Bayes classifier):
```
scikit-learn==1.5.2
pandas==2.3.2
numpy==2.3.3
```

**Assignment 2** (N-gram models - future):
```
nltk==3.8.1
spacy==3.5.0
```

**Assignment 3** (Neural networks - future):
```
torch==2.1.0
transformers==4.35.0
```

In traditional development, I could have one venv and `pip install` everything. Dependencies would conflict, versions would clash, but I could work around it.

**With Docker**: Each assignment gets its own isolated container. This is actually what I *want* for comparing approaches—no dependency leakage. But it means I'm building and rebuilding containers constantly.

The isolation is essential for fair comparisons. But the rebuild cycle is painful.

## What Requires Rebuild vs What Doesn't

After many frustrating rebuild cycles, I discovered: **not everything requires rebuilding the image**[^4].

### Requires Image Rebuild

These changes modify the image itself:

**1. Python dependencies** (requirements.txt):
```bash
echo "seaborn==0.12.0" >> requirements.txt
docker-compose build  # Full rebuild needed
```

**2. System packages** (Dockerfile):
```dockerfile
RUN apt-get install -y graphviz
```

**3. Base image changes** (Dockerfile):
```dockerfile
FROM jupyter/minimal-notebook:python-3.11  # Changing this version
```

**4. Dockerfile instructions**:
```dockerfile
RUN pip install jupyter-kernel-gateway==2.5.2  # Changing this
```

All of these embed into the image layers. Changing them requires rebuilding.

### Doesn't Require Rebuild

These can be changed without rebuilding:

**1. nginx configuration** (with volume mounts):

Our `docker-compose.yml`:
```yaml
services:
  assignment-1-runtime:
    volumes:
      - ./nginx.conf:/etc/nginx/nginx.conf:ro
```

With this volume mount:
```bash
# Edit nginx.conf (add CORS header, change timeout, etc.)
vim nginx.conf

# Restart container (NOT rebuild)
docker-compose restart  # 5 seconds
```

The volume mount replaces the file inside the container at runtime. No rebuild needed.

**2. Environment variables** (docker-compose.yml):
```yaml
environment:
  - JUPYTER_ENABLE_LAB=no
  - KERNEL_TIMEOUT=300
```

Change these → `docker-compose up -d` → New values take effect.

**3. Port mappings** (docker-compose.yml):
```yaml
ports:
  - "8888:8888"  # Change to "9999:8888"
```

### The Pattern I Learned

**Mount as volumes**: Configuration files that change frequently during development.

**Bake into image**: Dependencies and code that define what the application *is*.

For my ML comparison tool:
- nginx.conf: Volume mount (tweaking CORS headers, timeouts)
- requirements.txt: Baked into image (scikit-learn *is* part of the Bayes assignment)
- Python code (future): Volume mount for development, baked for production

## The Helper Script Solution

After typing `docker-compose build && docker-compose down && docker-compose up -d` for the twentieth time, I created a helper script:

`docker-helper.sh`:
```bash
#!/bin/bash

case "$1" in
  rebuild)
    echo "Rebuilding image and restarting container..."
    docker-compose build && docker-compose down && docker-compose up -d
    ;;
  logs)
    docker-compose logs -f
    ;;
  restart)
    echo "Restarting container (no rebuild)..."
    docker-compose restart
    ;;
  shell)
    docker-compose exec assignment-1-runtime /bin/bash
    ;;
  *)
    echo "Usage: ./docker-helper.sh {rebuild|logs|restart|shell}"
    exit 1
    ;;
esac
```

Make it executable:
```bash
chmod +x docker-helper.sh
```

Now:
- Add dependency → `./docker-helper.sh rebuild` (one command)
- Edit nginx → `./docker-helper.sh restart` (one command)
- Check logs → `./docker-helper.sh logs` (one command)

**Time saved**: Probably 30 seconds per operation. Over dozens of iterations, this adds up.

## The Real Insight: Docker Exposes Hidden Complexity

After weeks of fighting with Docker rebuilds, I had a realization: **Docker isn't making development harder—it's exposing complexity that was always there**.

In traditional Python development:
- Dependencies installed into a global namespace
- No isolation between projects
- "Works on my machine" because you have random packages installed globally
- Deployment is a mystery (what exact versions are installed?)

**This complexity exists**, but it's *hidden*. You only discover it when:
- Colleague can't run your code ("Missing package X")
- Deployment fails ("Version conflict with system Python")
- Project A breaks when you install dependencies for Project B

**Docker makes this explicit**:
- Every dependency must be declared (requirements.txt)
- Isolation is enforced (separate containers)
- Deployment is defined (Dockerfile)
- Reproducibility is guaranteed (same image everywhere)

The friction I felt wasn't Docker creating problems—it was Docker forcing me to solve problems that traditional development ignores until production.

### Why This Matters for ML Comparisons

Consider comparing Bayes feature extraction vs neural network embeddings:

**Bayes approach** (scikit-learn):
```python
from sklearn.feature_extraction.text import CountVectorizer
vectorizer = CountVectorizer(max_features=5000)
X = vectorizer.fit_transform(texts)
```

**Neural approach** (transformers):
```python
from transformers import AutoTokenizer
tokenizer = AutoTokenizer.from_pretrained('bert-base-uncased')
X = tokenizer(texts, padding=True, return_tensors='pt')
```

These have completely different dependency trees:
- scikit-learn: numpy, scipy, joblib
- transformers: torch, tokenizers, huggingface_hub

**In traditional development**: Installing transformers could upgrade numpy, breaking scikit-learn code. Or they could conflict on CUDA versions. Subtle bugs that are hard to debug.

**With Docker isolation**: Each assignment has exactly the dependencies it needs. Bayes container has sklearn. Neural container has transformers. No conflicts possible.

The rebuild friction is the *cost* of this isolation. But the isolation is essential for fair, reproducible comparisons.

## What's Coming Next

I've explained why containers are immutable and why that creates development friction. But I haven't explained what actually *runs* inside these containers.

When I execute Python code in the browser, it doesn't run in the browser—it runs in a Jupyter kernel inside the Docker container. What is a Jupyter kernel? How does code execution work? Why do I need Jupyter Kernel Gateway instead of full JupyterLab?

And there's a terminology confusion I need to address. When I talk about "kernels," some people think I mean operating system kernels—process scheduling, memory management, the Linux kernel. But Jupyter kernels are something completely different.

**Coming next**: *Jupyter Kernel Gateway: The Headless Execution Engine*

We'll explore what Kernel Gateway is, why it's perfect for my ML comparison tool, and how it differs from JupyterLab. We'll also clarify the difference between Jupyter kernels and OS kernels—because they're both "kernels," but they operate at completely different levels of abstraction.

The container is built. Now let's understand what runs inside it.

---

## References

[^1]: Matthias, K., & Kane, S. P. (2018). *Docker: Up & Running*. O'Reilly Media. Chapter 2 explains container immutability and the image-container relationship.

[^2]: Burns, B., Beda, J., & Hightower, K. (2019). *Kubernetes: Up and Running*. O'Reilly Media. Chapter 2 discusses containers as immutable deployment units.

[^3]: Slatkin, B. (2019). *Effective Python: 90 Specific Ways to Write Better Python*. Addison-Wesley. Item 83 covers virtual environments and mutable development workflows.

[^4]: Miell, I., & Sayers, A. H. (2019). *Docker in Practice*. Manning Publications. Chapter 4 covers volume mounts and development patterns that avoid rebuilds.
