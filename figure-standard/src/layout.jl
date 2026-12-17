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

Throws as well, before anything is changed, in four cases in which fixing rows can
leave an axis without a frame, where the layout of Makie does not always come to rest
(MakieOrg/Makie.jl#5939):

- an axis is left less than the padding of the standard wide, 10 units at the base size,
  in a width that the layout settles, or a locked aspect holds a frame under that in
  width or in height ([`check_room`](@ref)). A canvas too narrow for what it holds is
  mended by no height;
- a listed row holds an axis with a locked aspect, by itself or in a layout nested in
  it ([`check_rows`](@ref)). The frame of such an axis follows the height of its row, in
  width as well. The heights given here set the shape of a panel as an aspect does: the
  axis goes without the aspect, or its row is left out of the call with a height of its
  own;
- a row or a column of the figure, at any depth, has an `Aspect` size: it follows
  another one and takes its room from its neighbours;
- a block stands in the layout that was made on the scene of the figure and placed in a
  cell by hand (`ax = Axis(fig.scene); fig[1, 2] = ax`): the figure does not hold it
  among its blocks, and its aspect would not be seen ([`placed_by_hand`](@ref)).

Rows left low by the canvas, without an aspect, are what the function is for.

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
    check_room(fig; heights = false)
    check_rows(fig, listed)
    for (row, height) in rows
        rowsize!(layout, row, Fixed(Float64(height)))
    end
    canvas = (size(fig.scene)[1], layout_height(fig))
    size(fig.scene) == canvas || resize!(fig, canvas...)
    return fig
end

"""
    fixed_size(layout, d, k) -> Bool

Whether column (`d = 1`) or row (`d = 2`) `k` of `layout`, counted as in `layout[row,
column]`, has a size set on purpose: `Fixed`, or an `Aspect` of a row or column that is
`Fixed`.
"""
function fixed_size(layout, d, k)
    row_offset, column_offset = layout.offsets
    sizes, others, offset, other_offset =
        d == 1 ? (layout.colsizes, layout.rowsizes, column_offset, row_offset) :
        (layout.rowsizes, layout.colsizes, row_offset, column_offset)
    size = sizes[k - offset]
    size isa Fixed && return true
    return size isa Makie.Aspect &&
           get(others, size.index - other_offset, nothing) isa Fixed
end

"""
    settled_by_layout(block, d) -> Bool

Whether the layout settles the width (`d = 1`) or the height (`d = 2`) of the cell of
`block`: the block is given none of its own, as a number or as `Fixed`, it stands in a
layout, and at no level of the layouts around it is that size set on purpose, by a fixed
size of every column or row it spans ([`fixed_size`](@ref)) or by a width or height of
the layout itself. A cell made small on purpose is not one the canvas has left too
little.
"""
function settled_by_layout(block, d)
    own = d == 1 ? block.width[] : block.height[]
    (own isa Real || own isa Fixed) && return false
    content = block.layoutobservables.gridcontent[]
    content === nothing && return false
    # the layout that holds the block, then the layouts that hold that one
    while content !== nothing
        layout = content.parent
        layout isa Makie.GridLayout || return false
        span = d == 1 ? content.span.cols : content.span.rows
        all(k -> fixed_size(layout, d, k), span) && return false
        own = d == 1 ? layout.width[] : layout.height[]
        (own isa Real || own isa Fixed) && return false
        content = layout.layoutobservables.gridcontent[]
    end
    return true
end

"""
    locked_ratio(block) -> Union{Float64, Nothing}

Width over height that the aspect of an `Axis` holds its frame to, as Makie reads the
attribute: the number of an `AxisAspect`, the ratio of the spans of the final limits
under `DataAspect`, a plain number as it is. `nothing` without an aspect and for the
other kinds of axis.
"""
function locked_ratio(block)
    block isa Axis || return nothing
    aspect = block.aspect[]
    aspect isa Makie.AxisAspect && return Float64(aspect.aspect)
    if aspect isa Makie.DataAspect
        spans = block.finallimits[].widths
        return Float64(spans[1] / spans[2])
    end
    return aspect isa Real ? Float64(aspect) : nothing
end

"""
Length [canvas units] by which a frame has to stay below its cell to count as held there
by a locked aspect ([`frame_in_cell`](@ref)).
"""
const HELD_TOLERANCE = 0.01

"""
The axes of `fig`, of whatever kind, in the order of its blocks (`fig.content`). An axis
made on the scene of the figure and placed in its layout by hand is not among them:
[`size_to_panels!`](@ref) refuses a figure with such a block and [`fit_margins!`](@ref)
leaves it as it is ([`placed_by_hand`](@ref)).
"""
figure_axes(fig::Figure) = [block for block in fig.content if block isa Makie.AbstractAxis]

"""
    frame_in_cell(block) -> (frame, cell, held)

Width and height [canvas units] of the frame of an axis and of the cell the layout gives
it, and whether a locked aspect holds the frame below its cell in each of the two. For
an `Axis` the frame is the one Makie derives from the cell, the largest of the locked
ratio inside it ([`locked_ratio`](@ref)) or the cell itself, before it is set on whole
units, so that the answer does not turn on where the cell lies within a unit; it counts
as held where it is below the cell by more than `HELD_TOLERANCE`, a hundredth of a unit,
far below anything drawn. The layout keeps the edges of its cells in single precision:
a frame that fills its cell can come out below it by the rounding of a coordinate,
divided by the ratio where the height follows the width. Measured at the far side of a
canvas 8000 units wide, over 429 cells each: 2.4 × 10⁻⁴ of a unit for ratios of 1, 4 and
16, 4.7 × 10⁻⁴ at 1/2, 9.4 × 10⁻⁴ at 1/4 and 3.8 × 10⁻³ at 1/16. Under a ratio that is no
positive number the frame is taken as it stands, held where it is more than a unit below
the cell. The other kinds of axis have no locked ratio: their frame is taken as it
stands and is never held.
"""
function frame_in_cell(block)
    cell = Tuple(Float64.(block.layoutobservables.computedbbox[].widths))
    drawn = Tuple(Float64.(block.scene.viewport[].widths))
    block isa Axis || return drawn, cell, (false, false)
    ratio = locked_ratio(block)
    ratio === nothing && return cell, cell, (false, false)
    (isfinite(ratio) && ratio > 0) ||
        return drawn, cell, (drawn[1] < cell[1] - 1, drawn[2] < cell[2] - 1)
    frame = (min(cell[1], cell[2] * ratio), min(cell[2], cell[1] / ratio))
    # the layout keeps the edges of a cell in single precision, to about a thousandth of
    # a unit on a canvas of some thousand units: a frame that near its cell fills it
    held = (frame[1] < cell[1] - HELD_TOLERANCE, frame[2] < cell[2] - HELD_TOLERANCE)
    return frame, cell, held
end

"""
    check_room(fig::Figure; heights::Bool = true) -> Float64

Throw `ArgumentError` when the canvas of `fig` is too small for what it holds: an axis,
of whatever kind, whose frame ([`frame_in_cell`](@ref)) is left less than the padding of
the standard, 10 units at the base size, in a width or a height that the layout settles
([`settled_by_layout`](@ref)), or in one that a locked aspect holds below its cell,
whatever fixes the cell. A frame that fills a cell made small on purpose is not refused.
Such a figure has no room to give, and the layout of Makie does not always come to rest
when its padding, its rows or its canvas are changed: the call ends in a stack overflow
(MakieOrg/Makie.jl#5939).

With `heights = false` a height the layout settles is not judged: rows left low by the
canvas are what [`size_to_panels!`](@ref) mends. The limits are settled first, since the
tick labels decide what is left to the axes; nothing else is changed. Returns that least
length.
"""
function check_room(fig::Figure; heights::Bool = true)
    Makie.update_state_before_display!(fig)
    room = standard_sizes(; fontsize = figure_fontsize(fig)).padding
    for (k, block) in enumerate(figure_axes(fig))
        frame, _, held = frame_in_cell(block)
        for d in 1:2
            frame[d] < room || continue
            settled = (d == 1 || heights) && settled_by_layout(block, d)
            (held[d] || settled) || continue
            cause =
                held[d] ? "the aspect of the axis leaves it less" :
                "the canvas is too small for what it holds"
            throw(
                ArgumentError(
                    "axis $k of the figure is left $(round(frame[1]; digits = 1)) by " *
                    "$(round(frame[2]; digits = 1)) units, less than $room: $cause",
                ),
            )
        end
    end
    return room
end

"""
    aspect_sized(layout) -> Bool

Whether a row or a column of `layout`, or of a layout nested in it at any depth, has an
`Aspect` size.
"""
function aspect_sized(layout)
    any(size -> size isa Makie.Aspect, layout.rowsizes) && return true
    any(size -> size isa Makie.Aspect, layout.colsizes) && return true
    return any(
        item -> item.content isa Makie.GridLayout && aspect_sized(item.content),
        layout.content,
    )
end

"""
    relative_heights(fig::Figure) -> Bool

Whether a row of the layout of `fig`, or a gap between two of its rows, has a `Relative`
size, a share of the height the canvas leaves its rows. Where the rows are higher than
the canvas it takes their height ([`set_padding!`](@ref)); such a row or gap grows with
it, and the rows are higher again. A canvas raised once would be raised by every further
call, without end where the shares come to 1. Rows and gaps of a layout nested in that
of the figure are not looked at: a layout with a `Relative` row reports no height of its
own, and the rows of the figure do not follow it.
"""
relative_heights(fig::Figure) =
    any(size -> size isa Makie.Relative, fig.layout.rowsizes) ||
    any(gap -> gap isa Makie.Relative, fig.layout.addedrowgaps)

"""
    layout_blocks(fig::Figure) -> Vector{Any}

The blocks that stand in the layout of `fig`, at any depth of nested layouts, whether
the figure holds them among its blocks (`fig.content`) or not, as it does not hold one
made on its scene and placed in a cell by hand. A block placed by a bounding box of its
own, as an inset can be, stands in no cell and is not among them: no row or column
follows it.
"""
layout_blocks(fig::Figure) = collect_blocks!(Any[], fig.layout)

function collect_blocks!(blocks, layout)
    for item in layout.content
        if item.content isa Makie.GridLayout
            collect_blocks!(blocks, item.content)
        else
            push!(blocks, item.content)
        end
    end
    return blocks
end

"""
    wrapped_label(fig::Figure) -> Bool

Whether a `Label` whose text is wrapped to its width (`word_wrap = true`) stands in the
layout of `fig` ([`layout_blocks`](@ref)). The height of such a label follows the width
of its column: made narrower it can take another line, and the rows beside it give the
height.
"""
wrapped_label(fig::Figure) =
    any(block -> block isa Makie.Label && block.word_wrap[], layout_blocks(fig))

"""
    limits_follow_frame(fig::Figure) -> Bool

Whether an `Axis` whose limits follow its frame (`autolimitaspect`) stands in the layout
of `fig` ([`layout_blocks`](@ref)). A lower frame then has other limits and other tick
labels, wider or narrower, and the columns beside the axis take or give the difference:
a change in height reaches the widths.
"""
limits_follow_frame(fig::Figure) =
    any(block -> block isa Axis && block.autolimitaspect[] !== nothing, layout_blocks(fig))

"""
    follows_another(fig::Figure) -> Bool

Whether a size of `fig` follows another one: a row or column has an `Aspect` size, at
any depth ([`aspect_sized`](@ref)); a row or a gap between rows of the layout of the
figure has a `Relative` size ([`relative_heights`](@ref)); a `Label` is wrapped to its
width ([`wrapped_label`](@ref)); the limits of an `Axis` follow its frame
([`limits_follow_frame`](@ref)). In such a figure a change that spares every axis
[`spare_room`](@ref) counts can leave another one without room, or the canvas does not
come to rest, and [`fit_margins!`](@ref) leaves it as it is.
"""
follows_another(fig::Figure) =
    aspect_sized(fig.layout) ||
    relative_heights(fig) ||
    wrapped_label(fig) ||
    limits_follow_frame(fig)

"""
    placed_by_hand(fig::Figure) -> Bool

Whether a block stands in the layout of `fig`, at any depth ([`layout_blocks`](@ref)),
that the figure does not hold among its blocks (`fig.content`): one made on the scene of
the figure and put into a cell by hand, as in `ax = Axis(fig.scene); fig[1, 2] = ax`. The
functions of this file read the axes of a figure from its blocks
([`figure_axes`](@ref)): such an axis would be counted neither for the room nor for the
floors, and a change that spares every axis counted could press it to nothing.
"""
placed_by_hand(fig::Figure) = any(block -> !(block in fig.content), layout_blocks(fig))

"""
    check_rows(fig::Figure, rows) -> Nothing

Throw `ArgumentError` when fixing the heights of `rows`, counted as in `fig[row,
column]`, could change the width of a frame: an `Axis` with a locked aspect
([`locked_ratio`](@ref)) stands in one of them, by itself or in a layout nested there,
whatever else it spans; or a row or a column of the figure has an `Aspect` size, at any
depth ([`aspect_sized`](@ref)). In both the size of one thing follows the height of a
row, and an axis can be left without a frame by a call that found every frame in order.
Throws as well when a block stands in the layout that the figure does not hold among its
blocks ([`placed_by_hand`](@ref)): an axis among such blocks is not looked at here.
Nothing is changed.
"""
function check_rows(fig::Figure, rows)
    layout = fig.layout
    placed_by_hand(fig) && throw(
        ArgumentError(
            "a block stands in the layout that the figure does not hold among its " *
            "blocks, made on the scene of the figure and placed by hand: make it in " *
            "its cell, as in Axis(fig[row, column])",
        ),
    )
    aspect_sized(layout) && throw(
        ArgumentError(
            "a row or a column of the figure has an Aspect size, which follows another " *
            "one: give it a size of its own before the rows are fixed",
        ),
    )
    for (k, block) in enumerate(figure_axes(fig))
        locked_ratio(block) === nothing && continue
        # the place of the block in the layout of the figure, through the layouts it is
        # nested in; a block outside that layout is not moved by its rows
        content = block.layoutobservables.gridcontent[]
        while content !== nothing && content.parent !== layout
            parent = content.parent
            content =
                parent isa Makie.GridLayout ? parent.layoutobservables.gridcontent[] :
                nothing
        end
        (content !== nothing && any(in(rows), content.span.rows)) || continue
        throw(
            ArgumentError(
                "axis $k of the figure has a locked aspect and stands in a row that is " *
                "given a height: its frame would follow that height in width as well. " *
                "Leave out the aspect, which the height replaces, or the row",
            ),
        )
    end
    return nothing
end

"""
    layout_height(fig::Figure) -> Int

Height [canvas units] the layout of `fig` measures for itself, rows, gaps and padding,
rounded as a canvas is sized; the height of the canvas where the rows settle none. The
limits are settled first.

The canvas is given this height at its own width. `resize_to_layout!` would give it the
width the layout measures as well, if only until it is set back, and where the canvas is
too small for its content, so that axes are left a unit wide, the layout of Makie does
not come to rest after that change: the call ends in a stack overflow.
"""
function layout_height(fig::Figure)
    Makie.update_state_before_display!(fig)
    return round(Int, Makie.GridLayoutBase.tight_bbox(fig.layout).widths[2])
end

"""
Length [canvas units] a frame keeps from the edge of the canvas to count as within it
([`frames_reach`](@ref)): half a spine and the rounding of a frame.
"""
const FRAME_CLEARANCE = 1.0

"""
    with_ticks(bar::Colorbar) -> NTuple{4, Float64}

Corners of the bar of `bar` on the canvas with the part of its ticks that stands outside
it: on the right or the left of a vertical bar, above or below a horizontal one, as
`flipaxis` says.
"""
function with_ticks(bar::Colorbar)
    left, bottom, right, top = corners(bar.layoutobservables.computedbbox[])
    bar.ticksvisible[] || return (left, bottom, right, top)
    outwards = Float64(bar.ticksize[]) * (1 - clamp(Float64(bar.tickalign[]), 0.0, 1.0))
    if bar.vertical[]
        return bar.flipaxis[] ? (left, bottom, right + outwards, top) :
               (left - outwards, bottom, right, top)
    end
    return bar.flipaxis[] ? (left, bottom, right, top + outwards) :
           (left, bottom - outwards, right, top)
end

"""
    frames_reach(fig::Figure) -> Vector{NTuple{4, Float64}}

For every axis, of whatever kind, and every colour bar among the blocks of `fig`
(`fig.content`), in their order: by how much it reaches beyond the canvas on its left,
right, bottom and top side, less `FRAME_CLEARANCE`; 0 for a side on which it is within.
An axis is read by its frame, a colour bar by its bar with the ticks it draws outwards on
the side of its labels. The strings around them are not looked at here, their ink is
measured by [`outside_excess`](@ref), which measures the marks of a legend as well; nor are
labels, whose boxes hold nothing but strings. The limits are settled first.

The layout itself cannot tell where a frame stands: a block of set width in a cell that
spans open columns, or in a layout nested in such a cell, leaves the columns of the
figure at the width of the canvas whatever becomes of it.
"""
function frames_reach(fig::Figure)
    Makie.update_state_before_display!(fig)
    width, height = size(fig.scene)
    reaches = NTuple{4, Float64}[]
    for block in fig.content
        (block isa Makie.AbstractAxis || block isa Makie.Colorbar) || continue
        left, bottom, right, top = if block isa Makie.AbstractAxis
            corners(block.scene.viewport[])
        else
            with_ticks(block)
        end
        push!(
            reaches,
            (
                max(0.0, FRAME_CLEARANCE - left),
                max(0.0, right - (width - FRAME_CLEARANCE)),
                max(0.0, FRAME_CLEARANCE - bottom),
                max(0.0, top - (height - FRAME_CLEARANCE)),
            ),
        )
    end
    return reaches
end

"""
    further_out(now, before, sides = 1:4) -> Bool

Whether a frame reaches further beyond the canvas on one of `sides` than it did: `now`
and `before` are the reaches of the same frames ([`frames_reach`](@ref)), compared frame
by frame, so that one already beyond the canvas does not hide another that is moved out.
"""
function further_out(now, before, sides = 1:4)
    return any(zip(now, before)) do (reach, was)
        return any(reach[k] > was[k] + LAYOUT_TOLERANCE for k in sides)
    end
end

# layoutobservables and entrygroups are not public API of Makie; its version is bounded in
# [compat], and the tests of fit_legend! pin the behaviour relied on

"""
    legend_overflows(fig::Figure, legend::Legend) -> Bool

Whether `legend` is too wide: its box comes closer to the left or the right edge of the
canvas of `fig` than the padding of the standard, or its entries are wider than its box,
as those of a legend given a width of its own can be.
"""
function legend_overflows(fig::Figure, legend::Legend)
    box = legend.layoutobservables.computedbbox[]
    margin = standard_sizes(; fontsize = figure_fontsize(fig)).padding
    # a legend that takes its width from its cell keeps its box and lets its entries run
    # beyond it
    content = legend.layoutobservables.autosize[][1]
    return (content !== nothing && content > box.widths[1] + 0.5) ||
           box.origin[1] < margin - 0.5 ||
           box.origin[1] + box.widths[1] > size(fig.scene)[1] - margin + 0.5
end

"""
    fit_legend!(fig::Figure, legend::Legend) -> Legend

Makes a horizontal legend that is wider than the canvas of `fig` fit, and returns it. A
legend of several groups is set as one row per group, the entries of a group side by
side and the group titles in a column on the left; where a row per group is still too
wide, the entries of every group alike are set in fewer columns, as many as fit. A legend
of one group has its entries wrapped into rows; a legend that fits is left as it is. Only
the attributes `orientation`, `nbanks`, `groupgap`, `tellheight` and `tellwidth` of the
legend are changed. A legend still too wide with one entry per row is left that way. The
limits of the axes are settled first, as an export does, and only a legend set
horizontally is changed.

A legend is too wide when it comes closer to the left or the right edge of the canvas
than the padding of the standard, 10 units at the base size, where it stands: over its
cell, which need not be the middle of the canvas. A legend given a width of its own is
too wide when its entries are wider than that. The legend is not judged against the
columns of the layout: one that reaches over its neighbours inside the canvas is left as
it is.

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

"Passes of [`fit_margins!`](@ref) at most, for each side in each round."
const MARGIN_PASSES = 6

"Rounds of [`fit_margins!`](@ref) over the four sides at most."
const MARGIN_ROUNDS = 6

"""
Part of a widening of the padding by which the text it was made for has to come in, for
[`fit_margins!`](@ref) to keep the widening.
"""
const MARGIN_PROGRESS = 0.25

"""
Largest factor by which [`fit_margins!`](@ref) widens the padding beyond the excess it
answers: 2, what a string centred on its panel takes, which moves by half of what is
added on one side.
"""
const MARGIN_GAIN = 2.0

"""
Share of the width and of the height it has without padding that every axis keeps under
[`fit_margins!`](@ref) unless the call says otherwise: a widening that would leave an
axis less is not made.
"""
const MARGIN_PANEL_SHARE = 0.5

"""
Times at most that [`fit_margins!`](@ref) widens two opposite sides anew in one round,
each time after setting aside the strings that only the panels could have paid for.
"""
const MARGIN_RETRIES = 8

"""
Times at most that [`fit_margins!`](@ref) goes over a figure, each time from the padding
the last time left and with no string set aside, until one of them changes nothing.
"""
const MARGIN_REPEATS = 4

"""
Steps in which a canvas follows the height its layout measures, each time measuring it
again, before the raise is given up as one that does not come to rest
([`set_padding!`](@ref)).
"""
const CANVAS_STEPS = 4

# tight_*ticklabel_spacing!, the ticklabelspace of a colour bar, the padding of the layout
# as GridLayoutBase.Outside, GridLayoutBase.update! and GridLayoutBase.tight_bbox are not
# public API of Makie; its version is bounded in [compat], and the tests of
# size_to_panels!, align_labels! and fit_margins! pin the behaviour relied on

"Whether the label `text` of an axis or a colour bar has anything to show."
has_text(text) = !all(isspace, plain_string(text))

"""
    common_space!(members, edge, space, measure!) -> Bool

Give the `members` whose `edge(member)` agree to within `EDGE_TOLERANCE` one tick-label
space: the largest of the spaces `measure!(member)` finds, which it also sets, and of
those the attribute `space(member)` held before. A member that measures no finite
space, having no tick label, does not count. A group is a run of the sorted edges in
which each follows the one before within the tolerance, so that the groups depend
neither on the order of the members nor on the side from which the edges are counted.
Whoever ends in no group of two or more keeps what it had. Returns whether a space
changed by more than the tolerance.
"""
function common_space!(members, edge, space, measure!)
    given = [space(member)[] for member in members]
    # the edges as they are before measuring, which sets the spaces
    edges = Float64[edge(member) for member in members]
    measured = Float64[measure!(member) for member in members]
    counted =
        sort!(filter(n -> isfinite(measured[n]), eachindex(members)); by = n -> edges[n])
    grouped = falses(length(members))
    changed = false
    start = 1
    while start <= length(counted)
        stop = start
        while stop < length(counted) &&
              edges[counted[stop + 1]] - edges[counted[stop]] <= EDGE_TOLERANCE
            stop += 1
        end
        group = counted[start:stop]
        start = stop + 1
        length(group) > 1 || continue
        # a space given before counts with the measured ones: none is reduced
        before = [
            given[n] isa Real && isfinite(given[n]) ? Float64(given[n]) : measured[n]
            for n in group
        ]
        common = max(maximum(measured[group]), maximum(before))
        foreach(n -> space(members[n])[] = common, group)
        grouped[group] .= true
        changed |= any(value -> abs(value - common) > LAYOUT_TOLERANCE, before)
    end
    # measuring has set the spaces of the others: they go back to what they were
    for n in eachindex(members)
        grouped[n] || (space(members[n])[] = given[n])
    end
    return changed
end

"""
    frame_within(inner::Axis, outer::Axis) -> Bool

Whether the frame of `inner` lies inside that of `outer`, to within `EDGE_TOLERANCE`: an
inset in its parent, or one of two axes over the same frame.
"""
function frame_within(inner::Axis, outer::Axis)
    a, b = viewport_corners(inner.scene), viewport_corners(outer.scene)
    return a[1] >= b[1] - EDGE_TOLERANCE &&
           a[2] >= b[2] - EDGE_TOLERANCE &&
           a[3] <= b[3] + EDGE_TOLERANCE &&
           a[4] <= b[4] + EDGE_TOLERANCE
end

"Whether the frame of `outer` holds that of `inner` and is not the same frame."
holds(outer::Axis, inner::Axis) = frame_within(inner, outer) && !frame_within(outer, inner)

"""
    framed(ax::Axis) -> Bool

Whether `ax` shows an axis of its own, a spine or tick labels. An axis with all of them
hidden, laid behind several panels to carry a label they share, is no frame around them.
"""
function framed(ax::Axis)
    return ax.leftspinevisible[] ||
           ax.rightspinevisible[] ||
           ax.bottomspinevisible[] ||
           ax.topspinevisible[] ||
           ax.xticklabelsvisible[] ||
           ax.yticklabelsvisible[]
end

"""
    align_labels!(fig::Figure) -> Figure

Give the axes of `fig` whose frames share the edge on which an axis stands the largest
tick-label space of their group, so that their axis labels stand on one line whatever the
width of their tick labels, and return `fig`. The edge is the left one for y-axes on the
left, the right one for y-axes on the right, the bottom one for x-axes at the bottom and
the top one for x-axes at the top; edges within one canvas unit of each other are shared.
An axis whose tick labels or axis label on that side are hidden, or whose label is empty,
is left out, and a group of one is left alone. Above an x-axis at the top a title or a
subtitle counts like the label, since it stands above the tick labels as well: the
titles of such panels come to stand on one line. Of two axes over the same frame that
stand on the same side neither is touched, since their labels would be set on one
another. An axis whose frame lies inside that of another axis, an inset, is aligned with
the other insets of the same axes only, whatever those axes carry on that side, so that
its label is not set away from its ticks onto the line of a panel outside; an axis that
shows neither a spine nor tick labels, laid behind panels for a label they share, is no
frame around them. A tick-label
space that a member of a group has been given before counts with the measured ones, so
that no space is reduced. Colour bars that share the edge on which their ticks stand are
treated the same way through their `ticklabelspace`. Since a layout that changes can
change the ticks, the alignment is repeated, three passes at most.

What then stands on one line is the side of the labels towards their frames, to within
the unit by which shared edges may differ. Labels longer than their panels are high or
wide then lie on one another where they lay side by side before, which
[`layout_findings`](@ref) reports. A member whose space was given smaller than its tick
labels need is widened with the rest, and the frames of its column or row move by the
difference, together. Labels of different size or of several lines
differ on their far side, and the ink of two labels differs by what their glyphs differ
in depth. The tick-label space is what differs between the panels of a figure drawn under
one theme. The other lengths between a frame and its label, the width of the spine, the
size and alignment of the ticks and the pads of tick labels and label, are left as they
are: an axis that changes one of them stands off by the difference.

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
            ax -> ax.ylabelvisible[] && has_text(ax.ylabel[]),
            ax -> ax.yticklabelspace,
            Makie.tight_yticklabel_spacing!,
        ),
        (
            :right,
            3,
            ax -> ax.yaxisposition[],
            ax -> ax.yticklabelsvisible[],
            ax -> ax.ylabelvisible[] && has_text(ax.ylabel[]),
            ax -> ax.yticklabelspace,
            Makie.tight_yticklabel_spacing!,
        ),
        (
            :bottom,
            2,
            ax -> ax.xaxisposition[],
            ax -> ax.xticklabelsvisible[],
            ax -> ax.xlabelvisible[] && has_text(ax.xlabel[]),
            ax -> ax.xticklabelspace,
            Makie.tight_xticklabel_spacing!,
        ),
        (
            :top,
            4,
            ax -> ax.xaxisposition[],
            ax -> ax.xticklabelsvisible[],
            # the title stands above the tick labels of an x-axis at the top as well
            ax ->
                (ax.xlabelvisible[] && has_text(ax.xlabel[])) ||
                (ax.titlevisible[] && has_text(ax.title[])) ||
                (ax.subtitlevisible[] && has_text(ax.subtitle[])),
            ax -> ax.xticklabelspace,
            Makie.tight_xticklabel_spacing!,
        ),
    )
    for _ in 1:ALIGN_PASSES
        Makie.update_state_before_display!(fig)
        changed = false
        axis_blocks = [block for block in fig.content if block isa Axis]
        for (side, corner, position, ticklabels, lettered, space, measure!) in sides
            candidates = filter(axis_blocks) do ax
                return position(ax) == side && ticklabels(ax) && lettered(ax)
            end
            edge = ax -> viewport_corners(ax.scene)[corner]
            # of two axes over the same frame the labels would be set on one another:
            # neither is a panel
            twin(ax) = any(candidates) do other
                return other !== ax && frame_within(ax, other) && frame_within(other, ax)
            end
            panels = filter(!twin, candidates)
            # an inset is one among the insets of the same axes only, whether or not
            # those axes carry a label on this side
            frames = filter(framed, axis_blocks)
            parents = [
                Set(objectid(other) for other in frames if holds(other, ax)) for
                ax in panels
            ]
            for held in unique(parents)
                members = panels[findall(==(held), parents)]
                changed |= common_space!(members, edge, space, measure!)
            end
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
    outside_boxes(fig::Figure) -> Vector{Pair{Tuple{UInt, Int, String}, NTuple{4, Float64}}}

