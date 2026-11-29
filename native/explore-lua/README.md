# Bounded Explore Lua bridge

The `SCDDExploreLua` GDExtension (macOS, Windows x64, and an iOS arm64
framework for the bundled built-in packs only) embeds the official Lua 5.4.9
library. `source-lock.json` pins its archive and every vendored library file.
`lua.c` and `luac.c` (the executables), upstream build files and documentation
are not vendored. Unused OS/IO/package/debug/coroutine/UTF-8 libraries are not
linked. Lua's unmodified sources compile as C++ with exceptions: protected Lua
errors unwind C++ Godot value containers safely, including memory-limit errors.
No user-supplied bytecode is accepted. Godot Objects, Callables, userdata,
functions, pointers, cycles, mixed maps, sparse arrays, invalid UTF-8 and
nonfinite numeric data cannot cross the value boundary.

## Build

Use the exact official godot-cpp revision recorded in `source-lock.json` and
its template_release static libraries. `build_profile.json` enables
RefCounted, OS and Time. Prepare an isolated local checkout of the pinned
revision, regenerate its bindings with this profile and rebuild both macOS
universal and Windows x64 archives before invoking build.py. Older archives
built with RefCounted/OS do not contain Time and must not be reused. Keep the
shared binding checkout and its existing archives read-only. No geometry files change.

```sh
scons -C "$SCDD_GODOT_CPP" platform=macos target=template_release arch=universal macos_deployment_target=12.0 build_profile="$PWD/native/explore-lua/build_profile.json" -j4
scons -C "$SCDD_GODOT_CPP" platform=windows target=template_release arch=x86_64 use_mingw=yes build_profile="$PWD/native/explore-lua/build_profile.json" -j4
python3 native/explore-lua/build.py --godot-cpp "$SCDD_GODOT_CPP" --platform macos --platform windows
```

iOS: build the binding archive for the device and then the framework. It is
an unsigned arm64 `SCDDExploreLua.framework` (iOS 16.0), embedded by the
addon's export plugin like the geometry kernel. On iOS `ExploreLuaBridge`
runs only packs bundled in `res://explore_mods`; import and reload refuse
with `bundled_only` (downloaded code would fall under App Store Review
Guideline 2.5.2, bundled interpreted scripts do not).

```sh
scons -C "$SCDD_GODOT_CPP" platform=ios target=template_release arch=arm64 ios_min_version=16.0 build_profile="$PWD/native/explore-lua/build_profile.json" -j4
python3 native/explore-lua/build.py --godot-cpp "$SCDD_GODOT_CPP" --platform ios
```

Android (phones and standalone headsets): an arm64 shared library for API 29,
built with the Android NDK's clang and a static C++ runtime (it needs only the
system `libc`, `libm` and `libdl`), delivered to `lib/arm64-v8a` by the export
plugin. It shares the Android bindings archive with the geometry kernel.

```sh
scons -C "$SCDD_GODOT_CPP" platform=android target=template_release arch=arm64 android_api_level=29 ANDROID_HOME="$HOME/Library/Android/sdk" ndk_version=26.1.10909125 build_profile="$PWD/native/explore-lua/build_profile.json" -j4
python3 native/explore-lua/build.py --godot-cpp "$SCDD_GODOT_CPP" --platform android --android-ndk "$HOME/Library/Android/sdk/ndk/26.1.10909125"
```

`--platform` is repeatable. macOS uses Xcode clang and produces an unsigned
universal arm64/x86_64 dylib, deployment target 12.0. Windows uses the existing
MinGW-w64 compiler and produces an unsigned x86_64 DLL with static C++ runtime
and no PE timestamp. No compiler installation is performed. Run the explicit
binding rebuild commands above against the private checkout first; build.py
then uses those matching archives without invoking SCons. Generated bindings,
objects and caches stay private and are not release inputs.
Use `--api-check` for native conformance builds: it defines upstream
`LUA_USE_APICHECK` without changing vendor files, checking actual Lua C stack
contracts even if the physical stack allocation happens to have spare space.
Recursive value copies reserve their temporary slots with `luaL_checkstack`
inside protected calls; stack growth allocation failures follow normal
transactional memory-fault cleanup. The maximum-depth copied-context regression
must pass with this configuration as well as the ordinary build.
Private source prefixes are mapped out of compiled objects. Intermediate objects
and exact invocation records live in `build/` and are not release inputs.

## Lifecycle and timing contract

