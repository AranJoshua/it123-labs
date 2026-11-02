#!/usr/bin/env bash
#==============================================================================
# audit_outbox_cleaner.sh
#
# Cleans the outbox of an event audit workflow. Each event has its own folder
# with certificate files, reminder email drafts, and a responses.csv
# exported from a Google Form. A file called sent.log records all emails that
# went out. The tool that sends the emails appends to it, and the cleaner
# itself only reads it.
#
# A certificate or reminder is deleted only when both conditions below hold.
#   1. It is older than the retention period (7 days by default).
#   2. sent.log confirms it was delivered.
#
# Files that fail either test stay where they are. Older files without a delivery
# record are listed in the report, and so are reminders whose event is close or
# already over.
#
# Folder layout
#   audit_outbox/
#     sent.log
#     <EVENT>/
#       certificates/   certificate files
#       reminders/      reminder drafts (text file with an "Event-Date: YYYY-MM-DD" line)
#       responses.csv   Google Form export (header row, then one row per person)
#
# sent.log line format (fields separated by a pipe character)
#   2026-10-12 09:14:03 | SENT | EVENT | certificate | filename.pdf | person@example.com
#
# Usage
#   ./audit_outbox_cleaner.sh [-d DIR] [-r DAYS] [-u DAYS] [-t DATE] [-y|--yes]
#   ./audit_outbox_cleaner.sh --sample DIR      builds a sample outbox for testing
#   Run with -h for the full option list and the exit codes.
#
# The script is a dry run by default. It deletes only when -y or --yes is given.
# The --sample option keeps the test data inside this one file, so the whole
# demonstration can be reproduced with two commands.
#==============================================================================

set -u                      # treat unset variables as errors
set -o pipefail             # a failure anywhere in a pipeline fails the pipeline

# Associative arrays need Bash 4 or newer (Ubuntu ships Bash 5).
if [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
  echo "ERROR: Bash 4 or newer is required." >&2
  exit 1
fi

#------------------------------------------------------------------------------
# Defaults and exit codes
#------------------------------------------------------------------------------
OUTBOX_DIR="${HOME}/audit_outbox"
RETENTION_DAYS=7            # sent files older than this are deleted
URGENT_DAYS=5               # unsent reminders for events this close are urgent
LIVE=0                      # 0 = dry run, 1 = live deletion
TODAY_OVERRIDE=""           # set with -t to pretend today is another date
SAMPLE_DIR=""              # set with --sample to build a test outbox and exit

EX_OK=0
EX_USAGE=1                  # bad option or value
EX_OUTBOX=2                 # outbox folder missing or not accessible
EX_SENTLOG=3                # sent.log missing or unreadable
EX_LOCKED=4                 # another live run is active
EX_DELETE_FAILED=5          # one or more deletions failed
EX_AUDIT_TRAIL=6            # report or log could not be written during a live run

#------------------------------------------------------------------------------
# Small helpers
#------------------------------------------------------------------------------
usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options
  -d DIR      Outbox folder (default: \$HOME/audit_outbox)
  -r DAYS     Delete sent files older than DAYS days (default: 7)
  -u DAYS     Mark unsent reminders as urgent when the event is within DAYS days (default: 5)
  -t DATE     Treat DATE (YYYY-MM-DD) as today, so a test can jump ahead in time
  -s, --sample DIR  Build a sample outbox with dummy data in DIR, then exit
  -y, --yes   Delete the files. Without this flag the script only reports.
  -h, --help  Show this help

Exit codes
  0  success
  1  bad option or value
  2  outbox folder missing or not accessible
  3  sent.log missing or unreadable
  4  another live run is active
  5  one or more deletions failed
  6  report or audit log could not be written during a live run
EOF
}

err() { printf 'ERROR: %s\n' "$*" >&2; }

# die CODE MESSAGE  prints the message and exits with the given code.
die() {
  local code="$1"
  shift
  err "$*"
  exit "$code"
}

