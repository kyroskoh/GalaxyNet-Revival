#!/usr/bin/env python3
"""Galera node health for dbproxy (HAProxy): HTTP 200 on port 9200 when this
node is synced with the cluster (wsrep_local_state 4), 503 otherwise."""
import http.server, subprocess

def synced():
    try:
        out = subprocess.run(["mariadb", "--protocol=socket", "-N", "-B", "-e",
                              "SHOW STATUS LIKE 'wsrep_local_state'"],
                             capture_output=True, text=True, timeout=3).stdout.split()
        return len(out) == 2 and out[1] == "4"
    except Exception:
        return False

class Check(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        ok = synced()
        body = b"synced\n" if ok else b"not synced\n"
        self.send_response(200 if ok else 503)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    do_OPTIONS = do_GET
    def log_message(self, *a):
        pass

http.server.ThreadingHTTPServer(("0.0.0.0", 9200), Check).serve_forever()
