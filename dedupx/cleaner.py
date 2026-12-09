from pathlib import Path
import shutil


def apply_action(
    duplicate_groups: list[list[Path]],
    action: str,
    quarantine_dir: Path | None = None,
) -> tuple[int, int]:
    """
    Conserva siempre el primer archivo de cada grupo como original.
    Devuelve (archivos_procesados, bytes_liberados).
    """
    if action == "dry-run":
        return 0, 0

    processed_count = 0
    freed_bytes = 0

    if action == "quarantine" and quarantine_dir is not None:
        quarantine_dir.mkdir(parents=True, exist_ok=True)

    for group in duplicate_groups:
        duplicates = group[1:]  # Dejamos group[0] intacto
        for dup_path in duplicates:
            try:
                size = dup_path.stat().st_size
                if action == "delete":
                    dup_path.unlink()
                elif action == "quarantine" and quarantine_dir is not None:
                    dest = quarantine_dir / dup_path.name
                    counter = 1
                    while dest.exists():
                        dest = quarantine_dir / f"{dup_path.stem}_{counter}{dup_path.suffix}"
                        counter += 1
                    shutil.move(str(dup_path), str(dest))
                processed_count += 1
                freed_bytes += size
            except OSError:
                continue

    return processed_count, freed_bytes