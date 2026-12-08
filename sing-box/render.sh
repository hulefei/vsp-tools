#!/usr/bin/env bash
# 用 scp 上传的 secrets.env 渲染 config.template.json，生成 config.json。
# secrets.env 按纯 KEY=VALUE 解析，不会作为 shell 脚本执行。
# 用法: ./render.sh
set -euo pipefail
umask 077
cd "$(dirname "$0")"

[[ -f secrets.env ]] || { echo "错误: 缺少 secrets.env（请通过 scp 上传）" >&2; exit 1; }

declare -A SECRETS=()
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line%$'\r'}"
  [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
  [[ "$line" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] \
    || { echo "错误: secrets.env 存在非法行: $line" >&2; exit 1; }
  key="${line%%=*}"
  val="${line#*=}"
  # 允许可选的单/双引号包裹
  if [[ ${#val} -ge 2 && ( "${val:0:1}" == '"' && "${val: -1}" == '"' || "${val:0:1}" == "'" && "${val: -1}" == "'" ) ]]; then
    val="${val:1:${#val}-2}"
  fi
  SECRETS["$key"]="$val"
done < secrets.env

required=(SERVER_NAME REALITY_SNI TUIC_UUID TUIC_PASSWORD VMESS_UUID HY2_PASSWORD HY2_OBFS_PASSWORD REALITY_PRIVATE_KEY)
for var in "${required[@]}"; do
  [[ -n "${SECRETS[$var]:-}" ]] || { echo "错误: secrets.env 缺少 $var" >&2; exit 1; }
done
SECRETS[REALITY_SHORT_ID]="${SECRETS[REALITY_SHORT_ID]:-}"

# 限制字符集，避免 sed 替换破坏 JSON 或注入内容
for var in "${required[@]}" REALITY_SHORT_ID; do
  [[ "${SECRETS[$var]}" =~ ^[A-Za-z0-9_.-]*$ ]] \
    || { echo "错误: $var 含非法字符（仅允许字母、数字、_ . -）" >&2; exit 1; }
done

uuid_re='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
[[ "${SECRETS[TUIC_UUID]}" =~ $uuid_re ]] || { echo "错误: TUIC_UUID 不是合法 UUID" >&2; exit 1; }
[[ "${SECRETS[VMESS_UUID]}" =~ $uuid_re ]] || { echo "错误: VMESS_UUID 不是合法 UUID" >&2; exit 1; }

# Reality 伪装站点不能与自身证书域名相同，否则握手目标会指向本机
[[ "${SECRETS[SERVER_NAME]}" != "${SECRETS[REALITY_SNI]}" ]] \
  || { echo "错误: SERVER_NAME 与 REALITY_SNI 不能相同（伪装站点不能指向自身）" >&2; exit 1; }

tmp_config="$(mktemp "$PWD/.config.json.XXXXXX")" || { echo "错误: 无法创建临时文件" >&2; exit 1; }
trap 'rm -f "$tmp_config"' EXIT

sed \
  -e "s|{{SERVER_NAME}}|${SECRETS[SERVER_NAME]}|g" \
  -e "s|{{REALITY_SNI}}|${SECRETS[REALITY_SNI]}|g" \
  -e "s|{{REALITY_PRIVATE_KEY}}|${SECRETS[REALITY_PRIVATE_KEY]}|g" \
  -e "s|{{REALITY_SHORT_ID}}|${SECRETS[REALITY_SHORT_ID]}|g" \
  -e "s|{{TUIC_UUID}}|${SECRETS[TUIC_UUID]}|g" \
  -e "s|{{TUIC_PASSWORD}}|${SECRETS[TUIC_PASSWORD]}|g" \
  -e "s|{{VMESS_UUID}}|${SECRETS[VMESS_UUID]}|g" \
  -e "s|{{HY2_PASSWORD}}|${SECRETS[HY2_PASSWORD]}|g" \
  -e "s|{{HY2_OBFS_PASSWORD}}|${SECRETS[HY2_OBFS_PASSWORD]}|g" \
  config.template.json > "$tmp_config"

if grep -q '{{' "$tmp_config"; then
  echo "错误: 存在未替换的占位符" >&2
  exit 1
fi

# 内容一致时不重写，避免重复执行导致容器无谓重建
if [[ -f config.json ]] && cmp -s "$tmp_config" config.json; then
  echo "config.json 未变化，跳过写入"
else
  mv -f "$tmp_config" config.json
  trap - EXIT
  echo "已生成 config.json（权限 $(stat -c %a config.json)）"
fi
