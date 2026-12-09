from collections import defaultdict
import hashlib
from pathlib import Path

CHUNK_SIZE = 65536  # 64 KB
PARTIAL_SIZE = 4096  # 4 KB


def _hash_file(path: Path, max_bytes: int | None = None) -> str:
    hasher = hashlib.sha256()
    bytes_read = 0

    with path.open("rb") as f:
        while True:
            to_read = CHUNK_SIZE if max_bytes is None else min(CHUNK_SIZE, max_bytes - bytes_read)
            if to_read <= 0:
                break
            chunk = f.read(to_read)
            if not chunk:
                break
            hasher.update(chunk)
            bytes_read += len(chunk)

    return hasher.hexdigest()


def scan_directory(target_dir: Path, top_n: int = 5) -> dict[str, object]:
    files: list[tuple[Path, int]] = []

    for entry in target_dir.rglob("*"):
        if entry.is_file() and not entry.is_symlink():
            try:
                size = entry.stat().st_size
                files.append((entry, size))
            except OSError:
                continue

    # Top archivos más pesados
    largest_files = sorted(files, key=lambda item: item[1], reverse=True)[:top_n]

    # Paso 1: Agrupar por tamaño (archivos de tamaño único no tienen duplicados)
    by_size: dict[int, list[Path]] = defaultdict(list)
    for path, size in files:
        if size > 0:
            by_size[size].append(path)

    # Paso 2: Hash parcial (primeros 4 KB) para candidatos del mismo tamaño
    by_partial: dict[tuple[int, str], list[Path]] = defaultdict(list)
    for size, paths in by_size.items():
        if len(paths) < 2:
            continue
        for path in paths:
            try:
                partial_hash = _hash_file(path, max_bytes=PARTIAL_SIZE)
                by_partial[(size, partial_hash)].append(path)
            except OSError:
                continue

    # Paso 3: SHA-256 completo para confirmaciones finales
    duplicate_groups: list[list[Path]] = []
    wasted_bytes = 0

    for (size, _), paths in by_partial.items():
        if len(paths) < 2:
            continue
        by_full_hash: dict[str, list[Path]] = defaultdict(list)
        for path in paths:
            try:
                full_hash = _hash_file(path)
                by_full_hash[full_hash].append(path)
            except OSError:
                continue

        for group in by_full_hash.values():
            if len(group) > 1:
                duplicate_groups.append(group)
                wasted_bytes += size * (len(group) - 1)

    duplicate_groups.sort(key=lambda g: g[0].stat().st_size * (len(g) - 1), reverse=True)

    return {
        "total_files": len(files),
        "largest_files": largest_files,
        "duplicate_groups": duplicate_groups,
        "wasted_bytes": wasted_bytes,
    }