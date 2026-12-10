
#!/bin/sh

set -eu

TARGET=""
TOP_N=5
MODE="dry-run"
QUARANTINE_DIR=""

format_bytes() {
    awk -v b="$1" 'BEGIN {
        split("B KiB MiB GiB TiB", u)
        i = 1
        while (b >= 1024 && i < 5) {
            b /= 1024
            i++
        }
        if (i == 1)
            printf "%d %s\n", b, u[i]
        else
            printf "%.2f %s\n", b, u[i]
    }'
}

get_sha256() {
    sha256 -q "$1"
}

get_size() {
    stat -f%z "$1"
}

usage() {
    echo "Uso: $0 <carpeta> [--top N] [--quarantine <dir> | --delete]" >&2
    exit 1
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --top)
            [ "$#" -ge 2 ] || usage
            TOP_N="$2"
            shift 2
            ;;
        --quarantine)
            [ "$#" -ge 2 ] || usage
            MODE="quarantine"
            QUARANTINE_DIR="$2"
            shift 2
            ;;
        --delete)
            MODE="delete"
            shift
            ;;
        --dry-run)
            MODE="dry-run"
            shift
            ;;
        -*)
            echo "Opción desconocida: $1" >&2
            usage
            ;;
        *)
            if [ -z "$TARGET" ]; then
                TARGET="$1"
            fi
            shift
            ;;
    esac
done

case "$TOP_N" in
    ''|*[!0-9]*)
        echo "Error: --top debe ser un número entero positivo." >&2
        exit 1
        ;;
esac

[ -n "$TARGET" ] && [ -d "$TARGET" ] || usage

if [ "$MODE" = "quarantine" ] && [ -z "$QUARANTINE_DIR" ]; then
    echo "Error: --quarantine requiere una carpeta de destino." >&2
    exit 1
fi

TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/duplicates.XXXXXX")

cleanup() {
    rm -rf "$TMP_DIR"
}

trap cleanup EXIT HUP INT TERM

ALL_FILES_TSV="$TMP_DIR/files.tsv"
HASH_MAP="$TMP_DIR/hashes.tsv"
BY_SIZE="$TMP_DIR/by_size.tsv"
DUP_SIZES="$TMP_DIR/dup_sizes.txt"
SORTED_HASHES="$TMP_DIR/sorted_hashes.tsv"
DUP_HASHES="$TMP_DIR/dup_hashes.txt"

: > "$ALL_FILES_TSV"
: > "$HASH_MAP"

# Escaneo de archivos.
# Se usa find -exec para evitar problemas con espacios en los nombres.

find "$TARGET" -type f -exec sh -c '
    for file do
        size=$(stat -f%z "$file" 2>/dev/null) || continue
        printf "%s\t%s\n" "$size" "$file"
    done
' sh {} + > "$ALL_FILES_TSV"

total_files=$(wc -l < "$ALL_FILES_TSV" | tr -d ' ')

echo ""
echo "Carpeta analizada: $TARGET"
echo "Total de archivos escaneados: $total_files"

# Top de archivos más grandes.

if [ "$TOP_N" -gt 0 ] && [ "$total_files" -gt 0 ]; then
    echo ""
    echo "--- Top $TOP_N archivos más pesados ---"

    sort -t "$(printf '\t')" -k1,1nr "$ALL_FILES_TSV" |
        head -n "$TOP_N" |
        awk -F '\t' -v OFS='\t' '{ print NR, $1, $2 }' |
        while IFS="$(printf '\t')" read -r idx size fpath; do
            printf "%s. [%s] %s\n" \
                "$idx" "$(format_bytes "$size")" "$fpath"
        done
fi

# Agrupar candidatos por tamaño.

awk -F '\t' '$1 > 0 { print $1 "\t" $2 }' "$ALL_FILES_TSV" |
    sort -t "$(printf '\t')" -k1,1n > "$BY_SIZE"

cut -f1 "$BY_SIZE" | uniq -d > "$DUP_SIZES"

