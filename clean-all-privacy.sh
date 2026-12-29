#!/bin/bash
# macOS 本地应用数据清理；兼容系统自带 Bash 3.2。
# 只清理下方列出的路径，不涉及云端数据、钥匙串或应用程序本体。
set -u
set -o pipefail

usage() {
    cat <<'HELP'
用法：clean-all-privacy.sh [--dry-run] [--app LIST]
                         [--chrome-bookmarks ask|keep|delete]

  --dry-run    仅列出待清理路径、体积与保留清单，不退出应用、不删除文件、不要求确认
  --app LIST   只处理指定应用，默认 all；支持逗号分隔或重复传入
               可选值：all、wechat、chrome、firefox（例：--app wechat,chrome）
  --chrome-bookmarks MODE
               ask：询问是否删除 Chrome 书签，默认选择保留
               keep：保留书签；delete：将书签纳入清理（仍需确认清理）
  -h, --help   显示帮助

正常执行时逐项确认；输入 y 或 yes 才会删除。删除无法通过废纸篓恢复。
这是本地数据重置，不是安全擦除；云端同步可能恢复部分数据。
示例：
  ./clean-all-privacy.sh --dry-run
  ./clean-all-privacy.sh --app chrome
  ./clean-all-privacy.sh --app wechat,chrome --chrome-bookmarks keep
HELP
}

confirm() {
    local answer=''
    printf '%s [y/N]: ' "$1"
    if ! IFS= read -r answer; then
        printf '\n未收到确认，跳过。\n'
        return 1
    fi
    case "$answer" in y|Y|yes|YES|Yes) return 0 ;; *) return 1 ;; esac
}

append_unique_app() {
    local item="$1" existing_app=''
    if [ "${#apps[@]}" -gt 0 ]; then
        for existing_app in "${apps[@]}"; do
            [ "$existing_app" = "$item" ] && return 0
        done
    fi
    apps+=("$item")
}

add_selected_apps() {
    local raw="$1" token='' rest="$1"
    if [ -z "$raw" ]; then
        printf '错误：--app 参数不能为空。\n' >&2
        return 2
    fi
    case "$raw" in
        ,*|*,|*,,*)
            printf '错误：--app 参数包含空项：%s\n' "$raw" >&2
            return 2
            ;;
    esac
    while :; do
        case "$rest" in
            *,*)
                token="${rest%%,*}"
                rest="${rest#*,}"
                ;;
            *)
                token="$rest"
                rest=''
                ;;
        esac
        case "$token" in
            all)
                append_unique_app wechat
                append_unique_app chrome
                append_unique_app firefox
                ;;
            wechat|chrome|firefox)
                append_unique_app "$token"
                ;;
            *)
                printf '错误：未知应用 %s\n' "$token" >&2
                return 2
                ;;
        esac
        [ -n "$rest" ] || break
    done
}

format_size() {
    local target="$1" out='' size=''
    if [ -x /usr/bin/du ]; then
        out=$(/usr/bin/du -shP -- "$target" 2>/dev/null) || out=''
        if [ -n "$out" ]; then
            read -r size _ <<EOF
$out
EOF
        fi
    fi
    if [ -n "$size" ]; then
        printf '%s' "$size"
    else
        printf '大小未知'
    fi
}

# 每次仅允许删除当前应用明确列出的路径。
# 拒绝越界、非法格式和符号链接父目录。保留书签时允许删除普通子项的链接本身。
valid_target() {
    local target="$1" allowed='' cursor='' matched=0
    local allow_leaf_link="${2:-0}"
    case "$target" in
        "$user_home"/Library/*) ;;
        *) printf '⚠️  拒绝范围外路径：%s\n' "$target" >&2; return 1 ;;
    esac
    case "$target" in
        */../*|*/./*|*/..|*/.|*//*|*/)
            printf '⚠️  拒绝非法格式路径：%s\n' "$target" >&2
            return 1
            ;;
    esac
    if [ "${#paths[@]}" -eq 0 ]; then
        printf '⚠️  路径白名单为空，拒绝路径：%s\n' "$target" >&2
        return 1
    fi
    for allowed in "${paths[@]}"; do
        if [ "$target" = "$allowed" ]; then
            matched=1
            break
        fi
    done
    if [ "$matched" -ne 1 ]; then
        printf '⚠️  拒绝未授权路径：%s\n' "$target" >&2
        return 1
    fi
    cursor="$target"
    while [ "$cursor" != "$user_home" ] && [ -n "$cursor" ] && [ "$cursor" != / ]; do
        if [ -L "$cursor" ] && { [ "$cursor" != "$target" ] || [ "$allow_leaf_link" -ne 1 ]; }; then
            printf '⚠️  拒绝符号链接路径：%s\n' "$cursor" >&2
            return 1
        fi
        cursor="${cursor%/*}"
    done
    if [ "$cursor" != "$user_home" ]; then
        printf '⚠️  路径校验异常：%s\n' "$target" >&2
        return 1
    fi
}

