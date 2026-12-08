# figure-audit

Checks exported figures (PDF, PNG, SVG) against the printed column width and the
typographic requirements of a manuscript: the exported width against the target column,
the height once printed, the page count, font embedding and subsetting, the smallest text
size after LaTeX has scaled the figure, the resolution of raster content, and whether a
PNG has a vector version beside it. The tool prints one line per figure and exits with a
non-zero status when a figure fails, so that it can gate a manuscript build. Poppler comes
through `Poppler_jll`, so nothing is installed on the system; the figures are only read.

```
figure-audit/
├── activate.jl                  # environment activation
├── config.toml                  # column widths, typographic and raster limits; validated on load
├── figure-audit.jl              # entry point, readers and checks
├── Project.toml                 # Poppler_jll and Cairo; Test serves the test suite only
├── README.md
└── test/
    └── runtests.jl              # fixtures drawn with Cairo at test time; parsing, checks, report, CSV, CLI
```

## Usage

```bash
julia run.jl figure-audit paper/figures --column double
julia run.jl figure-audit paper/figures/spectrum.pdf --width 120
julia run.jl figure-audit paper/figures --strict --verbose
julia run.jl figure-audit paper/figures --csv figure-audit.csv
```

Paths resolve against the working directory. A directory contributes its PDF, PNG and SVG
files, not those of its subdirectories; an audit that finds no figure is an error. The
target width is the one given by `--width`,
for a declared artwork width, else that of the column named by `--column`, else that of
`[columns].default`.

```
PASS  spectrum.pdf
FAIL  residuals.pdf  size: 150.0 mm wide, target 178.0 ± 1.0 mm (LaTeX would scale by 1.187)
WARN  map.png  vector: vector version available: map.pdf
3 figures: 1 failed, 1 with warnings, 1 passed
```

A figure line lists its failed checks and then its warnings; `--verbose` adds every check
on its own line. The exit status is 0 when no figure fails, 1 when one does, and 2 for an
invalid argument or configuration; under `--strict` a warning counts as a failure. A build
can run the audit before LaTeX and stop on a non-zero status. The gate does not cover
what the checks skip: the width of a PNG without a pHYs chunk or of an SVG without a
size, and text in SVG files; a raster embedded in a PDF and numerals too small in a
figure without readable text only warn. `--no-ocr` leaves the numerals of such figures
unmeasured for the run, whatever `[ocr].enabled` says. `--csv FILE` writes one row per
check with the exported size and the scale factor, to `FILE#1`, `FILE#2`, ... when the
file exists.

## Checks

| Check | Formats | Pass condition | Otherwise |
| :--- | :--- | :--- | :--- |
| `size` | PDF, PNG, SVG | exported width within `tolerance_mm` of the target | fail, with the factor LaTeX would scale by; skip for a PNG without physical size |
| `height` | PDF, PNG, SVG | height scaled to the target width at most `max_height_mm`; a PNG without physical size is taken at its pixel aspect ratio | fail; skip for an SVG without a size |
| `pages` | PDF | one page | warn |
| `fonts` | PDF | every font embedded and subset, none of Type 3 | fail when a font is not embedded; warn for Type 3 or an unsubset font, fail for the latter under `require_subset` (Type 3 fonts carry no subset tag and are exempt); info for live SVG text |
| `text_size` | PDF | smallest lettering, scaled to the target width, at least `min_font_pt`; smallest sub- or superscript at least `min_script_pt` | fail |
| `numerals` | PNG, PDF without text | median height of the digits of the numerals found by OCR, measured in the render, at least `min_digit_mm` | warn; skip when Tesseract is not installed or fails, when fewer than three numerals are read, or with `--no-ocr` |
| `raster` | PNG, PDF, SVG | PNG: pixel width over the target width at least `min_dpi`; PDF: every embedded image at least `min_dpi` once printed, along its coarser axis | fail for a PNG; warn for a PDF, and for any image embedded in an SVG |
| `vector` | PNG | no PDF or SVG of the same name in the directory | warn |
| `colour` | PNG, PDF | information only: colour type and bit depth, colour spaces of embedded images | info |

A check that does not apply to a format is reported as skipped. A file that cannot be
parsed carries the single check `readable`, which fails.

## How sizes are read

The width and height of a PDF are those of the CropBox of its first page as `pdfinfo`
reports them, which is the box LaTeX includes, turned when the page carries a rotation of
90° or 270°. A PNG records a physical size only in its pHYs chunk, as horizontal and
vertical pixels per metre; without it the width is unknown and only the resolution at the
target width is checked. An SVG gives its size in the `width` and `height` attributes of
the root element, in pt, pc, px (0.75 pt), mm, cm or in. A missing one follows from the
other and the aspect ratio of the viewBox; with neither, the viewBox is taken in px.

Text sizes come from `pdftohtml -xml -zoom 3`, which lists the text runs of the first
page with their boxes and font sizes, scaled by the zoom. Dividing by the ratio of the
reported page width to that of the MediaBox gives them in points. The reported sizes are
whole numbers of a third of a point, rounded to the nearest, so a size is known to
±0.17 pt, times the scale to the printed width. A size that reads at its minimum or
above passes, one that reads below it by more than that fails, and one that reads below
it by less may be at the minimum: it gives a warning, which `--strict` counts as a
failure. A pass therefore holds to within that resolution: a size that reads at its
minimum may have been set a sixth of a point, times the scale, below it. The page width
`pdftohtml` reports is cut to a whole number as well, which raises a reading by up to
0.3 % on a figure 40 mm wide and is not counted. The
resolution of an image embedded in a PDF is the one `pdfimages -list` reports for the
page, divided by the scale factor. An SVG produced by Cairo or Makie draws glyphs as
outlines; only live `<text>` elements are counted, and their fonts depend on where the
file is rendered.

