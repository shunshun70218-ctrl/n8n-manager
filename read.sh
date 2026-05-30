#!/bin/bash
# 💾 n8n 備份 / 還原工具
# 架構：Docker + PostgreSQL + Nginx（搭配 n8n_manager.sh 安裝的 /opt/n8n）
# 功能：立即備份、從備份還原（匯入 workflows + credentials）、查詢備份
#
# 用法： bash read.sh
#
# ⚠️ 還原說明：credentials 以「解密」格式備份，匯入時會用「目前這台」的
#    N8N_ENCRYPTION_KEY 重新加密。跨機搬移可正常運作；不需沿用舊金鑰。

set -uo pipefail
N8N_DIR="/opt/n8n"
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'

# ---- 前置檢查 ----
if [[ ! -d "$N8N_DIR" ]]; then
  echo -e "${RED}❌ 找不到 $N8N_DIR，請先用 n8n_manager.sh 安裝 n8n。${NC}"; exit 1
fi
cd "$N8N_DIR" || exit 1
if ! docker compose ps n8n 2>/dev/null | grep -q "Up\|running"; then
  echo -e "${YELLOW}⚠️ n8n 容器似乎沒在運行，匯出/匯入可能失敗。${NC}"
fi

dc() { docker compose "$@"; }

# ========================================
# 備份
# ========================================
do_backup() {
  local TS BK okc okw
  TS="$(date +%Y%m%d-%H%M%S)"
  BK="$N8N_DIR/backup/$TS"
  mkdir -p "$BK"
  echo -e "${CYAN}📦 開始備份（$TS）...${NC}"
  okc=0; okw=0

  # 空的類別（全新機常見：有 workflow 但還沒建 credential）不應中止整個備份
  echo "🔐 匯出 credentials（解密）..."
  if dc exec -T n8n n8n export:credentials --backup --decrypted --output=/tmp/credentials 2>/dev/null \
     && dc cp n8n:/tmp/credentials "$BK/credentials" 2>/dev/null; then
    okc=1
  else
    echo -e "${YELLOW}⚠️ 無 credentials 或匯出失敗，略過。${NC}"
  fi
  dc exec -T n8n rm -rf /tmp/credentials 2>/dev/null || true

  echo "🧩 匯出 workflows..."
  if dc exec -T n8n n8n export:workflow --backup --output=/tmp/workflows 2>/dev/null \
     && dc cp n8n:/tmp/workflows "$BK/workflows" 2>/dev/null; then
    okw=1
  else
    echo -e "${YELLOW}⚠️ 無 workflows 或匯出失敗，略過。${NC}"
  fi
  dc exec -T n8n rm -rf /tmp/workflows 2>/dev/null || true

  if [[ $okc -eq 0 && $okw -eq 0 ]]; then
    echo -e "${RED}❌ 沒有任何 workflow 或 credential 可備份。${NC}"
    rmdir "$BK" 2>/dev/null || true
    return 1
  fi

  local wf cd_
  wf=$(ls -1 "$BK/workflows" 2>/dev/null | wc -l)
  cd_=$(ls -1 "$BK/credentials" 2>/dev/null | wc -l)
  echo -e "${GREEN}✅ 備份完成：$BK${NC}"
  echo -e "   workflows: ${wf} 檔 / credentials: ${cd_} 檔"
  echo -e "   ${YELLOW}此目錄含解密後的 credentials，請妥善保管、勿外流。${NC}"
}

# ========================================
# 列出備份
# ========================================
list_backups() {
  mapfile -t DIRS < <(ls -1d "$N8N_DIR"/backup/*/ 2>/dev/null | sort)
  if [[ ${#DIRS[@]} -eq 0 ]]; then
    echo -e "${YELLOW}⚠️ 尚無任何備份。${NC}"; return 1
  fi
  echo -e "${CYAN}📂 備份清單（$N8N_DIR/backup）：${NC}"
  local i=1
  for d in "${DIRS[@]}"; do
    local wf cd_
    wf=$(ls -1 "$d/workflows" 2>/dev/null | wc -l)
    cd_=$(ls -1 "$d/credentials" 2>/dev/null | wc -l)
    printf "  %2d) %s  (workflows:%s credentials:%s)\n" "$i" "$(basename "$d")" "$wf" "$cd_"
    i=$((i+1))
  done
  return 0
}

# ========================================
# 還原
# ========================================
do_restore() {
  list_backups || return 1
  mapfile -t DIRS < <(ls -1d "$N8N_DIR"/backup/*/ 2>/dev/null | sort)
  echo
  read -p "請選擇要還原的備份編號（Enter 取消）: " SEL
  [[ -z "$SEL" ]] && { echo "已取消。"; return 0; }
  if ! [[ "$SEL" =~ ^[0-9]+$ ]] || (( SEL < 1 || SEL > ${#DIRS[@]} )); then
    echo -e "${RED}❌ 無效編號${NC}"; return 1
  fi
  local BK="${DIRS[$((SEL-1))]%/}"
  echo -e "${YELLOW}⚠️ 即將把「$(basename "$BK")」的 workflows 與 credentials 匯入目前的 n8n。${NC}"
  echo -e "${YELLOW}   同名項目會被更新/覆蓋。credentials 會以本機金鑰重新加密。${NC}"
  read -p "輸入 YES 確認還原: " C
  [[ "$C" != "YES" ]] && { echo "已取消。"; return 0; }

  # 註：docker cp 進容器的檔案屬 root，但 n8n 以 uid 1000 執行，故清理 /tmp
  # 須以 -u 0（root）刪除；且清理失敗不可讓「已成功的匯入」被誤判為失敗。
  if [[ -d "$BK/credentials" ]]; then
    echo "🔐 匯入 credentials..."
    if dc cp "$BK/credentials" n8n:/tmp/credentials \
       && dc exec -T n8n n8n import:credentials --separate --input=/tmp/credentials; then
      dc exec -T -u 0 n8n rm -rf /tmp/credentials 2>/dev/null || true
    else
      echo -e "${RED}❌ credentials 匯入失敗${NC}"; return 1
    fi
  else
    echo -e "${YELLOW}（此備份無 credentials，略過）${NC}"
  fi

  if [[ -d "$BK/workflows" ]]; then
    echo "🧩 匯入 workflows..."
    if dc cp "$BK/workflows" n8n:/tmp/workflows \
       && dc exec -T n8n n8n import:workflow --separate --input=/tmp/workflows; then
      dc exec -T -u 0 n8n rm -rf /tmp/workflows 2>/dev/null || true
    else
      echo -e "${RED}❌ workflows 匯入失敗${NC}"; return 1
    fi
  else
    echo -e "${YELLOW}（此備份無 workflows，略過）${NC}"
  fi

  echo "🔄 重啟 n8n 套用..."
  dc restart n8n >/dev/null 2>&1
  echo -e "${GREEN}✅ 還原完成。${NC}"
}

# ========================================
# 主選單
# ========================================
clear
echo -e "${CYAN}💾 n8n 備份 / 還原工具${NC}"
echo "======================"
echo "1. 📦 立即備份（workflows + credentials）"
echo "2. ♻️  從備份還原"
echo "3. 📂 查詢備份清單"
echo "======================"
read -p "請選擇 (1-3): " CHOICE
echo
case "$CHOICE" in
  1) do_backup ;;
  2) do_restore ;;
  3) list_backups ;;
  *) echo -e "${RED}❌ 無效選項${NC}"; exit 1 ;;
esac
