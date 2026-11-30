#!/usr/bin/env bash
# 基于根目录 catalog.json 检索模板清单并保真导出最小模板包，供人工开发者与 AI Agent 零遗漏提取所需文件。
#
# @author Ateng
# @since 2026-11-30

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CATALOG_FILE="${REPO_ROOT}/catalog.json"

# shellcheck source=scripts/lib/common.sh
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/lib/common.sh"

ACTION=""
TARGET_ID=""
FILTER_STACK=""
FILTER_TARGET=""
FILTER_TIER=""
FILTER_MODE=""
OUTPUT_FORMAT="text"
OUT_DIR=""
FORCE_OVERWRITE="false"
EXPORT_LAYOUT="repo"

usage() {
  cat <<'EOF'
用法：
  export-template.sh --list [--stack <技术栈>] [--target <部署载体>] [--tier <交付等级>] [--mode source|artifact|none] [--format text|json]
  export-template.sh --scenarios [--format text|json]
  export-template.sh --show <模板ID|基础镜像ID> [--format text|json]
  export-template.sh --show --stack <技术栈> --target <部署载体> --tier <交付等级> [--mode source|artifact|none] [--format text|json]
  export-template.sh --export <模板ID|基础镜像ID> --out <目标目录> [--layout repo|project] [--force]
  export-template.sh --export --stack <技术栈> --target <部署载体> --tier <交付等级> [--mode source|artifact|none] --out <目标目录> [--layout repo|project] [--force]

说明：
  --list               检索基础运行镜像与模板组合清单（支持按维度过滤）
  --scenarios          列出按使用场景与约束分流的推荐组合
  --show               查看指定模板组合或基础运行镜像的最小模板包文件列表、默认坐标与迁移提示
  --export             导出最小模板包至目标目录（保留脚本可执行权限）并输出定制改造提示
  --out <目录>         导出目标目录（仅与 --export 配合使用）
  --layout repo|project 导出目录布局（默认：repo 保留仓库相对路径；project 平整化目录并自动收敛 Docker/Compose 构建路径，同时附带载体 README）
  --force              允许向已存在且非空的目录覆盖导出
  --format text|json   输出格式（默认：text；--export 仅输出终端文本摘要）
  -h, --help           显示帮助信息
EOF
}

parse_args() {
  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      -h|--help)
        usage
        exit 0
        ;;
      --list)
        ACTION="list"
        shift
        ;;
      --scenarios)
        ACTION="scenarios"
        shift
        ;;
      --show)
        ACTION="show"
        if [[ "$#" -ge 2 && "$2" != -* ]]; then
          TARGET_ID="$2"
          shift 2
        else
          shift
        fi
        ;;
      --export)
        ACTION="export"
        if [[ "$#" -ge 2 && "$2" != -* ]]; then
          TARGET_ID="$2"
          shift 2
        else
          shift
        fi
        ;;
      --stack)
        [[ "$#" -ge 2 && -n "$2" ]] || { log_error "--stack 缺少参数值"; exit 1; }
        FILTER_STACK="$2"
        shift 2
        ;;
      --target)
        [[ "$#" -ge 2 && -n "$2" ]] || { log_error "--target 缺少参数值"; exit 1; }
        FILTER_TARGET="$2"
        shift 2
        ;;
      --tier)
        [[ "$#" -ge 2 && -n "$2" ]] || { log_error "--tier 缺少参数值"; exit 1; }
        FILTER_TIER="$2"
        shift 2
        ;;
      --mode)
        [[ "$#" -ge 2 && -n "$2" ]] || { log_error "--mode 缺少参数值"; exit 1; }
        FILTER_MODE="$2"
        shift 2
        ;;
      --format)
        [[ "$#" -ge 2 && -n "$2" ]] || { log_error "--format 缺少参数值"; exit 1; }
        OUTPUT_FORMAT="$2"
        shift 2
        ;;
      --out)
        [[ "$#" -ge 2 && -n "$2" ]] || { log_error "--out 缺少参数值"; exit 1; }
        OUT_DIR="$2"
        shift 2
        ;;
      --layout)
        [[ "$#" -ge 2 && -n "$2" ]] || { log_error "--layout 缺少参数值"; exit 1; }
        EXPORT_LAYOUT="$2"
        shift 2
        ;;
      --force)
        FORCE_OVERWRITE="true"
        shift
        ;;
      *)
        log_error "未知参数：$1"
        usage >&2
        exit 1
        ;;
    esac
  done

  if [[ -z "${ACTION}" ]]; then
    ACTION="list"
  fi

  case "${OUTPUT_FORMAT}" in
    text|json) ;;
    *)
      log_error "不支持的输出格式：${OUTPUT_FORMAT}（仅允许 text 或 json）"
      exit 1
      ;;
  esac

  case "${EXPORT_LAYOUT}" in
    repo|project) ;;
    *)
      log_error "不支持的导出布局：${EXPORT_LAYOUT}（仅允许 repo 或 project）"
      exit 1
      ;;
  esac

  if [[ "${ACTION}" == "export" && -z "${OUT_DIR}" ]]; then
    log_error "--export 必须通过 --out <目标目录> 指定导出路径"
    exit 1
  fi
}

