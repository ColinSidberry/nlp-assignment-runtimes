# nginx Proxy Architecture: Surgical Header Control

In the previous articles, I explained CORS fundamentals and why WebSocket upgrades break standard CORS handling. Application-level frameworks (Flask, Express, Django) can't solve this—they add CORS headers uniformly to all responses, including the 101 Switching Protocols response that must remain clean.

I needed infrastructure-level control. The ability to say: "Add CORS headers to these responses but not those. Strip the Origin header here but not there. Handle OPTIONS preflights separately."

**Enter nginx**[^1].

Not because it's trendy. Not because everyone uses it. But because nginx operates at the HTTP protocol level and gives you surgical control over headers at exactly the right moment.

## Why nginx Over Application Frameworks

Consider what I needed:

**For regular HTTP endpoints** (`/api/kernels`, `/api/sessions`):
- Handle OPTIONS preflight requests
- Add `Access-Control-Allow-Origin` header to responses
- Strip `Origin` header before forwarding to Kernel Gateway

**For WebSocket endpoints** (`/api/kernels/{id}/channels`):
- Strip `Origin` header before forwarding
- **Do not** add CORS headers to 101 responses
- Pass WebSocket upgrade cleanly

**Flask can't do this**. When you use Flask-CORS, it applies middleware uniformly. You can't easily say "skip CORS for this specific response code."

**Express can't do this either**. Same problem—CORS middleware applies to all responses.

**nginx is designed for this**[^2]. It's a reverse proxy built for HTTP protocol manipulation. You can configure:
- Different behavior for different URL patterns
- Different headers for different response codes
- Conditional routing based on headers
- WebSocket upgrade handling

It's the right tool for the job.

## The Architecture

Here's the complete architecture for my ML comparison tool:

```
┌────────────────────────────────┐
│  Browser                       │
│  localhost:5173                │
│  (React + Thebe)               │
└────────────────────────────────┘
         │
         │ HTTP/WebSocket
         │ Origin: http://localhost:5173
         ↓
┌────────────────────────────────┐
│  nginx Reverse Proxy           │
│  localhost:8888                │
│                                │
│  Responsibilities:             │
│  - Handle CORS (HTTP only)     │
│  - Strip Origin header         │
│  - Route to Kernel Gateway     │
│  - Pass WebSocket upgrade      │
│    cleanly (no CORS!)          │
└────────────────────────────────┘
         │
         │ Origin: "" (stripped)
         │ No cross-origin markers
         ↓
┌────────────────────────────────┐
│  Jupyter Kernel Gateway        │
│  127.0.0.1:8889                │
│                                │
│  Accepts empty Origin          │
│  No CORS configuration needed  │
└────────────────────────────────┘
         │
         ↓
┌────────────────────────────────┐
│  Python Kernel                 │
│  (scikit-learn, pandas, numpy) │
│                                │
│  Executes ML comparison code   │
└────────────────────────────────┘
```

**The key insight**: nginx acts as a translator. The browser thinks it's talking to `localhost:8888` (the nginx proxy). nginx strips the cross-origin evidence (the `Origin` header) before forwarding to Kernel Gateway on `127.0.0.1:8889`. Kernel Gateway sees requests with no Origin, which it accepts.

**Security note**: This works because everything runs on localhost. In production, you'd configure proper CORS origins, not strip the Origin header entirely.

## The nginx Configuration

Here's the actual configuration from my project. I'll walk through each critical section:

```nginx
# WebSocket connection upgrade mapping
map $http_upgrade $connection_upgrade {
    default upgrade;
    '' close;
}

server {
    listen 8888;
    server_name _;

    # Timeouts for long-running kernel operations
    proxy_read_timeout 300s;
    proxy_connect_timeout 75s;

    # WebSocket endpoint (NO CORS headers!)
    location ~ ^/api/kernels/.+/channels {
        # WebSocket support
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;

        # Strip Origin header so Kernel Gateway doesn't block
        proxy_set_header Origin "";

        # Disable buffering for WebSocket
        proxy_buffering off;
        proxy_cache off;

        # WebSocket timeout settings
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;

        # Proxy to Kernel Gateway
        proxy_pass http://127.0.0.1:8889;

        # Hide CORS headers from backend (if any)
        proxy_hide_header Access-Control-Allow-Origin;
        proxy_hide_header Access-Control-Allow-Methods;

        # NO add_header directives here - keep 101 response clean!
    }

    # All other API requests (HTTP)
    location / {
        # Handle OPTIONS preflight requests for CORS
        if ($request_method = OPTIONS) {
            add_header Access-Control-Allow-Origin * always;
            add_header Access-Control-Allow-Methods "GET, POST, PUT, DELETE, OPTIONS" always;
            add_header Access-Control-Allow-Headers "Authorization, Content-Type" always;
            add_header Access-Control-Max-Age 1728000 always;
            return 204;
        }

        # Strip Origin header
        proxy_set_header Origin "";

        # Proxy to Kernel Gateway
        proxy_pass http://127.0.0.1:8889;

        # Hide CORS headers from backend to prevent duplicates
        proxy_hide_header Access-Control-Allow-Origin;

        # CORS headers for regular HTTP requests
        add_header Access-Control-Allow-Origin * always;
        add_header Access-Control-Allow-Methods "GET, POST, PUT, DELETE, OPTIONS" always;
    }
}
```

