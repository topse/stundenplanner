# Bugs and improvements

## Solver worker: wasm-before-JS candidate order is a guess, not a measurement

`_candidates` in [solver_worker_host_web.dart](lib/planner/solver_worker_host_web.dart) probes the wasm worker before the dart2js one. The only speed comparison ever taken (under Node, on a full solve) had **dart2js ~20 % faster** — the opposite of that order. Node's WasmGC is not Chrome's, so it was left as a default rather than acted on.

Both candidates are verified working in a real browser, but only on an instance too small to time (~15 ms either way), so the order is still unmeasured. If web solver throughput ever matters: benchmark both on a realistic-size problem in Chrome — temporarily rename `web/solver_worker_wasm.js` so it 404s and the host falls through to JS — and flip the two-entry list if JS wins.

# Features

## Abteilungen
In the same way as Fäche, Räume and so on we need Abteilungen. They have a name and a primary Color. Teachers and classes can be designated to exactly zero or one abteilungen, which does not mean that there are overlaps: teacher from abteilung a can still teach in a class from abteilung b, but we have a Abteilungen give us a new grouping mechanism for keeping clear view of classes and teachers. We use that for filtering views and default ordering The class and teacher view. Reordering in the class and teacher view is only possible within the same Abteilung. Make a visible gap somehow between abteilungen in the wall. Create spanned headline over the columns with the abteilungs headline. Teachers or classes not having an own color (check if dialogs allow to reset color to null) will inherit the Abteilungs-Color.

Your working steps:
1. create a detail analysis of the feature and check what meaningful aspects I have missed. I may have missed out some aspects that follow from the idea itself, for example all kinds of filters should then take care of Abteilungen too. That includes dialogs where classes or teachers are selected: should be able to select all by abteilung. And changes in the wall, for example creating a super-headline which then contains all classes by Abteilung and reorderin can only take place within the Abteilung. But of course Abteilungen itself can be reordered. This is at least Helpful for class and teacher mode of the wall. What else may I have missed?
2. plan the implementation
3. implement it
4. implement and execute tests