Sub- and superscripts are held to `min_script_pt` instead of `min_font_pt`, since
publishers state a lower floor for them. The default of 5.5 pt follows from the
exponents, which are drawn at two thirds of their label: 5.5 pt is the exponent of
lettering of 8.3 pt, the floor `FigureStandard` holds its figures to. Elsevier asks for
6 pt, which `min_script_pt = 6.0` sets.

A run is a script by its place beside a larger run, not by its size alone. In upright
text, a script begins where a run at least a third larger ends, or ends where it begins,
on its line and off its baseline by at least a tenth of the larger size. pdftohtml
reports a run turned by a quarter only by the origin of its string, as if it were upright
there, without its extent or its direction; in turned text a script therefore stands
beside the baseline of a larger run, shifted across the line by a tenth to a whole font
size of that run, and within its reach along the line, one font size per character and
one more. Text set smaller on the baseline of its neighbour, such as a unit after its
quantity, is lettering, and so is small lettering standing by itself: both are judged
against `min_font_pt`. Digits that continue a script, of its size and on its baseline,
count with it, such as the `12` after the minus sign of `10⁻¹²`, which pdftohtml reports
as a run of its own.

A raster figure, or a PDF whose text was converted to outlines, gives `text_size`
nothing to read; its numerals are measured by OCR instead. The figure is rendered at
`render_dpi` at the printed width, a PDF within its CropBox, and Tesseract reads the
render twice with the language data named by `language`: with `--psm 11`, which finds
sparse text such as tick labels, and with `--psm 6`, which finds single digits that the
first passes over. Tesseract only says where the numbers are. Every word that reads as a
number with a confidence of at least `min_confidence` is measured in the render itself:
the ink inside its box falls into glyphs, and the height is that of the glyphs that
stand on the baseline at the full height of the word, so that the margin of the box, a
minus sign, a decimal point and a raised exponent do not count. A glyph that fills its
box is a tick mark or a rule, which Tesseract reads as a 1, and is left out; so is a
number that stands raised or lowered beside another word holding a digit, the exponent
of a power of ten read as a number of its own. A number read in both passes counts
once, also where one pass reads it whole and the other in parts, and numbers with a
decimal comma are left out, since the comma descends below the digits. The median of these heights is compared with `min_digit_mm`.

The height is that of the ink of the digits. In Computer Modern they are 0.67 to 0.69 em
high, round digits reaching below the baseline and above the flat ones, and about
0.73 em in DejaVu Sans, so the default of 1.6 mm is about 6.7 pt in Computer Modern and
6.2 pt in DejaVu Sans. On tick labels drawn at a known size, upright, the measurement
agrees with the outlines of the glyphs to a pixel of the render, 0.04 mm at 600 dpi and
0.17 mm at 150 dpi, where it reads about a pixel low.
What it does not read: tick labels turned by 45° are not recognised by Tesseract, and
neither are most powers of ten; a figure whose only numerals are of these kinds is
skipped for having fewer than three numerals read, which the detail of the check states.
Digits are told from the ground by luminance, so lettering in a colour as light or as
dark as its ground is not measured, and old-style figures, which do not share a height,
are outside what the measurement assumes. The result names the Tesseract version, since
the reading depends on that program and its language data. Recognition has errors of its own, so a
low median warns and does not fail.
Tesseract is a system program (`dnf install tesseract` or `apt install tesseract-ocr`);
without it the check is skipped.

## Configuration

`config.toml` holds the column widths, the width tolerance and the largest printed height
(`[columns]`), the smallest sizes of lettering and of sub- and superscripts and whether
unsubset fonts fail (`[typography]`), the smallest raster resolution (`[raster]`), and
the OCR measurement of figures without readable text: whether it runs, the Tesseract
executable, the render resolution, the lowest word confidence, the language data
Tesseract reads with (`language`), the largest render made for OCR in megapixels
(`max_megapixels`) and the smallest numeral height (`[ocr]`). Absent keys take the shipped defaults;
unknown keys and out-of-range values are rejected with a message naming the key.

## Tests

```bash
julia test.jl figure-audit
```

A manifest resolved with Julia 1.13 does not load under 1.12: `Zstd_jll` became a
standard library in 1.13 and is recorded there without a tree hash, and Poppler reaches
it through Libtiff at load time. Delete `figure-audit/Manifest.toml` before running a
clone under an older release than the one that resolved it.

The suite draws its fixtures with Cairo in `mktempdir()`, so none is committed: a PDF at
double-column width with text at 9 and 7.5 pt, a narrower one, a tall two-page one, one
without text and one with an embedded raster, a PNG with a pHYs chunk inserted at 300 dpi
and a vector sibling, a PNG without physical size, an SVG, a PDF that references
Helvetica without embedding it, and two broken files. Test is in the environment for
this reason only; the tool itself loads Cairo to render PNG figures for OCR. The suite
checks the settings validation, the PNG, SVG and PDF readers, every check on these
fixtures, the file collection, the report, the CSV and the command line. The parsers of
the `pdffonts` and `pdfimages` tables are tested on literal output, page boxes and
rotation on PDF files written by hand. The reading of text runs is tested on literal
`pdftohtml` output, the classification of scripts on runs set by hand at the limits of
each rule and on labels drawn with an exponent, upright and turned. The measurement of
the digits is tested on renders set by hand, with a decimal point, a minus sign, an
exponent and a rule beside them. The OCR runs through a stand-in for Tesseract that
returns a fixed reading and records the size of the render it was given, on figures that
show blocks of known height where that reading has its numbers; where Tesseract is
installed, numerals drawn at a known size are read with it and compared with the height
of their ink.
