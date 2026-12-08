#!/usr/bin/env bash
# Docker 安装脚本（Debian / Ubuntu）
# 用法: sudo bash install-docker.sh
set -euo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
  echo "请以 root 用户运行（sudo bash $0）" >&2
  exit 1
fi

if [[ ! -r /etc/os-release ]]; then
  echo "无法读取 /etc/os-release" >&2
  exit 1
fi
# shellcheck source=/dev/null
. /etc/os-release

case "${ID:-}" in
  debian|ubuntu) ;;
  *) echo "仅支持 Debian / Ubuntu，当前系统: ${ID:-unknown}" >&2; exit 1 ;;
esac

if [[ -z "${VERSION_CODENAME:-}" ]]; then
  echo "无法判定发行版代号" >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive

echo "==> 安装依赖"
apt-get update -qq
apt-get install -y -qq ca-certificates curl gnupg

echo "==> 配置 Docker apt 源"
install -m 0755 -d /etc/apt/keyrings
curl -fsSL "https://download.docker.com/linux/${ID}/gpg" -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
arch="$(dpkg --print-architecture)"
printf 'deb [arch=%s signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/%s %s stable\n' \
  "$arch" "$ID" "$VERSION_CODENAME" > /etc/apt/sources.list.d/docker.list

echo "==> 安装 Docker"
apt-get update -qq
apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

echo "==> 启动并设置开机自启"
systemctl enable --now docker

echo "==> 验证"
docker version --format 'Server version: {{.Server.Version}}'
if docker run --rm hello-world >/dev/null 2>&1; then
  echo "hello-world 验证通过"
else
  echo "警告: hello-world 验证未通过（不影响安装结果）" >&2
fi

echo "Docker 安装完成"
