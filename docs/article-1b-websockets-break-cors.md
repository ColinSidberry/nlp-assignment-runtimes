# When CORS Meets WebSockets: The 101 Response Problem

In the previous article, I solved CORS for my ML comparison tool. HTTP requests worked perfectly:
- `GET /api/kernels` returned a list of kernels
- `POST /api/kernels` created new kernels
- `DELETE /api/kernels/{id}` killed kernels

The frontend at `localhost:5173` could talk to the backend at `localhost:8888`. CORS headers in place. Preflight OPTIONS requests succeeding. Everything looked correct.

But I couldn't actually **run code** yet. To execute Python in a Jupyter kernel, you need a WebSocket connection to `/api/kernels/{id}/channels`. This is how Jupyter's real-time messaging protocol works[^1].

I clicked "Run" on a code cell:

```python
from sklearn.naive_bayes import MultinomialNB
print("Training Bayes classifier...")
```

The browser console showed:

```
WebSocket connection to 'ws://localhost:8888/api/kernels/abc123/channels' failed:
Error during WebSocket handshake: Unexpected response code: 403
```

**403 Forbidden**. The Kernel Gateway was rejecting the WebSocket connection.

But why? I had CORS configured. Regular HTTP requests to `/api/kernels/abc123` worked fine. What was different about the WebSocket endpoint?

## Why WebSockets Are Different

HTTP requests are **stateless and one-shot**[^2]:

```
Browser: "Give me the list of kernels"
         ↓ GET /api/kernels
Server:  "Here you go: [kernel1, kernel2]"
         ↓ 200 OK
Connection closes
```

Every request is independent. The server processes it, returns a response, and closes the connection.

**WebSockets are stateful and persistent**[^3]:

```
Browser: "I want to open a permanent channel to this kernel"
         ↓ GET /api/kernels/abc123/channels (upgrade request)
Server:  "Connection upgraded. Now we have a bidirectional channel"
         ↓ 101 Switching Protocols
Connection stays open indefinitely

Browser ↔ Server: Continuous bidirectional messaging
```

The connection stays alive. The browser can send Python code at any time. The server can push results back at any time. State accumulates—variables persist between executions, just like a real Jupyter notebook.

### Why This Matters for My ML Comparison Tool

Consider comparing feature extraction approaches:

**Cell 1** (Bayes approach):
```python
from sklearn.feature_extraction.text import CountVectorizer
vectorizer = CountVectorizer()
X_bayes = vectorizer.fit_transform(texts)
print(f"Bayes features shape: {X_bayes.shape}")
```

**Cell 2** (Neural approach - later assignment):
```python
from transformers import AutoTokenizer
tokenizer = AutoTokenizer.from_pretrained('bert-base-uncased')
X_neural = tokenizer(texts, padding=True, return_tensors='pt')
print(f"Neural features shape: {X_neural['input_ids'].shape}")
```

**Cell 3** (Comparison):
```python
print(f"Bayes: {X_bayes.shape}")     # Still has access to X_bayes!
print(f"Neural: {X_neural.shape}")   # And X_neural!
```

This only works because **the kernel maintains state between cells**. Variables `X_bayes` and `X_neural` persist. The WebSocket connection keeps the kernel alive.

With HTTP request-response, each execution would be isolated. No state. No comparison possible.

## The WebSocket Handshake Protocol

WebSocket connections don't start as WebSocket. They start as HTTP requests that get **upgraded** to WebSocket[^4].

Here's the handshake protocol:

### Step 1: Browser Sends HTTP Upgrade Request

```http
GET /api/kernels/abc123/channels HTTP/1.1
Host: localhost:8888
Upgrade: websocket
Connection: Upgrade
Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==
Sec-WebSocket-Version: 13
Origin: http://localhost:5173
```

**Key headers**:
- `Upgrade: websocket` — "I want to switch from HTTP to WebSocket"
- `Connection: Upgrade` — "Don't close this connection after responding"
- `Sec-WebSocket-Key` — Random value for security handshake
- `Origin` — Where this request is coming from (for security check)

This is still HTTP/1.1. The browser is asking: "Can we upgrade this connection to WebSocket?"

### Step 2: Server Responds With 101 Switching Protocols

If the server agrees:

```http
HTTP/1.1 101 Switching Protocols
Upgrade: websocket
Connection: Upgrade
Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=
```

**Status code 101**: "Switching Protocols"—the connection is no longer HTTP. It's now WebSocket[^5].

The `Sec-WebSocket-Accept` value is computed from the client's `Sec-WebSocket-Key`. The browser validates this to confirm the server supports WebSocket.

### Step 3: WebSocket Connection Established

After the 101 response, both sides switch to the WebSocket protocol. The HTTP request-response pattern is gone. Now it's bidirectional messaging:

