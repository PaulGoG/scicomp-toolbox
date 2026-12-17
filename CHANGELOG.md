# Changelog

Notable changes to the workbench. The repository itself carries no version; the
`HardwareDiagnostics` package follows semantic versioning and its version is given where
a change belongs to it.

## 2026-12-16

### Fixed

- `FigureStandard` 0.3.1: `fit_margins!` counts the lines, markers and fills of a legend
  like the ink of a string. Each entry draws its mark beside its label, and a legend of
  its own width over open columns moves with the padding: with tick labels turned
  towards the right edge, the passes on the right moved such a legend 60 units to the
  left, kept its labels within the margin and left its first mark 36 units beyond the
  left edge of the canvas. The legend is now brought within the margin as well, or, where
  the axes have no room left for both, it is kept where it stood and the string it would
  have cost is reported. `layout_findings` reports a legend that draws beyond the canvas
  (`:canvas`).
- `fit_margins!` no longer cuts a string that stood whole on the canvas, closer to its
  edge than the margin, to make room for another on the side across: the two sides then
  get back the padding they had. This holds for a string too long to keep the margin on
  both sides as well, and the pairs of sides are judged until the figure is worse on none
  of them than it was. A string that only comes closer to the edge than the margin, and
  stays whole, no longer stands in the way of one that was cut and is made whole.
- The fraction bars, radicals and overlines of LaTeX strings count as ink in tick labels,
  axis labels, titles and labels too, where `layout_findings` and `fit_margins!` left them
  out: a label `1/2` set as a fraction was measured 6 units too narrow. Where several
  strings are one plot, each stroke counts for the string it was drawn for, and no longer
  for the one it lies nearest to.
- The ticks of a colour bar count, when its place on the canvas is judged, on the side of
  its labels and by the part that stands outside the bar, no longer on all four sides.
- `Convergence` 0.2.5: the three-grid procedure refuses an order that the rounding of its
  input can change by more than half in every case. A difference of one unit in the last
  place, which may be nothing but rounding, passed where the order came out large (15
  for a series of order 45), and the rounding of the refinement ratios counted at a small
  order of a monotone series only, so that step sizes differing in their last digits gave
  an order of 100 for 200; the step sizes now count as rounded themselves. A φ_ext below the smallest normal number is refused, since
  e_ext formed with it keeps no more than its digits. A safety factor given as a
  `BigFloat` no longer ends in a `MethodError`.
- `launch-check` reads the release comment of a `uses` value as what follows the last YAML
  token on its line. The comment was sought character by character, and a quote inside a
  plain scalar behind the value, possible in a flow mapping only, hid a comment or let a
  quoted text pass for one.
- `ci-matrix` of `launch-check`, after the source of GitHub's runner: a quoted scalar with
  a tag other than `!!str`, an unknown tag, and a mapping within a value that holds one
  key twice in different case are reported as rejected; two integers that are one number
  in double precision are equal; a matrix with a key that is a number with a fraction, or
  of more than 15 digits, is not judged.

## 2026-12-11

### Changed

- The record of the gallery images of `figure-standard` holds the CPU model of the
  machine that drew them.
- The root `activate.jl` of every tool, and the one `project-scaffold` generates, updates
  the installed registries when the project file names a package they do not know yet,
  as after a `git pull` that added a dependency, and resolves again at the versions the
  manifest holds; one line on stderr says so. Since 2026-12-10 such a script ended in
  Pkg's error ("expected package ... to be registered"), and before that it updated the
  whole environment. Where no registry knows the package after the update either, the
  script still ends in that error.

## 2026-12-10

### Changed

- Every `activate.jl` updates its environment only where the resolver itself refuses the
  versions the manifest holds, which is what a bound that excludes one of them looks
  like. Until now any failure of the resolution led to `Pkg.update`: an interrupt that
  reached the script inside the error of a task of Pkg did as well, and in one of
  sixteen interrupted activations the script went on, updated the environment and moved
  a held version. Any other failure now ends the root scripts. Those of environments
  that take their package by path (`figure-standard/gallery`, and `test/`, `docs/`,
  `bench/` of a generated package from Julia 1.11 on) end after an interrupt and
  otherwise go on with the manifest as it is, with one line on stderr, unless Pkg reads
  their own project file as changed. The refusal is told by its type,
  `Pkg.Resolve.ResolverError`, which Pkg does not export; it is what Julia 1.10 to 1.14
  throw.
- `launch-check` reads the release comment of a `uses` value at the place YAML gives the
  value in the file, in place of patterns over lines. One comment serves the last value
  of its line, a block scalar has none, and a workflow or composite action with a merge
  key (`<<`), which GitHub does not accept, is reported. The positions are internals of
  YAML.jl, which is pinned to one release for it.
- `launch-check`, `ci-matrix`: `exclude` and `include` entries are matched as GitHub
  matches them, leaf by leaf, strings without regard to case and values of unlike types
  as numbers. Reported, and not counted: a matrix that GitHub rejects (a key that is no
  list or has no values, an empty entry, an `exclude` key that is no key of the matrix);
  one whose jobs are known only when the workflow runs (a key, an `include` or an
  `exclude` that is an expression as a whole, an expression as a key or as a whole item
  of a list, or any expression beside `include` or `exclude` entries); one with a scalar
  in a form that YAML 1.1 and YAML 1.2 can read as different values, such as `016`,
  `08` or a date; and one that generates more than 256 jobs.
- `launch-check`, `citation`: a DOI written as its resolver URL is a finding; for the
  badges such a DOI is read without the prefix, and arXiv numbers of before April 2007
  (`hep-th/9901001`) are read as well.
- The record of the gallery images of `figure-standard` holds the machine triple and the
  SHA-256 of the manifest that drew them, and its digest of the drawing sources covers
  the two project files and `src/` at any depth. `docs/render.jl` draws only from
  sources that are tracked and are those the process loaded, and keeps no record when
  the commit or the working tree changed while it drew.

- An environment that takes its package by path is resolved again at every activation:
  `figure-standard/gallery` here, and `test/`, `docs/` and `bench/` of a package that
  `project-scaffold` generates, from Julia 1.11 on. Pkg judges such a manifest by the
  project file of its own environment, so a dependency added to the package, or a bound
  changed in it, did not reach it: the package failed to load with "does not have ... in
  its dependencies", or ran on a version its bound excludes. Where the manifest can be
  neither resolved nor updated and the environment's own project file has not changed,
  as without a registry or a network, or in a tree that cannot be written, two lines on
  stderr say so and the manifest is used as it is. The resolution costs a quarter of a
  second on a small environment and about 3 s on that of the gallery. On Julia 1.10 the
  generated scripts develop the package at every run, as before.

### Fixed

- `FigureStandard` 0.3.1: `fit_margins!` no longer moves a frame beyond the canvas. A
  block of set width, an axis given one or one in columns of `Fixed` size, stands in the
  middle of what the padding leaves it, so that padding added on one side moved it out
  across the other: an axis 520 wide with long turned tick labels on a canvas 700 wide
  came back with 276 units of padding on the left, its frame 48 units beyond the right
  edge, and nothing for `layout_findings` to report. The same held for such an axis in a
  cell over two columns and in a nested layout, where the columns of the figure say
  nothing of it. A widening that moves the frame of an axis, or a colour bar, further
  beyond the canvas than it was is now taken back: a string beside such a block is
  served while the frame has room to move, and one that needs more is left as it was and
  reported. What moves with such a block can be a string as well: the tick labels of a
  colour bar beside an axis 480 wide ended 8 units beyond the right edge for a label
  served on the left. Where the left and right sides, or the bottom and top ones, have
  been gone over and a string that stood whole on one of the two is cut there, both get
  back the padding they had (the entry of 2026-12-16 has the rule in full).
- `FigureStandard` 0.3.1: a figure with a block made on its scene and put into a cell by
  hand (`ax = Axis(fig.scene); fig[1, 2] = ax`) is left as it is by `fit_margins!` and
  refused by `size_to_panels!`. The figure does not hold such a block among its own, so
  it was counted neither for the room nor for the floors, and a widening took such an
  axis from 76 units to 1.
- `FigureStandard` 0.3.1: the ink of text drawn with an outline (`strokewidth`) includes
  the half of the stroke that lies outside the glyphs; it was left out, 3 units on every
  side for a stroke of 6.
- `FigureStandard` 0.3.1: the documentation of `fit_margins!` said that of two strings
  that cannot both be served one is. One is at most: where the room serves neither
  alone, both are left and reported.
