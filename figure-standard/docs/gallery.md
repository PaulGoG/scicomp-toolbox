# Gallery

Eight figures: one per composition type of the standard layout and one for two panels
side by side, drawn under `theme_standard()` from synthetic data. Every figure is on the
canvas of its type at the base font size 26, and the images below are those canvases at
4/3 pixel per unit. The data come from a seeded generator and stand for nothing measured.

```bash
julia run.jl figure-standard --out-dir plots/gallery          # the figures as PDF, each at the printed width of its canvas
julia figure-standard/docs/render.jl                          # the images of this page
```

The second command redraws the images and writes `assets/PROVENANCE.toml`: the commit,
the SHA-256 of the drawing sources (`src/*.jl`, `gallery/gallery.jl`, `config.toml`) and
the seed the images were drawn from, the version of every package loaded to draw them,
and the size and SHA-256 of every file. The test suite compares the images with that
record and the recorded digest with the sources as they are, so an image older than its
code fails the suite.

## Time series, stacked dashboard

Canvas 1200 × 1130: two main panels and a strip on the wide canvas. The legend is at the
top with one group per channel, the shared time axis is labelled once, the event band
runs through the three panels, the twin axis carries its tick labels in the colour of its
series, and the mean of each smoothed channel stands at the end of its line.

![Stacked dashboard over 48 hours: temperatures of two channels, raw and smoothed, pressure anomaly with relative humidity on a twin axis, and samples lost per hour in a strip, with a maintenance band through all three panels](assets/time-series.png)

## Log–log scaling with theory

Canvas 900 × 780: a main panel and a ratio strip. The theory line lies beneath the
markers, the fitted slope with its standard error is a legend entry, the floor is
labelled at its free end, and the strip shows the ratio to the theory about a unity
guide. Two decades lie inside the range of the step size, so its axis takes the 2× and
5× ticks, in plain decimals.

![Error of a fourth-order scheme against step size on logarithmic axes, with the theory line, the fitted slope in the legend, a labelled roundoff floor, and a strip with the ratio of error to theory](assets/scaling.png)

## Spectra and residuals

Canvas 900 × 780. Two families of curves, data solid and fit dashed in a darker shade of
the family colour, under a legend with one group per family. The peak frequency of each
channel, the frequency of its largest sample on the 0.5 Hz grid of the spectrum, stands
on a line between the panels in the colour of the channel, and the noise floor is
labelled in a muted colour.

![Power spectral densities of two channels with a resonance each, data and fit, a labelled noise floor, the two peak frequencies between the panels, and a strip with the ratio of data to fit](assets/spectrum.png)

## Two-dimensional parameter plane

Canvas 900 wide, its height taken from the panel. The two offsets are commensurate, so
the plane has equal scales and limits symmetric about zero, and `size_to_panels!` gives
the canvas the height the square panel asks for. Both axes carry their common factor at
the axis end, and the class fractions are legend entries.

![Scatter of two offsets in a square plane with equal scales: interior samples as circles, prior-limited samples as squares on a dashed prior bound, the fraction of each class in the legend](assets/parameter-plane.png)

## Categorical state chart

Canvas 1200 × 600. Categories on the y-axis with horizontal labels, the run index on
the x-axis. Marker shape encodes the discipline and colour the state, in two legend
groups; a failed run is hollow, so that it stands out without colour as well.

![Sixty runs by index against five partitions, the marker shape giving the discipline and the colour the state, failed runs hollow, with the count of failed runs in the corner](assets/state-chart.png)

## Heat map of a field

Canvas 900 wide, its height taken from the panel. A perceptually uniform colour map, a
colour bar as high as the axis with its unit, and overlays in one colour of high
contrast. The domain is three units by two, and the panel keeps that shape.

![Heat map of the potential of two opposite line charges with dashed equipotential contours, a colour bar of the height of the axis, and one labelled trajectory in white](assets/field.png)

## Posterior corner plot

Canvas 900 × 900. The layers are the defaults of PairPlots: marginals on the diagonal
with their intervals as titles, and the injected values as lines in every panel.

![Corner plot of the posterior samples of chirp mass, mass ratio and effective spin, with the marginal distributions on the diagonal and the injected values marked](assets/corner.png)

## Two panels side by side

Canvas 1200 × 600. Two cases of one quantity belong on one canvas, not in two subfigures
that the manuscript shrinks to half the text width: the panels share the amplitude axis,
whose tick labels stand once, and one legend at the top serves both. Each panel names its
case in the upper left corner, and the unity guide is labelled at its free end.

![Amplitude ratio of a driven damped oscillator against the frequency ratio for damping ratios 0.05 and 0.20, measurements and model, in two panels with a shared logarithmic amplitude axis and one legend](assets/comparison.png)
