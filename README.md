# labrig-blood

An experimental copy of [labrig](https://github.com/Canepro/labrig) written in
[Blood](https://github.com/anomalyco/blood). It exists to compare Blood with Go on a real command-line
tool. The Go version is the one to use.

labrig starts and equips [iximiuz Labs](https://labs.iximiuz.com/) playgrounds through `labctl`, and
sets up a workstation without admin rights. This copy has the same commands, flags, messages, exit
codes and lock file. Its program is called `labrig` too, so keep it off your `PATH`.

- [How the two compare](docs/comparison.md): size, build time, run time, and what matches
- [Field notes](docs/blood-field-notes.md): what Blood made easy and what cost time
- [Design choices](docs/design-choices.md): the calls the brief left open, with the alternatives
- [The decision](docs/adr/0001-blood-port-of-labrig.md): why this repository exists and when to drop it

## Build and check

You need Linux or macOS on arm64, or Linux on x86-64, with Clang 16 or newer and lld. The checks also
need Go and `flock`, which macOS doesn't ship, so run them on Linux.

```bash
scripts/install-blood.sh   # the pinned Blood release, checked against toolchain.sha256
scripts/check.sh           # all that CI runs, about half a minute
build/labrig help
```

The checks never reach iximiuz. A stand-in for `labctl` answers both programs, and neither can find
the real one.

## What it may touch

`package.blood` lists the effects the program may use, and there is no network among them. Each
effect also stays in its own file:

| File in `src/` | What it alone does |
| --- | --- |
| `process` | Starts a program, and labctl is the only one it starts |
| `labctl` | Decides what labctl is asked, which is all that labrig does on the network |
| `disk` | Opens, writes and locks files |
| `pause` | Listens for Ctrl-C and `kill` |
| `cli` | Prints, and picks the command |

The compiler holds each function to the effects it names. `scripts/check.sh` holds each effect to
its file.
