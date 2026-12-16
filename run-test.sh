#!/usr/bin/env bash
# Usage: ./run-test.sh <bad|good> <path-to-dotnet> <label> [seconds]
#
# Runs `dotnet watch` (hot reload on) on <case>/Host under strace for a fixed time,
# then stops only its own process group and summarizes the inotify_init1 calls.
# The watcher's normal output is shown live and saved to results/<label>.watch.log;
# the strace log is results/<label>.strace.log.
set -u

CASE=${1:?usage: ./run-test.sh <bad|good> <path-to-dotnet> <label> [seconds]}
DOTNET=${2:?path to the dotnet executable to test}
LABEL=${3:?label for the log files}
SECS=${4:-30}

here=$(cd "$(dirname "$0")" && pwd)
[ -d "$here/$CASE/Host" ] || { echo "no $CASE/Host" >&2; exit 1; }

mkdir -p "$here/results"
LOG="$here/results/$LABEL.strace.log"
OUT="$here/results/$LABEL.watch.log"
rm -f "$LOG" "$OUT"

echo "case: $CASE   SDK: $("$DOTNET" --version)   fs.inotify.max_user_instances: $(cat /proc/sys/fs/inotify/max_user_instances)"

# Build once with this SDK first, so the timed run measures the watcher and not a
# cold rebuild (switching SDKs invalidates obj/).
"$DOTNET" build "$here/$CASE/Host/Host.csproj" -v q >/dev/null 2>&1

cd "$here/$CASE/Host"

# The wrapper shell lets us pipe through tee (live output + saved copy) while $! is
# still the process-group leader that we kill at the end.
export DOTNET LOG OUT ASPNETCORE_URLS=http://127.0.0.1:0
setsid bash -c '
  strace -f -tt -e trace=inotify_init,inotify_init1 -o "$LOG" \
    "$DOTNET" watch --non-interactive --no-launch-profile 2>&1 | tee "$OUT"
' &
PGID=$!

sleep "$SECS"
kill -9 -- "-$PGID" 2>/dev/null
wait 2>/dev/null

calls=$(grep -c inotify_init "$LOG")
failed=$(grep -c EMFILE "$LOG")
distinct=$(grep inotify_init "$LOG" | grep -v EMFILE | awk '{print $NF}' | sort -u | wc -l)

echo
echo "inotify_init1 calls:          $calls"
echo "failed with EMFILE:           $failed"
echo "distinct fd numbers returned: $distinct   (fewer than calls = watchers were closed and fds reused)"
if [ "$failed" -gt 0 ]; then
  echo "RESULT: CRASH (inotify instance limit reached)"
else
  echo "RESULT: OK"
fi
