#!/usr/bin/env bash
# 执行仓库级工程基线检查，覆盖 Linux 行尾、脚本权限、文档链接、凭据安全与禁用术语。
#
# @author Ateng
# @since 2026-11-27

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_ROOT="${DEFAULT_ROOT}"

# shellcheck source=scripts/lib/common.sh
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/lib/common.sh"

usage() {
  cat <<'EOF'
用法：verify-repo.sh [--root <仓库根目录>]

检查项：
  1. 面向 Linux 与文本受控文件无 CRLF（\r）行尾
  2. 全仓可执行 *.sh 脚本具备 100755 权限（scripts/lib/*.sh 函数库允许 100644）
  3. Markdown 文档无 file:///、本地盘符/家目录绝对路径且站内相对链接真实存在
  4. 全仓文本文件无明显明文凭据或私钥
  5. 全仓文本文件不含 CONTEXT.md 定义的 _Avoid_ 禁用词
  6. 根目录 catalog.json 合法、声明文件全部存在且完整覆盖全部基础运行镜像与模板部署等级
EOF
}

FAILURES=0
TEXT_LIST_FILE=""
MD_LIST_FILE=""

cleanup() {
  rm -f "${TEXT_LIST_FILE:-}" "${MD_LIST_FILE:-}"
}
trap cleanup EXIT

log_fail() {
  printf '[FAIL] %s\n' "$*" >&2
  FAILURES=$((FAILURES + 1))
}

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --root)
      if [[ "$#" -lt 2 || -z "$2" ]]; then
        printf '[ERROR] --root 缺少目录参数\n' >&2
        exit 1
      fi
      REPO_ROOT="$(cd "$2" && pwd)"
      shift 2
      ;;
    *)
      printf '[ERROR] 未知参数：%s\n' "$1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

is_windows_env() {
  case "$(uname -s 2>/dev/null || printf 'unknown')" in
    MINGW*|MSYS*|CYGWIN*) return 0 ;;
    *) return 1 ;;
  esac
}

collect_repo_files() {
  if git -C "${REPO_ROOT}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    {
      git -C "${REPO_ROOT}" ls-files
      git -C "${REPO_ROOT}" ls-files --others --exclude-standard
    } | awk 'NF && !seen[$0]++' | sort
  else
    (
      cd "${REPO_ROOT}"
      find . \
        \( -path './.git' -o -path './target' -o -path '*/target' -o -path '*/node_modules' -o -path '*/dist' \) -prune \
        -o -type f -print | sed 's|^\./||' | sort
    )
  fi
}

is_linux_or_text_file() {
  local rel="$1"
  local base="${rel##*/}"
  case "${base}" in
    Dockerfile|Dockerfile.*|.dockerignore|.gitattributes|.editorconfig|.gitignore|.env.example|*.env.example|LICENSE)
      return 0
      ;;
  esac
  case "${rel}" in
    *.sh|*.bash|*.service|*.timer|*.socket|*.conf|*.dockerfile|*.yml|*.yaml|*.properties|*.xml|*.json|*.md|*.java|*.ts|*.mts|*.js|*.mjs|*.vue|*.html|*.css)
      return 0
      ;;
  esac
  return 1
}

check_crlf() {
  local list_file="$1"
  local hits=""
  local hit=""
  local bad=0

  if [[ ! -s "${list_file}" ]]; then
    log_info "无受控文本文件，跳过 CRLF 检查"
    return 0
  fi

  # awk 中的 $0 为 awk 字段变量，刻意使用单引号避免 Shell 展开
  # shellcheck disable=SC2016
  hits="$(
    tr '\n' '\0' < "${list_file}" | xargs -0 awk '
      index($0, "\r") > 0 {
        if (!bad_file[FILENAME]++) {
          print FILENAME
        }
      }
    ' || true
  )"

  while IFS= read -r hit; do
    [[ -n "${hit}" ]] || continue
    log_fail "检测到 CRLF（\\r）行尾：${hit#"${REPO_ROOT}/"}"
    bad=$((bad + 1))
  done <<< "${hits}"

  if [[ "${bad}" -eq 0 ]]; then
    log_pass "CRLF 行尾检查通过（全部受控文本与 Linux 文件均为 LF）"
  fi
}

