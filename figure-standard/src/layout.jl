# Canvas whose height follows the panels it holds.

"""
    size_to_panels!(fig::Figure, rows::Pair{<:Integer, <:Real}...) -> Figure

Fix the height of each listed layout row of `fig`, given as `row => height` in canvas
units with the row index of `fig[row, column]`, and resize the canvas to the height its
layout then measures: legend, panels, decorations, gaps and padding. The width of the
canvas stays as it is. Called last, once every block is in place. For a panel whose
shape is prescribed, such as equal scales on both axes, the canvas follows the panel
instead of the panel shrinking inside a fixed canvas. Returns `fig`.

Every row whose height its content does not settle, which is every row of axes, must be
listed: a row left open would take up the change in place of the canvas. Rows of legends
and labels have the height of their content and are left out.

Throws `ArgumentError`, before anything is changed, when no pair is given, when a row is
listed twice or is not a row of the layout, when a height is not positive and finite,
and when a row that is not listed has no height of its own.

# Example
```julia
limits!(ax, -3, 3, -2, 2)                    # equal scales: six units by four
width = ax.scene.viewport[].widths[1]
size_to_panels!(fig, 2 => width * 4 / 6)     # the axis is in row 2
```
"""
function size_to_panels!(fig::Figure, rows::Pair{<:Integer, <:Real}...)
    isempty(rows) && throw(ArgumentError("give at least one pair row => height"))
    layout = fig.layout
    # rows are counted as in fig[row, column]; a layout grown upwards starts below one
    first_row = 1 + layout.offsets[1]
    last_row = layout.size[1] + layout.offsets[1]
    listed = Int[first(pair) for pair in rows]
    allunique(listed) || throw(ArgumentError("a row is listed twice: $listed"))
    for (row, height) in rows
        first_row <= row <= last_row || throw(
            ArgumentError(
                "row $row is not a row of the layout, which has the rows " *
                "$first_row to $last_row",
            ),
        )
        check_positive_finite("height of row $row", height)
    end
    for row in first_row:last_row
        row in listed && continue
        determinedirsize(row, layout, Row()) === nothing && throw(
            ArgumentError(
                "row $row has no height of its own and is not listed; it would take " *
                "up the change in place of the canvas",
            ),
        )
    end
    for (row, height) in rows
        rowsize!(layout, row, Fixed(Float64(height)))
    end
    width = size(fig.scene)[1]
    resize_to_layout!(fig)
    # a layout that settles its own width would change that of the canvas as well
    size(fig.scene)[1] == width || resize!(fig, width, size(fig.scene)[2])
    return fig
end

# layoutobservables and entrygroups are not public API of Makie; its version is bounded in
# [compat], and the tests of fit_legend! pin the behaviour relied on

"Whether `legend` reaches into the figure padding of `fig` on the left or the right."
function legend_overflows(fig::Figure, legend::Legend)
    box = legend.layoutobservables.computedbbox[]
    margin = standard_sizes(; fontsize = figure_fontsize(fig)).padding
    return box.origin[1] < margin - 0.5 ||
           box.origin[1] + box.widths[1] > size(fig.scene)[1] - margin + 0.5
end

"""
    fit_legend!(fig::Figure, legend::Legend) -> Legend

Makes a horizontal legend that is wider than the canvas of `fig` fit, and returns it. A
legend of several groups is set as one row per group, the entries of a group side by
side and the group titles in a column on the left; a legend of one group has its entries
wrapped into rows; a legend that fits is left as it is. Only the attributes
`orientation`, `nbanks`, `groupgap`, `tellheight` and `tellwidth` of the legend are
changed. A legend still too wide with one entry per row is left that way. The limits of
the axes are settled first, as an export does, and only a legend set horizontally is
changed.

Called once the legend and the axes are in place, before [`size_to_panels!`](@ref).

# Example
```julia
fig = Figure(size = canvas_size(; column = true))
ax = Axis(fig[2, 1])
# ... plots with labels ...
legend = Legend(fig[1, 1], ax)
fit_legend!(fig, legend)
```
"""
function fit_legend!(fig::Figure, legend::Legend)
    groups = legend.entrygroups[]
    isempty(groups) && return legend
    longest = maximum(length(last(group)) for group in groups)
    longest == 0 && return legend
    legend.orientation[] == :horizontal || return legend
    # Makie settles the limits of the axes when a figure is displayed or saved; the tick
    # labels, and with them the place of the legend, follow the limits. The function is
    # not public API of Makie; the tests of fit_legend! pin the behaviour relied on
    Makie.update_state_before_display!(fig)
    legend_overflows(fig, legend) || return legend
    if length(groups) > 1
        # one row per group: a vertical legend lays its groups out top to bottom and the
        # banks of a group side by side
        legend.orientation = :vertical
        legend.tellheight = true
        legend.tellwidth = false
        legend.groupgap = legend.rowgap[]
        legend.nbanks = longest
        while legend_overflows(fig, legend) && legend.nbanks[] > 1
            legend.nbanks = legend.nbanks[] - 1
        end
    else
        while legend_overflows(fig, legend) && legend.nbanks[] < longest
            legend.nbanks = legend.nbanks[] + 1
        end
    end
    return legend
