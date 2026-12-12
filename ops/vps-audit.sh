#!/usr/bin/env bash
# Read-only VPS audit. Changes nothing, prints no secrets (no env vars, no .env files).
# Usage on the VPS:  bash vps-audit.sh > audit.txt   then share audit.txt
set -u
section() { printf '\n===== %s =====\n' "$1"; }

section "OS / kernel";        (cat /etc/os-release 2>/dev/null | head -4; uname -r)
section "CPU";                nproc; (lscpu 2>/dev/null | grep -E 'Model name|^CPU\(s\)')
section "Memory";             free -h
section "Swap";               (swapon --show 2>/dev/null || echo "no swap info")
section "Disk";               df -h -x tmpfs -x devtmpfs -x overlay
section "Uptime / load";      uptime
section "Top 10 by RAM";      ps -eo pid,comm,%mem,rss --sort=-rss | head -11
section "Listening ports";    (ss -tlnp 2>/dev/null || netstat -tlnp 2>/dev/null) | awk '{print $1,$4,$NF}'
section "Firewall";           (ufw status 2>/dev/null || echo "ufw not present")

if command -v docker >/dev/null 2>&1; then
  section "Docker version";        docker version --format '{{.Server.Version}}' 2>/dev/null
  section "Containers";            docker ps -a --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
  section "Container RAM/CPU";     docker stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}\t{{.CPUPerc}}'
  section "Restart policies";      docker ps -aq | xargs -r docker inspect --format '{{.Name}} restart={{.HostConfig.RestartPolicy.Name}} memlimit={{.HostConfig.Memory}}'
  section "Volumes";               docker volume ls
  section "Docker disk usage";     docker system df
else
  section "Docker"; echo "docker not installed"
fi

section "Systemd services (running)"; systemctl list-units --type=service --state=running --no-pager 2>/dev/null | head -40
section "Node / Python";       (node -v 2>/dev/null || echo "no node"); (python3 --version 2>/dev/null || echo "no python3")
section "PM2 apps";            (pm2 ls 2>/dev/null || echo "pm2 not present")
section "Reverse proxy";       for p in nginx caddy traefik; do command -v $p >/dev/null && echo "$p installed"; done; true
section "Pending updates";     (apt list --upgradable 2>/dev/null | tail -n +2 | wc -l)
section "Cron (root)";         (crontab -l 2>/dev/null | grep -v '^#' || echo "none")
echo; echo "Audit complete."
