from collections import Counter
from collections.abc import Callable
from pathlib import Path
from threading import Event

from PySide6.QtCore import QObject, QRunnable, Qt, QThreadPool, QUrl, Signal, Slot
from PySide6.QtMultimedia import QAudioOutput, QMediaPlayer
from PySide6.QtWidgets import (
    QAbstractItemView, QComboBox, QFileDialog, QFrame, QHBoxLayout, QHeaderView, QInputDialog,
    QLabel, QLineEdit, QMainWindow, QMessageBox, QProgressBar, QPushButton, QSlider,
    QTableWidget, QTableWidgetItem, QVBoxLayout, QWidget,
)

from .audio import classify, scan_folder, verify_library, verify_track
from .export import ExportResult, export_library, safe_name
from .library import Candidate, Cover, Library, Match, Metadata, Track, normalize, read_playlist
from .metadata_dialog import MetadataDialog
from .tags import read_tags


STYLE = """
QWidget { background: #121218; color: #f5f5f7; font: 10pt 'Segoe UI'; }
QLabel#title { font-size: 24pt; font-weight: 700; }
QLabel#muted { color: #a7a7b5; }
QLabel#stat { font-size: 20pt; font-weight: 650; color: #e7ccff; }
QFrame#card, QFrame#card QLabel { background: #1c1c26; border-radius: 12px; }
QPushButton, QComboBox, QLineEdit {
    background: #252530; border: 1px solid #3b3b4b; border-radius: 8px; padding: 8px 12px;
}
QPushButton:hover { background: #333346; }
QPushButton#primary { background: #7e36bd; border-color: #a855f7; font-weight: 700; }
QPushButton#primary:hover { background: #9344d7; }
QPushButton:disabled { background: #1c1c26; color: #787887; border-color: #292935; }
QPushButton#primary:disabled { background: #1c1c26; color: #787887; border-color: #292935; }
QLineEdit:focus, QComboBox:focus { border-color: #a855f7; }
QTableWidget {
    background: #1c1c26; alternate-background-color: #211f2b; border: 0;
    selection-color: #f5f5f7; selection-background-color: #55347b;
}
QTableWidget::item { padding: 5px; }
QTableWidget::item:selected { background: #55347b; color: #f5f5f7; }
QHeaderView::section { background: #292735; padding: 8px; border: 0; font-weight: 650; }
QScrollBar:vertical { background: #1c1c26; width: 10px; margin: 0; }
QScrollBar::handle:vertical { background: #565366; border-radius: 4px; min-height: 25px; }
QScrollBar::add-line:vertical, QScrollBar::sub-line:vertical { height: 0; }
QProgressBar { background: #252530; border-radius: 4px; max-height: 7px; }
QProgressBar::chunk { background: #a855f7; border-radius: 4px; }
"""

STATUS_FILTERS = (
    "Все статусы", "Ожидает", "Не найдено", "Требуется подтверждение", "Другой формат",
    "Низкое качество", "Импортировано", "Проверено", "Ошибка",
)


def time_text(seconds: float | None) -> str:
    if seconds is None:
        return "—"
    minutes, remaining = divmod(round(seconds), 60)
    return f"{minutes}:{remaining:02}"


class JobSignals(QObject):
    progress = Signal(int, int)
    result = Signal(object)
    failed = Signal(str)


class Job(QRunnable):
    def __init__(self, work: Callable):
        super().__init__()
        self.work = work
        self.signals = JobSignals()

    def run(self) -> None:
        try:
            result = self.work(self.signals.progress.emit)
        except Exception as error:
            self.signals.failed.emit(str(error))
        else:
            self.signals.result.emit(result)


