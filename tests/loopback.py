"""Local core-to-core SOCKS5 interoperability; no production config or public network."""
import json
import pathlib
import socket
import struct
import subprocess
import tempfile
import threading
import time
import urllib.request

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

def start(cfg, root, name, p, procs):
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
        try:
            with socket.create_connection(("127.0.0.1", p), timeout=.2):
                return
        except OSError:
            time.sleep(.1)
    raise RuntimeError("core not ready: "+log.read_text())

def config(p, out):
    return {"inbounds":[{"type":"socks","tag":"local","listen":"127.0.0.1","listen_port":p}],"outbounds":[out],"route":{"final":out["tag"]}}

def main():
    with tempfile.TemporaryDirectory() as tmp, socket.socket() as tcp, socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as udp:
        root=pathlib.Path(tmp)
        tcp.bind(("127.0.0.1",0));tcp.listen();tcp.settimeout(10)
        udp.bind(("127.0.0.1",0));udp.settimeout(10)
        def echo_tcp():
            conn,_=tcp.accept()
            with conn: conn.sendall(exact(conn,4))
        def echo_udp():
            data,a=udp.recvfrom(1024);udp.sendto(data,a)
        procs=[]
        try:
            a,b=port(),port()
            while b==a: b=port()
            start(config(a,{"type":"direct","tag":"direct"}),root,"server",a,procs)
            start(config(b,{"type":"socks","tag":"relay","server":"127.0.0.1","server_port":a,"version":"5"}),root,"client",b,procs)
            threading.Thread(target=echo_tcp,daemon=True).start()
            with connect(b) as c:
                c.sendall(bytes([5,1,0])+addr(tcp.getsockname()[1]));response(c)
                c.sendall(b"ping");assert exact(c,4)==b"ping"
            print("[PASS] SOCKS5 core-to-core TCP echo")
            threading.Thread(target=echo_udp,daemon=True).start()
            with connect(b) as c, socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as u:
                u.bind(("127.0.0.1",0));u.settimeout(5)
                c.sendall(bytes([5,3,0])+addr(u.getsockname()[1]))
                host,p=response(c)
                if host=="0.0.0.0":host="127.0.0.1"
                assert host=="127.0.0.1"
                u.connect((host,p))
                header=bytes([0,0,0])+addr(udp.getsockname()[1])
                u.send(header+b"ping")
                assert u.recv(1024)==header+b"ping"
            print("[PASS] SOCKS5 core-to-core UDP echo")
        finally:
            for proc in reversed(procs):
                proc.terminate()
                try: proc.wait(timeout=5)
                except subprocess.TimeoutExpired: proc.kill();proc.wait()
if __name__=="__main__":
    main()
