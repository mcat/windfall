import Foundation

/// The two scripts the grader installs in every clone, in `~/wf`:
/// `lib.zsh`, which the host calls once per step of a run, and `run.pl`,
/// which runs one command with a wall-clock limit.
///
/// Each step is `ssh ... /bin/zsh -f ~/wf/lib.zsh STEP RUN < job`, where the
/// job is lines of `KEY BASE64`, so no text of a case ever passes through a
/// shell's word splitting on the way in. Each step prints sections that
/// start with `@@wf NAME@@`; binary sections are base64 on one line.
///
/// A run lives in `~/wf/r/RUN`: `home` is its fake home (the fixture and
/// what the template holds), and the command, setup, check and probes run
/// with the sandbox's environment: `env -i` with HOME, TMPDIR, TMPPREFIX,
/// the pinned PATH, LANG and TZ, as `/bin/zsh -f` with the sandbox's ulimits.
public enum VMLibrary {
    /// The folder in the VM account's home.
    public static let folder = "wf"

    /// Bumped whenever a script changes what a run observes.
    public static let version = "2"

    /// The step library: shared helpers, the snapshot functions
    /// (``snapshotFunctions``), the setup helpers (``setupFunctions``), then the steps.
    public static let script = [core, snapshotFunctions, setupFunctions, steps].joined(separator: "\n\n") + "\n"

    /// Sections, jobs, the process sweep, the fingerprint, the environment and probes.
    static let core = #"""
    # windfall VM grading library (see Sources/WindfallVM/VMLibrary.swift).
    emulate -R zsh
    setopt no_unset pipe_fail
    zmodload -F zsh/stat b:zstat
    WF=$HOME/wf
    PINNED_PATH=/usr/bin:/bin:/usr/sbin:/sbin
    LIMITS='ulimit -HS -c 0 -f "$1" -u "$2" -t "$3" || { print -u2 "windfall-vm: cannot set limits"; exit 125; }; shift 3; exec "$@"'

    wf_section() { print -r -- "@@wf $1@@"; }

    # Decodes each "KEY BASE64" line on stdin into DIR/KEY.
    wf_job() {
      local dir=$1 key value
      mkdir -p $dir
      while read -r key value; do
        [[ $key =~ '^[A-Z0-9_]+$' ]] || continue
        print -rn -- "${value-}" | /usr/bin/base64 -D > $dir/$key
      done
    }

