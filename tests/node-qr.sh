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
  {type:"anytls",tag:"ordinary",listen:"0.0.0.0",listen_port:23456,users:[{name:"client",password:"fixture-ordinary"}],tls:{enabled:true,server_name:"proxy.example.net",certificate_path:$c,key_path:$k}}
 ],
 outbounds:[{type:"direct",tag:"direct"}],
 route:{final:"direct",rules:[{action:"sniff"},{ip_is_private:true,action:"reject"}]}
}' > "$C"
node_links ordinary > "$tmp/links"
grep -F 'fixture-ordinary' "$tmp/links"
node_show_links ordinary both > "$tmp/terminal"
grep -F -x -f "$tmp/links" "$tmp/terminal" >/dev/null
node_overview ordinary > "$tmp/overview"
if grep -F 'fixture-ordinary' "$tmp/overview"; then exit 1; fi
qrencode -t PNG -o "$tmp/qr.png" < "$tmp/links"
[[ -s $tmp/qr.png ]]
[[ $(printf 'ws\n' | ask_ws_path /ws) == /ws ]]
TERM=dumb columns '01 操作|00 返回' '' > "$tmp/ui"
if grep -q $'\033' "$tmp/ui"; then exit 1; fi
echo '[PASS] ordinary node QR, overview and UI'
