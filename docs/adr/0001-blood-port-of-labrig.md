# Copy labrig in Blood as an experiment

- Date: 2026-12-27
- Status: accepted by Vincent
- Review by: 2027-06-27, or the first Blood release that breaks this build

## Context

The default for a new command-line tool is Go, and labrig is one. archgraph showed that Blood works
for a program that only reads files. It didn't show how Blood does with child processes, signals,
locks and terminals, or how it compares with Go on the same job.

## Decision

Copy labrig at commit b3b4158 in Blood, in a private repository of its own. Compare size, build time,
run time and how well each language keeps side effects apart.

Update (2026-12-28): Vincent approved making this repository public after a full secret and privacy
sweep; it still publishes no releases, and `Canepro/labrig` remains the real CLI.

Stack deviation: Blood over Go, because the comparison is the purpose. Nothing depends on this copy,
and labrig itself doesn't change.

The copy keeps labrig's behaviour down to the wording of errors. That makes the comparison
mechanical: `scripts/parity.sh` runs both programs on the same input and compares what they do.

## Limits

The checks run against a stand-in for labctl. No playground was started, equipped or destroyed, so
this copy has never been used on a real one.

Drop the repository when the comparison has served its purpose. Nothing needs to be moved first.
