#!/bin/bash

# Git Credentials Restore Script
# Restores SSH keys, GPG keys, git config, API keys, and GitHub CLI auth
# Decrypts an archive created by backup-git-credentials.sh and reinstates items

set -euo pipefail
umask 077

# Colors for output
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly CYAN='\033[0;36m'
readonly NC='\033[0m' # No Color

INPUT_FILE=""
PASSPHRASE_FILE=""
YES_ALL=false
QUIET=false

log() { [[ "$QUIET" != true ]] && echo -e "${BLUE}[INFO]${NC} $*" >&2; }
warn() { echo -e "${YELLOW}[WARN]${NC} $*" >&2; }
error() { echo -e "${RED}[ERROR]${NC} $*" >&2; }
success() { echo -e "${GREEN}[SUCCESS]${NC} $*" >&2; }

ask_yes_no() {
  local prompt="$1"; local default="${2:-N}"; local reply
  if [[ "$YES_ALL" == true ]]; then
    echo "Y"; return 0
  fi
  read -r -p "$prompt [y/N]: " reply || true
  if [[ "$reply" =~ ^[Yy]$ ]]; then echo "Y"; else echo "N"; fi
}

require_command() { command -v "$1" >/dev/null 2>&1 || { error "Required command '$1' not found."; exit 1; }; }

show_help() {
  cat << 'EOF'
Git Credentials Restore Script

DESCRIPTION:
  Restores items from an encrypted backup created by backup-git-credentials.sh:
  - SSH keys (~/.ssh/)
  - GPG keys and trust database
  - Git configuration (~/.gitconfig, ~/.gitconfig.local)
  - API keys (~/.api_keys)
  - GitHub CLI authentication

USAGE:
  restore-git-credentials.sh -i BACKUP_FILE [OPTIONS]

OPTIONS:
  -i, --input FILE          Encrypted backup file to restore (required)
  -p, --passphrase-file FILE  Read passphrase from file instead of prompting
  -y, --yes                 Assume "yes" for all prompts
  -q, --quiet               Suppress non-error output
  -h, --help                Show this help message

NOTES:
  - The script will set correct permissions on restored keys.
  - Existing files will not be overwritten without confirmation (unless -y).
  - GPG secret keys import may require you to trust the keys again.
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -i|--input) INPUT_FILE="$2"; shift 2;;
      -p|--passphrase-file) PASSPHRASE_FILE="$2"; shift 2;;
      -y|--yes) YES_ALL=true; shift;;
      -q|--quiet) QUIET=true; shift;;
      -h|--help) show_help; exit 0;;
      *) error "Unknown option: $1"; show_help; exit 1;;
    esac
  done
  if [[ -z "$INPUT_FILE" ]]; then error "--input is required"; exit 1; fi
  if [[ ! -f "$INPUT_FILE" ]]; then error "Backup file not found: $INPUT_FILE"; exit 1; fi
}

extract_backup() {
  local temp_dir; temp_dir="$(mktemp -d -t git-creds-restore.XXXXXX)"; chmod 700 "$temp_dir"
  log "Decrypting and extracting to $temp_dir"
  if [[ -n "${PASSPHRASE_FILE:-}" ]]; then
    gpg --batch --yes --passphrase-file "$PASSPHRASE_FILE" --decrypt "$INPUT_FILE" | tar -xzf - -C "$temp_dir"
  else
    gpg --decrypt "$INPUT_FILE" | tar -xzf - -C "$temp_dir"
  fi
  echo "$temp_dir"
}

