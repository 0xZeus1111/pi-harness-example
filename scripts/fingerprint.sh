#!/usr/bin/env bash
# harness fingerprint —— 工作区内容指纹的**单一实现**（deliver.sh 写缓存、harness-stop.ts 读缓存都调本脚本；
# 两侧各写一份算法靠人肉纪律维持一致 = 漂移源，2026-11-30 评审 P1/code-judo 修订）
#
#   fp = sha256( domain1: HEAD sha ⊕ git diff HEAD   ← HEAD 进域：提交新内容后干净树指纹也变（F1，2026-12-02 裁决 B）
#                ⊕ 域分隔符
#                ⊕ domain2: 每个 untracked 文件（LC_ALL=C 排序）name\0len\0content )
#
# 为什么含 name+len：只拼内容会让**空文件/改名/增删**零贡献（字节流不变）——而 required-files.txt
# 的 TDD 闸门恰恰依赖文件存在性，存在性变化必须使指纹失效（评审 P1-1）。
# 排除 .harness/verify-cache* 自身（含逐项缓存 verify-cache.checks 与工作区指纹 verify-cache）：
#   否则缓存文件进入扫描域 → 指纹自指永不稳定。
# 缓存前提（评审 P2-2）：verify 只依赖 git 可见（tracked diff + untracked 内容）文件；若某闸门读
#   gitignored 产物（dist/、生成物），该项目应在 harness-stop 侧禁用缓存或让闸门先重新生成。
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

git rev-parse --git-dir >/dev/null 2>&1 || exit 1  # 非 git 仓库 → 无指纹（调用方按"不走缓存"处理）

{
  git rev-parse HEAD 2>/dev/null
  git diff HEAD 2>/dev/null
  printf 'FINGERPRINT-DOMAIN-SEP\0'
  git ls-files --others --exclude-standard 2>/dev/null | grep -v '^\.harness/verify-cache' | LC_ALL=C sort \
    | while IFS= read -r f; do
        len=$(wc -c <"$f" 2>/dev/null | tr -d ' '); len=${len:-0}
        printf '%s\0%s\0' "$f" "$len"
        [ -f "$f" ] && cat "$f" 2>/dev/null
      done
} | { shasum -a 256 2>/dev/null || sha256sum 2>/dev/null; } | cut -d' ' -f1
