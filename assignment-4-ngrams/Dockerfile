FROM jupyter/minimal-notebook:python-3.11

USER root
WORKDIR /app

# Install nginx for CORS proxy
RUN apt-get update && \
    apt-get install -y nginx && \
    rm -rf /var/lib/apt/lists/*

# Copy dependencies
COPY requirements.txt .

# Install Python packages
RUN pip install --no-cache-dir -r requirements.txt

# Install Jupyter Kernel Gateway for Thebe (use 2.x for Thebe compatibility)
RUN pip install --no-cache-dir jupyter-kernel-gateway==2.5.2

# Copy nginx configuration and startup script
COPY nginx.conf /etc/nginx/nginx.conf
COPY start.sh /app/start.sh
RUN chmod +x /app/start.sh

EXPOSE 8888

# Run as root to allow nginx to bind to port 8888
# (Container isolation provides security)
USER root

# Start both nginx and kernel gateway
CMD ["/app/start.sh"]