### Section 1: WebSocket Upgrade Mapping (lines 2-4)

```nginx
map $http_upgrade $connection_upgrade {
    default upgrade;
    '' close;
}
```

**What this does**: Creates a conditional variable based on the `Upgrade` header.

- If request has `Upgrade: websocket` header → set `$connection_upgrade` to `"upgrade"`
- If request has no `Upgrade` header (empty string) → set `$connection_upgrade` to `"close"`

**Why this matters**: nginx uses `$connection_upgrade` to decide whether to attempt a protocol upgrade. Regular HTTP requests get `"close"`. WebSocket requests get `"upgrade"`.

### Section 2: WebSocket Location Block (lines 16-40)

```nginx
location ~ ^/api/kernels/.+/channels {
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $connection_upgrade;
    proxy_set_header Origin "";
    proxy_pass http://127.0.0.1:8889;
}
```

**Line-by-line breakdown**:

`location ~ ^/api/kernels/.+/channels {`
- Regex match: only URLs like `/api/kernels/abc123/channels`
- This is the WebSocket endpoint for kernel communication

`proxy_http_version 1.1;`
- Use HTTP/1.1 (required for WebSocket upgrade)

`proxy_set_header Upgrade $http_upgrade;`
- Forward the `Upgrade: websocket` header to backend

`proxy_set_header Connection $connection_upgrade;`
- Forward connection upgrade directive

`proxy_set_header Origin "";`
- **This is the magic**: Strip the Origin header entirely
- Kernel Gateway sees empty Origin, which it accepts

`proxy_pass http://127.0.0.1:8889;`
- Forward to Kernel Gateway on internal port

**Notice what's missing**: No `add_header` directives. The 101 response passes through nginx unmodified. No CORS headers are added.

**Why this works**: When Kernel Gateway sends the 101 response, nginx forwards it exactly as-is. The browser receives a clean 101 response and successfully upgrades to WebSocket.

### Section 3: HTTP Location Block (lines 43-67)

```nginx
location / {
    if ($request_method = OPTIONS) {
        add_header Access-Control-Allow-Origin * always;
        add_header Access-Control-Allow-Methods "GET, POST, PUT, DELETE, OPTIONS" always;
        return 204;
    }

    proxy_set_header Origin "";
    proxy_pass http://127.0.0.1:8889;

    add_header Access-Control-Allow-Origin * always;
    add_header Access-Control-Allow-Methods "GET, POST, PUT, DELETE, OPTIONS" always;
}
```

**Preflight handling** (lines 45-49):
- If request method is OPTIONS → immediately respond with CORS headers
- Return 204 No Content (successful preflight)
- Don't forward to backend (saves a round trip)

**Regular request handling** (lines 51-67):
- Strip Origin header (same as WebSocket)
- Forward to Kernel Gateway
- **Add CORS headers to the response**

**The critical difference**: Regular HTTP endpoints DO get CORS headers. These `add_header` directives apply to 200 OK, 201 Created, etc.—but not to 101 Switching Protocols (which only happens in the WebSocket location block).

## Timeline of a Successful Connection

Let's trace exactly what happens when my code executes:

```python
from sklearn.naive_bayes import MultinomialNB
print("Training classifier...")
```

### t=0ms: Browser Initiates WebSocket

Thebe library runs:

```javascript
const ws = new WebSocket('ws://localhost:8888/api/kernels/abc123/channels');
```

Browser sends:

```http
GET /api/kernels/abc123/channels HTTP/1.1
Host: localhost:8888
Upgrade: websocket
Connection: Upgrade
Origin: http://localhost:5173
Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==
Sec-WebSocket-Version: 13
```

### t=5ms: nginx Receives Request

nginx matches URL pattern `^/api/kernels/.+/channels` → enters WebSocket location block.

nginx strips the Origin header:

```http
GET /api/kernels/abc123/channels HTTP/1.1
Host: localhost:8888
Upgrade: websocket
Connection: Upgrade
Origin: ""                          ← Stripped
Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==
Sec-WebSocket-Version: 13
```

nginx forwards to `http://127.0.0.1:8889`.

### t=10ms: Kernel Gateway Receives Request

