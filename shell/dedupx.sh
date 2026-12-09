#!/usr/bin/env bash
set -euo pipefail

TARGET=""
TOP_N=5
MODE="dry-run"
QUARANTINE_DIR=""

format_bytes() {
  local bytes=$1
  if command -v numfmt >/dev/null 2>&1; then
    numfmt --to=iec-i --suffix=B "$bytes"
  else
    awk -v b="$bytes" 'BEGIN {
      split("B KiB MiB GiB TiB", u)
      i = 1
      while (b >= 1024 && i < 5) { b /= 1024; i++ }
      if (i == 1) printf "%d %s\n", b, u[i]
      else printf "%.2f %s\n", b, u[i]
    }'
  fi
}

get_sha256() {
  local file="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$file" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$file" | awk '{print $1}'
  else
    echo "Error: se requiere sha256sum o shasum" >&2
    exit 1
  fi
}

get_size() {
  local file="$1"
  if stat -c%s "$file" >/dev/null 2>&1; then
    stat -c%s "$file"
  else
    stat -f%z "$file"
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --top)
      TOP_N="${2:-5}"
      shift 2
      ;;
    --quarantine)
      MODE="quarantine"
      QUARANTINE_DIR="${2:-}"
      shift 2
      ;;
    --delete)
      MODE="delete"
      shift
      ;;
    -*)
      echo "Opción desconocida: $1" >&2
      exit 1
      ;;
    *)
      if [[ -z "$TARGET" ]]; then
        TARGET="$1"
      fi
      shift
      ;;
  esac
done

if [[ -z "$TARGET" || ! -d "$TARGET" ]]; then
  echo "Uso: $0 <carpeta> [--top N] [--quarantine <dir> | --delete]" >&2
  exit 1
fi

if [[ "$MODE" == "quarantine" && -z "$QUARANTINE_DIR" ]]; then
  echo "Error: --quarantine requiere una carpeta de destino." >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

ALL_FILES_TSV="$TMP_DIR/files.tsv"
: > "$ALL_FILES_TSV"

while IFS= read -r -d '' file; do
  size=$(get_size "$file" 2>/dev/null || echo "")
  [[ -n "$size" ]] && printf "%s\t%s\n" "$size" "$file" >> "$ALL_FILES_TSV"
done < <(find "$TARGET" -type f ! -type l -print0)

total_files=$(wc -l < "$ALL_FILES_TSV" | tr -d ' ')
echo ""
echo "Carpeta analizada: $TARGET"
echo "Total de archivos escaneados: $total_files"

if [[ "$TOP_N" -gt 0 && "$total_files" -gt 0 ]]; then
  echo ""
  echo "--- Top $TOP_N archivos más pesados ---"
  sort -t$'\t' -k1,1nr "$ALL_FILES_TSV" | head -n "$TOP_N" | nl -w1 -s'. ' | while IFS= read -r line; do
    idx="${line%%. *}"
    rest="${line#*. }"
    size="${rest%%$'\t'*}"
    fpath="${rest#*$'\t'}"
    printf "%s. [%s] %s\n" "$idx" "$(format_bytes "$size")" "$fpath"
  done
fi

# Agrupar candidatos por tamaño (> 0) y calcular SHA-256 solo si hay >= 2 archivos del mismo tamaño
HASH_MAP="$TMP_DIR/hashes.tsv"
: > "$HASH_MAP"

awk -F'\t' '$1 > 0 { print $1 "\t" $2 }' "$ALL_FILES_TSV" | sort -t$'\t' -k1,1n > "$TMP_DIR/by_size.tsv"
cut -f1 "$TMP_DIR/by_size.tsv" | uniq -d > "$TMP_DIR/dup_sizes.txt"

