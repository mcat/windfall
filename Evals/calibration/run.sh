#!/bin/zsh
# Runs the stand-in calibration of docs/research/local-standins.md, one eval at a time.
#
# Usage, from the repository root, after `make build lab` (release builds in .build):
#   Evals/calibration/run.sh A [MODEL...]   # defaults, --perturb 3
#   Evals/calibration/run.sh B [MODEL...]   # each ablation as one pinned run, then live reruns of the stand-ins
#   Evals/calibration/run.sh C [MODEL...]   # each ablation with --perturb 3 (run 0 replays from the cache)
#   Evals/calibration/run.sh D [MANIFEST]   # --compare outputs for the runs in MANIFEST, to stdout
# MODEL is core, qwen3-4b or smollm3-3b; the default is all three. D needs no model and
# reads Evals/runs/calibration-logs/manifest.tsv by default.
#
# Logs and the manifest go to Evals/runs/calibration-logs/ (gitignored). Then:
#   python3 -I Evals/calibration/analyze.py Evals/runs/calibration-logs/manifest.tsv \
#       Evals/baselines/dev.json Evals/runs/calibration-logs/out
# Dev split only. Never run this on the test split.
set -u
cd "$(dirname "$0")/../.."
WF=.build/release/windfall
LAB=.build/release/windfall-lab
CACHE=Evals/runs/calibration-cache
CFG=Evals/calibration/configs
OUT=Evals/runs/calibration-logs
mkdir -p $OUT
MANIFEST=$OUT/manifest.tsv

typeset -A MODELDIR
MODELDIR[qwen3-4b]=$HOME/.windfall/models/qwen3-4b
MODELDIR[smollm3-3b]=$HOME/.windfall/models/smollm3-3b
typeset -A CFGFILE
CFGFILE[k2]=$CFG/examples-2.json
CFGFILE[minimal]=$CFG/prompt-minimal.json
CFGFILE[nosyn]=$CFG/synonyms-off.json
CFGFILE[k6]=$CFG/examples-6.json

phase=${1:-}
shift $(( $# > 0 ? 1 : 0 ))
if (( $# )); then models=($@); else models=(core qwen3-4b smollm3-3b); fi
standins=(${models:#core})

# run MODEL CONFIG LABEL [extra eval args...]
run() {
  local model=$1 cfg=$2 label=$3; shift 3
  local free=$(df -g ~ | awk 'NR==2 {print $4}')
  if (( free < 12 )); then echo "stop: only ${free} GiB free" | tee -a $OUT/driver.log; exit 9; fi
  local args=(eval --label $label "$@")
  [[ $cfg != default ]] && args+=(--config $CFGFILE[$cfg])
  local cmd
  if [[ $model == core ]]; then cmd=($WF $args); else cmd=($LAB --model $MODELDIR[$model] --emulate core3 $args); fi
  echo "$(date +%H:%M:%S) start $label: ${cmd[*]}" | tee -a $OUT/driver.log
  ${cmd[@]} > $OUT/$label.log 2>&1
  local rc=$?
  local file=$(sed -n 's/^run file: //p' $OUT/$label.log | tail -1)
  file=${file#$PWD/}
  echo "$(date +%H:%M:%S) done $label rc=$rc $file" | tee -a $OUT/driver.log
  printf '%s\t%s\t%s\t%s\t%s\n' $label $model $cfg $rc $file >> $MANIFEST
  if (( rc != 0 && rc != 3 )); then echo "stop: $label failed with $rc" | tee -a $OUT/driver.log; exit 8; fi
}

# compare TITLE BASELINE CANDIDATE
compare() {
  print "## $1"
  print "\$ windfall eval --compare $2 $3"
  $WF eval --compare $2 $3
  print
}

case $phase in
D)
  local manifest=${1:-$MANIFEST}
  typeset -A file
  while IFS=$'\t' read -r label model cfg rc path; do file[$label]=$path; done < $manifest
  for m in core qwen3-4b smollm3-3b smollm3-3b-open; do
    [[ -n ${file[cal-$m-default]:-} ]] || continue
    for cfg in k2 minimal nosyn k6; do
      [[ -n ${file[cal-$m-$cfg-p3]:-} ]] && compare "$m: default against $cfg (--perturb 3)" ${file[cal-$m-default]} ${file[cal-$m-$cfg-p3]}
    done
  done
  for m in qwen3-4b smollm3-3b smollm3-3b-open; do
    [[ -n ${file[cal-$m-default]:-} ]] && compare "AFM 3 Core default against $m default (--perturb 3)" ${file[cal-core-default]} ${file[cal-$m-default]}
  done
  compare "Fresh AFM 3 Core default against Evals/baselines/dev.json" Evals/baselines/dev.json ${file[cal-core-default]}
  exit 0
  ;;
A)
  for m in $models; do
    run $m default cal-$m-default --perturb 3 --cache $CACHE
  done
  ;;
B)
  for cfg in k2 minimal nosyn k6; do
    for m in $models; do
      run $m $cfg cal-$m-$cfg --cache $CACHE
    done
  done
  # Live reruns of the pinned default without the cache: is each stand-in deterministic?
  for m in $standins; do
    run $m default cal-$m-default-rerun
  done
  ;;
C)
  for m in $models; do
    for cfg in k2 minimal nosyn k6; do
      run $m $cfg cal-$m-$cfg-p3 --perturb 3 --cache $CACHE
    done
  done
  ;;
*)
  echo "usage: $0 A|B|C [core] [qwen3-4b] [smollm3-3b]" >&2
  exit 2
  ;;
esac
echo "$(date +%H:%M:%S) phase $phase finished" | tee -a $OUT/driver.log
