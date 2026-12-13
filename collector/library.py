import csv
import json
import sqlite3
import unicodedata
from contextlib import closing
from dataclasses import asdict, dataclass
from pathlib import Path
from uuid import NAMESPACE_URL, uuid5


def normalize(value: str) -> str:
    return " ".join(unicodedata.normalize("NFKC", value).casefold().split())


def parse_duration(value: str) -> int | None:
    value = value.strip()
    if not value:
        return None
    parts = value.split(":")
    if len(parts) != 2 or not all(part.isdecimal() for part in parts):
        raise ValueError(f"Ожидалась длительность в формате м:сс, получено «{value}»")
    minutes, seconds = map(int, parts)
    if seconds >= 60 or minutes * 60 + seconds == 0:
        raise ValueError(f"Недопустимая длительность «{value}»")
    return minutes * 60 + seconds


@dataclass(frozen=True)
class Track:
    id: str
    title: str
    artist: str
    album: str
    duration: int | None


@dataclass(frozen=True)
class Cover:
    mime: str
    data: bytes


@dataclass(frozen=True)
class Metadata:
    title: str
    artist: str
    album: str
    album_artist: str = ""
    genre: str = ""
    year: str = ""
    track_number: str = ""
    disc_number: str = ""
    lyrics: str = ""


def read_playlist(path: Path) -> tuple[list[Track], int]:
    tracks = {}
    duplicates = 0
    for encoding in ("utf-8-sig", "cp1251", "cp1252"):
        try:
            content = path.read_text(encoding=encoding)
            break
        except UnicodeDecodeError:
            continue
    else:
        raise ValueError("Не удалось определить кодировку CSV")
    lines = content.splitlines(keepends=True)
    header = next(csv.reader(lines), [])
    delimiter = "," if "Трек" in header else ";"
    reader = csv.DictReader(lines, delimiter=delimiter, strict=True)
    required = {"Трек", "Исполнитель", "Альбом"}
    if not required.issubset(reader.fieldnames or ()):
        raise ValueError("В CSV нужны столбцы «Трек», «Исполнитель» и «Альбом»")
    for row in reader:
        if None in row or any(row[name] is None for name in required):
            raise ValueError(f"Неверное количество столбцов в строке {reader.line_num}")
        title, artist, album = (row[name].strip() for name in ("Трек", "Исполнитель", "Альбом"))
        if not title or not artist:
            raise ValueError(f"Пустое название или исполнитель в строке {reader.line_num}")
        duration = parse_duration(row.get("Длительность") or "")
        identity = json.dumps([normalize(title), normalize(artist), normalize(album)], ensure_ascii=False)
        track_id = str(uuid5(NAMESPACE_URL, f"denis-music:track:{identity}"))
        if track_id in tracks:
            duplicates += 1
            continue
        tracks[track_id] = Track(track_id, title, artist, album, duration)
    if not tracks:
        raise ValueError("В CSV нет композиций")
    return list(tracks.values()), duplicates


@dataclass(frozen=True)
class Candidate:
    path: str
    format: str
    duration: float
    bitrate: int
    sample_rate: int
    channels: int
    size: int
    evidence: str = ""
    mtime_ns: int = 0


@dataclass(frozen=True)
class Match:
    status: str
    candidates: tuple[Candidate, ...] = ()
    selected: str | None = None
    note: str = ""
    decoded: bool = False

    def selected_audio(self) -> Candidate | None:
        return next((candidate for candidate in self.candidates if candidate.path == self.selected), None)

    def needs_verification(self) -> bool:
        return bool(self.selected) and not self.decoded and self.status != "Ошибка"


class Library:
    def __init__(self, path: Path):
        self.path = path
        path.parent.mkdir(parents=True, exist_ok=True)
        with closing(self.connect()) as conn, conn:
            conn.execute("""
                CREATE TABLE IF NOT EXISTS playlist (
                    id TEXT PRIMARY KEY, title TEXT NOT NULL, artist TEXT NOT NULL,
                    album TEXT NOT NULL, duration INTEGER, position INTEGER,
                    match_data TEXT
                )
            """)
            conn.execute("""
                CREATE TABLE IF NOT EXISTS track_metadata (
                    track_id TEXT PRIMARY KEY REFERENCES playlist(id),
                    fields TEXT NOT NULL, cover_mime TEXT, cover BLOB
                )
            """)

    def connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.path, timeout=10)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA foreign_keys = ON")
        return conn

    def replace_playlist(self, tracks: list[Track]) -> None:
        rows = [(*asdict(track).values(), position) for position, track in enumerate(tracks)]
        with closing(self.connect()) as conn, conn:
            conn.execute("UPDATE playlist SET position = NULL WHERE position IS NOT NULL")
            conn.executemany("""
                INSERT INTO playlist (id, title, artist, album, duration, position)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    title = excluded.title, artist = excluded.artist, album = excluded.album,
                    match_data = CASE WHEN playlist.duration IS excluded.duration
                        THEN playlist.match_data ELSE NULL END,
                    duration = excluded.duration, position = excluded.position
            """, rows)

    def entries(self) -> list[tuple[Track, Match]]:
        with closing(self.connect()) as conn:
            rows = conn.execute("SELECT * FROM playlist WHERE position IS NOT NULL ORDER BY position").fetchall()
        entries = []
        for row in rows:
            track = Track(row["id"], row["title"], row["artist"], row["album"], row["duration"])
            data = json.loads(row["match_data"] or '{"status": "Ожидает"}')
            data["candidates"] = tuple(Candidate(**item) for item in data.get("candidates", []))
            data.setdefault("decoded", data.get("status") == "Проверено")
            entries.append((track, Match(**data)))
        return entries

    def save_matches(self, matches: dict[str, Match]) -> None:
        with closing(self.connect()) as conn, conn:
            conn.executemany(
                "UPDATE playlist SET match_data = ? WHERE id = ?",
                [(json.dumps(asdict(match), ensure_ascii=False), track_id) for track_id, match in matches.items()],
            )

    def backup(self, destination: Path) -> None:
        with closing(self.connect()) as source, closing(sqlite3.connect(destination)) as target:
            source.backup(target)

    def metadata_labels(self) -> dict[str, Metadata]:
        with closing(self.connect()) as conn:
            return {row["track_id"]: Metadata(**json.loads(row["fields"]))
                    for row in conn.execute("SELECT track_id, fields FROM track_metadata")}

    def metadata(self, track_id: str) -> tuple[Metadata, Cover | None] | None:
        with closing(self.connect()) as conn:
            row = conn.execute("SELECT fields, cover_mime, cover FROM track_metadata WHERE track_id = ?", (track_id,)).fetchone()
        if row is None:
            return None
        cover = Cover(row["cover_mime"], row["cover"]) if row["cover"] is not None else None
        return Metadata(**json.loads(row["fields"])), cover

    def save_metadata(self, track_id: str, metadata: Metadata, cover: Cover | None) -> None:
        with closing(self.connect()) as conn, conn:
            conn.execute("""
                INSERT INTO track_metadata (track_id, fields, cover_mime, cover) VALUES (?, ?, ?, ?)
                ON CONFLICT(track_id) DO UPDATE SET
                    fields = excluded.fields, cover_mime = excluded.cover_mime, cover = excluded.cover
            """, (track_id, json.dumps(asdict(metadata), ensure_ascii=False),
                  cover.mime if cover else None, cover.data if cover else None))
