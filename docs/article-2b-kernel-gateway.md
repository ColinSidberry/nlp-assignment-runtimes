# Jupyter Kernel Gateway: The Headless Execution Engine

I had Docker containers running. Dependencies installed. nginx proxy configured. CORS working. WebSocket connection established.

But I still couldn't execute Python code.

Well, I *could* execute code—if I opened JupyterLab in the browser. But that wasn't what I was building. I already had a React frontend with Thebe for the notebook interface. I didn't need JupyterLab's file browser, terminal, or text editor.

I just needed something to **execute Python code and return results**.

Running JupyterLab felt like using Microsoft Word when all you need is a text box. Massive overhead for a simple task.

This is when I discovered **Jupyter Kernel Gateway**—and realized that "Jupyter" isn't a single thing. It's a collection of components, and I only needed one of them[^1].

## The "Jupyter" Confusion

When people say "Jupyter," they usually mean JupyterLab—the full IDE with notebooks, file browser, terminal, and more. But Jupyter is actually an ecosystem of separate components that can be used independently[^2].

Let me break down what "Jupyter" actually includes:

### JupyterLab: The Full IDE

```
┌─────────────────────────────────────────┐
│         JupyterLab                      │
│                                         │
│  ┌──────────┐  ┌──────────┐            │
│  │ Notebook │  │ Terminal │            │
│  │ Interface│  │ (bash)   │            │
│  └──────────┘  └──────────┘            │
│                                         │
│  ┌──────────┐  ┌──────────┐            │
│  │   Text   │  │   File   │            │
│  │  Editor  │  │ Browser  │            │
│  └──────────┘  └──────────┘            │
│                                         │
│  Kernel Manager                         │
│  File System Access                     │
│  User Authentication                    │
│  Extension System                       │
│  Collaborative Editing                  │
└─────────────────────────────────────────┘
```

**What it does**: Complete data science IDE. You can edit notebooks, run terminal commands, browse files, install extensions, collaborate with others.

**Docker image size**: ~2 GB

**Perfect for**: Interactive development, data exploration, teaching environments.

**Not perfect for**: Production deployment, embedded execution, my ML comparison tool.

### Jupyter Notebook: The Simplified Interface

```
┌─────────────────────────────────────────┐
│      Jupyter Notebook                   │
│                                         │
│  ┌──────────┐                           │
│  │ Notebook │                           │
│  │ Interface│                           │
│  └──────────┘                           │
│                                         │
│  ┌──────────┐                           │
│  │   File   │                           │
│  │ Browser  │                           │
│  │ (simple) │                           │
│  └──────────┘                           │
│                                         │
│  Kernel Manager                         │
│  Basic File System                      │
│  Authentication                         │
└─────────────────────────────────────────┘
```

**What it does**: Just notebooks and basic file browsing. Simpler than JupyterLab, but still includes UI.

**Docker image size**: ~1.5 GB

**Perfect for**: Notebook-focused work without needing Lab's features.

**Not perfect for**: Still has UI I don't need.

### Jupyter Kernel Gateway: The Headless API

```
┌─────────────────────────────────────────┐
│    Jupyter Kernel Gateway               │
│                                         │
│  HTTP/WebSocket API:                    │
│  ┌─────────────────────────────────┐   │
│  │ GET  /api/kernels               │   │
│  │ POST /api/kernels               │   │
│  │ GET  /api/kernels/{id}/channels │   │
│  │ DELETE /api/kernels/{id}        │   │
│  └─────────────────────────────────┘   │
│                                         │
│  Kernel Manager                         │
│  (NO UI, NO file system, NO terminal)  │
└─────────────────────────────────────────┘
```

**What it does**: Just the kernel execution API. No UI at all. Pure backend[^3].

**Docker image size**: ~1.2 GB (with my dependencies)

**Perfect for**: Embedded execution, production deployment, my exact use case.

## Why Kernel Gateway is Perfect for ML Comparisons

My ML comparison tool has specific requirements:

**What I need**:
1. Execute Python code from a web browser
2. Maintain state between executions (variables persist)
3. Return results to the frontend
4. Isolated execution per assignment

