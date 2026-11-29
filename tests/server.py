"""自動探索のテスト用 HTTP サーバー（開発用。ランチャーの動作には不要）

使い方: python3 -I tests/server.py <素材のフォルダ> <ポートA> <ポートB>
  ポートA は 127.0.0.1、ポートB は 127.0.0.2 で受け付ける（別オリジンの iframe を作るため）。

/protected/ 以下は、Referer・User-Agent・cookie がそろっていないと 403 を返す。
"""
import http.server
import os
import sys
import threading

ROOT, PORT_A, PORT_B = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **kw):
        super().__init__(*a, directory=ROOT, **kw)

    def log_message(self, fmt, *args):
        with open(os.path.join(ROOT, 'access.log'), 'a', encoding='utf-8') as f:
            f.write('%s %s ref=%s ua=%s cookie=%s\n' % (
                self.server.server_port, self.path,
                self.headers.get('Referer'), self.headers.get('User-Agent'), self.headers.get('Cookie')))

    def guess_type(self, path):
        if path.endswith('.m3u8'):
            return 'application/vnd.apple.mpegurl'
        if path.endswith('.mpd'):
            return 'application/dash+xml'
        return super().guess_type(path)

    def end_headers(self):
        # 保護されたページを開いたら cookie を配る（セッション cookie と HttpOnly の両方）
        if self.path.startswith('/page_protected.html'):
            self.send_header('Set-Cookie', 'sess=ok; Path=/')
            self.send_header('Set-Cookie', 'hid=ok2; Path=/; HttpOnly; Max-Age=3600')
        self.send_header('Cache-Control', 'no-store')
        super().end_headers()

    def do_GET(self):
        if self.path.startswith('/protected/'):
            ref = self.headers.get('Referer') or ''
            ua = self.headers.get('User-Agent') or ''
            cookie = self.headers.get('Cookie') or ''
            ok = (ref.startswith('http://127.0.0.2:%d/page_protected.html' % PORT_B)
                  and 'Chrome' in ua and 'sess=ok' in cookie and 'hid=ok2' in cookie)
            if not ok:
                self.send_error(403)
                return
        return super().do_GET()


def serve(host, port):
    http.server.ThreadingHTTPServer((host, port), Handler).serve_forever()


threading.Thread(target=serve, args=('127.0.0.1', PORT_A), daemon=True).start()
serve('127.0.0.2', PORT_B)
