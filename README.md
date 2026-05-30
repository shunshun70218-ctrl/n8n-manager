# n8n 安裝及管理懶人包

一支管理面板腳本，把 **Docker + PostgreSQL + Nginx + HTTPS** 架構的 n8n
一鍵部署到全新的 Ubuntu / Debian 機器，並提供 SSL 更新、服務管理、備份、移除等日常維運功能。

## 快速安裝

在新機器上，把這個資料夾複製過去，然後以 root 執行：

```bash
cd n8n-manager
sudo bash n8n_manager.sh
```

選 **1（一鍵安裝）**，依提示：

1. 輸入 FQDN（例：`n8n.example.com`，需先把 DNS A 記錄指到本機）。
2. 貼上 SSL 憑證 `tls.crt`（貼完按 Ctrl+D）。
3. 貼上 SSL 私鑰 `tls.key`（貼完按 Ctrl+D）。

腳本會自動：裝 Docker / docker compose → 建 `/opt/n8n` 目錄結構 → **以 openssl 隨機生成**
DB 密碼與 `N8N_ENCRYPTION_KEY` → 產生 docker-compose.yml 與 nginx 設定 → `docker compose up -d`。
完成後即可開啟 `https://<FQDN>`。

> SSL 憑證可用 Step 1 的 infra 工具（`shun` → SSL 類）以 acme.sh 簽發 Let's Encrypt 憑證後貼入。

## 選單功能

| 選項 | 功能 | 說明 |
|------|------|------|
| 1 | 🆕 一鍵安裝 | 裝 Docker、生成隨機密鑰、產生 compose/nginx、啟動三容器 |
| 2 | 🔐 更新 SSL | 重新貼上 cert/key 並 reload nginx |
| 3 | ⚙️ 服務管理 | 1 狀態 / 2 即時日誌 / 3 重啟 |
| 4 | ❌ 停止並移除 | `docker compose down -v` + 刪除 `/opt/n8n`（需輸入 YES 確認） |
| 5 | 💾 備份 / 查詢 | 匯出 workflows + 解密 credentials 到 `/opt/n8n/backup/<時間戳>/`；或列出既有備份 |

## 備份 / 還原工具（read.sh）

`n8n_manager.sh` 選單只能備份，**還原**請用 `read.sh`：

```bash
sudo bash read.sh
```

| 選項 | 功能 |
|------|------|
| 1 | 📦 立即備份（workflows + 解密 credentials → `/opt/n8n/backup/<時間戳>/`） |
| 2 | ♻️ 從備份還原（列出備份清單供選號，匯入 workflows + credentials 後重啟 n8n） |
| 3 | 📂 查詢備份清單（顯示每個備份的 workflow / credential 數量） |

> **還原行為**：credentials 以解密格式備份，匯入時會用「目前這台」的 `N8N_ENCRYPTION_KEY`
> 重新加密，因此**跨機搬移可正常運作、不需沿用舊金鑰**。同名 workflow/credential 會被更新。

## 架構與路徑

```
/opt/n8n/
├── docker-compose.yml      # 安裝時生成（含隨機密鑰，不進 git）
├── data/                   # n8n 資料卷（/home/node/.n8n，uid 1000）
├── db/                     # PostgreSQL 資料卷
├── nginx/
│   ├── conf.d/n8n.conf     # 反向代理 + 80→443 轉址
│   └── ssl/{tls.crt,tls.key}
└── backup/<時間戳>/        # workflows + credentials 備份
```

三個容器：
- **n8n**（`docker.n8n.io/n8nio/n8n:latest`）：僅綁 `127.0.0.1:5678`，由 nginx 對外。
- **postgres**（`postgres:16-alpine`）：n8n 後端資料庫。
- **nginx**（`nginx:alpine`）：對外 80/443，TLS 終結 + 反向代理到 n8n。

## 特性

- **無寫死機密**：DB 密碼與 `N8N_ENCRYPTION_KEY` 在安裝當下用 `openssl rand` 隨機生成，寫進 `/opt/n8n/docker-compose.yml`（已被 `.gitignore` 排除）。
- **已解鎖 Execute Command 節點**：模板含 `EXECUTIONS_PROCESS=main` 與 `N8N_ENABLE_UNSAFE_EXECUTIONS=true`。
- **HTTPS 預設**：nginx 80 自動轉址 443，`client_max_body_size 50M`，支援 WebSocket（n8n 編輯器即時通訊需要）。

## 注意事項

- **不含機密**：真實 SSL 憑證/私鑰、生成的 `docker-compose.yml`、n8n `data/`、`db/`、所有備份（含解密後的 credentials）皆未包入，由安裝/使用時在目標機產生。
- 安裝目標固定為 `/opt/n8n/`。
- `N8N_ENCRYPTION_KEY` 是還原 credentials 的關鍵：**全新安裝會生成新金鑰**；若要把舊機 credentials 搬到新機，需沿用舊機的金鑰，否則既有 credentials 無法解密。
- 選項 4 的 `down -v` 會刪除資料卷，等同清空所有 workflow 與資料，請先備份。