**What I already have**:
1. React frontend for UI
2. Thebe library for notebook rendering
3. nginx proxy for CORS/WebSocket handling

**What I don't need**:
1. File browser (notebooks stored in GitHub, not on server)
2. Terminal access (security risk, not needed)
3. Text editor (editing happens in React, not server)
4. Authentication UI (handled by future auth layer)

Kernel Gateway gives me exactly what I need with minimal overhead. It's designed for exactly this use case: programmatic kernel access from custom frontends[^4].

### Security Advantage

JupyterLab has a file browser and terminal. If deployed publicly, that's a massive security risk—anyone could browse your file system or execute arbitrary shell commands.

Kernel Gateway has **no file system access and no terminal**. It can only execute Python code sent via its API. Much smaller attack surface.

For my use case: The notebooks are static (fetched from GitHub). Users don't need to browse files or run shell commands. They just need to execute predefined code cells.

Perfect fit.

## The Kernel Gateway API

The API is remarkably simple. Three endpoints do everything I need:

### 1. List Kernels

```bash
GET /api/kernels

Response:
[
  {
    "id": "abc123-def456",
    "name": "python3",
    "last_activity": "2025-10-16T15:30:00Z",
    "execution_state": "idle",
    "connections": 1
  }
]
```

**When I use this**: Checking if a kernel already exists before creating a new one.

### 2. Create Kernel

```bash
POST /api/kernels
Content-Type: application/json
{
  "name": "python3"
}

Response:
{
  "id": "abc123-def456",
  "name": "python3",
  "execution_state": "starting"
}
```

**When I use this**: User loads an assignment, needs a fresh kernel for execution.

### 3. Connect to Kernel (WebSocket)

```bash
GET /api/kernels/abc123-def456/channels
Upgrade: websocket

# Connection upgrades to WebSocket
# Now bidirectional messaging using Jupyter protocol
```

**When I use this**: After creating kernel, Thebe opens WebSocket for code execution.

This WebSocket connection is what we spent three articles configuring CORS and nginx for. This is where code execution messages flow.

### My Startup Configuration

Here's how I start Kernel Gateway (from `start.sh:12`):

```bash
jupyter kernelgateway \
    --KernelGatewayApp.ip=127.0.0.1 \
    --KernelGatewayApp.port=8889 \
    --KernelGatewayApp.auth_token= \
    --JupyterWebsocketPersonality.list_kernels=True
```

**Configuration explained**:

`--KernelGatewayApp.ip=127.0.0.1`
- Only accept connections from localhost
- nginx (on same machine) can connect
- External traffic cannot bypass nginx

`--KernelGatewayApp.port=8889`
- Internal port
- nginx listens on 8888 (public-facing)
- This port is internal only

`--KernelGatewayApp.auth_token=`
- Empty string = no authentication
- **Development only!**
- Production would use token-based auth

`--JupyterWebsocketPersonality.list_kernels=True`
- Allow listing existing kernels via API
- Useful for debugging

**Security model**: Kernel Gateway is locked down (localhost only). nginx handles public traffic and CORS. This separation means I can configure security at the proxy level without touching Kernel Gateway.

## Jupyter Kernel vs OS Kernel: A Tale of Two Kernels

My friend Aaron is studying operating systems this semester. When I mentioned I was "configuring kernels," he immediately asked: "Wait, you're modifying the Linux kernel? For a web app?"

"No, Jupyter kernels."

"What's the difference?"

Great question. The word "kernel" appears in both contexts, and it causes confusion. But they're fundamentally different things operating at completely different levels of abstraction[^5].

### OS Kernel: Hardware Abstraction

**What Aaron studies**: The Linux kernel sits between applications and hardware.

```
┌─────────────────────────────────────────┐
│         User Applications               │
│  (Python, Chrome, Docker, etc.)         │
└─────────────────────────────────────────┘
                 │
                 │ System calls (open, read, write)
                 ↓
┌─────────────────────────────────────────┐
│         OS Kernel (Linux)               │
│                                         │
│  Core Responsibilities:                 │
│  - Process scheduling                   │
│  - Memory management (RAM allocation)   │
│  - File system (ext4, btrfs, etc.)      │
│  - Device drivers (disk, network, GPU)  │
│  - Network stack (TCP/IP)               │
│  - System calls interface              │
└─────────────────────────────────────────┘
                 │
                 │ Hardware instructions
                 ↓
┌─────────────────────────────────────────┐
│         Physical Hardware               │
│  (CPU, RAM, SSD, Network Card)          │
└─────────────────────────────────────────┘
```

