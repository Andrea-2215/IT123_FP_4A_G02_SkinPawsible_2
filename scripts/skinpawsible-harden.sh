#!/bin/bash
# skinpawsible-harden.sh
# Purpose : Back up the configuration, apply the security fixes for the audit
#           findings, check that the site still works, then re-run the audit.
#           Can also undo the changes from a backup (--undo).
# Authors : Bombales, Andrea B.; Merle, Julie Ana B.; Miranda, Mikaela Francine B.; Siojo, Pauleen Anne D.
# AI help : Claude (Anthropic) assisted with lines 58–88.
#           The group reviewed and tested the script.
# Usage   : sudo ./skinpawsible-harden.sh [--help] [--yes] [--undo BACKUP_FILE]
# Example : sudo ./skinpawsible-harden.sh --yes
# Exit    : 0 = hardened and the re-audit has no FAIL, 1 = failure or a FAIL
#           remains, 2 = wrong usage
# Needs   : skinpawsible-confbackup.sh and skinpawsible-audit.sh in the same folder.

WEBROOT="${SKP_WEBROOT:-/var/www/skinpawsible}"
URL="${SKP_URL:-http://localhost}"
SSH_DROPIN="/etc/ssh/sshd_config.d/00-skinpawsible-hardening.conf"
APACHE_CONF_NAME="skinpawsible-hardening"
APACHE_CONF="/etc/apache2/conf-available/$APACHE_CONF_NAME.conf"
SECURITY_CONF="/etc/apache2/conf-available/security.conf"

usage() {
  cat <<USAGE
Usage: sudo $0 [--help] [--yes] [--undo BACKUP_FILE]

Applies the Skinpawsible security fixes:
  SSH     no root login, MaxAuthTries 3, no X11 forwarding, idle timeout
  Apache  ServerTokens Prod, security headers, directory listing off
  Firewall (ufw) on, only ports 22 and 80 allowed
A configuration backup is made first, and the audit is re-run at the end.

  --yes                 do not ask for confirmation
  --undo BACKUP_FILE    remove the hardening and restore BACKUP_FILE
  --help                show this help

Examples:
  sudo $0 --yes
  sudo $0 --undo /root/confbackups/skinpawsible-conf-2026-11-25_101500.tar.gz
USAGE
}

fail() { echo "Error: $*" >&2; exit 1; }

# --- read the options ---
MODE="apply"
ASSUME_YES="no"
UNDO_FILE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --help|-h) usage; exit 0 ;;
    --yes) ASSUME_YES="yes"; shift ;;
    --undo)
      [ -n "$2" ] || { echo "Error: --undo needs a backup file." >&2; exit 2; }
      MODE="undo"; UNDO_FILE="$2"; shift 2 ;;
    *) echo "Error: unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done
# --- AI-assisted section (lines 58–90) ---
# --- check what the script needs BEFORE doing any work ---
[ "$(id -u)" -eq 0 ] || fail "this script must be run as root (use sudo)."
DIR="$(cd "$(dirname "$0")" && pwd)"
for S in skinpawsible-confbackup.sh skinpawsible-audit.sh; do
  [ -x "$DIR/$S" ] || fail "$DIR/$S is missing or not executable (chmod +x)."
done
for CMD in sshd systemctl apache2ctl a2enmod a2enconf a2disconf ufw curl; do
  command -v "$CMD" >/dev/null 2>&1 || fail "$CMD is not installed."
done

reload_services() {
  systemctl reload apache2 || fail "apache2 reload failed."
  systemctl reload ssh 2>/dev/null || systemctl restart ssh || fail "ssh reload failed."
}

