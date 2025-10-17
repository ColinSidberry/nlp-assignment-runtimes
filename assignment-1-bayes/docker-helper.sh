#!/bin/bash
# Docker Compose helper script for assignment-1-bayes runtime

set -e

case "$1" in
  start|up)
    echo "🚀 Starting assignment-1 runtime..."
    docker-compose up -d
    echo "✅ Runtime started at http://localhost:8888"
    ;;

  stop|down)
    echo "🛑 Stopping assignment-1 runtime..."
    docker-compose down
    echo "✅ Runtime stopped"
    ;;

  restart)
    echo "🔄 Restarting assignment-1 runtime..."
    docker-compose restart
    echo "✅ Runtime restarted (nginx config changes applied)"
    ;;

  rebuild)
    echo "🔨 Rebuilding assignment-1 runtime..."
    docker-compose down
    docker-compose build --no-cache
    docker-compose up -d
    echo "✅ Runtime rebuilt and started"
    ;;

  logs)
    echo "📋 Showing logs (Ctrl+C to exit)..."
    docker-compose logs -f
    ;;

  status)
    echo "📊 Container status:"
    docker-compose ps
    echo ""
    echo "🔍 Testing connection..."
    curl -s http://localhost:8888/api/status | python3 -m json.tool || echo "❌ Connection failed"
    ;;

  shell)
    echo "🐚 Opening shell in container..."
    docker-compose exec assignment-1-runtime bash
    ;;

  *)
    echo "Usage: $0 {start|stop|restart|rebuild|logs|status|shell}"
    echo ""
    echo "Commands:"
    echo "  start    - Start the runtime container"
    echo "  stop     - Stop the runtime container"
    echo "  restart  - Restart container (applies nginx.conf changes)"
    echo "  rebuild  - Full rebuild and restart (for Dockerfile/requirements.txt changes)"
    echo "  logs     - Show container logs"
    echo "  status   - Check container status and connection"
    echo "  shell    - Open bash shell in container"
    exit 1
    ;;
esac