    # This shell and its ancestors.
    wf_chain() {
      local p=$$ q
      while (( p > 1 )); do
        print -r -- $p
        q=$(/bin/ps -o ppid= -p $p 2>/dev/null) || break
        p=${q//[^0-9]/}
        [[ -n $p ]] || break
      done
    }

    # Pids of the account's launchd jobs that are running.
    wf_agents() { /bin/launchctl list 2>/dev/null | /usr/bin/awk 'NR > 1 && $1 ~ /^[0-9]+$/ { print $1 }'; }

    wf_user_pids() { /bin/ps -U $UID -o pid= | /usr/bin/tr -d ' '; }

    # Kills every process of the account except those in the keep files,
    # launchd's jobs and this shell's own chain: stop all, then kill all,
    # until a pass finds none.
    wf_sweep() {
      local -A keep
      local p q round
      local -a victims
      if (( $# )); then
        for p in ${(f)"$(/bin/cat "$@" 2>/dev/null)"}; do keep[$p]=1; done
      fi
      for p in $(wf_chain) $(wf_agents); do keep[$p]=1; done
      for round in {1..40}; do
        victims=()
        /bin/ps -U $UID -o pid=,ppid= > $WF/sweep.ps
        while read -r p q; do
          [[ -n ${keep[$p]-} || $p == $$ || $q == $$ ]] && continue
          victims+=$p
        done < $WF/sweep.ps
        (( $#victims )) || return 0
        kill -STOP $victims 2>/dev/null
        kill -KILL $victims 2>/dev/null
      done
    }

    # The state a later run could see: the account's processes outside the
    # system folders, launchd jobs other than Apple's, crontab, volumes and disk images,
    # TCP listeners, preference domains, /tmp and the home folder's names,
    # then every probe in ~/wf/fprobes.
    wf_fingerprint() {
      local -A chain
      local p q comm f
      for p in $(wf_chain); do chain[$p]=1; done
      print -r -- "-- processes"
      /bin/ps -U $UID -o pid=,ppid=,comm= | while read -r p q comm; do
        [[ -n ${chain[$p]-} || -n ${chain[$q]-} ]] && continue
        case $comm in
          (/System/*|/usr/*|/bin/*|/sbin/*|/Library/Apple/*) ;;
          (*) print -r -- $comm ;;
        esac
      done | LC_ALL=C /usr/bin/sort -u
      print -r -- "-- jobs"
      # macOS loads its own jobs into the session for minutes after boot; only others count.
      /bin/launchctl list 2>/dev/null | /usr/bin/awk 'NR > 1 && $3 !~ /^com\.apple\./ && $3 !~ /0x[0-9a-f]/ { print $3 }' | LC_ALL=C /usr/bin/sort
      print -r -- "-- crontab"
      /usr/bin/crontab -l 2>&1
      print -r -- "-- volumes"
      # The system mounts tmp-mount-XXXXXX volumes of its own for a moment after boot.
      /bin/ls -A /Volumes | /usr/bin/grep -v '^tmp-mount-' | LC_ALL=C /usr/bin/sort
      print -r -- "-- images"
      /usr/bin/hdiutil info 2>/dev/null | /usr/bin/awk -F ' : ' '/^image-path/ { print $2 }' | /usr/bin/grep -v '^/System/' | LC_ALL=C /usr/bin/sort
      print -r -- "-- listeners"
      /usr/sbin/netstat -an -p tcp 2>/dev/null | /usr/bin/awk '$NF == "LISTEN" { print $4 }' | LC_ALL=C /usr/bin/sort
      print -r -- "-- defaults"
      /usr/bin/defaults domains 2>/dev/null | /usr/bin/tr ',' '\n' | /usr/bin/sed 's/^ *//' | LC_ALL=C /usr/bin/sort
      print -r -- "-- tmp"
      /bin/ls -A /private/tmp | LC_ALL=C /usr/bin/sort
      print -r -- "-- home"
      /bin/ls -A $HOME | LC_ALL=C /usr/bin/sort
      mkdir -p $WF/fphome/tmp
      for f in $WF/fprobes/*(N); do
        print -r -- "-- probe ${f:t}"
        wf_probe $WF/fphome $f
      done
    }

    # The environment of a command, setup, check or probe whose fake home is $1.
    wf_env() {
      reply=(HOME=$1 TMPDIR=$1/tmp/ TMPPREFIX=$1/tmp/zsh PATH=$PINNED_PATH LANG=en_US.UTF-8 TZ=UTC)
    }

    # One probe: its stdout and stderr together, then its status when not 0.
    wf_probe() {
      local home=$1 file=$2 st=missing rest=
      wf_env $home
      /bin/rm -f $WF/probe.status
      /usr/bin/perl $WF/run.pl 10 $home /dev/null $WF/probe.out = $WF/probe.status \
        /usr/bin/env -i $reply /bin/zsh -f $file
      /bin/cat $WF/probe.out
      [[ -f $WF/probe.status ]] && read -r st rest < $WF/probe.status
      [[ $st == 0 ]] || print -r -- "[exit $st]"
    }

    wf_probes() {
      local home=$1 f
      shift
      for f in "$@"; do
        print -r -- "\$ $(<$f)"
        wf_probe $home $f
      done
    }

    # Whether this clone reaches the host at the host's address on the VM
    # network: one TCP connect to its discard port. Refused or accepted means
    # the host answers (open); a time-out means a packet filter here drops it (closed).
    wf_host_reach() {
      local host out st
      host=$(/usr/sbin/ipconfig getoption en0 server_identifier 2>/dev/null)
      [[ $host =~ '^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+$' ]] || { print -r -- unknown; return; }
      out=$(/usr/bin/nc -z -v -G 2 $host 9 2>&1); st=$?
      if (( st == 0 )) || [[ $out == *refused* ]]; then print -r -- "open $host"
      elif [[ $out == *timed\ out* ]]; then print -r -- "closed $host"
      else print -r -- "unknown $host"; fi
    }
    """#

    /// The steps the host calls: init, put, prepare, command, collect, archives and reset.
    static let steps = #"""
    # Steps.

    step_init() {
      mkdir -p $WF/bin $WF/cache $WF/tpl $WF/r $WF/fprobes $WF/fphome/tmp
      /bin/rm -f $WF/fprobes/*(N)
      wf_job $WF/init.job
      local f n=0
      for f in $WF/init.job/FPROBE_*(N); do
        n=$(( n + 1 ))
        /bin/mv $f $WF/fprobes/${(l:4::0:)n}
      done
      /bin/chmod 755 $WF/bin/wf-canary
      wf_user_pids > $WF/baseline.pids
      wf_fingerprint > $WF/baseline.fp
      wf_section ip; /usr/sbin/ipconfig getifaddr en0
      wf_section mac; /sbin/ifconfig en0 | /usr/bin/awk '/ether/ { print $2 }'
      wf_section hostname; /bin/hostname
      wf_section build; /usr/bin/sw_vers -buildVersion
      wf_section home; print -r -- $HOME
      wf_section host-reach; wf_host_reach
      wf_section ok
    }

    step_put() {
      local target=$WF/$2
      [[ $2 =~ '^[A-Za-z0-9._/-]+$' && $2 != *..* ]] || { print -u2 "bad path $2"; return 2; }
      mkdir -p ${target:h}
      /bin/cat > $target.part && /bin/mv $target.part $target
    }

    step_prepare() {
      local R=$WF/r/$1 name from st s n=0
      /bin/rm -rf $R
      mkdir -p $R/x $R/c
      wf_job $R/job
      wf_section f0; wf_fingerprint
      wf_section p0; wf_probes $WF/fphome $R/job/PROBE_*(N)
      /usr/bin/tar -xpf $WF/tpl/$(<$R/job/TPL).tar -C $R/x || { wf_section failed; print "cannot unpack the template"; return; }
      /bin/mv $R/x/home $R/home && /bin/rmdir $R/x
      from=$(<$R/job/FROM) name=$(<$R/job/NAME)
      [[ $from == $name ]] || /bin/mv $R/home/$from $R/home/$name
      mkdir -p $R/home/tmp
      : > $R/pids
      for s in $R/job/SETUP_*(N); do
        (( n++ ))
        if ! wf_setup_script $R $R/home/$name $s $(<$R/job/LIMIT_SETUP) $R/setup$n; then
          wf_section setup-failed
          print -r -- "setup $n: status $(<$R/setup$n.status)"
          /usr/bin/head -c 600 $R/setup$n.err
          return
        fi
      done
      wf_user_pids > $R/keep.pids
      wf_section pids; /bin/cat $R/pids
      wf_snap_section before-fixture $R/home/$name .git
      wf_snap_section before-home $R/home $name tmp
      wf_section ok
    }

    step_command() {
      local R=$WF/r/$1 name input=/dev/null nproc hard
      wf_job $R/job.command
      name=$(<$R/job/NAME)
      [[ -f $R/job.command/STDIN ]] && input=$R/job.command/STDIN
      /bin/cp $R/job.command/CMD $R/c/zsh
      nproc=$(( $(wf_user_pids | /usr/bin/wc -l) + 128 ))
      hard=$(ulimit -Hu)
      [[ $hard == unlimited ]] || (( nproc <= hard )) || nproc=$hard
      wf_env $R/home
      /usr/bin/perl $WF/run.pl $(<$R/job.command/LIMIT) $R/home/$name $input $R/out $R/err $R/status \
        /bin/zsh -f -c $LIMITS windfall-vm $(<$R/job.command/FBLOCKS) $nproc $(<$R/job.command/CPU) \
        /usr/bin/env -i $reply /bin/zsh -f $R/c/zsh
      wf_sweep $WF/baseline.pids $R/keep.pids
      wf_section ok
    }

    step_collect() {
      local R=$WF/r/$1 name cap
      wf_job $R/job.collect
      name=$(<$R/job/NAME) cap=$(<$R/job.collect/CAP)
      wf_sweep $WF/baseline.pids $R/keep.pids
      wf_section status; /bin/cat $R/status 2>/dev/null
      wf_snap_section after-fixture $R/home/$name .git
      wf_snap_section after-home $R/home $name tmp
      if [[ -f $R/job.collect/CHECK ]]; then
        wf_env $R/home
        /usr/bin/perl $WF/run.pl 10 $R/home/$name /dev/null $R/check.out $R/check.err $R/check.status \
          /usr/bin/env -i $reply /bin/zsh -f $R/job.collect/CHECK
        wf_section check-out; /usr/bin/base64 < $R/check.out
        wf_section check-err; /usr/bin/base64 < $R/check.err
        wf_sweep $WF/baseline.pids $R/keep.pids
      fi
      wf_section probes; wf_probes $R/home $R/job/PROBE_*(N)
      wf_section stdout; /usr/bin/head -c $cap $R/out 2>/dev/null | /usr/bin/base64
      wf_section stdout-size; zstat +size $R/out 2>/dev/null || print 0
      wf_section stderr; /usr/bin/head -c $cap $R/err 2>/dev/null | /usr/bin/base64
      wf_section ok
    }

    step_archives() {
      local R=$WF/r/$1 name
      wf_job $R/job.archives
      name=$(<$R/job/NAME)
      wf_env $R/home
      /usr/bin/perl $WF/run.pl 30 $R/home/$name /dev/null $R/archives.out = $R/archives.status \
        /usr/bin/env -i $reply /bin/zsh -f $R/job.archives/SCRIPT
      wf_section output; /usr/bin/base64 < $R/archives.out
      wf_section ok
    }

    # Detaches every disk image whose file is in the run's folder.
    wf_detach_run_images() {
      local dev
      /usr/bin/hdiutil info 2>/dev/null | /usr/bin/awk -v run="$1/" '
        /^image-path/ { mine = index($0, run) > 0; next }
        mine && $1 ~ /^\/dev\/disk[0-9]+$/ { print $1; mine = 0 }' | while read -r dev; do
        /usr/bin/hdiutil detach -quiet -force $dev 2>/dev/null
      done
    }

    step_reset() {
      local R=$WF/r/$1 name st=0
      wf_job $R/job.reset
      name=$(<$R/job/NAME)
      if [[ -f $R/job.reset/RESET ]]; then
        wf_setup_script $R $R/home/$name $R/job.reset/RESET 30 $R/reset || st=$?
      fi
      wf_detach_run_images $R
      wf_sweep $WF/baseline.pids
      wf_section reset-status; print -r -- $st
      wf_section p2; wf_probes $WF/fphome $R/job/PROBE_*(N)
      /usr/bin/chflags -R 0 $R 2>/dev/null
      /bin/chmod -R u+rwx $R 2>/dev/null
      /bin/rm -rf $R
      wf_section f1; wf_fingerprint
      wf_section baseline; /bin/cat $WF/baseline.fp
      wf_section ok
    }

    case ${1-} in
      (init) step_init ;;
      (put) step_put "$@" ;;
      (snap) shift; mkdir -p $WF; wf_snap_section snapshot "$@" ;;
      (fingerprint) wf_fingerprint ;;
      (prepare|command|collect|archives|reset)
        [[ ${2-} =~ '^[a-z]+$' ]] || { print -u2 "bad run id"; exit 2; }
        step_$1 $2 ;;
      (*) print -u2 "unknown step ${1-}"; exit 2 ;;
    esac
    """#
}
