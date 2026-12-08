#!/usr/bin/env bash
# Docker 安装脚本（Debian / Ubuntu）—— 加固版
# 用法: sudo bash install-docker.hardened.sh
#
# 可选版本锁定（留空则安装仓库最新版）：
#   sudo DOCKER_CE_VERSION='5:29.10.0-1~debian.12~bookworm' bash install-docker.hardened.sh
#   其余可选项：DOCKER_CLI_VERSION / CONTAINERD_IO_VERSION /
#               DOCKER_BUILDX_VERSION / DOCKER_COMPOSE_VERSION
set -euo pipefail
umask 077

# Docker 官方 CE apt 签名公钥指纹（已与官方文档之外的多个独立来源交叉核对）
readonly DOCKER_KEY_FPR='9DC858229FC7DD38854AE2D88D81803C0EBFCD88'
readonly KEYRING='/etc/apt/keyrings/docker.asc'
readonly SOURCE_FILE='/etc/apt/sources.list.d/docker.sources'

die() { printf '错误: %s\n' "$*" >&2; exit 1; }

# 1) 拒绝组/其他用户可写的脚本文件，避免 sudo 执行前被篡改
if [[ -f "$0" ]]; then
  fstype="$(stat -f -c '%T' "$0" 2>/dev/null || true)"
  case "$fstype" in
    v9fs|9p|drvfs|fuseblk)
      printf '警告: %s 位于 Windows/WSL 挂载点，Unix 权限位不可靠；拷贝到 Linux 文件系统后再执行本脚本。\n' "$0" >&2
      ;;
    *)
      mode="$(stat -c '%a' "$0")" || die "无法读取脚本权限"
      [[ "$mode" =~ ^[0-7]+$ ]] || die "无法识别脚本权限: $mode"
      if (( (8#$mode & 8#022) != 0 )); then
        die "脚本权限 $mode 允许组/其他用户写入；请先执行: chmod 750 $0"
      fi
      ;;
  esac
fi

[[ "$(id -u)" -eq 0 ]] || die "请以 root 用户运行（sudo bash $0）"
for cmd in dpkg apt-get systemctl stat mktemp awk sed install; do
  command -v "$cmd" >/dev/null || die "缺少命令: $cmd"
done
[[ -r /etc/os-release ]] || die "无法读取 /etc/os-release"

# 2) 解析 os-release 为纯数据，不 source（避免执行其中的 shell 代码）
os_value() {
  local value
  value="$(sed -n "s/^$1=//p" /etc/os-release | head -n 1)"
  value="${value%\"}"; value="${value#\"}"
  value="${value%\'}"; value="${value#\'}"
  printf '%s' "$value"
}

DISTRO="$(os_value ID)"
SUITE="$(os_value UBUNTU_CODENAME)"
[[ -n "$SUITE" ]] || SUITE="$(os_value VERSION_CODENAME)"
ARCH="$(dpkg --print-architecture)"

case "$DISTRO" in
  debian|ubuntu) ;;
  *) die "仅支持 Debian / Ubuntu，当前系统: ${DISTRO:-unknown}" ;;
esac
[[ "$SUITE" =~ ^[A-Za-z0-9._-]+$ ]] || die "发行版代号异常: $SUITE"
[[ "$ARCH" =~ ^[a-z0-9_-]+$ ]] || die "系统架构异常: $ARCH"

export DEBIAN_FRONTEND=noninteractive

echo "==> 安装依赖"
apt-get update
apt-get install -y ca-certificates curl gnupg

# 3) 下载到临时文件，校验指纹通过后再原子安装到 keyring
tmpdir="$(mktemp -d)" || die "无法创建临时目录"
trap 'rm -rf "$tmpdir"' EXIT

echo "==> 下载并校验 Docker 官方 GPG 公钥"
curl --fail --show-error --location --retry 3 --connect-timeout 10 --max-time 60 \
  -o "$tmpdir/docker.asc" "https://download.docker.com/linux/${DISTRO}/gpg"

actual_fpr="$(gpg --batch --show-keys --with-colons "$tmpdir/docker.asc" 2>/dev/null \
  | awk -F: '$1 == "fpr" { print $10; exit }')"
[[ "$actual_fpr" == "$DOCKER_KEY_FPR" ]] \
  || die "公钥指纹不匹配: ${actual_fpr:-未解析到}（期望 $DOCKER_KEY_FPR），已终止"

install -o root -g root -m 0755 -d /etc/apt/keyrings
install -o root -g root -m 0644 "$tmpdir/docker.asc" "$KEYRING"

# 4) 写入 deb822 格式的软件源（Signed-By 限定信任范围），并清理旧式单行源
cat > "$tmpdir/docker.sources" <<EOF
Types: deb
URIs: https://download.docker.com/linux/${DISTRO}
Suites: ${SUITE}
Components: stable
Architectures: ${ARCH}
Signed-By: ${KEYRING}
EOF
install -o root -g root -m 0644 "$tmpdir/docker.sources" "$SOURCE_FILE"
rm -f /etc/apt/sources.list.d/docker.list

# 5) 可选版本锁定：未设置的环境变量保持为空，即安装仓库最新版
pkg_spec() {
  if [[ -n "${2:-}" ]]; then printf '%s=%s\n' "$1" "$2"; else printf '%s\n' "$1"; fi
}
packages=(
  "$(pkg_spec docker-ce "${DOCKER_CE_VERSION:-}")"
  "$(pkg_spec docker-ce-cli "${DOCKER_CLI_VERSION:-}")"
  "$(pkg_spec containerd.io "${CONTAINERD_IO_VERSION:-}")"
  "$(pkg_spec docker-buildx-plugin "${DOCKER_BUILDX_VERSION:-}")"
  "$(pkg_spec docker-compose-plugin "${DOCKER_COMPOSE_VERSION:-}")"
)

echo "==> 安装 Docker"
apt-get update
apt-get install -y "${packages[@]}"

echo "==> 启动并设置开机自启"
systemctl enable --now docker

echo "==> 验证（不拉取、不运行任何外部镜像）"
docker version --format 'Server version: {{.Server.Version}}'
docker info >/dev/null

echo "Docker 安装完成"
