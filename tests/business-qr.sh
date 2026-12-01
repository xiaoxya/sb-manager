#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../sb.sh"
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
C="$tmp/config.json"
META="$tmp/host"
printf '%s\n' proxy.example.net > "$META"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 \
 -subj /CN=proxy.example.net -addext subjectAltName=DNS:proxy.example.net \
 -keyout "$tmp/key.pem" -out "$tmp/cert.pem" >/dev/null 2>&1
jq -n --arg c "$tmp/cert.pem" --arg k "$tmp/key.pem" '{
 inbounds:[
  {type:"anytls",tag:"ordinary",listen:"0.0.0.0",listen_port:23456,users:[{name:"client",password:"fixture-ordinary"}],tls:{enabled:true,server_name:"proxy.example.net",certificate_path:$c,key_path:$k}},
  {type:"anytls",tag:"sb-biz-anytls",listen:"0.0.0.0",listen_port:23457,users:[{name:"client",password:"fixture-business"}],tls:{enabled:true,server_name:"proxy.example.net",certificate_path:$c,key_path:$k}}
 ],
 outbounds:[{type:"direct",tag:"direct"}],
 route:{final:"direct",rules:[{action:"sniff"},{ip_is_private:true,action:"reject"}]}
}' > "$C"
business_domains_choose douyin | jq -e '.domain_suffix==["douyin.com"]'
business_domains_choose maps | jq -e '.domain==["maps.google.com"]'
business_domains_choose grab | jq -e '.domain_suffix==["grab.com"]'
business_rules_build "$C" sb-biz-anytls '{"domain":["maps.google.com"],"domain_suffix":["douyin.com","grab.com"]}' direct > "$tmp/new"
business_guard "$tmp/new"
jq -e '.route.rules[3:]==[{action:"sniff"},{ip_is_private:true,action:"reject"}]' "$tmp/new" >/dev/null
if business_sni_check 'maps.google.com' '{"domain":["maps.google.com"]}'; then echo '[FAIL] destination used as TLS SNI'; exit 1; fi
jq 'del(.route.rules[2])' "$tmp/new" > "$tmp/bad"
if business_guard "$tmp/bad"; then echo '[FAIL] missing reject rule'; exit 1; fi
jq '.route.rules=[{action:"route",outbound:"direct",domain_suffix:["example.net"]}]+.route.rules' "$tmp/new" > "$tmp/bad-order"
if business_guard "$tmp/bad-order"; then echo '[FAIL] generic route precedes scoped rules'; exit 1; fi
jq '.route.rules += [{action:"reject",domain:["blocked.example"]}]' "$tmp/new" > "$tmp/bad-policy"
if business_guard "$tmp/bad-policy"; then echo '[FAIL] incompatible reject ordering'; exit 1; fi
jq '.inbounds += [(.inbounds[1]|.tag="sb-biz-second"|.listen_port=23458)]' "$tmp/new" > "$tmp/two"
business_rules_build "$tmp/two" sb-biz-second '{"domain":["maps.google.com"]}' direct > "$tmp/two-built"
business_guard "$tmp/two-built"
echo '[PASS] business profiles and route consistency'
mv "$tmp/new" "$C"
node_links sb-biz-anytls > "$tmp/links"
[[ $(wc -l < "$tmp/links") == 1 ]]
grep -q 'fixture-business' "$tmp/links"
if grep -q 'fixture-ordinary' "$tmp/links"; then echo '[FAIL] selected-node credential isolation'; exit 1; fi
parse_share_link fixture < "$tmp/links" | jq -e '.type=="anytls" and .tls.insecure==false and (.tls.certificate_public_key_sha256|length)==1' >/dev/null
node_show_links sb-biz-anytls both > "$tmp/terminal"
grep -F -x -f "$tmp/links" "$tmp/terminal" >/dev/null
printf '[PASS] local terminal QR and selected-node link\n'
qrencode -t PNG -s 8 -m 4 -o "$tmp/qr.png" < "$tmp/links"
python3 - "$tmp/qr.png" <<'PY'
import pathlib,sys
assert pathlib.Path(sys.argv[1]).read_bytes().startswith(b"\x89PNG\r\n\x1a\n")
PY
echo '[PASS] PNG encoder'
node_overview sb-biz-anytls > "$tmp/overview"
grep -F '免流节点' "$tmp/overview"
grep -F 'maps.google.com' "$tmp/overview"
grep -F '业务出站 : direct' "$tmp/overview"
grep -F '业务规则完整性（全局）：通过' "$tmp/overview"
if grep -Eq 'fixture-business|fixture-ordinary' "$tmp/overview"; then echo '[FAIL] overview leaked credentials'; exit 1; fi
node_overview ordinary > "$tmp/ordinary"
if grep -Eq '免流节点|maps.google.com|fixture-ordinary' "$tmp/ordinary"; then echo '[FAIL] ordinary overview isolation'; exit 1; fi
echo '[PASS] business overview and credential isolation'
grep -F 'TLS / SNI : proxy.example.net' "$tmp/overview"
grep -F '精确域名 : maps.google.com' "$tmp/overview"
node_links sb-biz-anytls | grep -F 'sni=proxy.example.net' >/dev/null
echo '[PASS] destination domain and certificate SNI separation'
# Check the interactive defaults without changing a live service.
grep -F '01 创建免流节点' "$(dirname "$0")/../sb.sh" >/dev/null
if grep -F '01 创建业务节点' "$(dirname "$0")/../sb.sh"; then echo '[FAIL] obsolete menu label'; exit 1; fi
grep -F "choose_existing '接入协议' vless-ws" "$(dirname "$0")/../sb.sh" >/dev/null
jq '.inbounds += [(.inbounds[1]|.tag="sb-biz-ws"|.type="vless"|.listen_port=23459|.users=[{name:"client",uuid:"11111111-1111-4111-8111-111111111111"}]|.transport={type:"ws",path:"/ws"})]' "$C" > "$tmp/ws-base"
business_rules_build "$tmp/ws-base" sb-biz-ws '{"domain":["maps.google.com"]}' direct > "$tmp/ws"
business_guard "$tmp/ws"
C="$tmp/ws"
node_links sb-biz-ws > "$tmp/ws-uri"
python3 - "$tmp/ws-uri" <<'PY'
import pathlib,sys,urllib.parse as u
uri=u.urlsplit(pathlib.Path(sys.argv[1]).read_text().strip())
q=u.parse_qs(uri.query)
assert uri.scheme=="vless" and q["type"]==["ws"] and q["path"]==["/ws"]
assert q["sni"]==["proxy.example.net"] and q["security"]==["tls"]
assert "maps.google.com" not in uri.query
PY
echo '[PASS] WS defaults and separate TLS/domain settings'
[[ $(printf '\n' | ask_ws_path /ws) == /ws ]]
[[ $(printf 'ws\n' | ask_ws_path /ws) == /ws ]]
[[ $(printf '/custom\n' | ask_ws_path /ws) == /custom ]]
[[ $(printf 'bad path\nhttps://example.com/ws\n/fixed\n' | ask_ws_path /ws) == /fixed ]]
if ask_ws_path /ws </dev/null; then echo '[FAIL] EOF accepted'; exit 1; fi
[[ $(printf '\n' | choose_existing '协议' vless-ws $'vless-ws\tVLESS WS\nanytls\tAnyTLS') == vless-ws ]]
echo '[PASS] WS input normalization, retry, EOF and clean menu selection'
node_links sb-biz-ws > "$tmp/ws-host-uri"
python3 - "$tmp/ws-host-uri" <<'PY'
import pathlib,sys,urllib.parse as u
q=u.parse_qs(u.urlsplit(pathlib.Path(sys.argv[1]).read_text().strip()).query)
assert q["host"]==q["sni"]==["proxy.example.net"]
assert q["path"]==["/ws"]
PY
node_overview sb-biz-ws > "$tmp/ws-overview"
grep -F 'WebSocket Host : proxy.example.net' "$tmp/ws-overview"
grep -F 'WebSocket Path : /ws' "$tmp/ws-overview"
echo '[PASS] WS endpoint Host export and overview'
# UI must not add ANSI to redirected machine-readable output.
TERM=xterm NO_COLOR=1 columns '◆ 测试|01 操作|00 返回' '' > "$tmp/ui-plain"
grep -F '01 操作' "$tmp/ui-plain"
if grep -q $'\033' "$tmp/ui-plain"; then echo '[FAIL] ANSI in plain menu'; exit 1; fi
if grep -q "echo '00 返回'" "$(dirname "$0")/../sb.sh"; then echo '[FAIL] raw return menu'; exit 1; fi
TERM=dumb ui_prompt '请选择操作：' > "$tmp/ui-prompt"
[[ $(cat "$tmp/ui-prompt") == '请选择操作：' ]]
echo '[PASS] shared menu renderer and plain output'
[[ $(business_test_domains sb-biz-ws) == maps.google.com ]]
business_domain_matches sb-biz-ws maps.google.com
if business_domain_matches sb-biz-ws www.google.com; then echo '[FAIL] exact domain matched incorrectly'; exit 1; fi
printf '%s\n' '[123 0ms] inbound/vless[sb-biz-ws]: request' '[456 0ms] inbound/anytls[ordinary]: request' '[123 2ms] outbound/direct[direct]: connected' '[456 3ms] outbound/direct[direct]: unrelated' | business_correlate sb-biz-ws > "$tmp/correlated"
grep -F '[123 2ms]' "$tmp/correlated"
if grep -F '[456 ' "$tmp/correlated"; then echo '[FAIL] unrelated request leaked'; exit 1; fi
echo '[PASS] domain selection and request log correlation'
