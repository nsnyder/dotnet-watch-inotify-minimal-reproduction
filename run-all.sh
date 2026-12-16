#!/usr/bin/env bash
# Usage: ./run-all.sh
#
# Runs the four cases one after the other and prints a table:
#   1. SDK 10.0.400 / bad    expected: crash
#   2. SDK 10.0.116 / bad    expected: works
#   3. SDK 10.0.400 / good   expected: works
#   4. SDK 10.0.116 / good   expected: works
#
# Environment overrides:
#   DOTNET_400   dotnet executable for the "10.0.400" rows  (default: first `dotnet` on PATH)
#   DOTNET_116   dotnet executable for the "10.0.116" rows  (default: /usr/bin/dotnet)
#   SECS         seconds each run lasts                     (default: 30)
set -u

here=$(cd "$(dirname "$0")" && pwd)
DOTNET_400=${DOTNET_400:-$(command -v dotnet)}
DOTNET_116=${DOTNET_116:-/usr/bin/dotnet}
SECS=${SECS:-30}

# Total inotify instances currently held by this user's processes.
inotify_total() {
  find /proc/[0-9]*/fd -maxdepth 1 -lname 'anon_inode:inotify' 2>/dev/null | wc -l
}

echo "limit: $(cat /proc/sys/fs/inotify/max_user_instances)   baseline before starting: $(inotify_total)"
echo "(A clean baseline is about 5-10. If something else is running its own dotnet watch,"
echo " the numbers below are not trustworthy.)"
echo

printf '%-4s %-9s %-5s %-6s %-8s %-9s %-8s %-8s %s\n' \
  "#" SDK case calls "failed" "distinct" "baseline" "result" "expected"

run_case() {
  local number=$1 sdk=$2 exe=$3 case_name=$4 expected=$5
  local label="${sdk##*.}-${case_name}"          # 10.0.400 + bad -> 400-bad
  local baseline calls failed distinct result

  baseline=$(inotify_total)
  "$here/run-test.sh" "$case_name" "$exe" "$label" "$SECS" >/dev/null 2>&1

  local log="$here/results/$label.strace.log"
  calls=$(grep -c inotify_init "$log")
  failed=$(grep -c EMFILE "$log")
  distinct=$(grep inotify_init "$log" | grep -v EMFILE | awk '{print $NF}' | sort -u | wc -l)
  if [ "$failed" -gt 0 ]; then result=CRASH; else result=works; fi

  printf '%-4s %-9s %-5s %-6s %-8s %-9s %-8s %-8s %s\n' \
    "$number" "$sdk" "$case_name" "$calls" "$failed" "$distinct" "$baseline" "$result" "$expected"
}

run_case 1 10.0.400 "$DOTNET_400" bad  CRASH
run_case 2 10.0.116 "$DOTNET_116" bad  works
run_case 3 10.0.400 "$DOTNET_400" good works
run_case 4 10.0.116 "$DOTNET_116" good works

echo
echo "Per-run logs are in results/ (<label>.strace.log and <label>.watch.log)."
