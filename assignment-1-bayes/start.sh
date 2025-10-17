#!/bin/bash
set -e

echo "🚀 Starting Jupyter Kernel Gateway with nginx CORS proxy..."

# Create nginx temp directories
mkdir -p /tmp/nginx-client-body /tmp/nginx-proxy /tmp/nginx-fastcgi /tmp/nginx-uwsgi /tmp/nginx-scgi

# Start Kernel Gateway on port 8889 (internal)
# Kernel Gateway stays locked down - nginx strips Origin header
echo "   Starting Kernel Gateway on port 8889..."
jupyter kernelgateway \
    --KernelGatewayApp.ip=127.0.0.1 \
    --KernelGatewayApp.port=8889 \
    --KernelGatewayApp.auth_token= \
    --JupyterWebsocketPersonality.list_kernels=True &

# Wait for Kernel Gateway to start
echo "   Waiting for Kernel Gateway to be ready..."
sleep 3

# Start nginx on port 8888 (external)
echo "   Starting nginx CORS proxy on port 8888..."
nginx -g 'daemon off;'
