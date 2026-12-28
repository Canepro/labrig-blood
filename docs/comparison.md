# Go and Blood on the same program

This compares labrig in Go (commit b3b4158, Go 1.27.4) with this copy in Blood 0.0.25. Blood gives a
smaller program that starts a little faster, and it keeps side effects apart in a way Go can't. Go
builds faster, almost four times as fast after a change. It also builds for every platform from one
machine and needs nothing installed where it runs.

## Side by side

| | Go | Blood |
| --- | --- | --- |
| Program, release build | 3.34 MB | 0.84 MB |
| What it needs to run | Nothing | The system C library, 2.34 or newer in this build |
| Platforms built from this Linux arm64 host | 5 of 5 | 1 of those 5 |
| First build, nothing cached | 5.9 s | 8.0 s |
| New checkout, one line changed, built on this machine before | 0.53 s | 4.1 s |
| Build after changing one line | 0.58 s | 2.1 s |
| Check and lint after changing one line | 0.58 s (`go vet`) | 0.22 s (`blood check`, `blood lint`) |
| `version`, `init`, `mise-config`, `setup` | 6.2 to 6.9 ms | 4.6 to 5.1 ms |
| `ls` with 3 sessions | 9.8 ms | 7.9 ms |
| `ls` with 5,000 sessions | 68 ms | 40 ms |
| Memory for `ls` with 5,000 sessions | 14.1 MiB | 18.0 MiB |
| Source without tests | 91 KB, 86 without the Windows-only files | 89 KB, which has no such files |
| Behaviour cases that match on a non-root Linux run | Reference | 336 of 355 |

How to read these:

- `scripts/bench.sh` made the numbers on an 8-core Arm Neoverse-N1 worker that was busy with other jobs.
  They are medians: 3 first builds, 5 builds after a change, 100 launches of each command (25 of the
  long `ls`), 5 measurements of memory, with the two programs taking turns.
- Processor time depends less on other jobs, and it agrees. A first build took 20 s of it in Go and 28 s
  in Blood, and a build after a change 0.7 s and 2.2 s.
- The fastest launches of the quick commands took 5.0 to 5.6 ms in Go and 4.0 to 4.2 ms in Blood.
  Starting any program took 3.9 ms, so hardly any of a Blood launch is its own. Nobody will feel either.
- Both compile the part of their standard library they use on a first build.
- Blood has a cache in the project and one for the whole machine. A change that the machine has built
  before comes back in 0.8 s. The first version of this page gave that as the time after a change,
  because the benchmark repeated its own edits. It now starts with both caches empty.
- `blood check` alone took 0.10 s. It covers types and ownership, tests included. `go vet` also looks
  for mistakes, so the fair match is `blood check` with `blood lint`.
- The time for `ls` includes the stand-in for labctl that prints the list.
- The Go size is with the flags labrig's releases use, `-s -w -trimpath`. A plain `go build` gives
  4.94 MB. Blood with `--opt z` gives 0.62 MB, whose speed wasn't measured.
- The Blood source includes 4 KB of shell script kept as files. Go has the same scripts inside its code.

### Other platforms

Go builds labrig for Linux and macOS on both architectures and for Windows from any machine. From this
host, Blood built only for the host itself. Linux x86-64 needs that system's C library files, Windows
needs Microsoft's, and for macOS the build picked a linker that can't make macOS programs. On
GitHub Actions (`ubuntu-24.04`, x86-64), Blood built and passed all 40 unit tests. The first run
exposed a difference when a pipe closes. The original arm64 run didn't show it. Both results
can be reproduced on the same Linux machine by changing the signal setting before each launch.

## Does it behave the same?

`scripts/parity.sh` runs both programs on the same input, each with a stand-in for labctl. It compares
output, errors, exit code, every labctl call, the script sent to the playground, and the files left
behind with their permissions.

| Area | Result |
| --- | --- |
| Help of every command, `version`, unknown commands and flags | Match |
| `init` for bash, zsh and PowerShell, with and without `--no-kube` | Match |
| `mise-config` for every profile and playground type | Match |
| `setup`, as a dry run and with `--apply`, over earlier files, links and unwritable directories | Match |
| `up`, `equip`, `check`, `ssh`, `ls`, `down`, `catalog` | Match with normal output and valid input |
| Slot limit, protected names, the launch lock, bad numbers | Match |
| Ctrl-C and `kill` while labctl runs, writes to a full device | Match |
| Closed output pipe | 8 matches with default `SIGPIPE`, 8 differences when the parent ignores it |
| `ls` when labctl prints a malformed list | 11 cases differ in wording only |
| `setup` on Windows, the printed plan | Matches text printed by Go. No Windows build was run |
| `setup --apply` on Windows, changing the User `PATH` | Not ported |
| Version, commit and date stamped into a release | Not ported. Both print `dev` when built from source |

The comparison sets `SIGPIPE` explicitly for each closed pipe. With the default setting, both
programs stop on their first write after the reader has gone away. The shell reports exit code 141.
When the parent ignores `SIGPIPE`, Go still stops. Blood keeps running.
`init bash`, `mise-config` and `ls --json` report a broken pipe and exit 1.
`ls`, `version`, `help`, `setup` and `up` exit 0.

That matters for `up docker -n x --no-equip --no-connect`. Go stops as it prints the starting
message. Blood asks the stand-in to start `lab-x` once if the parent ignores `SIGPIPE`.
The test checks the exact arguments and fails on an extra call. No real playground is involved.

In the 11 malformed-list cases both programs start with `parse labctl JSON:` and end with exit code 1. The
comparison checks that nothing else differs. After that start Go quotes its JSON library, which names
Go types:

```text
Go     session entry 0: json: cannot unmarshal number into Go struct field Session.id of type string
Blood  session entry 0: id is not a string but a number
```

A few more differences are known from reading the code and have no case. Blood

- accepts a wrong type in a field labrig never reads
- replaces an argument that isn't valid UTF-8
- may quote rare unprintable Unicode characters differently
- leaves out what labctl had printed as an error when labrig is stopped during a quiet call
- words an error differently when a link points nowhere in place of a config directory, or when the new
  config can't be moved into place

labrig has 32 Go tests. What 26 of them protect is covered here by a unit test or a comparison. Five
test the shell scripts, which are the same bytes in both programs. The last one tests the Windows
`PATH` code that isn't ported.

No playground was started, equipped or destroyed, so neither the comparison nor this copy has met the
real labctl.

## Keeping side effects apart

This is where the two differ most. In Go, any function can start a program or open a connection, and
only reading the code tells you. labrig is tidy, yet its command file also starts programs and locks
files.

In Blood a function has to name what it touches, and so does everything that calls it. Two trials on a
copy of this repository show what that is worth:

| Trial | What the compiler said |
| --- | --- |
| A function in `session`, which only reads text, starts a program | Refused: "this call needs `std.sys.Process`, which the enclosing definition does not hold" |
| The same, with the effect declared on that function | Refused at its caller, which doesn't declare it |
| `main` asks for network access | Refused: "package does not declare capability `.Net`" |

So the signature of `ls` says that it can reach labctl and can't open a file, and the package file says
that nothing here opens a connection. labctl does, as a separate program, and Blood has no say in what
that does.

Two limits: Blood ties effects to functions and to the package, not to files, so `scripts/check.sh`
checks the files with a search. And listening for signals needs no entry of its own in the package
file.