The box of the ink of every string outside the axes of `fig`, and of everything a legend
draws beside its strings ([`legend_marks`](@ref)), in canvas units. A string goes under
its `id` ([`DrawnText`](@ref)) and its text: the tick labels of an axis are one plot whose
strings change with the ticks, and a label that takes the place of another is another
string. A mark goes under the identity of its plot, 0 and `"legend"`. The limits are
settled first.
"""
function outside_boxes(fig::Figure)
    Makie.update_state_before_display!(fig)
    found = Pair{Tuple{UInt, Int, String}, NTuple{4, Float64}}[]
    for drawn in drawn_texts(fig)
        drawn.axis === nothing && push!(found, (drawn.id..., drawn.string) => drawn.box)
    end
    for (_, marks) in legend_marks(fig), (id, box) in marks
        push!(found, (id, 0, "legend") => box)
    end
    return found
end

"""
    beyond(box, canvas, margin) -> NTuple{4, Float64}

By how much `box` comes closer to the left, right, bottom and top edge of a canvas of the
size `canvas` than `margin`, 0 for a side on which it keeps it.
"""
beyond(box, canvas, margin) = (
    max(0.0, margin - box[1]),
    max(0.0, box[3] - (canvas[1] - margin)),
    max(0.0, margin - box[2]),
    max(0.0, box[4] - (canvas[2] - margin)),
)

"""
    outside_excess(fig::Figure, margin)
        -> Vector{Pair{Tuple{UInt, Int, String}, NTuple{4, Float64}}}

