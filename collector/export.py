import csv
import hashlib
import json
import re
import tempfile
import unicodedata
from dataclasses import asdict, dataclass, replace
from pathlib import Path

from .audio import Progress
from .library import Candidate, Library, Metadata
from .tags import COVER_EXTENSIONS, read_tags, write_tags

INVALID_NAME = re.compile(r'[<>:"/\\|?*\x00-\x1f]')
RESERVED_NAME = re.compile(r"^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])$", re.IGNORECASE)
EXTENSIONS = {"MP3": ".mp3", "AAC": ".aac", "M4A": ".m4a"}


@dataclass(frozen=True)
class ExportResult:
    directory: Path
    tracks: int
    skipped: int
    duplicates: int


def safe_name(value: str, limit: int = 65) -> str:
    name = INVALID_NAME.sub("_", unicodedata.normalize("NFC", value))[:limit].strip(" .")
    if not name:
        return "Неизвестно"
    if RESERVED_NAME.fullmatch(name.split(".", 1)[0].rstrip()):
        return f"_{name}"
    return name


def copy_audio(candidate: Candidate, destination: Path) -> str:
    source = Path(candidate.path)
    expected = (candidate.size, candidate.mtime_ns)
    old_stat = source.stat()
    if (old_stat.st_size, old_stat.st_mtime_ns) != expected:
        raise ValueError("Исходный файл изменился. Просканируйте папку повторно")
    destination.parent.mkdir(parents=True, exist_ok=True)
    sha256 = hashlib.sha256()
    with source.open("rb") as audio, destination.open("xb") as exported:
        while block := audio.read(1024 * 1024):
            exported.write(block)
            sha256.update(block)
    current = source.stat()
    if (current.st_size, current.st_mtime_ns) != expected or destination.stat().st_size != candidate.size:
        raise ValueError("Исходный файл изменился во время экспорта")
    return sha256.hexdigest()


def write_csv(path: Path, fieldnames: tuple[str, ...], rows: list[dict]) -> None:
    with path.open("w", encoding="utf-8-sig", newline="") as file:
        writer = csv.DictWriter(file, fieldnames=fieldnames, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def export_library(library: Library, destination: Path, progress: Progress) -> ExportResult:
    destination = destination.resolve()
    if destination.exists():
        raise FileExistsError(f"Папка экспорта уже существует: {destination}")
    if not destination.parent.is_dir():
        raise ValueError("Родительская папка экспорта не существует")

    with tempfile.TemporaryDirectory(prefix=".denis-export-", dir=destination.parent) as temp:
        bundle = Path(temp) / "Music"
        for directory in ("Metadata", "Playlists", "Reports", "Backups"):
            (bundle / directory).mkdir(parents=True)
        backup = bundle / "Backups" / "collector.sqlite3"
        library.backup(backup)
        snapshot = Library(backup)
        entries = snapshot.entries()
        tracks = []
        skipped = []
        paths_by_hash = {}
        duplicates = 0
        progress(0, len(entries))
        for index, (track, match) in enumerate(entries, 1):
            candidate = match.selected_audio()
            custom = snapshot.metadata(track.id)
            metadata = custom[0] if custom else Metadata(track.title, track.artist, track.album)
            row = {"id": track.id, "title": metadata.title, "artist": metadata.artist, "album": metadata.album}
            reason = match.note or match.status
            if candidate and match.decoded and match.status in {"Проверено", "Другой формат"}:
                artist = safe_name(metadata.artist)
                album = safe_name(metadata.album)
                suffix = EXTENSIONS[candidate.format]
                stem = safe_name(metadata.title, limit=72)
                relative = Path("Artists", artist, album, f"{stem}{suffix}")
                if (bundle / relative).exists():
                    relative = relative.with_name(f"{stem} [{track.id}]{suffix}")
                output = bundle / relative
                try:
                    digest = copy_audio(candidate, output)
                except (FileNotFoundError, ValueError) as error:
                    output.unlink(missing_ok=True)
                    reason = str(error)
                else:
                    if custom:
                        metadata, cover = custom
                        if candidate.format in {"MP3", "M4A"}:
                            write_tags(output, candidate.format, metadata, cover)
                            with output.open("rb") as audio:
                                digest = hashlib.file_digest(audio, "sha256").hexdigest()
                    else:
                        metadata, cover = read_tags(track, replace(candidate, path=str(output)))
                    cover_path = None
                    if cover:
                        cover_hash = hashlib.sha256(cover.data).hexdigest()
                        artwork = Path("Artwork", cover_hash + COVER_EXTENSIONS[cover.mime])
                        (bundle / artwork).parent.mkdir(exist_ok=True)
                        if not (bundle / artwork).exists():
                            (bundle / artwork).write_bytes(cover.data)
                        cover_path = artwork.as_posix()
                    if digest in paths_by_hash:
                        output.unlink()
                        relative = paths_by_hash[digest]
                        duplicates += 1
                    else:
                        paths_by_hash[digest] = relative
                    tracks.append({
                        **row, **asdict(metadata), "cover_path": cover_path,
                        "path": relative.as_posix(), "format": candidate.format, "sha256": digest,
                        "duration_ms": round(candidate.duration * 1000), "bitrate": candidate.bitrate,
                        "sample_rate": candidate.sample_rate, "channels": candidate.channels,
                    })
                    progress(index, len(entries))
                    continue
            elif candidate and not match.decoded and match.status != "Ошибка":
                reason = "Требуется полное декодирование"
            skipped.append({**row, "status": match.status, "reason": reason})
            progress(index, len(entries))

        if not tracks:
            raise ValueError("Проверенных треков для экспорта нет")
        ids = [row["id"] for row in tracks]
        manifest = {"schema_version": 1, "tracks": tracks, "playlists": [{"name": "Избранное", "track_ids": ids}]}
        (bundle / "Metadata" / "library.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        playlist = ["#EXTM3U"]
        for row in tracks:
            label = " ".join(f"{row['artist']} - {row['title']}".splitlines())
            playlist.extend((f"#EXTINF:{round(row['duration_ms'] / 1000)},{label}", f"../{row['path']}"))
        (bundle / "Playlists" / "Favorites.m3u8").write_text("\n".join(playlist) + "\n", encoding="utf-8")
        write_csv(bundle / "Reports" / "tracks.csv", tuple(key for key in tracks[0] if key != "lyrics"), tracks)
        write_csv(bundle / "Reports" / "skipped.csv", ("id", "title", "artist", "album", "status", "reason"), skipped)
        bundle.rename(destination)
    return ExportResult(destination, len(tracks), len(skipped), duplicates)
