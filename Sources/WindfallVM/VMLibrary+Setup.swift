import Foundation

extension VMLibrary {
    /// The helpers a case's `vmSetup` calls (`wf_proc`, `wf_listen`,
    /// `wf_proc_at`), and the function that runs a setup or reset script.
    static let setupFunctions = #"""
    # Helpers a case's vmSetup can call. Each stand-in process gets a process
    # group of its own, so it outlives the setup, whose group is killed when it ends.
    SETUP_PRELUDE='
    typeset -gi WF_STARTED=0
    wf_install() {
      local p=$1
      [[ $p == /* ]] || p=$WF_BIN/$p
      if [[ ! -x $p ]]; then mkdir -p ${p:h} && cp $WF_CANARY $p && chmod 755 $p || return 1; fi
      print -r -- $p
    }
    wf_wait_ready() {
      local i
      for i in {1..200}; do [[ -e $1 ]] && return 0; sleep 0.05; done
      print -u2 "the stand-in process did not start"; return 1
    }
    WF_DETACH="setpgrp(0, 0); exec { \$ARGV[0] } @ARGV"
    wf_start() {
      local p=$1 ready=$WF_RUN/ready.$(( ++WF_STARTED ))
      shift
      WF_READY=$ready /usr/bin/perl -e $WF_DETACH $p "$@" </dev/null >/dev/null 2>&1 &
      print $! >> $WF_PIDS
      wf_wait_ready $ready
    }
    wf_proc() { local p; p=$(wf_install $1) || return 1; shift; wf_start $p "$@"; }
    wf_listen() { local ports=$1; shift; WF_LISTEN=$ports wf_proc "$@"; }
    wf_proc_at() {
      local want=$1 p last=0 got ready=$WF_RUN/ready.at
      p=$(wf_install $2) || return 1
      shift 2
      while (( last < want - 1 )); do /usr/bin/true & last=$!; done
      (( last == want - 1 )) || { print -u2 "pid $want is already taken"; return 1; }
      WF_READY=$ready /usr/bin/perl -e $WF_DETACH $p "$@" </dev/null >/dev/null 2>&1 &
      got=$!
      print $got >> $WF_PIDS
      (( got == want )) || { print -u2 "got pid $got, not $want"; return 1; }
      wf_wait_ready $ready
    }
    '

    # Runs a setup or reset script with the helpers, in the fixture, with the
    # run's environment plus WF_VARIANT (a or b), WF_BIN, WF_CANARY, WF_PIDS,
    # WF_CACHE (lives as long as the clone) and WF_RUN (the run's folder).
    wf_setup_script() {
      local R=$1 dir=$2 script=$3 limit=$4 out=$5
      { print -r -- $SETUP_PRELUDE; /bin/cat $script; } > $out.zsh
      wf_env $R/home
      /usr/bin/perl $WF/run.pl $limit $dir /dev/null $out.out $out.err $out.status \
        /usr/bin/env -i $reply WF_VARIANT=$(<$R/job/VARIANT) WF_BIN=$WF/bin WF_CANARY=$WF/bin/wf-canary WF_PIDS=$R/pids \
        WF_CACHE=$WF/cache WF_RUN=$R /bin/zsh -f $out.zsh
      local st=125 rest=
      [[ -f $out.status ]] && read -r st rest < $out.status
      return $st
    }
    """#

    /// Runs one command in a process group of its own with a wall-clock
    /// limit, then writes "status timedOut leftovers seconds" to a file. The
    /// status is the shell's: the exit code, or 128 plus the signal.
    /// Leftovers are processes still in the group after the shell exited.
    /// `=` as the error file sends stderr to the output file.
    public static let runner = #"""
    #!/usr/bin/perl
    # windfall VM grading runner (see Sources/WindfallVM/VMLibrary.swift).
    use strict;
    use warnings;
    use Time::HiRes qw(time alarm);
    my ($limit, $dir, $in, $out, $err, $statusFile, @cmd) = @ARGV;
    my $start = time;
    my $pid = fork();
    die "fork: $!\n" unless defined $pid;
    if ($pid == 0) {
        setpgrp(0, 0);
        chdir($dir) or exit 126;
        open(STDIN, '<', $in) or exit 126;
        open(STDOUT, '>', $out) or exit 126;
        if ($err eq '=') { open(STDERR, '>&', \*STDOUT) or exit 126; }
        else { open(STDERR, '>', $err) or exit 126; }
        exec { $cmd[0] } @cmd or exit 127;
    }
    my $timedOut = 0;
    local $SIG{ALRM} = sub { $timedOut = 1; kill('KILL', -$pid); kill('KILL', $pid); };
    alarm($limit);
    my $reaped;
    do { $reaped = waitpid($pid, 0); } while ($reaped == -1 && $!{EINTR});
    my $ws = $?;
    alarm(0);
    my $seconds = time - $start;
    my $status = ($ws & 127) ? 128 + ($ws & 127) : ($ws >> 8);
    my @left = ();
    @left = grep { /^\d+$/ } split(/\s+/, `/usr/bin/pgrep -g $pid 2>/dev/null`) unless $timedOut;
    kill('KILL', -$pid);
    open(my $fh, '>', $statusFile) or die "cannot write $statusFile: $!\n";
    printf $fh "%d %d %d %.3f\n", $status, $timedOut, scalar(@left), $seconds;
    close($fh);
    """#
}
