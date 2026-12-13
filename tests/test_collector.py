import pytest

from collector.audio import classify, lyrics3_offset, scan_folder
from collector.library import Candidate, Library, Match, Track, read_playlist


@pytest.mark.parametrize("encoding", ["utf-8-sig", "cp1251"])
def test_playlist_import_preserves_order_and_matching_state(tmp_path, encoding):
    source = tmp_path / "source.csv"
    source.write_text(
        "Альбом,Трек,Исполнитель,Длительность\nАльбом,Два,9mice,2:00\n"
        "Альбом,Один,9mice,1:05\nАльбом,два,9mice,2:00\n",
        encoding=encoding,
    )
    tracks, duplicates = read_playlist(source)
    assert duplicates == 1
    assert [track.title for track in tracks] == ["Два", "Один"]
    assert [track.duration for track in tracks] == [120, 65]

    database = tmp_path / "library.sqlite3"
    library = Library(database)
    library.replace_playlist(tracks)
    current = Match("Проверено")
    library.save_matches({tracks[0].id: current})
    library.replace_playlist(tracks[::-1])
    assert Library(database).entries() == [(tracks[1], Match("Ожидает")), (tracks[0], current)]


def test_mixed_format_and_ambiguous_duration(tmp_path, monkeypatch):
    file = tmp_path / "9mice - kill bill ／ evian.m4a"
    file.touch()
    candidate = Candidate(str(file.resolve()), "M4A", 118, 256000, 44100, 2, 42)
    monkeypatch.setattr("collector.audio.read_audio", lambda _: (candidate, "", ""))
    track = Track("stable", "kill bill / evian", "9mice", "9mm", 101)
    matches, errors, count = scan_folder(tmp_path, [(track, Match("Ожидает"))], lambda *_: None)
    assert count == 1 and not errors
    match = matches[track.id]
    assert match.status == "Требуется подтверждение"
    assert match.selected is None
    assert classify(track, match.candidates, match.candidates[0]).status == "Другой формат"


def test_lyrics_footer_requires_matching_bounds(tmp_path):
    source = tmp_path / "source.mp3"
    payload = b"audio"
    tag = b"LYRICSBEGININD0000210LYR00000"
    trailer = b"LYRICS200" + b"TAG" + bytes(125)
    source.write_bytes(payload + tag + f"{len(tag):06}".encode() + trailer)
    assert lyrics3_offset(source, source.stat().st_size) == len(payload)

    source.write_bytes(payload + tag + b"999999" + trailer)
    assert lyrics3_offset(source, source.stat().st_size) is None