while IFS= read -r sz; do
  while IFS=$'\t' read -r _ fpath; do
    h=$(get_sha256 "$fpath")
    printf "%s\t%s\t%s\n" "$h" "$sz" "$fpath" >> "$HASH_MAP"
  done < <(awk -F'\t' -v s="$sz" '$1 == s { print }' "$TMP_DIR/by_size.tsv")
done < "$TMP_DIR/dup_sizes.txt"

sort -t$'\t' -k1,1 "$HASH_MAP" > "$TMP_DIR/sorted_hashes.tsv"
cut -f1 "$TMP_DIR/sorted_hashes.tsv" | uniq -d > "$TMP_DIR/dup_hashes.txt"

group_count=$(wc -l < "$TMP_DIR/dup_hashes.txt" | tr -d ' ')
wasted_bytes=0

while IFS= read -r h; do
  sz=$(awk -F'\t' -v target_h="$h" '$1 == target_h { print $2; exit }' "$TMP_DIR/sorted_hashes.tsv")
  cnt=$(awk -F'\t' -v target_h="$h" '$1 == target_h { c++ } END { print c+0 }' "$TMP_DIR/sorted_hashes.tsv")
  if [[ "$cnt" -gt 1 ]]; then
    wasted_bytes=$((wasted_bytes + sz * (cnt - 1)))
  fi
done < "$TMP_DIR/dup_hashes.txt"

echo ""
echo "--- Grupos de duplicados encontrados: $group_count ---"
echo "Espacio duplicado recuperable: $(format_bytes "$wasted_bytes")"

if [[ "$group_count" -eq 0 ]]; then
  echo "No se encontraron archivos duplicados."
  exit 0
fi

[[ "$MODE" == "quarantine" ]] && mkdir -p "$QUARANTINE_DIR"

group_idx=0
processed=0
freed=0

while IFS= read -r h; do
  group_idx=$((group_idx + 1))
  mapfile -t group_items < <(awk -F'\t' -v target_h="$h" '$1 == target_h { print $2 "\t" $3 }' "$TMP_DIR/sorted_hashes.tsv")
  first_sz="${group_items[0]%%$'\t'*}"
  first_path="${group_items[0]#*$'\t'}"

  echo ""
  echo "Grupo $group_idx ($(format_bytes "$first_sz") c/u):"
  echo "  [ORIGINAL]  $first_path"

  for ((i = 1; i < ${#group_items[@]}; i++)); do
    dup_sz="${group_items[$i]%%$'\t'*}"
    dup_path="${group_items[$i]#*$'\t'}"
    echo "  [DUPLICADO] $dup_path"

    if [[ "$MODE" == "delete" ]]; then
      rm -f -- "$dup_path"
      processed=$((processed + 1))
      freed=$((freed + dup_sz))
    elif [[ "$MODE" == "quarantine" ]]; then
      base_name="$(basename -- "$dup_path")"
      stem="${base_name%.*}"
      ext=""
      [[ "$base_name" == *.* && "$base_name" != .* ]] && ext=".${base_name##*.}"
      dest="$QUARANTINE_DIR/$base_name"
      n=1
      while [[ -e "$dest" ]]; do
        dest="$QUARANTINE_DIR/${stem}_${n}${ext}"
        n=$((n + 1))
      done
      mv -- "$dup_path" "$dest"
      processed=$((processed + 1))
      freed=$((freed + dup_sz))
    fi
  done
done < "$TMP_DIR/dup_hashes.txt"

echo ""
if [[ "$MODE" == "delete" ]]; then
  echo "Eliminados $processed archivos duplicados. Espacio liberado: $(format_bytes "$freed")."
elif [[ "$MODE" == "quarantine" ]]; then
  echo "Movidos $processed archivos duplicados a '$QUARANTINE_DIR'. Espacio apartado: $(format_bytes "$freed")."
else
  echo "Modo simulación (--dry-run): no se ha borrado ni movido ningún archivo."
  echo "Usa --quarantine <carpeta> o --delete para actuar sobre los duplicados."
fi