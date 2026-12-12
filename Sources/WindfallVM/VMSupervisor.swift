import Foundation

/// Keeps a clone from outliving the grader that made it.
///
/// `tart run` is not started directly but through a small perl program,
/// which starts `tart run` as its child and watches its own parent, the
/// grader. Foundation starts every child in a process group of its own, so
/// neither a signal to the grader's group nor the grader's death reaches
/// `tart run`: after a SIGKILL or a crash the VM would run on, holding a
/// licence slot and its memory, until a later run's sweep found it.
///
/// When the grader is gone, the kernel hands the program to launchd and its
/// parent pid changes; it checks twice a second, then stops `tart run` and
/// runs `tart stop` and `tart delete` for its own clone, and removes the
/// boot log. A SIGTERM, which ``BackgroundProcess/stop(grace:)`` sends,
/// only passes on to `tart run`: the grader deletes the clone itself then.
/// When `tart run` ends, because the VM was stopped, the program ends with it.
public enum VMSupervisor {
    /// The program, for `perl -e`. Its arguments: the grader's pid, tart,
    /// the clone's name, the boot log (may be empty), then `tart run`'s arguments.
    public static let script = #"""
    use strict;
    use warnings;
    use POSIX ();
    my ($parent, $tart, $name, $log, @run) = @ARGV;
    my $child = fork();
    die "windfall-vm-supervisor: fork: $!\n" unless defined $child;
    if ($child == 0) { exec { $tart } $tart, @run or exit 127; }
    $SIG{INT} = 'IGNORE';
    $SIG{HUP} = 'IGNORE';
    $SIG{QUIT} = 'IGNORE';
    $SIG{TERM} = sub { kill 'TERM', $child; };
    while (1) {
        my $done = waitpid($child, POSIX::WNOHANG());
        exit(($? & 127) ? 128 + ($? & 127) : ($? >> 8)) if $done == $child;
        exit 0 if $done == -1;
        if (getppid() != $parent) {
            kill 'TERM', $child;
            system { $tart } $tart, 'stop', $name, '--timeout', '2';
            system { $tart } $tart, 'delete', $name;
            kill 'KILL', $child;
            waitpid($child, 0);
            unlink $log if length $log;
            exit 0;
        }
        select(undef, undef, undef, 0.5);
    }
    """#

    /// The perl executable.
    public static let perl = "/usr/bin/perl"

    /// The arguments for ``perl``: the program, then what it reads.
    public static func arguments(parent: Int32, tart: String, name: String, log: String, run: [String]) -> [String] {
        ["-e", script, String(parent), tart, name, log] + run
    }
}
