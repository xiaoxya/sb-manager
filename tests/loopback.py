"""Local core-to-core SOCKS5 interoperability; no production config or public network."""
import json
import pathlib
import socket
import struct
import subprocess
import tempfile
import threading
import time
import base64
import re
import secrets
import sys
import uuid
import traceback

def port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]

def exact(s, n):
    b = b""
    while len(b) < n:
        x = s.recv(n-len(b))
        if not x:
            raise RuntimeError("SOCKS connection closed")
        b += x
    return b

def response(s):
    ver, rep, reserved, atyp = exact(s, 4)
    assert (ver, rep, reserved) == (5, 0, 0)
    if atyp == 1:
        host = socket.inet_ntoa(exact(s, 4))
    elif atyp == 3:
        host = exact(s, exact(s, 1)[0]).decode()
    else:
        host = socket.inet_ntop(socket.AF_INET6, exact(s, 16))
    return host, struct.unpack("!H", exact(s, 2))[0]

def connect(p):
    s = socket.create_connection(("127.0.0.1", p), timeout=5)
    s.sendall(bytes([5, 1, 0]))
    assert exact(s, 2) == bytes([5, 0])
    return s

def addr(p):
    return bytes([1])+socket.inet_aton("127.0.0.1")+struct.pack("!H", p)

def start(cfg, root, name, p, procs, udp_only=False):
    path = root/(name+".json")
    path.write_text(json.dumps(cfg))
    subprocess.run(["sing-box", "check", "-c", str(path)], check=True)
    log = root/(name+".log")
    with log.open("w") as f:
        proc = subprocess.Popen(["sing-box", "run", "-D", str(root), "-c", str(path)], stdout=f, stderr=subprocess.STDOUT)
    procs.append(proc)
    for _ in range(50):
        if proc.poll() is not None:
            raise RuntimeError(log.read_text())
        if udp_only:
            time.sleep(.5)
            if proc.poll() is not None: raise RuntimeError(log.read_text())
            return
        try:
            with socket.create_connection(("127.0.0.1", p), timeout=.2):
                return
        except OSError:
            time.sleep(.1)
    raise RuntimeError("core not ready: "+log.read_text())

def config(p, out):
    return {"inbounds":[{"type":"socks","tag":"local","listen":"127.0.0.1","listen_port":p}],"outbounds":[out],"route":{"final":out["tag"]}}

def cases(root):
    key=root/"key.pem"; cert=root/"cert.pem"
    subprocess.run(["openssl","req","-x509","-newkey","ec","-pkeyopt","ec_paramgen_curve:P-256","-nodes","-days","1","-subj","/CN=example.com","-addext","subjectAltName=DNS:example.com","-keyout",str(key),"-out",str(cert)],check=True,capture_output=True)
    server_tls=dict(enabled=True,server_name="example.com",certificate_path=str(cert),key_path=str(key))
    client_tls=dict(enabled=True,server_name="example.com",certificate_path=str(cert))
    ident=str(uuid.uuid4())
    pw=secrets.token_hex(24)
    user=dict(name="fixture",password=pw)
    sskey=base64.b64encode(secrets.token_bytes(16)).decode()
    yield "socks5",dict(type="socks",users=[dict(username="fixture",password=pw)]),dict(type="socks",version="5",username="fixture",password=pw),True,False
    yield "http",dict(type="http",users=[dict(username="fixture",password=pw)]),dict(type="http",username="fixture",password=pw),False,False
    yield "anytls",dict(type="anytls",users=[user],tls=server_tls),dict(type="anytls",password=pw,tls=client_tls),True,False
    yield "hysteria2",dict(type="hysteria2",users=[user],tls=server_tls),dict(type="hysteria2",password=pw,tls=client_tls),True,True
    yield "vless-tls",dict(type="vless",users=[dict(name="fixture",uuid=ident)],tls=server_tls),dict(type="vless",uuid=ident,tls=client_tls),True,False
    tr=dict(type="ws",path="/fixture")
    yield "vless-ws",dict(type="vless",users=[dict(name="fixture",uuid=ident)],tls=server_tls,transport=tr),dict(type="vless",uuid=ident,tls=client_tls,transport=tr),True,False
    yield "trojan",dict(type="trojan",users=[user],tls=server_tls),dict(type="trojan",password=pw,tls=client_tls),True,False
    yield "tuic",dict(type="tuic",users=[dict(user,uuid=ident)],tls=dict(server_tls,alpn=["h3"]),congestion_control="bbr"),dict(type="tuic",uuid=ident,password=pw,tls=dict(client_tls,alpn=["h3"]),congestion_control="bbr"),True,True
    yield "ss2022",dict(type="shadowsocks",method="2022-blake3-aes-128-gcm",password=sskey),dict(type="shadowsocks",method="2022-blake3-aes-128-gcm",password=sskey),True,False
    yield "snell6",dict(type="snell",version=6,psk=pw,mode="default"),dict(type="snell",version=6,psk=pw,mode="default"),False,False