end

"Passes of [`align_labels!`](@ref) at most: a layout that changes can change the ticks."
const ALIGN_PASSES = 3

"Distance [canvas units] within which two edges of frames or colour bars count as one."
const EDGE_TOLERANCE = 1.0

"Passes of [`fit_margins!`](@ref) at most."
const MARGIN_PASSES = 4

# tight_*ticklabel_spacing!, the ticklabelspace of a colour bar, the padding of the layout
# as GridLayoutBase.Outside and GridLayoutBase.update! are not public API of Makie; its
# version is bounded in [compat], and the tests of align_labels! and fit_margins! pin the
# behaviour relied on

"""
    align_labels!(fig::Figure) -> Figure

Give the axes of `fig` whose frames share the edge on which an axis stands the largest
tick-label space of their group, so that their axis labels stand on one line whatever the
width of their tick labels, and return `fig`. The edge is the left one for y-axes on the
left, the right one for y-axes on the right, the bottom one for x-axes at the bottom and
the top one for x-axes at the top; edges within one canvas unit of each other are shared.
An axis whose tick labels or axis label on that side are hidden is left out, and a group
of one is left alone. A tick-label space that a member of a group has been given before
counts with the measured ones, so that no space is reduced. Vertical colour bars that share their left edge and horizontal ones
that share their bottom edge are treated the same way through their `ticklabelspace`.
Since a layout that changes can change the ticks, the alignment is repeated, three
passes at most.

The tick-label space of the axes and colour bars concerned is fixed from then on and no
longer follows their ticks, so the function is called once limits and ticks are final.
The limits are settled first, as an export does.

# Example
```julia
ax_top = Axis(fig[1, 1]; ylabel = "Amplitude")      # tick labels such as −1.0
ax_bottom = Axis(fig[2, 1]; ylabel = "Residual")    # tick labels such as 0.002
# ... plots, limits ...
align_labels!(fig)
```
"""
function align_labels!(fig::Figure)
    for _ in 1:ALIGN_PASSES
        Makie.update_state_before_display!(fig)
        changed = false
        axis_blocks = [block for block in fig.content if block isa Axis]
        # the side an axis stands on, the edge of its frame there, and its direction
        sides = (
            (ax -> ax.yaxisposition[] == :left, ax -> viewport_corners(ax.scene)[1], :y),
            (ax -> ax.yaxisposition[] == :right, ax -> viewport_corners(ax.scene)[3], :y),
            (ax -> ax.xaxisposition[] == :bottom, ax -> viewport_corners(ax.scene)[2], :x),
            (ax -> ax.xaxisposition[] == :top, ax -> viewport_corners(ax.scene)[4], :x),
        )
        for (on_side, edge, direction) in sides
            members = filter(axis_blocks) do ax
                on_side(ax) || return false
                return direction === :y ?
                       (ax.yticklabelsvisible[] && ax.ylabelvisible[]) :
                       (ax.xticklabelsvisible[] && ax.xlabelvisible[])
            end
            done = falses(length(members))
            for i in eachindex(members)
                done[i] && continue
                group = [
                    j for j in eachindex(members) if !done[j] &&
                        abs(edge(members[j]) - edge(members[i])) <= EDGE_TOLERANCE
                ]
                done[group] .= true
                length(group) > 1 || continue
                # a space given before counts with the measured ones: none is reduced
                given = [
                    direction === :y ? members[j].yticklabelspace[] :
                    members[j].xticklabelspace[] for j in group
                ]
                measured = [
                    direction === :y ? Makie.tight_yticklabel_spacing!(members[j]) :
                    Makie.tight_xticklabel_spacing!(members[j]) for j in group
                ]
                before = [
                    g isa Real ? Float64(g) : Float64(m) for (g, m) in zip(given, measured)
                ]
                common = max(maximum(measured), maximum(before))
                for j in group
                    if direction === :y
                        members[j].yticklabelspace = common
                    else
                        members[j].xticklabelspace = common
                    end
                end
                changed |= any(space -> abs(space - common) > LAYOUT_TOLERANCE, before)
            end
        end
        # colour bars that share an edge: the same space for their tick labels
        bars = [
            block for block in fig.content if
            block isa Colorbar && block.ticklabelsvisible[] && block.labelvisible[]
        ]
        for vertical in (true, false)
            members = filter(bar -> bar.vertical[] == vertical, bars)
            bar_edge =
                bar -> corners(bar.layoutobservables.computedbbox[])[vertical ? 1 : 2]
            done = falses(length(members))
            for i in eachindex(members)
                done[i] && continue
                group = [
                    j for j in eachindex(members) if !done[j] &&
                        abs(bar_edge(members[j]) - bar_edge(members[i])) <= EDGE_TOLERANCE
                ]
                done[group] .= true
                length(group) > 1 || continue
                given = [members[j].ticklabelspace[] for j in group]
                measured = [Makie.tight_ticklabel_spacing!(members[j]) for j in group]
                before = [
                    g isa Real ? Float64(g) : Float64(m) for (g, m) in zip(given, measured)
                ]
                common = max(maximum(measured), maximum(before))
                for j in group
                    members[j].ticklabelspace = common
                end
                changed |= any(space -> abs(space - common) > LAYOUT_TOLERANCE, before)
            end
        end
        changed || break
    end
    Makie.update_state_before_display!(fig)
    return fig