`start(source, modules, context, seed)` compiles entry and every `.lua` source
in the immutable filename-to-UTF-8-text snapshot, then executes the entry and
retains its handler table. A successful start also returns a copied `handlers`
array of the initial validated names (at most five: on_start, on_tick,
on_event, on_resume, on_stop). The host schedules only that fixed inventory;
adding a handler later does not subscribe it. **It does not call on_start.** The host initializes
only while loading or a suspended Mods panel owns input, then separately
`dispatch("on_start", {}, context, budget)`. Top-level execution receives the
same 20,000 instruction limit, native-work charges and time safety net described
below. Compilation has source and memory bounds and occurs outside tick
scheduling; neither its time nor its allocations are charged as execution. `require` uses precompiled closures only.

Native `dispatch(handler, payload, context, budget)` accepts `budget.instructions`
(default 20,000, clamped 0–20,000) and `budget.remaining_usec` (default 10,000,
clamped 0–10,000).

**Counted work is the limit.** It is identical on every machine, so a pack
that runs on one device runs on all of them. The instruction allowance counts
VM instructions (hooked at most every 200, and at the exact remaining
allowance) and is also charged for native work a few VM instructions can cause:

- 10 instructions per sandboxed `string`/`table`/`tostring`/`tonumber` call and
  40 per `api` call;
- 1 instruction per 8 bytes of bounded payload a native call validates or
  copies: library arguments and results, API arguments, a matched query-cache
  result, the value `state.get` returns, and the whole candidate progress table
  (up to 64 KiB) each `state.set` validates;
- 1 instruction per 512 bytes the VM allocates while the entry chunk or a
  handler runs. A concatenation is one VM instruction whatever its length; this
  bounds a callback to about 10 MiB of allocation. The allocation that
  exhausts the allowance is refused and the callback faults with
  `instruction_limit` (diagnostic `allocation allowance exhausted`). Host
  copies of the context and payload into the VM are not charged.

All of these fault with `instruction_limit`, reported with `instructions`
equal to the allowance. On an M4 Max the costliest runaway
callbacks found (API spam, 4 KiB string calls, megabyte concatenation,
`state.set`/`state.get` against a 60 KiB progress table) end in 0.1–1.4 ms of
thread CPU time; the bundled packs peak near 1,600 instructions per callback
and 2,000 for an entry chunk.

**Time is a safety net.** `remaining_usec` is the callback's own **thread
CPU** budget, measured from native method entry (so input validation and
copying count). A callback faults with `deadline` only when it has used that
much CPU time; the wall clock is read first, and the CPU clock only once at
least the budget has also passed in wall time, since a thread cannot use more
CPU than wall time. Wall time lost to preemption, a loaded machine, a
hypervisor or a suspended app is therefore never a fault on its own, and 10 ms
leaves a healthy callback (0.2 ms on a fast Mac) room for much slower
hardware. Hooks, native-call entry, `require`, handler entry after argument
copying and successful callback exit check it. CPU time comes from Mach
`thread_info` on Apple systems (microsecond steps; Rosetta 2 under-reports
`CLOCK_THREAD_CPUTIME_ID` for translated x86_64 code),
`CLOCK_THREAD_CPUTIME_ID` on other POSIX systems and `QueryThreadCycleTime`
on Windows, converted with a cycles-per-microsecond rate measured once
against the performance counter (the highest of four 1 ms spins;
`GetThreadTimes` advances in whole scheduler ticks and is not used). Only
where the thread CPU clock is unavailable does a **50 ms wall-time backstop**
from method entry apply instead. An explicit `remaining_usec: 0` always faults
with `deadline` before Lua runs.

The GDScript bridge accepts an **absolute Godot** `budget.deadline_usec` from
`Time.get_ticks_usec()`. It is the scheduler's admission window, not a running
limit: if it has already expired, the bridge returns `ok: true, deferred: true`
with empty output collections and zero counters, without entering or closing
the VM. Native retains the absolute deadline and rechecks it with the same
engine Time singleton after validated host-side copying, immediately before
protected callback entry, deferring the same way when the relative budget is
positive. Once Lua callback execution begins the absolute deadline is no longer
consulted; the shared window never shrinks a started callback's limits.
Native deferral reports actual VM memory/native elapsed; bridge-only
`bytes_used: 0` means no native sample was taken. The host keeps the callback
queued and performs no output/progress commit. Explicit relative
`remaining_usec: 0` still enters the native deadline fault path, even when an
absolute deadline is also supplied. Native requires all budget keys to be
supported integers. Fresh callback argument tables remain independent. A
deadline or instruction fault is terminal and the callback is never retried.
Initialization uses relative budgets only, synchronously under entry/panel
ownership; on_start cannot take the absolute pre-entry deferral path.
The host scheduler owns the 1.5 ms tick admission window: it starts a callback
only while at least 400 µs of it remain, passes the session's remaining
instructions and the window as `deadline_usec`, sums native instruction counts
and owns the 100,000-instruction aggregate tick limit (native-work charges
included). Because the window only admits, one tick can run past it by at most
the last admitted callback. Successful
callbacks conservatively charge the unfinished hook quantum (at most 200
instructions), so short callbacks cannot evade aggregate accounting. The native
budget never extends a smaller allowance. Native-only tests use relative budgets;
preemption tests stop and resume the test process from a helper process.