For every string outside the axes of `fig`, and everything a legend draws beside its
strings ([`outside_boxes`](@ref)): by how much its ink comes closer to the left, right,
bottom and top edge of the canvas than `margin` [canvas units], 0 for a side on which it
keeps the margin. The mark of an entry stands beside its label, and a pass that keeps the
label within the margin can move the mark off the canvas; each counts on its own, so that
the blank in the box of a legend asks for no room. A string or a mark longer than the
canvas is wide less the two margins has 0 for left and right, and one longer than the
canvas is high less the two margins for bottom and top: no padding gives it room, and
moving it between the edges would only take room from the panels.
"""
function outside_excess(fig::Figure, margin)
    boxes = outside_boxes(fig)
    canvas = size(fig.scene)
    return map(boxes) do (key, box)
        left, right, bottom, top = beyond(box, canvas, margin)
        box[3] - box[1] <= canvas[1] - 2 * margin || (left = right = 0.0)
        box[4] - box[2] <= canvas[2] - 2 * margin || (bottom = top = 0.0)
        return key => (left, right, bottom, top)
    end
end

"""
    standing(fig::Figure, margin) -> NamedTuple

What [`fit_margins!`](@ref) must not leave worse than it found it, as `fig` stands: the
`padding` of its layout and the size of its `canvas`, the `reaches` of its frames
([`frames_reach`](@ref)), and for each string and mark outside the axes (`strings`, by
the keys of [`outside_boxes`](@ref)) how far it is beyond the margin and beyond the edge of the
canvas on each side ([`beyond`](@ref)), whatever its length. One that is longer than the
canvas, by more than `LAYOUT_TOLERANCE` on either side, is cut wherever it stands: in
that direction it is infinitely far beyond both. `short` says whether the rows are higher
than the canvas ([`layout_height`](@ref)).
"""
function standing(fig::Figure, margin)
    canvas = size(fig.scene)
    strings = Dict{Tuple{UInt, Int, String}, NTuple{2, NTuple{4, Float64}}}()
    for (key, box) in outside_boxes(fig)
        # one that overlaps both edges by no more than the tolerance stands whole
        wide = box[3] - box[1] > canvas[1] + 2 * LAYOUT_TOLERANCE
        high = box[4] - box[2] > canvas[2] + 2 * LAYOUT_TOLERANCE
        cut = (wide, wide, high, high)
        strings[key] = map((margin, 0.0)) do distance
            return ifelse.(cut, Inf, beyond(box, canvas, distance))
        end
    end
    return (;
        padding = layout_padding_or_nothing(fig),
        canvas,
        strings,
        reaches = frames_reach(fig),
        short = layout_height(fig) > canvas[2],
    )
end

"""
    worse(now, before, sides) -> Bool

