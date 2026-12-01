#!/usr/bin/env bash
set -e
source "$(dirname "$0")/../sb.sh"
set -e
w=$(mktemp -d)
trap 'rm -rf -- "$w"' EXIT
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 -subj /CN=example.com -addext subjectAltName=DNS:example.com -keyout "$w/key.pem" -out "$w/cert.pem" >/dev/null 2>&1
python3 - "$w" <<'PY'
import json,sys,pathlib,base64
w=pathlib.Path(sys.argv[1])
tls=dict(enabled=True,server_name="example.com",certificate_path=str(w/"cert.pem"),key_path=str(w/"key.pem"))
uid="12345678-1234-4234-8234-123456789abc"
base=dict(listen="127.0.0.1",listen_port=23456,tag="test-in")
nodes=[
 dict(type="anytls",users=[dict(name="client",password="fixture")],tls=tls),
 dict(type="hysteria2",users=[dict(name="client",password="fixture")],tls=tls),
 dict(type="vless",users=[dict(name="client",uuid=uid)],tls=tls),
 dict(type="vless",users=[dict(name="client",uuid=uid)],tls=tls,transport=dict(type="ws",path="/ws")),
 dict(type="vless",users=[dict(name="client",uuid=uid)],transport=dict(type="ws",path="/ws")),
 dict(type="trojan",users=[dict(name="client",password="fixture")],tls=tls),
 dict(type="tuic",users=[dict(name="client",uuid=uid,password="fixture")],tls=dict(tls,alpn=["h3"]),congestion_control="bbr"),
 dict(type="mixed",users=[dict(username="client",password="fixture")]),
 dict(type="shadowsocks",method="2022-blake3-aes-128-gcm",password=base64.b64encode(b"0123456789abcdef").decode()),
 dict(type="snell",version=6,psk="fixture-password-123",mode="default")
]
for i,node in enumerate(nodes):
 cfg=dict(inbounds=[dict(base,**node)],outbounds=[dict(type="direct",tag="direct")],route=dict(final="direct"))
 (w/f"in-{i}.json").write_text(json.dumps(cfg))
PY
for f in "$w"/in-*.json; do
 echo "Checking $(jq -r '.inbounds[0].type' "$f")"
 sing-box check -c "$f"
done
for uri in \
 'vless://12345678-1234-4234-8234-123456789abc@example.com:443?security=tls&type=ws&path=%2Fws' \
 'vless://12345678-1234-4234-8234-123456789abc@example.com:8080?security=none&type=ws&path=%2Fws' \
 'trojan://fixture@example.com:443?sni=example.com' \
 'tuic://12345678-1234-4234-8234-123456789abc:fixture@example.com:443?congestion_control=bbr' \
 'socks5://user:fixture@example.com:1080' \
 'http://user:fixture@example.com:8080'; do
 printf '%s' "$uri" | parse_share_link fixture > "$w/out.json"
 jq -n --slurpfile o "$w/out.json" '{dns:{servers:[{type:"local",tag:"local-dns"}],final:"local-dns"},inbounds:[{type:"mixed",tag:"test",listen:"127.0.0.1",listen_port:23456}],outbounds:$o,route:{final:"fixture",default_domain_resolver:"local-dns"}}' > "$w/client.json"
 sing-box check -c "$w/client.json"
done
echo "Core configuration smoke checks passed; no remote interoperability or UDP forwarding claim."
