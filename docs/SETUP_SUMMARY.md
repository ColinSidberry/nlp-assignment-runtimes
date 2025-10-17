# Assignment 1 Bayes - Jupyter Kernel Gateway Setup

## Architecture

```
Browser (localhost:5173)
    ↓ HTTP/WS
nginx (localhost:8888) - CORS proxy
    ↓ HTTP/WS (internal)
Jupyter Kernel Gateway (127.0.0.1:8889)
```

## Current Status

### ✅ Working
- Docker container builds and runs successfully
- nginx CORS proxy is configured correctly
- CORS headers are no longer duplicated (proxy_hide_header fixed this)
- WebSocket upgrade successful (Status 101)
- Kernel session created successfully
- WebSocket connection established to kernel

### 🔍 Investigating
- Thebe connects to kernel but doesn't detect it as "ready"
- Kernel status events may not be firing
- Need to verify Thebe cell selection with `data-executable="true"`

## Files

### Docker Configuration
- `Dockerfile` - Jupyter Kernel Gateway + nginx
- `docker-compose.yml` - Container orchestration with volume mounts
- `start.sh` - Startup script (nginx + kernel gateway)
- `nginx.conf` - CORS proxy configuration
- `requirements.txt` - Python dependencies

### Helper Scripts
- `docker-helper.sh` - Quick Docker Compose commands
- `test-websocket.html` - WebSocket diagnostic tool

## Quick Commands

```bash
# Start container
docker-compose up -d

# Restart (apply nginx config changes)
docker-compose restart

# View logs
docker-compose logs -f

# Stop container
docker-compose down

# Full rebuild
./docker-helper.sh rebuild
```

## Kernel Connection Test

### API Endpoints
```bash
# Check status (mock endpoint)
curl http://localhost:8888/api/status

# List sessions
curl http://localhost:8888/api/sessions

# List kernels
curl http://localhost:8888/api/kernels

# List kernel specs
curl http://localhost:8888/api/kernelspecs
```

### WebSocket Test
Open `test-websocket.html` in browser to test kernel WebSocket connection directly.

## Frontend Configuration

**File:** `/Users/colinsidberry/Northeastern/NLP/nlp-assignment-viewer/src/config/assignments.js`

```javascript
kernelUrl: 'http://localhost:8888'
```

## Troubleshooting

### Issue: Kernel connection stuck on "Connecting"
**Symptoms:** WebSocket connects (101), but kernel status never becomes "ready"

**Debug Steps:**
1. Check browser console for Thebe logs (🔍, ✅, ⏳, ⚠️)
2. Verify cells have `data-executable="true"` attribute
3. Check WebSocket Messages tab for kernel communication
4. Test with `test-websocket.html`

### Issue: Duplicate CORS headers
**Fixed:** Added `proxy_hide_header` directives in nginx.conf

### Issue: /api/status 404
**Fixed:** Added mock endpoint in nginx.conf

## Security Notes

- nginx strips Origin header before proxying to Kernel Gateway
- Kernel Gateway runs on localhost only (127.0.0.1:8889)
- nginx handles ALL CORS (Kernel Gateway CORS disabled)
- No authentication token required (development only!)

## Next Steps

1. Debug Thebe kernel status detection
2. Verify code execution works once kernel is ready
3. Set up CI/CD with GitHub Actions
4. Deploy to Google Cloud Run
5. Update frontend to use Cloud Run URL in production
