# Performance benchmarks: fldtk vs. FLTK

Informal, reproducible timing comparisons between this port and real FLTK
FLTK, built from a local FLTK checkout. These are
not a rigorous benchmark suite -- just concrete numbers gathered while
investigating specific, observed behavior, kept here so they're not lost and
can be redone later (see "Future work" below).

The repaint benchmark, "Repaint benchmark: `valuators`" below, is the one
to use for drawing speed: both programs draw the same window, and the
section lists the machine, the builds and the changes made to FLTK's
program, so that anyone can repeat it.

**Build config for the `tree-as-container` numbers**: `dmd`, no `-O`, no
`-release` -- a plain debug build of `libfldtk.so` (array bounds checks,
contracts, and asserts all still enabled) linked against FLTK's own
default CMake `Release`-configured build. This is *not* an apples-to-apples
optimization-level comparison yet; see "Future work."

## Methodology

This section applies to `tree-as-container`; the repaint benchmark runs
on the real desktop and is timed with `time` (see its own section).

Every timing here was taken against a headless `Xvfb` virtual display (`Xvfb
:99 -screen 0 1024x768x24`), not the real desktop session: a program is
launched against a fully isolated headless display with zero interaction,
purely to observe its own timing/exit behavior, so nothing ever drives the
real mouse or keyboard.

Two different measurement techniques were needed:

- **Wall-clock / CPU time to first window**: launch the program in the
  background, poll (read-only `xwininfo -root -tree`, no synthetic input)
  until a window with the expected title appears, then send `SIGTERM`
  immediately. Wall time is measured from process launch to the window
  appearing; CPU `user`/`sys` time is read from `/proc/<pid>/stat` right
  before the kill signal. `SIGTERM` does not run druntime's normal shutdown
  path, so this technique cannot report GC profiling stats -- only raw
  timing.
- **GC profiling** (collection count/total time): needs the process to reach
  a *normal* exit, since druntime's `--DRT-gcopt=profile:1` summary prints
  from its own termination hook, which `SIGTERM` (and even `core.stdc.exit()`,
  which bypasses druntime's own runtime-termination path the same way)
  skips entirely. For this, a scratch-only copy of the sample had a
  `fl.addTimeout(0.2, () { win.hide(); });` line added right after
  `win.show()`, so the program drives its own clean shutdown through the
  ordinary `Window.hide()` path and `main()` returns normally. This variant
  is not committed anywhere -- it exists only to get real profiler numbers
  and was discarded after use.

## `tree-as-container` (`source/examples/tree_as_container.d`, FLTK
`examples/tree-as-container.cxx`)

Builds an `Fl_Tree`/`Tree` containing 20,000 rows x 5 `Fl_Input`/`Input`
fields each (100,000 input widgets total, `MAX_ROWS`/`MAX_FIELDS` in the
FLTK source) -- a single large, allocation-heavy burst of long-lived
widget construction, all before the window is ever shown.

### Time to first window appearance

| Build | time to window | user CPU | sys CPU |
|---|---|---|---|
| fldtk, `--DRT-gcopt=disable:1` (GC collection off) | 6.9 - 7.0s | 6.2 - 6.4s | 0.6 - 0.7s |
| fldtk, default GC (parallel marking on) | 10.85s | 17.83s | 0.14s |
| fldtk, `--DRT-gcopt=parallel:0` (marking single-threaded) | 12.99s | 12.94s | 0.03s |
| real FLTK (C++, manual memory management) | 14.20s | 14.13s | 0.05s |

`user` exceeding wall-clock time means genuine multi-core work, not a
measurement artifact -- druntime's default GC supports parallel heap marking
(`core.cpuid.threadsPerCPU - 1` worker threads by default) and this workload
triggers it. With parallel marking forced off, fldtk's `user` time collapses
back to match wall time almost exactly, i.e. genuinely single-threaded,
directly confirming parallel marking (not anything in fldtk's own code) as
the source of the multi-core usage in the default row.

### GC collection profile (`--DRT-gcopt=profile:1`, self-terminating scratch
variant -- see Methodology)

| GC mode | collections | total GC time | mark time | heap at exit |
|---|---|---|---|---|
| default (parallel marking) | 430 | 2975ms | 2901ms | 70 MB |
| `parallel:0` | 430 | 5249ms | 5185ms | 70 MB |
| `disable:1` | 1 | 20ms | 19ms | 1739 MB |