- `launch-check`, `workflow-pins`: a `uses` value written on the line after its key was
  not judged when another line of the file, a `name:` or a `run:` text among them, read
  like a pinned use of the same action; in a list of steps on one line every value took
  the comment of the last; a file with carriage returns alone as line ends was read as
  one line; a value ending in a line end passed as pinned. `cancel-in-progress` given as
  a constant that never cancels (`${{ !true }}`, `${{ 0 }}`) counted as cancelling. A
  heading inside a comment that a list item leaves open counted as the heading on
  citing. A heading or a list directly under the badge row was reported as the row's
  paragraph going on. The project file and the platform logo went into badge URLs
  unescaped.
- `figure-standard` gallery: `--out-dir` on an existing file, a configuration that
  cannot be read and a target that is a directory are refused with status 2 before a
  figure is drawn; `png_size` refuses a file that is no PNG; extensions are no longer
  listed among the packages of the record, where two of one name stood as one.

- `FigureStandard` 0.3.0: `fit_margins!` leaves three more kinds of figure as they are,
  padding and canvas, in which one size follows another. A row of the layout of the
  figure, or a gap between two of its rows, of `Relative` size is a share of what the
  canvas leaves its rows, and a canvas lower than its rows was raised to their height,
  under which that share grows and the rows are higher again: with rows of `Fixed(400)`
  and `Relative(0.5)` on a canvas 300 high, four calls returned canvases 885, 941, 969
  and 983 high, and under a legend and two rows of `Relative(0.5)` the canvas grew by 26
  units with every call. A `Label` wrapped to its width (`word_wrap = true`) in the
  layout takes another line when the padding beside it is widened, and an axis 22 units
  high below one was left 1 unit high on the way, the state in which the layout of Makie
  can fail to come to rest. An `Axis` in the layout whose limits follow its frame
  (`autolimitaspect`) has other tick labels at another height, and an axis 16 units wide
  beside one was left 1 unit wide when the padding below was widened. Rows sized by
  `Auto(ratio)` or by fixed heights, with gaps of fixed size, are served as before, and
  so is a `Relative` row in a nested layout.
- `FigureStandard` 0.3.0: in `fit_margins!` a canvas lower than its rows takes their
  height by following what the layout measures, for up to four steps, and is kept there
  only where the layout then measures no more than the canvas has. Beside an open row, a
  row under half a unit high is held at one unit by GridLayoutBase, and the layout
  measures a unit more than any canvas has: every call raised the canvas by a unit.
  Where the canvas does not come to rest the figure is now left as it is, padding and
  canvas, and `layout_findings` reports its strings: such a figure lacks height, and
  the function had taken its strings for a matter of padding, to the point of returning
  one 586 units high with 123 units of padding below.
- `FigureStandard` 0.3.0: the documentation of `fit_margins!` no longer says that
  `layout_findings` reports whatever is left out on a figure the function leaves as it
  is. It reports the strings outside the axes that reach beyond the canvas there, and
  has no kind for a frame that does, nor for a string inside such a frame.

## 2026-12-08

### Changed

- `project-scaffold`: the `activate.jl` of a generated package, and those of its `test/`,
  `docs/` and `bench/` environments, resolve a manifest again when the project file has
  changed since it was resolved, as the activation scripts of this workbench do: at the
  versions the manifest holds where the bounds still admit them, and with every package
  free to move, and one line on stderr, where a bound excludes one. Before Julia 1.11
  `Pkg.is_manifest_current` takes no path, so the scripts ask by the release they run
  on; a package generated for a floor of 1.10 is tested on it. The README says what
  this does not cover: from Julia 1.11 on, `test/`, `docs/` and `bench/` do not see a
  change in the project file of the package they take by path; a manifest written by
  another Julia minor can count as stale without a change; and processes started in
  parallel on a stale tree each write the manifest.

### Fixed

- `Convergence` 0.2.4: a step size or a value below the smallest normal number is
  refused, a value of 0 excepted. Such a number keeps only some of its digits: with
  values of 10, 32 and 164 units of the smallest subnormal the extrapolated value came
  out as 6 units where it is 5.6, and e_ext as 0.73 for 0.79.
- `Convergence` 0.2.4: `asymptotic_ratio` divides the two powers first and refuses a
  factor, or a product on the way, that is not a normal number. At a formal order of
  2 × 10⁻²⁴ on values 300 decades apart a product went below the normal numbers and the
  ratio came out as 3.6 × 10⁻³⁰⁰ for 2 × 10⁻³⁰⁰; a formal order of 10⁻³²³ gave 1 on the
  reattachment length of Celik et al., where the ratio tends to 1.71.
- `Convergence` 0.2.4: `extrapolated_estimate` refuses a constant of the power law that
  is not a normal number. For distances from the extrapolated value below the normal
  numbers on step sizes of 10¹⁵ it came out as 0.
- `FigureStandard` 0.3.0: `fit_margins!` leaves a figure with a row or column of `Aspect`
  size as it is, padding and canvas, where it only left the padding alone. Two things it
  still did there could leave an axis a unit wide. The room for a widening was measured
  on the figure without its padding, and a column that is an `Aspect` of its row grows
  with the row: an axis 26 units wide beside one of ratio 3 was left 1 unit on the way,
  the state in which the layout of Makie can fail to come to rest. And a canvas lower
  than its rows was raised to their height, under which a `Relative` row grows and the
  column that is an `Aspect` of it takes the width of the one beside it: with rows of
  `Fixed(400)` and `Relative(0.5)` on a canvas 300 high the call returned a canvas 886
  high and frames 1 unit wide where they were 383. `layout_findings` reports what is
  left out on such a figure.

## 2026-12-07

### Added

- `Convergence` 0.2.4: `--formal-order P` with `--quantity`, the key `formal_order` of
  `[fit]` and `asymptotic_ratio(grid, formal_order)` give the ratio
  GCI32 / (r21^p GCI21) with both indices at the formal order p_f of the scheme. It is
  |φ₁/φ₂| r^(p − p_f) at a constant refinement ratio; in the asymptotic range of a scheme
  of that order a monotone series gives |φ₁/φ₂|, 1 unless its limit is 0, so that this is
  the form of the ratio that tests something. The report prints it below the ratio at the
  observed order, with the value an alternating error would give for an oscillatory
  series, and the three-grid CSV has two columns more, `formal_order` and `formal_ratio`,
  `NaN` without a formal order.

### Changed

- `HardwareDiagnostics` 0.5.0 runs on KernelAbstractions 0.10, from 0.10.9, with CUDA
  from 6.5, AMDGPU from 2.9, Metal from 1.12 and oneAPI from 2.10, the releases built on
  it. On the CPU the engines `ka` and `ka_tiled` are now compiled through PoCL and run on
  Julia's default thread pool. A launch uses at most the threads the backend reports,
  which the sidecar, the host report and the thread column of these engines hold as
  `kernel_threads`: the size of the pool, or less where the processors of the host,
  `JULIA_KA_CPU_THREADS` or a limit of PoCL allow fewer. A value of the variable the
  backend does not accept stops the run in one line before anything is written. Their
  throughput on the CPU is not comparable with records made on 0.9, where Julia compiled
  the kernels itself; the arithmetic is the same. Run on a host CPU and on an Intel Arc
  GPU through oneAPI 2.11; the CUDA, AMDGPU and Metal extensions have not run on this
  version.
- `HardwareDiagnostics` 0.5.0, cross-engine verification: each kernel engine is launched
  three times, into an array filled with NaN or with the largest value of an integer
  type, and the default `verification_size` is 88, where it was 72. The CPU backend of
  KernelAbstractions 0.10.9 keeps a launch of at most 32 work-groups on the launching
  task until it has timed the grid twice; one launch at N = 72, 25 work-groups, verified
  a kernel on one thread and left the thread team of the benchmark unchecked. At N = 88
  all three launches run on the team. A backend and element type on which the check
  cannot run, a kernel that throws included, no longer has its kernel engines measured:
  their points are `skipped: not verified (...)` with the reason, where they were
  attempted and a kernel that threw only in the check went on to be measured.
