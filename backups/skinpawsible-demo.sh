#!/bin/bash
# skinpawsible-demo.sh
# Purpose : Helps run the live demo: put the server back to its original
#           (unhardened) state so the audit shows real FAIL items, then run the
#           hardening script and show the same items passing.
# Authors : Bombales, Andrea B.; Merle, Julie Ana B.; Miranda, Mikaela Francine B.; Siojo, Pauleen Anne D.
# AI help : Claude (Anthropic) helped write and revise this script; the group reviewed and tested it.
# Usage   : sudo ./skinpawsible-demo.sh [--help] break BACKUP_FILE | fix | all BACKUP_FILE
# Example : sudo ./skinpawsible-demo.sh all /root/confbackups/skinpawsible-conf-2026-11-25_074808.tar.gz
# Exit    : 0 = step finished, 1 = failure, 2 = wrong usage
# Needs   : skinpawsible-audit.sh and skinpawsible-harden.sh in the same folder.
# Note    : BACKUP_FILE must be the backup made BEFORE the first hardening, so it
#           holds the original configuration. Never run "break" against a backup
#           made after hardening.

usage() {
  cat <<USAGE
Usage: sudo $0 [--help] break BACKUP_FILE | fix | all BACKUP_FILE

  break BACKUP_FILE   undo the hardening with BACKUP_FILE, then run the audit
                      and show only the FAIL lines
  fix                 run the hardening script (which backs up first and
                      re-runs the audit at the end)
  all BACKUP_FILE     break, pause for you to explain, then fix
  --help              show this help

Examples:
  sudo $0 break /root/confbackups/skinpawsible-conf-2026-11-25_074808.tar.gz
  sudo $0 fix
USAGE
}

fail() { echo "Error: $*" >&2; exit 1; }

# --- read the options ---
case "$1" in
  --help|-h) usage; exit 0 ;;
  break|fix|all) ACTION="$1" ;;
  *) echo "Error: missing or unknown action." >&2; usage >&2; exit 2 ;;
esac
BACKUP_FILE="$2"
if [ "$ACTION" != "fix" ] && [ -z "$BACKUP_FILE" ]; then
  echo "Error: $ACTION needs a BACKUP_FILE." >&2
  usage >&2
  exit 2
fi

# --- check what the script needs BEFORE doing any work ---
[ "$(id -u)" -eq 0 ] || fail "this script must be run as root (use sudo)."
DIR="$(cd "$(dirname "$0")" && pwd)"
for S in skinpawsible-audit.sh skinpawsible-harden.sh; do
  [ -x "$DIR/$S" ] || fail "$DIR/$S is missing or not executable (chmod +x)."
done
if [ "$ACTION" != "fix" ]; then
  [ -f "$BACKUP_FILE" ] || fail "backup file not found: $BACKUP_FILE"
  tar -tzf "$BACKUP_FILE" >/dev/null 2>&1 || fail "backup file is not a readable archive."
fi

do_break() {
  echo "=== Step 1: return the server to its original (unhardened) state ==="
  "$DIR/skinpawsible-harden.sh" --undo "$BACKUP_FILE" || fail "undo failed."
  echo
  echo "=== Step 2: audit (FAIL lines only) ==="
  "$DIR/skinpawsible-audit.sh" --label demo-before | grep -E " FAIL |^Summary"
  echo
  echo "These FAIL items are the real findings shown in the report."
}

do_fix() {
  echo "=== Step 3: run the hardening script ==="
  "$DIR/skinpawsible-harden.sh" --yes
  RESULT=$?
  echo
  if [ "$RESULT" -eq 0 ]; then
    echo "Hardening finished: the re-audit has no FAIL."
  else
    echo "A FAIL remains or the script failed (exit $RESULT)." >&2
  fi
  return "$RESULT"
}

case "$ACTION" in
  break) do_break ;;
  fix)   do_fix ;;
  all)
    do_break
    echo
    read -r -p "Press Enter to run the hardening script... " _
    do_fix
    ;;
esac