main() {
  parse_args "$@"

  if [[ ! -f "${CATALOG_FILE}" ]]; then
    log_error "未找到根目录结构化清单：${CATALOG_FILE}"
    exit 1
  fi

  local py_cmd=""
  if ! py_cmd="$(detect_python json)"; then
    log_error "未找到支持 json 标准库的 Python 3 解释器"
    exit 1
  fi

  REPO_ROOT="${REPO_ROOT}" \
  CATALOG_FILE="${CATALOG_FILE}" \
  ACTION="${ACTION}" \
  TARGET_ID="${TARGET_ID}" \
  FILTER_STACK="${FILTER_STACK}" \
  FILTER_TARGET="${FILTER_TARGET}" \
  FILTER_TIER="${FILTER_TIER}" \
  FILTER_MODE="${FILTER_MODE}" \
  OUTPUT_FORMAT="${OUTPUT_FORMAT}" \
  OUT_DIR="${OUT_DIR}" \
  FORCE_OVERWRITE="${FORCE_OVERWRITE}" \
  EXPORT_LAYOUT="${EXPORT_LAYOUT}" \
  "${py_cmd}" - <<'PYEOF'
import json
import os
import re
import shutil
import subprocess
import sys

repo_root = os.path.abspath(os.environ["REPO_ROOT"])
catalog_file = os.environ["CATALOG_FILE"]
action = os.environ["ACTION"]
target_id = os.environ.get("TARGET_ID", "").strip()
f_stack = os.environ.get("FILTER_STACK", "").strip()
f_target = os.environ.get("FILTER_TARGET", "").strip()
f_tier = os.environ.get("FILTER_TIER", "").strip()
f_mode = os.environ.get("FILTER_MODE", "").strip()
fmt = os.environ.get("OUTPUT_FORMAT", "text")
out_dir = os.environ.get("OUT_DIR", "").strip()
force_overwrite = os.environ.get("FORCE_OVERWRITE") == "true"
export_layout = os.environ.get("EXPORT_LAYOUT", "repo").strip()

def normalize_out_path(raw_path):
    if os.name != "nt" and re.match(r"^[A-Za-z]:", raw_path):
        if re.match(r"^[A-Za-z]:[/\\]", raw_path):
            wslpath_bin = shutil.which("wslpath")
            if wslpath_bin:
                conv = subprocess.run([wslpath_bin, "-u", raw_path], capture_output=True, text=True)
                if conv.returncode == 0 and conv.stdout.strip():
                    return os.path.abspath(conv.stdout.strip())
        print(f"[ERROR] 当前处于 POSIX 环境，请使用 POSIX 路径（如 /mnt/c/...）或带正斜杠盘符路径（如 C:/...）：{raw_path}", file=sys.stderr)
        sys.exit(1)
    return os.path.abspath(raw_path)

with open(catalog_file, "r", encoding="utf-8") as fh:
    catalog = json.load(fh)

base_images = catalog.get("baseImages", [])
templates = catalog.get("templates", [])
scenarios = catalog.get("scenarios", [])

def match_templates():
    res = []
    for item in templates:
        if f_stack and item.get("stack") != f_stack:
            continue
        if f_target and item.get("target") != f_target:
            continue
        if f_tier and item.get("tier") != f_tier:
            continue
        if f_mode and item.get("buildMode") != f_mode:
            continue
        res.append(item)
    return res

def match_bases():
    res = []
    for item in base_images:
        if f_stack and item.get("stack") != f_stack:
            continue
        if f_target or f_tier or f_mode:
            continue
        res.append(item)
    return res

def resolve_single_item():
    if target_id:
        for item in base_images:
            if item.get("id") == target_id:
                return ("base", item)
        for item in templates:
            if item.get("id") == target_id:
                return ("template", item)
        print(f"[ERROR] 未在 catalog.json 中找到目标 ID：{target_id}", file=sys.stderr)
        sys.exit(1)

    matched = match_templates()
    if len(matched) == 1:
        return ("template", matched[0])
    if len(matched) == 0:
        print("[ERROR] 未匹配到任何模板组合，请检查 --stack / --target / --tier / --mode 参数或运行 --list 查看可用清单。", file=sys.stderr)
        sys.exit(1)

    print("[ERROR] 匹配到多个模板组合，请补充 --mode（如 source 或 artifact）或直接传入精确 ID：", file=sys.stderr)
    for m in matched:
        print(f"  - {m['id']} ({m['title']})", file=sys.stderr)
    sys.exit(1)

if action == "list":
    matched_bases = match_bases()
    matched_tpls = match_templates()
    if fmt == "json":
        print(json.dumps({"baseImages": matched_bases, "templates": matched_tpls}, ensure_ascii=False, indent=2))
        sys.exit(0)

    if matched_bases:
        print("=== 基础运行镜像（baseImages） ===")
        for b in matched_bases:
            print(f"- {b['id']} [stack={b['stack']}] : {b['summary']}")
            print(f"  GHCR: {b['ghcrImage']} | ACR: {b['acrImage']}")
        print("")

    print(f"=== 模板组合清单（共 {len(matched_tpls)} 项） ===")
    for t in matched_tpls:
        print(f"- {t['id']} | {t['title']}")
        print(f"  入口: {t['entryFile']} | 说明: {t['summary']}")
    sys.exit(0)

if action == "scenarios":
    if fmt == "json":
        print(json.dumps({"scenarios": scenarios}, ensure_ascii=False, indent=2))
        sys.exit(0)
    print("=== 按场景快速选型指南 ===")
    for sc in scenarios:
        print(f"- [{sc['id']}] {sc['title']}")
        print(f"  适用条件: {sc['matchCondition']}")
        print(f"  推荐组合: {', '.join(sc['recommendedIds'])}")
    sys.exit(0)

kind, item = resolve_single_item()

if action == "show":
    if fmt == "json":
        print(json.dumps({"kind": kind, "item": item}, ensure_ascii=False, indent=2))
        sys.exit(0)

    print(f"ID        : {item['id']}")
    if kind == "base":
        print(f"类型      : 基础运行镜像 (stack={item['stack']})")
        print(f"说明      : {item['summary']}")
        print(f"GHCR 坐标 : {item['ghcrImage']}")
        print(f"ACR 坐标  : {item['acrImage']}")
    else:
        print(f"标题      : {item['title']}")
        print(f"维度      : stack={item['stack']} | target={item['target']} | tier={item['tier']} | mode={item['buildMode']}")
        print(f"说明      : {item['summary']}")
        if item.get("defaults"):
            print(f"默认参数  : {json.dumps(item['defaults'], ensure_ascii=False)}")
    print(f"入口文件  : {item['entryFile']}")
    print(f"载体文档  : {item['readme']}")
    print("最小模板包文件列表：")
    for rel in item["files"]:
        print(f"  - {rel}")
    if item.get("migrationNotes"):
        print("迁移改造提示：")
        for note in item["migrationNotes"]:
            print(f"  * {note}")
    sys.exit(0)

def rewrite_project_file_content(dest_rel, raw_text):
    name = os.path.basename(dest_rel)
    text = raw_text
    if name == ".dockerignore":
        kept_lines = [
            line
            for line in text.splitlines()
            if not re.match(r"^deploy/(?:compose|systemd|shell|kubernetes)\s*$", line)
        ]
        return "\n".join(kept_lines) + "\n"
    if name in ("Dockerfile", "Dockerfile.artifact"):
        text = re.sub(r"deploy/docker/(?:quickstart|production|hardened)/", "", text)
        text = re.sub(r"(?<![/\w])app/pom\.xml\b", "pom.xml", text)
        text = re.sub(r"(?<![/\w])app/src\b", "src", text)
        text = re.sub(r"(?<![/\w])app/package\.json\b", "package.json", text)
        text = re.sub(r"(?<![/\w])app/pnpm-lock\.yaml\b", "pnpm-lock.yaml", text)
        text = re.sub(r"(?<![/\w])app/pnpm-workspace\.yaml\b", "pnpm-workspace.yaml", text)
        text = re.sub(r"COPY\s+app/\s+\./", "COPY . ./", text)
        text = re.sub(r"(?<![/\w])app/target/app\.jar\b", "target/app.jar", text)
        text = re.sub(r"(?<![/\w])app/dist\b", "dist", text)
        return text
    if name == "compose.yaml":
        text = re.sub(r"(context:\s*)\.\./\.\./\.\.", r"\g<1>.", text)
        text = re.sub(r"deploy/docker/(?:quickstart|production|hardened)/", "", text)
        text = re.sub(r"(?<![/\w])app/target/app\.jar\b", "target/app.jar", text)
        text = re.sub(r"(?<![/\w])app/dist\b", "dist", text)
        return text
    return text

def build_export_plan(kind, item, layout):
    files = list(item["files"])
    if layout == "repo":
        return [(rel, rel, False) for rel in files], item["entryFile"]

    plan = []
    if kind == "base":
        prefix = f"base-images/{item['id']}/"
        for rel in files:
            dest_rel = rel[len(prefix):] if rel.startswith(prefix) else os.path.basename(rel)
            plan.append((rel, dest_rel, False))
        entry_out = item["entryFile"][len(prefix):] if item["entryFile"].startswith(prefix) else item["entryFile"]
        return plan, entry_out

    stack = item["stack"]
    target = item["target"]
    tier = item["tier"]
    root_ignore = f"templates/{stack}/.dockerignore"
    tier_ignore = f"templates/{stack}/deploy/docker/{tier}/.dockerignore"
    has_root_ignore = root_ignore in files

    if target in ("docker", "compose"):
        for rel in files:
            if rel == root_ignore:
                plan.append((rel, ".dockerignore", True))
                continue
            if rel == tier_ignore:
                if has_root_ignore:
                    continue
                plan.append((rel, ".dockerignore", True))
                continue
            dest_rel = os.path.basename(rel)
            should_rewrite = dest_rel in ("Dockerfile", "Dockerfile.artifact", "compose.yaml", ".dockerignore")
            plan.append((rel, dest_rel, should_rewrite))
        if item.get("readme") and item["readme"] not in files:
            plan.append((item["readme"], "DEPLOY-README.md", False))
        entry_out = os.path.basename(item["entryFile"])
        return plan, entry_out

    deploy_prefix = f"templates/{stack}/deploy/"
    for rel in files:
        dest_rel = rel[len(deploy_prefix):] if rel.startswith(deploy_prefix) else rel
        plan.append((rel, dest_rel, False))
    if item.get("readme") and item["readme"] not in files:
        readme_dest = item["readme"][len(deploy_prefix):] if item["readme"].startswith(deploy_prefix) else os.path.basename(item["readme"])
        plan.append((item["readme"], readme_dest, False))
    entry_out = item["entryFile"][len(deploy_prefix):] if item["entryFile"].startswith(deploy_prefix) else item["entryFile"]
    return plan, entry_out

if action == "export":
    abs_out = normalize_out_path(out_dir)
    if os.path.exists(abs_out):
        if not os.path.isdir(abs_out):
            print(f"[ERROR] 导出目标路径不是目录：{abs_out}", file=sys.stderr)
            sys.exit(1)
        if os.listdir(abs_out) and not force_overwrite:
            print(f"[ERROR] 目标目录非空，拒绝覆盖（如需覆盖请附加 --force）：{abs_out}", file=sys.stderr)
            sys.exit(1)
    else:
        os.makedirs(abs_out, exist_ok=True)

    export_plan, entry_out = build_export_plan(kind, item, export_layout)
    seen_dests = {}
    for src_rel, dest_rel, _ in export_plan:
        if dest_rel in seen_dests:
            print(f"[ERROR] 导出布局存在目标路径冲突：{dest_rel}（来自 {seen_dests[dest_rel]} 与 {src_rel}）", file=sys.stderr)
            sys.exit(1)
        seen_dests[dest_rel] = src_rel

    copied = []
    for src_rel, dest_rel, should_rewrite in export_plan:
        src = os.path.join(repo_root, src_rel)
        if not os.path.isfile(src):
            print(f"[ERROR] 清单声明的源文件不存在：{src_rel}", file=sys.stderr)
            sys.exit(1)
        dst = os.path.join(abs_out, dest_rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if should_rewrite:
            with open(src, "r", encoding="utf-8") as rf:
                raw_text = rf.read()
            rewritten = rewrite_project_file_content(dest_rel, raw_text)
            with open(dst, "w", encoding="utf-8", newline="\n") as wf:
                wf.write(rewritten)
            shutil.copystat(src, dst)
        else:
            shutil.copy2(src, dst)
        if dest_rel.endswith(".sh") and "scripts/lib/" not in src_rel:
            try:
                cur_mode = os.stat(dst).st_mode
                os.chmod(dst, cur_mode | 0o755)
            except OSError:
                pass
        copied.append(dest_rel)

    print(f"[PASS] 已导出最小模板包 [{item['id']}]（layout={export_layout}）至：{abs_out}")
    print(f"共导出 {len(copied)} 个文件（已排除参考应用源码）：")
    for rel in copied:
        print(f"  - {rel}")
    print(f"主入口文件：{entry_out}")
    if export_layout == "project" and kind == "template" and item["target"] in ("docker", "compose"):
        print("载体说明文档：已附带输出至 DEPLOY-README.md（已自动收敛 Dockerfile/compose 相对路径，可直接放置于独立项目根目录构建）")
    elif export_layout == "project":
        print(f"载体说明文档：已附带输出至 {entry_out.split('/')[0]}/README.md" if kind == "template" else "载体说明文档：已附带输出至 README.md")
    else:
        print(f"完整载体说明：请参阅仓库内 {item['readme']}")
    if item.get("migrationNotes"):
        print("下一步迁移改造提示：")
        for note in item["migrationNotes"]:
            print(f"  * {note}")
PYEOF
}

main "$@"