```
Browser ⟷ Server: WebSocket frames
```

The connection stays open until explicitly closed.

### Visualizing the Flow

```
WebSocket Handshake Timeline:

t=0ms:  Browser
          ↓ GET /api/kernels/abc123/channels (HTTP)
          ↓ Upgrade: websocket
          ↓ Origin: http://localhost:5173

t=5ms:  Kernel Gateway
          (Validates: Is this upgrade allowed?)
          (Checks: Is the Origin acceptable?)

t=10ms: Kernel Gateway
          ↓ 101 Switching Protocols
          ↓ Upgrade: websocket

t=15ms: Browser
          (Validates: Is this a valid 101 response?)
          ✓ WebSocket connection open

t=20ms+: Browser ⟷ Kernel Gateway
          WebSocket messaging active
```

## The Critical Moment: The 101 Response

That HTTP 101 response is where things get tricky. The WebSocket specification is very strict about what this response can contain[^6].

**The 101 response must be clean**. It should only have:
- Status line: `HTTP/1.1 101 Switching Protocols`
- WebSocket headers: `Upgrade`, `Connection`, `Sec-WebSocket-Accept`
- **Nothing else**

Why so strict? Because the browser is switching protocols. After sending this response, the server **stops speaking HTTP** and starts speaking WebSocket. Any extra HTTP headers in the 101 response can corrupt the protocol upgrade.

### What Happens When You Add CORS Headers

Here's what I tried first. In my nginx configuration, I had:

```nginx
location / {
    # Add CORS headers for all responses
    add_header Access-Control-Allow-Origin * always;
    add_header Access-Control-Allow-Methods "GET, POST, DELETE, OPTIONS" always;

    proxy_pass http://127.0.0.1:8889;
}
```

The `always` flag means "add these headers to **all** responses"—including 101 responses.

So when the Kernel Gateway sent:

```http
HTTP/1.1 101 Switching Protocols
Upgrade: websocket
Connection: Upgrade
Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=
```

nginx transformed it into:

```http
HTTP/1.1 101 Switching Protocols
Upgrade: websocket
Connection: Upgrade
Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=
Access-Control-Allow-Origin: *        ← CORS header added
Access-Control-Allow-Methods: GET, POST, DELETE, OPTIONS  ← CORS header added
```

The browser rejected this with:

```
Error during WebSocket handshake: Response must not include
'Access-Control-Allow-Origin' header
```

**The breakthrough insight**: CORS is an HTTP mechanism. The 101 response is the **last HTTP message** before switching to WebSocket. CORS headers don't belong in a protocol switch response[^7].

It's like trying to add cream to coffee while it's still brewing. The timing is wrong. The 101 response must be clean to allow the protocol transition.

## What I Tried (That Didn't Work)

### Attempt 1: Flask-CORS Library

Before using nginx, I tried proxying through a Flask app:

```python
from flask import Flask
from flask_cors import CORS

app = Flask(__name__)
CORS(app)  # Enable CORS for all routes

@app.route('/api/kernels/<kernel_id>/channels')
def kernel_channels(kernel_id):
    # Proxy WebSocket to Kernel Gateway
    return proxy_to_kernel_gateway(kernel_id)
```

**Result**: The Flask-CORS library automatically adds CORS headers to **all responses**, including 101 responses. The WebSocket upgrade failed with the same error.

**Why it failed**: Application-level CORS libraries don't understand WebSocket protocol upgrades. They treat the 101 response like any other HTTP response and add CORS headers to it.

### Attempt 2: Kernel Gateway CORS Configuration

I tried configuring CORS directly in Jupyter Kernel Gateway:

```python
# jupyter_kernel_gateway_config.py
c.KernelGatewayApp.allow_origin = '*'
c.KernelGatewayApp.allow_credentials = True
```

**Result**: HTTP requests worked, but WebSocket connections returned **403 Forbidden** (the original error).

**Why it failed**: The Kernel Gateway checks the `Origin` header against its allow list. My browser was sending:

```http
Origin: http://localhost:5173
```

But Kernel Gateway was listening on `localhost:8889`. Different ports = different origins. The Gateway rejected it as cross-origin.

Even with `allow_origin = '*'`, there were edge cases where the Origin validation blocked the connection[^8].

### Attempt 3: Strip Origin in Flask

I tried removing the `Origin` header before proxying:

```python
@app.route('/api/kernels/<kernel_id>/channels')
def kernel_channels(kernel_id):
    # Remove Origin header
    headers = {k: v for k, v in request.headers if k != 'Origin'}
    return proxy_to_kernel_gateway(kernel_id, headers)
```

**Result**: This got further—the 403 went away. But now:

