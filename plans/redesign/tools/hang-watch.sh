#!/bin/zsh
S=$1; LOG=$2; OUT=$3
hot=0; n=0
while true; do
  if grep -q "Test Suite 'Selected tests' \(passed\|failed\)\|\*\* TEST" $LOG 2>/dev/null; then break; fi
  pid=$(ps -axo pid,command | grep "Pipeline.app/Pipeline" | grep -v -e grep -e zsh -e xcodebuild -e watch.sh | awk '{print $1}' | head -1)
  if [[ -n $pid ]]; then
    cpu=$(ps -o %cpu= -p $pid | tr -d ' ' | cut -d. -f1)
    if [[ ${cpu:-0} -ge 90 ]]; then hot=$((hot+1)); else hot=0; fi
    if [[ $hot -ge 4 && $n -lt 3 ]]; then
      n=$((n+1)); echo "$(date +%T) pid $pid cpu $cpu, sampling $n; test: $(grep 'started' $LOG | tail -1)" >> $OUT/watch.txt
      sample $pid 4 -file $OUT/hang-$n.txt >/dev/null 2>&1
      hot=0
    fi
  fi
  sleep 10
done
echo "done $(date +%T)" >> $OUT/watch.txt
