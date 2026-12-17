#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Uso: $0 [opcoes] <arquivo.md> [saida.pdf]"
  echo "Opcoes:"
  echo "  --avoid-table-page-break   Evita que tabelas e titulos sejam divididos entre paginas"
  echo "  --landscape, --paisagem    Gera o PDF em orientacao paisagem (folha deitada)"
  echo "  --max-pages N              Limita o PDF as N primeiras paginas (inteiro >= 1)"
  echo "Exemplo:"
  echo "  $0 --avoid-table-page-break requisitos-migracao-infraestrutura.md"
  echo "  $0 --landscape relatorio.md"
  echo "  $0 --max-pages 1 relatorio.md"
}

AVOID_BREAK=0
LANDSCAPE=0
MAX_PAGES=""
INPUT_MD=""
OUTPUT_PDF=""

while [[ $# -gt 0 ]]; do
  case $1 in
    --avoid-table-page-break)
      AVOID_BREAK=1
      shift
      ;;
    --landscape|--paisagem)
      LANDSCAPE=1
      shift
      ;;
    --max-pages)
      if [ $# -lt 2 ]; then
        echo "Erro: --max-pages requer um numero (ex.: --max-pages 1)"
        usage
        exit 1
      fi
      MAX_PAGES="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      if [ -z "$INPUT_MD" ]; then
        INPUT_MD="$1"
      elif [ -z "$OUTPUT_PDF" ]; then
        OUTPUT_PDF="$1"
      else
        echo "Erro: Argumento invalido: $1"
        usage
        exit 1
      fi
      shift
      ;;
  esac
done

if [ -z "$INPUT_MD" ]; then
  usage
  exit 1
fi

if ! command -v pandoc >/dev/null 2>&1; then
  echo "Erro: pandoc nao encontrado no PATH."
  exit 1
fi

if ! command -v google-chrome >/dev/null 2>&1; then
  echo "Erro: google-chrome nao encontrado no PATH."
  exit 1
fi

if [ -n "$MAX_PAGES" ]; then
  if ! [[ "$MAX_PAGES" =~ ^[1-9][0-9]*$ ]]; then
    echo "Erro: --max-pages deve ser um inteiro >= 1 (recebido: '$MAX_PAGES')."
    exit 1
  fi
  if ! command -v gs >/dev/null 2>&1; then
    echo "Erro: --max-pages requer o Ghostscript (gs) no PATH."
    exit 1
  fi
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CSS_FILE="$SCRIPT_DIR/vscode-preview.css"

if [ ! -f "$INPUT_MD" ]; then
  INPUT_MD="$SCRIPT_DIR/$INPUT_MD"
fi

if [ ! -f "$INPUT_MD" ]; then
  echo "Erro: arquivo markdown nao encontrado: $INPUT_MD"
  exit 1
fi

if [ -z "$OUTPUT_PDF" ]; then
  ABS_INPUT="$(realpath "$INPUT_MD")"
  WORKSPACE_DIR="$(realpath -m "$SCRIPT_DIR/workspace")"
  BASENAME="$(basename "${INPUT_MD}")"

  if [[ "$ABS_INPUT" == "$WORKSPACE_DIR"/* ]]; then
    REL_PATH="${ABS_INPUT#$WORKSPACE_DIR/}"
    WORKSPACE_NAME="$(echo "$REL_PATH" | cut -d'/' -f1)"
    OUTPUT_PDF="$SCRIPT_DIR/output/$WORKSPACE_NAME/${BASENAME%.md}.pdf"
  else
    OUTPUT_PDF="$SCRIPT_DIR/output/${BASENAME%.md}.pdf"
  fi
fi

if [ ! -f "$CSS_FILE" ]; then
  echo "Erro: CSS nao encontrado: $CSS_FILE"
  exit 1
fi

PANDOC_ARGS=(
  "--from=markdown+mark+emoji-implicit_figures"
  "--to=html5"
  "--standalone"
  "--embed-resources"
  "--resource-path=$(dirname "$INPUT_MD")"
  "--metadata" "title=$(basename "${INPUT_MD%.md}")"
  "--css" "$CSS_FILE"
  "--mathml"
)

if [ "$AVOID_BREAK" -eq 1 ]; then
  AVOID_CSS="$SCRIPT_DIR/avoid-page-break.css"
  if [ -f "$AVOID_CSS" ]; then
    PANDOC_ARGS+=("--css" "$AVOID_CSS")
  fi
fi

# Deve vir por ultimo para que o `@page { size }` sobrescreva o do CSS base.
if [ "$LANDSCAPE" -eq 1 ]; then
  LANDSCAPE_CSS="$SCRIPT_DIR/landscape.css"
  if [ -f "$LANDSCAPE_CSS" ]; then
    PANDOC_ARGS+=("--css" "$LANDSCAPE_CSS")
  fi
fi

mkdir -p "$(dirname "$OUTPUT_PDF")"

TMP_HTML="$(mktemp "${TMPDIR:-/tmp}/md2pdf-vscode.XXXXXX.html")"
TMP_PDF=""
trap 'rm -f "$TMP_HTML" "$TMP_PDF"' EXIT

pandoc "$INPUT_MD" "${PANDOC_ARGS[@]}" --output "$TMP_HTML"

HTML_URI="file://$(realpath "$TMP_HTML")"
OUTPUT_ABS="$(realpath -m "$OUTPUT_PDF")"

google-chrome \
  --headless \
  --disable-gpu \
  --allow-file-access-from-files \
  --no-sandbox \
  --no-pdf-header-footer \
  --print-to-pdf="$OUTPUT_ABS" \
  "$HTML_URI" >/dev/null 2>&1

# Recorta o PDF as N primeiras paginas (Ghostscript clampa se N > total).
if [ -n "$MAX_PAGES" ]; then
  TMP_PDF="$(mktemp "${TMPDIR:-/tmp}/md2pdf-slice.XXXXXX.pdf")"
  gs -sDEVICE=pdfwrite -dNOPAUSE -dBATCH -dQUIET \
     -dFirstPage=1 -dLastPage="$MAX_PAGES" \
     -sOutputFile="$TMP_PDF" "$OUTPUT_ABS"
  mv "$TMP_PDF" "$OUTPUT_ABS"
  TMP_PDF=""
  echo "PDF limitado as $MAX_PAGES primeira(s) pagina(s)."
fi

echo "PDF gerado em: $OUTPUT_ABS"
