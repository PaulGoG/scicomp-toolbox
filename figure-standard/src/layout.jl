# Canvas whose height follows the panels it holds.

"""
    size_to_panels!(fig::Figure, rows::Pair{<:Integer, <:Real}...) -> Figure

Fix the height of each listed layout row of `fig`, given as `row => height` in canvas
units with the row index of `fig[row, column]`, and resize the canvas to the height its
layout then measures: legend, panels, decorations, gaps and padding. The width of the
canvas stays as it is. Called once every block is in place, before
[`align_labels!`](@ref) and [`fit_margins!`](@ref). For a panel whose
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

"""
Part of a widening of the padding by which the text it was made for has to come in, for
[`fit_margins!`](@ref) to keep the widening.
"""
const MARGIN_PROGRESS = 0.25

# tight_*ticklabel_spacing!, the ticklabelspace of a colour bar, the padding of the layout
# as GridLayoutBase.Outside and GridLayoutBase.update! are not public API of Makie; its
# version is bounded in [compat], and the tests of align_labels! and fit_margins! pin the
# behaviour relied on

"Whether the label `text` of an axis or a colour bar has anything to show."
has_text(text) = !all(isspace, plain_string(text))

"""
    common_space!(members, edge, space, measure!) -> Bool

Give the `members` whose `edge(member)` agree to within `EDGE_TOLERANCE` one tick-label
space: the largest of the spaces `measure!(member)` finds, which it also sets, and of
those the attribute `space(member)` held before. A member that measures no finite
space, having no tick label, keeps what it had and does not count; a group of fewer than
two is left as it was. Returns whether a space changed by more than the tolerance.
"""
function common_space!(members, edge, space, measure!)
    changed = false
    done = falses(length(members))
    for i in eachindex(members)
        done[i] && continue
        group = [
            j for j in eachindex(members) if
            !done[j] && abs(edge(members[j]) - edge(members[i])) <= EDGE_TOLERANCE
        ]
        done[group] .= true
        length(group) > 1 || continue
        given = [space(members[j])[] for j in group]
        measured = Float64[measure!(members[j]) for j in group]
        kept = [n for n in eachindex(group) if isfinite(measured[n])]
        if length(kept) < 2
            # measuring has set the spaces: they go back to what they were
            foreach(n -> space(members[group[n]])[] = given[n], eachindex(group))
            continue
        end
        # a space given before counts with the measured ones: none is reduced
        before = [given[n] isa Real ? Float64(given[n]) : measured[n] for n in kept]
        common = max(maximum(measured[kept]), maximum(before))
        for n in eachindex(group)
            space(members[group[n]])[] = n in kept ? common : given[n]
        end
        changed |= any(value -> abs(value - common) > LAYOUT_TOLERANCE, before)
    end
    return changed
end

"""
    align_labels!(fig::Figure) -> Figure

Give the axes of `fig` whose frames share the edge on which an axis stands the largest
tick-label space of their group, so that their axis labels stand on one line whatever the
width of their tick labels, and return `fig`. The edge is the left one for y-axes on the
left, the right one for y-axes on the right, the bottom one for x-axes at the bottom and
the top one for x-axes at the top; edges within one canvas unit of each other are shared.
An axis whose tick labels or axis label on that side are hidden, or whose label is empty,
is left out, and a group of one is left alone. A tick-label space that a member of a
group has been given before counts with the measured ones, so that no space is reduced.
Colour bars that share the edge on which their ticks stand are treated the same way
through their `ticklabelspace`. Since a layout that changes can change the ticks, the
alignment is repeated, three passes at most.

The tick-label space is what differs between the panels of a figure drawn under one
theme. The other lengths between a frame and its label, the width of the spine, the size
and alignment of the ticks and the pads of tick labels and label, are left as they are:
an axis that changes one of them stands off by the difference.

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
    # the side an axis stands on, the edge of its frame there, and what belongs to it
    sides = (
        (
            :left,
            1,
            ax -> ax.yaxisposition[],
            ax -> ax.yticklabelsvisible[],
            ax -> ax.ylabelvisible[],
            ax -> ax.ylabel[],
            ax -> ax.yticklabelspace,
            Makie.tight_yticklabel_spacing!,
        ),
        (
            :right,
            3,
            ax -> ax.yaxisposition[],
            ax -> ax.yticklabelsvisible[],
            ax -> ax.ylabelvisible[],
            ax -> ax.ylabel[],
            ax -> ax.yticklabelspace,
            Makie.tight_yticklabel_spacing!,
        ),
        (
            :bottom,
            2,
            ax -> ax.xaxisposition[],
            ax -> ax.xticklabelsvisible[],
            ax -> ax.xlabelvisible[],
            ax -> ax.xlabel[],
            ax -> ax.xticklabelspace,
            Makie.tight_xticklabel_spacing!,
        ),
        (
            :top,
            4,
            ax -> ax.xaxisposition[],
            ax -> ax.xticklabelsvisible[],
            ax -> ax.xlabelvisible[],
            ax -> ax.xlabel[],
            ax -> ax.xticklabelspace,
            Makie.tight_xticklabel_spacing!,
        ),
    )
    for _ in 1:ALIGN_PASSES
        Makie.update_state_before_display!(fig)
        changed = false
        axis_blocks = [block for block in fig.content if block isa Axis]
        for (side, corner, position, ticklabels, labelled, label, space, measure!) in sides
            members = filter(axis_blocks) do ax
                return position(ax) == side &&
                       ticklabels(ax) &&
                       labelled(ax) &&
                       has_text(label(ax))
            end
            edge = ax -> viewport_corners(ax.scene)[corner]
            changed |= common_space!(members, edge, space, measure!)
        end
        # colour bars: the edge is the one their ticks stand on
        bars = [
            block for block in fig.content if block isa Colorbar &&
                block.ticklabelsvisible[] &&
                block.labelvisible[] &&
                has_text(block.label[])
        ]
        for vertical in (true, false), flipped in (true, false)
            members =
                filter(bar -> bar.vertical[] == vertical && bar.flipaxis[] == flipped, bars)
            corner = vertical ? (flipped ? 3 : 1) : (flipped ? 4 : 2)
            edge = bar -> corners(bar.layoutobservables.computedbbox[])[corner]
            changed |= common_space!(
                members,
                edge,
                bar -> bar.ticklabelspace,
                Makie.tight_ticklabel_spacing!,
            )
        end
        changed || break
    end
    Makie.update_state_before_display!(fig)
    return fig
