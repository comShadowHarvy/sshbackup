#!/bin/bash

# Git Credentials Backup Script
# Backs up SSH keys, GPG keys, git config, API keys, and GitHub CLI auth
# Creates an encrypted archive for secure storage and transfer

set -euo pipefail
umask 077

# Colors for output
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly CYAN='\033[0;36m'
readonly NC='\033[0m' # No Color

# Script configuration
readonly SCRIPT_NAME="$(basename "$0")"
readonly SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
readonly TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
readonly HOSTNAME="$(hostname -s)"
readonly USER="$(whoami)"
readonly DEFAULT_OUTPUT="$HOME/git-credentials-backup-${HOSTNAME}-${USER}-${TIMESTAMP}.tar.gz.gpg"

# Global variables
OUTPUT_FILE=""
PASSPHRASE_FILE=""
TEMP_DIR=""
VERIFY_BACKUP=true
FORCE_OVERWRITE=false
QUIET=false

# Logging function
log() {
    if [[ "$QUIET" != true ]]; then
        echo -e "${BLUE}[INFO]${NC} $*" >&2
    fi
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $*" >&2
}

error() {
    echo -e "${RED}[ERROR]${NC} $*" >&2
}

success() {
    echo -e "${GREEN}[SUCCESS]${NC} $*" >&2
}

# Cleanup function
cleanup() {
    if [[ -n "${TEMP_DIR:-}" && -d "$TEMP_DIR" ]]; then
        log "Cleaning up temporary directory: $TEMP_DIR"
        rm -rf "$TEMP_DIR"
    fi
}

# Set trap for cleanup
trap cleanup EXIT

# Help message
show_help() {
    cat << 'EOF'
Git Credentials Backup Script

DESCRIPTION:
    Creates an encrypted backup archive containing:
    - SSH keys (~/.ssh/)
    - GPG keys and trust database
    - Git configuration (~/.gitconfig, ~/.gitconfig.local)
    - API keys (~/.api_keys)
    - GitHub CLI authentication tokens
    - Git credential helpers and configurations

USAGE:
    backup-git-credentials.sh [OPTIONS]

OPTIONS:
    -o, --output FILE       Output file path (default: auto-generated)
    -p, --passphrase-file FILE  Read passphrase from file instead of prompting
    -f, --force             Overwrite existing output file
    -q, --quiet             Suppress non-error output
    --no-verify             Skip backup verification
    -h, --help              Show this help message

EXAMPLES:
    # Basic backup with default filename
    ./backup-git-credentials.sh

    # Specify output file
    ./backup-git-credentials.sh -o ~/backups/my-git-creds.tar.gz.gpg

    # Use passphrase file for automation
    ./backup-git-credentials.sh -p ~/.backup-passphrase -q

    # Force overwrite existing backup
    ./backup-git-credentials.sh -f -o existing-backup.tar.gz.gpg

SECURITY NOTES:
    - The archive is encrypted with GPG symmetric encryption
    - Temporary files are created with restrictive permissions (600)
    - All temporary data is securely wiped after completion
    - Store the passphrase securely - it cannot be recovered if lost

REQUIREMENTS:
    - gpg (GNU Privacy Guard)
    - tar with gzip support
    - Standard Unix utilities (cp, chmod, find, etc.)

EOF
}

# Check if required commands are available
require_command() {
    local cmd="$1"
    if ! command -v "$cmd" >/dev/null 2>&1; then
        error "Required command '$cmd' not found. Please install it and try again."
        exit 1
    fi
}

# Verify required dependencies
check_dependencies() {
    log "Checking required dependencies..."
    require_command "gpg"
    require_command "tar"
    require_command "gzip"
    require_command "find"
    require_command "cp"
    require_command "chmod"
}

# Create secure temporary directory
create_temp_dir() {
    TEMP_DIR="$(mktemp -d -t git-creds-backup.XXXXXX)"
    chmod 700 "$TEMP_DIR"
    log "Created temporary directory: $TEMP_DIR"
}