class Collector(QMainWindow):
    def __init__(self, library: Library, root: Path):
        super().__init__()
        self.library = library
        self.root = root
        self.entries: list[tuple[Track, Match]] = []
        self.tag_labels: dict[str, Metadata] = {}
        self.visible_entries: list[tuple[Track, Match]] = []
        self.job: Job | None = None
        self.job_message = ""
        self.complete_job: Callable | None = None
        self.verify_pause: Event | None = None
        self.close_after_pause = False
        self.pool = QThreadPool(self)
        self.audio = QAudioOutput(self)
        self.audio.setVolume(0.65)
        self.player = QMediaPlayer(self)
        self.player.setAudioOutput(self.audio)
        self.player.errorOccurred.connect(self.playback_failed)
        self.setWindowTitle("Denis Music Collector")
        self.resize(1170, 770)
        self.setMinimumSize(850, 580)
        self.setStyleSheet(STYLE)
        self.build_ui()
        self.reload()

    def build_ui(self) -> None:
        content = QWidget()
        self.setCentralWidget(content)
        layout = QVBoxLayout(content)
        layout.setContentsMargins(26, 22, 26, 17)
        layout.setSpacing(13)
        header = QHBoxLayout()
        heading = QLabel("Denis Music Collector")
        heading.setObjectName("title")
        header.addWidget(heading, stretch=1)
        self.import_button = QPushButton("Импорт CSV")
        self.import_button.clicked.connect(self.import_csv)
        header.addWidget(self.import_button)
        self.scan_button = QPushButton("Сканировать папку")
        self.scan_button.setObjectName("primary")
        self.scan_button.clicked.connect(self.scan)
        header.addWidget(self.scan_button)
        self.verify_all_button = QPushButton("Проверить все")
        self.verify_all_button.clicked.connect(self.verify_all)
        header.addWidget(self.verify_all_button)
        self.export_button = QPushButton("Экспорт")
        self.export_button.clicked.connect(self.export)
        header.addWidget(self.export_button)
        layout.addLayout(header)

        cards = QHBoxLayout()
        self.stats = {}
        for name in ("В списке", "Есть файл", "Проверено", "Требуют внимания", "Не найдено"):
            card = QFrame()
            card.setObjectName("card")
            card_layout = QVBoxLayout(card)
            card_layout.setContentsMargins(15, 9, 15, 9)
            value = QLabel("0")
            value.setObjectName("stat")
            card_layout.addWidget(QLabel(name))
            card_layout.addWidget(value)
            self.stats[name] = value
            cards.addWidget(card, stretch=1)
        layout.addLayout(cards)

        filters = QHBoxLayout()
        self.query = QLineEdit()
        self.query.setClearButtonEnabled(True)
        self.query.setPlaceholderText("Название, исполнитель или альбом")
        self.query.textChanged.connect(self.render_table)
        filters.addWidget(self.query, stretch=1)
        self.status_filter = QComboBox()
        self.status_filter.addItems(STATUS_FILTERS)
        self.status_filter.currentTextChanged.connect(self.render_table)
        filters.addWidget(self.status_filter)
        layout.addLayout(filters)

        self.table = QTableWidget(0, 7)
        self.table.setHorizontalHeaderLabels(("Трек", "Исполнитель", "Альбом", "Время", "Формат", "кбит/с", "Статус"))
        self.table.setSelectionBehavior(QAbstractItemView.SelectionBehavior.SelectRows)
        self.table.setSelectionMode(QAbstractItemView.SelectionMode.SingleSelection)
        self.table.setEditTriggers(QAbstractItemView.EditTrigger.NoEditTriggers)
        self.table.setAlternatingRowColors(True)
        self.table.setShowGrid(False)
        self.table.verticalHeader().hide()
        header_view = self.table.horizontalHeader()
        for column in range(3):
            header_view.setSectionResizeMode(column, QHeaderView.ResizeMode.Stretch)
        for column in range(3, 7):
            header_view.setSectionResizeMode(column, QHeaderView.ResizeMode.ResizeToContents)
        self.table.itemSelectionChanged.connect(self.selection_changed)
        layout.addWidget(self.table, stretch=1)

        self.details = QLabel()
        self.details.setWordWrap(True)
        self.details.setObjectName("muted")
        layout.addWidget(self.details)
        actions = QHBoxLayout()
        self.play_button = QPushButton("Воспроизвести")
        self.play_button.clicked.connect(self.toggle_play)
        self.player.playbackStateChanged.connect(self.playback_changed)
        actions.addWidget(self.play_button)
        self.seek = QSlider(Qt.Orientation.Horizontal)
        self.seek.sliderMoved.connect(self.player.setPosition)
        self.player.durationChanged.connect(self.seek.setMaximum)
        self.player.positionChanged.connect(self.position_changed)
        actions.addWidget(self.seek, stretch=1)
        self.play_time = QLabel("0:00")
        actions.addWidget(self.play_time)
        self.volume = QSlider(Qt.Orientation.Horizontal)
        self.volume.setRange(0, 100)
        self.volume.setValue(65)
        self.volume.setFixedWidth(85)
        self.volume.setToolTip("Громкость")
        self.volume.valueChanged.connect(self.set_volume)
        actions.addWidget(self.volume)
        self.choose_button = QPushButton("Выбрать файл")
        self.choose_button.clicked.connect(self.choose)
        actions.addWidget(self.choose_button)
        self.tags_button = QPushButton("Теги и обложка")
        self.tags_button.clicked.connect(self.edit_tags)
        actions.addWidget(self.tags_button)
        self.verify_button = QPushButton("Проверить аудио")
        self.verify_button.clicked.connect(self.verify)
        actions.addWidget(self.verify_button)
        layout.addLayout(actions)
        self.progress = QProgressBar()
        self.progress.hide()
        layout.addWidget(self.progress)
        self.status = QLabel("Импортируйте CSV, чтобы начать.")
        self.status.setObjectName("muted")
        layout.addWidget(self.status)

    def reload(self) -> None:
        self.entries = self.library.entries()
        self.tag_labels = self.library.metadata_labels()
        statuses = Counter(match.status for _, match in self.entries)
        self.stats["В списке"].setText(str(len(self.entries)))
        self.stats["Есть файл"].setText(str(sum(bool(match.candidates) for _, match in self.entries)))
        self.stats["Проверено"].setText(str(sum(match.decoded for _, match in self.entries)))
        attention = sum(statuses[value] for value in ("Требуется подтверждение", "Низкое качество", "Другой формат", "Ошибка"))
        self.stats["Требуют внимания"].setText(str(attention))
        self.stats["Не найдено"].setText(str(statuses["Не найдено"]))
        self.render_table()

    @Slot()
    def render_table(self) -> None:
        track, _ = self.current_entry()
        track_id = track.id if track else None
        query = normalize(self.query.text())
        status_filter = self.status_filter.currentText()
        self.visible_entries = [
            (track, match) for track, match in self.entries
            if (status_filter == "Все статусы" or status_filter == match.status
                or (status_filter == "Проверено" and match.decoded))
            and query in self.search_text(track)
        ]
        self.table.blockSignals(True)
        self.table.clearSelection()
        self.table.setRowCount(len(self.visible_entries))
        for index, (track, match) in enumerate(self.visible_entries):
            candidate = match.selected_audio()
            display = self.tag_labels.get(track.id, track)
            values = (
                display.title, display.artist, display.album, time_text(track.duration),
                candidate.format if candidate else "—",
                str(round(candidate.bitrate / 1000)) if candidate else "—", match.status,
            )
            for column, value in enumerate(values):
                item = QTableWidgetItem(value)
                self.table.setItem(index, column, item)
            if track.id == track_id:
                self.table.selectRow(index)
        self.table.blockSignals(False)
        self.selection_changed()

    def search_text(self, track: Track) -> str:
        original = f"{track.title} {track.artist} {track.album}"
        edit = self.tag_labels.get(track.id)
        return normalize(f"{original} {edit.title} {edit.artist} {edit.album}" if edit else original)

    def current_entry(self) -> tuple[Track | None, Match | None]:
        selected = self.table.selectionModel().selectedRows()
        if selected and selected[0].row() < len(self.visible_entries):
            return self.visible_entries[selected[0].row()]
        return None, None

    @Slot()
    def selection_changed(self) -> None:
        track, match = self.current_entry()
        candidate = match.selected_audio() if match else None
        if candidate is None or self.player.source() != QUrl.fromLocalFile(candidate.path):
            self.player.stop()
        self.import_button.setEnabled(self.job is None)
        self.scan_button.setEnabled(self.job is None and bool(self.entries))
        if self.verify_pause is not None:
            self.verify_all_button.setText("Пауза")
            self.verify_all_button.setEnabled(not self.verify_pause.is_set())
        else:
            self.verify_all_button.setText("Проверить все")
            self.verify_all_button.setEnabled(self.job is None and any(
                item.needs_verification() for _, item in self.entries
            ))
        self.export_button.setEnabled(self.job is None and any(
            item.decoded and item.status in {"Проверено", "Другой формат"} for _, item in self.entries
        ))
        self.play_button.setEnabled(candidate is not None)
        self.choose_button.setEnabled(self.job is None and bool(match and match.candidates))
        self.tags_button.setEnabled(self.job is None and track is not None)
        self.verify_button.setEnabled(self.job is None and candidate is not None)
        details = match.note if match else ""
        if candidate:
            information = f"{Path(candidate.path).name}  ·  {time_text(candidate.duration)}  ·  {candidate.sample_rate} Гц  ·  {candidate.channels} кан."
            details = f"{details}\n{information}" if details else information
        elif track and not details:
            details = "Файл появится здесь после сканирования папки."
        self.details.setText(details or "Выберите трек, чтобы увидеть его файл и параметры.")

    @Slot()
    def import_csv(self) -> None:
        path, _ = QFileDialog.getOpenFileName(self, "Выберите плейлист CSV", str(self.root / "Documents"), "CSV (*.csv)")
        if path:
            self.start_job("Читаю CSV…", lambda _: read_playlist(Path(path)), self.imported)

    def imported(self, result: tuple[list[Track], int]) -> None:
        tracks, duplicates = result
        self.library.replace_playlist(tracks)
        self.reload()
        self.status.setText(f"Импортировано {len(tracks)} треков. Повторов в CSV: {duplicates}.")

    @Slot()
    def scan(self) -> None:
        default = self.root / "treki"
        folder = QFileDialog.getExistingDirectory(self, "Выберите папку с треками", str(default if default.is_dir() else self.root))
        if folder:
            entries = self.entries[:]
            self.start_job("Читаю аудиофайлы…", lambda progress: scan_folder(Path(folder), entries, progress), self.scanned)

    def scanned(self, result: tuple[dict[str, Match], list[tuple[str, str]], int]) -> None:
        matches, errors, count = result
        self.library.save_matches(matches)
        self.reload()
        self.status.setText(f"Просканировано файлов: {count}. Ошибок чтения: {len(errors)}.")
        if errors:
            dialog = QMessageBox(QMessageBox.Icon.Warning, "Ошибки чтения", f"Не удалось прочитать файлов: {len(errors)}", parent=self)
            dialog.setDetailedText("\n".join(f"{path}\n{error}" for path, error in errors))
            dialog.exec()

    @Slot()
    def choose(self) -> None:
        track, match = self.current_entry()
        if track is None or match is None:
            return
        labels = [
            f"{index}. {Path(item.path).name} · {time_text(item.duration)} · {round(item.bitrate / 1000)} кбит/с · {item.evidence}"
            for index, item in enumerate(match.candidates, 1)
        ]
        selection, accepted = QInputDialog.getItem(self, "Версия трека", track.title, labels, 0, False)
        if accepted:
            candidate = match.candidates[labels.index(selection)]
            self.library.save_matches({track.id: classify(track, match.candidates, candidate)})
            self.reload()

    @Slot()
    def edit_tags(self) -> None:
        track, match = self.current_entry()
        if track is None or match is None:
            return
        candidate = match.selected_audio()

        def loaded(result: tuple[Metadata, Cover | None]) -> None:
            metadata, cover = result
            dialog = MetadataDialog(metadata, cover, candidate.format if candidate else None, self)
            if dialog.exec() == MetadataDialog.DialogCode.Accepted and result != (dialog.metadata, dialog.cover):
                self.library.save_metadata(track.id, dialog.metadata, dialog.cover)
                self.reload()
                self.status.setText("Теги сохранены. Изменения попадут в следующий экспорт.")

        self.start_job(
            "Читаю теги…",
            lambda _: self.library.metadata(track.id) or read_tags(track, candidate),
            loaded,
        )

    @Slot()
    def verify(self) -> None:
        track, match = self.current_entry()
        candidate = match.selected_audio() if match else None
        if track is None or match is None or candidate is None:
            return

        def finish(updated: Match) -> None:
            self.library.save_matches({track.id: updated})
            self.reload()
            self.status.setText("Поток полностью декодирован." if updated.decoded else "Ошибка проверки аудио.")

        self.start_job("Проверяю декодирование…", lambda _: verify_track(track, match, candidate), finish)

    @Slot()
    def verify_all(self) -> None:
        if self.verify_pause is not None:
            self.pause_verification()
            return
        pause = Event()
        self.verify_pause = pause
        self.start_job(
            "Проверяю аудиофайлы…",
            lambda progress: verify_library(self.library, pause.is_set, progress),
            self.library_verified,
        )

    def pause_verification(self) -> None:
        if self.verify_pause is not None:
            self.verify_pause.set()
            self.verify_all_button.setEnabled(False)
            self.status.setText("Проверка остановится после текущего файла. Результаты сохраняются.")

    def library_verified(self, result: tuple[int, int, int]) -> None:
        completed, total, errors = result
        self.reload()
        if completed < total:
            self.verify_all_button.setText("Продолжить проверку")
        self.status.setText(f"Обработано {completed} из {total}. Ошибок: {errors}. Результаты сохранены.")

    @Slot()
    def export(self) -> None:
        parent = QFileDialog.getExistingDirectory(self, "Куда сохранить медиатеку", str(self.root))
        if not parent:
            return
        name, accepted = QInputDialog.getText(self, "Экспорт медиатеки", "Имя новой папки", text="Denis Music Library")
        if not accepted:
            return
        name = name.strip()
        if not name or safe_name(name) != name:
            QMessageBox.warning(self, "Имя папки", "Укажите имя папки без недопустимых символов.")
            return
        destination = Path(parent) / name
        self.start_job("Копирую проверенные треки…", lambda progress: export_library(self.library, destination, progress), self.exported)

    def exported(self, result: ExportResult) -> None:
        self.status.setText(f"Экспортировано {result.tracks}. Пропущено: {result.skipped}. Дубликатов файлов: {result.duplicates}.")
        QMessageBox.information(self, "Медиатека сохранена", f"{self.status.text()}\n\n{result.directory}")

    def start_job(self, message: str, work: Callable, complete: Callable) -> None:
        if self.job is not None:
            return
        self.job = Job(work)
        self.job_message = message
        self.complete_job = complete
        self.job.signals.progress.connect(self.job_progress)
        self.job.signals.result.connect(self.job_finished)
        self.job.signals.failed.connect(self.job_failed)
        self.status.setText(message)
        self.progress.setRange(0, 0)
        self.progress.show()
        self.selection_changed()
        self.pool.start(self.job)

    @Slot(int, int)
    def job_progress(self, current: int, total: int) -> None:
        self.progress.setRange(0, total)
        self.progress.setValue(current)
        if total and not (self.verify_pause and self.verify_pause.is_set()):
            self.status.setText(f"{self.job_message} {current} из {total}")

    @Slot(object)
    def job_finished(self, result: object) -> None:
        complete = self.complete_job
        self.clear_job()
        try:
            if complete is not None:
                complete(result)
        except Exception as error:
            self.job_failed(str(error))
        if self.close_after_pause:
            self.close()

    @Slot(str)
    def job_failed(self, error: str) -> None:
        self.clear_job()
        self.status.setText("Операция завершилась с ошибкой.")
        QMessageBox.warning(self, "Denis Music Collector", error)
        if self.close_after_pause:
            self.close()

    def clear_job(self) -> None:
        self.job = None
        self.complete_job = None
        self.verify_pause = None
        self.progress.hide()
        self.selection_changed()

    @Slot()
    def toggle_play(self) -> None:
        _, match = self.current_entry()
        candidate = match.selected_audio() if match else None
        if candidate is None:
            return
        path = Path(candidate.path)
        if not path.is_file():
            self.status.setText("Файл перемещён или удалён. Просканируйте папку снова.")
            return
        url = QUrl.fromLocalFile(str(path))
        if self.player.source() != url:
            self.player.setSource(url)
        if self.player.isPlaying():
            self.player.pause()
        else:
            self.player.play()

    def playback_changed(self, state: QMediaPlayer.PlaybackState) -> None:
        self.play_button.setText("Пауза" if state == QMediaPlayer.PlaybackState.PlayingState else "Воспроизвести")

    def playback_failed(self, _error: QMediaPlayer.Error, message: str) -> None:
        self.status.setText(f"Ошибка воспроизведения. {message}")

    def position_changed(self, position: int) -> None:
        if not self.seek.isSliderDown():
            self.seek.setValue(position)
        self.play_time.setText(time_text(position / 1000))

    def set_volume(self, value: int) -> None:
        self.audio.setVolume(value / 100)

    def closeEvent(self, event) -> None:
        if self.job is not None:
            event.ignore()
            if self.verify_pause is not None:
                self.close_after_pause = True
                self.pause_verification()
            else:
                self.status.setText("Дождитесь завершения операции перед закрытием окна.")
        else:
            super().closeEvent(event)