end

"""
    margin_excess(fig::Figure, margin) -> Vector{Float64}

By how much the ink of the strings outside the axes of `fig` comes closer to the left,
right, bottom and top edge of the canvas than `margin` [canvas units], an excess below
the tolerance counted as none. The limits are settled first.
"""
function margin_excess(fig::Figure, margin)
    Makie.update_state_before_display!(fig)
    width, height = size(fig.scene)
    excess = zeros(4)
    for drawn in drawn_texts(fig)
        drawn.axis === nothing || continue
        excess[1] = max(excess[1], margin - drawn.box[1])
        excess[2] = max(excess[2], drawn.box[3] - (width - margin))
        excess[3] = max(excess[3], margin - drawn.box[2])
        excess[4] = max(excess[4], drawn.box[4] - (height - margin))
    end
    return [value > LAYOUT_TOLERANCE ? value : 0.0 for value in excess]
end

"""
    layout_padding(fig::Figure) -> Vector{Float64}

The padding of the layout of `fig` on its left, right, bottom and top side. Throws
`ArgumentError` when the layout does not carry its padding as `Outside` padding.
"""
function layout_padding(fig::Figure)
    mode = fig.layout.alignmode[]
    mode isa Makie.GridLayoutBase.Outside || throw(
        ArgumentError(
            "cannot widen the padding: the layout of the figure does not carry it " *
            "as Outside padding",
        ),
    )
    padding = mode.padding
    return Float64[padding.left, padding.right, padding.bottom, padding.top]
end

"""
    set_padding!(fig::Figure, padding, least_height) -> Figure

Give the layout of `fig` the `padding` (left, right, bottom, top) and let the layout
follow. Rows of fixed height cannot give way: the canvas takes the height its layout then
measures, never less than `least_height`, at its width.
"""
function set_padding!(fig::Figure, padding, least_height)
    width = size(fig.scene)[1]
    fig.layout.alignmode = Makie.GridLayoutBase.Outside(padding...)
    # the layout follows a changed padding only after update!
    Makie.GridLayoutBase.update!(fig.layout)
    resize_to_layout!(fig)
    height = max(size(fig.scene)[2], least_height)
    size(fig.scene) == (width, height) || resize!(fig, width, height)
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
layout always leaves, so a figure of the standard is not changed. A canvas whose rows
have fixed heights, after [`size_to_panels!`](@ref), grows in height by what is added
above and below; its width is kept, and it never becomes lower than it was.

A widening that does not bring its string in, by a quarter of its amount at least, is
taken back and not tried again: a string wider than the canvas, or one beside a column
of fixed width, cannot be given room by padding, and [`layout_findings`](@ref) reports
it. Markers, lines and annotations are not looked at: the frame of the axis cuts them,
and `layout_findings` reports them as well. The limits are settled first, as an export
does.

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
    excess = margin_excess(fig, margin)
    least_height = size(fig.scene)[2]
    given_up = falses(4)
    for _ in 1:MARGIN_PASSES
        by = [given_up[side] ? 0.0 : excess[side] for side in 1:4]
        any(>(0), by) || break
        before = layout_padding(fig)
        set_padding!(fig, before .+ by, least_height)
        after = margin_excess(fig, margin)
        # a widening that did not bring its string in is taken back for good; one that
        # only moved the excess to another side is taken back as a whole
        back = [
            by[side] > 0 && after[side] > excess[side] - MARGIN_PROGRESS * by[side] for
            side in 1:4
        ]
        sum(after) > sum(excess) - MARGIN_PROGRESS * sum(by) && (back = by .> 0)
        if any(back)
            kept = [back[side] ? before[side] : before[side] + by[side] for side in 1:4]
            set_padding!(fig, kept, least_height)
            given_up .|= back
            after = margin_excess(fig, margin)
        end
        excess = after
    end
    return fig
end