# Calcular SHA-256 únicamente para archivos del mismo tamaño.

while IFS= read -r sz; do
    awk -F '\t' -v s="$sz" '$1 == s { print $2 }' "$BY_SIZE" |
    while IFS= read -r fpath; do
        h=$(get_sha256 "$fpath") || continue
        printf "%s\t%s\t%s\n" "$h" "$sz" "$fpath"
    done
done < "$DUP_SIZES" > "$HASH_MAP"

sort -t "$(printf '\t')" -k1,1 "$HASH_MAP" > "$SORTED_HASHES"

cut -f1 "$SORTED_HASHES" | uniq -d > "$DUP_HASHES"

group_count=$(wc -l < "$DUP_HASHES" | tr -d ' ')

wasted_bytes=0

while IFS= read -r h; do
    awk -F '\t' -v target_h="$h" '
        $1 == target_h {
            if (count == 0)
                size = $2
            count++
        }
        END {
            if (count > 1)
                print size * (count - 1)
            else
                print 0
        }
    ' "$SORTED_HASHES" |
    while IFS= read -r amount; do
        echo "$amount"
    done
done < "$DUP_HASHES" > "$TMP_DIR/wasted.txt"

wasted_bytes=$(awk '{ total += $1 } END { print total+0 }' "$TMP_DIR/wasted.txt")

echo ""
echo "--- Grupos de duplicados encontrados: $group_count ---"
echo "Espacio duplicado recuperable: $(format_bytes "$wasted_bytes")"

if [ "$group_count" -eq 0 ]; then
    echo "No se encontraron archivos duplicados."
    exit 0
fi

if [ "$MODE" = "quarantine" ]; then
    mkdir -p "$QUARANTINE_DIR"
fi

group_idx=0
processed=0
freed=0

# Procesamiento de grupos de duplicados.

while IFS= read -r h; do
    group_idx=$((group_idx + 1))

    GROUP_FILE="$TMP_DIR/group_$group_idx"

    awk -F '\t' -v target_h="$h" '
        $1 == target_h {
            print $2 "\t" $3
        }
    ' "$SORTED_HASHES" > "$GROUP_FILE"

    first_item=1

    echo ""

    while IFS="$(printf '\t')" read -r item_size item_path; do
        if [ "$first_item" -eq 1 ]; then
            echo "Grupo $group_idx ($(format_bytes "$item_size") c/u):"
            echo "  [ORIGINAL]  $item_path"
            first_item=0
            continue
        fi

        echo "  [DUPLICADO] $item_path"

        if [ "$MODE" = "delete" ]; then
            if rm -f "$item_path"; then
                processed=$((processed + 1))
                freed=$((freed + item_size))
            fi

        elif [ "$MODE" = "quarantine" ]; then
            base_name=$(basename "$item_path")
            stem=${base_name%.*}
            ext=""

            case "$base_name" in
                .*|*.*)
                    case "$base_name" in
                        .* ) ;;
                        *.*) ext=".${base_name##*.}" ;;
                    esac
                    ;;
            esac

            dest="$QUARANTINE_DIR/$base_name"
            n=1

            while [ -e "$dest" ]; do
                dest="$QUARANTINE_DIR/${stem}_${n}${ext}"
                n=$((n + 1))
            done

            if mv "$item_path" "$dest"; then
                processed=$((processed + 1))
                freed=$((freed + item_size))
            fi
        fi

    done < "$GROUP_FILE"

done < "$DUP_HASHES"

echo ""

if [ "$MODE" = "delete" ]; then
    echo "Eliminados $processed archivos duplicados."
    echo "Espacio liberado: $(format_bytes "$freed")."

elif [ "$MODE" = "quarantine" ]; then
    echo "Movidos $processed archivos duplicados a '$QUARANTINE_DIR'."
    echo "Espacio apartado: $(format_bytes "$freed")."

else
    echo "Modo simulación (--dry-run): no se ha borrado ni movido ningún archivo."
    echo "Usa --quarantine <carpeta> o --delete para actuar sobre los duplicados."
fi