Whether a figure that stands as `now` is worse on `sides`, the two sides of a pair, than
as it stood `before` ([`standing`](@ref)). It is where a string or a mark that stood whole
on the canvas is cut by its edge, by more than `LAYOUT_TOLERANCE`, where a frame is
further beyond the canvas ([`further_out`](@ref)), and, for the bottom and top, where the
rows have become higher than the canvas, which could not follow them
([`set_padding!`](@ref)). It is as well where a string that kept the margin has lost it,
whole as it may be, unless another one that was cut on these sides is whole now: a label
cut short is worse than one that comes closer to the edge than the margin. A
string that did not exist before counts as one that kept the margin.
"""
function worse(now, before, sides)
    none = ((0.0, 0.0, 0.0, 0.0), (0.0, 0.0, 0.0, 0.0))
    # whether a string has come to lie beyond the margin (1) or the edge (2)
    crossed(line) = any(now.strings) do (key, each)
        was = get(before.strings, key, none)
        return any(
            each[line][k] > LAYOUT_TOLERANCE && was[line][k] <= LAYOUT_TOLERANCE for
            k in sides
        )
    end
    (crossed(2) || further_out(now.reaches, before.reaches, sides)) && return true
    (4 in sides && now.short && !before.short) && return true
    whole(each) = all(each[2][k] <= LAYOUT_TOLERANCE for k in sides)
    mended = any(before.strings) do (key, was)
        return !whole(was) && haskey(now.strings, key) && whole(now.strings[key])
    end
    return !mended && crossed(1)
end

"""
    largest_excess(found, aside) -> Vector{Float64}

