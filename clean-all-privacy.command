#!/bin/bash
# Finder 双击入口。请与 clean-all-privacy.sh 放在同一个文件夹。
set -u
set -o pipefail

pause_on_exit=0
if [ "$#" -eq 0 ] && [ -t 0 ] && [ -t 1 ]; then
    pause_on_exit=1
fi

finish() {
    local status=$?
    trap - EXIT
    if [ "$pause_on_exit" -eq 1 ]; then
        case "$status" in
            130|143)
                printf '\n执行已中断（退出码：%d），请查看上方结果。\n' "$status"
                ;;
            *)
                printf '\n执行结束（退出码：%d），请查看上方结果。\n' "$status"
                ;;
        esac
        printf '按回车结束；随后可以关闭此终端窗口。'
        IFS= read -r _ || :
    fi
    exit "$status"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# 兼容符号链接启动（例如桌面替身/软链接），不依赖 GNU readlink -f。
resolve_script_dir() {
    local src="$1" dir='' link='' hops=0
    while [ -L "$src" ]; do
        hops=$((hops + 1))
        if [ "$hops" -gt 40 ]; then
            printf '错误：启动脚本符号链接层级过多：%s\n' "$1" >&2
            return 1
        fi
        dir=$(cd -- "$(dirname -- "$src")" && pwd -P) || return 1
        link=$(/usr/bin/readlink "$src") || return 1
        case "$link" in
            /*) src="$link" ;;
            *) src="$dir/$link" ;;
        esac
    done
    cd -- "$(dirname -- "$src")" && pwd -P
}

script_dir=$(resolve_script_dir "${BASH_SOURCE[0]}") || exit 1
script_path="$script_dir/clean-all-privacy.sh"

if [ ! -f "$script_path" ] || [ ! -r "$script_path" ]; then
    printf '错误：找不到或无法读取清理脚本：%s\n' "$script_path" >&2
    printf '请将 clean-all-privacy.command 和 clean-all-privacy.sh 放在同一个文件夹。\n' >&2
    exit 1
fi

# 显式使用系统 Bash：主脚本不需要执行权限，路径含空格也可以运行。
/bin/bash "$script_path" "$@"
exit $?