# trim STRING  prints the string without leading or trailing whitespace.
trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

# has_non_ascii STRING  succeeds when the string contains a non-ASCII byte.
has_non_ascii() {
  printf '%s' "$1" | LC_ALL=C grep -q '[^ -~]'
}

WARNINGS=()
warn() { WARNINGS+=("$*"); }

#------------------------------------------------------------------------------
# Sample data builder (the --sample option)
#
# Creates a throwaway outbox full of dummy events so the cleaner can be tested
# the same way on each run. All names and emails are invented for data privacy
# purposes, so the details of actual attendees and scholars stay out of the
# script. File ages are set with touch -d, and all Event-Dates are written
# relative to today, so the sample works on a different day just as well.
#------------------------------------------------------------------------------

# sample_mkfile PATH AGE_IN_DAYS BODY  creates a file and backdates it.
sample_mkfile() {
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "$3" > "$1"
  touch -d "$2 days ago" "$1"
}

# sample_day OFFSET  prints a date relative to today, for example "+2 days".
sample_day() { date -d "$1" +%F; }

# sample_stamp DAYS_AGO  prints a sent.log timestamp from DAYS_AGO days ago.
sample_stamp() { date -d "$1 days ago" '+%F %T'; }

build_sample_outbox() {
  local base="${1%/}" t p b
  if [ -e "$base" ]; then
    err "$base already exists. Remove it first or choose another folder."
    return "$EX_USAGE"
  fi

  # Event 1 (TUKDO). A mix of sent, unsent, recent, and urgent files.
  t="$base/TUKDO"
  sample_mkfile "$t/certificates/Dela_Cruz_Juan_Certificate.pdf" 10 "dummy certificate"
  sample_mkfile "$t/certificates/Ibañez_Maria_Certificate.pdf"   9  "dummy certificate"
  sample_mkfile "$t/certificates/Soriano_Liza_Certificate.pdf"   12 "dummy certificate"
  sample_mkfile "$t/certificates/Reyes_Carlo_Certificate.pdf"    2  "dummy certificate"
  sample_mkfile "$t/reminders/reminder_Dela_Cruz_Juan.txt" 9 "Event-Date: $(sample_day '-8 days')
Reminder text for the earlier session."
  sample_mkfile "$t/reminders/reminder_Soriano_Liza.txt" 3 "Event-Date: $(sample_day '+2 days')
Reminder text for the coming session."
  cat > "$t/responses.csv" <<EOF
Timestamp,Full Name,Email Address
2026-10-01 08:00:00,Juan Dela Cruz,juan.delacruz@example.com
2026-10-01 08:02:10,Maria Ibañez,maria.ibanez@example.com
2026-10-01 08:05:44,Liza Soriano,liza.soriano@example.com
2026-10-01 08:09:31,Carlo Reyes,carlo.reyes@example.com
2026-10-01 08:11:02,"Tolentino, Mark",mark.tolentino@example.com
2026-10-01 08:15:20,Bea Villanueva
2026-10-01 08:17:55,Pedro Garcia,pedro_at_example
EOF

  # Event 2 (PAGSUKOL). Names with spaces, commas, and an ñ, a CRLF export, and
  # a certificate aged seven and a half days (find -mtime +7 would skip it).
  p="$base/PAGSUKOL"
  sample_mkfile "$p/certificates/Nuñez, Jose Certificate.pdf" 14 "dummy certificate"
  sample_mkfile "$p/certificates/Peña Ana Certificate.pdf"    8  "dummy certificate"
  sample_mkfile "$p/certificates/Lopez_Rita_Certificate.pdf"  8  "dummy certificate"
  touch -d "180 hours ago" "$p/certificates/Lopez_Rita_Certificate.pdf"
  sample_mkfile "$p/reminders/reminder_batch_1.txt" 8 "Event-Date: $(sample_day '+20 days')
Batch 1 text."
  sample_mkfile "$p/reminders/reminder_batch_2.txt" 9 "Event-Date: $(sample_day '+4 days')
Batch 2 text."
  sample_mkfile "$p/reminders/reminder_batch_3.txt" 9 "Event-Date: $(sample_day '+30 days')
Batch 3 text."
  sample_mkfile "$p/reminders/reminder_batch_4.txt" 1 "This draft is missing its date line."
  printf 'Timestamp,Full Name,Email Address\r\n2026-10-02 09:00:00,Jose Nuñez,jose.nunez@example.com\r\n2026-10-02 09:03:00,Ana Peña,ana.pena@example.com\r\n2026-10-02 09:04:30,Rita Lopez,rita.lopez@example.com\r\n2026-10-02 09:06:00,Bea Villanueva,bea.villanueva@example.com\r\n' > "$p/responses.csv"

  # Event 3 (TABANG). A stale reminder, an old unsent certificate, and a missing
  # responses.csv.
  b="$base/TABANG"
  sample_mkfile "$b/certificates/Santos_Rico_Certificate.pdf" 20 "dummy certificate"
  sample_mkfile "$b/reminders/reminder_old_draft.txt" 15 "Event-Date: $(sample_day '-10 days')
Draft for an event that already happened."
  sample_mkfile "$b/reminders/reminder_old_sent.txt"  15 "Event-Date: $(sample_day '-10 days')
Sent reminder for the same event."

  # A folder that is not an event at all.
  mkdir -p "$base/Misc_Notes"

  # A file with locked permissions. A normal user cannot read it, so the cleaner
  # should warn and skip it. The root account ignores file permissions, so this
  # file is only created for normal users.
  if [ "$(id -u)" -ne 0 ]; then
    sample_mkfile "$b/certificates/Locked_Dummy_Certificate.pdf" 10 "locked certificate"
    chmod 000 "$b/certificates/Locked_Dummy_Certificate.pdf"
  fi

  # sent.log, with one comment line and one malformed line on purpose.
  {
    echo "# sent.log for the sample outbox"
    echo "$(sample_stamp 9) | SENT | TUKDO | certificate | Dela_Cruz_Juan_Certificate.pdf | juan.delacruz@example.com"
    echo "$(sample_stamp 9) | SENT | TUKDO | certificate | Ibañez_Maria_Certificate.pdf | maria.ibanez@example.com"
    echo "$(sample_stamp 2) | SENT | TUKDO | certificate | Reyes_Carlo_Certificate.pdf | carlo.reyes@example.com"
    echo "$(sample_stamp 9) | SENT | TUKDO | reminder | reminder_Dela_Cruz_Juan.txt | juan.delacruz@example.com"
    echo "this line is garbage and should be skipped"
    echo "$(sample_stamp 13) | SENT | PAGSUKOL | certificate | Nuñez, Jose Certificate.pdf | jose.nunez@example.com"
    echo "$(sample_stamp 7) | SENT | PAGSUKOL | certificate | Peña Ana Certificate.pdf | ana.pena@example.com"
    echo "$(sample_stamp 7) | SENT | PAGSUKOL | certificate | Lopez_Rita_Certificate.pdf | rita.lopez@example.com"
    echo "$(sample_stamp 8) | SENT | PAGSUKOL | reminder | reminder_batch_1.txt | all.examinees@example.com"
    echo "$(sample_stamp 14) | SENT | TABANG | reminder | reminder_old_sent.txt | all.scholars@example.com"
  } > "$base/sent.log"

  echo "Sample outbox created at $base"
  echo
  echo "Try these next."
  echo "  $(basename "$0") -d \"$base\"            (dry run)"
  echo "  $(basename "$0") -d \"$base\" --yes      (live deletion)"
  echo "  $(basename "$0") -d \"$base\" -t $(sample_day '+10 days')   (pretend ten days have passed)"
  return 0
}