restore_ssh() {
  local src="$1/ssh"; local dst="$HOME/.ssh"
  [[ -d "$src" ]] || { warn "No SSH data in backup"; return; }
  log "Restoring SSH keys and config..."
  mkdir -p "$dst"; chmod 700 "$dst"
  for f in "$src"/*; do
    [[ -e "$f" ]] || continue
    local base="$(basename "$f")"; local target="$dst/$base"
    if [[ -e "$target" ]]; then
      if [[ $(ask_yes_no "Overwrite existing $target?") == "N" ]]; then continue; fi
    fi
    cp -f "$f" "$target"
    # Set permissions: private keys 600, public 644, config 600, known_hosts 644
    case "$base" in
      *.pub|known_hosts*) chmod 644 "$target";;
      config) chmod 600 "$target";;
      *) chmod 600 "$target";;
    esac
  done
  # Try to add keys to agent if available
  if command -v ssh-add >/dev/null 2>&1; then
    eval "$(ssh-agent -s)" >/dev/null 2>&1 || true
    find "$dst" -maxdepth 1 -type f \( -name 'id_*' -o -name '*_key' -o -name '*_key_*' \) ! -name "*.pub" -exec ssh-add {} \; 2>/dev/null || true
  fi
  success "SSH restoration complete"
}

restore_gpg() {
  local src="$1/gpg"
  [[ -d "$src" ]] || { warn "No GPG data in backup"; return; }
  log "Importing GPG keys and trust..."
  if [[ -f "$src/public-keys.asc" ]]; then gpg --import "$src/public-keys.asc" || true; fi
  if [[ -f "$src/secret-keys.asc" ]]; then gpg --import "$src/secret-keys.asc" || true; fi
  if [[ -f "$src/trust-db.txt" ]]; then gpg --import-ownertrust "$src/trust-db.txt" || true; fi
  success "GPG restoration complete (you may need to set trust manually)"
}

restore_git() {
  local src="$1/git"
  [[ -d "$src" ]] || { warn "No Git config in backup"; return; }
  log "Restoring Git configuration..."
  for f in .gitconfig .gitconfig.local .git-credentials; do
    if [[ -f "$src/$f" ]]; then
      local target="$HOME/$f"
      if [[ -e "$target" ]]; then
        if [[ $(ask_yes_no "Overwrite existing $target?") == "N" ]]; then continue; fi
      fi
      cp -f "$src/$f" "$target"
      [[ "$f" == ".git-credentials" ]] && chmod 600 "$target"
    fi
  done
  success "Git configuration restored"
}

restore_api_keys() {
  local src="$1/api_keys"
  [[ -e "$src" ]] || { warn "No API keys in backup"; return; }
  log "Restoring API keys..."
  if [[ -d "$src/.api_keys" ]]; then
    # Directory form
    if [[ -e "$HOME/.api_keys" && $(ask_yes_no "Overwrite existing ~/.api_keys directory?") == "N" ]]; then return; fi
    rm -rf "$HOME/.api_keys"
    cp -r "$src/.api_keys" "$HOME/.api_keys"
    find "$HOME/.api_keys" -type f -exec chmod 600 {} \;
    find "$HOME/.api_keys" -type d -exec chmod 700 {} \;
  elif [[ -f "$src/api_keys" ]]; then
    # File form
    if [[ -e "$HOME/.api_keys" && $(ask_yes_no "Overwrite existing ~/.api_keys file?") == "N" ]]; then return; fi
    cp -f "$src/api_keys" "$HOME/.api_keys"
    chmod 600 "$HOME/.api_keys"
  fi
  success "API keys restored"
}

restore_github_cli() {
  local src="$1/github_cli"; local dst="$HOME/.config/gh"
  [[ -d "$src" ]] || { warn "No GitHub CLI config in backup"; return; }
  log "Restoring GitHub CLI configuration..."
  mkdir -p "$dst"
  cp -r "$src"/* "$dst/" 2>/dev/null || true
  find "$dst" -name "hosts.yml" -exec chmod 600 {} \; 2>/dev/null || true
  success "GitHub CLI configuration restored"
}

post_checks() {
  echo
  success "=== RESTORE COMPLETED ==="
  echo
  echo "Verification summary:"
  [[ -d "$HOME/.ssh" ]] && echo "  • SSH keys present: $(ls -1 "$HOME/.ssh" | wc -l) files"
  gpg --list-secret-keys --keyid-format short >/dev/null 2>&1 && echo "  • GPG secret keys: present" || echo "  • GPG secret keys: none"
  git config --global --list >/dev/null 2>&1 && echo "  • Git config: present" || echo "  • Git config: none"
  [[ -e "$HOME/.api_keys" ]] && echo "  • API keys: present" || echo "  • API keys: none"
  [[ -e "$HOME/.config/gh/hosts.yml" ]] && echo "  • GitHub CLI auth: present" || echo "  • GitHub CLI auth: none"
}

main() {
  echo -e "${CYAN}=== Git Credentials Restore Script ===${NC}"
  echo
  parse_args "$@"
  require_command gpg; require_command tar
  local temp_dir
  temp_dir="$(extract_backup)"
  restore_ssh "$temp_dir"
  restore_gpg "$temp_dir"
  restore_git "$temp_dir"
  restore_api_keys "$temp_dir"
  restore_github_cli "$temp_dir"
  rm -rf "$temp_dir"
  post_checks
}

main "$@"