The largest excess on each side among the strings of `found`
([`outside_excess`](@ref)), without those that `aside` holds.
"""
function largest_excess(found, aside)
    excess = zeros(4)
    for (key, each) in found
        key in aside || (excess .= max.(excess, each))
    end
    return excess
end

"""
    margin_excess(fig::Figure, margin) -> Vector{Float64}

By how much the ink of the strings outside the axes of `fig`, or a mark of a legend,
comes closer to the left, right, bottom and top edge of the canvas than `margin` [canvas
units]; 0 for a side that keeps the margin: the largest of [`outside_excess`](@ref) on each side.
"""
function margin_excess(fig::Figure, margin)
    return largest_excess(outside_excess(fig, margin), ())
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
The padding of the layout of `fig` ([`layout_padding`](@ref)), `nothing` where the
layout carries none as `Outside` padding.
"""
layout_padding_or_nothing(fig::Figure) =
    fig.layout.alignmode[] isa Makie.GridLayoutBase.Outside ? layout_padding(fig) : nothing

"""
    set_padding!(fig::Figure, padding, least_height) -> Figure

Give the layout of `fig` the `padding` (left, right, bottom, top) and let the layout
follow. Rows of fixed height cannot give way: the canvas takes the height its layout then
measures, never less than `least_height`, at its width.

A greater height is taken in up to `CANVAS_STEPS` steps: the canvas is given the height
measured, the layout is measured again, and where it then measures more the canvas
follows once more. The canvas is at rest where the layout measures no more than the
canvas has. Where it is not at rest after those steps it is set back to the height it
had: its rows follow the canvas, and the canvas does not follow them without end.
Beside an open row, a row that GridLayoutBase holds at its least height of one unit adds
that unit to whatever the canvas has, and never comes to rest. Under a fixed row higher
than the canvas, open rows of unequal shares leave their least height one after the
other, a unit of canvas at a time: shares of 1 to 4 rest at the second step, shares of
1 to 16 not within four.
"""
function set_padding!(fig::Figure, padding, least_height)
    fig.layout.alignmode = Makie.GridLayoutBase.Outside(padding...)
    # the layout follows a changed padding only after update!
    Makie.GridLayoutBase.update!(fig.layout)
    width, height = size(fig.scene)
    measured = max(layout_height(fig), least_height)
    if measured > height
        for _ in 1:CANVAS_STEPS
            resize!(fig, width, measured)
            again = layout_height(fig)
            again > measured || return fig
            measured = again
        end
        resize!(fig, width, height)
    elseif measured < height
        resize!(fig, width, measured)
    end
    return fig
