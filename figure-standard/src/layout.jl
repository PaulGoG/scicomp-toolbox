# Canvas whose height follows the panels it holds.

"""
    size_to_panels!(fig::Figure, rows::Pair{<:Integer, <:Real}...) -> Figure

Fix the height of each listed layout row of `fig`, given as `row => height` in canvas
units, and resize the canvas to the height its layout then measures: legend, panels,
decorations, gaps and padding. The width of the canvas stays as it is. Called last, once
every block is in place. For a panel whose shape is prescribed, such as equal scales on
both axes, the canvas follows the panel instead of the panel shrinking inside a fixed
canvas. Returns `fig`.

Throws `ArgumentError`, before anything is changed, when no pair is given or when a
height is not positive and finite.

# Example
```julia
limits!(ax, -3, 3, -2, 2)                    # equal scales: six units by four
width = ax.scene.viewport[].widths[1]
size_to_panels!(fig, 2 => width * 4 / 6)     # the axis is in row 2
```
"""
function size_to_panels!(fig::Figure, rows::Pair{<:Integer, <:Real}...)
    isempty(rows) && throw(ArgumentError("give at least one pair row => height"))
    for (row, height) in rows
        check_positive_finite("height of row $row", height)
    end
    for (row, height) in rows
        rowsize!(fig.layout, row, Fixed(Float64(height)))
    end
    resize_to_layout!(fig)
    return fig
end