**OS Kernel's job**[^6]:
- **Process management**: Which program gets CPU time right now?
- **Memory allocation**: Where does this program's data live in RAM?
- **I/O operations**: How do programs read files or send network packets?
- **Security**: Which processes can access which files?

**Key characteristic**: The OS kernel is **invisible** to most developers. When you call `open('file.txt')` in Python, you never think about the kernel. It just works. The kernel handles the complexity of actually reading bytes from disk.

### Jupyter Kernel: Code Execution Wrapper

**What I'm working with**: A Jupyter kernel sits between user code and the Python interpreter.

```
┌─────────────────────────────────────────┐
│      Browser (Your Code)                │
│                                         │
│  from sklearn.naive_bayes import       │
│  MultinomialNB                          │
│  print("Training classifier...")        │
└─────────────────────────────────────────┘
                 │
                 │ Jupyter messaging protocol (WebSocket)
                 ↓
┌─────────────────────────────────────────┐
│       Jupyter Kernel (IPython)          │
│                                         │
│  Core Responsibilities:                 │
│  - Receive code via WebSocket           │
│  - Execute code in Python interpreter   │
│  - Capture stdout/stderr                │
│  - Maintain execution state (variables) │
│  - Format results as JSON               │
│  - Send results back via WebSocket      │
└─────────────────────────────────────────┘
                 │
                 │ Python API calls
                 ↓
┌─────────────────────────────────────────┐
│      Python Interpreter (CPython)       │
│  (Running as a process)                 │
└─────────────────────────────────────────┘
                 │
                 │ System calls
                 ↓
┌─────────────────────────────────────────┐
│         OS Kernel (Linux)               │
└─────────────────────────────────────────┘
```

**Jupyter Kernel's job**[^7]:
- **Message handling**: Parse execution requests from WebSocket
- **Code execution**: Run Python in an isolated namespace
- **State management**: Keep variables alive between executions
- **Output capture**: Intercept `print()` statements, errors, plots
- **Result formatting**: Convert outputs to JSON for web display

**Key characteristic**: The Jupyter kernel is **very visible**. It's what makes `x = 5` in one cell persist to the next cell. It's what captures `print()` output. It's the stateful execution environment that makes notebooks interactive.

### The Complete Hierarchy

Here's how both kernels fit into my ML comparison tool:

```
My Browser (localhost:5173)
    ↓
React Frontend (Thebe library)
    ↓ HTTP/WebSocket
nginx Proxy (localhost:8888)
    ↓ WebSocket (proxied, CORS handled)
Jupyter Kernel Gateway (127.0.0.1:8889)
    ↓ Jupyter messaging protocol
Jupyter Kernel (IPython kernel process)
    ↓ Python function calls
Python Interpreter (CPython)
    ↓ System calls (open, read, write)
OS Kernel (Linux in Docker container)
    ↓ Hardware instructions
Docker Container Runtime
    ↓ Virtualization
Host OS Kernel (macOS on my laptop)
    ↓ Hardware access
Physical Hardware (CPU, RAM, SSD)
```

**Each layer abstracts the layer below**:
- Browser doesn't know about kernels
- Jupyter Kernel doesn't know about hardware
- OS Kernel doesn't know about Jupyter
- Hardware doesn't know about Python

**But they all work together**: When I click "Run" in a notebook, I trigger a cascade through all these layers. React sends a WebSocket message → Kernel Gateway routes it → Jupyter Kernel executes Python → Python Interpreter makes system calls → OS Kernel reads files → Hardware moves electrons.

### Why "Kernel" in Both Cases?

The term "kernel" comes from mathematics—the **essential core** of something[^8].