Kernel Gateway validates:
- ✓ `Upgrade: websocket` header present
- ✓ `Origin` header empty (acceptable)
- ✓ Kernel ID `abc123` exists

Kernel Gateway responds:

```http
HTTP/1.1 101 Switching Protocols
Upgrade: websocket
Connection: Upgrade
Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=
```

### t=15ms: nginx Forwards Response

nginx receives the 101 response. The WebSocket location block has **no `add_header` directives**, so nginx passes the response through unmodified.

Browser receives:

```http
HTTP/1.1 101 Switching Protocols
Upgrade: websocket
Connection: Upgrade
Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=
```

Clean 101 response. No CORS headers. Exactly what the browser needs.

### t=20ms: WebSocket Connection Established

Browser validates:
- ✓ Status code 101
- ✓ No forbidden headers (like `Access-Control-Allow-Origin`)
- ✓ `Sec-WebSocket-Accept` matches expected value

**Connection successfully upgraded to WebSocket**.

### t=25ms+: Python Code Execution

Now Thebe can send execution requests over the WebSocket:

```json
{
  "header": {"msg_id": "abc", "msg_type": "execute_request"},
  "content": {"code": "from sklearn.naive_bayes import MultinomialNB\nprint('Training classifier...')"}
}
```

Kernel Gateway routes this to the Python kernel. The kernel executes the code. Results stream back over the same WebSocket connection.

**State persists**. Variables survive between executions. I can compare Bayes feature extraction in one cell and neural feature extraction in another.

## Testing the Setup

Here's how to verify everything works:

### Test 1: HTTP CORS Works

```bash
curl -v http://localhost:8888/api/kernels \
  -H "Origin: http://localhost:5173"
```

Expected response:

```
< HTTP/1.1 200 OK
< Access-Control-Allow-Origin: *
< Content-Type: application/json

[{"id": "abc123", "name": "python3"}]
```

The `Access-Control-Allow-Origin: *` header is present. nginx added it.

### Test 2: OPTIONS Preflight Works

```bash
curl -v -X OPTIONS http://localhost:8888/api/kernels \
  -H "Origin: http://localhost:5173" \
  -H "Access-Control-Request-Method: POST"
```

Expected response:

```
< HTTP/1.1 204 No Content
< Access-Control-Allow-Origin: *
< Access-Control-Allow-Methods: GET, POST, PUT, DELETE, OPTIONS
```

nginx handled the OPTIONS request directly. Didn't forward to backend.

### Test 3: WebSocket Upgrade Works

Create `test-websocket.html`:

```html
<!DOCTYPE html>
<html>
<body>
<h1 id="status">Connecting...</h1>
<script>
const ws = new WebSocket('ws://localhost:8888/api/kernels/test/channels');

ws.onopen = () => {
    document.getElementById('status').textContent = '✓ WebSocket Connected';
    console.log('Success!');
};

ws.onerror = (error) => {
    document.getElementById('status').textContent = '✗ WebSocket Failed';
    console.error('Error:', error);
};
</script>
</body>
</html>
```

Open in browser:
- Success: "✓ WebSocket Connected"
- Failure: Check nginx logs at `/tmp/nginx-error.log`

## The Debugging Journey

I didn't get this right on the first try. Here are the three errors I hit and how I fixed them:

### Error 1: 403 Forbidden (Origin Blocking)

```
WebSocket connection failed:
Error during WebSocket handshake: Unexpected response code: 403
```

**Diagnosis**: Kernel Gateway was rejecting the Origin.

**Fix**: Add `proxy_set_header Origin "";` to strip the Origin header before forwarding.

### Error 2: Corrupted 101 Response (CORS Headers Added)

```
WebSocket connection failed:
Error during WebSocket handshake: Response must not include
'Access-Control-Allow-Origin' header
```

**Diagnosis**: nginx was adding CORS headers to the 101 response.

**Fix**: Split configuration into separate location blocks. WebSocket endpoint gets NO `add_header` directives.

### Error 3: OPTIONS Failing (Preflight Not Handled)

```
Access to fetch at 'http://localhost:8888/api/sessions' from origin
'http://localhost:5173' has been blocked by CORS policy: Response to
preflight request doesn't pass access control check
```

**Diagnosis**: nginx wasn't handling OPTIONS requests.

**Fix**: Add explicit OPTIONS handling in the HTTP location block:

```nginx
if ($request_method = OPTIONS) {
    add_header Access-Control-Allow-Origin * always;
    return 204;
}
```

## Thebe Architecture: Session vs Cell Kernel

Once the WebSocket connects, Thebe establishes a kernel session. But there's a subtle distinction that caused confusion[^3]:

**Session kernel**: Lives in `thebe.session.kernel`. Manages the WebSocket connection. Routes messages.

**Cell kernel**: Attached to individual code cells. Executes code and returns results.