- `hardware-diagnostics` with a GPU: the tool and the GPU package go into one
  environment, and `julia run.jl --project ENV hardware-diagnostics ...` runs the tool
  there; started in an environment whose `[deps]` lists `HardwareDiagnostics`, the entry
  point no longer activates its own, and stops before anything is loaded when the copy
  held there is another one. The README told to put a GPU environment on the load path
  beside the tool's: two environments stacked that way are not resolved together, and on
  the registries of December 2026 the GPU package failed to precompile against the
  LLVM.jl of the tool. A GPU package found that way still loads, with a warning.
  `run.jl` takes `--project ENV` or `--project=ENV` before the tool name, for this tool
  alone, and ends with one line when `ENV` does not hold the package of the tool.
- `figure-audit`: a text size is read from a PDF to a sixth of a point, times the scale
  to the printed width, since `pdftohtml` rounds sizes to thirds of a point. The check
  `text_size` compared the reading, rounded to 0.1 pt, with the minimum and failed below
  it. A size that reads below its minimum by less than that resolution may be at the
  minimum and now gives a warning, which `--strict` counts as a failure; one that reads
  below by more fails as before.
- `FigureStandard` 0.3.0: the theme pads 13 units at the top, where it padded 10. Half of
  a tick label at the upper end of a y-axis stands about 8 units above the frame, which
  the layout does not measure, and came within 2 units of the edge; `fit_margins!` then
  raised the top padding of every such figure to 12.9. A figure of the standard now keeps
  the margin by itself, and panels with and without a tick at the upper end have the same
  height. The gallery images are redrawn.

### Fixed

- Every tool: the activation script, which every entry point now runs, resolves a
  manifest again when the project file of its environment has changed since it was
  resolved, at the versions it holds where it still resolves at them, and with every
  package free to move, and a line on stderr, where it does not.
  `Pkg.instantiate` only warns about such a manifest, and Julia loads the versions it
  names whether `[compat]` admits them or not: a clone that had run
  `hardware-diagnostics` 0.4.4 and was updated to 0.5.0 went on running on
  KernelAbstractions 0.9. `HardwareDiagnostics` checks the KernelAbstractions of the
  session against its `[compat]` as well and stops in one line outside it, which also
  covers an environment of the user's own that holds the tool.
- `Convergence` 0.2.3: the extrapolated relative error e_ext of the three-grid procedure
  was formed from the difference φ_ext − φ₁, which loses the digits of an e_ext near the
  rounding of φ₁ and gave 0 below it; it is now taken as |ε21/φ_ext| / (r21^p − 1). Step
  sizes given in another type than `Float64` that are distinct only beyond its precision,
  or leave its range, are refused where they gave an order of ±Inf or the message that no
  positive order exists.
- `Convergence` 0.2.4: values so large, or so far apart, that a difference between two
  of them, the extrapolated value, e_a, e_ext or an index leaves the range of a
  `Float64` are refused, and so is an index, an e_ext or a ratio of the indices below
  the smallest normal number. Values of the size of 10³⁰⁷ gave an extrapolated relative
  error of 0 beside an infinite φ_ext, on which the report ended in an `InexactError`;
  an order near 1024 gave a fine index of one or no digit and a ratio of the indices of
  1.4 or infinity where it is 1.
- `FigureStandard`: `size_to_panels!` sets the height of the canvas alone. It handed the
  canvas to `resize_to_layout!` and set the width back; on a canvas too small for what it
  holds, the layout of Makie did not always come to rest after that change of width and
  the call ended in a stack overflow. The function now refuses, before anything is
  changed, a figure in which an axis is left less than 10 units wide or a locked aspect
  holds a frame under 10 units; a listed row that holds an axis with a locked aspect,
  whose frame would follow the height in width as well; and a figure with a row or
  column of `Aspect` size. Fixing rows where the size of one thing follows the height of
  another is where the layout of Makie overflows, and the heights given here set the
  shape of a panel as an aspect does. Rows left low by the canvas, without an aspect,
  are what the function mends. A canvas whose panels are left a few tens of units can
  still fail in Makie when it is resized, which the README now says.
- `FigureStandard` 0.3.0: no pass of `fit_margins!` widens the padding by more than the
  axis with the least to give could give alone. A widening that collapses an axis was
  taken back afterwards, but the layout of Makie could overflow on the way: beside a
  column of fixed width, panels 66 units wide and a label 71 units beyond the left edge
  ended the call in a stack overflow. The padding of a figure with a row or column of
  `Aspect` size is not widened: what follows another size can be left without room by a
  pass that spares every axis. `layout_findings` reports what is left out there.

## 2026-12-06

### Added

- `FigureStandard` 0.3.0: `align_labels!` gives the axes whose frames share an edge one
  tick-label space, so that the axis labels of stacked or adjacent panels stand on one
  line whatever the width of their tick labels; colour bars are treated alike.
  Two axes over the same frame are left out, and an inset is aligned with the other
  insets of its axis only. Above an x-axis at the top a title counts like the label, so
  that the titles of panels in a row stand on one line. `fit_margins!` widens
  the padding where the ink of a tick label, an axis label or a legend entry would come
  within half the padding of the theme of the edge of the canvas, side by side: a string
  centred on its panel, which moves by half of what is added, is followed up; what
  padding cannot give is taken back with padding and canvas as they were, and the sides
  that could be helped keep their room. A canvas whose rows are fixed grows by what is
  added. Room is not bought with the panels: no widening takes an axis below half the
  width or height it has without padding (`least_panel`); a title that only panels
  pressed to nothing would bring inside the canvas is set aside and left to the check,
  and the strings beside it are still given their room. A figure whose canvas leaves an
  axis less than 10 units wide or high is refused: it needs a larger canvas, not
  padding. `layout_findings` measures a
  figure as drawn and returns what is wrong with it: text beyond the canvas, an
  annotation cut by the frame of its axis, markers cut by the frame, text on text, and
  an annotation or a legend on a line or on markers. Strings are measured by the
  rectangle of their ink, turned as the string is, so that tick labels at 45° are judged
  by themselves and not by the boxes around them. Markers drawn hollow count like
  filled ones, a marker on an axis limit counts as cut, and a dash or a minus sign is
  found on what it lies on however thin its ink. `save_figure` runs the check and
  reports the findings in one warning (`check = false` leaves it out); a check that
  fails on a figure is reported and the export is made.

### Changed

- `FigureStandard`: the band of printed widths counts the text drawn inside the axes.
  Annotations are the smallest lettering of the theme, 21 units against the 22 of the
  tick labels, so the band of a figure with annotations begins at 126 mm for 900 units
  where it began at 120 mm; before, an annotation with an exponent could print below the
  5.5 pt of `figure-audit` inside the band. The sizes are now those of the strings a
  figure shows, whatever they belong to: before, the smallest was sought among the tick
  labels and the largest among the labels, so that an axis label or legend entries
  smaller than the tick labels passed unseen, tick labels larger than the labels gave a
  smallest size above the largest, hidden and empty labels counted, and subtitles and
  the titles of legends did not. A part of rich text set smaller, on the line or as a
  line of its own, counts by its own size. The warning of `save_figure` names the largest and the
  smallest lettering where it named base text and tick labels, and says when no width
  keeps both.
- The gallery figures end with `align_labels!` and `fit_margins!`: the y labels of the
  three stacked figures stand on one line, and the field figure is three units higher.
- `Convergence` 0.2.3: the README and the docstrings say what the ratio
  GCI32 / (r21^p GCI21) is in every case: |φ₁/φ₂| for a monotone series, which tends to
  r21^(−p) and not to 1 for a quantity that vanishes like a power of h; |φ₁/φ₂|
  tanh((p/2) ln r21) /
  tanh((p/2) ln r32) for an oscillatory one; and a test of the asymptotic range only
  when it is evaluated with the formal order, where it equals |φ₁/φ₂| r^(p − p_f) at a
  constant ratio. The report says for an oscillatory series, too, that the ratio is no
  test.

### Fixed

- `FigureStandard` gallery: the descender of the label "Unity" touched its guide line in
  two figures.
- `Convergence`: a dangling symbolic link at the name of a CSV file or of a figure was
  written through; a safety factor that is not finite, or `true`, was accepted.
- `Convergence` 0.2.3: on grids of unequal refinement ratios the three-grid order was
  found by bisection to an absolute 10⁻¹³, so an order below about 10⁻¹² came out too
  large, by a factor of 40 at the threshold, and passed the check against round-off it
  should have failed: differences one unit in the last place above the threshold gave
  an order of 3 × 10⁻¹⁴ and an index of 10¹³ where the input is refused. The order is
  now found to 10⁻¹³ of its value; two ratios count as one only where they agree to the
  rounding of their quotients, not to 10⁻¹²; and the check against round-off counts the
  rounding of the ratios, which moves a small order of a monotone series by up to
  2 eps / (ln r21 ln r32). The differences r^p − 1 are taken as expm1(p ln r)
  and φ_ext as φ₁ − ε21 / (r21^p − 1): at a small order the indices and their ratio
  keep their digits, and at a large one φ_ext no longer overflows before r21^p does.
