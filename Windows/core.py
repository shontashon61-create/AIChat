"""UI-independent persistence, request building and streaming transport."""
import base64
import copy
import json
import os
import threading
import urllib.error
import urllib.request
import uuid
from pathlib import Path

FORMATS = ['Краткие ответы', 'Ответы с решением', 'Подробные ответы']
SUBJECTS = ['Авто', 'Математика', 'Русский язык', 'Литература', 'Английский язык', 'История', 'География', 'Биология', 'Физика', 'Химия', 'Информатика', 'Обществознание']
DEFAULTS = dict(baseURL='https://positionapi.top/v1', apiKey='', selectedModel='', schoolMode=True,
                schoolSubject='Авто', schoolFormat=FORMATS[0], temperature=0.2, mellstroyMode=True,
                mellWallpaper='Мемы', textbooks='', myStyle='', systemPrompt='Отвечай на русском, по делу.')
PHOTO_RULE = 'Если не уверен минимум на 90%, что точно прочитал это задание, номер, числа и варианты, напиши «Непонятно именно это задание» и укажи нечитаемую часть. Не подменяй её похожим заданием. Не выдумывай измерения без масштаба.'


class APIError(Exception):
    def __init__(self, message, code=0, retryable=False):
        super().__init__(message)
        self.code, self.retryable = code, retryable


def atomic_save(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + '.' + uuid.uuid4().hex + '.tmp')
    try:
        with temporary.open('w', encoding='utf-8') as file:
            json.dump(data, file, ensure_ascii=False)
            file.flush()
            os.fsync(file.fileno())
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def load_json(path, default):
    path = Path(path)
    if not path.exists():
        return copy.deepcopy(default)
    try:
        return json.loads(path.read_text(encoding='utf-8'))
    except (ValueError, OSError) as exc:
        raise ValueError(f'Не удалось прочитать {path.name}. Исходный файл сохранён. {exc}') from exc


def api_url(settings):
    url = settings.get('baseURL', '').strip().rstrip('/') or DEFAULTS['baseURL']
    for suffix in ('/chat/completions', '/models'):
        if url.endswith(suffix):
            url = url[:-len(suffix)]
    from urllib.parse import urlparse
    parsed = urlparse(url)
    if not parsed.hostname or not (parsed.scheme == 'https' or (parsed.scheme == 'http' and parsed.hostname in ('localhost', '127.0.0.1'))):
        raise APIError('Укажи HTTPS Base URL.', 1000)
    return url


def make_prompt(settings):
    parts = [settings.get('systemPrompt', '')]
    if settings.get('schoolMode', True):
        mode = settings.get('schoolFormat', FORMATS[0])
        rules = {
            FORMATS[0]: 'Только номер и готовый ответ. Без решения и объяснений.',
            FORMATS[1]: 'Короткое решение по шагам как в тетради, затем Ответ. Без вступления.',
            FORMATS[2]: 'Объясни правило простыми словами, реши по шагам, затем Ответ.',
        }
        parts += ['Ты школьный помощник для 6 класса.', PHOTO_RULE,
                  'Решай указанные пользователем номера; если номера не указаны — все читаемые задания по порядку фото. Сохраняй исходные номера. Не выдумывай факты и цитаты.',
                  'Предмет: ' + settings.get('schoolSubject', 'Авто'), rules.get(mode, rules[FORMATS[0]])]
        if mode != FORMATS[0]:
            parts.append('Многозначное умножение и деление показывай в моноширинном блоке столбиком со сдвигами по разрядам. Дроби и проценты — по шагам. Не округляй промежуточные десятичные значения.')
        parts.append('Рисуй пометки сам: [[u:подлежащее]], [[ud:сказуемое]], [[dot:дополнение]], [[wave:определение]], [[dash:обстоятельство]], [[circ:буква]], [[hl:слово]], [[box:Ответ]]. Схемы: блок scheme с шагами через ->. Рисунок: блок draw со строками circle x y r, rect x y w h, line x1 y1 x2 y2, arrow x1 y1 x2 y2, text x y "подпись". Координаты 0–100. В блоке free первая строка base предложение, затем q x y "вопрос?", underline x1 y1 x2 y2, arrow и text. Вопрос ставь над нужным словом.')
        if settings.get('textbooks'):
            parts.append('Учебники: ' + settings['textbooks'] + '. Не утверждай, что видел страницу без её фото или текста.')
    return '\n'.join(parts)


def build_messages(settings, history):
    result = [{'role': 'system', 'content': make_prompt(settings)}]
    for message in history[-30:]:
        if message.get('isError') or (message['role'] == 'assistant' and not message.get('content')):
            continue
        content = message.get('content', '')
        if message.get('attachments'):
            content = [{'type': 'text', 'text': content + '\n' + PHOTO_RULE}]
            for attachment in message['attachments']:
                content.append({'type': 'image_url', 'image_url': {'url': f"data:{attachment['mimeType']};base64,{attachment['base64']}"}})
        result.append({'role': message['role'], 'content': content})
    return result


