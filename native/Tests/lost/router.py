# A pretend home router on this Mac only, for Tests/lost "router". Ways: pmp, upnp (only opens ports for good), behind (its own address is private), refused.
import http.server, re, socket, struct, sys, threading, time
way = sys.argv[1]; ip = '192.168.7.2' if way == 'behind' else '8.8.4.4'; log = []
def pmp():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(('127.0.0.1', 5351))
    while True:
        d, a = s.recvfrom(100)
        if d == b'\0\0': s.sendto(struct.pack('!BBHI', 0, 128, 0, 1) + socket.inet_aton(ip), a)
        elif len(d) == 12 and d[1] == 1: i, e, t = struct.unpack('!HHI', d[4:]); log.append('open' if t else 'close'); s.sendto(struct.pack('!BBHIHHI', 0, 129, 0, 1, i, e, t), a)
def ssdp():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(('127.0.0.1', 1900))
    while True: d, a = s.recvfrom(2000); s.sendto(b'HTTP/1.1 200 OK\r\nST: x\r\nLocation: http://127.0.0.1:47999/desc.xml\r\n\r\n', a)
T = 'urn:schemas-upnp-org:service:WANIPConnection:1'
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def out(self, c, s): b = s.encode(); self.send_response(c); self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self): self.out(200, f'<root><service><serviceType>{T}</serviceType><controlURL>/ctl</controlURL></service></root>')
    def do_POST(self):
        b = self.rfile.read(int(self.headers['Content-Length'])).decode(); act = self.headers['SOAPAction'].strip('"').split('#')[1]; x = ''
        if act == 'GetExternalIPAddress': x = f'<NewExternalIPAddress>{ip}</NewExternalIPAddress>'
        if act == 'AddPortMapping':
            if '<NewLeaseDuration>0<' not in b: return self.out(500, '<errorCode>725</errorCode>')
            assert '<NewInternalClient>127.0.0.1<' in b and '<NewProtocol>UDP<' in b; log.append('open')
        if act == 'DeletePortMapping': log.append('close')
        self.out(200, f'<s:Envelope xmlns:s="x"><s:Body><u:{act}Response>{x}</u:{act}Response></s:Body></s:Envelope>')
if way in ('pmp', 'behind'): threading.Thread(target=pmp, daemon=True).start()
if way == 'upnp': threading.Thread(target=ssdp, daemon=True).start(); threading.Thread(target=http.server.HTTPServer(('127.0.0.1', 47999), H).serve_forever, daemon=True).start()
time.sleep(float(sys.argv[2])); print('router', way, log)