# Copy SSH configuration and keys
backup_ssh() {
    local ssh_dir="$HOME/.ssh"
    local backup_ssh_dir="$TEMP_DIR/ssh"
    
    if [[ ! -d "$ssh_dir" ]]; then
        warn "SSH directory $ssh_dir not found - skipping SSH backup"
        return 0
    fi
    
    log "Backing up SSH configuration and keys..."
    mkdir -p "$backup_ssh_dir"
    
    # Copy all SSH files while preserving permissions
    find "$ssh_dir" -type f \( -name "*.pub" -o -name "id_*" -o -name "config" -o -name "known_hosts*" -o -name "*_key*" \) \
        -exec cp --preserve=mode,timestamps {} "$backup_ssh_dir/" \; 2>/dev/null || true
    
    # List what was backed up
    if [[ -n "$(ls -A "$backup_ssh_dir" 2>/dev/null)" ]]; then
        log "SSH files backed up:"
        ls -la "$backup_ssh_dir/" | sed 's/^/  /'
    else
        warn "No SSH files found to backup"
    fi
}

# Export GPG keys
backup_gpg() {
    local backup_gpg_dir="$TEMP_DIR/gpg"
    
    log "Checking for GPG keys..."
    
    # Check if GPG is properly set up and has keys
    if ! gpg --list-secret-keys >/dev/null 2>&1; then
        warn "No GPG secret keys found - skipping GPG backup"
        return 0
    fi
    
    mkdir -p "$backup_gpg_dir"
    
    log "Exporting GPG keys and trust database..."
    
    # Export all public keys
    gpg --armor --export > "$backup_gpg_dir/public-keys.asc" 2>/dev/null || {
        warn "Failed to export public GPG keys"
        return 0
    }
    
    # Export all secret keys
    gpg --armor --export-secret-keys > "$backup_gpg_dir/secret-keys.asc" 2>/dev/null || {
        warn "Failed to export secret GPG keys"
        return 0
    }
    
    # Export trust database
    gpg --export-ownertrust > "$backup_gpg_dir/trust-db.txt" 2>/dev/null || {
        warn "Failed to export GPG trust database"
    }
    
    # Set restrictive permissions on secret keys
    chmod 600 "$backup_gpg_dir/secret-keys.asc"
    
    log "GPG keys exported successfully"
}

# Backup Git configuration
backup_git_config() {
    local backup_git_dir="$TEMP_DIR/git"
    
    log "Backing up Git configuration..."
    mkdir -p "$backup_git_dir"
    
    # Backup global git config
    if [[ -f "$HOME/.gitconfig" ]]; then
        cp "$HOME/.gitconfig" "$backup_git_dir/"
        log "Backed up ~/.gitconfig"
    fi
    
    # Backup local git config if it exists
    if [[ -f "$HOME/.gitconfig.local" ]]; then
        cp "$HOME/.gitconfig.local" "$backup_git_dir/"
        log "Backed up ~/.gitconfig.local"
    fi
    
    # Export current git configuration
    git config --global --list > "$backup_git_dir/git-config-export.txt" 2>/dev/null || {
        warn "Failed to export git configuration"
    }
    
    # Backup git credentials if they exist
    if [[ -f "$HOME/.git-credentials" ]]; then
        cp "$HOME/.git-credentials" "$backup_git_dir/"
        chmod 600 "$backup_git_dir/.git-credentials"
        log "Backed up ~/.git-credentials"
    fi
}

