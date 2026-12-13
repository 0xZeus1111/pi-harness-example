#!/usr/bin/env bash
# harness verify-cache —— 验证全绿指纹缓存（.harness/verify-cache）的格式与读写**单一实现**。
# deliver 写、harness-stop 读都调本脚本——两侧各内联一份格式解析 = 两处漂移源（fingerprint.sh/tasklist.sh 同判例）。
#
# v2 格式（一行一键）：
#   fp=<工作区内容指纹 64hex>   ← scripts/fingerprint.sh 产出；唯一参与短路判定的要素
#   head=<写入时 HEAD sha>      ← 审计锚点：验证↔提交绑定，归档/对账用，不参与判定
#   at=<UTC ISO 时间戳>         ← 审计：何时全绿
# 旧格式（单行裸指纹，无键前缀）一律视为「无缓存」——存量全部作废、升级后强制全量重跑一次，
# 单一格式保持干净（用户裁决 2026-12-13），不做双格式兼容解析。
#
# 用法：
#   write [fp]   写三要素缓存；fp 省略时自算（scripts/fingerprint.sh）。
#                三要素任一缺失 → 拒写并报 CACHE-WRITE-DEGRADED（fail-visible，宁可不缓存也不写残缺）。
#   match <fp>   缓存 fp= 行与参数全等 → exit 0（可短路）；文件缺失/旧格式/无键/不等 → exit 1。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
CACHE=".harness/verify-cache"

case "${1:-}" in
  write)
    fp="${2:-}"
    [ -n "$fp" ] || fp=$(bash "$ROOT/scripts/fingerprint.sh" 2>/dev/null || true)
    # fp 形状校验（64hex）：外部传入调用方传错内容不落缓存
    case "$fp" in
      "" | *[!0-9a-f]*) fp="" ;;
    esac
    [ "${#fp}" -eq 64 ] || fp=""
    head_sha=$(git rev-parse HEAD 2>/dev/null || true)
    at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    if [ -z "$fp" ] || [ -z "$head_sha" ]; then
      echo "CACHE-WRITE-DEGRADED: 指纹或 HEAD 不可得，拒写缓存——下次老实全量验证（不影响本次交付结论）" >&2
      exit 1
    fi
    {
      printf 'fp=%s\n' "$fp"
      printf 'head=%s\n' "$head_sha"
      printf 'at=%s\n' "$at"
    } > "$CACHE"
    ;;
  match)
    fp="${2:-}"
    [ -n "$fp" ] || exit 1
    [ -f "$CACHE" ] || exit 1
    grep -q "^fp=${fp}\$" "$CACHE" 2>/dev/null || exit 1
    ;;
  *)
    echo "用法: verify-cache.sh write [fp] | match <fp>" >&2
    exit 2
    ;;
esac