safe_delete() {
    local target="$1" err='' rm_status=0
    if ! valid_target "$target" "${allow_leaf_links:-0}"; then
        failed=$((failed + 1))
        return 1
    fi
    if [ ! -e "$target" ] && [ ! -L "$target" ]; then
        missing=$((missing + 1))
        return 0
    fi
    # 保留 rm 的实际错误；不自动解除文件保护或修改扩展属性。
    err=$(/bin/rm -rf -- "$target" 2>&1) || rm_status=$?
    if [ "$rm_status" -eq 0 ] && [ ! -e "$target" ] && [ ! -L "$target" ]; then
        printf '✅ 已删除：%s\n' "$target"
        deleted=$((deleted + 1))
        return 0
    fi
    if [ -n "$err" ]; then
        printf '%s\n' "$err" >&2
    fi
    printf '⚠️  删除失败：%s\n' "$target" >&2
    case "$err" in
        *'Operation not permitted'*)
            printf '   提示：可能受 macOS 隐私权限限制，请在“系统设置 → 隐私与安全性 → 完全磁盘访问权限”中授权当前终端后重试（详见 readme.md 第 4 条）。\n' >&2
            ;;
    esac
    failed=$((failed + 1))
    return 1
}

# 清除 macOS cfprefsd 内存中的偏好缓存，防止已删 .plist 被后台写回。
clear_app_preferences_cache() {
    local domain="$1" err='' status=0
    [ -n "$domain" ] || return 0
    [ -x /usr/bin/defaults ] || return 0
    err=$(/usr/bin/defaults delete "$domain" 2>&1) || status=$?
    if [ "$status" -eq 0 ]; then
        printf '✅ 已清除系统偏好缓存（cfprefsd）：%s\n' "$domain"
    else
        case "$err" in
            *'not found'*) ;;
            *)
                [ -n "$err" ] && printf '%s\n' "$err" >&2
                printf '⚠️  清除系统偏好缓存失败（cfprefsd）：%s\n' "$domain" >&2
                ;;
        esac
    fi
}

