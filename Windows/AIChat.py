"""AIChat desktop. Qt UI, UUID-bound workers, local chat history."""
import base64
import copy
import datetime
import html
import io
import json
import os
import shutil
import sys
import threading
import urllib.parse
import urllib.request
import uuid
from fractions import Fraction
from pathlib import Path

from PIL import Image, ImageOps
from PySide6.QtCore import Qt, QObject, Signal, QTimer, QUrl, QSize
from PySide6.QtGui import QPixmap, QIcon, QKeySequence, QShortcut, QTextDocument, QPageSize
from PySide6.QtPrintSupport import QPrinter
from PySide6.QtWidgets import (QApplication, QMainWindow, QWidget, QHBoxLayout, QVBoxLayout, QPushButton,
    QLabel, QLineEdit, QComboBox, QTextEdit, QTextBrowser, QListWidget, QListWidgetItem, QSplitter,
    QDialog, QFormLayout, QCheckBox, QDoubleSpinBox, QDialogButtonBox, QFileDialog, QMessageBox,
    QInputDialog, QMenu, QTabWidget, QScrollArea)

from core import DEFAULTS, FORMATS, SUBJECTS, APIError, atomic_save, load_json, fetch_models, stream, column_multiply
from rendering import markdown

RESOURCE_DIR = Path(getattr(sys, '_MEIPASS', Path(__file__).resolve().parent))
DATA_DIR = Path(os.environ.get('AICHAT_DATA_DIR', Path(os.environ.get('LOCALAPPDATA', str(Path.home()))) / 'AIChat'))
STYLE = '''
QWidget {font-family:"Segoe UI";font-size:14px;color:#20242c;background:#ffffff;}
QMainWindow {background:#f5f6f8;}
QPushButton {padding:9px 13px;border:1px solid #dde1e7;border-radius:8px;background:#ffffff;}
QPushButton:hover {background:#fff3e8;border-color:#d45a16;}
QPushButton:disabled {color:#949aa3;background:#f5f6f8;}
QPushButton:focus,QLineEdit:focus,QTextEdit:focus,QComboBox:focus {border:2px solid #d45a16;}
QPushButton#primary {background:#d45a16;color:white;border:0;font-weight:600;}
QLineEdit,QComboBox,QTextEdit {padding:8px;border:1px solid #dde1e7;border-radius:8px;}
QTextBrowser {border:0;padding:16px;selection-background-color:#ffd7b5;}
QListWidget {border:0;background:#f5f6f8;outline:0;}
QListWidget::item {padding:12px;border-radius:6px;}
QListWidget::item:selected {background:#ffe5cf;color:#20242c;}
QLabel#muted {color:#606873;font-size:12px;}
QLabel#title {font-size:24px;font-weight:600;}
QSplitter::handle {background:#dde1e7;}
QTabBar::tab {padding:10px 18px;}
'''


def resource(name):
    bundled = RESOURCE_DIR / 'assets' / name
    if bundled.exists():
        return bundled
    return Path(__file__).resolve().parent.parent / 'AIChat' / 'Assets.xcassets' / {
        'portrait.jpg': 'MellPortrait.imageset', 'reaction.jpg': 'MellReaction.imageset', 'smile.jpg': 'MellSmile.imageset'
    }[name] / name


def button(text, callback, primary=False):
    result = QPushButton(text)
    result.clicked.connect(callback)
    if primary:
        result.setObjectName('primary')
    return result


class WorkerSignals(QObject):
    event = Signal(str, str, str, object)
    models = Signal(object, str)
    mesh = Signal(object, str)