check_sh_executable() {
  local files=("$@")
  local rel=""
  local abs=""
  local is_win=0
  local sh_count=0
  local bad=0
  local line=""
  local mode=""
  local tracked_path=""
  local tracked_modes=""

  if is_windows_env; then
    is_win=1
  fi

  if git -C "${REPO_ROOT}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    tracked_modes="$(git -C "${REPO_ROOT}" ls-files --stage -- '*.sh' || true)"
  fi

  while IFS= read -r line; do
    [[ -n "${line}" ]] || continue
    mode="${line%% *}"
    tracked_path="${line#*$'\t'}"
    [[ -f "${REPO_ROOT}/${tracked_path}" ]] || continue
    if [[ "${tracked_path}" == scripts/lib/*.sh ]]; then
      if [[ "${mode}" != "100644" && "${mode}" != "100755" ]]; then
        log_fail "Git 索引中函数库脚本权限异常（当前 ${mode}）：${tracked_path}"
        bad=$((bad + 1))
      fi
      continue
    fi
    if [[ "${mode}" != "100755" ]]; then
      log_fail "Git 索引中脚本权限非 100755（当前 ${mode}）：${tracked_path}"
      bad=$((bad + 1))
    fi
  done <<< "${tracked_modes}"

  for rel in "${files[@]}"; do
    [[ "${rel}" == *.sh ]] || continue
    abs="${REPO_ROOT}/${rel}"
    [[ -f "${abs}" ]] || continue
    sh_count=$((sh_count + 1))

    if [[ "${rel}" == scripts/lib/*.sh ]]; then
      continue
    fi
    if [[ "${is_win}" -eq 0 && ! -x "${abs}" ]]; then
      log_fail "文件系统缺少可执行权限位：${rel}"
      bad=$((bad + 1))
    fi
  done

  if [[ "${sh_count}" -eq 0 ]]; then
    log_info "未发现 *.sh 脚本，跳过权限检查"
  elif [[ "${bad}" -eq 0 ]]; then
    log_pass "脚本可执行权限检查通过（共 ${sh_count} 个 *.sh 文件）"
  fi
}

check_markdown_paths_and_links() {
  local md_list_file="$1"
  local md_count=0
  local bad=0
  local py_cmd=""
  local hits=""
  local hit=""

  md_count="$(wc -l < "${md_list_file}" | tr -d '[:space:]')"
  if [[ "${md_count}" -eq 0 ]]; then
    log_info "未发现 Markdown 文档，跳过文档路径与链接检查"
    return 0
  fi

  hits="$(tr '\n' '\0' < "${md_list_file}" | xargs -0 grep -nF -e 'file:///' || true)"
  if [[ -n "${hits}" ]]; then
    while IFS= read -r hit; do
      [[ -n "${hit}" ]] && log_fail "文档包含禁止的 file:/// 协议路径：${hit#"${REPO_ROOT}/"}"
    done <<< "${hits}"
    bad=$((bad + 1))
  fi

  hits="$(tr '\n' '\0' < "${md_list_file}" | xargs -0 grep -nE -e '(^|[^A-Za-z0-9_/:])[A-Za-z]:[/\\]' || true)"
  if [[ -n "${hits}" ]]; then
    while IFS= read -r hit; do
      [[ -n "${hit}" ]] && log_fail "文档包含禁止的本地盘符绝对路径：${hit#"${REPO_ROOT}/"}"
    done <<< "${hits}"
    bad=$((bad + 1))
  fi

  hits="$(tr '\n' '\0' < "${md_list_file}" | xargs -0 grep -nE -e '(^|[^A-Za-z0-9_])(/Users/|/home/[A-Za-z0-9._-]+/)' || true)"
  if [[ -n "${hits}" ]]; then
    while IFS= read -r hit; do
      [[ -n "${hit}" ]] && log_fail "文档包含禁止的本地用户家目录绝对路径：${hit#"${REPO_ROOT}/"}"
    done <<< "${hits}"
    bad=$((bad + 1))
  fi

  if py_cmd="$(detect_python sys)"; then
    local link_output=""
    if ! link_output="$(
      REPO_ROOT="${REPO_ROOT}" MD_LIST_FILE="${md_list_file}" "${py_cmd}" - <<'PYEOF' 2>&1
import os
import re
import sys

root = os.path.abspath(os.environ["REPO_ROOT"])
list_file = os.environ["MD_LIST_FILE"]
link_re = re.compile(r"\[[^\]]+\]\(([^)]+)\)")
broken = []

with open(list_file, "r", encoding="utf-8") as lf:
    md_paths = [line.rstrip("\n") for line in lf if line.strip()]

for abs_path in md_paths:
    if not os.path.isfile(abs_path):
        continue
    rel = os.path.relpath(abs_path, root)
    base_dir = os.path.dirname(abs_path)
    in_code = False
    with open(abs_path, "r", encoding="utf-8", errors="replace") as fh:
        for line_no, line in enumerate(fh, 1):
            stripped = line.strip()
            if stripped.startswith("```"):
                in_code = not in_code
                continue
            if in_code:
                continue
            for match in link_re.finditer(line):
                target = match.group(1).strip()
                if target.startswith(("http://", "https://", "mailto:", "#")):
                    continue
                target_rel = target.split("#", 1)[0].strip()
                if not target_rel:
                    continue
                resolved = os.path.abspath(os.path.join(base_dir, target_rel))
                if not os.path.exists(resolved):
                    broken.append(f"{rel}:{line_no} -> {target}")

if broken:
    for item in broken:
        print(item)
    sys.exit(1)
PYEOF
    )"; then
      if [[ -z "${link_output}" ]]; then
        log_fail "Markdown 站内相对链接校验脚本异常退出"
      else
        while IFS= read -r item; do
          [[ -n "${item}" ]] && log_fail "Markdown 站内相对链接不存在：${item}"
        done <<< "${link_output}"
      fi
      bad=$((bad + 1))
    fi
  fi

  if [[ "${bad}" -eq 0 ]]; then
    log_pass "Markdown 路径安全与相对链接检查通过（共 ${md_count} 篇文档）"
  fi
}

check_secrets() {
  local list_file="$1"
  local hits=""
  local hit=""
  local bad=0

  if [[ ! -s "${list_file}" ]]; then
    return 0
  fi

  if ! hits="$(scan_secrets_in_list_file "${list_file}")"; then
    while IFS= read -r hit; do
      [[ -n "${hit}" ]] && log_fail "疑似包含明文私钥或第三方令牌：${hit//"${REPO_ROOT}/"/}"
    done <<< "${hits}"
    bad=1
  fi

  if [[ "${bad}" -eq 0 ]]; then
    log_pass "明文凭据与私钥扫描通过"
  fi
}

check_avoid_terms() {
  local list_file="$1"
  local avoid_regex=""
  local hits=""
  local hit=""
  local bad=0

  if [[ ! -s "${list_file}" ]]; then
    return 0
  fi

  # 使用拼接方式组装与 CONTEXT.md 同步的禁用词正则，防止当前脚本文件命中自检
  avoid_regex="("
  avoid_regex+="Demo ""项目|"
  avoid_regex+="Demo""项目|"
  avoid_regex+="业""务代码|"
  avoid_regex+="脚""手架|"
  avoid_regex+="运""行环境|"
  avoid_regex+="部""署环境|"
  avoid_regex+="工""业级|"
  avoid_regex+="重""装级|"
  avoid_regex+="高""配版|"
  avoid_regex+="快速""使用级|"
  avoid_regex+="Demo""级|"
  avoid_regex+="Demo ""级|"
  avoid_regex+="简""易版|"
  avoid_regex+="正""式级|"
  avoid_regex+="线""上版|"
  avoid_regex+="全家桶""编排|"
  avoid_regex+="全栈""一体包|"
  avoid_regex+="裸机""脚本|"
  avoid_regex+="手工 ""nohup|"
  avoid_regex+="通用""大镜像|"
  avoid_regex+="应用""母包|"
  avoid_regex+="容器内""编译包|"
  avoid_regex+="重型""多阶段构建|"
  avoid_regex+="裸打""镜像|"
  avoid_regex+="拷贝""打包|"
  avoid_regex+="二次""打包|"
  avoid_regex+="前端 ""systemd 服务|"
  avoid_regex+="分环境""打包|"
  avoid_regex+="一环境""一镜像|"
  avoid_regex+="Overlay ""继承层|"
  avoid_regex+="差量补丁""模板|"
  avoid_regex+="自""动部署|"
  avoid_regex+="日""常 CI|"
  avoid_regex+="镜像""压缩包|"
  avoid_regex+="临时""构建物|"
  avoid_regex+="多头""源|"
  avoid_regex+="双""主库|"
  avoid_regex+="备用""私服|"
  avoid_regex+="分叉""镜像|"
  avoid_regex+="散装""模板|"
  avoid_regex+="半成品""拷贝"
  avoid_regex+=")"

  hits="$(
    tr '\n' '\0' < "${list_file}" | xargs -0 grep -HnE "${avoid_regex}" | grep -v '_Avoid_' || true
  )"

  if [[ -n "${hits}" ]]; then
    while IFS= read -r hit; do
      [[ -n "${hit}" ]] || continue
      log_fail "命中 _Avoid_ 禁用词：${hit#"${REPO_ROOT}/"}"
      bad=$((bad + 1))
    done <<< "${hits}"
  fi

  if [[ "${bad}" -eq 0 ]]; then
    log_pass "领域术语禁用词扫描通过"
  fi
}

check_catalog_integrity() {
  local catalog_path="${REPO_ROOT}/catalog.json"
  local py_cmd=""
  local out=""

  if [[ ! -f "${catalog_path}" ]]; then
    log_fail "缺少根目录结构化清单：catalog.json"
    return 0
  fi

  if ! py_cmd="$(detect_python json)"; then
    log_fail "缺少 Python json 支持，无法校验 catalog.json"
    return 0
  fi

  if ! out="$(
    REPO_ROOT="${REPO_ROOT}" CATALOG_PATH="${catalog_path}" "${py_cmd}" - <<'PYEOF' 2>&1
import json
import os
import sys

root = os.path.abspath(os.environ["REPO_ROOT"])
catalog_path = os.environ["CATALOG_PATH"]
errors = []

try:
    with open(catalog_path, "r", encoding="utf-8") as fh:
        data = json.load(fh)
except Exception as exc:
    print(f"catalog.json JSON 解析失败: {exc}")
    sys.exit(1)

for key in ("schemaVersion", "baseImages", "stacks", "templates", "scenarios"):
    if key not in data:
        errors.append(f"catalog.json 缺少顶层字段: {key}")

if errors:
    print("\n".join(errors))
    sys.exit(1)

all_ids = set()

# 1. 校验 baseImages 及覆盖 base-images/*
base_ids = set()
base_dirs_covered = set()
for b in data["baseImages"]:
    bid = b.get("id", "")
    if not bid or bid in all_ids:
        errors.append(f"baseImages ID 缺失或重复: {bid}")
    all_ids.add(bid)
    base_ids.add(bid)
    base_dirs_covered.add(bid)
    for field in ("readme", "entryFile"):
        rel = b.get(field, "")
        if not rel or not os.path.isfile(os.path.join(root, rel)):
            errors.append(f"baseImages[{bid}].{field} 文件不存在: {rel}")
    files = b.get("files", [])
    if not files:
        errors.append(f"baseImages[{bid}].files 为空")
    for rel in files:
        if not os.path.isfile(os.path.join(root, rel)):
            errors.append(f"baseImages[{bid}] 声明文件不存在: {rel}")
    bdir = os.path.join(root, "base-images", bid)
    if os.path.isdir(bdir):
        for fname in os.listdir(bdir):
            fpath = os.path.join(bdir, fname)
            if os.path.isfile(fpath):
                rel = f"base-images/{bid}/{fname}"
                if rel not in files:
                    errors.append(f"baseImages[{bid}] 未收录目录内文件: {rel}")

base_root = os.path.join(root, "base-images")
if os.path.isdir(base_root):
    for dname in sorted(os.listdir(base_root)):
        if os.path.isfile(os.path.join(base_root, dname, "Dockerfile")) and dname not in base_dirs_covered:
            errors.append(f"base-images/{dname} 未在 catalog.json baseImages 中注册")

# 2. 校验 stacks 及覆盖 templates/*
stack_ids = set()
for s in data["stacks"]:
    sid = s.get("id", "")
    if not sid or sid in all_ids:
        errors.append(f"stacks ID 缺失或重复: {sid}")
    stack_ids.add(sid)
    for field in ("appDir", "readme"):
        rel = s.get(field, "")
        if not rel or not os.path.exists(os.path.join(root, rel)):
            errors.append(f"stacks[{sid}].{field} 路径不存在: {rel}")

tpl_root = os.path.join(root, "templates")
if os.path.isdir(tpl_root):
    for sname in sorted(os.listdir(tpl_root)):
        if os.path.isdir(os.path.join(tpl_root, sname)) and sname not in stack_ids:
            errors.append(f"templates/{sname} 未在 catalog.json stacks 中注册")

# 3. 校验 templates 条目及覆盖全部 <stack>/deploy/<target>/<tier>
combo_modes = {}
for t in data["templates"]:
    tid = t.get("id", "")
    if not tid or tid in all_ids:
        errors.append(f"templates ID 缺失或重复: {tid}")
    all_ids.add(tid)
    stack = t.get("stack", "")
    target = t.get("target", "")
    tier = t.get("tier", "")
    mode = t.get("buildMode", "")
    if stack not in stack_ids:
        errors.append(f"templates[{tid}] 引用了未注册的 stack: {stack}")
    for field in ("readme", "entryFile"):
        rel = t.get(field, "")
        if not rel or not os.path.isfile(os.path.join(root, rel)):
            errors.append(f"templates[{tid}].{field} 文件不存在: {rel}")
    files = t.get("files", [])
    if not files:
        errors.append(f"templates[{tid}].files 为空")
    for rel in files:
        if not os.path.isfile(os.path.join(root, rel)):
            errors.append(f"templates[{tid}] 声明文件不存在: {rel}")
    combo_modes.setdefault((stack, target, tier), set()).add(mode)

for sname in sorted(stack_ids):
    deploy_dir = os.path.join(tpl_root, sname, "deploy")
    if not os.path.isdir(deploy_dir):
        continue
    for target in sorted(os.listdir(deploy_dir)):
        tdir = os.path.join(deploy_dir, target)
        if not os.path.isdir(tdir):
            continue
        for tier in sorted(os.listdir(tdir)):
            tier_dir = os.path.join(tdir, tier)
            if not os.path.isdir(tier_dir):
                continue
            modes = combo_modes.get((sname, target, tier), set())
            if target in ("docker", "compose"):
                for req_mode in ("source", "artifact"):
                    if req_mode not in modes:
                        errors.append(f"templates/{sname}/deploy/{target}/{tier} 缺少 buildMode={req_mode} 条目")
            elif not modes:
                errors.append(f"templates/{sname}/deploy/{target}/{tier} 未在 catalog.json templates 中注册")

            # 校验该 tier 目录下的部署文件已被对应条目覆盖
            tier_files = []
            for fn in os.listdir(tier_dir):
                if os.path.isfile(os.path.join(tier_dir, fn)) and fn != "README.md":
                    tier_files.append(f"templates/{sname}/deploy/{target}/{tier}/{fn}")
            registered_files = set()
            for t in data["templates"]:
                if t.get("stack") == sname and t.get("target") == target and t.get("tier") == tier:
                    registered_files.update(t.get("files", []))
            for rel in tier_files:
                if rel not in registered_files:
                    errors.append(f"模板文件未收录至 catalog.json 对应条目: {rel}")

# 4. 校验 scenarios 引用
for sc in data["scenarios"]:
    scid = sc.get("id", "")
    recs = sc.get("recommendedIds", [])
    if not recs:
        errors.append(f"scenarios[{scid}].recommendedIds 为空")
    for rid in recs:
        if rid not in all_ids:
            errors.append(f"scenarios[{scid}] 引用了不存在的 ID: {rid}")

# 5. 校验 guides（进阶场景指南）及覆盖 docs/guides/*.md
guides = data.get("guides", [])
guide_ids = set()
guide_files = set()
for g in guides:
    gid = g.get("id", "")
    gfile = g.get("file", "")
    if not gid or gid in guide_ids:
        errors.append(f"guides ID 缺失或重复: {gid}")
    guide_ids.add(gid)
    if not gfile or not os.path.isfile(os.path.join(root, gfile)):
        errors.append(f"guides[{gid}].file 文件不存在: {gfile}")
    else:
        guide_files.add(gfile)

guides_dir = os.path.join(root, "docs", "guides")
if os.path.isdir(guides_dir):
    for fn in sorted(os.listdir(guides_dir)):
        if fn.endswith(".md") and os.path.isfile(os.path.join(guides_dir, fn)):
            rel = f"docs/guides/{fn}"
            if rel not in guide_files:
                errors.append(f"指南文档未收录至 catalog.json guides: {rel}")

if errors:
    print("\n".join(errors))
    sys.exit(1)
print(f"OK:{len(base_ids)}:{len(data['templates'])}:{len(data['scenarios'])}:{len(guides)}")
PYEOF
  )"; then
    while IFS= read -r line; do
      [[ -n "${line}" ]] && log_fail "catalog.json 校验违例：${line}"
    done <<< "${out}"
    return 0
  fi

  local summary_counts="${out#OK:}"
  log_pass "catalog.json 结构、全路径存在性与覆盖完整性校验通过（${summary_counts//:/ \/ }：基础镜像/模板组合/场景/进阶指南）"
}

main() {
  log_info "开始执行仓库基线检查（根目录：${REPO_ROOT}）"

  local repo_files=()
  local rel=""
  local abs=""

  TEXT_LIST_FILE="$(mktemp)"
  MD_LIST_FILE="$(mktemp)"

  while IFS= read -r rel; do
    [[ -n "${rel}" ]] || continue
    repo_files+=("${rel}")
    abs="${REPO_ROOT}/${rel}"
    [[ -f "${abs}" ]] || continue
    if is_linux_or_text_file "${rel}"; then
      printf '%s\n' "${abs}" >> "${TEXT_LIST_FILE}"
    fi
    if [[ "${rel}" == *.md ]]; then
      printf '%s\n' "${abs}" >> "${MD_LIST_FILE}"
    fi
  done < <(collect_repo_files)

  if [[ "${#repo_files[@]}" -eq 0 ]]; then
    log_fail "未找到任何仓库文件：${REPO_ROOT}"
    exit 1
  fi

  check_crlf "${TEXT_LIST_FILE}"
  check_sh_executable "${repo_files[@]}"
  check_markdown_paths_and_links "${MD_LIST_FILE}"
  check_secrets "${TEXT_LIST_FILE}"
  check_avoid_terms "${TEXT_LIST_FILE}"
  check_catalog_integrity

  if [[ "${FAILURES}" -gt 0 ]]; then
    printf '[ERROR] 仓库基线检查失败（共 %d 项违例）\n' "${FAILURES}" >&2
    exit 1
  fi

  log_info "仓库基线检查全部通过"
}

main "$@"
