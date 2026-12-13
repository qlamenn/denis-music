import csv
import json
from pathlib import Path
from threading import Event

import pytest
from mutagen.id3 import ID3

from collector.audio import classify, verify_library
from collector.export import export_library, safe_name
from collector.library import Candidate, Cover, Library, Metadata, Track


def prepare_library(tmp_path, monkeypatch):
    tracks = [
        Track("first", "День", "Певец", "Альбом", 120),
        Track("second", "Ночь", "CON", "Альбом", 120),
        Track("third", "Ожидает", "Певец", "Альбом", 120),
    ]
    library = Library(tmp_path / "source.sqlite3")
    library.replace_playlist(tracks)
    for track in tracks[:2]:
        path = tmp_path / f"{track.id}.mp3"
        path.write_bytes(b"identical audio")
        stat = path.stat()
        candidate = Candidate(str(path), "MP3", 120, 320000, 44100, 2, stat.st_size, mtime_ns=stat.st_mtime_ns)
        library.save_matches({track.id: classify(track, (candidate,))})
    monkeypatch.setattr("collector.audio.decode", lambda candidate: None)
    return library


def test_verification_persists_results_before_pausing(tmp_path, monkeypatch):
    library = prepare_library(tmp_path, monkeypatch)
    pause = Event()

    def progress(done, total):
        if done == 1:
            pause.set()

    assert verify_library(library, pause.is_set, progress) == (1, 2, 0)
    reopened = Library(library.path)
    assert [match.decoded for _, match in reopened.entries()] == [True, False, False]

    called = []
    monkeypatch.setattr("collector.audio.decode", lambda candidate: called.append(Path(candidate.path).stem))
    assert verify_library(reopened, lambda: False, lambda *_: None) == (1, 1, 0)
    assert called == ["second"]


def test_export_contains_ordered_playlist_backup_and_report(tmp_path, monkeypatch):
    library = prepare_library(tmp_path, monkeypatch)
    verify_library(library, lambda: False, lambda *_: None)
    destination = tmp_path / "Music"
    result = export_library(library, destination, lambda *_: None)
    assert (result.tracks, result.skipped, result.duplicates) == (2, 1, 1)

    manifest = json.loads((destination / "Metadata/library.json").read_text(encoding="utf-8"))
    assert manifest["schema_version"] == 1
    assert manifest["playlists"][0]["track_ids"] == ["first", "second"]
    assert len({track["path"] for track in manifest["tracks"]}) == 1
    assert (destination / manifest["tracks"][0]["path"]).read_bytes() == b"identical audio"
    playlist = destination / "Playlists/Favorites.m3u8"
    paths = [line for line in playlist.read_text(encoding="utf-8").splitlines() if not line.startswith("#")]
    assert len(paths) == 2 and all((playlist.parent / item).is_file() for item in paths)
    backup = Library(destination / "Backups/collector.sqlite3")
    assert backup.entries() == library.entries()
    with (destination / "Reports/skipped.csv").open(encoding="utf-8-sig", newline="") as report:
        assert [row["id"] for row in csv.DictReader(report)] == ["third"]
    with pytest.raises(FileExistsError):
        export_library(library, destination, lambda *_: None)


def test_export_refuses_changed_unavailable_or_unverified_audio(tmp_path, monkeypatch):
    library = prepare_library(tmp_path, monkeypatch)
    verify_library(library, lambda: False, lambda *_: None)
    (tmp_path / "first.mp3").write_bytes(b"changed")
    (tmp_path / "second.mp3").unlink()
    destination = tmp_path / "Music"
    with pytest.raises(ValueError, match="Проверенных треков"):
        export_library(library, destination, lambda *_: None)
    assert not destination.exists()
    assert not list(tmp_path.glob(".denis-export-*"))
    assert safe_name("COM¹.mp3") == "_COM¹.mp3"
    assert safe_name("убрать / вопрос?") == "убрать _ вопрос_"


def test_metadata_survives_csv_reimport_and_tags_only_exported_copies(tmp_path, monkeypatch):
    library = prepare_library(tmp_path, monkeypatch)
    verify_library(library, lambda: False, lambda *_: None)
    tracks = [track for track, _ in library.entries()]
    cover = Cover("image/png", b"\x89PNG\r\n\x1a\ncover")
    edit = Metadata("Новое название", "Певец", "Новый альбом", genre="Рок", track_number="2/12", lyrics="Текст")
    library.save_metadata(tracks[0].id, edit, cover)
    library.replace_playlist(tracks)
    assert library.metadata(tracks[0].id) == (edit, cover)
    assert library.entries()[0][0] == tracks[0]

    destination = tmp_path / "Music"
    result = export_library(library, destination, lambda *_: None)
    assert result.duplicates == 0
    data = json.loads((destination / "Metadata/library.json").read_text(encoding="utf-8"))
    exported = data["tracks"][0]
    assert exported["id"] == tracks[0].id and exported["title"] == edit.title
    assert (destination / exported["cover_path"]).read_bytes() == cover.data
    tags = ID3(destination / exported["path"])
    assert tags["TIT2"].text == [edit.title]
    assert tags["TRCK"].text == [edit.track_number]
    assert tags.getall("USLT")[0].text == edit.lyrics
    assert tags.getall("APIC")[0].data == cover.data
    assert (tmp_path / "first.mp3").read_bytes() == b"identical audio"
