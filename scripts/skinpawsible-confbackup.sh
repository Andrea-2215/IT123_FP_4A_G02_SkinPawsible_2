#!/bin/bash
# skinpawsible-confbackup.sh
# Purpose : Archive (tar.gz) every configuration file that skinpawsible-harden.sh
#           changes, then verify that the archive is complete and readable.
# Authors : Bombales, Andrea B.; Merle, Julie Ana B.; Miranda, Mikaela Francine B.; Siojo, Pauleen Anne D.
# AI help : Claude (Anthropic) assisted with lines 59–107.
#           The group reviewed and tested the script.
# Usage   : sudo ./skinpawsible-confbackup.sh [--help] [BACKUP_DIR]
# Example : sudo ./skinpawsible-confbackup.sh /root/confbackups
# Exit    : 0 success, 1 failure, 2 wrong usage

BACKUP_DIR_DEFAULT="/root/confbackups"
MIN_FREE_KB=10240          # refuse to run with less than 10 MB free

usage() {
  cat <<USAGE
Usage: sudo $0 [--help] [BACKUP_DIR]

Archives the configuration files that hardening will change into a dated
.tar.gz file, then verifies the archive.

  BACKUP_DIR   where to store the archive (default: $BACKUP_DIR_DEFAULT)

Example:
  sudo $0 /root/confbackups
USAGE
}

case "$1" in
  --help|-h) usage; exit 0 ;;
  -*) echo "Error: unknown option: $1" >&2; usage >&2; exit 2 ;;
esac

# --- check what the script needs BEFORE doing any work ---
if [ "$(id -u)" -ne 0 ]; then
  echo "Error: this script must be run as root (use sudo)." >&2
  exit 1
fi
for CMD in tar gzip df; do
  command -v "$CMD" >/dev/null 2>&1 || { echo "Error: $CMD is not installed." >&2; exit 1; }
done

BACKUP_DIR="${1:-$BACKUP_DIR_DEFAULT}"

# Every file the hardening script creates or edits. Files that do not exist
# yet (hardening has not run) are skipped with a notice.
FILES=(
  /etc/ssh/sshd_config
  /etc/ssh/sshd_config.d/00-skinpawsible-hardening.conf
  /etc/apache2/apache2.conf
  /etc/apache2/conf-available/security.conf
  /etc/apache2/conf-available/skinpawsible-hardening.conf
  /etc/apache2/sites-available/skinpawsible.conf
  /etc/ufw/ufw.conf
  /etc/ufw/user.rules
  /etc/ufw/user6.rules
)

# --- AI-assisted section (lines 59–107) ---
EXISTING=()
for F in "${FILES[@]}"; do
  if [ -f "$F" ]; then
    EXISTING+=("$F")
  else
    echo "NOTICE: $F does not exist yet, skipping."
  fi
done

if [ "${#EXISTING[@]}" -eq 0 ]; then
  echo "Error: none of the listed configuration files exist." >&2
  exit 1
fi

# --- prepare the backup folder (root only) and check free disk space ---
mkdir -p "$BACKUP_DIR" || { echo "Error: cannot create $BACKUP_DIR" >&2; exit 1; }
chmod 700 "$BACKUP_DIR"

AVAIL_KB="$(df --output=avail -k "$BACKUP_DIR" | tail -1 | tr -d ' ')"
if [ "$AVAIL_KB" -lt "$MIN_FREE_KB" ]; then
  echo "Error: only $AVAIL_KB KB free in $BACKUP_DIR (need $MIN_FREE_KB)." >&2
  exit 1
fi

# --- create the compressed archive ---
OUT="$BACKUP_DIR/skinpawsible-conf-$(date +%F_%H%M%S).tar.gz"
if ! tar -czf "$OUT" "${EXISTING[@]}" 2>/dev/null; then
  rm -f "$OUT"
  echo "Error: could not create the archive." >&2
  exit 1
fi

# --- verify: gzip must be intact and the archive must list every file ---
if ! gzip -t "$OUT" 2>/dev/null; then
  echo "Error: archive is corrupt (gzip test failed): $OUT" >&2
  exit 1
fi
LISTED="$(tar -tzf "$OUT" 2>/dev/null | wc -l)"
if [ "$LISTED" -ne "${#EXISTING[@]}" ]; then
  echo "Error: archive lists $LISTED files but ${#EXISTING[@]} were expected." >&2
  exit 1
fi

chmod 600 "$OUT"      # configuration files can hold secrets
echo "Backup OK and verified: $OUT"
echo "Files archived: $LISTED"
echo "To restore: sudo tar -xzf $OUT -C /"
echo "BACKUP_FILE=$OUT"
exit 0
# --- End of AI-assisted section ---