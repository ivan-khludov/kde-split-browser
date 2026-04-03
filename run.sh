#!/usr/bin/env bash
# Install split default browser: configurable URL markers → browser A, everything else → browser B.
# If already installed: prompt to uninstall only (no config questions); run again after that to install fresh.
# Run: bash run.sh

set -euo pipefail

# Defaults: first browser command, second browser command, URL substring markers for the first browser
DEFAULT_RU_ZONE_BROWSER=firefox
DEFAULT_OTHER_BROWSER=brave-browser
# Default markers: RU/SU/РФ TLDs; xn--p1ai is punycode for .рф in ASCII URLs
DEFAULT_URL_MARKERS='.ru .su .рф xn--p1ai'

BIN_DIR="${HOME}/.local/bin"
APP_DIR="${HOME}/.local/share/applications"
HANDLER="${BIN_DIR}/url-handler.sh"
DESKTOP="${APP_DIR}/split-browser.desktop"
DESKTOP_ID="split-browser.desktop"

log() {
  echo "$(date -Iseconds) $*" >&2
}

split_browser_installed() {
  [[ -f "$HANDLER" ]] || [[ -f "$DESKTOP" ]]
}

if split_browser_installed; then
  echo "Split Browser is already installed (handler and/or desktop entry is present)."
  read -r -p "Remove split-browser? [y/N]: " REMOVE_ANS
  REMOVE_ANS=${REMOVE_ANS#"${REMOVE_ANS%%[![:space:]]*}"}
  REMOVE_ANS=${REMOVE_ANS%"${REMOVE_ANS##*[![:space:]]}"}
  if [[ "${REMOVE_ANS,,}" != "y" && "${REMOVE_ANS,,}" != "yes" ]]; then
    echo "Cancelled. No changes made."
    exit 0
  fi

  echo "Removing split-browser..."
  had_handler=false
  had_desktop=false
  [[ -f "$HANDLER" ]] && had_handler=true
  [[ -f "$DESKTOP" ]] && had_desktop=true
  rm -f "$HANDLER" "$DESKTOP"
  log uninstall_completed handler_removed="${had_handler}" desktop_removed="${had_desktop}"
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APP_DIR" 2>/dev/null || true
  fi
  echo "Set your default web browser again in the system settings if http(s) links still point at the removed handler."
  exit 0
fi

echo "If the URL contains any marker (substring), it opens in the first browser; otherwise in the second."
echo "Separate markers with spaces or commas (e.g. ${DEFAULT_URL_MARKERS})."
echo "Shell commands must be terminal commands, not .desktop names (e.g. firefox, brave-browser)."
echo ""
read -r -p "URL markers / TLDs for the first browser [${DEFAULT_URL_MARKERS}]: " MARKERS_LINE
read -r -p "First browser command (matching URLs) [${DEFAULT_RU_ZONE_BROWSER}]: " RU_LINE
read -r -p "Second browser command (all other URLs) [${DEFAULT_OTHER_BROWSER}]: " OTHER_LINE

# Trim and normalize markers
MARKERS_LINE="${MARKERS_LINE#"${MARKERS_LINE%%[![:space:]]*}"}"
MARKERS_LINE="${MARKERS_LINE%"${MARKERS_LINE##*[![:space:]]}"}"
MARKERS_LINE=${MARKERS_LINE:-$DEFAULT_URL_MARKERS}
MARKERS_LINE=${MARKERS_LINE//,/ }

read -r -a URL_MARKERS_ARR <<< "$MARKERS_LINE"
declare -a URL_MARKERS=()
for m in "${URL_MARKERS_ARR[@]}"; do
  [[ -n "$m" ]] && URL_MARKERS+=("$m")
done
if [[ ${#URL_MARKERS[@]} -eq 0 ]]; then
  read -r -a URL_MARKERS <<< "$DEFAULT_URL_MARKERS"
fi

# Trim leading/trailing whitespace on browser lines
RU_LINE="${RU_LINE#"${RU_LINE%%[![:space:]]*}"}"
RU_LINE="${RU_LINE%"${RU_LINE##*[![:space:]]}"}"
OTHER_LINE="${OTHER_LINE#"${OTHER_LINE%%[![:space:]]*}"}"
OTHER_LINE="${OTHER_LINE%"${OTHER_LINE##*[![:space:]]}"}"
RU_LINE=${RU_LINE:-$DEFAULT_RU_ZONE_BROWSER}
OTHER_LINE=${OTHER_LINE:-$DEFAULT_OTHER_BROWSER}

read -r -a RU_ZONE_CMD <<< "$RU_LINE"
read -r -a OTHER_CMD <<< "$OTHER_LINE"

if [[ ${#RU_ZONE_CMD[@]} -eq 0 || ${#OTHER_CMD[@]} -eq 0 ]]; then
  echo "Error: both browser commands must be non-empty." >&2
  exit 1
fi

for token in "${RU_ZONE_CMD[@]}" "${OTHER_CMD[@]}"; do
  if [[ "${token,,}" == *.desktop ]]; then
    echo "Error: '${token}' looks like a .desktop id, not a terminal command." >&2
    echo "Use e.g. firefox or brave-browser (no .desktop)." >&2
    exit 1
  fi
done

MARKERS_SUMMARY=$(printf '%s ' "${URL_MARKERS[@]}")
MARKERS_SUMMARY=${MARKERS_SUMMARY%% }

RU_SUMMARY=$RU_LINE
OTHER_SUMMARY=$OTHER_LINE

patterns_lines=$(for w in "${URL_MARKERS[@]}"; do printf '  %q\n' "$w"; done)
ru_array_lines=$(for w in "${RU_ZONE_CMD[@]}"; do printf '  %q\n' "$w"; done)
other_array_lines=$(for w in "${OTHER_CMD[@]}"; do printf '  %q\n' "$w"; done)

mkdir -p "$BIN_DIR" "$APP_DIR"

cat > "$HANDLER" << EOF
#!/usr/bin/env bash
# URLs containing any PRIMARY_MARKERS substring → RU_ZONE_CMD; else OTHER_CMD.

log() {
  echo "\$(date -Iseconds) \$*" >&2
}
PRIMARY_MARKERS=(
${patterns_lines})
RU_ZONE_CMD=(
${ru_array_lines})
OTHER_CMD=(
${other_array_lines})

url="\${1:-}"
if [[ -z "\$url" ]]; then
  exit 0
fi

matches_primary_browser() {
  local u="\$1" m
  for m in "\${PRIMARY_MARKERS[@]}"; do
    [[ "\$u" == *"\$m"* ]] && return 0
  done
  return 1
}

if matches_primary_browser "\$url"; then
  log "cmd=PRIMARY url=\$url"
  exec "\${RU_ZONE_CMD[@]}" "\$url"
else
  log "cmd=OTHER url=\$url"
  exec "\${OTHER_CMD[@]}" "\$url"
fi
EOF
chmod +x "$HANDLER"

cat > "$DESKTOP" << EOF
[Desktop Entry]
Version=1.0
Name=Split Browser
Comment=Markers: ${MARKERS_SUMMARY} | first: ${RU_SUMMARY} | second: ${OTHER_SUMMARY}
Exec=${HANDLER} %u
Type=Application
Terminal=false
NoDisplay=true
NotShowIn=KDE
MimeType=x-scheme-handler/http;x-scheme-handler/https;
EOF

if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$APP_DIR" 2>/dev/null || true
fi

# Register URL handlers (same effect as picking “default web browser” in GUI)
xdg-mime default "$DESKTOP_ID" x-scheme-handler/http
xdg-mime default "$DESKTOP_ID" x-scheme-handler/https

if xdg-settings --help 2>&1 | grep -q default-web-browser; then
  xdg-settings set default-web-browser "$DESKTOP_ID" || true
fi

echo "Done."
log "install_completed markers=${MARKERS_SUMMARY} first=${RU_SUMMARY} second=${OTHER_SUMMARY}"
echo "  URL markers:    ${MARKERS_SUMMARY}"
echo "  First browser:  ${RU_SUMMARY}"
echo "  Second browser: ${OTHER_SUMMARY}"
echo "  Handler script: $HANDLER"
echo "  Desktop file:   $DESKTOP"
echo "Check: xdg-mime query default x-scheme-handler/https"
xdg-mime query default x-scheme-handler/https || true
echo ""
echo "If KDE still uses another browser: System Settings → Applications → Default Applications → Web Browser → Split Browser."
