// Module-worker bootstrap for the **dart2wasm** build of the solver worker.
//
// Loaded by `lib/planner/solver_worker_host_web.dart` as the preferred
// candidate (`new Worker(url, {type: 'module'})`). It exists because a dart2wasm
// program isn't a script you can run directly: the compiler emits a `.wasm`
// module plus a `.mjs` loader, and something has to import the loader,
// instantiate the module, and invoke `main`.
//
// Preferring wasm here matters. With the whole search moved into workers, the
// main thread no longer solves at all — so JS-speed workers would hand back
// most of the constant-factor win that compiling the app to WasM bought.
//
// If this file's imports fail (no wasm build present, or a browser without
// WasmGC), the worker never sends its ready handshake, the host's probe times
// out, and it falls through to the dart2js `solver_worker.js` candidate.
//
// Built by `tool/build_solver_worker.sh` — see that script for the commands
// that produce `solver_worker.wasm` / `solver_worker.mjs`.

import { compileStreaming } from './solver_worker.mjs';

const compiled = await compileStreaming(fetch('./solver_worker.wasm'));
const instantiated = await compiled.instantiate({});
// Runs `main()` in tool/solver_worker.dart, which installs the message handler
// and posts the ready handshake. Messages the host sent in the meantime are
// queued by the browser and delivered once the handler is attached.
await instantiated.invokeMain();