- `FigureStandard`: the labels of ticks a few units in the last place apart could print
  alike or misstate their tick by more than the tenth of a step the formatter keeps to:
  the division by the power of ten was rounded, and a label was judged against the float
  nearest to what it printed. Both are now held in extended precision, down to
  neighbouring floats. The ticks of a logarithmic axis whose range is a few such units
  wide could lie outside it.
- `FigureStandard`: `fit_legend!` left a legend alone that was given a width of its
  own, such as that of its cell, however far its entries ran beyond the canvas.
  `canvas_size` and `print_width` took `true` for a number, and a PNG at a resolution
  beyond the integers was refused with the wrong exception.
- `figure-audit`: the numerals of a figure without readable text are measured in the
  render itself, by the ink of the digits that stand on the baseline of each number
  Tesseract finds, where the height of the word box was taken: a power of ten read as a
  plain number no longer carries its exponent, and a tick mark read as a 1 or an exponent
  read as a number of its own is no numeral. The render is read a second time with
  `--psm 6`, which finds single digits: a figure whose tick labels are single digits was
  skipped, and passed however small they were. A minus sign read as a dash is one; what
  Tesseract says of a failure is quoted; a PNG whose image data do not decode is a
  failed render. The README gave the digits of Computer Modern as 0.64 em high; their
  ink is 0.67 to 0.69 em, so the floor of 1.6 mm is about 6.7 pt. A number that one
  pass reads whole and the other in parts counts once, by the whole, and a number whose
  box reaches over its exponent is measured in place of the exponent.
- `figure-audit`: `[ocr].language` admitted a value ending in a line end, and
  `[ocr].tesseract` blank ends and control characters; the Tesseract version was asked
  for before the check knew that it had numerals to report.
- `HardwareDiagnostics` 0.4.4: with `record_hostname = false` (`--no-hostname`) the
  sidecar still held the `versioninfo()` report of Julia whole, whose last section lists
  the `JULIA_*`, `LD_*` and `DYLD_*` variables with their values, paths that can name the
  user or the site; the section is now left out with the host name, as are the
  environment and preference blocks of a GPU package's report, the home directory is
  written as `~` there, under the name a symbolic link resolves to as well, and in the
  text of an error that a failed point leaves in the outputs, and the report names its
  output files without their directory, which the log file kept. The version of a GPU
  package is read from its project file before the package is loaded, so that a series
  this tool does not run on is refused in one line where it could fail to load with a
  stack trace; a pre-release counts with the series it leads to, as `[compat]` reads it.
  Two loaded packages of one name are both listed in the sidecar.
- `test.jl` showed the output of an instantiation only when Pkg wrote "failed to
  precompile" in lower case.
- `slurm-launch`: a word ending in a line end went into the job script unquoted, and a
  cluster or job name ending in one was accepted.

## 2026-12-05

### Changed

- CI: the test job may take 90 minutes, room for a run from an empty depot. A later run
  of the same ref and event cancels the one in progress. The manifests the environments
  were instantiated with are kept for 30 days as a workflow artifact (not those
  `Pkg.test` resolves for a test environment, whose versions are in the log). A manual
  run takes a prefix for its cache key, and a new prefix starts from an empty depot.
- `test.jl` times the instantiation and the tests of a suite apart and prints Pkg's count
  of the packages it precompiled, or all of its output when one fails to precompile.
- `test.jl` sets the bounds checking of every suite itself: `--check-bounds=yes` for
  `hardware-diagnostics`, whose kernels drop the checks with `@inbounds`, and `auto` for
  the others. Left to itself, `Pkg.test` forced `yes` on Julia 1.12, which compiled every
  test environment a second time, and took the mode of the caller on 1.13, which checked
  no bounds at all; a kernel that reads one row beyond its matrix now fails the suite on
  both.
- `FigureStandard` 0.2.0: a canvas is composed for a printed width, at
  `UNITS_PER_MM = 900 / 130` units per millimetre, where the base text prints at 10.6 pt
  and tick labels at 9.0 pt. `canvas_size` takes `column = true` (600 × 450, one journal
  column) and `width_mm` (the canvas of any printed width) beside `wide = true`;
  `slide_size` gives the canvas of a 16:9 or 4:3 slide; `print_width` and
  `print_width_band` give the width a canvas is composed for and the range in which its
  base text stays at 12 pt or less, its tick labels at 8 pt or more and their exponents at
  5.5 pt or more, with the sizes read from the axes, colour bars and legends of the
  figure. `save_figure` exports at the width of the canvas when none is given, 130 mm for
  900 units where it was 165 mm, and warns outside the band. `PRINT_WIDTH_MM` is gone.
  `fit_legend!` sets a grouped legend that is wider than its canvas as one row per group
  and wraps the entries of a plain one, judged where the export will draw it.
- `figure-standard`: the gallery exports every figure at the printed width of its
  canvas, so `[print].width_mm` is no longer a setting, and has an eighth figure, two
  panels side by side on one canvas with a shared axis and one legend. The README gives
  the canvas and the width to export at for the journal, thesis and slide classes
  measured.
- `figure-audit`: sub- and superscripts of a PDF are judged against a floor of their
  own, `[typography].min_script_pt`, 5.5 pt by default, and no longer against
  `min_font_pt`. A run is a script by its place: it begins where a larger run ends, or
  ends where it begins, on its line and off its baseline; in turned text it stands
  beside the baseline of a larger run within its reach. Text set smaller on the baseline
  of its neighbour stays lettering. A figure drawn to body-size type fails no more for
  its exponents alone.
- `figure-audit`: a new check, `numerals`, measures the lettering of a PNG and of a PDF
  without text, which `text_size` cannot read, as the printed height of the numerals
  Tesseract recognises in a render at the printed width; a median below
  `[ocr].min_digit_mm` (1.6 mm, 7 pt in Computer Modern) warns, and the result names the
  Tesseract version. The check is skipped when Tesseract is not installed and with
  `--no-ocr`; `[ocr]` also sets the language data and the largest render. The tool now
  loads Cairo.
- `RunProvenance` 0.1.1: with a `root` that lies in no repository with a commit, such as
  a workspace that keeps data beside the repository, the commit is that of the
  repository below the root that holds the project file; before, the record carried
  none. It is never that of a repository elsewhere. Scripts and project files below the
  root that the commit does not hold are named in `untracked_sources`, also when they
  lie outside the repository. `inputs` takes one path as a string as well as a
  collection of paths.
- `HardwareDiagnostics` 0.4.3: the sidecar records every package loaded in the session
  with its version (`loaded_packages`), which names the GPU package and its dependencies
  whatever environment they came from, the `versioninfo()` report of Julia, and the
  SHA-256 of the manifest copy. A GPU package loaded at a version outside the supported
  ones, as from a default environment that has moved on to KernelAbstractions 0.10, stops
  the run with one line and status 2 where it ended in a `MethodError` of the device
  probe.
- `Convergence` 0.2.2: the three-grid CSV file carries the safety factor of its indices
  in a last column, `safety_factor`, and the two CSV files of a run are named as a pair.

### Fixed

- `Convergence`: the ratio GCI32 / (r21^p GCI21) of the three-grid report was presented
  as a test of the asymptotic range. For a monotone series it equals |φ₁/φ₂| identically,
  since the order comes from the same three levels, which fix the three unknowns of the
  model and leave nothing to test it with. The report, the docstrings and the README say
  so; the numbers are unchanged.
- `FigureStandard`: tick values are read at nine significant digits, as printed
  decimals, and the decade of the largest tick is the one its label reads: a largest
  tick such as 9.99999999 × 10³⁵ no longer prints the mantissa 10. A label lies within a
  tenth of the smallest tick distance of its tick, so ticks that agree in nine digits
  get as many decimals as state them. The ticks of a range a few units in the last place
  wide keep distinct positions and labels, and up to 20 decimals tell ticks apart, which
  separates any two values an axis without multiplier carries.

## 2026-12-02

### Changed

- `HardwareDiagnostics` 0.4.2: the provenance sidecar records the package version, the
  outcome of the cross-engine verification per backend, element type and engine, and the
  file name of a copy of the active environment's manifest, written beside it. The
  sidecar is written again when the verification ends, also when it fails.