end

"""
    fit_margins!(fig::Figure; margin::Real =
                 standard_sizes(; fontsize = figure_fontsize(fig)).padding / 2) -> Figure

Widen the padding of `fig` on each side by as much as the ink of a string outside the
axes (tick label, axis label, legend entry, label) comes closer to the edge of the
canvas than `margin` canvas units, and return `fig`. The padding is never reduced; the
widening is repeated, four passes at most, since the layout changes with it. The default
`margin` is half the padding of the theme, 5 units at the base size, which the standard
layout always leaves, so a figure of the standard is not changed. A canvas whose rows have
fixed heights, after [`size_to_panels!`](@ref), grows in height by what is added above
and below; its width is kept. Markers, lines and annotations are not looked at: the frame
of the axis cuts them, and [`layout_findings`](@ref) reports them. The limits are settled
first, as an export does.

Throws `ArgumentError` when `margin` is negative or not finite, and when the padding is
to be widened and the layout of `fig` does not carry it as `Outside` padding.

# Example
```julia
fig = Figure(size = canvas_size())
ax = Axis(fig[1, 1]; xticklabelrotation = π / 4)
# ... plots ...
fit_margins!(fig)
```
"""
function fit_margins!(
    fig::Figure;
    margin::Real = standard_sizes(; fontsize = figure_fontsize(fig)).padding / 2,
)
    (isfinite(margin) && margin >= 0) ||
        throw(ArgumentError("margin must be non-negative and finite, got $margin"))
    for _ in 1:MARGIN_PASSES
        Makie.update_state_before_display!(fig)
        width, height = size(fig.scene)
        left = right = bottom = top = 0.0
        for drawn in drawn_texts(fig)
            drawn.axis === nothing || continue
            left = max(left, margin - drawn.box[1])
            bottom = max(bottom, margin - drawn.box[2])
            right = max(right, drawn.box[3] - (width - margin))
            top = max(top, drawn.box[4] - (height - margin))
        end
        # an excess below the tolerance is none
        left, right, bottom, top = (
            excess > LAYOUT_TOLERANCE ? excess : 0.0 for
            excess in (left, right, bottom, top)
        )
        max(left, right, bottom, top) > 0 || break
        mode = fig.layout.alignmode[]
        mode isa Makie.GridLayoutBase.Outside || throw(
            ArgumentError(
                "cannot widen the padding: the layout of the figure does not carry it " *
                "as Outside padding",
            ),
        )
        padding = mode.padding
        fig.layout.alignmode = Makie.GridLayoutBase.Outside(
            padding.left + left,
            padding.right + right,
            padding.bottom + bottom,
            padding.top + top,
        )
        # the layout follows a changed padding only after update!
        Makie.GridLayoutBase.update!(fig.layout)
        # a row of fixed height cannot give way: the canvas grows, at its width
        resize_to_layout!(fig)
        size(fig.scene)[1] == width || resize!(fig, width, size(fig.scene)[2])
    end
    return fig
end