end

"""
    restore_padding!(fig::Figure, padding, canvas) -> Figure

Give `fig` back the `padding` and the size `canvas` it had before a widening, exactly:
the size is set, not measured again from the layout.
"""
function restore_padding!(fig::Figure, padding, canvas)
    fig.layout.alignmode = Makie.GridLayoutBase.Outside(padding...)
    Makie.GridLayoutBase.update!(fig.layout)
    size(fig.scene) == canvas || resize!(fig, canvas...)
    return fig
end

"""
    panel_sizes(fig::Figure) -> Vector{NTuple{2, Float64}}

Width and height [canvas units] of the frame of every axis of `fig`, of whatever kind,
in the order of its blocks.
"""
function panel_sizes(fig::Figure)
    return NTuple{2, Float64}[
        Tuple(Float64.(block.scene.viewport[].widths)) for
        block in fig.content if block isa Makie.AbstractAxis
    ]
end

"""
    pressed(now, before, floors) -> Bool

Whether a widening has taken an axis below its floor: in width or in height it is
smaller than the floor allows and smaller than it was before the widening. `now` and
`before` are the sizes of the axes ([`panel_sizes`](@ref)), `floors` their floors.
"""
function pressed(now, before, floors)
    return any(zip(now, before, floors)) do (left, was, floor)
        return any(left[k] < floor[k] && left[k] < was[k] for k in 1:2)
    end
end

"""
    spare_room(fig::Figure, side) -> Float64

Most that the padding of `side`, 1 to 4 for left, right, bottom and top, may take in one
pass of [`fit_margins!`](@ref): what the axis with the least to give could give alone
and keep a frame of the padding of the standard, 10 units at the base size, in width and
in height. Only axes whose cell the layout settles in that direction are counted
([`settled_by_layout`](@ref)); under a locked ratio the other dimension of the frame
follows, so that such an axis keeps `max(1, ratio)` times that length in width, or
`max(1, 1 / ratio)` times in height. `Inf` when no axis is counted, 0 when one has
nothing to give.

0 as well for a figure in which a row or a column has an `Aspect` size, at any depth
([`aspect_sized`](@ref)): such a row or column follows another one, by a ratio this
bound does not know, and can be left without height or width by a pass that leaves
every axis counted here its 10 units. The padding of such a figure is not widened.
"""
function spare_room(fig::Figure, side)
    aspect_sized(fig.layout) && return 0.0
    d = side <= 2 ? 1 : 2
    room = standard_sizes(; fontsize = figure_fontsize(fig)).padding
    spare = Inf
    for block in figure_axes(fig)
        settled_by_layout(block, d) || continue
        cell = Float64(block.layoutobservables.computedbbox[].widths[d])
        ratio = locked_ratio(block)
        follows =
            (ratio === nothing || !(isfinite(ratio) && ratio > 0)) ? 1.0 :
            max(1.0, d == 1 ? ratio : 1 / ratio)
        spare = min(spare, cell - room * follows)
    end
    return max(spare, 0.0)
end

"""
    widen_side!(fig::Figure, margin, side, least_height, floors, aside)
        -> Vector{Tuple{UInt, Int, String}}

The work of [`fit_margins!`](@ref) for one side, 1 to 4 for left, right, bottom and top.
Each pass widens the padding of the side by its excess times a gain and measures again.
What counts is the excess of the side and of the one opposite together, since a string
centred on its panel is moved towards the other side by half of what is added. A pass
after which that sum has gone down by a quarter of what was added is kept, and the
padding one unit of excess took sets the gain of the next, at most `MARGIN_GAIN`. A pass
that falls short is taken back exactly and tried once more at that largest gain, since
room the canvas still has can take up a first widening without moving anything; if that
falls short as well, padding cannot give the string room and the side is left as it was
before the pass.

The strings that `aside` holds do not count towards the excess. `floors` holds the width
and the height below which no axis may be taken, in the order of
[`panel_sizes`](@ref). A pass that takes an axis below them ([`pressed`](@ref)), or
after which the rows are higher than a canvas that could not follow them
([`set_padding!`](@ref)), or after which the frame of an axis or a colour bar reaches
further beyond the canvas than before it ([`frames_reach`](@ref)), is taken back and,
where its gain was above 1,
made once more without gain, the smallest step that can serve its string. If that is
taken back as well, the work ends and the strings the pass was made for, those with the
largest excess on the side, are returned.
No pass takes more than the axis with the least to give could give alone
([`spare_room`](@ref)), so that none is collapsed on the way; a pass that could take
nothing counts as one that presses an axis, and in a figure with a row or column of
`Aspect` size no pass takes anything.
An excess of at most a unit, twice `LAYOUT_TOLERANCE`, is left as it is instead: frames
stand on whole units, so an axis can lose a unit to rounding for the last unit of an
excess, and a string all but served would be set aside for it. In every other case the
result is empty.
"""
function widen_side!(fig::Figure, margin, side, least_height, floors, aside)
    opposite = (2, 1, 4, 3)[side]
    gain, retried, eased = 1.0, false, false
    found = outside_excess(fig, margin)
    excess = largest_excess(found, aside)
    for _ in 1:MARGIN_PASSES
        excess[side] > LAYOUT_TOLERANCE || break
        padding, canvas = layout_padding(fig), size(fig.scene)
        panels = panel_sizes(fig)
        reach = frames_reach(fig)
        by = zeros(4)
        # no pass takes more than the narrowest axis could give alone: a widening that
        # collapses an axis is taken back below, but the layout of Makie may not come to
        # rest on the way there
        by[side] = min(gain * excess[side], spare_room(fig, side))
        made = by[side] > LAYOUT_TOLERANCE
        made && set_padding!(fig, padding .+ by, least_height)
        # room for the text is not bought with the panels, nor with rows left higher than
        # a canvas that could not follow them, nor with a frame moved beyond the canvas:
        # blocks of set width are centred in what the padding leaves them, and a wider
        # padding on one side moves them out across the other
        if !made ||
           pressed(panel_sizes(fig), panels, floors) ||
           layout_height(fig) > size(fig.scene)[2] ||
           further_out(frames_reach(fig), reach)
            made && restore_padding!(fig, padding, canvas)
            if gain > 1 && !eased
                gain, eased = 1.0, true
                continue
            end
            # frames stand on whole units, so the last unit of an excess can cost an axis
            # a unit by rounding alone: a string all but served is not set aside for it
            excess[side] <= 2 * LAYOUT_TOLERANCE && break
            return Tuple{UInt, Int, String}[
                key for (key, each) in found if
                !(key in aside) && each[side] >= excess[side] - LAYOUT_TOLERANCE
            ]
        end
        after_found = outside_excess(fig, margin)
        after = largest_excess(after_found, aside)
        gained = excess[side] + excess[opposite] - after[side] - after[opposite]
        if gained >= MARGIN_PROGRESS * by[side]
            gain = clamp(by[side] / gained, 1.0, MARGIN_GAIN)
            retried, eased = false, false
            found, excess = after_found, after
        else
            restore_padding!(fig, padding, canvas)
            (retried || gain >= MARGIN_GAIN) && break
            gain, retried = MARGIN_GAIN, true
        end
    end
    return Tuple{UInt, Int, String}[]