- `Convergence` 0.2.1: with `--quantity` the results of the three-grid procedure of every
  series, oscillatory ones included, go to a second CSV file,
  `convergence_<stem>_<timestamp>_three-grid.csv`.
- `launch-check`: a matrix counts with the Julia versions its jobs run, `exclude` and
  `include` applied as GitHub expands a matrix; a package that depends on another package
  of the same repository needs a compat entry for it. Workflow, Dependabot and citation
  files must be one YAML document without a key repeated in a mapping. The README is
  parsed with CommonMark.jl, a new dependency, so headings, code blocks and comments are
  read as the CommonMark specification defines them, and the badge row must stand under
  the title with no code block between them. Only regular files count as tracked files: a
  deleted file, a symbolic link, a directory or a file reached through a linked directory
  is absent. Branch names, platform texts and DOIs are percent-encoded in badge URLs
  beyond letters, digits and `-._~`; a badge row generated earlier for a text with other
  characters is generated again with `launch-check badges`.
- `launch-check`: one paper badge per work of `CITATION.cff`, the top-level record and
  `preferred-citation`, merged when they share a DOI or an arXiv number. A paper with an
  arXiv number gets the arXiv badge only, else the JOSS status badge, else the badge of
  its first DOI; a DOI `10.48550/arXiv.…` counts as the arXiv number, the `identifiers`
  of `preferred-citation` are now read, and identifiers are stripped of surrounding
  whitespace and passed over when blank.
- The JET analysis in the suites of `convergence`, `figure-standard`,
  `hardware-diagnostics` and `run-provenance` runs on Julia 1.13 and later only.
- CI: a job `floor` runs a package generated by `project-scaffold` on the long-term
  support release, its default compat floor.

### Fixed

- `launch-check`: an include-only matrix failed `ci-matrix`, and one whose `exclude`
  removed a required version passed; a `uses` value repeated in a flow mapping without a
  release comment passed `workflow-pins`; a platform text with parentheses broke the
  generated badge row, and `#`, `&`, `?` or `%` in a branch name or platform text gave
  malformed badge URLs; a `uses` value in a flow mapping followed by further keys went
  unjudged, or failed on line 0.
- `FigureStandard` 0.1.1: linear tick labels repeated where ticks lay closer than the
  label tolerance (`8.00000001` three times for ticks 5×10⁻⁹ apart at 8); they now carry
  as many decimals as tell distinct ticks apart, and a very narrow logarithmic range
  keeps distinct tick positions. A power of ten below the normal floats gave `NaN` and
  `Inf` labels or mantissas 1 % off; it is divided out in two steps. `power_label`,
  `log_ticks` and `axis_multiplier` throw `ArgumentError` instead of `InexactError` for
  values beyond the range of `Float64`, `axis_multiplier(typemin(Int), 0)` gives 18
  instead of 0, and `multiplier_format` refuses exponents outside −324 to 308. A tick
  within the label tolerance below a power of ten takes that decade, so no mantissa
  prints as 10.

## 2026-11-30

Outcome of a review of every tool that was new or changed since 2026-11-23.

### Changed

- `launch-check`: `workflow-permissions` requires read-only permissions at the top level
  of every workflow, with write scopes granted per job. The `badges` check also fails on
  badges outside the row: a line continuing its paragraph, a second line of badges, a
  badge above the title. A `license` holder line is a notice, not a sentence of the terms
  that begins with "copyright"; the notice of the licence text and the template
  appendix of the Apache and GPL licences are not holders. `docs` counts only a deploy
  step or a run of `docs/make.jl` in a parsed workflow step. Failures of the tool itself
  exit with status 3.
- `project-scaffold`: `[package].license` takes the SPDX identifiers PkgTemplates has a
  text for; the test environment of a generated package activates on Julia 1.10 without
  breaking `Pkg.test`; the generated suite checks imports with ExplicitImports.
- `HardwareDiagnostics` 0.4.1: `verification_size` is at most 96 with `Float16`.
- `Convergence` 0.2.0: `--skip` and `--confidence` are refused together with
  `--quantity`.

### Fixed

- `RunProvenance`: a record or manifest copy cut short by a full disk was reported as
  written; the script was not recorded in a system image; a project in a repository that
  links to an environment outside it lost its commit.
- `Convergence`: finite input whose differences overflow returned an infinite order and
  NaN results; the L2 and relative norms underflowed and overflowed at extreme
  magnitudes; the report printed nearby grid values as the same number.
- `launch-check`: compat entries such as `<0` crashed the tool; a concurrency group
  without `group`, a cancellation `${{ false }}`, an empty Dependabot interval and an
  empty format workflow passed.
- `project-scaffold`: branch names git refuses, package names of loaded modules and
  author names with braces were accepted; a failed `git init` left the directory.

## 2026-11-28

### Added

- `FigureStandard` 0.1.0, a package in `figure-standard/`: a Makie theme for publication
  figures in which every length follows the font size, including the tick sizes, pads
  and legend lengths that Makie otherwise keeps fixed, so that a canvas and its type
  scale together. The series cycle through a palette of eight colours and seven markers.
  `canvas_size` gives the canvas for stacked panels and strips, and `size_to_panels!`
  resizes a canvas to panels of a prescribed height, as a plane with equal scales needs.
  `save_figure` exports at the scale that makes a figure a given width in print, 165 mm
  unless one is given, and keeps an existing file as a numbered backup; a narrower print
  is the same figure, smaller. `legible_fontsize` returns the font size at which the
  annotations of the theme print at a stated floor. `power_label`, `log_ticks` and the
  `axis_multiplier` functions write tick labels with 10⁰ and 10¹ written out and no
  computer notation; `log_ticks` takes the 2× and 5× values where at most two decades
  lie inside the range and keeps one style per axis, which `style` can fix. The tool
  `figure-standard` renders a gallery of seven figures, one per composition type, from
  synthetic data; `figure-standard/docs/gallery.md` shows them with the rules each one
  follows. Its images carry a record of the commit, the digest of the drawing sources and
  the package versions they were drawn with, and the test suite fails once the sources
  have moved on from the images.

## 2026-11-26

### Added

- `launch-check`: a repository against the conventions of a public launch, one line per
  check, with a non-zero exit status when one fails. It reads the licence holder line,
  `CITATION.cff` and the README section on citing, tracked manifests, the `[compat]`
  entries of every project file, the Dependabot configuration, the workflows (actions
  pinned by commit SHA with a release comment, declared permissions, a concurrency group
  that cancels superseded runs, a version matrix on `min` and `1`), the formatter, the
  changelog, the README tree and badge row, the documentation build and the coverage
  upload, and it runs `workspace-audit --self-contained` and `commit-guard log` on the
  repository. `launch-check badges` prints the badge row the repository supports. A
  tracked `.launch-check.toml` holds the badge inputs and the waived checks with their
  reasons.

- `RunProvenance` 0.1.0, a package in `run-provenance/`: `provenance()` returns the
  host, the Julia, thread, worker and BLAS configuration, the project file with the
  SHA-256 of its resolved manifest, the commit of the source, size and SHA-256 of every
  input and the active GPU device as one dictionary with string keys, which merges into
  a DrWatson result and prints as TOML. `write_provenance` writes it as a sidecar and
  `snapshot_manifest` copies the manifest beside a run; neither overwrites. The host,
  CPU, Julia version and commit keys are those `run-index` reads. The entry script
  prints the record of a project, without the keys of a Julia session.

- `project-scaffold`: generates a package with PkgTemplates and completes it to the
  conventions of this workbench. Every environment (root, test, docs, bench) has an
  activation script and bounded `[compat]` entries, and the auxiliary ones take the
  package by path. The pipeline layer adds DrWatson, an entry script and a smallest
  configuration; `--no-pipeline` leaves it out. The workflows are written in their
  launch form, with actions pinned by commit SHA as resolved at generation time, and
  every job is skipped while the repository is private; `dependabot.yml` keeps version
  updates off until the launch. The tree is formatted with the pinned formatter, put
  under git with one conventional commit, made only under an identity git is configured
  with, and given the commit-guard hook. The compat floor lies between 1.10 and the
  Julia release that runs the tool; a generation that fails leaves no directory behind.

### Fixed

- `formatter/format.jl` exits with status 1 when JuliaFormatter warns about a file, as
  it does about one that does not parse. The formatter goes on after such a file and
  reports the tree as formatted, so the format gate passed a syntax error. The script
  has a test suite of its own now.