**Interpretation**: this is not a bug, and the cost is not really "GC
overhead" in the generic sense people usually mean by that -- it's specific
to D's *default* GC being non-generational and conservative. A
non-generational collector cannot cheaply rescan just what's allocated since
the last pass; every collection is a full heap walk. This workload allocates
~100,000 objects that are (almost) all genuinely live UI state, not garbage
-- exactly the access pattern generational collectors exist to make cheap
(scan a small young generation, promote long-lived survivors instead of
rescanning them forever) and that a non-generational collector handles at
close to its worst case: `heapSizeFactor`'s default 2x-growth trigger fired
430 separate times as the tree grew, and each of those 430 passes re-walked
a larger set of objects that were already confirmed live in every prior
pass. The *single* shutdown-time collection (present in all three rows, via
druntime's default `cleanup:collect` termination behavior) took only ~20ms
even over the full ~1.7GB `disable:1` heap in one pass -- so a full scan
itself is cheap; doing it 430 times is what's expensive.

Disabling collection entirely is a genuine win here on speed (both the
fastest wall-clock time to window *and* the only row where `user` CPU time
comes in **below** wall-clock time, i.e. real idle time rather than
saturated computation) but is a real time/memory trade, not a free lunch:
heap size at exit balloons to 1739 MB vs. 70 MB with collection left on,
since nothing is ever reclaimed. Appropriate for a short-lived burst-then-
mostly-static-UI construction phase like this one; not a blanket
recommendation to disable collection for the lifetime of a long-running,
continuously-allocating app.

## dmd and LDC

Measured on Linux (X11) with dmd 2.112 and LDC 1.41 (`ldc` package),
single runs of `time` on the real desktop, not under Xvfb. See
`BUILDING.md`, "Choosing the compiler", for the build
commands.

**Running `tree_as_container`** (120,000 widgets built at startup; the
window was closed as soon as it appeared, so elapsed time includes that
moment, CPU time doesn't):

| Build | Elapsed | CPU (`user`) |
|---|---|---|
| dmd, debug | 5.9 s | 37.7 s |
| LDC, `-O -release -inline` | 3.1 s | 22.5 s |

The large CPU figures are mostly druntime's garbage collector marking in
parallel on 16 cores. Programs that mostly wait for input feel the same
in both builds.

**Building**:

| What | dmd, debug | LDC, debug | LDC, optimized |
|---|---|---|---|
| The library, `dub build --force` (~200 modules) | 1.8 s | 5.8 s | 26 s |
| All 162 demo programs, `buildsamples.d --force`, library already built | 1 min 4 s | 1 min 25 s | -- |

For the demo programs the difference is small because each one is a
small program compiled on its own: linking it and starting the compiler
for it take most of the time, the same for both compilers.

## Repaint benchmark: `valuators`

Measures drawing speed: the window of `source/test/valuators.fl`, about 40
valuators, buttons and a terminal at 620x640, repainted from scratch N
times. FLTK's own `test/valuators.fl` builds the same window, so the same
loop in both programs gives a one-to-one comparison. A widget's label is
sometimes a little different in the two (`Slider` against `Fl_Slider`);
the widgets, sizes and colours are the same.

`--benchmark=N` makes either program show its window, wait until it is on
the screen, then N times mark the whole window for redrawing and draw it
(`win.redraw(); fl.flush();`, in FLTK `win->redraw(); Fl::flush();`), and
quit without entering the event loop. During the loop the `ValueOutput`
box is titled "Benchmark" and shows the number of the pass, so the window
visibly changes. The window is a `DoubleWindow`, so
every pass draws all widgets into the back buffer and copies it to the
screen. The FLTK program is `benchmarks/valuators-fltk.fl`, a copy of
FLTK's `test/valuators.fl` with the same switch added in C++; the
changes are listed in full under "Changes to FLTK's `test/valuators.fl`"
below.

`--benchmark=N` is a permanent option of fldtk's `valuators` program, so
the benchmark can be repeated after any change to the drawing code.
Without the option the program is the ordinary demo.

Building both, from the fldtk root:

```
rdmd buildsamples.d test valuators

FLTK=~/Repositories/fltk/build
(cd build && $FLTK/bin/fluid -c -o valuators-fltk.cxx -h valuators-fltk.h ../benchmarks/valuators-fltk.fl)
g++ -O2 -o build/valuators-fltk build/valuators-fltk.cxx $($FLTK/fltk-config --cxxflags --ldflags)
```

`build/valuators-fltk` draws with Cairo and Pango, as
`~/Repositories/fltk/build` does. For FLTK's Xlib/Xft drawing, link the
same `.cxx` against `~/Repositories/fltk/buildnocairo`, configured with
`-DFLTK_GRAPHICS_CAIRO=OFF -DFLTK_USE_PANGO=OFF -DFLTK_BACKEND_WAYLAND=OFF`
(with Wayland on, FLTK's CMake turns Cairo back on):

```
FLTK=~/Repositories/fltk/buildnocairo
g++ -O2 -o build/valuators-fltk-nocairo build/valuators-fltk.cxx $($FLTK/fltk-config --cxxflags --ldflags)
```

Running:

```
time FLDTK_BACKEND=x11 FLDTK_GRAPHICS=cairo build/valuators --benchmark=1000
time FLTK_BACKEND=x11 build/valuators-fltk --benchmark=1000
```

Things that decide whether the two numbers compare:

- **One backend for both.** Both run on X11 here (`FLDTK_BACKEND`,
  `FLTK_BACKEND`). Under Wayland a window draws a new frame only when the
  compositor asks for one, so the loop would measure the screen's refresh
  rate, not drawing.
- **One graphics driver for both.** Compare `build/valuators-fltk` with
  fldtk under `FLDTK_GRAPHICS=cairo`, and `build/valuators-fltk-nocairo`
  with fldtk under any other value of `FLDTK_GRAPHICS` (Xlib/Xft). The
  `Graphics` preference of `fldtk-options` applies when the variable is
  not set.
- **One optimization level for both.** `~/Repositories/fltk/build` is a
  `Debug` build and `buildnocairo` has no build type, so neither library
  is optimized (only the small program is `-O2`); a dmd-built
  `libfldtk.so` is not optimized either. An optimized fldtk, built with
  LDC into `build/release/` against `build/release/libfldtk-release.so`
  (`BUILDING.md`, "Choosing the compiler"):

  ```
  DC=ldc2 rdmd buildsamples.d --release test valuators
  time FLDTK_BACKEND=x11 FLDTK_GRAPHICS=cairo build/release/valuators --benchmark=10000
  ```

  The optimized FLTK libraries are `~/Repositories/fltk/buildrelease`
  (configured as `build`) and `buildreleasenocairo` (as `buildnocairo`),
  both with `-DCMAKE_BUILD_TYPE=Release`; only the `fltk` target is
  needed (`make -C buildrelease fltk`):

  ```
  FLTK=~/Repositories/fltk/buildrelease
  g++ -O2 -o build/valuators-fltk-release build/valuators-fltk.cxx $($FLTK/fltk-config --cxxflags --ldflags)
  FLTK=~/Repositories/fltk/buildreleasenocairo
  g++ -O2 -o build/valuators-fltk-release-nocairo build/valuators-fltk.cxx $($FLTK/fltk-config --cxxflags --ldflags)
  ```
- **Start small.** Try `--benchmark=1000` first and scale N from that
  time; at a few milliseconds a pass, 100,000 passes take minutes and
  1,000,000 hours.
- `time`'s `real` counts the X server's work as well as the program's: the
  program waits whenever its queue of drawing requests to the server is
  full. `user` and `sys` count the program alone.

### Test machine

| | |
|---|---|
| Computer | Dell desktop, 16 GB RAM |
| CPU | Intel Core i7-11700 (Rocket Lake), 8 cores, 16 threads, 2.5 GHz base, 4.9 GHz boost; `powersave` governor, `balanced` platform profile |
| Graphics | Intel UHD Graphics 750 (Rocket Lake GT1, on the CPU), kernel driver `i915` |
| Screen | one 1920x1080 monitor at 60 Hz, DisplayPort |
| System | Ubuntu 26.04 LTS, Linux 7.0.0-38-generic |
| X server | Xorg 21.1.22 (`xserver-xorg-core`), started with `startx`; `modesetting` driver with glamor acceleration (OpenGL 4.6, Mesa 26.0.3, `iris`) |
| Desktop | fvwm 2.7.0, no compositor |
| Libraries | Cairo 1.18.4, Pango 1.57.0, HarfBuzz 12.3.2, pixman 0.46.4, libX11 1.8.13, Xft 2.3.6 |
| Compilers | dmd 2.112.0, LDC 1.41.0, g++ 15.2.0 |
| FLTK | 1.5.0, `master` at commit `3a049d826` |

The X server draws with the GPU through glamor, so the graphics driver
and Mesa version matter as much as the CPU: with another GPU or driver
the X server's share of the time changes, and with it `real`. A pass
takes well under a frame at 60 Hz (10,000 passes in about 6 s are some
1,700 passes a second): on X11 drawing requests do not wait for the
screen's refresh.

### Results

10,000 passes, timed with `time`, on Linux (Xorg) in the real
desktop session, on the machine above. Rows without "LDC" or "Release"
are not optimized: fldtk is a plain dmd debug build (no `-O`, `-release`
or `-inline`, with bounds checks and asserts on), and FLTK's libraries
are its `Debug` and untyped builds, though FLTK's benchmark program
itself is always built with `-O2` (see above). The two FLTK Xlib/Xft rows are the mean
of four runs, alternating the two programs; the others are single runs.
Repeated runs of one program differ by less than 1%.

| Program | Drawing | real | user | sys |
|---|---|---|---|---|
| fldtk, `FLDTK_BACKEND=x11 FLDTK_GRAPHICS=xlib` | Xlib/Xft | 5.8 s | 2.6 s | 0.12 s |
| FLTK, `valuators-fltk-nocairo` | Xlib/Xft | 6.9 s | 2.4 s | 0.11 s |
| fldtk, `FLDTK_BACKEND=x11 FLDTK_GRAPHICS=cairo` | Cairo/Pango | 21.7 s | 18.7 s | 0.35 s |
| FLTK, `FLTK_BACKEND=x11 valuators-fltk` | Cairo/Pango | 20.1 s | 17.5 s | 0.14 s |
| fldtk, LDC optimized, `FLDTK_GRAPHICS=xlib` | Xlib/Xft | 5.7 s | 1.5 s | 0.12 s |
| fldtk, LDC optimized, `FLDTK_GRAPHICS=cairo` | Cairo/Pango | 20.0 s | 16.1 s | 0.27 s |
| FLTK Release, `valuators-fltk-release-nocairo` | Xlib/Xft | 6.8 s | 1.4 s | 0.19 s |
| FLTK Release, `FLTK_BACKEND=x11 valuators-fltk-release` | Cairo/Pango | 19.7 s | 16.3 s | 0.31 s |

With either renderer fldtk's own CPU time (`user`) is within about 10% of
FLTK's, with fldtk a dmd debug build. With Xlib/Xft fldtk finishes first,
as FLTK spends more of its run waiting for the X server; with Cairo/Pango
fldtk takes about 8% longer. In both toolkits the program draws the next
frame while the X server is still drawing the last one, so `real` is
less than `user` plus the server's time. Either toolkit is three to four
times faster with Xlib/Xft than with Cairo/Pango.

Optimizing fldtk (the LDC rows) cuts its own CPU time but hardly the
elapsed time. With Xlib/Xft the X server sets the pace: the program
already waits for it more than half of each pass. With Cairo/Pango most
of the CPU time is spent inside Cairo, Pango and HarfBuzz, which are
already optimized C libraries; fldtk's own code was about 14% of it in
`perf`. The same holds for FLTK: its Release rows lower its CPU time,
not its elapsed time. Optimized, the two toolkits use the same CPU time
with either renderer and take the same time with Cairo/Pango. With
Xlib/Xft fldtk finishes about 15% sooner: for the same window, the X
server spends about 25% more CPU cycles on FLTK's requests than on
fldtk's (`perf record -p $(pidof Xorg)` during each run). The server's
profile has the same shape for both, two thirds of it in Mesa's
glamor rendering, so FLTK sends more of the same kind of work rather
than more expensive requests.

### Where the time goes

Profiles of both programs and of the X server, taken with `perf` during
10,000-pass runs:

- **The X server sets the pace with Xlib/Xft.** The program waits for
  it more than half of every pass; two thirds of the server's time goes
  to Mesa (glamor), the rest to Xorg itself.
- **Cairo, Pango and HarfBuzz set the pace with Cairo/Pango.** Measuring
  and drawing label text takes most of it, in both toolkits.
  fldtk's own code is about 14% of the program's CPU time.
- **The garbage collector costs next to nothing.** A 10,000-pass run
  does 163 collections taking 29 ms in all
  (`--DRT-gcopt=profile:1`), and turning parallel marking or collection
  off does not change the time.
- **No reply waits per pass.** A request that waits for the X server's
  answer (such as `XGetGeometry`) stops the program until the server has
  drawn everything before it, so the two no longer work at the same
  time. fldtk's repaint path waits for no more replies than FLTK's
  (counted with `strace -c`).

Running `perf` as an ordinary user needs
`sudo sysctl kernel.perf_event_paranoid=1` (set it back afterwards);
under `sudo perf` the program does not find `libphobos2.so`, because
`sudo` drops `LD_LIBRARY_PATH`. For example:

```
perf record -g -o build/perf-fldtk-xlib.data -- env FLDTK_BACKEND=x11 FLDTK_GRAPHICS=xlib build/valuators --benchmark=10000
perf record -g -o build/perf-xorg-fldtk-xlib.data -p $(pidof Xorg) &   # stop with kill -INT after the run
perf report -i build/perf-fldtk-xlib.data --no-children --sort dso,sym
```

### Themes

The same benchmark with a theme (`fl.theme`), which draws every box as a
cached, antialiased tile with gradients, shadows and rounded corners,
blended over what is behind it. 10,000 passes, single runs, on the
machine above, fldtk a dmd debug build, on X11, with each of fldtk's two
X11 renderers:

```
time FLDTK_BACKEND=x11 FLDTK_GRAPHICS=xlib build/valuators -theme none --benchmark=10000
time FLDTK_BACKEND=x11 FLDTK_GRAPHICS=xlib build/valuators -theme modern --benchmark=10000
time FLDTK_BACKEND=x11 FLDTK_GRAPHICS=xlib build/valuators -theme gold --benchmark=10000
```

and the same three with `FLDTK_GRAPHICS=cairo`.

| Drawing | Theme | real | user | sys | real per pass |
|---|---|---|---|---|---|
| Xlib/Xft | none | 5.8 s | 2.6 s | 0.12 s | 0.58 ms |
| Xlib/Xft | modern | 18.0 s | 11.6 s | 1.30 s | 1.8 ms |
| Xlib/Xft | gold (every effect a theme offers) | 18.7 s | 13.3 s | 1.43 s | 1.9 ms |
| Cairo/Pango | none | 21.7 s | 18.8 s | 0.32 s | 2.2 ms |
| Cairo/Pango | modern | 32.2 s | 31.6 s | 1.38 s | 3.2 ms |
| Cairo/Pango | gold | 37.8 s | 34.0 s | 1.31 s | 3.8 ms |

The runs without a theme match the rows of the results above. With
Xlib/Xft the tiles are blended on the X server with RENDER
(`fl.xrender`); a theme makes a pass about three times as long, and a
themed window drawn with Xlib/Xft is still faster than an unthemed one
drawn with Cairo/Pango.

Without RENDER (an X server lacking the extension, or `renderUsable()`
in `fl.draw` made to return false), fldtk blends each tile by reading
the window back with `XGetImage`, blending and writing it again. The
same run with Modern then takes 24 min 38 s (real; user 1 min 39 s,
sys 41 s), about 80 times as long: every read waits for the X server
to finish all drawing before it, some 40 times a pass, so the program
spends nearly all of the run waiting. With Cairo/Pango, Modern adds about half to a
pass and gold about three quarters, nearly all of it the program's own
CPU time (`user`). Each box is rendered once and then taken from the
cache, so with either renderer that time goes mostly into putting the
cached tiles on the window (not yet confirmed with `perf`); with Xlib/Xft
each tile's pixels are sent to the X server on every draw. A
3,000-pass run with gold and Cairo/Pango takes 11.4 s, the same time per
pass.

### Changes to FLTK's `test/valuators.fl`

`benchmarks/valuators-fltk.fl` is FLTK's `test/valuators.fl` (last
changed in FLTK commit `86b9df01e`) with these changes: a comment with the build
commands, two `#include`s, names for the window, the `Fl_Value_Output`
group and the `Fl_Value_Output`, a code
block before the window reads and removes `--benchmark=N` from the
arguments (otherwise `Fl::args` would reject it), and a code block after
the window runs the loop. Without `--benchmark` the program is FLTK's
demo unchanged. Apply it in an FLTK checkout with `patch -p0` from the
`test` directory's parent, or compare the two files with
`diff -u test/valuators.fl .../benchmarks/valuators-fltk.fl`:

```diff
--- test/valuators.fl
+++ benchmarks/valuators-fltk.fl
@@ -3,9 +3,31 @@
 header_name {.h}
 code_name {.cxx}
 include_guard {}
+comment {FLTK's test/valuators.fl with a --benchmark=N switch, the FLTK side of
+fldtk's repaint benchmark (docs/BENCHMARKS.md). Build from the fldtk root:
+
+  FLTK=~/Repositories/fltk/build
+  (cd build && $FLTK/bin/fluid -c -o valuators-fltk.cxx -h valuators-fltk.h ../benchmarks/valuators-fltk.fl)
+  g++ -O2 -o build/valuators-fltk build/valuators-fltk.cxx $($FLTK/fltk-config --cxxflags --ldflags)
+
+Run: time FLTK_BACKEND=x11 build/valuators-fltk --benchmark=1000} {in_source not_in_header
+}
+decl {\#include <string.h>} {private local
+}
+decl {\#include <stdlib.h>} {private local
+}
 Function {} {open
 } {
-  Fl_Window {} {
+  code {// --benchmark=N: repaint the whole window N times, then quit.
+int benchmark_loops = 0;
+for (int i = 1; i < argc; i++)
+  if (!strncmp(argv[i], "--benchmark=", 12)) {
+    benchmark_loops = atoi(argv[i] + 12);
+    for (int j = i; j < argc; j++) argv[j] = argv[j + 1];
+    argc--;
+    break;
+  }} {}
+  Fl_Window win {
     label {Valuator classes, showing values for type()} open
     xywh {454 295 620 640} type Double color 43 selection_color 43
     code0 {\#include <stdio.h>} visible
@@ -145,12 +167,12 @@
         tooltip {Value Input} xywh {30 470 125 25} labelsize 8 maximum 100 step 0.1
       }
     }
-    Fl_Group {} {
+    Fl_Group value_output_group {
       label Fl_Value_Output
       user_data {"Fl_Value_Output"}
       xywh {175 450 155 50} box ENGRAVED_BOX labelfont 1 align 17
     } {
-      Fl_Value_Output {} {
+      Fl_Value_Output value_output {
         label 0
         callback callback
         tooltip {Value Output} xywh {190 470 125 25} labelsize 8 maximum 100 step 0.1
@@ -276,6 +298,18 @@
       code0 {o->ansi(true);}
     }
   }
+  code {if (benchmark_loops > 0) {
+  win->show(argc, argv);
+  value_output_group->label("Benchmark");
+  value_output->step(1);
+  win->wait_for_expose();
+  for (int i = 0; i < benchmark_loops; i++) {
+    value_output->value(i + 1);
+    win->redraw();
+    Fl::flush();
+  }
+  return 0;
+}} {}
 }
 
 Function {callback(Fl_Widget* o, void*)} {open return_type void
```

## Future work

- **Repeat the repaint benchmark when the drawing primitives for theming
  land**, against the numbers above, on the same machine, with the same
  builds and the same 10,000 passes.

- **Re-run with this file's own methodology against a release build
  (LDC or GDC -- see `BUILDING.md`'s "Choosing the compiler"
  section).**
  `rdmd buildsamples.d --release` links every sample against it. The
  only numbers gathered against it so far are informal: on
  `tree_as_container`, the GDC release build ran slightly faster than
  real FLTK's own binary, and this file's plain dmd debug
  baseline above ran about twice as slow -- consistent with debug
  bounds-checks/contracts/asserts still being on for the debug build,
  but not yet a real measurement by this file's own methodology (Xvfb,
  wall-clock + `/proc` CPU time). Re-run and record it properly before
  drawing any conclusion from it.
- **A build's speed is only meaningful once its correctness is
  established.** Silently skipping or truncating work looks exactly like
  speed on a clock, so any "faster" claim about a build needs a
  correctness check first -- same pixels, same clean exit -- not just a
  timer. The GDC release build and the dmd-`master` release build both
  pass this check: their samples behave identically to the plain dmd
  debug build. On `tree_as_container` the dmd-`master` build used about
  25% less CPU than the debug build (single, informal runs).
- Extend this file with more sample programs as they come up naturally
  (don't go benchmark every program speculatively -- add an entry when a
  real investigation like this one produces numbers worth keeping, the same
  way this first entry came from a user-noticed timing anomaly, not a
  planned benchmarking pass).

## Reproduction: exact scripts and scratch code used for `tree-as-container`

Kept here verbatim so the whole investigation can be rerun identically later
-- none of this is committed anywhere else in the repo (the two `.d`
variants are throwaway scratch copies of `source/examples/tree_as_container.d`,
never meant to be tracked; the `.sh` wrapper is a standalone diagnostic tool,
not part of `buildsamples.d`).

### `timewin.sh` -- wall-clock/CPU-time-to-window measurement

Launches a program under `DISPLAY=:99`, polls (read-only `xwininfo`, no
synthetic input) until a window with the given title appears, `SIGTERM`s it
immediately, and reports wall time to appearance plus the process's own
`user`/`sys` CPU time read from `/proc/<pid>/stat` right before the kill.

```bash
#!/usr/bin/env bash
# Launches $1 (with args $3..) under DISPLAY=:99, polls (read-only,
# xwininfo -tree) until a window titled $2 appears, then SIGTERMs the
# process immediately -- no synthetic mouse/keyboard input at any point.
# Reports wall time to first-window-appearance, wall time to process
# exit after the kill, and the process's own accumulated CPU user/sys
# time (from /proc/<pid>/stat, sampled right before the kill signal).
set -uo pipefail
PROG="$1"
TITLE="$2"
shift 2

DISPLAY=:99 "$PROG" "$@" &
PID=$!
START=$(date +%s.%N)

FOUND=0
for i in $(seq 1 1200); do
    if ! kill -0 "$PID" 2>/dev/null; then
        break
    fi
    if DISPLAY=:99 xwininfo -root -tree 2>/dev/null | grep -qF "$TITLE"; then
        FOUND=1
        break
    fi
    sleep 0.05
done
APPEARED=$(date +%s.%N)

CLKTCK=$(getconf CLK_TCK)
UTIME=0
STIME=0
if [[ -r /proc/$PID/stat ]]; then
    STATLINE=$(cat /proc/$PID/stat)
    REST=${STATLINE#*) }
    read -r -a FIELDS <<< "$REST"
    UTIME=${FIELDS[11]}
    STIME=${FIELDS[12]}
fi

kill -TERM "$PID" 2>/dev/null
wait "$PID" 2>/dev/null
END=$(date +%s.%N)

if [[ $FOUND -eq 1 ]]; then
    printf 'window appeared after: %.3fs\n' "$(echo "$APPEARED - $START" | bc)"
else
    printf 'window NEVER appeared (process exited or 60s cap hit)\n'
fi
printf 'wall (launch -> killed+reaped): %.3fs\n' "$(echo "$END - $START" | bc)"
printf 'cpu at kill-time: user %.3fs, sys %.3fs\n' "$(echo "$UTIME/$CLKTCK" | bc -l)" "$(echo "$STIME/$CLKTCK" | bc -l)"
```

### `tree_as_container_gcdisabled.d` -- scratch copy with `GC.disable()`

Identical to `source/examples/tree_as_container.d` except for the added
`import core.memory : GC;` and the `GC.disable();` as the first line of
`main()`:

```D
// D transliteration of FLTK's examples/tree-as-container.cxx.
// Build: rdmd buildsamples.d examples tree_as_container
import fl;
import std.format : format;
import core.memory : GC;

enum maxRows = 20_000;
enum maxFields = 5;
enum fieldWidth = 70;
enum fieldHeight = 30;

class MyData : Group
{
    Input[maxFields] fields;

public:
    this(int X, int Y, int W, int H)
    {
        super(X, Y, W, H);
        static immutable uint[maxFields] colors = [
            0xffffdd00, 0xffdddd00, 0xddffff00, 0xddffdd00, 0xddddff00
        ];
        foreach (t; 0 .. maxFields)
        {
            fields[t] = new Input(X + t * fieldWidth, Y, fieldWidth, H);
            fields[t].color(colors[t]);
        }
        end();
    }

    void setData(int col, string val)
    {
        if (col >= 0 && col < maxFields)
            fields[col].value(val);
    }
}

void main()
{
    GC.disable();
    auto win = new DoubleWindow(450, 400, "Tree As FLTK Widget Container");
    win.begin();
    {
        // Create the tree
        auto tree = new Tree(10, 10, win.w() - 20, win.h() - 20);
        tree.showroot(false); // don't show root of tree
        // Add some regular text nodes
        tree.add("Foo/Bar/001");
        tree.add("Foo/Bar/002");
        tree.add("Foo/Bla/Aaa");
        tree.add("Foo/Bla/Bbb");
        // Add items to the 'Data' node
        foreach (t; 0 .. maxRows)
        {
            // Add item to tree
            auto item = tree.add(format("FLTK Widgets/%d", t));
            // Reconfigure item to be an FLTK widget (MyData)
            tree.begin();
            {
                auto data = new MyData(0, 0, fieldWidth * maxFields, fieldHeight);
                item.widget(data);
                // Initialize widget data
                foreach (c; 0 .. maxFields)
                    data.setData(c, format("%d-%d", t, c));
            }
            tree.end();
        }
    }
    win.end();
    win.resizable(win);
    win.show();
    fl.run();
}
```

### `tree_as_container_profiled.d` -- scratch copy for `--DRT-gcopt=profile:1`

Identical to `source/examples/tree_as_container.d` except for one added
line right after `win.show();`, so the program drives its own ordinary
shutdown path (`Window.hide()`) instead of being `SIGTERM`ed -- required
for druntime's GC profile summary to print at all, since both `SIGTERM`
and `core.stdc.exit()` skip its termination hook:

```D
    win.end();
    win.resizable(win);
    win.show();
    fl.addTimeout(0.2, () { win.hide(); });
    fl.run();
}
```
(every other line identical to the original file above, minus `GC.disable()`)

### Commands, start to finish

```bash
cd /path/to/fldtk
SCRATCH=/path/to/some/scratch/dir   # anywhere outside the repo is fine

# 1. Headless display
Xvfb :99 -screen 0 1024x768x24 &>/tmp/xvfb99.log & disown
sleep 1

# 2. Make sure libfldtk.so is current
dub build

# 3. Wall-clock/CPU comparison (timewin.sh from above, made executable)
chmod +x "$SCRATCH/timewin.sh"
"$SCRATCH/timewin.sh" build/tree_as_container "Tree As FLTK Widget Container"
"$SCRATCH/timewin.sh" /path/to/fltk/build/bin/examples/tree-as-container "Tree As FLTK Widget Container"

# GC.disable() variant: compile the scratch copy above, then:
dmd -Isource -od="$SCRATCH" -of="$SCRATCH/tree-as-container-gcdisabled" \
    "$SCRATCH/tree_as_container_gcdisabled.d" \
    libfldtk.so -L-lX11 -L-lXft "-L-rpath=$(pwd)"
"$SCRATCH/timewin.sh" "$SCRATCH/tree-as-container-gcdisabled" "Tree As FLTK Widget Container"

# parallel:0 variant: no separate binary needed, just pass the flag through
# timewin.sh's "$@" pass-through:
"$SCRATCH/timewin.sh" build/tree_as_container "Tree As FLTK Widget Container" \
    --DRT-gcopt=parallel:0

# 4. GC profiler numbers (profiled variant from above)
dmd -Isource -od="$SCRATCH" -of="$SCRATCH/tree-as-container-profiled" \
    "$SCRATCH/tree_as_container_profiled.d" \
    libfldtk.so -L-lX11 -L-lXft "-L-rpath=$(pwd)"
DISPLAY=:99 "$SCRATCH/tree-as-container-profiled" --DRT-gcopt=profile:1
DISPLAY=:99 "$SCRATCH/tree-as-container-profiled" "--DRT-gcopt=profile:1 parallel:0"
DISPLAY=:99 "$SCRATCH/tree-as-container-profiled" "--DRT-gcopt=profile:1 disable:1"

# 5. Cleanup
pkill -f "Xvfb :99"
rm -f "$SCRATCH/tree-as-container-gcdisabled" "$SCRATCH/tree-as-container-profiled" \
      "$SCRATCH"/*.o "$SCRATCH"/tree_as_container_*.d
```
