from pathlib import Path

from PySide6.QtCore import QBuffer, QIODevice, QSize, Qt
from PySide6.QtGui import QImageReader, QPixmap
from PySide6.QtWidgets import (
    QDialog, QDialogButtonBox, QFileDialog, QFormLayout, QHBoxLayout, QLabel,
    QLineEdit, QMessageBox, QPlainTextEdit, QPushButton, QVBoxLayout, QWidget,
)

from .library import Cover, Metadata
from .tags import MAX_COVER_BYTES, image_cover, validate_metadata

FIELDS = {
    "title": "Название", "artist": "Исполнитель", "album": "Альбом", "album_artist": "Исполнитель альбома",
    "genre": "Жанр", "year": "Год", "track_number": "Номер трека", "disc_number": "Номер диска",
}


def cover_preview(cover: Cover) -> QPixmap:
    buffer = QBuffer()
    buffer.setData(cover.data)
    buffer.open(QIODevice.OpenModeFlag.ReadOnly)
    reader = QImageReader(buffer)
    reader.setAutoTransform(True)
    size = reader.size()
    if not size.isValid():
        return QPixmap()
    size.scale(QSize(168, 168), Qt.AspectRatioMode.KeepAspectRatio)
    reader.setScaledSize(size)
    return QPixmap.fromImage(reader.read())


class MetadataDialog(QDialog):
    def __init__(
        self, metadata: Metadata, cover: Cover | None, format_name: str | None, parent: QWidget,
    ):
        super().__init__(parent)
        self.setWindowTitle("Теги и обложка")
        self.setMinimumWidth(650)
        self.cover = cover
        self.metadata = metadata
        layout = QVBoxLayout(self)
        columns = QHBoxLayout()
        layout.addLayout(columns)

        artwork = QVBoxLayout()
        columns.addLayout(artwork)
        self.preview = QLabel(alignment=Qt.AlignmentFlag.AlignCenter)
        self.preview.setFixedSize(168, 168)
        self.preview.setStyleSheet("background: #252530; border-radius: 10px;")
        artwork.addWidget(self.preview)
        choose = QPushButton("Выбрать обложку")
        choose.clicked.connect(self.choose_cover)
        artwork.addWidget(choose)
        self.remove = QPushButton("Убрать обложку")
        self.remove.clicked.connect(self.remove_cover)
        artwork.addWidget(self.remove)
        artwork.addStretch()
        self.update_cover()

        form = QFormLayout()
        columns.addLayout(form, stretch=1)
        self.inputs = {}
        for field, label in FIELDS.items():
            control = QLineEdit(getattr(metadata, field))
            self.inputs[field] = control
            form.addRow(label, control)
        self.lyrics = QPlainTextEdit(metadata.lyrics)
        self.lyrics.setFixedHeight(86)
        form.addRow("Текст", self.lyrics)

        scope = "Теги попадут в экспортируемую копию. Исходный файл сохраняется."
        if format_name == "AAC":
            scope = "Для AAC теги и обложка сохраняются в данных экспортной медиатеки."
        hint = QLabel(scope)
        hint.setWordWrap(True)
        hint.setObjectName("muted")
        layout.addWidget(hint)

        buttons = QDialogButtonBox(QDialogButtonBox.StandardButton.Save | QDialogButtonBox.StandardButton.Cancel)
        buttons.button(QDialogButtonBox.StandardButton.Save).setText("Сохранить")
        buttons.button(QDialogButtonBox.StandardButton.Cancel).setText("Отмена")
        buttons.accepted.connect(self.accept)
        buttons.rejected.connect(self.reject)
        layout.addWidget(buttons)

    def update_cover(self) -> None:
        image = cover_preview(self.cover) if self.cover else QPixmap()
        if image.isNull():
            self.preview.setText("Без обложки")
        else:
            self.preview.setPixmap(image)
        self.remove.setEnabled(self.cover is not None)

    def choose_cover(self) -> None:
        filename, _ = QFileDialog.getOpenFileName(self, "Выберите обложку", filter="JPEG и PNG (*.jpg *.jpeg *.png)")
        if not filename:
            return
        try:
            with Path(filename).open("rb") as image_file:
                cover = image_cover(image_file.read(MAX_COVER_BYTES + 1))
            if cover is None or cover_preview(cover).isNull():
                raise ValueError("Выберите корректное изображение JPEG или PNG размером до 8 МБ.")
        except (OSError, ValueError) as error:
            QMessageBox.warning(self, "Обложка", str(error))
            return
        self.cover = cover
        self.update_cover()

    def remove_cover(self) -> None:
        self.cover = None
        self.update_cover()

    def accept(self) -> None:
        fields = {field: control.text().strip() for field, control in self.inputs.items()}
        metadata = Metadata(**fields, lyrics=self.lyrics.toPlainText().strip())
        try:
            validate_metadata(metadata)
        except ValueError as error:
            QMessageBox.warning(self, "Теги", str(error))
            return
        self.metadata = metadata
        super().accept()
