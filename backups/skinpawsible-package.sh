#!/bin/bash
# skinpawsible-package.sh
# Purpose : Helper for the IT 123 submission. "facts" prints the details needed
#           for the runbook brackets. "build" runs the pre-checks, makes the
#           sample outputs, builds the package folder and the .tar.gz, and tests it.
# Authors : Bombales, Andrea B.; Merle, Julie Ana B.; Miranda, Mikaela Francine B.; Siojo, Pauleen Anne D.
# AI help : Claude (Anthropic) helped write this script; the group reviewed and tested it.
# Usage   : sudo ./skinpawsible-package.sh [--help] facts | build
# Example : sudo ./skinpawsible-package.sh build
# Exit    : 0 = done, 1 = a problem was found, 2 = wrong usage
# Needs   : the four skinpawsible scripts in the home folder of the user who ran sudo,
#           and the laptop files in ~/incoming (see --help).
# Note    : this helper is not one of the graded scripts and is not put in the package.

PKG="IT123_FP_4A_G02_SKINPAWSIBLE_2"
BEFORE="audit-before-2026-11-25_072442.txt"
AFTER="audit-after-2026-11-25_074812.txt"
REPORT_DIR="/var/log/skinpawsible-audit"
WEBROOT="/var/www/skinpawsible"

usage() {
  cat <<USAGE
Usage: sudo $0 [--help] facts | build

  facts   print PHP, memory, disk, package and repository details for the runbook
  build   check everything, make sample outputs, build and test the package
  --help  show this help

Before "build", copy these laptop files into ~/incoming on the VM:
  README.pdf  audit-report.pdf  skinpawsible-audit.8
  ACC-05.png  WEB-08.png  APP-06.png  harden-run.txt (optional)

Examples:
  sudo $0 facts
  sudo $0 build
USAGE
}

fail() { echo "Error: $*" >&2; exit 1; }

case "$1" in
  --help|-h) usage; exit 0 ;;
  facts|build) ACTION="$1" ;;
  *) echo "Error: missing or unknown action." >&2; usage >&2; exit 2 ;;
esac

# --- check what the script needs BEFORE doing any work ---
[ "$(id -u)" -eq 0 ] || fail "this script must be run as root (use sudo)."
[ -n "$SUDO_USER" ] && [ "$SUDO_USER" != "root" ] || fail "run it with sudo from your normal account, not as root."
USER_HOME="$(getent passwd "$SUDO_USER" | cut -d: -f6)"
[ -d "$USER_HOME" ] || fail "cannot find the home folder of $SUDO_USER."
for CMD in tar gzip find grep awk free df; do
  command -v "$CMD" >/dev/null 2>&1 || fail "$CMD is not installed."
done

# ================================ FACTS ====================================
do_facts() {
  echo "=== 1. PHP files in the web root ==="
  PHPN="$(find "$WEBROOT" -name '*.php' 2>/dev/null | wc -l)"
  echo "PHP files found: $PHPN"
  if [ "$PHPN" -eq 0 ]; then
    echo "-> No PHP files. Tell the instructor and remove PHP from the runbook."
  fi
  echo
  echo "=== 2. Memory and disk (for the runbook) ==="
  free -h | awk 'NR<=2'
  df -h / | tail -1
  echo
  echo "=== 3. Packages the runbook lists ==="
  for P in apache2 php libapache2-mod-php ufw curl openssh-server; do
    if dpkg -s "$P" >/dev/null 2>&1; then
      echo "installed    : $P"
    else
      echo "NOT installed: $P"
    fi
  done
  echo
  echo "=== 4. Repository address ==="
  FOUND_GIT="no"
  for D in /opt/skinpawsible-src "$WEBROOT"; do
    if [ -d "$D/.git" ] && command -v git >/dev/null 2>&1; then
      echo "$D: $(git -c safe.directory="$D" -C "$D" remote -v 2>/dev/null | head -1)"
      FOUND_GIT="yes"
    else
      echo "$D: no git repository found"
    fi
  done
  if [ "$FOUND_GIT" = "no" ]; then
    echo "-> No address on the VM. Ask the teammate who pulled the repository."
  fi
  echo
  echo "=== 5. System ==="
  . /etc/os-release 2>/dev/null && echo "$PRETTY_NAME"
  command -v apache2 >/dev/null 2>&1 && apache2 -v | head -1
  echo
  echo "Not checked by this script: the editor you used and the drive for VM exports."
}