# Backup API keys
backup_api_keys() {
    local api_keys_path="$HOME/.api_keys"
    local backup_api_dir="$TEMP_DIR/api_keys"
    
    if [[ ! -e "$api_keys_path" ]]; then
        warn "API keys file/directory $api_keys_path not found - skipping"
        return 0
    fi
    
    log "Backing up API keys..."
    
    if [[ -f "$api_keys_path" ]]; then
        # It's a file
        mkdir -p "$backup_api_dir"
        cp "$api_keys_path" "$backup_api_dir/api_keys"
        chmod 600 "$backup_api_dir/api_keys"
    elif [[ -d "$api_keys_path" ]]; then
        # It's a directory
        cp -r --preserve=mode,timestamps "$api_keys_path" "$backup_api_dir"
        # Ensure restrictive permissions on all files
        find "$backup_api_dir" -type f -exec chmod 600 {} \;
        find "$backup_api_dir" -type d -exec chmod 700 {} \;
    fi
    
    log "API keys backed up successfully"
}

# Backup GitHub CLI authentication
backup_github_cli() {
    local gh_config_dir="$HOME/.config/gh"
    local backup_gh_dir="$TEMP_DIR/github_cli"
    
    # Check if GitHub CLI is installed and configured
    if ! command -v gh >/dev/null 2>&1; then
        warn "GitHub CLI (gh) not found - skipping GitHub CLI backup"
        return 0
    fi
    
    if [[ ! -d "$gh_config_dir" ]]; then
        warn "GitHub CLI configuration directory not found - skipping"
        return 0
    fi
    
    log "Backing up GitHub CLI configuration..."
    mkdir -p "$backup_gh_dir"
    
    # Copy the entire gh config directory
    cp -r --preserve=mode,timestamps "$gh_config_dir"/* "$backup_gh_dir/" 2>/dev/null || {
        warn "Failed to backup GitHub CLI configuration"
        return 0
    }
    
    # Ensure restrictive permissions on sensitive files
    find "$backup_gh_dir" -name "hosts.yml" -exec chmod 600 {} \; 2>/dev/null || true
    
    log "GitHub CLI configuration backed up successfully"
}

# Create the encrypted archive
create_archive() {
    local archive_content_dir="$TEMP_DIR"
    local temp_archive="$TEMP_DIR/backup.tar.gz"
    
    log "Creating archive..."
    
    # Create tar.gz archive
    tar -czf "$temp_archive" -C "$archive_content_dir" \
        $(find "$archive_content_dir" -mindepth 1 -maxdepth 1 -type d -printf "%f\n" 2>/dev/null | grep -v "^backup\.tar\.gz$" || true)
    
    if [[ ! -f "$temp_archive" ]]; then
        error "Failed to create archive"
        exit 1
    fi
    
    log "Encrypting archive with GPG..."
    
    # Encrypt the archive
    if [[ -n "$PASSPHRASE_FILE" ]]; then
        gpg --batch --yes --passphrase-file "$PASSPHRASE_FILE" --symmetric --cipher-algo AES256 --output "$OUTPUT_FILE" "$temp_archive"
    else
        gpg --symmetric --cipher-algo AES256 --output "$OUTPUT_FILE" "$temp_archive"
    fi
    
    if [[ ! -f "$OUTPUT_FILE" ]]; then
        error "Failed to encrypt archive"
        exit 1
    fi
    
    # Remove the unencrypted archive
    rm -f "$temp_archive"
    
    success "Encrypted backup created: $OUTPUT_FILE"
}

# Verify the backup by attempting to decrypt it
verify_backup() {
    if [[ "$VERIFY_BACKUP" != true ]]; then
        return 0
    fi
    
    log "Verifying backup integrity..."
    
    local temp_verify_dir
    temp_verify_dir="$(mktemp -d -t git-creds-verify.XXXXXX)"
    
    # Attempt to decrypt and list contents
    if [[ -n "$PASSPHRASE_FILE" ]]; then
        gpg --batch --quiet --yes --passphrase-file "$PASSPHRASE_FILE" --decrypt "$OUTPUT_FILE" | tar -tzf - > "$temp_verify_dir/contents.txt" 2>/dev/null
    else
        echo "Please re-enter your passphrase to verify the backup:"
        gpg --quiet --decrypt "$OUTPUT_FILE" | tar -tzf - > "$temp_verify_dir/contents.txt" 2>/dev/null
    fi
    
    if [[ $? -eq 0 && -s "$temp_verify_dir/contents.txt" ]]; then
        success "Backup verification successful"
        log "Archive contents:"
        cat "$temp_verify_dir/contents.txt" | head -20 | sed 's/^/  /'
        if [[ $(wc -l < "$temp_verify_dir/contents.txt") -gt 20 ]]; then
            log "  ... and $(( $(wc -l < "$temp_verify_dir/contents.txt") - 20 )) more files"
        fi
    else
        error "Backup verification failed - the archive may be corrupted"
        exit 1
    fi
    
    rm -rf "$temp_verify_dir"
}

# Display backup summary
show_summary() {
    local file_size
    file_size="$(du -h "$OUTPUT_FILE" | cut -f1)"
    local file_hash
    file_hash="$(sha256sum "$OUTPUT_FILE" | cut -d' ' -f1)"
    
    echo
    success "=== BACKUP COMPLETED SUCCESSFULLY ==="
    echo
    echo "📦 Archive: $OUTPUT_FILE"
    echo "📏 Size: $file_size"
    echo "🔐 SHA256: $file_hash"
    echo "🕐 Created: $(date)"
    echo
    echo "🔑 Contents backed up:"
    [[ -d "$TEMP_DIR/ssh" ]] && echo "  ✅ SSH keys and configuration"
    [[ -d "$TEMP_DIR/gpg" ]] && echo "  ✅ GPG keys and trust database"
    [[ -d "$TEMP_DIR/git" ]] && echo "  ✅ Git configuration"
    [[ -d "$TEMP_DIR/api_keys" ]] && echo "  ✅ API keys"
    [[ -d "$TEMP_DIR/github_cli" ]] && echo "  ✅ GitHub CLI authentication"
    echo
    echo "⚠️  IMPORTANT: Store your passphrase securely!"
    echo "   Without it, this backup cannot be restored."
    echo
}

# Parse command line arguments
parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            -o|--output)
                OUTPUT_FILE="$2"
                shift 2
                ;;
            -p|--passphrase-file)
                PASSPHRASE_FILE="$2"
                if [[ ! -f "$PASSPHRASE_FILE" ]]; then
                    error "Passphrase file '$PASSPHRASE_FILE' not found"
                    exit 1
                fi
                shift 2
                ;;
            -f|--force)
                FORCE_OVERWRITE=true
                shift
                ;;
            -q|--quiet)
                QUIET=true
                shift
                ;;
            --no-verify)
                VERIFY_BACKUP=false
                shift
                ;;
            -h|--help)
                show_help
                exit 0
                ;;
            *)
                error "Unknown option: $1"
                echo "Use -h or --help for usage information."
                exit 1
                ;;
        esac
    done
    
    # Set default output file if not specified
    if [[ -z "$OUTPUT_FILE" ]]; then
        OUTPUT_FILE="$DEFAULT_OUTPUT"
    fi
    
    # Check if output file already exists
    if [[ -f "$OUTPUT_FILE" && "$FORCE_OVERWRITE" != true ]]; then
        error "Output file '$OUTPUT_FILE' already exists. Use -f/--force to overwrite."
        exit 1
    fi
}

# Main function
main() {
    echo -e "${CYAN}=== Git Credentials Backup Script ===${NC}"
    echo
    
    parse_arguments "$@"
    check_dependencies
    create_temp_dir
    
    log "Starting backup process..."
    log "Output file: $OUTPUT_FILE"
    echo
    
    # Perform backups
    backup_ssh
    backup_gpg
    backup_git_config
    backup_api_keys
    backup_github_cli
    
    # Create and encrypt archive
    create_archive
    
    # Verify backup integrity
    verify_backup
    
    # Show summary
    show_summary
}

# Run main function with all arguments
main "$@"