# 保留模式：不移动或重写书签，仅将其他内容加入删除白名单。
# 仅在存在多个用户配置时保留 Local State，单用户（仅 Default）时一并清理以减少账号元数据残留。
prepare_chrome_keep_bookmarks() {
    local root="${paths[0]}" entry='' item='' name='' preserve=0
    local local_state_entry='' has_extra_profiles=0
    local -a planned=() original=("${paths[@]}")
    chrome_kept_items=()
    chrome_kept_local_state=0
    chrome_removed_local_state=0
    chrome_root_planned_count=0
    valid_target "$root" || return 1
    [ -d "$root" ] || return 0
    if [ ! -r "$root" ] || [ ! -x "$root" ]; then
        printf '⚠️  无法读取 Chrome 配置目录，取消清理。\n' >&2
        return 1
    fi
    for entry in "$root"/* "$root"/.[!.]* "$root"/..?*; do
        [ -e "$entry" ] || [ -L "$entry" ] || continue
        name="${entry##*/}"
        if [ "$name" = 'Local State' ]; then
            if [ -L "$entry" ] || [ ! -f "$entry" ]; then
                printf '⚠️  Chrome 配置索引不是普通文件：%s\n' "$entry" >&2
                return 1
            fi
            local_state_entry="$entry"
            continue
        fi
        preserve=0
        case "$name" in Default|'Profile '*) preserve=1 ;; esac
        for item in Bookmarks Bookmarks.bak AccountBookmarks AccountBookmarks.bak; do
            if [ -e "$entry/$item" ] || [ -L "$entry/$item" ]; then preserve=1; fi
        done
        if [ "$preserve" -eq 0 ]; then
            planned+=("$entry")
            continue
        fi
        if [ -L "$entry" ] || [ ! -d "$entry" ] || [ ! -r "$entry" ] || [ ! -x "$entry" ]; then
            printf '⚠️  无法安全读取 Chrome 用户配置：%s\n' "$entry" >&2
            return 1
        fi
        if [ "$name" != Default ]; then
            has_extra_profiles=1
        fi
        for item in "$entry"/* "$entry"/.[!.]* "$entry"/..?*; do
            [ -e "$item" ] || [ -L "$item" ] || continue
            case "${item##*/}" in
                Bookmarks|Bookmarks.bak|AccountBookmarks|AccountBookmarks.bak)
                    if [ -L "$item" ] || [ ! -f "$item" ]; then
                        printf '⚠️  书签路径不是普通文件：%s\n' "$item" >&2
                        return 1
                    fi
                    chrome_kept_items+=("$item")
                    ;;
                *) planned+=("$item") ;;
            esac
        done
    done
    if [ -n "$local_state_entry" ]; then
        if [ "$has_extra_profiles" -eq 1 ]; then
            chrome_kept_items+=("$local_state_entry")
            chrome_kept_local_state=1
        else
            planned+=("$local_state_entry")
            chrome_removed_local_state=1
        fi
    fi
    chrome_root_planned_count="${#planned[@]}"
    # 其余缓存、偏好设置等根路径仍按原规则处理。
    if [ "${#original[@]}" -gt 1 ]; then
        paths=("${original[@]:1}")
    else
        paths=()
    fi
    # Bash 3.2 + nounset 不能直接展开空数组。
    if [ "${#planned[@]}" -gt 0 ]; then
        if [ "${#paths[@]}" -gt 0 ]; then
            paths=("${planned[@]}" "${paths[@]}")
        else
            paths=("${planned[@]}")
        fi
    fi
    if [ "${#paths[@]}" -gt 0 ]; then
        for item in "${paths[@]}"; do
            # Chrome 的 RunningChromeVersion、Singleton* 等本身可能是链接。
            # rm 删除链接本身，不跟随其目标；配置目录和书签链接已在上方拒绝。
            valid_target "$item" 1 || return 1
        done
    fi
    allow_leaf_links=1
}

print_chrome_keep_summary() {
    local kept=''
    printf 'Chrome 保留模式详情（将清理 Chrome 目录内 %d 个非书签子项）：\n' "$chrome_root_planned_count"
    if [ "${#chrome_kept_items[@]}" -gt 0 ]; then
        for kept in "${chrome_kept_items[@]}"; do
            if [ "${kept##*/}" = 'Local State' ]; then
                printf '  [保留] %s（多用户配置索引；注意：含 Google 账号邮箱/姓名等元数据）\n' "$kept"
            else
                printf '  [保留] %s\n' "$kept"
            fi
        done
    else
        printf '  [提示] 未在 Chrome 配置目录中检测到书签文件，将按保留模式清理其他子项。\n'
    fi
    if [ "$chrome_removed_local_state" -eq 1 ]; then
        printf '  [隐私优化] 仅检测到 Default 单配置，Local State 将一并清理以减少账号元数据残留。\n'
    fi
}

