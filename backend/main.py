"""Authenticated JSON API for the Flutter phone application."""
import json
import os
import secrets
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit
from trading_bot.engine import Engine

DB_PATH = os.environ.get('TRADING_BOT_DB', os.path.join(os.path.dirname(__file__), 'data', 'trading_bot.sqlite3'))
engine = Engine(DB_PATH)


def load_token() -> str:
    configured = os.environ.get('TRADING_BOT_TOKEN')
    if configured:
        return configured
    path = Path(DB_PATH).parent / 'api_token'
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists():
        descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(descriptor, 'w') as file:
            file.write(secrets.token_urlsafe(32))
    return path.read_text().strip()


class Handler(BaseHTTPRequestHandler):
    api_token = ''

    def log_message(self, format, *args):
        # The phone client polls once per second; keep the terminal readable.
        return

    def _authorized(self) -> bool:
        if not self.api_token:
            self._send(503, {'error': 'API token not initialized'})
            return False
        provided = self.headers.get('X-Bot-Token', '')
        if not secrets.compare_digest(provided, self.api_token):
            self._send(401, {'error': 'Invalid access token'})
            return False
        return True

    def _send(self, status: int, data: dict):
        body = json.dumps(data).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if not self._authorized():
            return
        path = urlsplit(self.path).path
        if path == '/status':
            self._send(200, engine.status())
        elif path == '/health':
            self._send(200, {'ok': True})
        else:
            self._send(404, {'error': 'Not found'})

    def do_POST(self):
        if not self._authorized():
            return
        parsed = urlsplit(self.path)
        try:
            if self.headers.get('Origin'):
                raise ValueError('Browser-origin requests are not allowed')
            length = int(self.headers.get('Content-Length', '0'))
            if length > 65536:
                raise ValueError('Request too large')
            data = json.loads(self.rfile.read(length)) if length else {}
            if parsed.path == '/start':
                query = parse_qs(parsed.query)
                engine.start(data.get('mode', query.get('mode', ['replay'])[0]),
                             data.get('symbol', query.get('symbol', ['BTCUSD'])[0]))
                result = engine.status()
            elif parsed.path == '/stop':
                engine.stop()
                result = engine.status()
            elif parsed.path == '/close':
                result = {'trade': engine.close(), 'status': engine.status()}
            elif parsed.path == '/settings':
                engine.settings(data)
                result = engine.status()
            else:
                self._send(404, {'error': 'Not found'})
                return
            self._send(200, result)
        except (ValueError, RuntimeError) as exc:
            self._send(400, {'error': str(exc)})
        except Exception as exc:
            self._send(500, {'error': str(exc)})


if __name__ == '__main__':
    Handler.api_token = load_token()
    host = os.environ.get('TRADING_BOT_HOST', '127.0.0.1')
    port = int(os.environ.get('TRADING_BOT_PORT', '8765'))
    server = ThreadingHTTPServer((host, port), Handler)
    print(f'Trading Bot API listening on {host}:{port}', flush=True)
    print(f'Phone access token: {Handler.api_token}', flush=True)
    server.serve_forever()