end

"""
    serve_sides!(fig::Figure, margin, least_height, floors) -> Figure

One time over the figure for [`fit_margins!`](@ref): rounds over left with right and
bottom with top, each side widened by [`widen_side!`](@ref), until a round changes
nothing, `MARGIN_ROUNDS` at most. When a side returns strings that only the panels could
pay for, they are set aside for that pair of sides, the pair gets back the padding it
had when this time began, and it is widened anew for the strings that still count, up to
`MARGIN_RETRIES` times in a round; the last of them keeps what it has served and the
next round goes on.
"""
function serve_sides!(fig::Figure, margin, least_height, floors)
    # under any other padding no side is widened: the first attempt throws
    outside = fig.layout.alignmode[] isa Makie.GridLayoutBase.Outside
    start = outside ? layout_padding(fig) : zeros(4)
    # per pair of sides: a title too long for its panel still counts above and below
    aside = (Set{Tuple{UInt, Int, String}}(), Set{Tuple{UInt, Int, String}}())
    # further rounds for what the widening of one side has moved towards its opposite,
    # and for ticks that changed with the room
    for _ in 1:MARGIN_ROUNDS
        before = (fig.layout.alignmode[], size(fig.scene))
        unsettled = false
        for pair in 1:2
            sides = (2 * pair - 1):(2 * pair)
            for attempt in 1:MARGIN_RETRIES
                beyond = Tuple{UInt, Int, String}[]
                for side in sides
                    isempty(beyond) || break
                    beyond =
                        widen_side!(fig, margin, side, least_height, floors, aside[pair])
                end
                isempty(beyond) && break
                union!(aside[pair], beyond)
                if attempt == MARGIN_RETRIES
                    unsettled = true
                    break
                end
                padding = layout_padding(fig)
                padding[sides] = start[sides]
                set_padding!(fig, padding, least_height)
            end
        end
        (!unsettled && (fig.layout.alignmode[], size(fig.scene)) == before) && break
    end
    return fig
end

