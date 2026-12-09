import argparse
from pathlib import Path

from dedupx.cleaner import apply_action
from dedupx.scanner import scan_directory


def format_size(num_bytes: int) -> str:
    units = ["B", "KB", "MB", "GB", "TB"]
    size = float(num_bytes)
    for unit in units:
        if size < 1024 or unit == units[-1]:
            return f"{size:.2f} {unit}" if unit != "B" else f"{int(size)} B"
        size /= 1024
    return f"{num_bytes} B"


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Detector y limpiador de archivos duplicados y pesados.")
    parser.add_argument("target", type=Path, help="Carpeta a escanear.")
    parser.add_argument("--top", type=int, default=5, help="Cantidad de archivos más pesados a mostrar (por defecto: 5).")

    mode_group = parser.add_mutually_exclusive_group()
    mode_group.add_argument(
        "--quarantine",
        type=Path,
        default=None,
        help="Mueve los duplicados sobrantes a esta carpeta en vez de borrarlos.",
    )
    mode_group.add_argument(
        "--delete",
        action="store_true",
        help="Elimina de forma permanente los duplicados sobrantes (conserva 1 copia).",
    )
    return parser


def run() -> None:
    parser = build_parser()
    args = parser.parse_args()

    if not args.target.exists() or not args.target.is_dir():
        parser.error(f"La ruta '{args.target}' no es una carpeta válida.")

    result = scan_directory(args.target, top_n=max(args.top, 0))
    largest_files: list[tuple[Path, int]] = result["largest_files"]  # type: ignore[assignment]
    duplicate_groups: list[list[Path]] = result["duplicate_groups"]  # type: ignore[assignment]
    wasted_bytes: int = result["wasted_bytes"]  # type: ignore[assignment]
    total_files: int = result["total_files"]  # type: ignore[assignment]

    print(f"\nCarpeta analizada: {args.target}")
    print(f"Total de archivos escaneados: {total_files}")

    if largest_files:
        print(f"\n--- Top {len(largest_files)} archivos más pesados ---")
        for idx, (path, size) in enumerate(largest_files, start=1):
            print(f"{idx}. [{format_size(size)}] {path}")

    print(f"\n--- Grupos de duplicados encontrados: {len(duplicate_groups)} ---")
    print(f"Espacio duplicado recuperable: {format_size(wasted_bytes)}")

    for idx, group in enumerate(duplicate_groups, start=1):
        size = group[0].stat().st_size
        print(f"\nGrupo {idx} ({format_size(size)} c/u):")
        print(f"  [ORIGINAL]  {group[0]}")
        for dup in group[1:]:
            print(f"  [DUPLICADO] {dup}")

    if not duplicate_groups:
        print("No se encontraron archivos duplicados.")
        return

    if args.delete:
        count, freed = apply_action(duplicate_groups, action="delete")
        print(f"\nEliminados {count} archivos duplicados. Espacio liberado: {format_size(freed)}.")
    elif args.quarantine is not None:
        count, freed = apply_action(duplicate_groups, action="quarantine", quarantine_dir=args.quarantine)
        print(
            f"\nMovidos {count} archivos duplicados a '{args.quarantine}'. "
            f"Espacio apartado: {format_size(freed)}."
        )
    else:
        print("\nModo simulación (--dry-run): no se ha borrado ni movido ningún archivo.")
        print("Usa --quarantine <carpeta> o --delete para actuar sobre los duplicados.")