- `workspace-audit --self-contained`: only `joinpath`, `abspath` and `normpath` anchor
  their arguments to `@__DIR__`; in any other call a relative path beside `@__DIR__` is
  judged like a bare string. An empty or triple-quoted argument at the repository root
  no longer turns the joined path into an absolute one, a comment between the arguments
  no longer ends the call, and a call in which a parent step follows a non-literal
  argument is listed for review.

### Changed

- The badge row of the README is the one `launch-check badges` prints: the JET badge
  carries its aeroplane, the Julia and platform badges their logos.

## 2026-11-25

### Added

- `workspace-audit --layout` checks a workspace root against the layout the README
  describes, and `--scaffold PATH` creates the directories and notes files it lacks.
  `--self-contained` scans the tracked files of a repository for relative paths that
  climb out of it, symbolic links that lead outside and paths under the home directory;
  other absolute paths, `~` and `$HOME` paths and relative paths that name nothing are
  listed for review. The exit status is 1 when a requested check has a finding and 2
  when there is no repository to scan.
- `commit-guard`, a standalone script: commit messages against the Conventional Commits
  header and against trailers, AI attribution and session links, on a message file and
  over the history. As a `commit-msg` hook it refuses the commit or, with
  `commit-guard.mode = strip`, removes the attribution lines and lets it through.

### Changed

- The test runner starts every suite with `GIT_CONFIG_GLOBAL` and `GIT_CONFIG_NOSYSTEM`
  set, so that the hooks and settings of the user do not reach the temporary repositories
  of the tests.

- `slurm-launch`: the Julia command of a job script carries no `--project=.`. The
  pipeline script activates its own environment; a script whose text names no activation
  is reported with a note. A project that relied on the flag exports `JULIA_PROJECT` in
  the `setup` lines of its cluster table.
- No `Manifest.toml` is tracked. Every environment bounds its dependencies in `[compat]`
  and is resolved by the Julia release that runs it; the formatter is pinned by
  `JuliaFormatter = "=2.14.12"` in `formatter/Project.toml`.

### Fixed

- `slurm-launch`: the compat entry `SHA = "1"` excluded Julia 1.12, whose standard
  library carries SHA 0.7; the environment could not be resolved there without the
  manifest. The entry is `"0.7, 1"`.
- `slurm-launch`: a local job that ended between the look for its exit file and the look
  for its process was reported `TERMINATED` although it had recorded its status. The
  recorded status is read again once the process is gone.

## 2026-11-23

Outcome of an independent review of every tool; the entries below are its confirmed
findings.

### Changed

- `Convergence` 0.2.0: with `--quantity` the order is that of the three-grid procedure
  and no fit is made. The errors against the extrapolated value were fitted before,
  although the three finest levels lie on that power law by construction: three levels
  always read "exact power law". A series that converges in an oscillatory manner gets
  the three-grid report only. `extrapolated_estimate` is the library form.
- `Convergence` 0.2.0: the three-grid order is the root of
  p ln r₂₁ = ln|ε₃₂/ε₂₁| + q(p), found by bisection for unequal refinement ratios. The
  fixed-point iteration diverged on exact power laws once r₃₂ was well above r₂₁.
  Sequences that admit no positive order are refused, where they received one, and so
  are differences at the level of round-off. `asymptotic_ratio` is GCI₃₂ / (r₂₁ᵖ GCI₂₁), the reciprocal of the
  earlier value.
- `Convergence` 0.2.0: `main`, `read_series`, `load_settings`, `validate_settings` and
  `StudySettings` are no longer exported. `convergence_figure` draws under its own theme
  and leaves the active Makie theme alone; series differ by marker as well as by colour.
- `HardwareDiagnostics` 0.4.1: the rounding-error bound of the verification uses
  m = 4N + 2 for complex types. With m = 2N + 2 the bound did not hold for a kernel that
  sums the 4N real products of a component in one chain, as a library may that
  accumulates the second product onto D; the kernels `ka` and `ka_tiled` stay within the
  smaller constant. The launch functions of the kernels and `evaluate_engine!` refuse
  operands of mismatched shapes with a `DimensionMismatch`, and the comments of `config.toml` state what its validation
  enforces.
- `HardwareDiagnostics` 0.4.1: `nominal_ops` is written as an integer, exact while N³ is
  (N ≤ 208063); a run with nothing to benchmark stops before any file is created, with a
  one-line message; time budgets must be finite, also in `SamplingPolicy`; the Float16
  verification size is at most 96, beyond which a result of zeros would pass the check.
- `plot-benchmarks`: every series has its own marker; the ratio axis of the accelerator
  figure is symmetric about parity; reference lines lie beneath the data.
- `slurm-launch`: the submission record names its job script `job_script` and suffixes
  the commit with `-dirty`; a local array runs every case and fails when one of them
  does; the state of an array job covers all its tasks (`MIXED` with counts).
- `bib-hygiene`: an undefined string macro is a warning (`undefined_string`) instead of
  a parse error; unresolved DOIs are not cached; `arxiv_delay_s` is at least 3 s;
  the biblatex field names `journaltitle`, `date` and `institution` are accepted.
- `figure-audit` and `bib-hygiene` stop with exit status 2 when they find no figure or
  no entry.
- CI tests the declared compat floor through the `min` alias of setup-julia; Dependabot
  groups the minor and patch updates of the Julia environments.
- The README opens with a short tree and keeps the full one in a collapsible block.

### Fixed

- `Convergence`: degenerate three-grid input (equal differences on a constant refinement
  ratio, a vanishing medium-grid value, non-finite values) returned infinite or
  meaningless results without an error.
  `error_norm` narrowed `BigFloat` entries to double precision. `richardson_extrapolate`
  overflowed for integer `r` and large `p`. The order and its interval are printed with
  the decimals of the standard error; with three significant digits an interval that
  excluded the formal order read as containing it.
- `figure-audit`: an embedded font whose name exceeds 36 characters was reported as not
  embedded, and a font that is no indirect object could not be read; a PDF with a CropBox or a page rotation was measured with the wrong width
  and text size; a PNG without its IEND chunk passed; an SVG with one of `width` and
  `height` took the other from the viewBox in px; `--csv` overwrote an existing file; a
  Poppler tool killed by a signal counted as a success.
- `bib-hygiene`: `--fixed` turned a `doi` field holding a URL other than a doi.org one
  into an invalid string, and rewrote the hyphens of section-page numbers
  (`3-1--3-15`). An en or em dash in a page range was never recognised: the pattern
  wrote it as `\x{2013}`, which Julia's regular expressions do not read as a code point.
  Two journals sharing an abbreviation were reported as one. In a title only the first
  character and the one after a colon keep their case: the word after a colon was
  flagged, and capitals further into the first word were not. `\cites{a}{b}` lost its
  second key.
- `slurm-launch`: an array requested the GPU type of its last case instead of the one
  with the most memory; a launch script at the project root produced `cd ''`; `status`
  and `cancel` of a local job trusted a process id that the system may have reused;
  pending array tasks were counted as one (`squeue` and `sacct` are now asked for one
  line per task).
- `run-index`: a directory holding only a submission record was listed as a documented
  run; a root narrower than the project listed figures of existing runs as orphans; a
  root with a trailing separator lost its project name; a non-date string or an epoch
  count under an earlier key hid a valid start time.
- `plot-benchmarks`: `--compare` aborted when datasets with and without the `stage`
  column were pooled; a dataset swept to the logical thread count lost the library
  bars of every element type but `Float32`.
- `workspace-audit`: a root that is itself a repository was reported as a set of
  directories outside version control.

## 2026-10-31

### Added

- `convergence`: the package `Convergence` and its command line. From a table of errors
  against the step size it gives the pairwise orders, the least-squares order with a
  Student-t interval and the levels left out of the fit, and, for a quantity of interest
  without an exact value, the three-grid procedure of Celik et al. with Richardson
  extrapolation and the grid convergence index. It writes the levels to a CSV file and
  draws a two-panel figure (errors with the fitted power laws, pairwise orders). The
  suite validates the fit on forward Euler, the classical Runge-Kutta scheme, central
  differences and the trapezoidal rule, and the three-grid procedure on exact power laws.
