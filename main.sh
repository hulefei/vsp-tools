#!/usr/bin/env bash
# 总入口：一条命令完成 sing-box 的安装与日常运维。
# 用法: ./main.sh [命令]   不带参数时执行完整安装
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SB_DIR="$ROOT/sing-box"
IMAGE='ghcr.io/sagernet/sing-box:latest'

die() { printf '错误: %s\n' "$*" >&2; exit 1; }
info() { printf '==> %s\n' "$*"; }

usage() {
  cat <<'EOF'
用法: sudo ./main.sh [命令]

命令:
  install   完整安装（默认）：安装 Docker → 生成证书 → 渲染配置 → 校验 → 启动
  start     启动服务
  stop      停止服务
  restart   重启服务
  status    查看运行状态
  logs      跟随查看日志
  check     校验 sing-box 配置

重复执行是安全的：已安装的 Docker、已有证书和未变化的配置都会跳过。
前置条件: 已 git clone 本仓库，并通过 scp 将 secrets.env 放到 sing-box/ 目录。
EOF
}

need_root() { [[ "$(id -u)" -eq 0 ]] || die "请以 root 运行（sudo ./main.sh）"; }

compose() { (cd "$SB_DIR" && docker compose "$@"); }

secret_value() {
  local key="$1" value
  value="$(sed -n "s/^${key}=//p" "$SB_DIR/secrets.env" | head -n 1)"
  value="${value%\"}"; value="${value#\"}"
  value="${value%\'}"; value="${value#\'}"
  printf '%s' "$value"
}

require_secrets() {
  [[ -f "$SB_DIR/secrets.env" ]] \
    || die "缺少 $SB_DIR/secrets.env，请先通过 scp 上传（参考 sing-box/secrets.env.example）"
  [[ -f "$SB_DIR/config.template.json" ]] || die "缺少 sing-box/config.template.json"
}

cmd_install() {
  need_root
  require_secrets

  if command -v docker >/dev/null 2>&1; then
    info "Docker 已安装，跳过"
  else
    info "安装 Docker"
    bash "$ROOT/install-docker.hardened.sh"
  fi
  docker compose version >/dev/null 2>&1 || die "docker compose 不可用"

  if [[ -s "$SB_DIR/certs/fullchain.pem" && -s "$SB_DIR/certs/privkey.pem" ]]; then
    info "证书已存在，跳过"
  else
    local server_name
    server_name="$(secret_value SERVER_NAME)"
    [[ -n "$server_name" ]] || die "secrets.env 缺少 SERVER_NAME"
    info "生成自签证书: $server_name"
    bash "$SB_DIR/generate-cert.sh" "$server_name"
  fi

  info "渲染配置"
  bash "$SB_DIR/render.sh"

  info "校验配置"
  docker run --rm \
    -v "$SB_DIR/config.json:/etc/sing-box/config.json:ro" \
    -v "$SB_DIR/certs:/etc/sing-box/certs:ro" \
    "$IMAGE" check -c /etc/sing-box/config.json

  info "启动服务"
  compose up -d
  compose ps
}

cmd_check() {
  need_root
  require_secrets
  [[ -f "$SB_DIR/config.json" ]] || die "缺少 config.json，请先执行 install"
  docker run --rm \
    -v "$SB_DIR/config.json:/etc/sing-box/config.json:ro" \
    -v "$SB_DIR/certs:/etc/sing-box/certs:ro" \
    "$IMAGE" check -c /etc/sing-box/config.json
  echo "配置校验通过"
}

main() {
  case "${1:-install}" in
    install)  cmd_install ;;
    start)    need_root; compose up -d; compose ps ;;
    stop)     need_root; compose down ;;
    restart)  need_root; compose restart; compose ps ;;
    status)   compose ps ;;
    logs)     compose logs -f --tail=100 ;;
    check)    cmd_check ;;
    -h|--help|help) usage ;;
    *) usage >&2; die "未知命令: $1" ;;
  esac
}

main "$@"
