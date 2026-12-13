#!/usr/bin/env bash
# Lists likely layout problems after a build. Heuristic: some hits may be fine.
# Usage: bash pdf/build.sh && bash pdf/check.sh > report.txt
cd "$(dirname "$0")"

echo "== 1. Characters missing from the font (shown as empty boxes)"
grep "Missing character" main.log | sort | uniq -c

echo
echo "== 2. Raw Markdown left in the text (code blocks and inline code skipped)"
awk '
  /\\begin\{CodeVerbatim\}/ { v = 1 }
  /\\end\{CodeVerbatim\}/   { v = 0; next }
  v { next }
  {
    s = $0
    # Inline code from the filter: \texorpdfstring{\lr{\texttt{X}}}{X}
    gsub(/\\texorpdfstring\{\\lr\{\\texttt\{(\\[{}]|\{\}|[^{}])*\}\}\}\{(\\[{}]|\{\}|[^{}])*\}/, "", s)
    gsub(/\\texttt\{(\\[{}]|\{\}|[^{}])*\}/, "", s)
    if (s ~ /\\#\\#|```|\*\*|sandbox:|^#+ |\]\(/)
      print FILENAME ":" FNR ": " $0
  }
' build/[0-9]*.tex

echo
echo "== 3. Brackets split across an English group (like 'bash)')"
grep -noE '\\lr\{[^{}]*\}' build/[0-9]*.tex |
  awk '{ s = $0; o = gsub(/[([]/, "", s); s = $0; c = gsub(/[])]/, "", s); if (o != c) print }'

echo
echo "== 4. Lines wider than the page (Overfull hbox)"
grep -c "Overfull \\\\hbox" main.log
grep -A1 "Overfull \\\\hbox" main.log | grep -v '^--$' | cut -c1-140