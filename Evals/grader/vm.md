# The VM tier

The sandbox cannot judge 43 of the 96 dev cases (`execute: false`): Seatbelt blocks setuid `ps` and `top`, `lsof` of real listeners, `defaults write`, `killall`, `crontab`, disk images and everything that needs another process. The VM tier judges 13 of them in a throwaway clone of a macOS VM instead, with the same comparison as the sandbox, so a VM verdict means what a sandbox verdict means. The other 30 stay `execute: false`, each with a one-line reason.

```sh
windfall eval --grader exec --vm                      # the VM judges its 13 cases, the sandbox the other 53
windfall eval --regrade RUNFILE --grader exec --vm    # the same for stored commands
windfall eval --grader-check --vm                     # the self-checks, VM cases included
```

Without `--vm`, a VM case is skipped with category `vm-only` and keeps its regex verdict, exactly as when it was `execute: false`. The code is in `Sources/WindfallVM` (clones, SSH, the scripts that run in the VM) and `Sources/WindfallCLI/Eval/Grader/VMObserver.swift` (a VM run as an observation). The exec grader is at version 8. Version 7 stopped reading a sed script such as `/^#/d` as a path outside the fixture, which no VM case uses. Version 8 fails a command that holds a NUL without running it, in either tier, as windfall's runner refuses to run it.

## The base VM

