# Working on labrig-blood

This is an experiment that copies [Canepro/labrig](https://github.com/Canepro/labrig) in Blood. Read
[README.md](README.md) first.

## Boundaries

- Never change Canepro/labrig from here. The comparison builds it from the public module at a fixed
  commit, in `scripts/reference.sh`.
- Never run this program or its tests against the real `labctl`. Use `tests/stub/labctl` through
  `LABRIG_LABCTL_BIN` with an empty environment, the way `scripts/parity.sh` does. A real call can
  start or destroy a paid playground.
- Keep the repository private and publish no releases.

## Before you push

Run `scripts/check.sh`. It is exactly what CI runs: shellcheck, the generated assets, the file each
effect belongs to, `blood check`, `blood lint`, the unit tests, a release build and the comparison
with Go. `blood lint` prints six pieces of advice about ignored errors. Each is on purpose and has its
reason in a comment beside it.

Blood's reference is on disk in `~/.blood/default/share/skill/`. Start with `SKILL.md` and
`references/traps.md`, then [the field notes](docs/blood-field-notes.md).

## Layout

| File in `src/` | Job |
| --- | --- |
| `main` | Plugs in the real layers |
| `cli` | Commands, flags and everything printed |
| `labctl` | What labctl is asked, and the service it is asked through |
| `process` | Starts labctl |
| `disk` | The mise config, the launch lock and the look for portable Windows tools |
| `pause` | Waiting that a signal can end |
| `session` | Reads labctl's list and picks a session. Pure |
| `profiles` | Tool profiles and the mise config text. Pure |
| `script` | The scripts sent to a playground and their report. Pure |
| `setup`, `shellinit` | The setup plan and the shell aliases. Pure |
| `flags`, `gotext` | Go's flag parsing and text helpers, which the messages depend on. Pure |
| `fault` | The error type and Go's wording of system errors |
| `assets` | Generated from `assets/` by `scripts/embed-assets.sh` |

## Changing it

- A change in behaviour needs a case in `scripts/parity.sh`. `same` expects both programs to agree.
  `reworded` is for a list that both refuse in different words, as [the comparison](docs/comparison.md)
  says. It fails when anything else differs, and when nothing does.
- `assets/bootstrap.sh`, `aliases.sh` and `aliases.ps1` are labrig's own files. Don't edit them here.
- The files in `tests/golden/` were printed by Go's `FormatPlan`, because this host can't run a
  Windows build. Don't write them by hand.
- To try something on a copy, such as a deliberate fault, set `BLOOD_CACHE_DIR` to a folder beside the
  copy and delete the two together. Otherwise each copy leaves up to 190 MB in `~/.cache/blood` that
  stays after the copy is gone.
- Before you publish a build time, compare it with the ones in
  [archgraph's notes](https://github.com/Canepro/archgraph/blob/main/docs/blood-field-notes.md). Runs
  that fall into two groups aren't noise. `--self-profile` shows what each one did.
- For a new Blood release, change `toolchain` in `package.blood` and the checksums in
  `toolchain.sha256`, run `scripts/install-blood.sh`, then `scripts/check.sh`.
