#!/bin/bash
# Keeps a fresh simulator from spending the runner on its own housekeeping: photo analysis and the like took every core
# (load average 500 on 4 cores, run 434), and pages of the app then did not answer the tests for minutes.
#   quiet_simulator.sh boot <udid>         starts the simulator without those services and waits until it is calm
#   quiet_simulator.sh watch <udid> <log>  once a minute ends those that came back and notes the load
JOBS="mediaanalysisd photoanalysisd suggestd duetexpertd knowledgeconstructiond apsd healthd siriactionsd newsd
  assistantd triald proactived routined parsecd fitnessintelligenced amsengagementd"
case "$1" in
boot)
  FLAGS=()
  for job in $JOBS; do FLAGS+=("--disabledJob=com.apple.$job"); done
  xcrun simctl shutdown "$2" >/dev/null 2>&1
  xcrun simctl boot "$2" "${FLAGS[@]}" || xcrun simctl boot "$2" || true
  xcrun simctl bootstatus "$2" -b >/dev/null || true
  # Its first minutes are its own: tests that start in them time out.
  for _ in $(seq 32); do
    LOAD=$(sysctl -n vm.loadavg | awk '{print int($2)}')
    [ "$LOAD" -lt 30 ] && break
    sleep 15
  done
  echo "Simulator started, load $(sysctl -n vm.loadavg), $(sysctl -n vm.swapusage)"
  ;;
watch)
  while true; do
    for job in mediaanalysisd photoanalysisd suggestd duetexpertd knowledgeconstructiond; do
      pkill -9 -f "simruntime.*/$job( |\$)" 2>/dev/null
    done
    {
      printf 'LOAD %s %s swap %s |' "$(date +%H:%M:%S)" "$(sysctl -n vm.loadavg)" "$(sysctl -n vm.swapusage | awk '{print $6}')"
      ps -Aro pcpu=,comm= | head -7 | awk '{n=$1; $1=""; k=split($0,p,"/"); printf " %s %s |", n, p[k]}'
      echo
    } >> "$3" 2>/dev/null
    sleep 60
  done
  ;;
esac