"""
    fit_margins!(fig::Figure;
                 margin::Real =
                     standard_sizes(; fontsize = figure_fontsize(fig)).padding / 2,
                 least_panel::Real = MARGIN_PANEL_SHARE) -> Figure

Widen the padding of `fig` until the ink of no string outside the axes (tick label, axis
label, legend entry, label), and no line, marker or fill of a legend entry, comes closer
to the edge of the canvas than `margin` canvas units, and return `fig`. The marks of a
legend count like its labels, beside which they stand: a legend of its own width over
open columns moves with the padding, and a pass that kept its labels within the margin
could move a mark beyond the canvas. The padding is never reduced. The default `margin` is half the
padding of the theme, 5 units at the base size. The standard layout leaves it for tick
labels of plain numbers: the 13 units of padding at the top hold the upper half of a
label of digits at the upper end of a y-axis, the 28 on the right half of a last tick
label of the x-axis up to 46 units wide, four digits. A label with an exponent at the
upper end, a wider last tick label or a turned one is given room. A canvas whose rows
have fixed heights, after [`size_to_panels!`](@ref), grows in height by what is added
above and below once the room it has is used; its width is kept, and it never becomes
lower than it was. One that
is lower than its rows need takes their height first, following what the layout
measures for up to four steps. Where the canvas has not come to rest at the height of
its rows by then, as where a row follows the canvas, the figure is left as it is,
padding and canvas: its strings are beyond the canvas for want of height, which padding
does not mend, and `layout_findings` reports them.

The sides are widened one after the other, each in six passes at most, since the layout
changes with the padding: a string attached to its panel moves by what is added on its
side, one centred on the panel by half of it, and the next pass is scaled by what the
last one achieved. A pass that does not bring the strings of its side and of the one
opposite in, taken together and by a quarter of what it added at least, is taken back,
padding and size of the canvas exactly as they were. So is a pass that moves the frame
of an axis, or a colour bar, beyond the canvas, or further beyond it than it was: a block
of set width, an axis given one or one in columns of fixed size, stands in the middle of
what the padding leaves it, and a padding widened on one side moves it towards the other
by half of what is added. A string beside such a block is served as far as the frame has
room to move; one that needs more is set aside, left as it was, and
[`layout_findings`](@ref) reports it. What moves with such a block can be a string as
well, the tick labels of a colour bar beside it: when the two sides across from each
other have been gone over, the left and right padding, or the bottom and top one, are
given back as they were at the call where a string that stood whole on the canvas has
ended beyond its edge, or a frame further beyond the canvas, and where one that stood
within the margin on one of the two sides has ended beyond it while none that was cut on
them has been made whole. A string that stood whole is thus not cut for another, though
it can come closer to the edge than the margin; one that was cut by the edge at the call
and cannot be served may be cut further by what serves another, and one that could only
be cut less, at the cost of a margin, is left as it was. A string or a mark of a
legend longer than the canvas is wide or high, less the two margins, is not looked at, and
is reported as well. The left and right sides are judged apart from the bottom and top
ones, and again where the other pair has been given back, since the width of a frame of
locked aspect follows its height.

Room for the text is not bought with the panels: no widening takes an axis below the
share `least_panel`, half by default, of the width and of the height it has without any
padding, a measure that is the same however much padding the figure carries already,
nor, whatever the share, below the padding of the standard, 10 units at the base size.
A title too long for where its panel can stand, or the titles of two panels side by side
that are longer than their panels, could be brought inside the canvas only by pressing
the panels to nothing. A string that a widening could serve only below that share is set
aside and no longer counts on that side and the one opposite: the two get back the
padding they had and are widened anew for the other strings, so that a tick label beside
such a title is still given its room. Once the others are served, the strings set aside
are tried once more from where the figure then stands. A string all but served, with at
most a unit of excess left when a pass presses an axis, keeps what it was given. Of two
strings that cannot both be served, such as the two titles, one is at most, and which
one follows from the order of the passes; where the room does not serve either alone,
both are left. The figure needs shorter text or another layout there, and
`layout_findings` reports what leaves the canvas.

The work ends when going over the figure changes nothing, which a second call then
finds as well. The numbers of rounds and repeats are bounded; a figure still changing
at the bound is left as the last pass made it, and another call goes on from there.

Markers, lines and annotations are not looked at: the frame of the axis cuts them, and
`layout_findings` reports them as well. The limits are settled first, as an export does,
and are left settled.

No widening takes more in one pass than the axis with the least to give could give alone
([`spare_room`](@ref)): a pass that collapsed an axis would be taken back, but the layout
of Makie does not always come to rest on the way (MakieOrg/Makie.jl#5939). For the same
reason a figure in which one size follows another is left as it is, padding and canvas,
whatever its strings need ([`follows_another`](@ref)):

  - one with a row or a column of `Aspect` size, at any depth;
  - one with a `Label` wrapped to its width (`word_wrap = true`) in its layout, whose
    height follows the width of its column;
  - one with an `Axis` in its layout whose limits follow its frame (`autolimitaspect`),
    whose tick labels, and with them the widths beside it, change with its height;
  - one in which a row of the layout of the figure, or a gap between two of its rows,
    has a `Relative` size, a share of what the canvas leaves its rows: where the rows
    are higher than the canvas it would take their height, that share would grow with
    it, and each further call would raise the canvas again.

In the first three a change that spares every axis counted, a wider padding as well as a
canvas raised to the height of its rows, can leave another axis without room. Rows sized
in proportion to one another, `Auto(ratio)`, or by fixed heights, with gaps of fixed
size, are served, and so is a `Relative` row in a layout nested in that of the figure.
Of what is left out in these figures `layout_findings` reports the strings outside the
axes and the legends that reach beyond the canvas; a frame that does, and a string inside
it, are reported by none of its kinds.

The axes counted, for the room, for what a pass may take and for the floors, are those
the figure holds among its blocks. A figure with a block made on its scene and placed in
a cell by hand (`ax = Axis(fig.scene); fig[1, 2] = ax`) is therefore left as it is as
well, padding and canvas ([`placed_by_hand`](@ref)): such an axis would be counted for
none of the three, and a widening could press it to nothing.

Throws `ArgumentError` when `margin` is negative, not finite or a `Bool`, when
`least_panel` is not a number from 0 to 1 or is a `Bool`, when the padding is to be
widened and the layout of `fig` does not carry it as `Outside` padding (a figure that is
left as it is returns without that), and, before
anything is changed, when an axis of `fig`, of whatever kind, is left less than the
padding of the standard in a width or a height that the layout settles, 10 units at the
base size ([`check_room`](@ref)): the canvas is too small for what it holds, the figure
needs a larger one or fewer panels, and the layout of Makie does not come to rest when
the padding of such a figure is moved. An axis given a small width or height of its own,
or standing in a row or column of fixed size, is not refused; a frame that a locked
aspect holds under 10 units, in the dimension it takes from the other one, is, whatever
fixes its cell.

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
    least_panel::Real = MARGIN_PANEL_SHARE,
)
    (!(margin isa Bool) && isfinite(margin) && margin >= 0) ||
        throw(ArgumentError("margin must be non-negative and finite, got $margin"))
    (!(least_panel isa Bool) && 0 <= least_panel <= 1) ||
        throw(ArgumentError("least_panel must be a number from 0 to 1, got $least_panel"))
    # a canvas too small for what it holds leaves axes a unit wide or high, or none: there
    # is no room to give, and the layout of Makie does not come to rest when the padding
    # of such a figure moves (the call would end in a stack overflow)
    room = check_room(fig)
    # A figure in which one size follows another is left as it is, and so is one with a
    # block the figure does not hold, whose axes are not counted here. There a change that
    # spares every axis counted here can leave another one without room (a wider
    # padding, the state without padding in which the floors are measured, a canvas
    # raised to the height of its rows), or the height the canvas is given is not the
    # one it then measures
    if follows_another(fig) || placed_by_hand(fig)
        Makie.update_state_before_display!(fig)
        return fig
    end
    found = size(fig.scene)
    least_height = found[2]
    # a canvas lower than its fixed rows need takes their height first: what is cut off
    # there is no matter of padding
    outside = fig.layout.alignmode[] isa Makie.GridLayoutBase.Outside
    if outside
        padding = layout_padding(fig)
        set_padding!(fig, padding, least_height)
        Makie.update_state_before_display!(fig)
        # A canvas still lower than its rows has not come to rest at their height, and
        # the figure is left as it was found. Its strings are beyond the canvas for want
        # of height, and a widening would go on until it met a padding at which the
        # raise happens to rest, and be kept for it: such a figure came back with a
        # hundred units of padding below
        if layout_height(fig) > size(fig.scene)[2]
            restore_padding!(fig, padding, found)
            Makie.update_state_before_display!(fig)
            return fig
        end
    end
    Makie.update_state_before_display!(fig)
    # what the two sides of a pair may not end worse than: the strings that stand whole
    # on the canvas and within the margin, the frames, the rows
    began = standing(fig, margin)
    # what a widening may take is measured on the axes as they are without any padding,
    # which does not move with the padding already given: a second call has the same
    # floors as the first. No share takes an axis below what a figure must leave it to
    # be gone into at all, or a second call would refuse what the first has made
    if outside
        padding, canvas = layout_padding(fig), size(fig.scene)
        set_padding!(fig, zeros(4), least_height)
        Makie.update_state_before_display!(fig)
        floors = [max.(least_panel .* panel, room) for panel in panel_sizes(fig)]
        restore_padding!(fig, padding, canvas)
        Makie.update_state_before_display!(fig)
    else
        # no side can be widened: the first attempt throws and the floors are not read
        floors = [max.(least_panel .* panel, room) for panel in panel_sizes(fig)]
    end
    # a string set aside while the others were being served is tried again once they
    # are: the figure is gone over until that changes nothing, so that a second call
    # finds nothing to do
    for _ in 1:MARGIN_REPEATS
        state = (fig.layout.alignmode[], size(fig.scene))
        serve_sides!(fig, margin, least_height, floors)
        (fig.layout.alignmode[], size(fig.scene)) == state && break
    end
    # A pass may trade: it is kept where the excess of its side and of the one across
    # goes down together, and what it has moved towards the side across is the business
    # of that side's own passes. Where a block of set width moves with the padding those
    # passes cannot mend it, and a string that stood whole on the canvas is left cut by
    # its edge, a frame further beyond the canvas, or a string beyond the margin it kept
    # for nothing gained. The two sides then get back the padding they had.
    # A string cut by the edge at the call is not looked at: one that cannot be served may
    # be moved by what serves another. Where the pair that is worse has the padding it
    # had, the other one has moved it, and is given back instead. The loop ends with a
    # figure that is worse on no side, or as it was found: each pair is given back once.
    # The canvas is given back with it and follows the rows again from there: an open row
    # takes up what the padding leaves, and would keep a canvas raised for that padding
    # at its height
    given = began.padding
    while given !== nothing
        padding = layout_padding(fig)
        widened = [sides for sides in (1:2, 3:4) if padding[sides] != given[sides]]
        isempty(widened) && break
        now = standing(fig, margin)
        harmed = [sides for sides in (1:2, 3:4) if worse(now, began, sides)]
        isempty(harmed) && break
        # a pair that is worse itself, or else the one that is left
        sides = widened[something(findfirst(in(harmed), widened), 1)]
        padding[sides] = given[sides]
        restore_padding!(fig, padding, began.canvas)
        set_padding!(fig, padding, least_height)
    end
    Makie.update_state_before_display!(fig)
    return fig
end
