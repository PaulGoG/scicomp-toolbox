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