```
WebSocket connection failed: Response must not include
'Access-Control-Allow-Origin' header
```

Back to the CORS-headers-in-101-response problem.

**Why it failed**: Flask-CORS was still adding CORS headers to the 101 response.

## Decoding the Error Messages

I encountered three distinct errors. Each revealed something different about the problem:

### Error 1: "Unexpected response code: 403"

```
WebSocket connection to 'ws://localhost:8888/api/kernels/abc123/channels' failed:
Error during WebSocket handshake: Unexpected response code: 403
```

**What this means**: The server rejected the upgrade request entirely. It never sent a 101 response.

**Cause**: Origin header validation failed. The Kernel Gateway saw `Origin: http://localhost:5173` and said "I don't allow that origin."

**Diagnosis**: Check what Origin the browser is sending and what origins the server allows.

### Error 2: "Response must not include 'Access-Control-Allow-Origin' header"

```
WebSocket connection failed:
Error during WebSocket handshake: Response must not include
'Access-Control-Allow-Origin' header
```

**What this means**: The server sent a 101 response, but it contained CORS headers. The browser rejected the protocol upgrade.

**Cause**: CORS middleware or proxy adding headers to all responses, including 101.

**Diagnosis**: The 101 response is being polluted with HTTP headers that don't belong.

### Error 3: "Invalid Sec-WebSocket-Accept header"

```
WebSocket connection failed:
Error during WebSocket handshake: Invalid Sec-WebSocket-Accept header
```

**What this means**: The `Sec-WebSocket-Accept` value doesn't match what the browser expected.

**Cause**: The proxy or middleware corrupted the response, or the server doesn't properly support WebSocket.

**Diagnosis**: Something in the middle is interfering with the WebSocket handshake protocol.

## The Realization: Application-Level Solutions Won't Work

After trying Flask-CORS, Kernel Gateway configuration, and various header manipulation approaches, I realized the fundamental problem:

**Application-level frameworks handle CORS uniformly**. They add CORS headers to responses at the HTTP layer. They don't have fine-grained control over specific response codes (like 101).

What I needed:
1. Add CORS headers to regular HTTP responses (200, 201, 404, etc.)
2. **Don't** add CORS headers to 101 Switching Protocols responses
3. Strip the Origin header before forwarding to Kernel Gateway
4. Do all of this at the infrastructure level, not application level

**Flask can't do this**. Express can't do this. Django can't do this. They're designed for application logic, not infrastructure-level header manipulation.

I needed something that operates at the HTTP protocol level—something that can intercept requests and responses, modify headers surgically, and route traffic intelligently.

**I needed a reverse proxy**: nginx.

## What's Next

CORS works great for HTTP. But WebSockets require special handling:
- No CORS headers in the 101 response
- Origin header must be handled carefully
- Application frameworks can't provide the necessary control

The solution requires infrastructure-level header manipulation. Not at the application layer (Flask/Django), but at the proxy layer.

**Coming next**: *nginx Proxy Architecture: Surgical Header Control*

We'll see how nginx gives you exact control over when and where CORS headers appear. How to configure separate handling for HTTP vs WebSocket endpoints. And how to strip the Origin header at precisely the right moment to make Kernel Gateway accept the connection.

The foundation is clear. The problem is understood. Now we build the solution.

---

## References

[^1]: Jupyter Development Team. (2024). "Jupyter Messaging Protocol." *Jupyter Client Documentation*. Details on WebSocket-based kernel communication.

[^2]: Fielding, R., & Reschke, J. (2014). "Hypertext Transfer Protocol (HTTP/1.1): Message Syntax and Routing." *RFC 7230*. IETF. Defines HTTP request-response model.

[^3]: Fette, I., & Melnikov, A. (2011). "The WebSocket Protocol." *RFC 6455*. IETF. Official WebSocket specification.

[^4]: Mozilla Developer Network. (2024). "Writing WebSocket servers." *MDN Web Docs*. Guide to WebSocket handshake protocol.

[^5]: Pimentel, V., & Nickerson, B. G. (2012). "Communicating and displaying real-time data with WebSocket." *IEEE Internet Computing*, 16(4), 45-53. Practical applications of WebSocket protocol.

[^6]: Grigorik, I. (2013). *High Performance Browser Networking*. O'Reilly Media. Chapter 17 covers WebSocket upgrade requirements.

[^7]: van Kesteren, A. (Ed.). (2020). "Cross-Origin Resource Sharing." *W3C Recommendation*. W3C. Notes on CORS and protocol upgrades.

[^8]: Jupyter Development Team. (2024). "Jupyter Kernel Gateway Configuration." *jupyter-kernel-gateway.readthedocs.io*. Documentation on CORS settings and limitations.