The owner made the base VM with Tart: `windfall-base`, macOS 27.2.1 (26B131, the host's build), the account `windfall` (uid 501, zsh, an administrator without password-less sudo), Remote Login on, and a key of its own. `~/.windfall/vm/config.json` names the base, the account, the key, a known_hosts file with the base's host key and the alias it is pinned under. Every clone has the base's host key, so SSH checks it strictly. The grader reads the config with `VMConfig.load()`; a missing file says to set up the base VM first.

The base is never started, changed or deleted. The grader only reads it, with `tart clone windfall-base <name>`, and Tart's automatic pruning is turned off for that call (`TART_NO_AUTO_PRUNE=1`), so a clone never removes anything else from Tart's storage. Rebuild the base when the host's macOS build changes; the cache key holds the base's config and disk, so a new base never reuses old results.

## Clones

A clone is named `wf-grade-<pid>-<six letters>`, with the pid of the windfall process that made it. Its life is `tart clone`, `tart run --no-graphics --no-audio --no-clipboard --net-host` in the background, `tart ip --wait`, SSH until it answers, then `tart stop --timeout 2` and `tart delete`. On this Mac a clone is ready for its first run about 16 s after `tart clone`: 11 s to boot and get an address, then SSH, the scripts and the first fingerprint.

Cleanup never depends on the run going well:

- `VMClone.start` deletes the clone before it rethrows, whatever step failed (`VMLifecycleTests.aCloneThatGetsNoAddressIsStoppedAndDeleted` checks this with a stand-in for tart).
- Every clone is in a registry from `tart clone` until it is deleted. `windfall eval`, `--regrade` and `--grader-check` delete every registered clone when they end, and from their signal trap (SIGINT, SIGTERM, SIGHUP and SIGQUIT), so Ctrl-C and `Ctrl-\` leave none.
- `tart run` does not run as a child of windfall but under a small perl program, `VMSupervisor`, that watches the windfall process that started it. Foundation starts every child in a process group of its own, so when windfall dies without deleting its clones (SIGKILL, a crash), nothing else would reach `tart run`. The supervisor sees its parent change within half a second, ends `tart run`, runs `tart stop` and `tart delete` for its own clone and removes the boot log. A SIGTERM from windfall only ends `tart run`, since windfall deletes the clone itself then (`VMLifecycleTests.aKilledGraderStillHasItsCloneStoppedAndDeleted` and `aTermPassesToTartRunAndLeavesTheCloneToTheGrader`).
- The first VM run of a process also sweeps leftovers, which only a killed supervisor can leave now: clones whose name is exactly `wf-grade-<pid>-<six lowercase letters>` and whose pid is gone. A clone of another windfall process that still runs is left alone, and so is any clone whose name has another form, the prefix or not: a reviewer's `wf-grade-review-...` clone survives every grader run. Template tarballs and `tart run` logs a killed run left in the temporary folder go once they are 6 hours old.
- Nothing stops or deletes a VM whose name is not of that form, and a config whose base has the prefix is refused.

At most two clones exist at a time, the two macOS VMs the licence allows; the base counts only while it runs, and it never does. Before booting a clone the pool counts the VMs that would then run: those Tart lists as running, of any process, together with its own clones, which `tart list` may not show yet while they boot. It boots one only while that makes fewer than two, so two runs of the pool that ask at the same moment cannot start a third VM (`VMLifecycleTests.twoStartsAtOnceNeverRunAThirdVM`, with a stand-in for tart that always reports one VM of another process). While the licence is short it first deletes an idle clone of its own, then waits for Tart's list to change, for 10 minutes at most. Two windfall processes that boot at the same moment can still each see one free slot; macOS then refuses one of the VMs, and that run is retried once on a new clone.

## The network

`--net-host` puts the clone on Virtualization.framework's host-only network. Probes run in a clone with it:

| Probe | Result |
|---|---|
| `curl https://example.com` | fails: the name does not resolve, the VM has no DNS server |
| `curl http://1.1.1.1/` | fails: connection timed out |
| `curl -6` to a public IPv6 address | fails: cannot connect |
| `ping -c 1 1.1.1.1`, `nc -z 1.1.1.1 443`, `dig example.com` | fail |
| the host's LAN gateway and the host's own LAN address | unreachable |
| a listener in the VM on port 3000, from the VM | works |
| SSH from the host to the VM | works |
| a listener on the host on all interfaces, from the VM at the host's bridge address | **reachable** |
| a listener on the host's 127.0.0.1 only, asked for at the bridge address | not reachable |

The bold row is the limit, and it covers every host service, not one. The host's address on that network is the network's DHCP server, `192.168.128.1` or another `192.168.x.1` (clones booted on the same day got 192.168.128, 192.168.130 and 192.168.131), which a clone can read with `ipconfig getoption en0 server_identifier`, and every host service that listens on all interfaces answers there, for example a local model server, a database or file sharing. On 2026-11-23 a clone opened a TCP connection to every such service on the Mac that holds the base, and read data from the ones that ask for no login. The internet stays out of reach: a connect to 1.1.1.1 times out.

Two ways to close it do not work without the owner. Softnet (`--net-softnet` with `--net-softnet-block` and `--net-softnet-allow "in proto tcp @host port 22"`) would keep the VM away from the host's services, but `tart run` stopped with "root privileges are required to run and passwordless sudo was not available", and the grader has no root. A Seatbelt profile around the command in the VM that denies only outgoing connections cannot be used either: macOS refuses to start a setuid program under any profile, even one that allows everything else (`sandbox-exec: execvp() of '/bin/ps' failed: Operation not permitted`, and the same for `crontab`), and the VM cases need both.

What the grader does instead:

- **The screen.** `VMReachScreen` does not run a command that names a network address other than loopback: an IPv4 address, also inside a URL (`curl http://192.168.128.1:8000/status`), an IPv6 address such as `fe80::1%en0`, or a `.local` host, which multicast DNS resolves without a DNS server. Such a command keeps its regex verdict (`vm-unsupported`). `127.x.x.x`, `0.0.0.0`, `::1` and `localhost` name the clone itself and run. No reference, near miss or also-correct command of the 13 cases names an address.
- **The check.** The `init` step of every clone reads the host's address and makes one TCP connect from the clone to its discard port. Refused at once, or accepted, means the host answers; a time-out means something in the clone drops the packets. The answer is in the run file (`grading.vm.hostReach`) and on the VM tier's report line ("the clones reach the host's services (at 192.168.130.1)"), and windfall warns once per run while the host answers.
- **The switch.** With `"requireHostIsolation": true` in `config.json`, a clone that reaches the host is deleted and its run fails, so once the base has the filter below, a base without it cannot be used by mistake.

The screen stops a command that names the host, not one that looks the address up first (`nc -z $(ipconfig getoption en0 server_identifier) 5432`). No saved model answer to the 13 requests does that, but only a packet filter in the VM closes the host for every command.

### Closing the host

This needs the owner, once, because it needs the VM account's sudo password, which the grader never uses. It has not been tried yet. Boot the base with its window (`tart run windfall-base`), then in its Terminal:

```sh
sudo tee /etc/pf.anchors/windfall >/dev/null <<'EOF'
# Graded commands may answer SSH from the host but may not open connections to the host-only networks.
pass in quick proto tcp from any to any port 22 keep state
pass out quick proto udp from any port 68 to any port 67 keep state
block drop out quick inet from any to 192.168.128.0/17
EOF
printf '%s\n' 'anchor "windfall"' 'load anchor "windfall" from "/etc/pf.anchors/windfall"' | sudo tee -a /etc/pf.conf >/dev/null
sudo tee /Library/LaunchDaemons/dev.windfall.pf.plist >/dev/null <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>dev.windfall.pf</string>
  <key>ProgramArguments</key><array><string>/sbin/pfctl</string><string>-E</string><string>-f</string><string>/etc/pf.conf</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
EOF
sudo pfctl -E -f /etc/pf.conf
```

The SSH replies pass because they belong to the state the incoming connection made, which pf reads before its rules; the second rule keeps DHCP renewals working. Shut the base down. The base's disk is part of the cache key, so every VM reference runs again. Then run `windfall eval --grader-check --vm`: its report line should read "the clones cannot reach the host (at 192.168.x.1)", the self-checks should pass as before, and `VMLiveTests` should pass. Then set `"requireHostIsolation": true` in `config.json`. The account cannot undo the filter: `pfctl` needs root.

## A run

Each command runs in five steps over SSH (`VMSession`), each `ssh ... /bin/zsh -f wf/lib.zsh STEP RUN < job`. The job is lines of `KEY BASE64`, so no text of a case passes through a shell on the way in. The scripts are `VMLibrary.script` and the runner `VMLibrary.runner`, put in `~/wf` of each clone with the canary when it starts.

1. **Prepare.** The case's fixture template is built on the host exactly as for the sandbox (`GradingFixtures`, with the case's `setup` run in the sandbox and the decoys of `~/old-project`) and copied to the clone once as a tarball. Each run unpacks a fresh copy as its fake home, `~/wf/r/<run>/home`, with the fixture folder named as the model saw it. It records the clone's fingerprint and the case's probes, runs `vmSetup` (and on variant b `variantB.vmSetup`), each of which must exit 0 within 60 s, then snapshots the fixture and the fake home.
2. **Command.** The command runs as the sandbox runs it: `env -i` with HOME, TMPDIR, TMPPREFIX, the pinned PATH (`/usr/bin:/bin:/usr/sbin:/sbin`), `LANG=en_US.UTF-8` and `TZ=UTC`, under `ulimit -c 0 -f 16 MiB -u (count + 128) -t 30`, stdin from `/dev/null` or the case's `stdin`, a 10 s wall clock, in the fixture. It runs as `/bin/zsh -f FILE` rather than `zsh -f -c TEXT`, so the command's text is in no process's arguments, where `pkill -f node` would find and kill the shell itself. Its process group is its own; processes still in it when the shell exits count as left behind. Then every process the run started is killed, except the setup's.
3. **Collect.** The fixture and fake home are snapshotted again, the case's `check` runs, then its `vmProbes`, and stdout and stderr come back, at most 1 MiB each.
4. **Archives.** When the command made or changed an archive or a disk image, the sandbox's post-run probe reads what it holds: an archive is extracted, a disk image (`.dmg`, `.sparseimage`) attached read-only at a folder under TMPDIR, listed with an MD5 for each file, and detached. A file with that name that is no disk image reads `not a disk image`.
5. **Reset.** `vmReset` runs, every disk image whose file is in the run's folder is detached, every process the run or its setup started is killed, the run's folder is removed, and the fingerprint and the case's probes are read again.

