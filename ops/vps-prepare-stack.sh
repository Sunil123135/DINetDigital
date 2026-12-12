#!/usr/bin/env bash
# Prepares ~/stack as the Claude Code Remote Control work folder on the VPS.
# Safe to re-run. Touches nothing outside ~/stack, except an optional swap file (--with-swap, needs sudo).
# Usage:  bash vps-prepare-stack.sh            # folders + checks only
#         bash vps-prepare-stack.sh --with-swap # also create a 4G swap file if none exists
set -euo pipefail

STACK="$HOME/stack"
WITH_SWAP=false
[[ "${1:-}" == "--with-swap" ]] && WITH_SWAP=true

say()  { printf '\n\033[1m%s\033[0m\n' "$1"; }
ok()   { printf '  [ok]   %s\n' "$1"; }
warn() { printf '  [warn] %s\n' "$1"; }

if [[ "$(id -u)" -eq 0 ]]; then
  warn "You are root. Prefer a normal user in the 'docker' group for Claude Code."
fi

say "1. Work folder"
mkdir -p "$STACK"/{n8n-flows,n8n-backup,services,ops,logs}
ok "$STACK created with: n8n-flows n8n-backup services ops logs"

if [[ ! -f "$STACK/.env" ]]; then
  cat > "$STACK/.env" <<'EOF'
# Secrets for the stack. Fill in on the VPS only. Never commit or paste into chat.
N8N_BASE_URL=http://localhost:5678
N8N_API_KEY=
ANTHROPIC_API_KEY=
APIFY_TOKEN=
TREG_API_KEY=
JEV_API_KEY=
EOF
  ok ".env template created"
else
  ok ".env already exists (left unchanged)"
fi
chmod 600 "$STACK/.env"

cat > "$STACK/.gitignore" <<'EOF'
.env
*.env
logs/
n8n-backup/
EOF
ok ".gitignore written (.env, logs, backups excluded)"

if [[ ! -d "$STACK/.git" ]]; then
  git -C "$STACK" init -q && ok "git repo initialised in $STACK"
else
  ok "git repo already present"
fi

say "2. Prerequisites"
command -v node   >/dev/null && ok "node $(node -v)"   || warn "node missing (need 18+)"
command -v claude >/dev/null && ok "claude $(claude --version 2>/dev/null | head -1)" \
  || warn "claude missing: npm install -g @anthropic-ai/claude-code"
if command -v docker >/dev/null; then
  docker ps >/dev/null 2>&1 && ok "docker usable by $(whoami)" \
    || warn "docker present but $(whoami) cannot use it (add to 'docker' group, then log out/in)"
else
  warn "docker missing"
fi
command -v tmux >/dev/null && ok "tmux present" || warn "tmux missing: sudo apt install -y tmux"

say "3. Memory headroom"
avail_mb=$(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo)
echo "  available: ${avail_mb} MB"
if   (( avail_mb >= 1500 )); then ok "enough headroom for Claude Code (1 GB cap)"
elif (( avail_mb >= 1000 )); then warn "tight: run with the 1 GB cap and add swap"
else warn "too low (<1 GB): free memory or add swap before starting Claude Code"; fi

if swapon --show --noheadings | grep -q .; then
  ok "swap active: $(swapon --show --noheadings | awk '{print $1, $3}' | head -1)"
elif $WITH_SWAP; then
  sudo fallocate -l 4G /swapfile && sudo chmod 600 /swapfile
  sudo mkswap /swapfile >/dev/null && sudo swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
  ok "4G swap file created and enabled"
else
  warn "no swap. Re-run with --with-swap to add a 4G safety net"
fi

say "4. n8n container"
if command -v docker >/dev/null && docker ps >/dev/null 2>&1; then
  n8n=$(docker ps --format '{{.Names}} {{.Image}}' | awk '/n8n/ {print $1; exit}')
  if [[ -n "$n8n" ]]; then
    ok "n8n container: $n8n"
    ts=$(date +%Y%m%d-%H%M%S)
    if docker exec "$n8n" n8n export:workflow --all --separate --output="/tmp/wf-$ts" >/dev/null 2>&1 \
       && docker cp "$n8n:/tmp/wf-$ts" "$STACK/n8n-backup/$ts" >/dev/null 2>&1; then
      ok "workflows backed up to $STACK/n8n-backup/$ts ($(ls "$STACK/n8n-backup/$ts" | wc -l) files)"
      docker exec "$n8n" rm -rf "/tmp/wf-$ts" >/dev/null 2>&1 || true
    else
      warn "automatic backup failed; export manually from the n8n UI"
    fi
  else
    warn "no running container with 'n8n' in its name or image"
  fi
fi

say "Next: start Claude Code Remote Control with a 1 GB memory cap"
cat <<EOF
  tmux new -s claude
  cd $STACK
  systemd-run --user --scope -p MemoryMax=1G -p MemorySwapMax=0 claude remote-control
  # if --user scope fails:  sudo systemd-run --scope --uid=\$(id -u) --gid=\$(id -g) -p MemoryMax=1G -p MemorySwapMax=0 claude remote-control
  # detach from tmux and keep it running: Ctrl+B then D
EOF
