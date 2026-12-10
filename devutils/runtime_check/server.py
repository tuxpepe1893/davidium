"""Local test pages for the davidium runtime checks. Logs request headers as JSON lines."""
import http.server, json, sys
LOG = sys.argv[2]
PAGE = (b"<!doctype html><title>davidium check</title><p>check page</p>"
        b"<script>document.title='js-ran'</script>")
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open(LOG, 'a', encoding='utf-8') as f:
            f.write(json.dumps({'path': self.path, 'headers': dict(self.headers)}) + '\n')
        self.send_response(200)
        self.send_header('Content-Type', 'text/html')
        if self.path.startswith('/coi'):
            self.send_header('Cross-Origin-Opener-Policy', 'same-origin')
            self.send_header('Cross-Origin-Embedder-Policy', 'require-corp')
        self.end_headers()
        self.wfile.write(PAGE)
    def log_message(self, *a):
        pass
http.server.ThreadingHTTPServer(('127.0.0.1', int(sys.argv[1])), H).serve_forever()
