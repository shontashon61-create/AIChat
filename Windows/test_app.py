import io
import json
import os
import tempfile
import threading
import unittest
import urllib.error
from pathlib import Path
from unittest.mock import patch

if os.name != 'nt':
    os.environ['QT_QPA_PLATFORM'] = 'offscreen'
temporary = tempfile.TemporaryDirectory()
os.environ['AICHAT_DATA_DIR'] = temporary.name

from core import DEFAULTS, FORMATS, APIError, atomic_save, build_messages, stream, column_multiply
from PySide6.QtWidgets import QApplication
from PySide6.QtCore import QUrl
from AIChat import App, STYLE
from rendering import markdown, diagram

app = QApplication.instance() or QApplication([])
app.setStyleSheet(STYLE)


class Response(io.BytesIO):
    def __init__(self, chunks, mime='text/event-stream'):
        super().__init__(chunks.encode())
        self.headers = {'Content-Type': mime}


class Checks(unittest.TestCase):
    def run_stream(self, opener):
        events = []
        stream(dict(DEFAULTS, selectedModel='test'), [{'role': 'user', 'content': '2+2'}], threading.Event(), lambda *e: events.append(e), opener)
        return events

    def test_partial_never_retried(self):
        calls = []
        def opener(*args, **kwargs):
            calls.append(1)
            return Response('data: {"choices":[{"delta":{"content":"partial"}}]}\n')
        events = self.run_stream(opener)
        self.assertEqual(len(calls), 1)
        self.assertEqual(events[-1][1]['code'], 1007)
        self.assertIn(('content', 'partial'), events)

    def test_last_chunk_and_json(self):
        for mime, payload in [('text/event-stream', 'data: {"choices":[{"delta":{"content":"4"},"finish_reason":"stop"}]}\n'), ('application/json', '{"choices":[{"message":{"content":"4"},"finish_reason":"stop"}]}')]:
            events = self.run_stream(lambda *a, **k: Response(payload, mime))
            self.assertIn(('content', '4'), events)
            self.assertEqual(events[-1][0], 'done')

    def test_truncation_retains_last_text(self):
        events = self.run_stream(lambda *a, **k: Response('data: {"choices":[{"delta":{"content":"last"},"finish_reason":"length"}]}\n'))
        self.assertIn(('content', 'last'), events)
        self.assertEqual(events[-1][1]['code'], 1005)

    def test_auth_no_retry(self):
        calls = []
        def opener(*a, **k):
            calls.append(1)
            raise urllib.error.HTTPError('https://example.test', 401, 'unauthorized', {}, io.BytesIO(b'bad key'))
        self.assertEqual(self.run_stream(opener)[-1][1]['code'], 401)
        self.assertEqual(len(calls), 1)

    def test_retry_limit(self):
        calls = []
        class NoDelay:
            def is_set(self): return False
            def wait(self, seconds): return False
        def opener(*a, **k):
            calls.append(1)
            raise urllib.error.HTTPError('https://example.test', 503, 'unavailable', {}, io.BytesIO(b'busy'))
        events = []
        stream(dict(DEFAULTS, selectedModel='test'), [], NoDelay(), lambda *e: events.append(e), opener)
        self.assertEqual(len(calls), 15)
        self.assertEqual(events[-1][0], 'error')

    def test_photo_caption_and_modes(self):
        message = {'role': 'user', 'content': 'Только номер 5', 'attachments': [{'mimeType': 'image/jpeg', 'base64': 'abc'}]}
        body = build_messages(DEFAULTS, [message])
        self.assertEqual(message['content'], 'Только номер 5')
        self.assertIn('Непонятно именно это задание', body[-1]['content'][0]['text'])
        self.assertEqual(len(FORMATS), 3)
        self.assertIn('36 ', column_multiply(12, 34))

    def test_persistence(self):
        path = Path(temporary.name) / 'atomic.json'
        atomic_save(path, {'text': 'Русский'})
        self.assertEqual(json.loads(path.read_text(encoding='utf-8'))['text'], 'Русский')
        self.assertEqual(list(path.parent.glob('*.tmp')), [])

    def test_long_pdf_has_multiple_pages(self):
        from PySide6.QtGui import QTextDocument, QPageSize
        from PySide6.QtPrintSupport import QPrinter
        from PySide6.QtPdf import QPdfDocument
        destination = Path(temporary.name) / 'long-answer.pdf'
        document = QTextDocument()
        document.setPlainText('\n'.join(f'{i}. Проверка длинного ответа без обрезания.' for i in range(400)))
        printer = QPrinter(QPrinter.PrinterMode.HighResolution)
        printer.setOutputFormat(QPrinter.OutputFormat.PdfFormat)
        printer.setOutputFileName(str(destination))
        printer.setPageSize(QPageSize(QPageSize.PageSizeId.A4))
        document.print_(printer)
        pdf = QPdfDocument()
        self.assertEqual(pdf.load(str(destination)), QPdfDocument.Error.None_)
        self.assertGreater(pdf.pageCount(), 1)
        self.assertIn('399.', pdf.getAllText(pdf.pageCount()-1).text())
        pdf.close()

    def test_real_http_transport(self):
        from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
        captured = []
        class Handler(BaseHTTPRequestHandler):
            def do_POST(self):
                captured.append(json.loads(self.rfile.read(int(self.headers['Content-Length']))))
                self.send_response(200)
                self.send_header('Content-Type', 'text/event-stream; charset=utf-8')
                self.end_headers()
                self.wfile.write('data: {"choices":[{"delta":{"reasoning_content":"проверка"}}]}\n\ndata: {"choices":[{"delta":{"content":"Ответ: 4"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n'.encode())
            def log_message(self, *args): pass
        server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            events = []
            stream(dict(DEFAULTS, baseURL=f'http://127.0.0.1:{server.server_port}/v1', selectedModel='fixture'), [{'role': 'user', 'content': '2+2'}], threading.Event(), lambda *e: events.append(e))
            self.assertIn(('content', 'Ответ: 4'), events)
            self.assertIn(('thinking', 'проверка'), events)
            self.assertEqual(events[-1][0], 'done')
            self.assertEqual(captured[0]['messages'][-1]['content'], '2+2')
        finally:
            server.shutdown()
            server.server_close()
            worker.join()

    def test_ui_ownership_edit_cancel_and_render(self):
        window = App()
        window.show()
        first = window.current()
        first['messages'] = [{'id': 'user', 'role': 'user', 'content': 'Подпись', 'attachments': []}, {'id': 'answer', 'role': 'assistant', 'content': ''}]
        window.jobs[first['id']] = ('answer', threading.Event())
        window.new_chat()
        second = window.current()
        window.on_event(first['id'], 'answer', 'content', '42')
        self.assertEqual(second['messages'], [])
        self.assertEqual(first['messages'][1]['content'], '42')
        window.cancel_chat(first['id'])
        window.on_event(first['id'], 'answer', 'content', 'late')
        self.assertEqual(first['messages'][1]['content'], '42')
        window.current_id = first['id']
        window.message_action(QUrl('edit:user'))
        self.assertEqual(window.input.toPlainText(), 'Подпись')
        self.assertEqual(first['messages'], [])
        first['messages'] = [{'id': 'demo', 'role': 'assistant', 'content': '[[ud:спит]]\n\n```scheme\nКлетка -> Ядро\n```'}]
        window.render()
        app.processEvents()
        self.assertIn('data:image/png;base64,', window.view.toHtml())
        screenshot = Path(os.environ.get('TEMP', temporary.name)) / 'opencode' / 'aichat-windows.png'
        screenshot.parent.mkdir(exist_ok=True, parents=True)
        window.grab().save(str(screenshot))
        window.close()


if __name__ == '__main__':
    unittest.main()
