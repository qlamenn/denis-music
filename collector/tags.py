import re
from pathlib import Path

from mutagen.id3 import APIC, ID3, ID3NoHeaderError, TALB, TCON, TDRC, TIT2, TPE1, TPE2, TPOS, TRCK, USLT
from mutagen.mp4 import MP4, MP4Cover

from .library import Candidate, Cover, Metadata, Track

MAX_COVER_BYTES = 8 * 1024 * 1024
COVER_EXTENSIONS = {"image/jpeg": ".jpg", "image/png": ".png"}
ID3_TEXT = {
    "title": TIT2, "artist": TPE1, "album": TALB, "album_artist": TPE2, "genre": TCON,
    "year": TDRC, "track_number": TRCK, "disc_number": TPOS,
}
MP4_TEXT = {
    "title": "©nam", "artist": "©ART", "album": "©alb", "album_artist": "aART",
    "genre": "©gen", "year": "©day", "lyrics": "©lyr",
}
MP4_NUMBERS = {"track_number": "trkn", "disc_number": "disk"}


def image_cover(data: bytes) -> Cover | None:
    if not data or len(data) > MAX_COVER_BYTES:
        return None
    if data.startswith(b"\xff\xd8\xff"):
        return Cover("image/jpeg", data)
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return Cover("image/png", data)
    return None


def id3_tags(path: Path) -> ID3:
    try:
        return ID3(path)
    except ID3NoHeaderError:
        return ID3()


def read_tags(track: Track, candidate: Candidate | None) -> tuple[Metadata, Cover | None]:
    fields = {}
    cover = None
    if candidate and candidate.format == "MP3":
        tags = id3_tags(Path(candidate.path))
        for field, frame_type in ID3_TEXT.items():
            frame = tags.get(frame_type.__name__)
            if frame and frame.text:
                fields[field] = str(frame.text[0])
        lyrics = tags.getall("USLT")
        if lyrics:
            fields["lyrics"] = lyrics[0].text
        cover = next((image_cover(frame.data) for frame in tags.getall("APIC") if frame.type == 3), None)
    elif candidate and candidate.format == "M4A":
        tags = MP4(candidate.path).tags or {}
        for field, key in MP4_TEXT.items():
            fields[field] = tags.get(key, [""])[0]
        for field, key in MP4_NUMBERS.items():
            number, total = tags.get(key, [(0, 0)])[0]
            fields[field] = (f"{number}/{total}" if total else str(number)) if number else ""
        images = tags.get("covr", [])
        if images:
            cover = image_cover(bytes(images[0]))
    fields.update(title=track.title, artist=track.artist, album=track.album)
    return Metadata(**fields), cover


def validate_metadata(metadata: Metadata) -> None:
    if not metadata.title or not metadata.artist:
        raise ValueError("Укажите название и исполнителя.")
    if metadata.year and not re.fullmatch(r"[0-9]{4}(?:-[0-9]{2}(?:-[0-9]{2})?)?", metadata.year):
        raise ValueError("Год укажите в формате ГГГГ, ГГГГ-ММ или ГГГГ-ММ-ДД.")
    for label, value in (("трека", metadata.track_number), ("диска", metadata.disc_number)):
        if value and not re.fullmatch(r"[0-9]{1,5}(?:/[0-9]{1,5})?", value):
            raise ValueError(f"Номер {label} укажите в формате «номер» или «номер/всего».")
        if value and any(int(number) < 1 or int(number) > 65535 for number in value.split("/")):
            raise ValueError(f"Номер {label} должен быть от 1 до 65535.")


def write_tags(path: Path, format_name: str, metadata: Metadata, cover: Cover | None) -> None:
    if format_name == "MP3":
        tags = id3_tags(path)
        for field, frame_type in ID3_TEXT.items():
            key = frame_type.__name__
            tags.delall(key)
            value = getattr(metadata, field)
            if value:
                tags.add(frame_type(encoding=3, text=[value]))
        for frame in tags.getall("APIC"):
            if frame.type == 3:
                del tags[frame.HashKey]
        if cover:
            description = "Обложка"
            while f"APIC:{description}" in tags:
                description += " "
            tags.add(APIC(encoding=3, mime=cover.mime, type=3, desc=description, data=cover.data))
        tags.delall("USLT")
        if metadata.lyrics:
            tags.add(USLT(encoding=3, lang="und", desc="", text=metadata.lyrics))
        tags.save(path)
    elif format_name == "M4A":
        audio = MP4(path)
        if audio.tags is None:
            audio.add_tags()
        for field, key in MP4_TEXT.items():
            audio.tags.pop(key, None)
            value = getattr(metadata, field)
            if value:
                audio.tags[key] = [value]
        for field, key in MP4_NUMBERS.items():
            audio.tags.pop(key, None)
            value = getattr(metadata, field)
            if value:
                number, _, total = value.partition("/")
                audio.tags[key] = [(int(number), int(total or "0"))]
        audio.tags.pop("covr", None)
        if cover:
            kind = MP4Cover.FORMAT_JPEG if cover.mime == "image/jpeg" else MP4Cover.FORMAT_PNG
            audio.tags["covr"] = [MP4Cover(cover.data, imageformat=kind)]
        audio.save()
