#!/bin/bash
# Keeps a fresh simulator from spending the runner on its own housekeeping: photo analysis and the like took every core
# (load average 500 on 4 cores, run 434), and pages of the app then did not answer the tests for minutes.
# quiet_simulator.sh <udid> <log>: turns the services off, then once a minute ends those that came back and notes the load.
UDID=$1
LOG=$2
NAMES="mediaanalysisd photoanalysisd mediaanalysisd-service photolibraryd-analysis suggestd duetexpertd knowledgeconstructiond searchd.indexer"
for name in mediaanalysisd photoanalysisd suggestd duetexpertd knowledgeconstructiond; do
  for domain in system user/501 user/foreground; do
    xcrun simctl spawn "$UDID" launchctl disable "$domain/com.apple.$name" >/dev/null 2>&1
    xcrun simctl spawn "$UDID" launchctl bootout "$domain/com.apple.$name" >/dev/null 2>&1
  done
done
while true; do
  for name in $NAMES; do pkill -9 -f "simruntime.*/$name( |\$)" 2>/dev/null; done
  {
    printf 'LOAD %s %s |' "$(date +%H:%M:%S)" "$(sysctl -n vm.loadavg)"
    ps -Aro pcpu=,comm= | head -7 | awk '{n=$1; $1=""; k=split($0,p,"/"); printf " %s %s |", n, p[k]}'
    echo
  } >> "$LOG" 2>/dev/null
  sleep 60
done
