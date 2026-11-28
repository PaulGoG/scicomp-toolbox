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
