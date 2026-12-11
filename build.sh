#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS_DIR="${REPO_DIR}/scripts"
WORK_DIR="${REPO_DIR}/build"
PREVIOUS_DIR="${WORK_DIR}/previous"
SOURCE_URL="https://github.com/SukkaLab/ruleset.skk.moe/archive/refs/heads/master.zip"
FALLBACK_URL="https://gitlab.com/SukkaW/ruleset.skk.moe/-/archive/master/ruleset.skk.moe-master.zip"
ARCHIVE_ROOT="ruleset.skk.moe-master"
CLIENTS=(loon surge mihomo)
publishing=false

restore_outputs() {
    local client failed=0
    for client in "${CLIENTS[@]}"; do
        # A missing staged directory means it was moved into the live location.
        if [[ ! -d "$WORK_DIR/$client" ]]; then
            if ! mv -T -- "$REPO_DIR/$client" "$WORK_DIR/$client"; then
                failed=1
                continue
            fi
        fi
        if [[ -e "$PREVIOUS_DIR/$client" || -L "$PREVIOUS_DIR/$client" ]]; then
            mv -T -- "$PREVIOUS_DIR/$client" "$REPO_DIR/$client" || failed=1
        fi
    done
    return "$failed"
}

cleanup() {
    local status=$?
    trap - EXIT
    trap '' HUP INT TERM
    if [[ "$publishing" == true ]] && ! restore_outputs; then
        echo "错误：还原未完成，构建目录和备份保留在 $WORK_DIR。" >&2
        exit 1
    fi
    cd "$REPO_DIR" || exit 1
    rm -rf -- "$WORK_DIR" || exit 1
    exit "$status"
}

fetch_archive() {
    local url=$1 destination=$2
    local archive="$destination/master.zip"
    mkdir -- "$destination" &&
        curl -fsSL --connect-timeout 15 --max-time 180 "$url" -o "$archive" &&
        unzip -q "$archive" -d "$destination" || return 1

    local format category
    for format in List Clash; do
        for category in domainset non_ip ip; do
            if [[ ! -d "$destination/$ARCHIVE_ROOT/$format/$category" ]]; then
                echo "错误：上游 ZIP 缺少 $format/$category 目录。" >&2
                return 1
            fi
        done
    done
}

keep_rule_file() {
    local basename=$1 pattern
    for pattern in "${keep_patterns[@]}"; do
        if [[ "$basename" == *"${pattern%$'\r'}"* ]]; then
            return 0
        fi
    done
    return 1
}

# 既避免两个构建共用暂存目录，也保留异常退出留下的备份。
if ! mkdir -- "$WORK_DIR"; then
    echo "错误：无法创建 $WORK_DIR，请检查是否有构建正在运行或留有待恢复的备份。" >&2
    exit 1
fi
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# 下载
cd "$WORK_DIR"
echo "[1/7] 下载规则库..."
source_dir="primary"
if ! fetch_archive "$SOURCE_URL" "$source_dir"; then
    echo "主地址下载或校验失败，尝试备用地址..."
    source_dir="fallback"
    if ! fetch_archive "$FALLBACK_URL" "$source_dir"; then
        echo "备用地址下载或校验失败，退出。" >&2
        exit 1
    fi
fi

# 目录整理
echo "[2/7] 整理目录结构..."
cp -r "$source_dir/$ARCHIVE_ROOT/List" surge
mv "$source_dir/$ARCHIVE_ROOT/List" loon
mv "$source_dir/$ARCHIVE_ROOT/Clash" mihomo

# 文件重命名
echo "[3/7] 重命名文件..."
find surge loon mihomo -type f \( -name "*.conf" -o -name "*.txt" \) -print0 | while IFS= read -r -d '' f; do
    dir="$(dirname "$f")"
    base="$(basename "$f")"
    mv "$f" "${dir}/${base%.*}.raw.list"
done

# 清洗
echo "[4/7] 清洗文件..."
mapfile -t keep_patterns < "$REPO_DIR/keeplist.list"
find surge loon mihomo -type f -print0 | while IFS= read -r -d '' f; do
    if ! keep_rule_file "${f##*/}"; then
        rm -- "$f"
    fi
done
find surge loon mihomo -type f -name "*.raw.list" -print0 | while IFS= read -r -d '' f; do
    bash "${SCRIPTS_DIR}/clean.sh" "$f"
done
find surge loon mihomo -type f -empty -delete
find surge loon mihomo -type f -name "my_*" -delete

# 转换 loon/domainset
echo "[5/7] 转换 domainset..."
find loon/domainset -type f -name "*.raw.list" -print0 | while IFS= read -r -d '' f; do
    python3 "${SCRIPTS_DIR}/domainset.py" "$f"
    rm -f "$f"
done

# 重命名交付
echo "[6/7] 重命名剩余文件..."
find surge loon mihomo -type f -name "*.raw.list" -print0 | while IFS= read -r -d '' f; do
    mv "$f" "${f%.raw.list}.list"
done

# 仍在保留范围内的旧规则必须有同路径、非空的新文件。
missing_rules=false
for output in "${CLIENTS[@]}"; do
    nonempty_rule="$(find "$output" -type f -name '*.list' ! -empty -print -quit)"
    if [[ -z "$nonempty_rule" ]]; then
        echo "错误：${output} 缺少非空规则产物。" >&2
        exit 1
    fi
    if [[ ! -d "$REPO_DIR/$output" ]]; then
        continue
    fi
    find "$REPO_DIR/$output" -type f -name '*.list' -print0 > published-rules
    while IFS= read -r -d '' published; do
        name="${published##*/}"
        relative_path="${published#"$REPO_DIR"/}"
        if [[ "$name" != my_* ]] && keep_rule_file "${name%.list}.raw.list" &&
            [[ ! -f "$relative_path" || ! -s "$relative_path" ]]; then
            echo "错误：缺少非空规则产物 $relative_path。" >&2
            missing_rules=true
        fi
    done < published-rules
done
if [[ "$missing_rules" == true ]]; then
    echo "本次构建未发布，已保留现有规则。" >&2
    exit 1
fi

# 正文有变化时才更新生成时间与计数，时间使用北京时间（UTC+8）
TIMESTAMP="$(TZ=CST-8 date '+%Y-%m-%d %H:%M:%S %Z')"
python3 "${SCRIPTS_DIR}/update_metadata.py" "$WORK_DIR" "$REPO_DIR" "$TIMESTAMP"

# 清理
echo "[7/7] 清理并输出目录..."
cd "$REPO_DIR"
mkdir -- "$PREVIOUS_DIR"
publishing=true
for output in "${CLIENTS[@]}"; do
    if [[ -e "$REPO_DIR/$output" || -L "$REPO_DIR/$output" ]]; then
        mv -T -- "$REPO_DIR/$output" "$PREVIOUS_DIR/$output"
    fi
    mv -T -- "$WORK_DIR/$output" "$REPO_DIR/$output"
done
publishing=false

echo "Done -> ${REPO_DIR}/loon, ${REPO_DIR}/surge, ${REPO_DIR}/mihomo"
