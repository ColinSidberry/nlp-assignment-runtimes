#!/bin/bash

echo "🚀 Starting Jupyter Kernel Gateway with nginx CORS proxy..."

# Create nginx temp directories
mkdir -p /tmp/nginx-client-body /tmp/nginx-proxy /tmp/nginx-fastcgi /tmp/nginx-uwsgi /tmp/nginx-scgi

# Start Kernel Gateway on port 8889 (internal)
# Redirect output to see what's happening
echo "   Starting Kernel Gateway on port 8889..."
jupyter kernelgateway \
    --KernelGatewayApp.ip=127.0.0.1 \
    --KernelGatewayApp.port=8889 \
    --KernelGatewayApp.auth_token= \
    --JupyterWebsocketPersonality.list_kernels=True \
    2>&1 | sed 's/^/[Kernel Gateway] /' &

GATEWAY_PID=$!

# Wait for Kernel Gateway to actually be listening
echo "   Waiting for Kernel Gateway to be ready..."
for i in {1..30}; do
    if curl -s http://127.0.0.1:8889/api >/dev/null 2>&1; then
        echo "   ✓ Kernel Gateway is ready!"
        break
    fi
    if ! kill -0 $GATEWAY_PID 2>/dev/null; then
        echo "   ✗ Kernel Gateway process died!"
        exit 1
    fi
    sleep 1
done

# Start nginx on port 8888 (external)
echo "   Starting nginx CORS proxy on port 8888..."
nginx -g 'daemon off;'