select_app() {
    local group_path=''
    paths=()
    case "$1" in
        wechat)
            app_name='微信'
            app_id='com.tencent.xinWeChat'
            process_pattern='(WeChat|Weixin|WeChatAppEx|WeChatAppEx Helper.*)'
            impact='聊天记录、附件、登录状态、网页存储及设置'
            paths=(
                "$user_home/Library/Containers/com.tencent.xinWeChat"
                "$user_home/Library/Application Support/com.tencent.xinWeChat"
                "$user_home/Library/Caches/com.tencent.xinWeChat"
                "$user_home/Library/Preferences/com.tencent.xinWeChat.plist"
                "$user_home/Library/Saved Application State/com.tencent.xinWeChat.savedState"
                "$user_home/Library/HTTPStorages/com.tencent.xinWeChat"
                "$user_home/Library/HTTPStorages/com.tencent.xinWeChat.binarycookies"
                "$user_home/Library/WebKit/com.tencent.xinWeChat"
            )
            # 不改变调用环境的 nullglob 设置；不存在的通配结果直接跳过。
            for group_path in "$user_home/Library/Group Containers/"*.com.tencent.xinWeChat; do
                if [ -e "$group_path" ] || [ -L "$group_path" ]; then
                    paths+=("$group_path")
                fi
            done
            ;;
        chrome)
            app_name='Google Chrome'
            app_id='com.google.Chrome'
            process_pattern='Google Chrome( Helper.*)?'
            impact='已保存密码、扩展、历史、Cookie、缓存及其他配置；书签可选，默认保留'
            paths=(
                "$user_home/Library/Application Support/Google/Chrome"
                "$user_home/Library/Caches/Google/Chrome"
                "$user_home/Library/Caches/com.google.Chrome"
                "$user_home/Library/Preferences/com.google.Chrome.plist"
                "$user_home/Library/Saved Application State/com.google.Chrome.savedState"
                "$user_home/Library/Application Support/com.google.Chrome"
                "$user_home/Library/HTTPStorages/com.google.Chrome"
                "$user_home/Library/HTTPStorages/com.google.Chrome.binarycookies"
            )
            ;;
        firefox)
            app_name='Mozilla Firefox'
            app_id='org.mozilla.firefox'
            process_pattern='(firefox|Firefox|plugin-container)'
            impact='所有本地用户配置、书签、已保存密码、扩展、历史、Cookie 及缓存'
            paths=(
                "$user_home/Library/Application Support/Firefox"
                "$user_home/Library/Caches/Mozilla/Firefox"
                "$user_home/Library/Caches/Firefox"
                "$user_home/Library/Caches/org.mozilla.firefox"
                "$user_home/Library/Preferences/org.mozilla.firefox.plist"
                "$user_home/Library/Saved Application State/org.mozilla.firefox.savedState"
                "$user_home/Library/HTTPStorages/org.mozilla.firefox"
                "$user_home/Library/HTTPStorages/org.mozilla.firefox.binarycookies"
            )
            ;;
        *) return 1 ;;
    esac
}

# 返回 0=正在运行，1=未运行，2=检测失败；只检查当前用户。
app_running() {
    local status=0
    /usr/bin/pgrep -u "$user_uid" -x "$process_pattern" >/dev/null
    status=$?
    case "$status" in 0|1) return "$status" ;; *) return 2 ;; esac
}

list_running_processes() {
    /usr/bin/pgrep -u "$user_uid" -x -l "$process_pattern" 2>/dev/null || :
}

quit_app() {
    local status=0 elapsed=0 running_list=''
    app_running || status=$?
    case "$status" in 1) return 0 ;; 2) return 1 ;; esac
    printf '正在请求 %s 退出，请处理应用内的保存提示……\n' "$app_name"
    # 先收到用户清理确认，再退出；不使用 killall 强制终止。
    # 先判断主应用是否在运行，避免仅有后台辅助进程时误拉起主应用。
    /usr/bin/osascript -e "with timeout of 20 seconds
        if application id \"$app_id\" is running then
            tell application id \"$app_id\" to quit
        end if
    end timeout" || printf '⚠️  退出请求未成功，将检查进程状态。\n' >&2
    while [ "$elapsed" -lt 15 ]; do
        status=0
        app_running || status=$?
        case "$status" in 1) return 0 ;; 2) return 1 ;; esac
        /bin/sleep 1
        elapsed=$((elapsed + 1))
    done
    running_list=$(list_running_processes)
    if [ -n "$running_list" ]; then
        printf '⚠️  以下进程仍在运行：\n%s\n' "$running_list" >&2
    fi
    return 1
}