```
Thebe Object Hierarchy:

ThebeSession
    ↓ creates
Kernel (session-level)
    ↓ manages WebSocket to Kernel Gateway
    ↓ routes execution requests
    ↓ attaches to
Cell Kernels (one per executable cell)
    ↓ execute code
    ↓ return results
```

**The async problem**: When you call `thebe.bootstrap()`, it creates the session asynchronously. The kernel isn't immediately available.

I discovered this by logging:

```javascript
thebe.bootstrap();
console.log(thebe.session.kernel);  // undefined

setTimeout(() => {
    console.log(thebe.session.kernel);  // Kernel object exists!
}, 500);
```

**The solution**: Poll for kernel readiness:

```javascript
async function waitForKernel(thebe, maxWaitMs = 5000) {
    const startTime = Date.now();
    while (Date.now() - startTime < maxWaitMs) {
        if (thebe.session?.kernel) {
            return thebe.session.kernel;
        }
        await new Promise(resolve => setTimeout(resolve, 100));
    }
    throw new Error('Kernel connection timeout');
}

// Usage:
thebe.bootstrap();
const kernel = await waitForKernel(thebe);
// Now safe to execute code
```

**Why this matters**: If you try to execute code before the kernel is ready, it silently fails. No error, no result—just nothing.

## What We Built

The complete ML comparison tool stack:

```
┌─────────────────────────────────────────┐
│  ML Model Comparison Viewer             │
│  (React + Thebe)                        │
│  localhost:5173                         │
│                                         │
│  View assignment notebooks side-by-side │
│  Compare approaches across ML pipeline: │
│  - Data prep                            │
│  - Feature extraction                   │
│  - Model training                       │
│  - Evaluation                           │
└─────────────────────────────────────────┘
         │ WebSocket (via CORS-aware proxy)
         ↓
┌─────────────────────────────────────────┐
│  nginx Proxy (localhost:8888)           │
│                                         │
│  - Handles CORS for HTTP                │
│  - Strips Origin for security           │
│  - Passes WebSocket upgrades cleanly    │
│  - Routes to assignment-specific backend│
└─────────────────────────────────────────┘
         │ Clean protocol upgrade
         ↓
┌─────────────────────────────────────────┐
│  Jupyter Kernel Gateway (127.0.0.1:8889)│
│                                         │
│  - Manages Python kernels               │
│  - Routes execution requests            │
│  - Maintains WebSocket connections      │
└─────────────────────────────────────────┘
         │ Jupyter messaging protocol
         ↓
┌─────────────────────────────────────────┐
│  Python Kernel                          │
│  (scikit-learn, pandas, numpy)          │
│                                         │
│  Executes comparison code:              │
│  - Bayes feature extraction             │
│  - Data preprocessing                   │
│  - Model training                       │
│  Variables persist between cells        │
└─────────────────────────────────────────┘
```

**What we achieved**:
- ✓ Cross-origin HTTP requests work (CORS headers present)
- ✓ WebSocket upgrade succeeds (no CORS headers in 101)
- ✓ Python code executes in browser
- ✓ State persists across cells (can compare approaches)
- ✓ Foundation for multi-assignment comparison tool

**Why this architecture matters**:
- Can run Bayes classifier code, observe feature extraction
- Later: run neural network code on same data
- Compare outputs, understand differences
- Interactive exploration of ML pipeline stages

## What's Next: Docker and Deployment

The WebSocket connection works. Code executes. But right now, everything runs locally. The Kernel Gateway is manually started. Dependencies are global.

For a real comparison tool, I need:
- **Isolated environments**: Bayes assignment needs scikit-learn. Neural network assignment needs PyTorch. They shouldn't conflict.
- **Reproducible setup**: Each assignment gets its own Docker container with exact dependencies.
- **Production deployment**: Deploy to Google Cloud Run so I can access the tool from anywhere.

But Docker development is different from local development. Containers are **immutable**. You can't just `pip install` a new package—you have to rebuild the entire image.

**Coming next**: *Docker, Kernels, and the Development Loop: When Your Environment is Immutable*

We'll explore how container immutability changes the development workflow, why each assignment needs its own backend, and how to optimize Docker builds for fast iteration.

The WebSocket foundation is solid. Now we need to containerize and deploy it.

---

## References

[^1]: Reese, W. (2008). "Nginx: the high-performance web server and reverse proxy." *Linux Journal*, 2008(173), 2. Overview of nginx architecture and capabilities.

[^2]: Nedelcu, C. (2013). *Nginx HTTP Server*. Packt Publishing. Comprehensive guide to nginx configuration and proxy features.

[^3]: Executable Books Community. (2024). "Thebe Documentation: Architecture and API." *thebe.readthedocs.io*. Technical details on Thebe's kernel management.
