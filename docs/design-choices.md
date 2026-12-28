# Design choices the brief left open

| Choice | Instead of | Why |
| --- | --- | --- |
| Match Go down to the wording of errors | Keeping only the meaning | It lets a script judge the match, with no opinion involved |
| Copy the parts of Go's flag parsing and text tools that show | Using Blood's `cli` package | That package prints different help and reads flags differently |
| One service for labctl with a single call that takes arguments | One operation for each labctl command | A single place starts programs, and tests see the exact arguments |
| A service of its own for waiting and signals | Letting a signal end the program | labrig has to stop labctl first and say what state is left |
| Use the same lock file as Go | A lock of its own | The two programs then can't pass the slot limit together |
| Keep the program's name and `dev` version | Calling it `labrig-blood` | Every message and help text would differ for no reason |
| Fail loudly at the Windows `PATH` step | Skipping it or porting it untested | No Windows machine was available to test it on |
| Keep the check and equip scripts as shell files with marks to fill in | Building them from pieces of text | shellcheck can read them |
| One package, with a search that ties effects to files | A package for each effect, or a service for files like the one for labctl | More structure than 2,000 lines need. Either would let the compiler do what the search does |
| Build the Go program from the public module at a fixed commit | Using a checkout of labrig | The comparison can't touch labrig and gives the same result on any machine |
| Write the comparison in bash | Writing it in Go or Blood | It is mostly starting programs and comparing files |
| Check the exact differences in JSON errors and closed pipes | Skipping those cases or inheriting the shell's signal setting | A new error or an extra launch request fails the comparison |
| Refuse a list with one unreadable event, as Go does | Reading only the last event, the one that counts | A list that is partly unreadable shouldn't free a slot |
| Measure builds from empty caches, with processor time | Wall time with the machine's cache | Earlier runs of the benchmark made Blood look faster than it is |
| Take the Windows plan from Go's own output | Writing the expected text by hand | A mistake in reading the Go code would be in both |
| Leave six ignored errors with a comment each | Handling them so that the linter is silent | Nothing useful could be done with those errors |
| Test on the worker only | Testing on a real playground | The brief ruled playgrounds out |