class App(QMainWindow):
    def __init__(self):
        super().__init__()
        self.setWindowTitle('AIChat · Для учёбы')
        self.resize(1180, 820)
        self.setMinimumSize(780, 560)
        DATA_DIR.mkdir(parents=True, exist_ok=True)
        self.settings_path, self.chats_path = DATA_DIR / 'settings.json', DATA_DIR / 'chats.json'
        self.migrate_legacy()
        self.settings = dict(DEFAULTS)
        errors = []
        try:
            self.settings.update(load_json(self.settings_path, {}))
        except ValueError as exc:
            errors.append(str(exc))
            shutil.copy2(self.settings_path, self.settings_path.with_suffix('.recovery.json'))
        if self.settings.get('schoolFormat') not in FORMATS:
            self.settings['schoolFormat'] = FORMATS[0]
        try:
            self.chats = load_json(self.chats_path, [])
            if not isinstance(self.chats, list) or any(not isinstance(c, dict) or not isinstance(c.get('messages'), list) for c in self.chats):
                raise ValueError('Неизвестный формат истории. Исходный файл сохранён.')
        except ValueError as exc:
            errors.append(str(exc))
            shutil.copy2(self.chats_path, self.chats_path.with_name('chats-recovery-' + uuid.uuid4().hex + '.json'))
            self.chats = []
        for chat in self.chats:
            chat.setdefault('id', uuid.uuid4().hex)
            chat.setdefault('createdAt', datetime.datetime.now().isoformat())
            for message in chat['messages']:
                message.setdefault('id', uuid.uuid4().hex)
        self.current_id = self.chats[0]['id'] if self.chats else None
        self.attachments = []
        self.jobs = {}
        self.collapsed_reasoning = set()
        self.speaker = None
        self.render_pending = False
        self.signals = WorkerSignals()
        self.signals.event.connect(self.on_event)
        self.signals.models.connect(self.on_models)
        self.signals.mesh.connect(self.on_mesh)
        self.save_timer = QTimer(self)
        self.save_timer.setSingleShot(True)
        self.save_timer.setInterval(350)
        self.save_timer.timeout.connect(self.persist)
        self.build_ui()
        if not self.chats:
            self.new_chat()
        self.refresh_history()
        if errors:
            QTimer.singleShot(0, lambda: QMessageBox.warning(self, 'Восстановление данных', '\n'.join(errors)))

    def migrate_legacy(self):
        old_dir = Path(sys.executable).parent if getattr(sys, 'frozen', False) else Path(__file__).parent
        for name in ('settings.json', 'chats.json'):
            old, new = old_dir / name, DATA_DIR / name
            if old.exists() and not new.exists() and old.resolve() != new.resolve():
                shutil.copy2(old, new)

    def persist(self):
        try:
            atomic_save(self.chats_path, self.chats)
            atomic_save(self.settings_path, self.settings)
        except OSError as exc:
            self.status.setText('История не сохранена: ' + str(exc))

    def current(self):
        return next((c for c in self.chats if c['id'] == self.current_id), None)

    def build_ui(self):
        split = QSplitter()
        self.setCentralWidget(split)
        sidebar = QWidget()
        sidebar.setMinimumWidth(210)
        left = QVBoxLayout(sidebar)
        left.setContentsMargins(16, 20, 16, 16)
        brand = QHBoxLayout()
        avatar = QLabel()
        self.avatar = avatar
        avatar.setVisible(self.settings.get('mellstroyMode', True))
        avatar.setPixmap(QPixmap(str(resource('portrait.jpg'))).scaled(44, 44, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation))
        brand.addWidget(avatar)
        name = QLabel('AIChat')
        name.setObjectName('title')
        brand.addWidget(name)
        brand.addStretch()
        left.addLayout(brand)
        left.addWidget(button('Новый чат', self.new_chat, True))
        self.search = QLineEdit()
        self.search.setPlaceholderText('Найти в истории')
        self.search.textChanged.connect(self.refresh_history)
        left.addWidget(self.search)
        self.history = QListWidget()
        self.history.itemClicked.connect(self.select_chat)
        self.history.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.history.customContextMenuRequested.connect(self.history_menu)
        left.addWidget(self.history, 1)
        left.addWidget(button('Для учёбы', self.open_tools))
        left.addWidget(button('Дневник МЭШ', self.open_mesh))
        left.addWidget(button('Настройки', self.open_settings))
        split.addWidget(sidebar)
        pane = QWidget()
        right = QVBoxLayout(pane)
        right.setContentsMargins(22, 18, 22, 18)
        header = QHBoxLayout()
        self.title = QLabel('Новый чат')
        self.title.setObjectName('title')
        header.addWidget(self.title, 1)
        self.model = QComboBox()
        self.model.setEditable(True)
        self.model.setMinimumWidth(240)
        self.model.addItem(self.settings.get('selectedModel', ''))
        self.model.currentTextChanged.connect(lambda value: self.settings.update(selectedModel=value))
        header.addWidget(self.model)
        header.addWidget(button('Обновить модели', self.load_models))
        right.addLayout(header)
        self.status = QLabel('Фото, задача или вопрос — начни здесь.')
        self.status.setObjectName('muted')
        right.addWidget(self.status)
        self.view = QTextBrowser()
        self.view.setOpenExternalLinks(False)
        self.view.anchorClicked.connect(self.message_action)
        right.addWidget(self.view, 1)
        options = QHBoxLayout()
        self.subject = QComboBox()
        self.subject.addItems(SUBJECTS)
        self.subject.setCurrentText(self.settings.get('schoolSubject', 'Авто'))
        self.subject.currentTextChanged.connect(lambda value: self.settings.update(schoolSubject=value))
        options.addWidget(self.subject)
        self.mode = QComboBox()
        self.mode.addItems(FORMATS)
        self.mode.setCurrentText(self.settings['schoolFormat'])
        self.mode.currentTextChanged.connect(lambda value: self.settings.update(schoolFormat=value))
        options.addWidget(self.mode)
        options.addStretch()
        options.addWidget(button('Экспорт чата', self.export_chat))
        right.addLayout(options)
        self.attached = QLabel('')
        self.attached.setContextMenuPolicy(Qt.ContextMenuPolicy.CustomContextMenu)
        self.attached.customContextMenuRequested.connect(self.remove_attachment)
        right.addWidget(self.attached)
        composer = QHBoxLayout()
        composer.addWidget(button('Фото', self.attach))
        self.input = QTextEdit()
        self.input.setPlaceholderText('Напиши задание или прикрепи фото…   Ctrl+Enter — отправить')
        self.input.setMaximumHeight(110)
        composer.addWidget(self.input, 1)
        self.send_button = button('Отправить', self.send, True)
        composer.addWidget(self.send_button)
        self.stop_button = button('Стоп', self.stop)
        self.stop_button.setEnabled(False)
        composer.addWidget(self.stop_button)
        right.addLayout(composer)
        split.addWidget(pane)
        split.setSizes([240, 940])
        QShortcut(QKeySequence('Ctrl+Return'), self, activated=self.send)
        QShortcut(QKeySequence('Ctrl+N'), self, activated=self.new_chat)
        QShortcut(QKeySequence('Escape'), self, activated=self.stop)

    def new_chat(self):
        self.save_draft()
        chat = dict(id=uuid.uuid4().hex, title='Новый чат', messages=[], createdAt=datetime.datetime.now().isoformat(), isPinned=False)
        self.chats.insert(0, chat)
        self.current_id = chat['id']
        self.restore_draft()
        self.refresh_history()
        self.persist()

    def save_draft(self):
        if self.current() and hasattr(self, 'input'):
            self.current()['draft'] = self.input.toPlainText()
            self.current()['draftAttachments'] = self.attachments

    def restore_draft(self):
        chat = self.current() or {}
        self.input.setPlainText(chat.get('draft', ''))
        self.attachments = chat.get('draftAttachments', [])
        self.update_attachments()

    def refresh_history(self):
        self.history.clear()
        query = self.search.text().lower()
        for chat in sorted(self.chats, key=lambda c: not c.get('isPinned', False)):
            if query and query not in (chat.get('title', '') + ' '.join(m.get('content', '') for m in chat['messages'])).lower():
                continue
            item = QListWidgetItem(('📌 ' if chat.get('isPinned') else '') + chat.get('title', 'Чат'))
            item.setData(Qt.ItemDataRole.UserRole, chat['id'])
            self.history.addItem(item)
            if chat['id'] == self.current_id:
                self.history.setCurrentItem(item)
        self.render()

    def select_chat(self, item):
        self.save_draft()
        self.current_id = item.data(Qt.ItemDataRole.UserRole)
        self.restore_draft()
        self.render()

    def history_menu(self, point):
        item = self.history.itemAt(point)
        if not item:
            return
        chat = next(c for c in self.chats if c['id'] == item.data(Qt.ItemDataRole.UserRole))
        menu = QMenu(self)
        rename = menu.addAction('Переименовать')
        pin = menu.addAction('Открепить' if chat.get('isPinned') else 'Закрепить')
        delete = menu.addAction('Удалить')
        chosen = menu.exec(self.history.mapToGlobal(point))
        if chosen == rename:
            text, ok = QInputDialog.getText(self, 'Название чата', 'Название', text=chat['title'])
            if ok and text.strip():
                chat['title'] = text.strip()
        elif chosen == pin:
            chat['isPinned'] = not chat.get('isPinned', False)
        elif chosen == delete:
            self.cancel_chat(chat['id'])
            self.chats.remove(chat)
            if chat['id'] == self.current_id:
                self.current_id = self.chats[0]['id'] if self.chats else None
                if not self.chats:
                    self.new_chat()
                self.restore_draft()
        self.persist()
        self.refresh_history()

    def render(self):
        self.render_pending = False
        chat = self.current()
        if not chat:
            return
        bar = self.view.verticalScrollBar()
        bottom, old = bar.maximum() - bar.value() < 36, bar.value()
        self.title.setText(chat['title'])
        self.send_button.setEnabled(chat['id'] not in self.jobs)
        self.stop_button.setEnabled(chat['id'] in self.jobs)
        output = ['<html><body style="font-family:Segoe UI;font-size:11pt;color:#20242c">']
        if not chat['messages']:
            image = resource('portrait.jpg').as_uri()
            if self.settings.get('mellstroyMode', True):
                output.append(f'<p align="center"><img src="{image}" width="86" height="86"></p>')
            output.append('<h2 align="center">Что разберём сегодня?</h2><p align="center">Фото задания, пример или тема урока.<br>Выбери краткий ответ, решение или подробное объяснение.</p>')
        for message in chat['messages']:
            user = message['role'] == 'user'
            label = 'Ты' if user else 'Помощник'
            output.append(f'<p style="color:#606873"><b>{label}</b> {html.escape(message.get("model", ""))}</p>')
            for index, attachment in enumerate(message.get('attachments', [])):
                output.append(f'<a href="photo:{message["id"]}:{index}"><img width="130" src="data:{attachment["mimeType"]};base64,{attachment["base64"]}"></a> ')
            if message.get('thinking'):
                output.append(f'<p><a href="thinking:{message["id"]}">Раздумывание · свернуть / раскрыть</a></p>')
                if message['id'] not in self.collapsed_reasoning:
                    output.append('<p style="color:#606873">' + html.escape(message['thinking']).replace('\n', '<br>') + '</p>')
            output.append('<p>' + html.escape(message.get('content', '')).replace('\n', '<br>') + '</p>' if user else markdown(message.get('content', '') or '…'))
            if message.get('isError'):
                output.append(f'<p style="color:#b92b36">Ошибка {message.get("errorCode", 0)} · {html.escape(message.get("errorMessage", "Ответ не завершён"))}</p>')
            actions = [('copy', 'Копировать'), ('edit' if user else 'retry', 'Изменить' if user else 'Повторить'), ('delete', 'Удалить')]
            if not user:
                actions.insert(1, ('speak', 'Озвучить'))
            output.append('<p>' + ' &nbsp; '.join(f'<a style="color:#9e4512" href="{action}:{message["id"]}">{label}</a>' for action, label in actions) + '</p><hr>')
        output.append('</body></html>')
        self.view.setHtml(''.join(output))
        bar.setValue(bar.maximum() if bottom else old)

    def message_action(self, url):
        parts = url.toString().split(':')
        if len(parts) < 2 or not self.current():
            return
        action, mid = parts[:2]
        message = next((m for m in self.current()['messages'] if m['id'] == mid), None)
        if message is None:
            return
        if action == 'copy':
            QApplication.clipboard().setText(message.get('content', ''))
        elif action == 'thinking':
            if mid in self.collapsed_reasoning:
                self.collapsed_reasoning.remove(mid)
            else:
                self.collapsed_reasoning.add(mid)
            self.render()
        elif action == 'speak':
            from PySide6.QtTextToSpeech import QTextToSpeech
            if self.speaker is None:
                self.speaker = QTextToSpeech(self)
                russian = next((v for v in self.speaker.availableVoices() if v.locale().name().startswith('ru')), None)
                if russian:
                    self.speaker.setVoice(russian)
            if self.speaker.state() == QTextToSpeech.State.Speaking:
                self.speaker.stop()
            else:
                self.speaker.say(message.get('content', ''))
        elif action == 'photo':
            attachment = message['attachments'][int(parts[2])]
            dialog = QDialog(self)
            dialog.setWindowTitle('Фото задания')
            dialog.resize(850, 800)
            layout = QVBoxLayout(dialog)
            scroll = QScrollArea()
            label = QLabel()
            pixmap = QPixmap()
            pixmap.loadFromData(base64.b64decode(attachment['base64']))
            label.setPixmap(pixmap)
            scroll.setWidget(label)
            layout.addWidget(scroll)
            dialog.exec()
        else:
            self.cancel_chat(self.current_id)
            index = self.current()['messages'].index(message)
            if action == 'delete':
                self.current()['messages'].remove(message)
            elif action == 'edit':
                self.input.setPlainText(message['content'])
                self.attachments = copy.deepcopy(message.get('attachments', []))
                del self.current()['messages'][index:]
                self.update_attachments()
            elif action == 'retry':
                del self.current()['messages'][index:]
                self.start_reply()
            self.persist()
            self.render()

    def attach(self):
        paths, _ = QFileDialog.getOpenFileNames(self, 'Фото задания', '', 'Фото (*.jpg *.jpeg *.png *.webp *.bmp)')
        try:
            for path in paths:
                if len(self.attachments) >= 5:
                    raise ValueError('Максимум 5 фото в одном сообщении.')
                if Path(path).stat().st_size > 15_000_000:
                    raise ValueError('Фото больше 15 МБ.')
                with Image.open(path) as source:
                    image = ImageOps.exif_transpose(source).convert('RGB')
                    image.thumbnail((2048, 2048))
                    buffer = io.BytesIO()
                    image.save(buffer, format='JPEG', quality=88)
                self.attachments.append(dict(id=uuid.uuid4().hex, kind='image', fileName=Path(path).name, mimeType='image/jpeg', base64=base64.b64encode(buffer.getvalue()).decode()))
        except Exception as exc:
            QMessageBox.warning(self, 'Фото', str(exc))
        self.update_attachments()

    def update_attachments(self):
        self.attached.setText('Прикреплено: ' + ', '.join(a['fileName'] for a in self.attachments) if self.attachments else '')

    def remove_attachment(self, point):
        menu = QMenu(self)
        actions = {menu.addAction('Убрать ' + a['fileName']): i for i, a in enumerate(self.attachments)}
        selected = menu.exec(self.attached.mapToGlobal(point))
        if selected in actions:
            self.attachments.pop(actions[selected])
            self.update_attachments()

    def send(self):
        if self.current_id in self.jobs:
            return
        content = self.input.toPlainText().strip()
        if not content and not self.attachments:
            return
        if not self.model.currentText().strip():
            QMessageBox.information(self, 'Выбери модель', 'Обнови список моделей или введи точный ID модели сверху.')
            return
        self.settings['selectedModel'] = self.model.currentText().strip()
        chat = self.current()
        message = dict(id=uuid.uuid4().hex, role='user', content=content or 'Реши задание с фото', attachments=copy.deepcopy(self.attachments), createdAt=datetime.datetime.now().isoformat())
        chat['messages'].append(message)
        if chat['title'] == 'Новый чат':
            chat['title'] = (content or 'Фото задания')[:40]
        self.input.clear()
        self.attachments = []
        chat['draft'], chat['draftAttachments'] = '', []
        self.update_attachments()
        self.start_reply()
        self.refresh_history()

    def start_reply(self):
        chat = self.current()
        if not chat or not chat['messages'] or chat['messages'][-1]['role'] != 'user':
            return
        history = copy.deepcopy(chat['messages'])
        settings = copy.deepcopy(self.settings)
        message = dict(id=uuid.uuid4().hex, role='assistant', content='', thinking='', model=settings['selectedModel'], createdAt=datetime.datetime.now().isoformat())
        chat['messages'].append(message)
        cancel = threading.Event()
        cid, mid = chat['id'], message['id']
        self.jobs[cid] = (mid, cancel)
        self.persist()
        emit = lambda kind, value: self.signals.event.emit(cid, mid, kind, value)
        def work():
            try:
                stream(settings, history, cancel, emit)
            except Exception as exc:
                emit('error', {'message': str(exc), 'code': getattr(exc, 'code', 1000)})
        threading.Thread(target=work, daemon=True).start()
        self.render()

    def on_event(self, cid, mid, kind, value):
        if cid not in self.jobs or self.jobs[cid][0] != mid:
            return
        chat = next((c for c in self.chats if c['id'] == cid), None)
        message = next((m for m in chat['messages'] if m['id'] == mid), None) if chat else None
        if message is None:
            return
        if kind in ('content', 'thinking'):
            message[kind] = message.get(kind, '') + value
        elif kind == 'attempt':
            if value > 1:
                message['thinking'] = ''
            if cid == self.current_id:
                self.status.setText('Получаю ответ…' if value == 1 else f'Попытка {value}/15')
        elif kind == 'retry' and cid == self.current_id:
            self.status.setText(f'Сервер недоступен. Повтор через {value} с…')
        elif kind == 'done':
            del self.jobs[cid]
            self.status.setText('Ответ сохранён.')
        elif kind == 'error':
            message.update(isError=True, errorCode=value['code'], errorMessage=value['message'])
            if not message['content']:
                message['content'] = value['message']
            del self.jobs[cid]
            self.status.setText('Запрос завершился ошибкой. Частичный ответ сохранён.')
        self.save_timer.start()
        if cid == self.current_id and not self.render_pending:
            self.render_pending = True
            QTimer.singleShot(80, self.render)

    def cancel_chat(self, cid):
        job = self.jobs.pop(cid, None)
        if job:
            mid, cancel = job
            cancel.set()
            chat = next((c for c in self.chats if c['id'] == cid), None)
            message = next((m for m in chat['messages'] if m['id'] == mid), None) if chat else None
            if message:
                message.update(isError=True, errorCode=-999, errorMessage='Генерация остановлена.')
                message['content'] = message.get('content') or 'Генерация остановлена.'

    def stop(self):
        if self.speaker:
            self.speaker.stop()
        self.cancel_chat(self.current_id)
        self.status.setText('Генерация остановлена.')
        self.persist()
        self.render()

    def load_models(self):
        self.status.setText('Загружаю модели…')
        settings = copy.deepcopy(self.settings)
        def work():
            try:
                self.signals.models.emit(fetch_models(settings), '')
            except Exception as exc:
                self.signals.models.emit([], str(exc))
        threading.Thread(target=work, daemon=True).start()

    def on_models(self, models, error):
        if error:
            self.status.setText('Не удалось загрузить модели: ' + error)
            return
        selected = self.model.currentText()
        self.model.blockSignals(True)
        self.model.clear()
        self.model.addItems(models)
        if selected:
            self.model.setCurrentText(selected)
        self.model.blockSignals(False)
        self.settings['selectedModel'] = self.model.currentText()
        self.status.setText(f'Доступно моделей: {len(models)}')
        self.persist()

    def open_settings(self):
        dialog = QDialog(self)
        dialog.setWindowTitle('Настройки')
        dialog.resize(580, 540)
        form = QFormLayout(dialog)
        fields = {}
        for key, label in [('baseURL', 'API Base URL'), ('apiKey', 'API-ключ'), ('textbooks', 'Учебники'), ('systemPrompt', 'Системная инструкция')]:
            field = QLineEdit(str(self.settings.get(key, '')))
            if key == 'apiKey':
                field.setEchoMode(QLineEdit.EchoMode.Password)
            fields[key] = field
            form.addRow(label, field)
        school = QCheckBox('Школьный режим, 6 класс')
        school.setChecked(self.settings.get('schoolMode', True))
        form.addRow(school)
        mell = QCheckBox('Фотоаватар Меллстроя')
        mell.setChecked(self.settings.get('mellstroyMode', True))
        form.addRow(mell)
        temperature = QDoubleSpinBox()
        temperature.setRange(0, 2)
        temperature.setSingleStep(.1)
        temperature.setValue(self.settings.get('temperature', .2))
        form.addRow('Температура', temperature)
        note = QLabel('История хранится в ' + str(DATA_DIR) + '\nКраткие ответы используют температуру не выше 0,2.')
        note.setWordWrap(True)
        form.addRow(note)
        actions = QDialogButtonBox(QDialogButtonBox.StandardButton.Save | QDialogButtonBox.StandardButton.Cancel)
        actions.accepted.connect(dialog.accept)
        actions.rejected.connect(dialog.reject)
        form.addRow(actions)
        if dialog.exec():
            self.settings.update({key: value.text().strip() for key, value in fields.items()})
            self.settings.update(schoolMode=school.isChecked(), mellstroyMode=mell.isChecked(), temperature=temperature.value())
            self.avatar.setVisible(mell.isChecked())
            self.persist()
            self.render()

    def export_chat(self):
        if not self.current():
            return
        path, selected = QFileDialog.getSaveFileName(self, 'Экспорт чата', self.current()['title'] + '.pdf', 'PDF (*.pdf);;Текст (*.txt);;История JSON (*.json)')
        if not path:
            return
        try:
            if path.lower().endswith('.json'):
                atomic_save(path, self.current())
            elif path.lower().endswith('.txt'):
                Path(path).write_text('\n\n'.join(('Ты: ' if m['role'] == 'user' else 'Помощник: ') + m['content'] for m in self.current()['messages']), encoding='utf-8')
            else:
                printer = QPrinter(QPrinter.PrinterMode.HighResolution)
                printer.setOutputFormat(QPrinter.OutputFormat.PdfFormat)
                printer.setOutputFileName(path)
                printer.setPageSize(QPageSize(QPageSize.PageSizeId.A4))
                self.view.document().print_(printer)
            self.status.setText('Экспорт сохранён: ' + path)
        except Exception as exc:
            QMessageBox.warning(self, 'Экспорт', str(exc))

    def open_tools(self):
        dialog = QDialog(self)
        dialog.setWindowTitle('Для учёбы')
        dialog.resize(720, 720)
        layout = QVBoxLayout(dialog)
        tabs = QTabWidget()
        layout.addWidget(tabs)
        calc = QWidget()
        form = QFormLayout(calc)
        operation = QComboBox()
        operation.addItems(['Умножение в столбик', 'Деление с остатком', 'Сложение дробей', 'Умножение дробей', 'Процент от числа', 'Средний балл'])
        x, y = QLineEdit(), QLineEdit()
        x.setPlaceholderText('Число, дробь 1/2 или оценки 4 5 3')
        y.setPlaceholderText('Второе число, дробь или процент')
        out = QTextBrowser()
        form.addRow(operation)
        form.addRow('Первое', x)
        form.addRow('Второе', y)
        form.addRow(out)
        def calculate():
            try:
                kind = operation.currentIndex()
                if kind == 0:
                    answer = column_multiply(int(x.text()), int(y.text()))
                elif kind == 1:
                    a, b = int(x.text()), int(y.text())
                    q, r = divmod(a, b)
                    answer = f'{a} ÷ {b} = {q}, остаток {r}\nПроверка: {b} × {q} + {r} = {a}'
                elif kind in (2, 3):
                    a, b = Fraction(x.text()), Fraction(y.text())
                    if kind == 2:
                        import math
                        denominator = math.lcm(a.denominator, b.denominator)
                        answer = f'Общий знаменатель: {denominator}\n{a.numerator * (denominator // a.denominator)}/{denominator} + {b.numerator * (denominator // b.denominator)}/{denominator}\nОтвет: {a+b}'
                    else:
                        answer = f'({a.numerator} × {b.numerator}) / ({a.denominator} × {b.denominator})\nОтвет: {a*b}'
                elif kind == 4:
                    from decimal import Decimal
                    a, b = Decimal(x.text().replace(',', '.')), Decimal(y.text().replace(',', '.'))
                    answer = f'{a} × {b} = {a*b}\n{a*b} ÷ 100 = {a*b/100}'
                else:
                    grades = [int(g) for g in x.text().replace(',', ' ').split()]
                    if not grades or any(g not in range(2, 6) for g in grades):
                        raise ValueError('Введи оценки от 2 до 5 через пробел.')
                    answer = f'Средний балл: {sum(grades)/len(grades):.2f}\nБез учёта весов. Четвертную выставляет учитель.'
                out.setPlainText(answer)
                out.setFontFamily('Consolas')
            except Exception as exc:
                out.setPlainText('Проверь числа: ' + str(exc))
        form.addRow(button('Посчитать', calculate, True))
        tabs.addTab(calc, 'Калькуляторы')
        tools = QWidget()
        form = QFormLayout(tools)
        task = QComboBox()
        task.addItems(['Объяснить условие', 'Переписать проще', 'Проверить сочинение', 'Сочинение', 'Презентация', 'Фото тетради в текст'])
        text = QTextEdit()
        text.setPlaceholderText('Вставь текст или напиши тему. Для фото оставь поле пустым.')
        form.addRow(task)
        form.addRow(text)
        def prepare():
            prompts = ['Объясни условие простыми словами: что дано и что найти. Не решай.', 'Перепиши простыми словами для 6 класса, сохрани все числа и факты.', 'Проверь сочинение: перечисли ошибки и дай исправленный текст.', 'Напиши план и сочинение 150–200 слов для 6 класса на тему:', 'Подготовь 5 слайдов: заголовок, 3 конкретных тезиса и заметка выступающему. Тема:', 'Перепиши фото тетради по строкам, сохрани числа и формулы. Нечитаемое пометь «Непонятно именно это задание».']
            self.new_chat()
            self.input.setPlainText(prompts[task.currentIndex()] + '\n' + text.toPlainText())
            dialog.accept()
        form.addRow(button('Открыть в чате', prepare, True))
        form.addRow(button('Фото страниц в PDF', self.photos_pdf))
        tabs.addTab(tools, 'Текст и фото')
        archive = QTextBrowser()
        entries = []
        for chat in self.chats:
            for message in chat['messages']:
                if message['role'] == 'assistant' and not message.get('isError') and message.get('content'):
                    entries.append('<h3>' + html.escape(chat['title']) + '</h3>' + markdown(message['content']))
        archive.setHtml(''.join(entries) or '<p>Завершённые ответы появятся здесь.</p>')
        tabs.addTab(archive, 'Архив решений')
        dialog.exec()

    def photos_pdf(self):
        paths, _ = QFileDialog.getOpenFileNames(self, 'Страницы по порядку', '', 'Фото (*.jpg *.jpeg *.png *.webp)')
        if not paths:
            return
        destination, _ = QFileDialog.getSaveFileName(self, 'Сохранить PDF', 'Учебник.pdf', 'PDF (*.pdf)')
        if not destination:
            return
        images = []
        try:
            for path in paths:
                with Image.open(path) as image:
                    images.append(ImageOps.exif_transpose(image).convert('RGB'))
            images[0].save(destination, 'PDF', save_all=True, append_images=images[1:], resolution=150)
            QMessageBox.information(self, 'PDF', f'Сохранено страниц: {len(images)}')
        except Exception as exc:
            QMessageBox.warning(self, 'PDF', str(exc))
        finally:
            for image in images:
                image.close()

    def open_mesh(self):
        from PySide6.QtWebEngineWidgets import QWebEngineView
        from PySide6.QtWebEngineCore import QWebEngineProfile, QWebEnginePage
        dialog = QDialog(self)
        dialog.setWindowTitle('Дневник МЭШ')
        dialog.resize(1120, 820)
        layout = QVBoxLayout(dialog)
        self.mesh_status = QLabel('Войди на сайте. Затем нажми «Загрузить домашку».')
        self.mesh_status.setWordWrap(True)
        layout.addWidget(self.mesh_status)
        controls = QHBoxLayout()
        self.mesh_student = QComboBox()
        controls.addWidget(self.mesh_student, 1)
        controls.addWidget(button('Загрузить домашку', self.fetch_mesh))
        controls.addWidget(button('Выйти', self.logout_mesh))
        layout.addLayout(controls)
        tabs = QTabWidget()
        browser = QWebEngineView()
        if not hasattr(self, 'mesh_profile'):
            self.mesh_profile = QWebEngineProfile('AIChatMESH', self)
            self.mesh_profile.setPersistentStoragePath(str(DATA_DIR / 'mesh-browser'))
            self.mesh_profile.setCachePath(str(DATA_DIR / 'mesh-cache'))
            self.mesh_profile.cookieStore().cookieAdded.connect(self.capture_cookie)
            self.mesh_token = ''
        page = QWebEnginePage(self.mesh_profile, browser)
        browser.setPage(page)
        browser.setUrl(QUrl('https://school.mos.ru'))
        tabs.addTab(browser, 'Сайт МЭШ')
        self.mesh_homework = QTextBrowser()
        self.mesh_homework.setOpenExternalLinks(False)
        self.mesh_homework.anchorClicked.connect(lambda url: (browser.setUrl(url), tabs.setCurrentIndex(0)))
        tabs.addTab(self.mesh_homework, 'Домашка и расписание')
        layout.addWidget(tabs)
        self.mesh_profile.cookieStore().loadAllCookies()
        dialog.exec()
        browser.setPage(QWebEnginePage(browser))
        page.deleteLater()
        self.mesh_status = None

    def capture_cookie(self, cookie):
        domain = cookie.domain().lstrip('.')
        if bytes(cookie.name()) == b'aupd_token' and (domain == 'mos.ru' or domain.endswith('.mos.ru')):
            self.mesh_token = bytes(cookie.value()).decode()
            if getattr(self, 'mesh_status', None):
                self.mesh_status.setText('Токен входа получен. Нажми «Загрузить домашку».')

    def logout_mesh(self):
        self.mesh_token = ''
        self.mesh_profile.cookieStore().deleteAllCookies()
        self.mesh_profile.clearHttpCache()
        self.mesh_student.clear()
        self.mesh_homework.clear()
        self.mesh_status.setText('Выполнен выход. Обнови сайт для нового входа.')

    def fetch_mesh(self):
        token = self.mesh_token
        if not token:
            self.mesh_status.setText('Сначала заверши вход на сайте и дождись открытия дневника.')
            return
        selected = self.mesh_student.currentData()
        self.mesh_status.setText('Загружаю профиль и задания…')
        def work():
            try:
                headers = {'Authorization': 'Bearer ' + token, 'Cookie': 'aupd_token=' + token, 'X-mes-subsystem': 'familyweb'}
                def get(path):
                    request = urllib.request.Request('https://school.mos.ru' + path, headers=headers)
                    with urllib.request.urlopen(request, timeout=30) as response:
                        return json.load(response)
                profile = get('/api/family/web/v1/profile')
                children = profile.get('children', [])
                students = [(str(c.get('contingent_guid') or c.get('person_id') or ''), ' '.join(str(c.get(k) or '') for k in ('last_name', 'first_name', 'class_name')).strip()) for c in children]
                students = [s for s in students if s[0]]
                person = selected or (students[0][0] if len(students) == 1 else '')
                events = []
                if person:
                    headers['Profile-Id'] = str(profile.get('profile', {}).get('id', ''))
                    headers['Profile-Type'] = profile.get('profile', {}).get('type', 'student')
                    today = datetime.date.today()
                    query = urllib.parse.urlencode(dict(person_ids=person, begin_date=today.isoformat(), end_date=(today+datetime.timedelta(days=6)).isoformat(), expand='homework,marks'))
                    events = get('/api/eventcalendar/v1/api/events?' + query)
                    if isinstance(events, dict):
                        events = events.get('response', events.get('events', events.get('data')))
                    if not isinstance(events, list):
                        raise ValueError('МЭШ изменил формат расписания. Используй вкладку сайта.')
                self.signals.mesh.emit(dict(students=students, person=person, events=events, token=token), '')
            except Exception as exc:
                self.signals.mesh.emit({'token': token}, str(exc))
        threading.Thread(target=work, daemon=True).start()

    def on_mesh(self, data, error):
        if not getattr(self, 'mesh_status', None) or data['token'] != self.mesh_token:
            return
        if error:
            self.mesh_status.setText('МЭШ: ' + error)
            return
        self.mesh_student.clear()
        for sid, name in data['students']:
            self.mesh_student.addItem(name or sid, sid)
        if data['person']:
            self.mesh_student.setCurrentIndex(self.mesh_student.findData(data['person']))
        self.mesh_status.setText('Загружено событий: ' + str(len(data['events'])) if data['person'] else 'Выбери ученика и повтори загрузку. Если список пуст, используй дневник на сайте.')
        content = []
        for event in data['events']:
            subject = str(event.get('subject_name') or event.get('subject') or 'Урок')
            content.append('<h3>' + html.escape(subject) + '</h3><p>' + html.escape(str(event.get('date') or event.get('begin_date') or '')) + '</p>')
            homework = event.get('homework') or {}
            if isinstance(homework, dict):
                texts = [str(d.get('description', '')) for d in homework.get('descriptions', [])]
                texts.append(str(homework.get('description') or ''))
                content.append('<p>' + '<br>'.join(html.escape(t) for t in texts) + '</p>')
                link = homework.get('link', '')
                host = urllib.parse.urlparse(link).hostname or ''
                if link.startswith('https://') and (host == 'mos.ru' or host.endswith('.mos.ru')):
                    content.append('<a href="' + html.escape(link, quote=True) + '">Открыть ЦДЗ</a>')
        self.mesh_homework.setHtml(''.join(content) or '<p>Событий нет. Проверь выбранного ученика и дневник на сайте.</p>')

    def closeEvent(self, event):
        self.save_draft()
        for cid in list(self.jobs):
            self.cancel_chat(cid)
        self.save_timer.stop()
        self.persist()
        event.accept()


if __name__ == '__main__':
    app = QApplication(sys.argv)
    app.setApplicationName('AIChat')
    app.setStyle('Fusion')
    app.setStyleSheet(STYLE)
    window = App()
    window.show()
    if '--smoke-test' in sys.argv:
        # Exercise the bundled Chromium runtime on a local document, then exit.
        from PySide6.QtWebEngineWidgets import QWebEngineView
        browser = QWebEngineView(window)
        def finish_smoke(ok):
            Path(DATA_DIR / 'smoke-result.json').write_text(json.dumps({'webengine': ok, 'chats': len(window.chats)}))
            window.grab().save(str(DATA_DIR / 'smoke-window.png'))
            window.close()
            app.exit(0 if ok else 1)
        browser.loadFinished.connect(finish_smoke)
        browser.setHtml('<html><body>AIChat runtime check</body></html>')
        QTimer.singleShot(30000, lambda: app.exit(2))
    sys.exit(app.exec())
