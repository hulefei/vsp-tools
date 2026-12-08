#!/usr/bin/env bash
# 为 TUIC / Hysteria2 生成自签证书；已有合法证书可跳过此脚本。
# 用法: ./generate-cert.sh your.domain.example
set -euo pipefail

domain="${1:-example.com}"
script_dir="$(cd "$(dirname "$0")" && pwd)"
cert_dir="$script_dir/certs"

command -v openssl >/dev/null || { echo "错误: 需要 openssl" >&2; exit 1; }

mkdir -p "$cert_dir"
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 825 \
  -keyout "$cert_dir/privkey.pem" \
  -out "$cert_dir/fullchain.pem" \
  -subj "/CN=${domain}" \
  -addext "subjectAltName=DNS:${domain}" >/dev/null 2>&1

chmod 600 "$cert_dir/privkey.pem"
chmod 644 "$cert_dir/fullchain.pem"

echo "已生成证书: $cert_dir/fullchain.pem 与 $cert_dir/privkey.pem"
echo "客户端 server_name / SNI 填写: ${domain}"
echo "自签证书需在客户端跳过证书校验或固定该证书。"
