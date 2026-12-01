#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source ./sb.sh

w=$(mktemp -d)
trap 'rm -rf -- "$w"' EXIT
export SB_TEST_LOCAL='1.14.9'
export SB_TEST_RELEASE='{"draft":false,"prerelease":false,"tag_name":"v1.14.10"}'

command(){
 if [[ $* == '-v sing-box' && $SB_TEST_LOCAL == absent ]]; then return 1; fi
 builtin command "$@"
}
sing-box(){
 [[ $* == version ]] || return 1
 case $SB_TEST_LOCAL in
  broken) return 1;;
  unknown) printf 'unexpected output\n';;
  *) printf 'sing-box version %s\n\nEnvironment: fixture\n' "$SB_TEST_LOCAL";;
 esac
}
curl(){
 [[ ${!#} == https://api.github.com/repos/SagerNet/sing-box/releases/latest ]] || return 1
 if [[ -n ${SB_TEST_QUERY_LOG:-} ]]; then printf 'query\n' >> "$SB_TEST_QUERY_LOG"; fi
 [[ $SB_TEST_RELEASE != offline ]] || return 22
 printf '%s\n' "$SB_TEST_RELEASE"
}
export -f command sing-box curl

check_result(){
 SB_TEST_LOCAL=$1 bash ./sb.sh core-version-check > "$w/result"
 grep -Fxq '远程稳定版本：1.14.10' "$w/result"
 grep -Fxq '发布页面：https://github.com/SagerNet/sing-box/releases/tag/v1.14.10' "$w/result"
 grep -Fxq "$2" "$w/result"
}
check_result '1.14.9' '比较结果：远程稳定版更新'
check_result '1.14.10+custom.2' '比较结果：本机与远程稳定版一致'
check_result 'v1.14.10-rc.1' '比较结果：本机是同版本的预发布版，远程已发布稳定版'
check_result '1.15.0-alpha.1' '比较结果：本机版本号高于远程稳定版'
check_result absent '本机核心版本：未安装'

for local_state in broken unknown; do
 if SB_TEST_LOCAL=$local_state bash ./sb.sh core-version-check > "$w/result" 2> "$w/error"; then exit 1; fi
 grep -Fxq '远程稳定版本：1.14.10' "$w/result"
 grep -Fq '无法识别本机核心版本' "$w/error"
done

for invalid_release in offline '{"draft":false,"prerelease":true,"tag_name":"v1.14.11-rc.1"}' \
 '{"draft":false,"prerelease":false,"tag_name":"bad-tag"}' '{"message":"API rate limit exceeded"}'; do
 if SB_TEST_RELEASE=$invalid_release bash ./sb.sh core-version-check > "$w/result" 2> "$w/error"; then exit 1; fi
 grep -Fxq '本机核心版本：1.14.9' "$w/result"
 grep -Fq '无法获取远程稳定版' "$w/error"
done

install_core(){
 printf 'update\n' >> "$w/updates"
 SB_TEST_LOCAL='1.14.10'
}
SB_TEST_QUERY_LOG=$w/queries main_choice 01 > "$w/menu" 2> "$w/menu-error" <<< $'01\n\n03\n\n02\n\n00'
grep -Fxq '本地核心版本：1.14.9' "$w/menu"
grep -Fxq '本地核心版本：1.14.10' "$w/menu"
grep -Fxq '远程稳定版本：1.14.10' "$w/menu"
grep -Fq '02 更新核心' "$w/menu"
grep -Fq '00 返回' "$w/menu"
[[ $(cat "$w/queries") == query && $(cat "$w/updates") == update ]]
if grep -Eq '01 查看核心版本|03 对比远程核心版本|比较结果：|发布页面：' "$w/menu"; then exit 1; fi

SB_TEST_LOCAL=absent SB_TEST_RELEASE=offline main_choice 01 > "$w/offline" <<< '00'
grep -Fxq '本地核心版本：未安装' "$w/offline"
grep -Fxq '远程稳定版本：查询失败' "$w/offline"
grep -Fq '02 更新核心' "$w/offline"
[[ $(cat "$w/updates") == update ]]
echo '[PASS] core version menu shows both versions with one update action; CLI comparison and failure handling'