clean_app() {
    local path='' existing=0 before_failed="$failed" size_label=''
    local bookmark_mode="${chrome_bookmarks:-ask}"
    local allow_leaf_links=0 chrome_root_exists=0 confirm_prompt=''
    local chrome_kept_local_state=0 chrome_removed_local_state=0 chrome_root_planned_count=0
    local -a base_paths=() chrome_kept_items=()
    select_app "$1" || return 1
    base_paths=("${paths[@]}")
    printf '\n=== %s ===\n将删除：%s\n' "$app_name" "$impact"
    for path in "${paths[@]}"; do
        if ! valid_target "$path"; then
            failed=$((failed + 1))
        elif [ -e "$path" ]; then
            size_label=$(format_size "$path")
            printf '  [存在] %s（%s）\n' "$path" "$size_label"
            existing=$((existing + 1))
        else
            printf '  [未找到] %s\n' "$path"
        fi
    done
    if [ "$failed" -ne "$before_failed" ]; then
        printf '⚠️  路径检查失败，跳过整个应用。\n' >&2
        return 1
    fi
    if [ "$1" = chrome ] && [ -d "${paths[0]}" ]; then
        chrome_root_exists=1
    fi
    if [ "$dry_run" -eq 1 ]; then
        if [ "$1" = chrome ] && [ "$chrome_root_exists" -eq 1 ]; then
            if [ "$bookmark_mode" = delete ]; then
                printf '书签选项：删除 Chrome 书签。\n'
            else
                if [ "$bookmark_mode" = ask ]; then
                    printf '书签选项：默认按保留书签模式预览（实际运行时会询问）。\n'
                else
                    printf '书签选项：保留 Chrome 书签。\n'
                fi
                if ! prepare_chrome_keep_bookmarks; then
                    failed=$((failed + 1))
                    return 1
                fi
                print_chrome_keep_summary
            fi
        fi
        return 0
    fi
    if [ "$existing" -eq 0 ]; then
        printf '没有找到可清理的数据。\n'
        empty_apps=$((empty_apps + 1))
        return 0
    fi
    if [ "$1" = chrome ] && [ "$chrome_root_exists" -eq 1 ]; then
        if [ "$bookmark_mode" = ask ]; then
            if confirm '是否同时删除 Chrome 的书签（所有本地用户配置）？默认保留'; then
                bookmark_mode=delete
            else
                bookmark_mode=keep
            fi
        fi
        if [ "$bookmark_mode" = delete ]; then
            printf '本次选择：删除 Chrome 书签。\n'
        else
            printf '本次选择：保留 Chrome 书签，清理其他数据。\n'
            if ! prepare_chrome_keep_bookmarks; then
                printf '⚠️  书签保留预检查失败，未清理 Chrome。\n' >&2
                failed=$((failed + 1))
                return 1
            fi
            print_chrome_keep_summary
        fi
    fi
    case "$1" in
        firefox)
            confirm_prompt="永久删除 $app_name 的以上本地数据（含全部书签）？"
            ;;
        chrome)
            if [ "$chrome_root_exists" -eq 1 ] && [ "$bookmark_mode" = keep ]; then
                confirm_prompt="永久删除 $app_name 的其他本地数据（保留上述书签）？"
            elif [ "$chrome_root_exists" -eq 1 ]; then
                confirm_prompt="永久删除 $app_name 的以上本地数据（含全部书签）？"
            else
                confirm_prompt="永久删除 $app_name 的以上本地数据？"
            fi
            ;;
        *)
            confirm_prompt="永久删除 $app_name 的以上本地数据？"
            ;;
    esac
    if ! confirm "$confirm_prompt"; then
        printf '已跳过 %s。\n' "$app_name"
        skipped_apps=$((skipped_apps + 1))
        return 0
    fi
    if ! quit_app; then
        printf '⚠️  无法确认 %s 已退出，未清理。请手动退出后重试。\n' "$app_name" >&2
        failed=$((failed + 1))
        return 1
    fi
    # 退出 Chrome 后重新扫描一次目录，避免退出瞬间产生或移除的临时文件导致遗漏或校验偏差。
    if [ "$1" = chrome ] && [ "$chrome_root_exists" -eq 1 ] && [ "$bookmark_mode" = keep ]; then
        paths=("${base_paths[@]}")
        allow_leaf_links=0
        if ! prepare_chrome_keep_bookmarks; then
            printf '⚠️  书签保留检查失败，未清理 Chrome。\n' >&2
            failed=$((failed + 1))
            return 1
        fi
    fi
    if [ "${#paths[@]}" -gt 0 ]; then
        for path in "${paths[@]}"; do
            safe_delete "$path" || :
        done
    fi
    clear_app_preferences_cache "$app_id"
    if [ "$failed" -eq "$before_failed" ]; then
        cleaned_apps=$((cleaned_apps + 1))
        printf '✅ %s 已按所选选项完成清理。\n' "$app_name"
    else
        printf '⚠️  %s 部分路径清理失败，请查看上方错误。\n' "$app_name" >&2
    fi
}

