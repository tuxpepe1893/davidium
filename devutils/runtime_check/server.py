"""Local test pages for the davidium runtime checks. Logs request headers as JSON lines."""
import http.server
import json
import sys

LOG = sys.argv[2]
PAGE = (b"<!doctype html><title>davidium check</title><p>check page</p>"
        b"<script>document.title='js-ran'</script>")


class CheckRequestHandler(http.server.BaseHTTPRequestHandler):
    """HTTP request handler that logs request headers and serves a test page."""

    def do_GET(self): # pylint: disable=invalid-name
        """Handle GET requests by logging headers and returning the test page."""
        with open(LOG, 'a', encoding='utf-8') as log_file:
            log_file.write(json.dumps({'path': self.path, 'headers': dict(self.headers)}) + '\n')
        self.send_response(200)
        self.send_header('Content-Type', 'text/html')
        if self.path.startswith('/coi'):
            self.send_header('Cross-Origin-Opener-Policy', 'same-origin')
            self.send_header('Cross-Origin-Embedder-Policy', 'require-corp')
        self.end_headers()
        self.wfile.write(PAGE)

    def log_message(self, *a): # pylint: disable=arguments-differ
        """Suppress default stderr request logging."""


http.server.ThreadingHTTPServer(('127.0.0.1', int(sys.argv[1])),
                                CheckRequestHandler).serve_forever()
