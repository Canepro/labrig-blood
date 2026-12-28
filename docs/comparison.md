# Go and Blood on the same program

This compares labrig in Go (commit b3b4158, Go 1.27.4) with this copy in Blood 0.0.25. Blood gives a
smaller program that starts a little faster, and it keeps side effects apart in a way Go can't. Go
builds for every platform from one machine, needs nothing installed where it runs, and rebuilds
faster after a change.

## Side by side

| | Go | Blood |
| --- | --- | --- |
| Program, release build | 3.34 MB | 0.84 MB |
| What it needs to run | Nothing | The system C library, 2.34 or newer in this build |
| Platforms built from this Linux arm64 host | 5 of 5 | 1 of those 5 |
| Clean build, empty cache | 6.0 s | 3.0 s |
| Clean build, standard library already built | 0.43 s | Always so, see above |
| Build after changing one line | 0.55 s | 0.77 s |
| Check only, after changing one line | 0.48 s (`go vet`) | 0.06 s (`blood check`) |
| `version`, `init`, `mise-config`, `setup` | 5.0 to 5.5 ms | 3.8 to 4.2 ms |
| `ls` with 3 sessions | 9.2 ms | 7.4 ms |
| `ls` with 5,000 sessions | 64 ms | 44 ms |
| Memory for `ls` with 5,000 sessions | 13.5 MiB | 18.6 MiB |
| Source without tests | 91 KB | 85 KB |
| Behaviour cases that match | Reference | 334 of 343 |

How to read these:

- `scripts/bench.sh` made the numbers on an 8-core Arm Neoverse-N1 worker shared with other jobs. They
  are medians: 3 clean builds, 5 builds after a change, 100 launches of each command (25 of the long
  `ls`), with the two programs taking turns.
- Starting any program took 3.5 ms in the same harness. So about 0.4 ms of a Blood launch is its own,
  against 1.6 ms for Go. Nobody will feel either.
- The run times came out the same in two runs. The build times moved with the load on the worker. Three
  runs gave 0.43 to 0.64 s for Go after a change and 0.77 to 2.0 s for Blood.
- An empty cache is harder on Go, because Go compiles its standard library then and Blood ships its own
  compiled.
- The time for `ls` includes the stand-in for labctl that prints the list.
- The Go size is with the flags labrig's releases use, `-s -w -trimpath`. A plain `go build` gives
  4.94 MB. Blood with `--opt z` gives 0.61 MB, whose speed wasn't measured.
- The Blood source is smaller partly because it leaves out the Windows registry code.

### Other platforms

Go builds labrig for Linux and macOS on both architectures and for Windows from any machine. From this
host, Blood built only for the host itself. Linux x86-64 needs that system's C library files, Windows
needs Microsoft's, and for macOS the build picked a linker that can't make macOS programs. CI is set up
to build and check on x86-64, but it hasn't run: GitHub refuses to start jobs for this account because
of its billing.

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
| `up`, `equip`, `check`, `ssh`, `ls`, `down`, `catalog` | Match, apart from the 9 cases below |
| Slot limit, protected names, the launch lock, bad numbers | Match |
| Ctrl-C and `kill` while labctl runs, output that can't be written | Match |
| `ls` when labctl prints a malformed list | 9 cases differ in wording only |
| `setup` on Windows, the printed plan | Matches text printed by Go. No Windows build was run |
| `setup --apply` on Windows, changing the User `PATH` | Not ported |
| Version, commit and date stamped into a release | Not ported. Both print `dev` when built from source |

In the 9 differing cases both programs start with `parse labctl JSON:` and end with exit code 1. After
that Go quotes its JSON library, which names Go types:

```text
Go     session entry 0: json: cannot unmarshal number into Go struct field Session.id of type string
Blood  session entry 0: id is not a string but a number
```

Three more differences are known from reading the code and have no case: Blood accepts a wrong type in
a field labrig never reads, replaces an argument that isn't valid UTF-8, and may quote rare unprintable
Unicode characters differently.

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