# ================================ UNDO MODE ================================
if [ "$MODE" = "undo" ]; then
  [ -f "$UNDO_FILE" ] || fail "backup file not found: $UNDO_FILE"
  tar -tzf "$UNDO_FILE" >/dev/null 2>&1 || fail "backup file is not a readable archive."
  echo "--- Undoing hardening from $UNDO_FILE ---"
  rm -f "$SSH_DROPIN"
  a2disconf "$APACHE_CONF_NAME" >/dev/null 2>&1
  rm -f "$APACHE_CONF"
  ufw --force disable >/dev/null
  tar -xzf "$UNDO_FILE" -C / || fail "could not restore the backup."
  sshd -t || fail "restored SSH configuration is invalid; check it by hand."
  apache2ctl configtest >/dev/null 2>&1 || fail "restored Apache configuration is invalid."
  reload_services
  echo "Undo complete. Run the audit to see the original state."
  exit 0
fi
# --- End of AI-assisted section ---

# ================================ APPLY MODE ===============================
if [ "$ASSUME_YES" != "yes" ]; then
  read -r -p "Apply the Skinpawsible hardening now? [y/N] " ANSWER
  case "$ANSWER" in
    y|Y|yes|YES) ;;
    *) echo "Cancelled. Nothing was changed."; exit 1 ;;
  esac
fi

echo "=== 1. Configuration backup (always first) ==="
if ! BK_OUT="$("$DIR/skinpawsible-confbackup.sh")"; then
  echo "$BK_OUT"
  fail "backup failed. Nothing was changed."
fi
echo "$BK_OUT"
BACKUP_FILE="$(echo "$BK_OUT" | sed -n 's/^BACKUP_FILE=//p')"
[ -n "$BACKUP_FILE" ] || fail "could not read the backup file name."

echo "=== 2. SSH ==="
cat > "$SSH_DROPIN" <<SSHCONF
# Skinpawsible hardening (file name starts with 00 so sshd reads it first)
PermitRootLogin no
MaxAuthTries 3
X11Forwarding no
ClientAliveInterval 300
ClientAliveCountMax 2
SSHCONF
chmod 644 "$SSH_DROPIN"
if sshd -t; then
  systemctl reload ssh 2>/dev/null || systemctl restart ssh || fail "ssh reload failed."
  echo "SSH hardened."
else
  rm -f "$SSH_DROPIN"
  fail "sshd rejected the new settings; the change was removed. Nothing else was changed."
fi

echo "=== 3. Apache ==="
if grep -q '^ServerTokens' "$SECURITY_CONF"; then
  sed -i 's/^ServerTokens.*/ServerTokens Prod/' "$SECURITY_CONF"
else
  echo 'ServerTokens Prod' >> "$SECURITY_CONF"
fi
cat > "$APACHE_CONF" <<APACHECONF
# Skinpawsible hardening
<IfModule mod_headers.c>
    Header always set X-Content-Type-Options "nosniff"
    Header always set X-Frame-Options "SAMEORIGIN"
</IfModule>
<Directory $WEBROOT>
    Options -Indexes
</Directory>
APACHECONF
a2enmod headers >/dev/null 2>&1
a2enconf "$APACHE_CONF_NAME" >/dev/null 2>&1
if apache2ctl configtest >/dev/null 2>&1; then
  systemctl reload apache2 || fail "apache2 reload failed."
  echo "Apache hardened."
else
  apache2ctl configtest
  a2disconf "$APACHE_CONF_NAME" >/dev/null 2>&1
  fail "Apache configuration is invalid. Restore with: sudo $0 --undo $BACKUP_FILE"
fi

echo "=== 4. Firewall (allow SSH and web BEFORE enabling) ==="
ufw allow 22/tcp >/dev/null
ufw allow 80/tcp >/dev/null
ufw --force enable >/dev/null
ufw status | head -1

echo "=== 5. Smoke test: is the site still served? ==="
CODE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$URL/pages/login.html")"
if [ "$CODE" != "200" ]; then
  echo "Site returned HTTP $CODE after hardening!" >&2
  fail "to go back, run: sudo $0 --undo $BACKUP_FILE"
fi
echo "Login page returns HTTP 200."

echo "=== 6. Re-audit ==="
"$DIR/skinpawsible-audit.sh" --label after
RESULT=$?

echo
echo "Backup used : $BACKUP_FILE"
echo "To undo     : sudo $0 --undo $BACKUP_FILE"
exit "$RESULT"
