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
# Exercise the TTY branch: a redirected-only test cannot catch hard wrapping.
python3 - <<'PYTTY'
import os,pty,subprocess
uri="vless://12345678-1234-4234-8234-123456789abc@example.com:443?encryption=none&security=reality&sni=example.com&fp=chrome&pbk="+"A"*43+"&sid=12345678&type=tcp&flow=xtls-rprx-vision#test-node"
master,slave=pty.openpty()
p=subprocess.Popen(["bash","-c",'source ./sb.sh; node_display_uri "$1"',"bash",uri],stdout=slave,stderr=subprocess.PIPE,env={**os.environ,"TERM":"xterm","COLUMNS":"80"})
os.close(slave)
data=b""
while True:
 try:
  chunk=os.read(master,4096)
  if not chunk: break
  data+=chunk
 except OSError as e:
  if e.errno!=5: raise
  break
os.close(master)
assert p.wait()==0,p.stderr.read()
assert data.replace(b"\r\n",b"\n")==uri.encode()+b"\n",repr(data)
print("[PASS] long VLESS URI remains one logical line on TTY")
PYTTY
jq --arg c "$tmp/cert.pem" --arg k "$tmp/key.pem" '.inbounds += [{type:"vless",tag:"ws-test",listen:"0.0.0.0",listen_port:23457,users:[{uuid:"12345678-1234-4234-8234-123456789abc"}],tls:{enabled:true,server_name:"proxy.example.net",certificate_path:$c,key_path:$k},transport:{type:"ws",path:"/ws"}}]' "$C" > "$tmp/new"
mv "$tmp/new" "$C"
node_links ws-test xray > "$tmp/xray"
node_links ws-test singbox > "$tmp/sing"
python3 - "$tmp" <<'PYPIN'
import pathlib,sys,subprocess,hashlib,base64,urllib.parse
p=pathlib.Path(sys.argv[1])
def q(n):
 u=urllib.parse.urlsplit((p/n).read_text().strip())
 assert u.fragment=="ws-test"
 x=urllib.parse.parse_qs(u.query)
 for k,v in {"security":"tls","type":"ws","sni":"proxy.example.net","host":"proxy.example.net","path":"/ws"}.items(): assert x[k]==[v],(k,x)
 return x
leaf=subprocess.check_output(["openssl","x509","-in",str(p/"cert.pem"),"-outform","DER"])
pem=subprocess.check_output(["openssl","x509","-in",str(p/"cert.pem"),"-pubkey","-noout"])
spki=subprocess.check_output(["openssl","pkey","-pubin","-outform","DER"],input=pem)
x=q("xray"); y=q("sing")
assert x["pcs"]==[hashlib.sha256(leaf).hexdigest()] and "certificate_public_key_sha256" not in x
assert y["certificate_public_key_sha256"]==[base64.b64encode(hashlib.sha256(spki).digest()).decode()] and "pcs" not in y
assert "insecure" not in x
print("[PASS] Xray leaf pin and sing-box SPKI URI profiles")
PYPIN
jq '.inbounds += [{type:"vless",tag:"plain-ws",listen:"0.0.0.0",listen_port:8080,users:[{uuid:"12345678-1234-4234-8234-123456789abc"}],transport:{type:"ws",path:"/plain"}}]' "$C" > "$tmp/new"
mv "$tmp/new" "$C"
for profile in default xray singbox; do
 node_links plain-ws "$profile" > "$tmp/plain"
 grep -F 'security=none&type=ws&path=%2Fplain#plain-ws' "$tmp/plain"
 parse_share_link fixture < "$tmp/plain" | jq -e '(.tls|not) and .transport.type=="ws" and .transport.path=="/plain"'
done
if printf '%s' 'vless://12345678-1234-4234-8234-123456789abc@example.com:8080?security=none&type=ws&sni=example.com' | parse_share_link fixture; then exit 1; fi
echo '[PASS] non-TLS WebSocket link profiles and parser'
