import re
import shutil
import subprocess
from collections import defaultdict
from collections.abc import Callable
from dataclasses import replace
from pathlib import Path

import mutagen
from mutagen.aac import AAC
from mutagen.mp3 import MP3
from mutagen.mp4 import MP4
from rapidfuzz.fuzz import ratio

from .library import Candidate, Library, Match, Track, normalize

EXTENSIONS = {".mp3", ".aac", ".m4a"}
Progress = Callable[[int, int], None]
VERSION = re.compile(r"\b(remix|live|acoustic|instrumental|slowed|sped up|clean|explicit|remaster(?:ed)?)\b")


def read_audio(path: Path) -> tuple[Candidate, str, str]:
    stat = path.stat()
    audio = mutagen.File(path, easy=True)
    if isinstance(audio, MP3):
        format_name = "MP3"
    elif isinstance(audio, AAC):
        format_name = "AAC"
    elif isinstance(audio, MP4):
        format_name = "M4A"
    else:
        raise ValueError("Неподдерживаемый тип аудио")
    info = audio.info
    if info.length <= 0 or getattr(info, "channels", 0) <= 0:
        raise ValueError("Не удалось прочитать параметры потока")
    title = audio.get("title", [""])[0]
    artist = audio.get("artist", [""])[0]
    candidate = Candidate(
        str(path.resolve()), format_name, info.length, getattr(info, "bitrate", 0),
        info.sample_rate, info.channels, stat.st_size, mtime_ns=stat.st_mtime_ns,
    )
    return candidate, title, artist


def classify(track: Track, candidates: tuple[Candidate, ...], chosen: Candidate | None = None) -> Match:
    if not candidates:
        return Match("Не найдено")
    if chosen is None:
        if len(candidates) != 1:
            return Match("Требуется подтверждение", candidates, note="Найдено несколько версий")
        candidate = candidates[0]
        if candidate.evidence.startswith("Похожее"):
            return Match("Требуется подтверждение", candidates, note="Похожее название или исполнитель")
        if track.duration is not None and abs(candidate.duration - track.duration) > 4:
            return Match("Требуется подтверждение", candidates, note="Длительность отличается более чем на 4 с")
    else:
        candidate = chosen
    if 0 < candidate.bitrate < 191_500:
        return Match("Низкое качество", candidates, candidate.path, "Ниже 192 кбит/с")
    if candidate.format != "MP3":
        return Match("Другой формат", candidates, candidate.path, f"Исходный формат {candidate.format}")
    if not candidate.bitrate:
        return Match("Требуется подтверждение", candidates, candidate.path, "Битрейт не определён")
    return Match("Импортировано", candidates, candidate.path)


def scan_folder(
    folder: Path,
    entries: list[tuple[Track, Match]],
    progress: Progress,
) -> tuple[dict[str, Match], list[tuple[str, str]], int]:
    files = sorted(path for path in folder.rglob("*") if path.suffix.casefold() in EXTENSIONS and path.is_file())
    exact = defaultdict(dict)
    by_artist = defaultdict(dict)
    errors = []
    for index, file in enumerate(files, 1):
        stem = normalize(file.stem)
        file_artist, separator, file_title = stem.partition(" - ")
        try:
            candidate, title, artist = read_audio(file)
        except (OSError, ValueError, mutagen.MutagenError) as error:
            errors.append((str(file), str(error)))
        else:
            tag_title = normalize(title)
            version_differs = (
                bool(separator and tag_title and tag_title != file_title)
                and set(VERSION.findall(tag_title)) != set(VERSION.findall(file_title))
            )
            evidence = "Похожее название, версия в тегах отличается" if version_differs else "Имя файла"
            exact[stem][candidate.path] = replace(candidate, evidence=evidence)
            if separator:
                by_artist[file_artist][candidate.path] = (file_title, candidate)
            if title and artist:
                tag_artist = normalize(artist)
                exact[f"{tag_artist} - {tag_title}"][candidate.path] = replace(candidate, evidence="Теги")
                by_artist[tag_artist][candidate.path] = (tag_title, candidate)
        progress(index, len(files))
    matches = {}
    for track, previous in entries:
        artist, title = normalize(track.artist), normalize(track.title)
        candidates = tuple(exact[f"{artist} - {title}"].values())
        if not candidates:
            candidates = tuple(
                replace(candidate, evidence="Похожее название")
                for other_title, candidate in by_artist[artist].values()
                if len(title) > 4 and ratio(title, other_title) >= 88
            )
        fingerprint = {(item.path, item.size, item.mtime_ns) for item in candidates}
        old_fingerprint = {(item.path, item.size, item.mtime_ns) for item in previous.candidates}
        if previous.selected and fingerprint == old_fingerprint:
            matches[track.id] = previous
        else:
            matches[track.id] = classify(track, candidates)
    return matches, errors, len(files)