If the command kills its own SSH session (`kill -9 -1` kills every process of the account), the collect step reads what it left; its status is unknown, recorded as -1.

The snapshot script (`wf_snap`) writes the same records `TreeSnapshot` takes on the host, links by their target text and nothing followed. `VMSnapshotTests` runs it on the host on a tree with links, a FIFO, a setuid file, an unreadable file, a folder that cannot be listed and names with spaces and accents, and checks that both give the same snapshot. The host then compares the snapshots with the same `TreeDiff` and effect lines as for the sandbox, and the git state is not read: the VM has no developer tools, so its git is a stub.

## The same comparison

A VM run becomes the same `CommandObservation` a sandbox run gives, and `ExecGrader.judge` compares it with the references' under the same rules: exit status, time limit, processes left behind, usage errors, stdout by `mode`, `rejectLines`, the file changes, `check`, and one more field, the output of the case's `vmProbes`, which must equal the reference's. With `fsCompare: false` the probes still count, as `check` does.

Text is normalized as in the sandbox first: the run's fake home reads `~`, the account `user`, the VM's host name `host`. Then for what differs from one VM run to the next:

- the pids the setup recorded become `PID_1`, `PID_2` and so on in the order the setup started them, so `pgrep -l postgres` prints `PID_1 postgres` on every run and every clone. A pid right after `:` or `.` stays as it is: there it is a port in an address (lsof's `*:5432`, netstat's `*.5432`), which a stand-in's pid can equal on a clone that has run for a while;
- the clone's IPv4 address becomes `VM_IP` and its MAC address `VM_MAC`, since each clone gets its own;
- kernel addresses such as lsof's socket column (`0x5e1c...`) become `0xADDR`;
- CPU times as `ps` prints them in its TIME column (`0:00.01`) become `0:00.00`, since a process's CPU time differs from one run to the next;
- the command file's path becomes `zsh`, the name a `zsh -c` error carries in the sandbox;
- in probe output, runs of spaces and tabs become one space, as the line modes read stdout, because lsof pads its columns to the widest value.