main() {
    local dry_run=0 app='' user_home='' user_uid=''
    local chrome_bookmarks='ask'
    local deleted=0 missing=0 failed=0 cleaned_apps=0 empty_apps=0 skipped_apps=0
    local app_name='' app_id='' process_pattern='' impact=''
    local -a paths=() apps=()
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --dry-run) dry_run=1; shift ;;
            --chrome-bookmarks)
                if [ "$#" -lt 2 ]; then
                    printf '错误：--chrome-bookmarks 缺少参数。\n' >&2; return 2
                fi
                chrome_bookmarks="$2"; shift 2
                case "$chrome_bookmarks" in ask|keep|delete) ;;
                    *) printf '错误：未知书签选项 %s\n' "$chrome_bookmarks" >&2; return 2 ;; esac
                ;;
            --app)
                if [ "$#" -lt 2 ]; then
                    printf '错误：--app 缺少参数。\n' >&2; return 2
                fi
                add_selected_apps "$2" || return $?
                shift 2
                ;;
            -h|--help) usage; return 0 ;;
            *) printf '错误：未知参数 %s\n' "$1" >&2; usage >&2; return 2 ;;
        esac
    done
    if [ "${#apps[@]}" -eq 0 ]; then
        apps=(wechat chrome firefox)
    fi
    if [ "$(/usr/bin/uname -s)" != Darwin ]; then
        printf '错误：仅支持 macOS。\n' >&2; return 1
    fi
    if [ "$EUID" -eq 0 ]; then
        printf '错误：请以普通用户运行，不要使用 sudo。\n' >&2; return 1
    fi
    case "${HOME:-}" in /*) ;; *) printf '错误：HOME 无效。\n' >&2; return 1 ;; esac
    user_home=$(cd -- "$HOME" && pwd -P) || return 1
    if [ "$user_home" = / ] || [ ! -d "$user_home/Library" ]; then
        printf '错误：用户目录或 Library 无效。\n' >&2; return 1
    fi
    user_uid=$(/usr/bin/id -u) || return 1
    trap 'printf "\n操作已中断；已删除的数据不会恢复。\n" >&2; exit 130' INT
    trap 'printf "\n操作已终止；已删除的数据不会恢复。\n" >&2; exit 143' TERM
    printf 'macOS 本地隐私数据清理\n'
    if [ "$dry_run" -eq 1 ]; then
        printf '预览模式：不退出应用、不删除文件。\n'
    else
        printf '删除无法撤销，且不会进入废纸篓。需要保留的数据请先备份。\n'
        printf '清理时请勿重新打开应用。云端、钥匙串及未列出的路径不会被清理。\n'
    fi
    for app in "${apps[@]}"; do
        clean_app "$app" || :
    done
    if [ "$dry_run" -eq 1 ]; then
        printf '\n预览结束，路径检查失败：%d。\n' "$failed"
    else
        printf '\n结果：已清理 %d 个应用（共删除 %d 项），无数据 %d 个应用，跳过 %d 个应用，失败 %d 项。\n' \
            "$cleaned_apps" "$deleted" "$empty_apps" "$skipped_apps" "$failed"
    fi
    [ "$failed" -eq 0 ]
}

# 便于在隔离目录中加载函数进行验证，直接执行才进入清理流程。
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    main "$@"
fi