def lyrics3_offset(path: Path, size: int) -> int | None:
    """Find a bounded Lyrics3v2 footer, optionally followed by ID3v1."""
    footer_size = 15
    with path.open("rb") as file:
        end = size
        if size >= 128:
            file.seek(size - 128)
            if file.read(3) == b"TAG":
                end -= 128
        if end < footer_size:
            return None
        file.seek(end - footer_size)
        footer = file.read(footer_size)
        length = footer[:6]
        if footer[6:] != b"LYRICS200" or not length.isdigit():
            return None
        start = end - footer_size - int(length)
        if start <= 0 or int(length) < len(b"LYRICSBEGIN"):
            return None
        file.seek(start)
        if file.read(len(b"LYRICSBEGIN")) == b"LYRICSBEGIN":
            return start
    return None


def decode(candidate: Candidate) -> str | None:
    executable = shutil.which("ffmpeg")
    if not executable:
        raise ValueError("FFmpeg не найден. Добавьте папку с ffmpeg.exe в PATH и перезапустите Collector")
    path = Path(candidate.path)
    try:
        stat = path.stat()
        if stat.st_size != candidate.size or stat.st_mtime_ns != candidate.mtime_ns:
            return "Файл изменился. Просканируйте папку повторно"
        audio_end = lyrics3_offset(path, stat.st_size) if candidate.format == "MP3" else None
        # FFmpeg can mistake a Lyrics3v2 footer for an MP3 frame. Limit the
        # read to the audio and preceding tags, leaving the source untouched.
        source = f"subfile,,start,0,end,{audio_end},,:{path}" if audio_end else str(path)
        result = subprocess.run(
            [executable, "-hide_banner", "-nostdin", "-v", "error", "-xerror",
             "-protocol_whitelist", "file,subfile", "-i", source, "-map", "0:a:0", "-f", "null", "-"],
            capture_output=True, timeout=180, encoding="utf-8", errors="replace",
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        current = path.stat()
        if (current.st_size, current.st_mtime_ns) != (candidate.size, candidate.mtime_ns):
            return "Файл изменился во время проверки. Просканируйте папку повторно"
    except (OSError, subprocess.TimeoutExpired) as error:
        return str(error)
    if result.returncode:
        message = re.sub(r"\s+", " ", result.stderr).strip()
        return message[:350] or "Ошибка декодирования"
    return None


def verify_track(track: Track, match: Match, candidate: Candidate) -> Match:
    error = decode(candidate)
    if error:
        return replace(match, status="Ошибка", note=error, decoded=False)
    quality = classify(track, match.candidates, candidate)
    status = "Проверено" if quality.status == "Импортировано" else quality.status
    return replace(quality, status=status, note=f"Декодирование прошло. {quality.note}".strip(), decoded=True)


def verify_library(
    library: Library, should_pause: Callable[[], bool], progress: Progress,
) -> tuple[int, int, int]:
    pending = []
    for track, match in library.entries():
        candidate = match.selected_audio()
        if candidate and match.needs_verification():
            pending.append((track, match, candidate))

    completed = errors = 0
    progress(0, len(pending))
    for track, match, candidate in pending:
        if should_pause():
            break
        updated = verify_track(track, match, candidate)
        library.save_matches({track.id: updated})
        completed += 1
        errors += not updated.decoded
        progress(completed, len(pending))
    return completed, len(pending), errors
