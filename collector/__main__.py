import ctypes
import sys
from pathlib import Path

from PySide6.QtCore import QCoreApplication, QStandardPaths
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import QApplication

from collector.library import Library
from collector.window import Collector


def main() -> int:
    if sys.platform == "win32":
        set_app_id = ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID
        set_app_id.argtypes = [ctypes.c_wchar_p]
        set_app_id("DenisMusic.Collector")
    app = QApplication(sys.argv)
    QCoreApplication.setOrganizationName("Denis Music")
    QCoreApplication.setApplicationName("Collector")
    location = QStandardPaths.writableLocation(QStandardPaths.StandardLocation.AppLocalDataLocation)
    root = Path(__file__).resolve().parents[1]
    resources = root
    if getattr(sys, "frozen", False):
        resources = Path(sys._MEIPASS)
        executable = Path(sys.executable).resolve()
        root = next(
            (parent for parent in executable.parents if (parent / "Documents" / "kion-favorite-tracks.csv").is_file()),
            executable.parent,
        )
    app.setWindowIcon(QIcon(str(resources / "assets" / "denis-music.png")))
    window = Collector(Library(Path(location) / "library.sqlite3"), root)
    window.show()
    return app.exec()


if __name__ == "__main__":
    sys.exit(main())
