# Field notes: copying labrig in Blood 0.0.25

archgraph has [notes](https://github.com/Canepro/archgraph/blob/main/docs/blood-field-notes.md) from an
earlier tool that only reads files. These add what came up with child processes, signals, locks and
exact output. No crash or wrong result of the compiler turned up. The costs were refusals without a
useful hint and gaps in the library.

## What worked well

**Stand-ins without a framework.** labctl is a service, so a unit test supplies its own and runs the
real `up` or `down`. The clock, the environment and the file system work the same way.

**Failures and cleanup.** `fails` puts every error in the signature. A value marked `linear`, such as
the held lock, has to be given back on every path or the code doesn't compile.

**Processes and files.** The library has bounded waits on a child, reads with a time limit, file locks,
atomic renames and signal watching. None of it needed C.

**Quick answers.** `blood check` takes about 0.1 s after a change.

## What cost time

| Friction | What happened | What we did |
| --- | --- | --- |
| No `go:embed` | A program can't include a file at build time | `scripts/embed-assets.sh` writes `src/assets.blood`, and the checks fail when it is out of date |
| No values set at link time | A release can't stamp its version the way `-ldflags -X` does | Left out. `version` prints what a plain Go build prints |
| Help and flags | The `cli` package prints its own help and expects GNU-style options, where `-name` isn't `--name` | Copied the parts of Go's `flag` that labrig's messages show |
| `trim` is ASCII only | Go also drops Unicode spaces | Wrote our own in `gotext` |
| Steps of a layer | Naming a service in a layer's setup is refused, and the message doesn't say what is allowed | Put the calls in plain functions |
| Layers in helpers | A test helper may not provide a layer that ships, only test layers | Provide it in the body of each test |
| Text that is only borrowed | Returning part of a computed text is refused until it is cloned | Cloned it |
| Linear values in generic types | A generic helper that might drop one is refused | Matched on it by hand |
| `try` around two kinds of failure | One `try` handles a single failure type | Nested them, or mapped one to the other first |
| Fixed arrays | A list literal is a fixed array unless its type says `Vec` | Wrote the type |
| File modes | There is no call to set the mode of a path | Set it on the open file, which is safer anyway |
| The linter and expected errors | An arm that turns "not found" into an empty value counts as swallowing an error, and fails the run | Returned an `Option`, or matched on the result. Six ignored errors stay as advice that doesn't fail |
| Building for other platforms | See [the comparison](comparison.md#other-platforms) | Built only for the host |
| No formatter | `blood fmt` isn't implemented | Kept to one style by hand |
| Slow builds after a small change | Changing one word in one text takes about 2 s, and archgraph measured 2.5 s. `--self-profile` shows most of that in `lib_llvm`, which compiles again although one function changed | Nothing. `blood check` answers most questions without a build |
| A second cache | `--db` moves the project's cache, but compiled code is also kept for the whole machine. That made a benchmark look fast | Set `BLOOD_CACHE_DIR` as well. It has to be outside any checkout |
| The cache outlives the checkout | Deleting a folder leaves its 90 to 190 MB in `~/.cache/blood`. 24 copies for trying faults left 2 GB | Gave each copy a cache beside it. The `origin` file of an entry names its folder |

Three bugs were ours and worth knowing, because the type system catches none of them. All were about
Ctrl-C, which Go hands to every child for you and Blood leaves to the program:

- Reading a child's errors in small waits also received the signal to stop, and dropped it. The
  comparison with Go found that.
- The repair looked for the signal only when the child was quiet, so Ctrl-C did nothing while an install
  kept printing. A reviewer found that, and the comparison has a case for it now.
- Nobody looked between two calls, so the next one still started and was ended right after. The same
  review found that, and a unit test covers it.
