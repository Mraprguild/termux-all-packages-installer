#!/usr/bin/env bash
# MRAPRGUILD Termux All Essential Packages Installer
# Designed for the official Termux environment, not Android's system shell.
set -uo pipefail

RED=$'\033[1;31m'; GREEN=$'\033[1;32m'; YELLOW=$'\033[1;33m'
BLUE=$'\033[1;34m'; CYAN=$'\033[1;36m'; NC=$'\033[0m'
FAILED_PACKAGES=()
FAILED_PYTHON=()
SUCCESS_COUNT=0
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="${HOME:-/tmp}/.mraprguild-installer"
LOG_FILE="$LOG_DIR/install.log"
DRY_RUN=0
WITH_PYTHON=0
WITH_OPTIONAL_REPOS=0
WITH_STORAGE=0

usage() {
  cat <<'HELP'
Usage: bash install.sh [options]
  --dry-run          Print the plan without making changes
  --python-tools     Also install selected pip applications (via pipx)
  --optional-repos   Enable root-repo and x11-repo
  --storage          Request Android shared-storage permission
  -h, --help         Show this message
No flags: install essential Termux packages only.
HELP
}
while (($#)); do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --python-tools) WITH_PYTHON=1 ;;
    --optional-repos) WITH_OPTIONAL_REPOS=1 ;;
    --storage) WITH_STORAGE=1 ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

if [[ "$DRY_RUN" -eq 0 ]]; then
  if [[ -z "${PREFIX:-}" || "$PREFIX" != /data/data/com.termux/files/usr || ! -x "$PREFIX/bin/pkg" ]]; then
    printf 'Error: run inside the official Termux shell (not Android sh, proot or a generic terminal).\n' >&2
    exit 1
  fi
  umask 077
  mkdir -p "$LOG_DIR" || exit 1
  touch "$LOG_FILE" || exit 1
fi

banner() {
  printf '%b\n' "${CYAN}╔════════════════════════════════════════════╗"
  printf '%b\n' "║     MRAPRGUILD • TERMUX INSTALLER          ║"
  printf '%b\n' "╚════════════════════════════════════════════╝${NC}"
}
run_step() {
  local label="$1"; shift
  printf '%b\n' "${BLUE}▶ $label${NC}"
  if ((DRY_RUN)); then printf '  DRY RUN:'; printf ' %q' "$@"; printf '\n'; return 0; fi
  if "$@" >>"$LOG_FILE" 2>&1; then
    printf '%b\n' "${GREEN}✓ $label${NC}"
  else
    printf '%b\n' "${RED}✗ $label failed. See $LOG_FILE${NC}" >&2
    return 1
  fi
}
install_package() {
  local item="$1"
  if [[ ! "$item" =~ ^[a-zA-Z0-9][a-zA-Z0-9+._-]*$ ]]; then
    printf 'Invalid package name: %s\n' "$item" >&2
    return 2
  fi
  if ((DRY_RUN)); then printf '  • %s\n' "$item"; return 0; fi
  if dpkg-query -W -f='${Status}' "$item" 2>/dev/null | grep -q '^install ok installed$'; then
    printf '%b\n' "${GREEN}✓ already installed: $item${NC}"
    SUCCESS_COUNT=$((SUCCESS_COUNT+1))
    return 0
  fi
  if pkg install -y "$item" >>"$LOG_FILE" 2>&1; then
    printf '%b\n' "${GREEN}✓ installed: $item${NC}"
    SUCCESS_COUNT=$((SUCCESS_COUNT+1))
  else
    printf '%b\n' "${YELLOW}! failed: $item (see log)${NC}"
    FAILED_PACKAGES+=("$item")
  fi
}
install_list() {
  local category="$1"; shift
  local item
  printf '%b\n' "\n${CYAN}[$category]${NC}"
  for item in "$@"; do install_package "$item" || return 1; done
}
python_tools() {
  local item
  run_step 'Install pipx and Python build tools' pkg install -y pipx python || return 1
  # Termux's Python is externally managed: avoid upgrading pip via pip.
  for item in yt-dlp speedtest-cli; do
    if ((DRY_RUN)); then printf '  pipx install %s\n' "$item"; continue; fi
    if pipx install "$item" >>"$LOG_FILE" 2>&1; then
      printf '%b\n' "${GREEN}✓ pipx: $item${NC}"
    else
      FAILED_PYTHON+=("$item")
      printf '%b\n' "${YELLOW}! pipx failed: $item${NC}"
    fi
  done
  cat <<'NOTE'
Python libraries (requests, flask, rich, colorama):
  Create an isolated environment:
    python -m venv ~/.venvs/mraprguild
    source ~/.venvs/mraprguild/bin/activate
    pip install requests flask rich colorama
NOTE
}
main() {
  banner
  if [[ ! -r "$SCRIPT_DIR/packages.list" ]]; then
    printf 'Missing packages.list beside install.sh\n' >&2
    exit 1
  fi
  local item section=''
  if (( ! DRY_RUN )); then
    run_step 'Refresh package lists' pkg update -y || exit 1
    run_step 'Upgrade existing packages' pkg upgrade -y || exit 1
  else
    run_step 'Refresh package lists' pkg update -y
    run_step 'Upgrade existing packages' pkg upgrade -y
  fi
  if ((WITH_STORAGE)); then
    if ((DRY_RUN)) || command -v termux-setup-storage >/dev/null 2>&1; then
      run_step 'Request storage access' termux-setup-storage || FAILED_PACKAGES+=(storage-permission)
    else
      printf '%b\n' "${YELLOW}Storage utility unavailable.${NC}"
      FAILED_PACKAGES+=(storage-permission)
    fi
  fi
  while IFS= read -r item || [[ -n "$item" ]]; do
    item="${item%$'\r'}"
    [[ -z "$item" || "$item" =~ ^[[:space:]]*# ]] && {
      if [[ "$item" == '# Optional Termux repositories' ]]; then section='repos';
      elif [[ "$item" == '# Python tools installed through pip' ]]; then section='python'; fi
      continue
    }
    [[ "$section" == 'python' ]] && continue
    if [[ "$section" == 'repos' ]]; then
      if ((WITH_OPTIONAL_REPOS)); then install_package "$item" || exit 1; fi
      continue
    fi
    install_package "$item" || exit 1
  done < "$SCRIPT_DIR/packages.list"
  if ((WITH_PYTHON)); then
    python_tools || FAILED_PYTHON+=(pipx-setup)
  fi
  printf '%b\n' "\n${CYAN}Installation summary${NC}"
  if ((DRY_RUN)); then printf 'Dry run complete. Nothing changed.\n'; return 0; fi
  printf 'Installed or already present: %d\nFailed packages or steps: %d\nLog: %s\n' "$SUCCESS_COUNT" "${#FAILED_PACKAGES[@]}" "$LOG_FILE"
  if (("${#FAILED_PACKAGES[@]}" > 0)); then printf 'Failed: %s\n' "${FAILED_PACKAGES[*]}"; fi
  if (("${#FAILED_PYTHON[@]}" > 0)); then printf 'Failed pipx: %s\n' "${FAILED_PYTHON[*]}"; fi
  if ((${#FAILED_PACKAGES[@]} > 0 || ${#FAILED_PYTHON[@]} > 0)); then return 1; fi
  return 0
}
main "$@"
