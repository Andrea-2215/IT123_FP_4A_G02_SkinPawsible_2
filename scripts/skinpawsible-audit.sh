#!/bin/bash
# skinpawsible-audit.sh
# Purpose : Run the automatic security checks for the Skinpawsible server and
#           write a dated Pass/Fail report with evidence for every item.
#           Items that cannot be checked by a script are marked MANUAL.
# Authors : Bombales, Andrea B.; Merle, Julie Ana B.; Miranda, Mikaela Francine B.; Siojo, Pauleen Anne D.
# AI help : Claude (Anthropic) assisted with lines 114–211.
#           The group reviewed and tested the script.
# Usage   : sudo ./skinpawsible-audit.sh [--help] [--label NAME] [--dir DIR]
# Example : sudo ./skinpawsible-audit.sh --label before
# Exit    : 0 = no FAIL, 1 = at least one FAIL, 2 = wrong usage / missing tool
# Baselines used for the checklist: CIS Ubuntu Linux 24.04 LTS Benchmark and
# CIS Apache HTTP Server 2.4 Benchmark (add the section numbers in your report).

WEBROOT="${SKP_WEBROOT:-/var/www/skinpawsible}"
RULES_DIR="${SKP_RULES_DIR:-/opt/skinpawsible-src}"
URL="${SKP_URL:-http://localhost}"
REPORT_DIR="/var/log/skinpawsible-audit"
LABEL="run"

usage() {
  cat <<USAGE
Usage: sudo $0 [--help] [--label NAME] [--dir DIR]

Runs the Skinpawsible security checklist and writes a dated report.

  --label NAME   word put in the report file name, e.g. before or after
                 (default: run)
  --dir DIR      folder for reports (default: $REPORT_DIR)
  --help         show this help

Examples:
  sudo $0 --label before
  sudo $0 --label after
USAGE
}

# --- read the options ---
while [ $# -gt 0 ]; do
  case "$1" in
    --help|-h) usage; exit 0 ;;
    --label)
      [ -n "$2" ] || { echo "Error: --label needs a value." >&2; exit 2; }
      LABEL="$2"; shift 2 ;;
    --dir)
      [ -n "$2" ] || { echo "Error: --dir needs a value." >&2; exit 2; }
      REPORT_DIR="$2"; shift 2 ;;
    *) echo "Error: unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$LABEL" in
  *[!A-Za-z0-9_-]*) echo "Error: label may only contain letters, digits, - and _." >&2; exit 2 ;;
esac

# --- check what the script needs BEFORE doing any work ---
if [ "$(id -u)" -ne 0 ]; then
  echo "Error: this script must be run as root (use sudo)." >&2
  exit 2
fi
for CMD in sshd curl ufw awk stat ss find grep getent ps; do
  command -v "$CMD" >/dev/null 2>&1 || { echo "Error: $CMD is not installed." >&2; exit 2; }
done

mkdir -p "$REPORT_DIR" || { echo "Error: cannot create $REPORT_DIR" >&2; exit 2; }
chmod 700 "$REPORT_DIR"
REPORT="$REPORT_DIR/audit-$LABEL-$(date +%F_%H%M%S).txt"

PASS=0
FAIL=0
MANUAL=0

# record ID SEVERITY STATUS DESCRIPTION EVIDENCE  -> prints one report line
record() {
  case "$3" in
    PASS)   PASS=$((PASS + 1)) ;;
    FAIL)   FAIL=$((FAIL + 1)) ;;
    MANUAL) MANUAL=$((MANUAL + 1)) ;;
  esac
  printf '%-7s %-7s %-7s %s | evidence: %s\n' "$1" "$2" "$3" "$4" "$5" | tee -a "$REPORT"
}

# expect ID SEVERITY DESCRIPTION ACTUAL EXPECTED  -> PASS when they are equal
expect() {
  if [ "$4" = "$5" ]; then S="PASS"; else S="FAIL"; fi
  record "$1" "$2" "$S" "$3" "got \"$4\", expected \"$5\""
}

{
  echo "Skinpawsible security audit"
  echo "Host    : $(hostname)"
  echo "Date    : $(date)"
  echo "Label   : $LABEL"
  echo "Webroot : $WEBROOT"
  echo "----------------------------------------------------------------"
} | tee "$REPORT"

# ============================ ACCOUNTS AND SUDO ============================
expect ACC-01 High "Only root has UID 0" \
  "$(awk -F: '$3==0 {print $1}' /etc/passwd | paste -sd' ')" "root"

expect ACC-02 High "No account has an empty password" \
  "$(awk -F: '$2=="" {print $1}' /etc/shadow | wc -l)" "0"

MODE="$(stat -c '%a' /etc/shadow)"
case "$MODE" in 640|600|400|0) S="PASS" ;; *) S="FAIL" ;; esac
record ACC-03 Medium "$S" "/etc/shadow mode is 640 or stricter" "mode is $MODE"

expect ACC-04 Medium "No active NOPASSWD sudo rules" \
  "$(grep -rhs 'NOPASSWD' /etc/sudoers /etc/sudoers.d | grep -vc '^[[:space:]]*#')" "0"

record ACC-05 Medium MANUAL "Review the members of the sudo group" "$(getent group sudo)"

# --- AI-assisted section (lines 114–211) ---
# ====================== SSH (sshd -T = effective settings) ====================
SSHD_T="$(sshd -T 2>/dev/null)"
sshv() { echo "$SSHD_T" | awk -v k="$1" '$1==k {print $2; exit}'; }

expect SSH-01 Low "Root login over SSH is disabled" "$(sshv permitrootlogin)" "no"
expect SSH-02 High "Empty passwords are refused over SSH" "$(sshv permitemptypasswords)" "no"