`dispatch` calls lifecycle handlers with `(api, copied_context, copied_context)`;
`on_event` receives `(api, copied_event, copied_context)`. Authors need only the
first two arguments. Handlers return nil; any other return faults. Normal
`on_stop` exposes only log and progress operations and closes the VM. Fault
cleanup closes directly without invoking on_stop. `close()` is idempotent.
The native bridge allows at most eight live VMs and 8 MiB allocated per VM.

All replies contain `{ok, fault, commands, progress_writes, logs, instructions,
elapsed_usec, bytes_used}`; faults also have `diagnostic`. Faults discard all
three output collections before closing. Source diagnostics name only validated
package-relative chunks (`main.lua` for the entry), never local source paths.
Typical fault codes: `instruction_limit`, `deadline`, `memory_limit`,
`script_error`, `invalid_input`, `invalid_modules`, `invalid_handler`, `closed`,
`vm_limit`. The bridge reports `unavailable` for unsupported/missing libraries,
with no interpreter fallback or parse-time native class dependency.

## Copied context and API

`context.owner` must be a string and `context.generation` an integer, fixed for
that VM. Ordinary context fields are JSON-safe and share one 8 KiB envelope.
`context.progress` is a map <=64 KiB; `context.queries` is a <=64 KiB cache map.
Each input is validated before deep-copying. Depth is at most 8; ordinary
payloads have at most 1,024 nested entries and individual strings at most 4 KiB.
The two larger context envelopes allow 16,384 total entries, retaining the
1,024-member per-container limit. Bounds conservatively include JSON syntax
and numeric space; they may reject a value close to the byte ceiling.

See `api_v1.lua` for every positional binding, named command argument map,
cache lookup, timer/state shape, and lifecycle example contract. No API reads
Godot scene objects or writes Simulation. Owner and generation come from the
host's initial context, regardless of similarly named script options.
Commands are copied and buffered until callback success; the host validates
semantic fields and handles before executing them. Queries with no matching
cached answer queue a request and return pending. State writes form a map of
key-to-value replacements for the host progress adapter to apply only after callback success.
Lua empty tables decode as maps; contiguous 1-based integer tables decode as
arrays. A missing optional argument is omitted from the named args map.

## Verification

`game/tests/test_explore_mod_lua.gd` requires native availability and never skips
conformance. Run through `tools/run_tests.py` in its isolated project. Runtime
acceptance requires both macOS architectures; a Windows cross-build is not
Windows runtime acceptance. An unavailable-runtime acceptance process must
start without the library (a class already loaded in-process stays available).
The plugin bundles only supported desktop binaries and always includes Lua's
license. Third-party notices in game include the same full upstream license.

Native reply accounting includes `invalid_calls` (0–33, saturated, per dispatch)
for argument rejections that return before command buffering. Host semantic
`invalid_argument` completions join a rolling active-second window; the 33rd
invalid call disables the owner. Ordinary unavailable gestures and unreachable
or resource-limited requests do not count as malformed commands.

Host-only numeric timing fields split boundary validation, context copy, Lua
argument copy, payload copy and invocation. `thread_cpu_usec` uses the same
clock as CPU enforcement on every platform; -1 denotes unavailable
measurement. Timing fields are diagnostic, never an admission exemption or
fault retry.


## Development tests

From the repository root, verify the source-lock and strict test-runner contracts:

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m pytest -p no:cacheprovider tools/tests/test_explore_lua_source_lock.py tools/tests/test_run_tests.py
GODOT="$SCDD_GODOT" python3 tools/run_tests.py test_explore_mod_lua.gd test_explore_mod_scheduler.gd test_explore_mod_routine.gd
```

The runner creates an isolated project and unique user-data directory, imports
the project, and rejects engine, script or resource diagnostics even with a
zero exit status. Use `TEST_LOG_DIR` to retain logs. Native conformance includes
instruction/deadline/memory faults, forbidden operations, module isolation,
copied data, invalid input, transactional output discard and VM cleanup.
The other `test_explore_mod_` suites cover the host integration and examples.

Verify the ordinary and `--api-check` builds, both macOS architectures, and actual
Windows execution. Cross-compilation is build evidence only. Check ordinary
Explore with an unavailable runtime in a fresh process: an already loaded native
class cannot become unavailable by deleting a library during that process.
