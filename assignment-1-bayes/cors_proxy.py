#!/usr/bin/env python3
"""
Simple CORS proxy for Jupyter Kernel Gateway local development.
This solves the CORS preflight OPTIONS request issue.

Usage: python cors_proxy.py
Then connect frontend to http://localhost:8889 instead of :8888
"""

from flask import Flask, request, Response
import requests
from flask_cors import CORS

app = Flask(__name__)
CORS(app, resources={
    r"/*": {
        "origins": "*",
        "methods": ["GET", "POST", "PUT", "DELETE", "OPTIONS", "PATCH"],
        "allow_headers": "*",
        "expose_headers": "*"
    }
})

# Jupyter Kernel Gateway backend
BACKEND_URL = "http://localhost:8888"

@app.route('/api/status', methods=['GET', 'OPTIONS'])
def status():
    """Mock /api/status endpoint (Kernel Gateway doesn't have this)"""
    print(f"[PROXY] {request.method} /api/status (MOCKED)")
    return {"status": "ok", "version": "gateway-proxy"}, 200

@app.route('/', defaults={'path': ''}, methods=['GET', 'POST', 'PUT', 'DELETE', 'OPTIONS', 'PATCH'])
@app.route('/<path:path>', methods=['GET', 'POST', 'PUT', 'DELETE', 'OPTIONS', 'PATCH'])
def proxy(path):
    """Proxy all requests to Jupyter Kernel Gateway"""

    # Build target URL
    url = f"{BACKEND_URL}/{path}"

    # Forward query parameters
    if request.query_string:
        url += '?' + request.query_string.decode('utf-8')

    print(f"[PROXY] {request.method} {url}")

    # Forward request to backend
    resp = requests.request(
        method=request.method,
        url=url,
        headers={k: v for k, v in request.headers if k.lower() != 'host'},
        data=request.get_data(),
        allow_redirects=False
    )

    # Return response
    excluded_headers = ['content-encoding', 'content-length', 'transfer-encoding', 'connection']
    headers = [(k, v) for k, v in resp.raw.headers.items() if k.lower() not in excluded_headers]

    return Response(resp.content, resp.status_code, headers)

if __name__ == '__main__':
    print("🚀 Starting CORS proxy for Jupyter Kernel Gateway")
    print(f"   Backend: {BACKEND_URL}")
    print(f"   Proxy:   http://localhost:8889")
    print(f"   Frontend should connect to: http://localhost:8889")
    app.run(host='0.0.0.0', port=8889, debug=True)