MT="$(sshv maxauthtries)"
case "$MT" in
  ''|*[!0-9]*) S="FAIL" ;;
  *) if [ "$MT" -le 4 ]; then S="PASS"; else S="FAIL"; fi ;;
esac
record SSH-03 Medium "$S" "MaxAuthTries is 4 or less" "maxauthtries is \"$MT\""

expect SSH-04 Low "X11 forwarding is off" "$(sshv x11forwarding)" "no"

CA="$(sshv clientaliveinterval)"
case "$CA" in
  ''|*[!0-9]*) S="FAIL" ;;
  *) if [ "$CA" -gt 0 ]; then S="PASS"; else S="FAIL"; fi ;;
esac
record SSH-05 Low "$S" "ClientAliveInterval is set (greater than 0)" "clientaliveinterval is \"$CA\""

# ============================== WEB SERVER ================================
HDRS="$(curl -sI --max-time 5 "$URL/pages/login.html" | tr -d '\r')"
hdr() { echo "$HDRS" | awk -F': ' -v k="$1" 'tolower($1)==k {print $2; exit}'; }

# Worker processes have a parent that is not PID 1 (the root parent has PPID 1).
WORKERS="$(ps -eo user=,ppid=,comm= | awk '$3=="apache2" && $2!=1 {print $1}' | sort -u | paste -sd' ')"
case "$WORKERS" in
  ''|*root*) S="FAIL" ;;
  *) S="PASS" ;;
esac
record WEB-01 High "$S" "Apache worker processes do not run as root" "worker users: \"$WORKERS\""

expect WEB-02 Medium "Directory listing is off (pages containing 'Index of' for /css/)" \
  "$(curl -s --max-time 5 "$URL/css/" | grep -c 'Index of')" "0"

expect WEB-03 Low "Server header hides version (ServerTokens Prod)" "$(hdr server)" "Apache"

TRACE_CODE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 -X TRACE "$URL/pages/login.html")"
case "$TRACE_CODE" in 403|405|501) S="PASS" ;; *) S="FAIL" ;; esac
record WEB-04 Low "$S" "HTTP TRACE is disabled" "TRACE returned HTTP $TRACE_CODE"

expect WEB-05 Low "X-Content-Type-Options header is nosniff" \
  "$(hdr x-content-type-options | tr 'A-Z' 'a-z')" "nosniff"

XFO="$(hdr x-frame-options | tr 'a-z' 'A-Z')"
case "$XFO" in DENY|SAMEORIGIN) S="PASS" ;; *) S="FAIL" ;; esac
record WEB-06 Medium "$S" "X-Frame-Options header is sent" "x-frame-options is \"$XFO\""

expect WEB-07 Medium "Host firewall (ufw) is active" \
  "$(ufw status | head -1)" "Status: active"

record WEB-08 Medium MANUAL "Only ports 22 and 80 listen on the network" \
  "$(ss -ltn | awk 'NR>1 {print $4}' | paste -sd' ')"

# ======================== APPLICATION FILES AND RULES =====================
expect APP-01 High "No secret or development files in the web root" \
  "$(find "$WEBROOT" \( -name '.git' -o -name '.env*' -o -name '*.zip' -o -name '*.rules' \
      -o -name '.firebaserc' -o -name functions -o -name tests -o -name node_modules \
      -o -name 'serviceAccount*.json' \) 2>/dev/null | wc -l)" "0"

BAD=0
EVID=""
for P in .firebaserc current-firestore.rules appCodeSkinpawsible.zip functions/.env.skinpawsible; do
  CODE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$URL/$P")"
  EVID="$EVID /$P=$CODE"
  # 200 means the file can be downloaded; 000 means the server did not answer
  if [ "$CODE" = "200" ] || [ "$CODE" = "000" ]; then BAD=$((BAD + 1)); fi
done
if [ "$BAD" -eq 0 ]; then S="PASS"; else S="FAIL"; fi
record APP-02 High "$S" "Sensitive project files cannot be downloaded over HTTP" "HTTP codes:$EVID"

expect APP-03 Medium "No world-writable files in the web root" \
  "$(find "$WEBROOT" -xdev -type f -perm -0002 2>/dev/null | wc -l)" "0"

expect APP-04 Medium "Web server account cannot write to the web root" \
  "$(find "$WEBROOT" -xdev \( -user www-data -perm -u+w -o -group www-data -perm -g+w \) 2>/dev/null | wc -l)" "0"

HITS=0
EVID=""
for R in current-firestore.rules storage.rules; do
  if [ -f "$RULES_DIR/$R" ]; then
    N="$(grep -Ec 'allow[^;]*:[[:space:]]*if[[:space:]]+true' "$RULES_DIR/$R")"
    HITS=$((HITS + N))
    EVID="$EVID $R=$N"
  else
    HITS=$((HITS + 1))
    EVID="$EVID $R=MISSING"
  fi
done
if [ "$HITS" -eq 0 ]; then S="PASS"; else S="FAIL"; fi
record APP-05 High "$S" "Firestore and Storage rules have no 'if true' rule" "open rules found:$EVID"

record APP-06 Medium MANUAL "Firebase console review: API key restrictions and authorized domains" \
  "attach a screenshot as evidence/APP-06.png"
# --- End of AI-assisted section ---
# ================================ SUMMARY ==================================
{
  echo "----------------------------------------------------------------"
  echo "Summary: $PASS passed, $FAIL failed, $MANUAL manual"
  echo "Report saved to: $REPORT"
} | tee -a "$REPORT"

if [ "$FAIL" -eq 0 ]; then exit 0; else exit 1; fi