#------------------------------------------------------------------------------
# Read the command line
#------------------------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    -d) [ $# -ge 2 ] || { err "-d needs a folder"; usage >&2; exit "$EX_USAGE"; }
        OUTBOX_DIR="$2"; shift 2 ;;
    -r) [ $# -ge 2 ] || { err "-r needs a number of days"; usage >&2; exit "$EX_USAGE"; }
        RETENTION_DAYS="$2"; shift 2 ;;
    -u) [ $# -ge 2 ] || { err "-u needs a number of days"; usage >&2; exit "$EX_USAGE"; }
        URGENT_DAYS="$2"; shift 2 ;;
    -t) [ $# -ge 2 ] || { err "-t needs a date"; usage >&2; exit "$EX_USAGE"; }
        TODAY_OVERRIDE="$2"; shift 2 ;;
    -s|--sample) [ $# -ge 2 ] || { err "--sample needs a folder"; usage >&2; exit "$EX_USAGE"; }
        SAMPLE_DIR="$2"; shift 2 ;;
    -y|--yes) LIVE=1; shift ;;
    -h|--help) usage; exit "$EX_OK" ;;
    *) err "Unknown option: $1"; usage >&2; exit "$EX_USAGE" ;;
  esac
done

# The --sample option builds the test data and stops.
if [ -n "$SAMPLE_DIR" ]; then
  build_sample_outbox "$SAMPLE_DIR"
  exit "$?"
