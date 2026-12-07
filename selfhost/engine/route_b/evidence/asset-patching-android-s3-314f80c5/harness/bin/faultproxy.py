#!/usr/bin/env python3
# cspell:words faultproxy UPORT hdrs outh
"""faultproxy.py <listen host> <listen port> <upstream host:port> <log.jsonl> <rules.json>

A recording HTTP forwarder that keeps the client's Host header (an S3 presigned URL is signed for it). It logs
method, path (query reduced to its key names), Range, upstream status, Content-Range/Length and bytes sent.
It re-reads <rules.json> on every request: [{"id","match","mode":"truncate"|"corrupt","at":N,"times":N}].
A rule applies to 200/206 responses of GETs whose path contains "match", up to "times" times (default 1).
truncate: sends the headers with the real Content-Length, then only "at" body bytes, and closes the connection.
corrupt: flips one byte at offset "at" and sends the full body (same length).
"""
import http.client, http.server, json, socketserver, sys, threading, time, urllib.parse
LH, LP, UP, LOG, RULES = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
UH, UPORT = UP.split(':'); UPORT = int(UPORT)
lock = threading.Lock(); used = {}
HOP = {'connection', 'keep-alive', 'transfer-encoding', 'proxy-connection', 'upgrade', 'te', 'trailer'}

def rules():
    try:
        return json.load(open(RULES))
    except Exception:
        return []

class H(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def log_message(self, *a): pass
    def handle_one(self):
        n = int(self.headers.get('Content-Length') or 0)
        body = self.rfile.read(n) if n else None
        c = http.client.HTTPConnection(UH, UPORT, timeout=120)
        hdrs = {k: v for k, v in self.headers.items() if k.lower() not in HOP}
        c.request(self.command, self.path, body=body, headers=hdrs)
        r = c.getresponse(); data = r.read()
        u = urllib.parse.urlsplit(self.path)
        fault = None
        if self.command == 'GET' and r.status in (200, 206):
            for rule in rules():
                if rule['match'] in u.path:
                    with lock:
                        k = rule['id']; used[k] = used.get(k, 0) + 1
                        if used[k] <= int(rule.get('times', 1)):
                            fault = rule
                    break
        outh = [(k, v) for k, v in r.getheaders() if k.lower() not in HOP | {'content-length'}]
        sent = len(data); close = False
        if fault and fault['mode'] == 'corrupt':
            b = bytearray(data); i = min(int(fault.get('at', 100)), len(b) - 1); b[i] ^= 0xFF; data = bytes(b)
        self.send_response_only(r.status, r.reason)
        for k, v in outh: self.send_header(k, v)
        self.send_header('Content-Length', str(len(data)))
        if fault and fault['mode'] == 'truncate':
            data = data[:int(fault.get('at', 1000))]; close = True; self.send_header('Connection', 'close')
        self.end_headers()
        if self.command != 'HEAD':
            try: self.wfile.write(data); self.wfile.flush()
            except OSError: pass
        sent = len(data) if self.command != 'HEAD' else 0
        rec = {'t': time.strftime('%H:%M:%S'), 'method': self.command, 'path': u.path, 'query_keys': sorted(urllib.parse.parse_qs(u.query).keys()),
               'host': self.headers.get('Host'), 'range': self.headers.get('Range'), 'status': r.status,
               'content_range': r.getheader('Content-Range'), 'upstream_len': r.getheader('Content-Length'), 'sent': sent,
               'fault': (fault['mode'] + '@' + str(fault.get('at'))) if fault else None}
        with lock, open(LOG, 'a') as f: f.write(json.dumps(rec) + '\n')
        if close: self.close_connection = True
    do_GET = do_HEAD = do_POST = do_PUT = do_DELETE = handle_one

class S(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True; allow_reuse_address = True
S((LH, LP), H).serve_forever()