# ================================ BUILD ====================================
do_build() {
  PROBLEMS=0
  INC="$USER_HOME/incoming"
  PKGDIR="$USER_HOME/pkg/$PKG"
  need() { [ -e "$1" ] || { echo "MISSING: $1"; PROBLEMS=$((PROBLEMS + 1)); }; }

  echo "=== 1. Checking the scripts ==="
  for S in skinpawsible-audit.sh skinpawsible-confbackup.sh skinpawsible-harden.sh skinpawsible-demo.sh; do
    need "$USER_HOME/$S"
    if [ -f "$USER_HOME/$S" ]; then
      bash -n "$USER_HOME/$S" || { echo "SYNTAX ERROR in $S"; PROBLEMS=$((PROBLEMS + 1)); }
      [ -x "$USER_HOME/$S" ] || { echo "NOT EXECUTABLE: $S (run chmod +x)"; PROBLEMS=$((PROBLEMS + 1)); }
      if grep -q "WRITE YOUR GROUP\|STATE HERE" "$USER_HOME/$S"; then
        echo "PLACEHOLDER still in the header of $S"
        PROBLEMS=$((PROBLEMS + 1))
      fi
    fi
  done

  echo "=== 2. Checking the files from the laptop and the audit reports ==="
  for F in README.pdf audit-report.pdf skinpawsible-audit.8 ACC-05.png WEB-08.png APP-06.png; do
    need "$INC/$F"
  done
  [ -e "$INC/harden-run.txt" ] || echo "NOTICE: $INC/harden-run.txt not found (optional sample of the hardening run)."
  need "$REPORT_DIR/$BEFORE"
  need "$REPORT_DIR/$AFTER"

  echo "=== 3. Checking the manual page ==="
  if command -v man >/dev/null 2>&1 && [ -f "$INC/skinpawsible-audit.8" ]; then
    SECTIONS="$(MANWIDTH=80 man "$INC/skinpawsible-audit.8" 2>/dev/null | sed 's/.\x08//g' | grep -cE '^(NAME|SYNOPSIS|DESCRIPTION|COMMANDS|EXAMPLES|FILES|EXIT STATUS|AUTHORS|SEE ALSO)$')"
    echo "Required sections found by man: $SECTIONS of 9"
    if [ "$SECTIONS" -ne 9 ]; then
      echo "The manual page does not show all 9 sections. Open it with: man $INC/skinpawsible-audit.8"
      PROBLEMS=$((PROBLEMS + 1))
    fi
  else
    echo "NOTICE: man is not installed (sudo apt install man-db), so the page was not tested."
  fi

  if [ "$PROBLEMS" -gt 0 ]; then
    echo
    echo "$PROBLEMS problem(s) found. Fix them and run this again. Nothing was built."
    exit 1
  fi

  echo "=== 4. Making sample outputs ==="
  SAMPLES="$(mktemp -d)"
  "$USER_HOME/skinpawsible-audit.sh" --help > "$SAMPLES/audit-help.txt"
  "$USER_HOME/skinpawsible-confbackup.sh" --help > "$SAMPLES/confbackup-help.txt"
  "$USER_HOME/skinpawsible-harden.sh" --help > "$SAMPLES/harden-help.txt"
  "$USER_HOME/skinpawsible-demo.sh" --help > "$SAMPLES/demo-help.txt"
  "$USER_HOME/skinpawsible-confbackup.sh" > "$SAMPLES/confbackup-run.txt" 2>&1
  "$USER_HOME/skinpawsible-audit.sh" --label sample > "$SAMPLES/audit-run.txt" 2>&1
  ls "$SAMPLES"

  echo "=== 5. Building the package folder ==="
  rm -rf "$USER_HOME/pkg"
  mkdir -p "$PKGDIR/scripts" "$PKGDIR/man" "$PKGDIR/report/evidence" "$PKGDIR/samples"
  cp "$USER_HOME"/skinpawsible-audit.sh "$USER_HOME"/skinpawsible-confbackup.sh \
     "$USER_HOME"/skinpawsible-harden.sh "$USER_HOME"/skinpawsible-demo.sh "$PKGDIR/scripts/"
  chmod +x "$PKGDIR"/scripts/*.sh
  cp "$INC/skinpawsible-audit.8" "$PKGDIR/man/"
  cp "$INC/README.pdf" "$PKGDIR/"
  cp "$INC/audit-report.pdf" "$PKGDIR/report/"
  cp "$INC/ACC-05.png" "$INC/WEB-08.png" "$INC/APP-06.png" "$PKGDIR/report/evidence/"
  cp "$REPORT_DIR/$BEFORE" "$REPORT_DIR/$AFTER" "$PKGDIR/report/evidence/"
  cp "$SAMPLES"/*.txt "$PKGDIR/samples/"
  [ -f "$INC/harden-run.txt" ] && cp "$INC/harden-run.txt" "$PKGDIR/samples/"
  cp "$REPORT_DIR/$BEFORE" "$REPORT_DIR/$AFTER" "$PKGDIR/samples/"
  rm -rf "$SAMPLES"

  echo "=== 6. Building and testing the archive ==="
  ARCHIVE="$USER_HOME/pkg/$PKG.tar.gz"
  (cd "$USER_HOME/pkg" && tar -czf "$PKG.tar.gz" "$PKG") || fail "could not create the archive."
  gzip -t "$ARCHIVE" || fail "archive is corrupt."
  CHECK="$(mktemp -d)"
  tar -xzf "$ARCHIVE" -C "$CHECK" || fail "archive could not be extracted."

  BAD="$(find "$CHECK" \( -name '.env*' -o -name '*.pem' -o -name '*.key' -o -name 'serviceAccount*' \))"
  if [ -n "$BAD" ]; then
    echo "SECRET-LOOKING FILES FOUND (remove them and run again):"
    echo "$BAD"
    rm -rf "$CHECK"
    exit 1
  fi
  BADTEXT="$(grep -rIlE 'PRIVATE KEY|WRITE YOUR GROUP|STATE HERE' "$CHECK")"
  if [ -n "$BADTEXT" ]; then
    echo "PRIVATE KEY OR PLACEHOLDER TEXT FOUND IN:"
    echo "$BADTEXT"
    rm -rf "$CHECK"
    exit 1
  fi

  echo "Package contents:"
  tar -tzf "$ARCHIVE"
  rm -rf "$CHECK"

  chown -R "$SUDO_USER:$SUDO_USER" "$USER_HOME/pkg"
  echo
  echo "Package OK: $ARCHIVE"
  ls -lh "$ARCHIVE"
  echo "Next: copy it to the laptop with scp and upload it to BU-LMS."
  exit 0
}

case "$ACTION" in
  facts) do_facts ;;
  build) do_build ;;
esac