- `figure-audit`: exported figures checked against a printed column width before they
  reach a manuscript. For each PDF, PNG or SVG it reports the printed size and the
  scaling LaTeX would apply, the page count, font embedding and subsetting, the smallest
  text size after scaling, the resolution of rasters and the colour space, one line per
  figure and a non-zero exit status on failure. Poppler comes through `Poppler_jll`, so
  nothing is installed on the system. The suite draws its fixtures with Cairo at test
  time. Its manifest is resolved with Julia 1.12: `Zstd_jll` is a standard library in
  1.13 only, and Poppler reaches it through Libtiff.
- `bib-hygiene`: validation of a BibTeX file before submission. Offline it checks
  duplicate keys and entries, required fields per entry type, the form of DOIs, journal
  names written in several ways, encoding and escaping, unprotected capitals in titles,
  page ranges, years, and the citations of the manuscript against the entries. With
  `--online` it resolves DOIs at doi.org and asks the arXiv API for published versions
  of preprints, rate-limited and cached in a TOML file. A corrected copy with the two
  mechanical fixes (bare DOIs, `--` in page ranges) is written beside the input, which
  is never rewritten.

### Changed

- Dependabot ignores `KernelAbstractions`, `CUDA`, `AMDGPU`, `oneAPI` and `Metal`: the
  bounds it proposed all belong to the migration to KernelAbstractions 0.10, which is
  a deliberate decision rather than a version bump.

## 2026-10-29

### Added

- `slurm-launch`: job scripts for Julia pipelines and for wrapped native launch scripts,
  with CPUs, tasks, memory and GPUs derived from the run configuration and the site
  settings taken from a `[clusters.<name>]` table, of which none is shipped. `generate`
  prints the script; `submit` queues it with `sbatch` or starts it as a detached local
  process group and writes a submission record beside the run; `status`, `cancel` and
  `fetch` act on such records. Array jobs over case directories and `afterok`
  dependencies are supported. Tested with stub Slurm commands, golden scripts and real
  local jobs; not yet submitted to a cluster.

### Changed

- `run-index` also reads the submission record (`submission.toml`) inside a run
  directory, without treating it as a reason to call a directory a run, and lists the
  `job_id` it holds in a new CSV column; fields come from the first provenance file that
  has them.

### Fixed

- `run-index` no longer counts `run.toml` as a provenance file by default: run
  configurations carry that name, so a `config/` directory was reported as a run.
- `run-index` prints its tables in full when the output is not a terminal; written to a
  pipe or a file they were cropped to 80 columns.

## 2026-10-28

### Added

- `run-index`: catalogue of DrWatson-style run directories. For each run it reports the
  commit, configuration, hardware, wall time and disk usage read from its TOML provenance
  file through configurable key aliases, so earlier key layouts are understood. It flags
  missing or unreadable provenance, commits that are unknown, dirty or off HEAD, seed
  replicates and repeats, and lists the figures whose run directory has gone. Read-only;
  tested against a synthetic workspace with real git history built at test time.

### Changed

- `HardwareDiagnostics` 0.4.0: one module instead of eleven submodules, the source files
  being plain includes. The extensions add `probe_accelerator(::Val{name})` methods
  instead of registering closures from `__init__`; a backend requested by name that
  yields no device is reported as not loaded or not functional.
- `HardwareDiagnostics` 0.4.0: the benchmark is a plan of `BenchmarkPoint`s
  (`benchmark_plan`) executed by `run_benchmark_plan`, which replace
  `run_cpu_thread_sweep`, `run_cpu_multitype` and `run_accelerator_benchmarks`. The
  dataset gains a leading `stage` column (`thread_sweep`, `element_types`,
  `accelerator`). Every point is extrapolated from the previous size of its own series,
  so the sweep no longer drops a size at every thread count when only its one-thread
  point is predicted too slow. Accelerator speedups refer to the element-type stage for
  every type, `Float32` included.
- `HardwareDiagnostics` 0.4.0: integer operands are ±1, which bounds the partial sums by
  2N instead of 32N and admits `Int16` up to N = 16383. The operands come from one
  generator per element type and size, derived from the seed, so they do not depend on
  the size list and are the same on every engine and device.
- `HardwareDiagnostics` 0.4.0: the cross-engine verification requires each kernel to
  agree with `mul!` within twice the componentwise rounding-error bound
  γ(2N+2)·|A|(|B| + |C|), with √2 for complex types (Higham 2002,
  doi:10.1137/1.9780898718027), instead of a normwise 8·√eps(T). The log reports the
  deviation as a fraction of the bound. `verification_size` is at most 1022 with
  `Float16`.
- `hardware-diagnostics` and `sysinfo` count physical cores from the sysfs CPU topology
  (`core_cpus_list`, or `thread_siblings_list` before Linux 5.3), which covers arm64.
- `plot-benchmarks` classifies rows by the `stage` column when the dataset has one.
- `plot-benchmarks` on CSV 1.1 and CairoMakie 0.15.16; `standalone` declares its
  `Printf` and `Test` compat; the test environment of `hardware-diagnostics` admits JET
  0.13 (after the release of `HardwareDiagnostics` 0.4.0).
- The device-level reading of the accelerator figure moved from the README to
  `reference-runs/README.md`.

### Fixed

- `HardwareDiagnostics` 0.4.0: the device operands of a point or a verification that
  fails are released at once, through `release_device_array!` and each package's
  `unsafe_free!`, instead of being left to the finalizers.
- `reference-runs`: the three failed `Float64` library rows of `apple-m4` read
  `GPUArrays generic`, as the code writes them since 0.3.2; no other field changed.

## 2026-10-26

### Added

- `formatter/format.jl`: the formatting program shared by `check.jl` and the CI gate, with
  `--check` to report differences without applying them.
- CI tests the declared Julia 1.12 floor alongside the current release.
- `hardware-diagnostics` tests run the accelerator stage on a host-backed mock device
  (allocation-limit skip and speedup paths) and `discover_accelerators` on a registered
  probe.
- `plot-benchmarks` validates `--size` against the measured sizes and names the flag of a
  value that does not parse.
- `workspace-audit` flags `untracked` and `stash`, and warns when `--fetch` fails instead
  of silently using the stored refs.

### Changed

- `run.jl --new` is removed; a new tool starts as a pruned copy of `plot-benchmarks/`.
  The dispatcher no longer instantiates a tool's environment in a separate process, the
  entry points doing so themselves.
- `hardware-diagnostics`: `verification_size` defaults to 72, so the padded edge tiles of
  the tiled kernel and the partial work-groups of the naive kernel are part of the
  cross-engine check. `Int8` is no longer offered, its accumulation bound exceeding
  `typemax(Int8)` at every admissible size. A command-line value that does not parse
  names its flag; a TOML syntax error, a missing default `config.toml` and duplicate
  sizes or types are rejected with an `ArgumentError`. `--out-dir` resolves against the
  working directory.
- `plot-benchmarks`: one builder draws both thread-scaling figures, so the per-dataset
  and the cross-host figure share layout, palette fallback and notation
  (S(p) = T₁/T_p). Each cross-host figure chooses its problem size from the rows it
  draws. The throughput figure prefers the element-type stage row over the sweep row at
  the top thread count, shortens device names and omits the legend for a single engine.
  Paths given on the command line resolve against the working directory.
- Dependabot watches `standalone/`; the test environment of `hardware-diagnostics`
  declares its `julia` compat, which stops the spurious stdlib bounds it proposed.
- Manifests resolved on Julia 1.13.3 with KernelAbstractions 0.9.45; actions pinned to
  julia-actions/cache 3.5.0 and setup-julia 3.0.3.
- `hardware-diagnostics` writes its TOML sidecar before the benchmark stages and its CSV
  dataset one row per completed point, flushed as it goes, so a run interrupted by a
  signal, an OOM kill or a scheduler limit keeps its provenance and every measured point.
- KernelAbstractions stays on 0.9 (0.9.45): 0.10 replaces the CPU backend by an OpenCL
  backend on PoCL, which changes what the host kernel engines measure, so adopting it is a
  migration to be decided rather than a bump; Dependabot ignores its minor updates. The
  GPU weak dependencies are bounded to their last series on 0.9 (CUDA 6.4, AMDGPU 2.9,
  Metal 1.11, oneAPI 2.9), the later ones requiring 0.10.

### Fixed

- The three root scripts reported a child killed by a signal as passed, `exitcode` being
  0 for a signalled process; they now test `success` and exit with 128 plus the signal.
- `hardware-diagnostics`: a point stopped by `max_point_seconds` after one sample
  reported a median absolute deviation and a dispersion of 0; both are now empty for
  single-sample points. Datasets written before this version carry 0 there. The warm-up
  evaluation is timed and bounds the cost of a point; an N = 4096 kernel point could run
  four times past the cap.