def fetch_models(settings):
    request = urllib.request.Request(api_url(settings) + '/models', headers={'Authorization': 'Bearer ' + settings.get('apiKey', '')})
    with urllib.request.urlopen(request, timeout=30) as response:
        data = json.load(response)
    return sorted(set(item if isinstance(item, str) else item['id'] for item in data['data']))


def parse_event(payload):
    if payload == '[DONE]':
        return '', '', True
    try:
        root = json.loads(payload)
    except ValueError as exc:
        raise APIError('Повреждённый ответ сервера.', 1001) from exc
    if 'error' in root:
        error = root['error']
        if not isinstance(error, dict):
            raise APIError(str(error), 1002)
        try:
            code = int(error.get('code', 1002))
        except (ValueError, TypeError):
            code = 1002
        raise APIError(error.get('message', 'Ошибка потока'), code, code == 429 or 500 <= code <= 599)
    if not isinstance(root.get('choices'), list):
        raise APIError('Неподдерживаемый формат ответа.', 1003)
    if not root['choices']:
        return '', '', False
    choice = root['choices'][0]
    delta = choice.get('delta') or choice.get('message') or {}
    content = delta.get('content') or ''
    thinking = delta.get('reasoning_content') or delta.get('reasoning') or delta.get('thinking') or ''
    if not isinstance(content, str) or not isinstance(thinking, str):
        raise APIError('Неподдерживаемый тип содержимого.', 1003)
    finish = choice.get('finish_reason')
    if finish == 'length':
        error = APIError('Ответ обрезан лимитом модели.', 1005)
        error.partial = (content, thinking)
        raise error
    if finish == 'content_filter':
        raise APIError('Провайдер остановил ответ фильтром.', 1006)
    return content, thinking, bool(finish) or 'message' in choice


def stream(settings, history, cancel, emit, opener=urllib.request.urlopen):
    body = json.dumps(dict(model=settings['selectedModel'], messages=build_messages(settings, history), stream=True,
                           temperature=min(float(settings.get('temperature', .2)), .2) if settings.get('schoolFormat') == FORMATS[0] else float(settings.get('temperature', .2)))).encode()
    request = urllib.request.Request(api_url(settings) + '/chat/completions', data=body,
                                    headers={'Content-Type': 'application/json', 'Accept': 'text/event-stream', 'Authorization': 'Bearer ' + settings.get('apiKey', '')})
    for attempt in range(1, 16):
        if cancel.is_set():
            return
        received = False
        finished = False
        emit('attempt', attempt)
        try:
            with opener(request, timeout=120) as response:
                is_sse = 'text/event-stream' in response.headers.get('Content-Type', '')
                if is_sse:
                    for raw in response:
                        if cancel.is_set():
                            return
                        line = raw.decode('utf-8').strip()
                        if not line.startswith('data:'):
                            continue
                        payload = line[5:].strip()
                        if not payload:
                            continue
                        content, thinking, done = parse_event(payload)
                        if content:
                            received = True
                            emit('content', content)
                        if thinking:
                            emit('thinking', thinking)
                        finished = finished or done
                        if payload == '[DONE]':
                            break
                else:
                    content, thinking, finished = parse_event(response.read().decode('utf-8'))
                    if cancel.is_set():
                        return
                    if content:
                        received = True
                        emit('content', content)
                    if thinking:
                        emit('thinking', thinking)
            if not received:
                raise APIError('Модель не прислала текст ответа.', 1004, True)
            if not finished:
                raise APIError('Поток оборвался. Ответ сохранён не полностью.', 1007, True)
            emit('done', '')
            return
        except urllib.error.HTTPError as error:
            detail = error.read(1200).decode('utf-8', errors='replace')
            failure = APIError(f'HTTP {error.code}: {detail}', error.code, error.code == 429 or 500 <= error.code <= 599)
        except (urllib.error.URLError, TimeoutError, ConnectionError) as error:
            failure = APIError(str(error), -1009, True)
        except APIError as error:
            failure = error
            content, thinking = getattr(error, 'partial', ('', ''))
            if content and not cancel.is_set():
                received = True
                emit('content', content)
            if thinking and not cancel.is_set():
                emit('thinking', thinking)
        except Exception as error:
            failure = APIError(str(error), 1003)
        if cancel.is_set():
            return
        if received or not failure.retryable or attempt == 15:
            emit('error', {'message': str(failure), 'code': failure.code})
            return
        delay = min(8, 2 ** (attempt - 1))
        emit('retry', delay)
        if cancel.wait(delay):
            return


def column_multiply(a, b):
    if not (0 <= a <= 999999999 and 0 <= b <= 999999999):
        raise ValueError('Введи числа от 0 до 999 999 999.')
    width = max(len(str(a * b)), len(str(a)) + 2, len(str(b)) + 2)
    lines = [str(a).rjust(width), '×' + str(b).rjust(width - 1), '─' * width]
    if b >= 10:
        for shift, digit in enumerate(reversed(str(b))):
            lines.append((str(a * int(digit)) + ' ' * shift).rjust(width))
        lines.append('─' * width)
    return '\n'.join(lines + [str(a * b).rjust(width)])