def run_case(root,name,ib,ob,udp_supported,udp_only):
    root.mkdir()
    with socket.socket() as tcp, socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as udp:
        tcp.bind(("127.0.0.1",0));tcp.listen();tcp.settimeout(12)
        udp.bind(("127.0.0.1",0));udp.settimeout(12)
        def echo_tcp():
            conn,_=tcp.accept()
            with conn: conn.settimeout(10);conn.sendall(exact(conn,4))
        def echo_udp():
            data,a=udp.recvfrom(1024);udp.sendto(data,a)
        procs=[]
        try:
            a,b=port(),port()
            while b==a: b=port()
            server={"inbounds":[dict(ib,tag="server",listen="127.0.0.1",listen_port=a)],"outbounds":[dict(type="direct",tag="direct")],"route":{"final":"direct"}}
            start(server,root,"server",a,procs,udp_only)
            start(config(b,dict(ob,tag="relay",server="127.0.0.1",server_port=a)),root,"client",b,procs)
            threading.Thread(target=echo_tcp,daemon=True).start()
            with connect(b) as c:
                c.settimeout(10)
                c.sendall(bytes([5,1,0])+addr(tcp.getsockname()[1]));response(c)
                c.sendall(b"ping");assert exact(c,4)==b"ping"
            print(f"[PASS] {name} TCP echo",flush=True)
            if not udp_supported:
                print(f"[SKIP] {name} UDP not included in this fixture",flush=True)
                return
            threading.Thread(target=echo_udp,daemon=True).start()
            with connect(b) as c, socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as u:
                c.settimeout(10)
                u.bind(("127.0.0.1",0));u.settimeout(10)
                c.sendall(bytes([5,3,0])+addr(u.getsockname()[1]))
                host,p=response(c)
                if host=="0.0.0.0":host="127.0.0.1"
                assert host=="127.0.0.1"
                u.connect((host,p))
                header=bytes([0,0,0])+addr(udp.getsockname()[1])
                u.send(header+b"ping")
                assert u.recv(1024)==header+b"ping"
            print(f"[PASS] {name} UDP echo",flush=True)
        except Exception:
            for log in root.glob("*.log"):
                print(f"--- {log.name} ---",file=sys.stderr)
                print(log.read_text()[-12000:],file=sys.stderr)
            raise
        finally:
            for proc in reversed(procs):
                proc.terminate()
                try: proc.wait(timeout=5)
                except subprocess.TimeoutExpired: proc.kill();proc.wait()

def main():
    failures=[]
    with tempfile.TemporaryDirectory() as tmp:
        root=pathlib.Path(tmp)
        for name,ib,ob,udp,udp_only in cases(root):
            if len(sys.argv)>1 and name not in sys.argv[1:]: continue
            try: run_case(root/name,name,ib,ob,udp,udp_only)
            except Exception:
                failures.append(name)
                print(f"[FAIL] {name}",file=sys.stderr)
                traceback.print_exc()
    print("Failed cases: "+(", ".join(failures) or "none"))
    return bool(failures)
if __name__=="__main__":
    sys.exit(main())
