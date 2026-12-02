#!/usr/bin/env bash
# Flags German text in Dart code of the app outside the ARB layer (V23-VER-01).
#
#   bash scripts/check-l10n.sh
#
# German texts belong in app/lib/l10n/app_de.arb (with their English twin in app_en.arb).
# The check looks at every line of app/lib/**/*.dart except app/lib/l10n/ and app/lib/src/rust/
# (generated) that contains a German umlaut or ß, or a common German word, inside a string
# literal. Comment-only lines are skipped. It is a heuristic: a hit is either moved to the ARB
# files or listed in scripts/l10n-allowlist.txt with a reason.
#
# Allow-list format, one entry per line: `path|needle|reason`
#   path    file relative to the repository root
#   needle  text the flagged line must contain, or `*` for the whole file
#   reason  why the German text stays (required; an entry without a reason fails)
# An entry that matches no finding also fails, so the list cannot rot silently.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C.UTF-8

allowlist=scripts/l10n-allowlist.txt
# Umlauts and ß, or a German word on its own. Code identifiers such as `Vorlage` in a
# variable name do not match because the words are only checked on their own.
pattern='[äöüÄÖÜß]|\b(der|die|das|und|oder|nicht|ist|sind|wird|werden|mit|für|von|zum|zur|eine|einen|keine|Fehler|Datei|Bitte|Hinweis|Warnung|Speichern|Abbrechen|Öffnen|Einstellungen|Ergebnis|Eingabe|Bauteil|Netz|Leitung|Spannung|Verlust|Verlustleistung|Projekt|Schaltung|Modulationsgrad|Phasenstrom|Spitze|Schaltplan|Ungültig|Wert)\b'

status=0

# Validate the allow-list first: every entry needs a path, a needle and a reason.
declare -a entries=()
line_no=0
while IFS= read -r line || [[ -n "$line" ]]; do
  line_no=$((line_no + 1))
  [[ -z "${line// /}" || "$line" == \#* ]] && continue
  IFS='|' read -r path needle reason <<< "$line"
  if [[ -z "${path:-}" || -z "${needle:-}" || -z "${reason// /}" ]]; then
    echo "$allowlist:$line_no: entry needs path|needle|reason" >&2
    status=1
    continue
  fi
  if [[ ! -f "$path" ]]; then
    echo "$allowlist:$line_no: no such file: $path" >&2
    status=1
    continue
  fi
  entries+=("$line")
done < "$allowlist"

declare -a used=()
for e in "${entries[@]}"; do used+=("0"); done

findings=0
while IFS= read -r hit; do
  file=${hit%%:*}
  rest=${hit#*:}
  lno=${rest%%:*}
  text=${rest#*:}
  # Skip comment-only lines (the German in doc comments is not user-facing).
  [[ "$text" =~ ^[[:space:]]*// ]] && continue
  # A flagged line must contain a quoted string; code lines with a German word as an identifier
  # are not user text.
  [[ "$text" == *"'"* || "$text" == *'"'* ]] || continue
  allowed=0
  for i in "${!entries[@]}"; do
    IFS='|' read -r path needle _reason <<< "${entries[$i]}"
    [[ "$path" == "$file" ]] || continue
    if [[ "$needle" == "*" || "$text" == *"$needle"* ]]; then
      allowed=1
      used[$i]=$((used[$i] + 1))
      break
    fi
  done
  if [[ $allowed -eq 0 ]]; then
    printf '%s:%s: German text outside the ARB files:\n    %s\n' "$file" "$lno" "${text#"${text%%[![:space:]]*}"}"
    findings=$((findings + 1))
  fi
done < <(grep -rnP --include='*.dart' "$pattern" app/lib | grep -vP '^app/lib/(l10n/|src/rust/)' || true)

for i in "${!entries[@]}"; do
  if [[ "${used[$i]}" -eq 0 ]]; then
    echo "$allowlist: entry matches nothing (remove it): ${entries[$i]}" >&2
    status=1
  fi
done

if [[ $findings -gt 0 ]]; then
  echo
  echo "check-l10n: $findings German text(s) outside app/lib/l10n. Move them to app_de.arb and app_en.arb, or add an allow-list entry with a reason to $allowlist." >&2
  status=1
fi
if [[ $status -eq 0 ]]; then
  echo "check-l10n passed: no German text outside the ARB files"
fi
exit $status
