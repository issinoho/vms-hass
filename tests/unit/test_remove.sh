#!/bin/sh
# --remove refuses while the agent of this node runs (DECISIONS.md D13).  The stub
# platform answers ha_plat_agent_running from HA_STUB_AGENT; no broker is needed:
# the port is closed, so "tried to connect" shows as the "retrying" line.
set -u
top=$(cd "$(dirname "$0")/../.." && pwd)
agent=$top/build/hass_agent
w=$top/build/rm_test
rm -rf "$w"; mkdir -p "$w/data"
printf 'MQTT_HOST=127.0.0.1\nMQTT_PORT=1\nDATA_DIR=%s/data\n' "$w" > "$w/a.conf"
fail=0
check() { what=$1; shift; if "$@"; then echo "  ok   $what"; else echo "  FAIL $what"; fail=1; fi; }

echo "== --remove with the agent running"
HA_STUB_AGENT=running "$agent" --remove "$w/a.conf" > "$w/running.log" 2>&1; rc=$?
check "failure exit status" test $rc -ne 0
check "names HASS\$CONTROL STOP" grep -q 'HASS\$ROOT:\[COM\]HASS\$CONTROL STOP' "$w/running.log"
check "no connection attempted" sh -c "! grep -q 'retrying\|broker' '$w/running.log'"

echo "== --remove when it cannot tell"
HA_STUB_AGENT=unknown "$agent" --remove "$w/a.conf" > "$w/unknown.log" 2>&1
check "warns, untruncated" grep -q 'cannot tell whether the agent is running.*run this again$' "$w/unknown.log"
check "and goes on to connect" grep -q 'retrying' "$w/unknown.log"

echo "== --remove with no agent running"
"$agent" --remove "$w/a.conf" > "$w/none.log" 2>&1
check "no refusal" sh -c "! grep -q 'remove refused\|cannot tell' '$w/none.log'"
check "goes on to connect" grep -q 'retrying' "$w/none.log"

[ $fail -eq 0 ]