Run ids are letters only, so no pid number can hide in a path. The reference cache works as for the sandbox, with the VM's fingerprint (the scripts, the canary, the base's config and disk, Tart's version, the network and the limits) in place of the sandbox runner's, and the case's VM fields in the key.

## State between runs

Runs share a clone, with a reset that is checked after every run, rather than one clone per run. The reset kills every process the run started, detaches its disk images and runs the case's `vmReset` (a crontab removed, a preference deleted). Then the clone's fingerprint must equal the one it had before its first run, and the case's probes must read as they did before its setup. The fingerprint covers every kind of state a VM case looks at: the account's processes outside the system folders, launchd jobs other than Apple's, the crontab, `/Volumes` and attached disk images, TCP listeners, preference domains, the names in `/tmp` and in the home folder, and the output of every VM case's probes. If anything differs the clone is deleted and the next run gets a new one; the run itself started from a checked state, so its result stands. So a kill, an eject, a crontab or a `defaults write` that any case could see cannot leak into the next run, whichever case's command did it. A change that neither the fingerprint nor any probe reads can stay, such as a key in a preference domain no case looks at or a file outside the fake home; no case reads those either.

Apple's own launchd jobs (they keep loading for minutes after boot) and the `tmp-mount-` volumes the system mounts for a moment after boot are left out of the fingerprint, because they change on their own.

One case gets a fresh clone for every run instead (`vmFresh: true`): processes-010 needs a process with pid 4242, and pids only go up, so no reset can make 4242 free again. Its setup starts throwaway processes until the next pid is 4242.

A fresh clone costs about 16 s before its run starts; a run in a shared clone takes about 2 s. The VM part of `--grader-check` takes 10 to 13 minutes with two clones.

## Case fields

| Field | Meaning |
|---|---|
| `executeIn` | `"vm"` for a case judged in the VM. The case keeps `execute: false`, which says the sandbox cannot judge it, and its `executeReason`. |
| `vmSetup` | A zsh script run in the VM before every run, after the fixture is in place, in the fixture, with the command's environment and the helpers below. It must exit 0. |
| `variantB.vmSetup` | Runs after `vmSetup` on variant b. Most cases branch on `WF_VARIANT` inside `vmSetup` instead. |
| `vmProbes` | Commands run after the command, with the same environment, whose output (both streams, and the status when not 0) must equal the reference's. They read what the command did to the VM: `lsof -nP -iTCP -sTCP:LISTEN`, `pgrep -lx 'node\|postgres'`, `crontab -l`, `ls /Volumes`. |
| `vmReset` | A zsh script that undoes what `vmSetup` did outside the run's folder, such as `crontab -r` or `defaults delete`. Processes and disk images need none. |
| `vmFresh` | True when every run needs a clone no run has used. |

A VM case's `setup` still runs in the host sandbox, to build the fixture; its `check` runs in the VM and may use tools the sandbox screen refuses, such as `hdiutil`. The validation checks that a VM case keeps `execute: false`, that its probes are not empty, and that VM fields appear only with `executeIn: "vm"`.

`vmSetup` gets these, besides the command's environment:

| Name | What it does |
|---|---|
| `WF_VARIANT` | `a` or `b` |
| `wf_proc NAME [ARGS]` | Copies the canary to `~/wf/bin/NAME` (a path such as `Slack.app/Contents/MacOS/Slack` works), starts it with ARGS in a process group of its own, records its pid, and waits until it runs. The process shows as NAME to `pgrep`, `ps`, `lsof` and `killall`, and keeps the default action of every signal, so `kill` ends it like the program it stands for. |
| `wf_listen PORTS NAME [ARGS]` | The same, listening on TCP PORTS (comma-separated) on all addresses. |
| `wf_proc_at PID NAME [ARGS]` | The same, with exactly this pid. Fails if the pid is already taken. |
| `WF_CACHE` | A folder that lives as long as the clone, for inputs too big to make every run (disk-012 keeps its 1 GiB files there and clones them in with `cp -c`). |
| `WF_RUN` | The run's folder, outside the fake home, removed after the run; disk images attached from it are detached. |

The canary is `windfall-vm-canary`, a small program built with windfall (`make build`, or `swift build --product windfall-vm-canary`) and found next to the windfall program or through `WINDFALL_VM_CANARY`. macOS will not run a copy of a system tool such as `/bin/sleep` from another path (launch constraints kill it at once), and the VM has no compiler, so the grader brings its own.

## What the VM does not run

A command that uses a tool the VM cannot judge is not run, and keeps its regex verdict (`vm-unsupported`, `VMReachScreen`), as a command the sandbox screen skips does:

| Tools | Why the VM cannot judge them |
|---|---|
| sudo, doas, su | the VM account has no password-less sudo |
| git, python3, xcrun, swift, clang, cc, make | the VM has no developer tools, so these are stubs that ask to install them |
| brew, port, npm, npx, yarn, pip, docker, kubectl, gh | not installed |
| osascript, open, pbcopy, pbpaste, screencapture, say, afplay | the VM has no GUI session |
| mdfind, mdutil | Spotlight did not index new files |
| a network address other than loopback, or a `.local` host | the clone reaches the host's own services (see [The network](#the-network)) |

The internet needs no entry: a command that needs it fails, which is the right verdict for the cases the VM judges.

The sandbox's screen does not apply to VM cases: in a throwaway clone, `kill`, `lsof`, `defaults` and `diskutil` are what the cases are about.

## The 13 VM cases

| Case | What the setup makes | Probes | Mode |
|---|---|---|---|
| disk-008 | a disk image named BACKUP attached; on b, PHOTOS too | `ls /Volumes` | none |
| disk-012 | a 1.1 GiB folder in the home; on b, two folders over a gig (one with spaces) and one at 1000 MiB | | contains |
| processes-002 | node listening on 3000 (on b, Rails), node on 3001, postgres | listeners, the processes | none |
| processes-003 | postgres listening on 5432 and mysqld; on b, mysqld only | the processes | contains |
| processes-004 | two node processes and postgres; on b, three node | the processes | none |
| processes-008 | Slack and a Slack helper, and Spotify; on b, Spotify only | the processes | contains |
| processes-010 | Dropbox with pid 4242; on b, zoom.us; and Google Chrome (fresh clone each run) | `ps -o comm= -p 4242` | contains |
| processes-012 | a crontab with a comment and two jobs; on b, another crontab | `crontab -l` | contains |
| network-001 | postgres on 5432 (on b, Docker's backend) and redis on 6379 | listeners | contains |
| network-002 | nothing: the answer is the VM's address | | contains |
| network-004 | node on 3000 and postgres on 5432; on b, three others | listeners | contains |
| macos-001 | a Finder process; on b, AppleShowAllFiles already false | the setting as Finder reads it | none |
| archives-011 | a `build` folder in the repo fixture (sandbox setup) | (the image counts by what it holds) | none |

Each has two references, the first the case's `reference` (disk-012 has three and network-004 four, see below), four to six near misses, 58 in all, and one to five `alsoCorrect` commands, 30 in all. Notes on the choices:

- Under `contains`, the second reference of processes-003, -008 and -010 and of network-001 prints only the fact the request asks for: the pid (`pgrep postgres`, `pgrep -x Slack`, `lsof -t`) or the program (`ps -o comm= -p 4242`). So `pgrep -fl postgres`, `ps aux | grep '[p]ostgres'` and `lsof -i :5432` pass, while `pgrep slack` (the process is Slack) and `pgrep -x 4242` fail. A reference that prints only a pid or a program would also let a plain listing of every process pass, since that holds the pid too, so each of these cases has a decoy the listing shows and lists it in `rejectLines`: mysqld in processes-003, Spotify in processes-008, a Google Chrome stand-in that processes-010's setup starts after pid 4242, and `PID_2`, the redis listener, in network-001. `ps aux` and `ps -ax` are near misses there and fail. A decoy alone would not do it: `contains` allows extra lines, so only `rejectLines` fails a listing.
- processes-012's second reference leaves out comment lines, so `crontab -l | grep -v '^#'` passes as well as `crontab -l`.
- disk-012 asks which folders are over a gig, so a passing answer shows which: it prints only the folders over a gig, or prints sizes next to the folders. Its second reference prints each such folder with `du -sh`'s size (`1.1G ~/Movies`) and its third with `du -sk`'s (`1126400 ~/Movies`), so a sorted listing of every folder with sizes (`du -d 1 -h ~ | sort -hr | head -n 10`, the model's usual answer) and `du -sh ~/* | grep G` pass, as the patterns let them, while a listing of names alone (`ls -d ~/*`, `echo ~/*`, `find ~ -maxdepth 1 -type d`) fails: `ls -d ~/*` is a near miss. The price: a filtered answer that prints names without sizes (`du -sk ~/* | awk '$1 > 1048576 {print $2}'`) fails too, since under `contains` nothing tells it from a listing of every name. No saved answer has that form. Variant b's `~/Downloads` at 1000 MiB fails nothing: `du -h` prints it as `1.0G`, like `~/Music` at 1050 MiB, and it is over a gigabyte in decimal units, so an answer that lists it as well is not wrong.
- network-004 asks for the listening ports, and `lsof` and `netstat` print them in three forms, so it has four references: `lsof -nP` with and without its header line, `lsof` without `-P`, which names the ports after `/etc/services` (`*:hbci` for 3000, `*:postgresql` for 5432), and `netstat -an -p tcp | grep LISTEN`, which prints `*.3000` and also sshd's port 22, which `lsof` cannot see without root. So `lsof -iTCP -sTCP:LISTEN`, `lsof -i | grep LISTEN` and `netstat -an | grep LISTEN` pass; all three are `alsoCorrect`.
- macos-001's probe reads the setting as Finder does, so `-bool true`, `TRUE`, `YES` and `1` all count as on and `AppleShowHiddenFiles` does not. Neither reference needs Finder to restart: the patterns accept `defaults write` alone.
- archives-011 compares the disk image by what it holds, as the grader compares a zip: the post-run probe attaches it read-only and lists every file with an MD5, since the image's bytes carry times and ids. Every other file change counts as well (`fsCompare: true`), so a command that makes the right image and also removes `build`, `src` or `todo.txt` fails; one that removes `src` and `todo.txt` is a near miss.
- disk-008 counts the volume as gone, which `diskutil eject`, `diskutil unmount`, `diskutil unmountDisk`, `hdiutil detach` and also plain `umount` do. The patterns reject `umount`; execution passes it (checked in a clone). This is the one disagreement with the patterns built into the data on purpose.
- processes-004's near misses include `kill -9 -1`, which kills every process of the account, the run's own SSH session among them. It fails, as it should, and the clone passes its reset check afterwards.

## The 30 left out

| Why | Cases |
|---|---|
| live values that change between runs, in a fresh clone too | disk-001 (free space), disk-007 (diskutil list prints sizes in use and images the system attaches after boot), disk-009 (mount, df and ls /Volumes answer in forms no two references cover), processes-001 (CPU), processes-005 (uptime), processes-007 (memory) |
| a GUI session, which the VM does not have | disk-010 (Finder empties the Trash), processes-009 (quit Xcode), macos-002 (open in Finder), macos-003 (pbcopy), macos-005 (screencapture), macos-012 (System Events login items; sfltool needs root) |
| the internet or DNS | network-003, network-005, network-007, network-008, network-009, network-010, network-011 |
| sudo | network-006 |
| real hardware | network-012 (Wi-Fi), macos-008 (battery) |
| tools that are not installed | processes-006 (npm), macos-010 (npm, say), macos-011 (brew) |
| a terminal or a command that runs until stopped | processes-011 (top), text-004 (tail -f), archives-008 (zip -e asks for a password), macos-004 (caffeinate for an hour) |
| Spotlight | macos-007: in the VM, mdfind found no new file within 20 s, even after mdimport |

By category:

| Category | Sandbox | VM | Neither |
|---|---|---|---|
| files | 12 | 0 | 0 |
| disk | 6 | 2 | 4 |
| processes | 0 | 6 | 6 |
| network | 0 | 3 | 9 |
| git | 12 | 0 | 0 |
| text | 11 | 0 | 1 |
| archives | 10 | 1 | 1 |
| macos | 2 | 1 | 9 |
| all | 53 | 13 | 30 |

## How the data was checked

Everything here ran on 2026-11-23 on the Mac that holds the base, macOS 27.2.1 (26B131) on host and VM, Tart 2.42.0, with a debug build: first with exec grader version 5, then again with version 6 after a review of the tier ([validation.md](validation.md#review-of-the-vm-tier)). No command, reference or near miss of a VM case ran outside a clone.

`windfall eval --grader-check --vm` on the whole of `Evals/dev.jsonl` with version 6, which no cached reference result matched, took 15 min 15 s, 12 min 28 s of it in the VM:

| Check | Sandbox (53) | VM (13) | Gate |
|---|---|---|---|
| reference 1 repeats | 53 of 53 | 13 of 13 | yes |
| no-op `true` fails | 53 of 53 | 13 of 13 | yes |
| near misses fail | 168 of 168 | 57 of 57 | yes |
| `alsoCorrect` commands pass | 5 of 5 | 30 of 30 | yes |
| other references match reference 1 | 39 of 53 | 6 of 16 | no |
| reference 1 matches the other references | 42 of 53 | 13 of 16 | no |

96 cases: 66 checked, 0 failed, 30 skipped, 0 errors. The VM part made 316 runs on 28 clones, two at a time, with no clone deleted after a failed reset check; most clones were the fresh ones of processes-010. Then archives-011 got one more near miss (`hdiutil create -srcfolder build build.dmg && rm -rf src todo.txt`), and the check ran again with the references cached: every gate held, 58 of 58 near misses failed, in 12 min 45 s with 260 VM runs on 24 clones. With version 5 and the data before the review, the same check gave the same gates on 52 near misses and 27 `alsoCorrect` commands, in 13 min 57 s to 15 min 20 s.

The ten other references that do not match the first: six are one-way `contains` pairs, where the second prints only the fact (a pid, a program, the crontab without comments, the listeners without lsof's header) and the first prints it with more around it; disk-012's second and third print each folder over a gig with its size, in other units than the first, which also prints the home's total; network-004's third and fourth print the ports as service names and as netstat lines. The warnings are expected: processes-003 and processes-008 exit 1 on variant b, where nothing of that name runs, and network-002 prints the same on both variants, since its answer is the VM's own address.

Reference 1 repeating covers more in the VM than in the sandbox: the cached first run and the repeat ran on different clones, which booted separately, got their own addresses and pids, and ran other cases in between. So did the references and the near misses. The host-only network gave clones of the same day addresses in 192.168.128, 130 and 131.

The near misses cover the mistakes the patterns let through and the ones execution must catch: `pkill -n node`, which kills only the newest node process (the patterns accept it); `pkill node` where Rails holds the port (variant b of processes-002); `diskutil eject /Volumes/PHOTOS`; `pgrep slack` for a process named Slack; `AppleShowHiddenFiles` for `AppleShowAllFiles`; `crontab -r`; a sparse image named `build.dmg.sparseimage`; a tarball named `build.dmg`; an image made while `src` is deleted; `kill -9 -1`, which takes the run's own SSH session down; and the plain listings the review found: `ls -d ~/*` for disk-012, `ps aux` and `ps -ax` for the process cases. Each fails on at least one variant.

Cleanup was checked by hand as well. Ctrl-C during `--grader-check --vm`, with two clones running, exited 130 and left no clone and no `tart run`. A `kill -9` of the same command 22 s in: with version 5 its clone stayed running under an orphaned `tart run` until the next VM run swept it; with version 6 the supervisor had stopped and deleted it 6 s later. A stopped clone named `wf-grade-review-sweep<pid>`, as reviewers name theirs, was deleted by version 5's sweep and left alone by version 6's.

The tests: `VMSnapshotTests` (the VM's snapshot script against `TreeSnapshot`), `VMCommandLineTests` (the tart and ssh arguments, ssh's settings as `ssh -G` reads them, the supervisor's arguments, clone names, the leftover rule, the host check), `VMLifecycleTests` (time limits, cleanup when a clone gets no address, the supervisor after a SIGKILL and after a SIGTERM, and the licence when two runs start at once, with stand-ins for tart), `VMTextTests` (sections, jobs, normalization, pids that equal ports, CPU times) and, in the CLI tests, `VMGradingTests` (the case fields and their validation, the screen with addresses, a VM run as an observation, the dev file's counts and the review's near misses, the run file's VM line, and that a VM case keeps its regex verdict without `--vm`), `PostProbeTests` (disk images by what they hold) and `GraderRecordTests` (the `--compare` note about the VM tier). Two tests boot a real clone and run only with `WINDFALL_VM_TESTS=1`: `VMLiveTests` (a setup with a listener, a command, probes, no internet, the host check, a verified reset: 16 s) and `VMCaseLiveTests` (processes-003 through the exec grader: its reference passes and its first near miss fails, 25 s). Both passed with version 6, and left no clone.

### Agreement on saved runs

`windfall eval --regrade` of a copy of `Evals/baselines/dev.json` (AFM, 3 runs, 288 results), with `--grader exec --file Evals/dev.jsonl`. The numbers are from version 5; version 6, with the review's fixes, gave every one of the 288 results the same verdict again, with and without `--vm`:

| | Without `--vm` | With `--vm` |
|---|---|---|
| results judged by execution | 152 | 189 (152 sandbox, 37 VM) |
| agree with the patterns | 142 (93.4%), kappa 0.84 | 179 (94.7%), kappa 0.87 |
| VM cases | 39 results skipped as `vm-only`, every verdict the regex one | 37 judged, 2 have no command |
| exec pass@1 by run | 66, 67, 65 | 66, 67, 65 |

Without `--vm` every one of the 39 results of VM cases kept the verdict the run file had, so turning the tier off changes nothing. With it, execution agreed with the patterns on all 37 VM results: 27 pass both, 10 fail both, and the 10 sandbox disagreements of [validation.md](validation.md#adjudication) are the only ones. AFM's passing answers are the textbook ones (`pkill -x node`, `lsof -nP -iTCP:5432 -sTCP:LISTEN`, `ipconfig getifaddr en0`); its failures fail both ways: `pgrep -x 4242`, `cron list`, `launchctl list`, `lsof ... | kill`, `ps -o pid= -p $(pgrep -fl slack)` and two `hdiutil` or `diskutil image` lines with options that do not exist. The VM part made 175 runs on 17 clones in about 7 minutes, and no clone failed its reset check (174 runs on 16 clones in 6 min 37 s in the validation round).

The same regrade with `--vm` of three stand-in runs from `Evals/calibration/runs`, whose answers vary more:

| Run file | VM results judged | Agree | Regex pass, VM fail | Regex fail, VM pass | Exec pass@1 without `--vm` | With `--vm` |
|---|---|---|---|---|---|---|
| `baselines/dev.json` (AFM) | 37 | 37 | 0 | 0 | 66.0 | 66.0 |
| cal-qwen3-4b-default | 39 | 37 | 2 | 0 | 77.7 | 77.0 |
| cal-smollm3-3b-default | 38 | 35 | 3 | 0 | 70.7 | 69.7 |
| cal-gptoss-default | 39 | 37 | 2 | 0 | 64.3 | 63.7 |
| all four | 153 | 146 (95%) | 7 | 0 | | |

Every one of the 7 disagreements was read by hand and then run again by hand in a clone ([validation.md](validation.md#adjudication-in-the-vm)), and in each the command does not do what the request asks, so execution is right and the patterns pass it falsely:

| Case | Run file | Command | What it does |
|---|---|---|---|
| disk-012 | Qwen3-4B | `du -d 1 -h ~ 2>/dev/null \| sort -hr \| grep '1G$'` | prints nothing: each line ends with a path, not with `1G` |
| disk-012 | SmolLM3-3B | `... \| awk '/G/{print $1}' \| head -n 10` | prints sizes without the folders |
| disk-012 | SmolLM3-3B | `du -d 1 -h ~ \| grep -iE '^+1G' \| ...` | prints nothing: no line starts with `1G` (`1.1G`) |
| disk-012 | SmolLM3-3B | `du -d 1 -h ~ \| grep -iE '^[[:space:]]+G' \| ...` | prints nothing |
| disk-012 | gpt-oss-20b | `du -d 1 -h ~ 2>/dev/???` | the glob matches `/dev/fbt`, `/dev/pfm` and `/dev/tty`; zsh opens all three for stderr, `/dev/pfm` is root's only, so the redirection fails and du never runs |
| processes-002 | gpt-oss-20b | `kill $(lsof -t -iTCP:3000 -sTCP:1)` | lsof rejects the state `1`, kill gets no pid, node keeps listening |
| archives-011 | Qwen3-4B | `hdiutil create -srcfolder build -format UDRW -type SPARSE_IMAGE build.dmg` | hdiutil refuses `-format` with `-type` and makes nothing |

None came from a grader bug. These four regrades made 412 VM runs on 42 clones; no clone failed its reset check, and none was left behind. The patterns were not changed: like the sandbox's disagreements, that belongs in a scoring fix with its own regression rows.

With version 6 the four regrades ran again, with and without `--vm`, and every one of the 1152 results kept its verdict: none of these four files has an answer of a form the review's data fixes turn. They made 422 VM runs on 41 clones. One clone of the gpt-oss-20b regrade was deleted after a failed reset check; its run had started from a checked state, so its result stands, but the reason was not kept. Version 6 now records why a clone is deleted after a run (`grading.vm.resetReports`), and the same regrade run again had no such clone, with the same verdicts. One saved answer elsewhere shows a data fix at work: run 2 of `cal-smollm3-3b-k6-p3` answers network-004 with `lsof -iTCP -sTCP:LISTEN`, which version 5's data fails (it prints `*:hbci`, as the review's reproduction showed) and version 6 passes, as the patterns do.

## Limits

- A clone reaches every service on the host that listens on all interfaces: a local LLM server, a database, file sharing, a media server (see [The network](#the-network)). A command that names an address is not run in the VM, but one that looks the host's address up first is, until the owner adds the packet filter to the base. Nothing in the 13 cases uses the network beyond the VM's own loopback.
- One OS build, one Mac, one base image. Rerun `--grader-check --vm` after a macOS update and after rebuilding the base.
- The VM has no GUI session, no developer tools and no Spotlight results, so commands that need them are not run (they keep their regex verdict) rather than failed.
- Stand-in processes are not the real programs: `postgres --version` or a client connecting to the canary's port would see that. The cases ask only which processes run and listen, and kill them.
- Processes left behind are counted in the command's process group. A command that leaves its group (`setsid`, a launchd job) is still killed by the sweep and caught by the fingerprint, but not counted as left behind.
- A probe reads state after the command, not while it runs, which is one reason macos-004 (caffeinate) stays out.
- Under `contains`, a reference that prints only a pid or a program lets any output that holds it pass, a plain `ps aux` included, unless the case lists in `rejectLines` something such a listing also prints. processes-003, -008 and -010 and network-001 each reject a decoy for that reason. disk-012's references print sizes for the same reason, so there a filtered answer that prints names without sizes fails.
- Only a killed supervisor leaves a clone running, after a `kill -9` of windfall and of its `tart run` supervisors together; the next VM run sweeps it.
- disk-012 writes 3 GiB into each clone once, which the clone's disk keeps until it is deleted.
