/// The named lists the profile allows: mach services and sysctl names.
///
/// Both start from Codex's seatbelt base policy
/// (codex-rs/sandboxing/src/seatbelt_base_policy.sbpl) and keep only what
/// `zsh -f` and the common BSD tools were seen to need on macOS 27.2.1, found
/// by running them under `(deny default)` and reading the sandbox denials in
/// the system log.
/// Codex (github.com/openai/codex) is Apache-2.0 and its policy derives from Chromium's (BSD-3-Clause); see THIRD_PARTY_NOTICES.md.
public enum SandboxAllowlists {
    /// A mach service the profile lets the command look up, and why.
    public struct MachService: Sendable, Equatable {
        public var name: String
        public var reason: String
    }

    /// The only mach service the command can reach.
    ///
    /// Codex also allows `com.apple.PowerManagement.control` (power assertions,
    /// for `caffeinate`); windfall does not need it. Left out on purpose, each
    /// a way out of the sandbox or into other processes:
    /// - `com.apple.cfprefsd.daemon` and `.agent`: `defaults write` would write
    ///   preferences through a daemon instead of the file system;
    /// - `com.apple.system.notification_center` (notifyd): posting notifications
    ///   reaches other processes; tools only miss time zone change notices;
    /// - `com.apple.logd` and `com.apple.diagnosticd`: logging, so a command
    ///   cannot flood the system log;
    /// - `com.apple.coreservices.launchservicesd`, `com.apple.lsd.*`: `open`
    ///   would start apps outside the sandbox;
    /// - `com.apple.pasteboard.1`: the clipboard (`pbcopy`, `pbpaste`);
    /// - `com.apple.SecurityServer`, `com.apple.trustd`: the keychain;
    /// - `com.apple.SystemConfiguration.configd`, `com.apple.dnssd.service`:
    ///   network settings and DNS (the network is closed anyway);
    /// - `com.apple.sysmond`: the process list behind `pkill` and `top`;
    /// - `com.apple.bsd.dirhelper`: the per-user temporary folder (TMPDIR is set);
    /// - `com.apple.system.opendirectoryd.membership`: group membership; `id`
    ///   and `ls -l` work without it.
    public static let machServices: [MachService] = [
        MachService(name: "com.apple.system.opendirectoryd.libinfo",
                    reason: "user and group names: ls -l owners, id, whoami, git's default identity"),
    ]

    /// Sysctl names the command may read: hardware and OS facts that libc,
    /// zsh, git and the BSD tools query at start, plus the format nodes the
    /// `sysctl` tool needs to print them.
    ///
    /// Not allowed, unlike a plain `(allow sysctl-read)`: `kern.procargs2` and
    /// `kern.proc.*`, which would show the arguments and environment of every
    /// process of the user, and `kern.bootargs`. Codex's `kern.proc.pid.`,
    /// `kern.proc.pgrp.` and `net.routetable.` are left out for the same reason.
    public static let sysctlNames: [String] = [
        "hw.activecpu", "hw.busfrequency_compat", "hw.byteorder", "hw.cacheconfig", "hw.cachelinesize",
        "hw.cachelinesize_compat", "hw.cpufamily", "hw.cpufrequency", "hw.cpufrequency_compat", "hw.cputype",
        "hw.l1dcachesize_compat", "hw.l1icachesize_compat", "hw.l2cachesize_compat", "hw.l3cachesize_compat",
        "hw.logicalcpu", "hw.logicalcpu_max", "hw.machine", "hw.memsize", "hw.model", "hw.ncpu", "hw.nperflevels",
        "hw.packages", "hw.pagesize", "hw.pagesize_compat", "hw.physicalcpu", "hw.physicalcpu_max",
        "hw.tbfrequency_compat", "hw.vectorunit",
        "kern.argmax", "kern.hostname", "kern.iossupportversion", "kern.maxfilesperproc", "kern.maxproc",
        "kern.osproductversion", "kern.osrelease", "kern.ostype", "kern.osvariant_status", "kern.osversion",
        "kern.secure_kernel", "kern.sysv.semmns", "kern.usrstack64", "kern.version",
        "machdep.cpu.brand_string", "security.mac.lockdown_mode_state", "sysctl.proc_cputype", "vm.loadavg",
    ]

    /// Sysctl name prefixes the command may read. The `sysctl.` nodes map names
    /// to numbers and back, which the `sysctl` tool needs to print an allowed name.
    public static let sysctlPrefixes: [String] = [
        "hw.optional.", "hw.perflevel", "sysctl.name.", "sysctl.name2oid", "sysctl.oidfmt.",
    ]

    /// Executables the command may not start even though they sit in an allowed
    /// folder. `launchctl` talks to launchd over the bootstrap port, which no
    /// mach-lookup rule covers: under `(deny default)` alone, `launchctl print
    /// gui/<uid>` still succeeds.
    ///
    /// Denying the binary does not close the port: any native code reaches
    /// launchd the same way, for example python3 (exec-allowed through the
    /// developer tools) calling `launch_msg` through ctypes. launchd answers
    /// for itself. It refuses the writes from inside the sandbox (submitting,
    /// stopping and removing a job, setting the user environment), and it
    /// refuses the reads (`GetJobs`, which would list every job of the user
    /// with its arguments, and the route `launchctl print` takes) once the
    /// profile denies process information about other processes, because it
    /// asks whether the caller's sandbox may see them. The `launchd-messages`
    /// probe checks both after every macOS update. Closing the port itself
    /// would take a bootstrap port of our own for the command, with a broker
    /// that forwards only the libinfo lookup.
    public static let deniedExecutables: [String] = ["/bin/launchctl"]
}
