#!/bin/bash
# 🚀 n8n 管理面板 v3.2 - Ubuntu 24.04
# 架構：Docker + PostgreSQL + Nginx + HTTPS
# 功能：Install / SSL / Manage / Uninstall / Backup
# 說明：安裝時自動以 openssl 生成隨機 DB 密碼與 N8N_ENCRYPTION_KEY（無寫死機密）；
#       已解鎖 Execute Command 節點（EXECUTIONS_PROCESS=main + N8N_ENABLE_UNSAFE_EXECUTIONS）。

set -e
N8N_DIR="/opt/n8n"

clear
echo "🚀 n8n 管理面板 v3.2"
echo "======================"
echo "1. 🆕 一鍵安裝 n8n"
echo "2. 🔐 更新 SSL 憑證"
echo "3. ⚙️ 服務管理"
echo "4. ❌ 停止並移除 n8n"
echo "5. 💾 備份 / 查詢 n8n Workflow & Credentials"
echo "======================"
read -p "請選擇功能 (1-5): " CHOICE

case $CHOICE in
  1) ACTION="install" ;;
  2) ACTION="ssl-update" ;;
  3) ACTION="manage" ;;
  4) ACTION="uninstall" ;;
  5) ACTION="backup" ;;
  *) echo "❌ 無效選項"; exit 1 ;;
esac

# ========================================
# 共用函數
# ========================================
check_docker() {
  if ! command -v docker &>/dev/null; then
    curl -fsSL https://get.docker.com | sh
    systemctl enable --now docker
  fi
}

check_compose() {
  if ! docker compose version &>/dev/null; then
    curl -L https://github.com/docker/compose/releases/download/v2.27.0/docker-compose-$(uname -s)-$(uname -m) \
      -o /usr/local/bin/docker-compose
    chmod +x /usr/local/bin/docker-compose
  fi
}

input_cert() {
  echo ""
  echo "📄 請貼上 SSL 憑證 (tls.crt)，完成後 Ctrl+D"
  cat > /tmp/tls.crt

  echo ""
  echo "🔑 請貼上 SSL 私鑰 (tls.key)，完成後 Ctrl+D"
  cat > /tmp/tls.key

  openssl x509 -in /tmp/tls.crt -noout >/dev/null || { echo "❌ 憑證錯誤"; exit 1; }
  openssl rsa -in /tmp/tls.key -check -noout >/dev/null || { echo "❌ 私鑰錯誤"; exit 1; }
}