- **OS Kernel**: The essential core of the operating system. Everything else is built on top of it (shells, applications, GUIs). But the kernel is the core that actually talks to hardware.

- **Jupyter Kernel**: The essential core of code execution. Notebooks, UIs, and frontends are built on top of it. But the kernel is the core that actually runs your code.

Both are execution engines. Both maintain state. Both provide interfaces to something more complex. The term fits both contexts, even though they operate at completely different levels.

## Why State Matters for ML Comparisons

The key feature of Jupyter kernels—the reason they're essential for my use case—is **state persistence**.

Consider comparing feature extraction approaches:

**Cell 1** (Bayes approach):
```python
from sklearn.feature_extraction.text import CountVectorizer

texts = ["Go Dolphins!", "Bad game", "Love the team!"]
vectorizer = CountVectorizer()
X_bayes = vectorizer.fit_transform(texts)

print(f"Bayes features: {X_bayes.shape}")
# Output: Bayes features: (3, 8)
```

**Cell 2** (Later: neural approach):
```python
from transformers import AutoTokenizer

tokenizer = AutoTokenizer.from_pretrained('bert-base-uncased')
X_neural = tokenizer(texts, padding=True, return_tensors='pt')

print(f"Neural features: {X_neural['input_ids'].shape}")
# Output: Neural features: torch.Size([3, 6])
```

**Cell 3** (Comparison):
```python
print(f"Bayes creates {X_bayes.shape[1]} features")
print(f"Neural uses {X_neural['input_ids'].shape[1]} tokens")
print(f"Same input text, different representations")
```

**This only works because variables persist**. When Cell 3 executes, it still has access to `X_bayes` from Cell 1 and `X_neural` from Cell 2.

**Without state persistence**: Each cell would be isolated. Cell 3 couldn't access variables from earlier cells. The comparison would be impossible.

**This is why I need Jupyter kernels**: They maintain state across executions, enabling the kind of interactive comparisons that make my ML tool useful.

## What's Next: Building the Container

I've explained what Kernel Gateway is and why it's perfect for my use case. But I haven't explained how to actually build a Docker container that runs it.

How do you create a Dockerfile? What base image do you start from? How do you optimize build times so you're not waiting 2 minutes every time you add a dependency?

And once you've built the image locally, how do you deploy it? Where does the 1.2 GB image file go? How do other servers download it?

**Coming next**: *Dockerfile Optimization: Layer Caching and Fast Builds*

We'll walk through the actual Dockerfile from my project, line by line. We'll see how Docker layers work, why order matters for caching, and how to optimize builds. We'll also explore container registries—the "npm for Docker images"—and see how code becomes a deployed container.

The architecture is clear. The components are understood. Now let's build and deploy it.

---

## References

[^1]: Jupyter Development Team. (2024). "Jupyter Architecture Overview." *Jupyter.org*. Explains the modular architecture of Jupyter components.

[^2]: Ragan-Kelley, M., et al. (2014). "The Jupyter/IPython architecture: A unified view of computational research, from interactive exploration to communication and publication." *AGU Fall Meeting Abstracts*.

[^3]: Jupyter Development Team. (2024). "Jupyter Kernel Gateway Documentation." *jupyter-kernel-gateway.readthedocs.io*. Official documentation for Kernel Gateway API and configuration.

[^4]: Project Jupyter. (2021). "Enterprise Gateway: A scalable multi-tenant Jupyter kernel gateway." *Jupyter Blog*. Discusses production deployment patterns with Kernel Gateway.

[^5]: Tanenbaum, A. S., & Bos, H. (2014). *Modern Operating Systems*. Pearson. Chapter 1 defines operating system kernels and their role.

[^6]: Love, R. (2010). *Linux Kernel Development*. Addison-Wesley. Comprehensive coverage of Linux kernel architecture and responsibilities.

[^7]: Pérez, F., & Granger, B. E. (2007). "IPython: A system for interactive scientific computing." *Computing in Science & Engineering*, 9(3), 21-29. Describes IPython kernel architecture and execution model.

[^8]: Cormen, T. H., et al. (2009). *Introduction to Algorithms*. MIT Press. Discusses the mathematical concept of "kernel" as essential or core component.