fi

[[ "$RETENTION_DAYS" =~ ^[0-9]+$ ]] || die "$EX_USAGE" "-r must be a whole number of days"
[[ "$URGENT_DAYS" =~ ^[0-9]+$ ]]    || die "$EX_USAGE" "-u must be a whole number of days"
if [ -n "$TODAY_OVERRIDE" ]; then
  [[ "$TODAY_OVERRIDE" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] && date -d "$TODAY_OVERRIDE" +%F >/dev/null 2>&1 \
    || die "$EX_USAGE" "-t must be a valid date written as YYYY-MM-DD"
fi

OUTBOX_DIR="${OUTBOX_DIR%/}"

#------------------------------------------------------------------------------
# Work out "today" and the cutoff for old files
#------------------------------------------------------------------------------
if [ -n "$TODAY_OVERRIDE" ]; then
  TODAY="$TODAY_OVERRIDE"
  NOW_EPOCH=$(date -d "$TODAY $(date +%H:%M:%S)" +%s)
else
  TODAY=$(date +%F)
  NOW_EPOCH=$(date +%s)
fi
TODAY_EPOCH=$(date -d "$TODAY" +%s)
CUTOFF_EPOCH=$(( NOW_EPOCH - RETENTION_DAYS * 86400 ))
RUN_STAMP=$(date +%Y-%m-%d_%H%M%S)

#------------------------------------------------------------------------------
# Pre-flight checks. Each failure exits with its own code.
#------------------------------------------------------------------------------
[ -d "$OUTBOX_DIR" ] || die "$EX_OUTBOX" "Outbox folder not found: $OUTBOX_DIR"
{ [ -r "$OUTBOX_DIR" ] && [ -x "$OUTBOX_DIR" ]; } || die "$EX_OUTBOX" "Outbox folder is not readable: $OUTBOX_DIR"
if [ "$LIVE" -eq 1 ] && [ ! -w "$OUTBOX_DIR" ]; then
  die "$EX_OUTBOX" "Outbox folder is not writable, so deletion is not possible: $OUTBOX_DIR"
fi

SENT_LOG="$OUTBOX_DIR/sent.log"
[ -f "$SENT_LOG" ] || die "$EX_SENTLOG" "sent.log not found in $OUTBOX_DIR. Deleting without it would be a guess, so the run stops here."
[ -r "$SENT_LOG" ] || die "$EX_SENTLOG" "sent.log exists but cannot be read: $SENT_LOG"

REPORT_DIR="$OUTBOX_DIR/reports"
CLEAN_LOG="$OUTBOX_DIR/cleaner.log"
REPORT_FILE=""
if mkdir -p "$REPORT_DIR" 2>/dev/null && [ -w "$REPORT_DIR" ]; then
  REPORT_FILE="$REPORT_DIR/audit_report_${RUN_STAMP}.txt"
fi

# A live run must leave an audit trail. If the trail cannot be written, the run stops before deletion begins.
LOCK_DIR="$OUTBOX_DIR/.cleaner.lock"
LOCK_HELD=0
if [ "$LIVE" -eq 1 ]; then
  # Appending nothing to the log proves it can be written. A bare touch would
  # succeed on a read-only log that the current user owns.
  if [ -z "$REPORT_FILE" ] || ! { : >> "$CLEAN_LOG"; } 2>/dev/null; then
    die "$EX_AUDIT_TRAIL" "Cannot write the report folder or cleaner.log. Deletion is skipped when an audit trail cannot be kept."
  fi
fi

#------------------------------------------------------------------------------
# Lock file. Only live runs take it, because two overlapping deletions could
# collide. A lock left behind by a crashed run is detected through its PID.
#------------------------------------------------------------------------------
release_lock() {
  if [ "$LOCK_HELD" -eq 1 ]; then
    rm -rf "$LOCK_DIR"
  fi
}

acquire_lock() {
  local other
  if mkdir "$LOCK_DIR" 2>/dev/null; then
    echo $$ > "$LOCK_DIR/pid"
    LOCK_HELD=1
    return 0
  fi
  other="$(cat "$LOCK_DIR/pid" 2>/dev/null)"
  if [ -n "$other" ] && kill -0 "$other" 2>/dev/null; then
    die "$EX_LOCKED" "Another live run is active (PID $other)."
  fi
  # The previous owner is gone, so the lock is stale and can be replaced.
  rm -rf "$LOCK_DIR"
  mkdir "$LOCK_DIR" 2>/dev/null || die "$EX_LOCKED" "Could not take the lock at $LOCK_DIR"
  echo $$ > "$LOCK_DIR/pid"
  LOCK_HELD=1
}

trap release_lock EXIT
if [ "$LIVE" -eq 1 ]; then
  acquire_lock
fi

#------------------------------------------------------------------------------
# Counters and result lists
#------------------------------------------------------------------------------
EVENTS_SCANNED=0
FILES_SEEN=0
NON_ASCII_NAMES=0
KEPT_RECENT=0               # sent but still inside the retention period
PENDING_NEW=0               # unsent but still new
SENT_ROWS=0
SENT_BAD_ROWS=0
RESPONSES_READ=0
BAD_CSV_ROWS=0
CLEARED_CERTS=0
CLEARED_REMINDERS=0

URGENT_LIST=()
UNSENT_LIST=()
STALE_LIST=()
CLEARED_CERT_LIST=()
CLEARED_REMINDER_LIST=()
MISSED_LIST=()
FAILED_LIST=()

declare -A SENT_FILE        # key "event|type|filename" is present when that file was sent
declare -A SENT_CERT_TO     # key "event|email" is present when a certificate went to that person

#------------------------------------------------------------------------------
# Load sent.log into memory. Malformed lines are counted and skipped.
#------------------------------------------------------------------------------
load_sent_log() {
  local ts action event type fname rcpt n=0 key
  while IFS='|' read -r ts action event type fname rcpt || [ -n "$ts" ]; do
    n=$((n + 1))
    ts="$(trim "$ts")"
    [ -z "$ts" ] && continue                 # blank line
    case "$ts" in \#*) continue ;; esac      # comment line
    action="$(trim "$action")"
    event="$(trim "$event")"
    type="$(trim "$type")"
    fname="$(trim "$fname")"
    rcpt="$(trim "$rcpt")"
    rcpt="${rcpt,,}"
    if [ -z "$action" ] || [ -z "$event" ] || [ -z "$type" ] || [ -z "$fname" ] || [ -z "$rcpt" ]; then
      SENT_BAD_ROWS=$((SENT_BAD_ROWS + 1))
      warn "sent.log line $n is malformed and was skipped"
      continue
    fi
    [ "$action" = "SENT" ] || continue
    SENT_ROWS=$((SENT_ROWS + 1))
    key="$event|$type|$fname"
    SENT_FILE[$key]=1
    if [ "$type" = "certificate" ]; then
      key="$event|$rcpt"
      SENT_CERT_TO[$key]=1
    fi
  done < "$SENT_LOG"
}

#------------------------------------------------------------------------------
# audit_log ACTION EVENT TYPE FILE REASON  appends one line to cleaner.log.
#------------------------------------------------------------------------------
audit_log() {
  printf '%s | %s | %s | %s | %s | %s\n' "$(date '+%F %T')" "$1" "$2" "$3" "$4" "$5" >> "$CLEAN_LOG"
}

#------------------------------------------------------------------------------
# reminder_days_until FILE  prints the days from today until the Event-Date
# written inside the reminder. Fails when the line is missing or invalid.
#------------------------------------------------------------------------------
reminder_days_until() {
  local line value epoch
  line=$(grep -m1 -i '^Event-Date:' -- "$1" 2>/dev/null | tr -d '\r') || return 1
  [ -n "$line" ] || return 1
  value="$(trim "${line#*:}")"
  [[ "$value" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || return 1
  epoch=$(date -d "$value" +%s 2>/dev/null) || return 1
  echo $(( (epoch - TODAY_EPOCH) / 86400 ))
}

#------------------------------------------------------------------------------
# clear_file PATH EVENT TYPE NAME  deletes one confirmed-sent old file (or only
# reports it during a dry run) and records the result.
#------------------------------------------------------------------------------
clear_file() {
  local path="$1" event="$2" type="$3" name="$4"
  local entry="$event | $name"

  if [ "$LIVE" -eq 1 ]; then
    if rm -f -- "$path" 2>/dev/null && [ ! -e "$path" ]; then
      audit_log "DELETED" "$event" "$type" "$name" "sent and older than ${RETENTION_DAYS} days"
    else
      FAILED_LIST+=("$event | $type | $name")
      audit_log "FAILED" "$event" "$type" "$name" "could not delete"
      return
    fi
  fi

  if [ "$type" = "certificate" ]; then
    CLEARED_CERTS=$((CLEARED_CERTS + 1))
    CLEARED_CERT_LIST+=("$entry")
  else
    CLEARED_REMINDERS=$((CLEARED_REMINDERS + 1))
    CLEARED_REMINDER_LIST+=("$entry")
  fi
}

#------------------------------------------------------------------------------
# process_file PATH EVENT TYPE  decides what happens to one file.
# Each file ends up under only one label, and the most serious label wins.
#------------------------------------------------------------------------------
process_file() {
  local path="$1" event="$2" type="$3"
  local name mtime key is_old=0 is_sent=0 days_until="" age_days

  name="$(basename "$path")"
  FILES_SEEN=$((FILES_SEEN + 1))
  if has_non_ascii "$name"; then
    NON_ASCII_NAMES=$((NON_ASCII_NAMES + 1))
  fi

  if [ ! -r "$path" ]; then
    warn "Unreadable file skipped: $event/${type}s/$name"
    return
  fi
  if ! mtime=$(stat -c %Y -- "$path" 2>/dev/null); then
    warn "Could not read the modification time of $event/${type}s/$name"
    return
  fi

  [ "$mtime" -lt "$CUTOFF_EPOCH" ] && is_old=1
  key="$event|$type|$name"
  [ -n "${SENT_FILE[$key]+x}" ] && is_sent=1
  age_days=$(( (NOW_EPOCH - mtime) / 86400 ))

  if [ "$type" = "reminder" ]; then
    days_until="$(reminder_days_until "$path")" || warn "Reminder has a missing or invalid Event-Date line: $event/reminders/$name"
  fi

  # Sent files are cleared once they are old enough.
  if [ "$is_sent" -eq 1 ]; then
    if [ "$is_old" -eq 1 ]; then
      clear_file "$path" "$event" "$type" "$name"
    else
      KEPT_RECENT=$((KEPT_RECENT + 1))
    fi
    return
  fi

  # From here on the file is missing from sent.log.
  if [ "$type" = "reminder" ] && [ -n "$days_until" ]; then
    if [ "$days_until" -lt 0 ]; then
      STALE_LIST+=("$event | $name | event date passed $(( -days_until )) day(s) ago")
      return
    elif [ "$days_until" -le "$URGENT_DAYS" ]; then
      if [ "$days_until" -eq 0 ]; then
        URGENT_LIST+=("$event | $name | event is today")
      else
        URGENT_LIST+=("$event | $name | event in $days_until day(s)")
      fi
      return
    fi
  fi

  if [ "$is_old" -eq 1 ]; then
    UNSENT_LIST+=("$event | $type | $name | $age_days day(s) old")
  else
    PENDING_NEW=$((PENDING_NEW + 1))
  fi
}

#------------------------------------------------------------------------------
# check_responses EVENT CSV  lists people who answered the form but lack a
# certificate recorded in sent.log. Malformed rows are counted and skipped.
#------------------------------------------------------------------------------
check_responses() {
  local event="$1" csv="$2" line n=0 commas email key
  if [ ! -f "$csv" ]; then
    warn "Event '$event' lacks a responses.csv, so the missed-recipient check was skipped"
    return
  fi
  if [ ! -r "$csv" ]; then
    warn "responses.csv in '$event' is unreadable, so the missed-recipient check was skipped"
    return
  fi

  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line="${line%$'\r'}"                     # exports from Windows end lines with CRLF
    [ "$n" -eq 1 ] && continue               # header row
    [ -z "$(trim "$line")" ] && continue     # blank row

    commas="${line//[^,]/}"
    email="$(trim "${line##*,}")"            # the email is the last column
    email="${email//\"/}"
    email="${email,,}"

    if [ "${#commas}" -lt 2 ] || ! [[ "$email" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then
      BAD_CSV_ROWS=$((BAD_CSV_ROWS + 1))
      warn "Malformed row skipped in $event/responses.csv at line $n"
      continue
    fi

    RESPONSES_READ=$((RESPONSES_READ + 1))
    key="$event|$email"
    if [ -z "${SENT_CERT_TO[$key]+x}" ]; then
      MISSED_LIST+=("$event | $email | answered the form, certificate not sent")
    fi
  done < "$csv"
}

#------------------------------------------------------------------------------
# Report printing
#------------------------------------------------------------------------------
print_section() {
  local title="$1"
  local -n items="$2"
  local item
  echo
  echo "$title (${#items[@]})"
  if [ "${#items[@]}" -eq 0 ]; then
    echo "  none"
  else
    for item in "${items[@]}"; do
      echo "  $item"
    done
  fi
}

print_report() {
  local mode verb
  if [ "$LIVE" -eq 1 ]; then
    mode="LIVE (confirmed-sent old files are deleted)"
    verb="Deleted"
  else
    mode="DRY RUN (files are only listed)"
    verb="Would delete"
  fi

  echo "=============================================================="
  echo " AUDIT OUTBOX CLEANER REPORT"
  echo "=============================================================="
  printf '%-18s %s\n' "Run time" "$(date '+%F %T')"
  printf '%-18s %s\n' "Treated as today" "$TODAY"
  printf '%-18s %s\n' "Mode" "$mode"
  printf '%-18s %s\n' "Outbox" "$OUTBOX_DIR"
  printf '%-18s %s\n' "Retention" "$RETENTION_DAYS day(s)"
  printf '%-18s %s\n' "Urgent window" "$URGENT_DAYS day(s)"

  print_section "URGENT unsent reminders" URGENT_LIST
  print_section "Unsent files older than $RETENTION_DAYS day(s)" UNSENT_LIST
  print_section "Stale reminders (event date passed, still unsent)" STALE_LIST
  print_section "$verb certificates (sent and older than $RETENTION_DAYS day(s))" CLEARED_CERT_LIST
  print_section "$verb reminders (sent and older than $RETENTION_DAYS day(s))" CLEARED_REMINDER_LIST
  print_section "Recipients without a certificate sent" MISSED_LIST
  print_section "Failed deletions" FAILED_LIST
  print_section "Warnings" WARNINGS

  echo
  echo "--------------------------------------------------------------"
  echo " SUMMARY"
  echo "--------------------------------------------------------------"
  printf '%-34s %s\n' "Events scanned" "$EVENTS_SCANNED"
  printf '%-34s %s\n' "Files inspected" "$FILES_SEEN"
  printf '%-34s %s\n' "Certificates cleared" "$CLEARED_CERTS"
  printf '%-34s %s\n' "Reminders cleared" "$CLEARED_REMINDERS"
  printf '%-34s %s\n' "Unsent (old)" "${#UNSENT_LIST[@]}"
  printf '%-34s %s\n' "Stale" "${#STALE_LIST[@]}"
  printf '%-34s %s\n' "Urgent" "${#URGENT_LIST[@]}"
  printf '%-34s %s\n' "Recipients missed" "${#MISSED_LIST[@]}"
  printf '%-34s %s\n' "Kept (sent, still recent)" "$KEPT_RECENT"
  printf '%-34s %s\n' "Kept (unsent, still new)" "$PENDING_NEW"
  printf '%-34s %s\n' "sent.log rows read" "$SENT_ROWS"
  printf '%-34s %s\n' "Malformed sent.log rows" "$SENT_BAD_ROWS"
  printf '%-34s %s\n' "Form responses read" "$RESPONSES_READ"
  printf '%-34s %s\n' "Malformed CSV rows" "$BAD_CSV_ROWS"
  printf '%-34s %s\n' "Non-ASCII filenames" "$NON_ASCII_NAMES"
  echo
  echo "Audit complete."
}

#------------------------------------------------------------------------------
# Main
#------------------------------------------------------------------------------
shopt -s nullglob           # an empty folder gives an empty list instead of a literal "*"

load_sent_log

for event_path in "$OUTBOX_DIR"/*/; do
  event="$(basename "$event_path")"
  [ "$event" = "reports" ] && continue

  if [ ! -d "${event_path}certificates" ] && [ ! -d "${event_path}reminders" ]; then
    warn "Folder '$event' lacks a certificates or reminders subfolder and was skipped"
    continue
  fi
  EVENTS_SCANNED=$((EVENTS_SCANNED + 1))

  for sub in certificates reminders; do
    [ -d "${event_path}${sub}" ] || continue
    if [ "$sub" = "certificates" ]; then
      type="certificate"
    else
      type="reminder"
    fi
    for file in "${event_path}${sub}"/*; do
      [ -f "$file" ] || continue
      process_file "$file" "$event" "$type"
    done
  done

  check_responses "$event" "${event_path}responses.csv"
done

if [ -n "$REPORT_FILE" ]; then
  print_report | tee "$REPORT_FILE"
  echo
  echo "Report saved to $REPORT_FILE"
else
  print_report
  echo
  echo "Note: the report folder is not writable, so this report was only printed."
fi

if [ "${#FAILED_LIST[@]}" -gt 0 ]; then
  exit "$EX_DELETE_FAILED"
fi
exit "$EX_OK"
