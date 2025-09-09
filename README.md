# Git SSH/GPG/GitHub Credentials Backup & Restore

This directory contains two scripts to securely backup and restore your developer credentials:

- backup-git-credentials.sh — creates an encrypted archive of:
  - SSH keys (~/.ssh)
  - GPG keys and ownertrust
  - Git config (~/.gitconfig, ~/.gitconfig.local) and optional ~/.git-credentials
  - GitHub CLI auth (~/.config/gh)
  - ~/.api_keys (file or directory)
- restore-git-credentials.sh — decrypts and restores the above; fixes permissions and can add SSH keys to ssh-agent.

Security defaults:
- Symmetric GPG encryption (AES-256)
- Strict umask 077
- No plaintext archive remains on disk

## Usage

Backup:

```
./backup-git-credentials.sh
```

Options:
- -o/--output FILE: output path for .tar.gz.gpg
- -p/--passphrase-file FILE: use passphrase from a file (automation)
- -f/--force: overwrite output file if it exists
- --no-verify: skip integrity verification
- -q/--quiet: suppress progress logs

Restore:

```
./restore-git-credentials.sh -i /path/to/backup.tar.gz.gpg
```

Options:
- -i/--input FILE: encrypted backup to restore
- -p/--passphrase-file FILE: passphrase file
- -y/--yes: assume yes to all prompts (overwrites existing files)
- -q/--quiet: suppress progress logs

## Notes
- If GPG secret keys are hardware-bound (YubiKey), the export may skip the private component; that’s expected.
- After restore, you may need to trust imported GPG keys: `gpg --edit-key <KEYID> trust`.
- For GitHub CLI, hosts.yml is restored; if the token expired, run `gh auth login` again.
- For maximum safety, store your backup and passphrase separately.

## Examples

Automated backup (cron/systemd):

```
PASSPHRASE_FILE=~/.backup-passphrase
./backup-git-credentials.sh -p "$PASSPHRASE_FILE" -q -o "$HOME/backups/git-creds-$(date +%F).tar.gz.gpg"
```

Restore on a fresh machine:

```
sudo pacman -S --needed gnupg git openssh tar gzip # or your distro equivalent
./restore-git-credentials.sh -i ~/Downloads/git-creds.tar.gz.gpg
```

## License
MIT