- `plot-benchmarks`: intermediate ticks of a logarithmic axis outside 10⁻³ to 10⁴ were
  labelled with the nearest power of ten, 2×10⁴ reading 10⁴; labels now carry their
  mantissa in one style per axis. Value labels showed four significant digits near
  100 and 10. A comparison set without accelerator rows aborted instead of skipping the
  figure. The caption of the host figure claimed Float32 and complete sweeps whatever
  the data.
- `workspace-audit`: the porcelain status output was stripped before parsing, so the
  first entry of a dirty repository could be lost and the repository reported clean.
  Git runs with `--no-optional-locks`, so the tool no longer writes `index.lock`. The
  suggested removal command is shell-quoted. A repository without a remote is no longer
  flagged for having no upstream.
- `sysinfo` labels the revision it reports as that of the toolbox checkout.

### Removed

- `TimingSummary.mean_s`, the dead `NON_TOOL_ENVIRONMENTS` of `test.jl` and
  `SuiteResult.exit_code`.

## 2026-09-12

### Changed

- `workspace-audit` searches two levels below the root by default, with `--depth N` to
  choose another; the one-level walk assumed each project directory was itself a
  repository and found nothing in a layout that keeps the repository one level down. The
  walk stops at every repository it meets and reports each entry by its path relative to
  the root, so repositories of the same name are distinguished. An area with no
  repository beneath it is named in the summary.
- The `authors` field of `HardwareDiagnostics` gives the name without an e-mail address,
  matching the copyright line of the LICENSE.

## 2026-09-11

### Added

- `workspace-audit` (tier 2): the git and artifact state of every project directory under
  a workspace root in one command — branch, working-tree cleanliness, distance from the
  upstream branch, stashes, untracked weight with the largest offenders, and
  `*.backup.bundle` / `*.git.backup` artifacts with their age and whether they predate
  `HEAD`. It writes and deletes nothing and uses the network only when `--fetch` is
  passed; otherwise the distance comes from the remote-tracking refs already stored.
  `--dirty-only` narrows the report to what needs attention.
- A test environment for `standalone/`, so tier 2 scripts are no longer covered by the CI
  smoke run alone. The global runner discovers it like any other suite; the scripts
  themselves still run without instantiation. `sysinfo` gains coverage of its
  `/proc/cpuinfo` parsing and its revision lookup.
- `reference-runs/`: the datasets of eight `--stress` runs on eight accelerators of four
  vendors, one directory per device, with a README recording the hardware, the shared
  configuration and the outcome of each run. They are the provenance of the README
  figures and the evidence behind the backend status table. The Apple M4 is the only
  arm64 host of the set and the only run produced off Linux.
- `Backends.vendor_blas_types(backend)`: the element types whose `mul!` reaches the vendor
  library, asked of the backend instead of read from one fixed set.
- `plot-benchmarks --compare [DIR]`: two cross-host figures from every dataset under a
  directory. The accelerator figure stacks the throughput of the library engine, the
  throughput of the tiled KernelAbstractions kernel and their ratio on one element-type
  axis, marking the types served by the generic fallback; the host figure draws the
  speedup and the parallel efficiency of every host processor on one thread axis. Devices
  are pooled across datasets and the size is the largest one measured in all of them.
- `plot-benchmarks --px-per-unit N`, overriding `[figures].px_per_unit` for one export,
  and `[input].comparison_directory` in the configuration.

### Changed

- Every GPU extension of `HardwareDiagnostics` has now run on hardware: four NVIDIA
  devices, two AMD devices, one Intel integrated GPU and one Apple M4, all three engines
  each. The cross-engine verification passed 158 comparisons with none failed; `Float64`
  is absent on Metal, so the M4 contributes 18 of them rather than 20.
- The README figures are the two cross-host figures; the single-host throughput figure
  they replace is no longer shipped. Per-dataset figures remain the tool's default output.
- `plot-benchmarks`: decade tick labels keep one style per axis — plain decimals while
  the axis stays between 10⁻³ and 10⁴, powers of ten otherwise, with 10⁰ and 10¹ always
  written `1` and `10`; ranges narrower than three decades add the 2× and 5×
  intermediates.

### Fixed

- `HardwareDiagnostics` 0.3.2: the library label of a benchmark point assumed that every
  backend serves the BLAS element types and only those. Metal dispatches `Float16` to an
  Apple GEMM and supports no `Float64`, so both were mislabelled. Vendor coverage is now a
  method on the backend, which the Metal extension overrides. The three affected fields of
  the `apple-m4` dataset were corrected to the value the fixed code emits; the `library`
  column carries no measurement, and every other field of that file is unchanged.
- `plot-benchmarks`: an element type a device could not measure was bridged by a straight
  segment, as if it had been measured; lines now break there. Beyond the seven hues of
  the palette an eighth device repeated the first one's colour; the marker and the line
  style now vary once the palette wraps. The grouped legend takes one column per backend
  instead of overflowing the figure width.
- `plot-benchmarks`: the ideal reference S = t of the thread-scaling figure was drawn as
  a two-point segment, a chord of the curve on the logarithmic thread axis; it is now
  sampled along the axis.

## 2026-09-10

### Fixed

- `plot-benchmarks`: the throughput axis raised a `DomainError` when a measured point fell
  below 1 GOP/s, because decade tick labels were built from an integer power of ten; ticks
  below unity now read `0.1`, `0.01`, `0.001`, and bar labels keep three significant
  digits below 1.
- `hardware-diagnostics`: a configuration file whose section is not a table
  (`benchmark = 3`) combined with a command-line override is rejected with an
  `ArgumentError` naming the section instead of a `MethodError`.
- The tool scaffold (`run.jl --new`) declares `TOML`, which the generated entry point
  uses, in the generated `Project.toml`.

### Changed

- `HardwareDiagnostics` 0.3.1: the `CUDA` weak dependency admits the 6.x series; every
  name the extension uses was checked against the CUDA.jl 6.3 sources (the extension
  remains unexecuted on hardware).
- Manifests resolved with Julia 1.13.0, the current stable release; the compat floor
  stays at 1.12.
- `hardware-diagnostics` datasets: a CPU problem size or element type skipped for memory
  or predicted time is recorded at every engine and thread count of its stage, so every
  planned point has a row and the CSV is a complete grid.
- `plot-benchmarks`: the headroom above the throughput bars grows with the axis span, so
  value labels stay clear of the panel caption on wide ranges.

## 2026-09-07

### Added

- `plot-benchmarks` tool: thread-scaling (speedup and parallel efficiency) and throughput
  figures from `hardware-diagnostics` datasets with CairoMakie, sized for print.
- `HardwareDiagnostics` 0.3.0: tiled local-memory KernelAbstractions kernel as the engine
  `ka_tiled`, with the same arithmetic as the naive kernel and the library path; the
  `[benchmark].engines` list selects any subset of `blas`, `ka`, `ka_tiled`; the
  cross-engine verification checks every configured kernel engine against `mul!`.
- `HardwareDiagnostics` 0.2.0: the tool becomes a package with CUDA, AMDGPU, Metal and
  oneAPI package extensions; time-budgeted sampling with minimum, median and median
  absolute deviation; thread sweep bounded by the physical core count; integer element
  types validated against the accumulation bound; dataset columns for the executing
  library, thread counts and a per-point status; provenance sidecar with thread pools,
  repository commit and the GPU package's version report.
- Pinned formatter environment (`formatter/`) used by `check.jl` and CI; `check.jl --check`.
- Dependabot for GitHub Actions and the Julia environments; workflows with read-only
  token permissions and actions pinned by commit.
- `CHANGELOG.md`.

### Changed

- The dispatcher instantiates a tool's environment before launching it, propagates the
  child's exit status, forwards the Julia thread count and looks for standalone scripts
  in `standalone/` only; the test runner instantiates each environment and runs packages
  through `Pkg.test`.
- `sysinfo` reports physical cores from `/proc/cpuinfo`, the BLAS library by name and
  the repository revision of the script's own checkout.
- Ignore patterns restricted to generated outputs and test manifests.

### Removed

- The root `activate.jl`, the script `hardware-diag.jl` and its Manifest (replaced by the
  package and the entry point `hardware-diagnostics.jl`); the `compute_engine` and
  `mode`/`trials` configuration keys (replaced by `engines`, command-line presets and the
  `[sampling]` table).