# ========================================
# 功能 1：安裝
# ========================================
if [ "$ACTION" = "install" ]; then
  check_docker
  check_compose

  read -p "🌐 請輸入 FQDN (例: n8n.example.com): " FQDN
  [[ ! $FQDN =~ ^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]] && { echo "❌ FQDN 錯誤"; exit 1; }

  input_cert

  rm -rf $N8N_DIR
  mkdir -p $N8N_DIR/{data,db,backup,nginx/{ssl,conf.d}}
  cd $N8N_DIR

  cp /tmp/tls.* nginx/ssl/
  chmod 600 nginx/ssl/*
  rm -f /tmp/tls.*

  chown -R 1000:1000 data
  chown -R 999:999 db

  N8N_PASSWORD="n8n$(openssl rand -hex 6)"
  N8N_ENCRYPTION_KEY="$(openssl rand -hex 32)"

  cat > docker-compose.yml <<EOF
services:
  postgres:
    image: postgres:16-alpine
    restart: unless-stopped
    environment:
      POSTGRES_DB: n8n
      POSTGRES_USER: n8n
      POSTGRES_PASSWORD: ${N8N_PASSWORD}
    volumes:
      - ./db:/var/lib/postgresql/data

  n8n:
    image: docker.n8n.io/n8nio/n8n:latest
    restart: unless-stopped
    user: "1000:1000"
    ports:
      - "127.0.0.1:5678:5678"
    environment:
      DB_TYPE: postgresdb
      DB_POSTGRESDB_HOST: postgres
      DB_POSTGRESDB_PORT: 5432
      DB_POSTGRESDB_DATABASE: n8n
      DB_POSTGRESDB_USER: n8n
      DB_POSTGRESDB_PASSWORD: ${N8N_PASSWORD}
      N8N_HOST: ${FQDN}
      N8N_PORT: 5678
      N8N_PROTOCOL: https
      WEBHOOK_URL: https://${FQDN}/
      GENERIC_TIMEZONE: Asia/Taipei
      N8N_ENCRYPTION_KEY: ${N8N_ENCRYPTION_KEY}
      N8N_TRUST_PROXY: "true"

      # 🔑 解鎖 Execute Command 節點
      EXECUTIONS_PROCESS: main
      N8N_ENABLE_UNSAFE_EXECUTIONS: "true"
    volumes:
      - ./data:/home/node/.n8n
    depends_on:
      - postgres

  nginx:
    image: nginx:alpine
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./nginx/conf.d:/etc/nginx/conf.d:ro
      - ./nginx/ssl:/etc/nginx/ssl:ro
    depends_on:
      - n8n
EOF

  cat > nginx/conf.d/n8n.conf <<EOF
server {
  listen 80;
  server_name ${FQDN};
  return 301 https://\$host\$request_uri;
}
server {
  listen 443 ssl;
  http2 on;
  server_name ${FQDN};
  ssl_certificate /etc/nginx/ssl/tls.crt;
  ssl_certificate_key /etc/nginx/ssl/tls.key;
  client_max_body_size 50M;
  location / {
    proxy_pass http://n8n:5678;
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto \$scheme;
    proxy_http_version 1.1;
    proxy_set_header Upgrade \$http_upgrade;
    proxy_set_header Connection "upgrade";
  }
}
EOF

  docker compose up -d
  echo "🎉 安裝完成 👉 https://${FQDN}"
fi

# ========================================
# 功能 2：更新 SSL
# ========================================
if [ "$ACTION" = "ssl-update" ]; then
  cd $N8N_DIR || exit 1
  input_cert
  cp /tmp/tls.* nginx/ssl/
  chmod 600 nginx/ssl/*
  rm -f /tmp/tls.*
  docker compose exec nginx nginx -s reload
  echo "✅ SSL 更新完成"
fi

# ========================================
# 功能 3：管理
# ========================================
if [ "$ACTION" = "manage" ]; then
  cd $N8N_DIR || exit 1
  echo "1. 狀態  2. 日誌  3. 重啟"
  read -p "選擇: " M
  case $M in
    1) docker compose ps ;;
    2) docker compose logs -f n8n ;;
    3) docker compose restart ;;
  esac
fi

# ========================================
# 功能 4：移除
# ========================================
if [ "$ACTION" = "uninstall" ]; then
  read -p "⚠️ 輸入 YES 確認移除: " C
  [ "$C" != "YES" ] && exit 0
  docker compose down -v 2>/dev/null || true
  rm -rf $N8N_DIR
  echo "✅ 已完全移除 n8n"
fi

# ========================================
# 功能 5：備份 / 查詢
# ========================================
if [ "$ACTION" = "backup" ]; then
  cd $N8N_DIR || exit 1

  echo "======================"
  echo "1. 📦 立即備份 n8n"
  echo "2. 📂 查詢備份檔案"
  echo "======================"
  read -p "請選擇 (1-2): " B

  case $B in
    1)
      # 建立備份目錄，帶時間戳
      BACKUP_DIR="$N8N_DIR/backup/$(date +%Y%m%d-%H%M%S)"
      mkdir -p "$BACKUP_DIR"

      echo "📦 開始備份 n8n workflows & credentials"
      echo "🕒 時間：$(date +%Y-%m-%d\ %H:%M:%S)"

      # 空的類別（全新機常見：有 workflow 但還沒建 credential）不應中止 set -e 腳本
      echo "🔐 備份 credentials..."
      if docker compose exec -T n8n n8n export:credentials --backup --decrypted --output=/tmp/credentials 2>/dev/null \
         && docker compose cp n8n:/tmp/credentials "$BACKUP_DIR/credentials" 2>/dev/null; then :;
      else echo "⚠️ 無 credentials 或匯出失敗，略過。"; fi
      docker compose exec -T n8n rm -rf /tmp/credentials 2>/dev/null || true

      echo "🧩 備份 workflows..."
      if docker compose exec -T n8n n8n export:workflow --backup --output=/tmp/workflows 2>/dev/null \
         && docker compose cp n8n:/tmp/workflows "$BACKUP_DIR/workflows" 2>/dev/null; then :;
      else echo "⚠️ 無 workflows 或匯出失敗，略過。"; fi
      docker compose exec -T n8n rm -rf /tmp/workflows 2>/dev/null || true

      echo "✅ 備份完成"
      echo "📂 備份路徑：$BACKUP_DIR"
      ;;
    2)
      # 查詢備份
      if [ ! -d "$N8N_DIR/backup" ]; then
        echo "⚠️ 尚未有任何備份"
        exit 0
      fi
      echo "📂 備份清單："
      ls -lh "$N8N_DIR/backup"
      echo ""
      echo "📍 備份根目錄：$N8N_DIR/backup"
      ;;
    *)
      echo "❌ 無效選項"
      ;;
  esac
fi

