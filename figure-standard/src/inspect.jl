# Inspection of a drawn figure: the ink of its strings, the lines and markers of its axes,
# and the findings of the layout check.

# Glyph collections and their boxes, the outputs of a plot, the camera of a scene and its
# projection are not public API of Makie; its version is bounded in [compat], and the
# tests of layout_findings pin the behaviour relied on.

"""
    LAYOUT_TOLERANCE

Canvas units below which an overlap or an excess does not count, 0.5.
"""
const LAYOUT_TOLERANCE = 0.5

"Messages of [`layout_findings`](@ref): strings longer than this are shortened."
const MESSAGE_STRING_LENGTH = 40

"""
    LayoutFinding

A defect of the layout of a figure, as [`layout_findings`](@ref) reports it. The field
`kind::Symbol` names the defect, `message::String` describes it with the strings and the
axis concerned, and `box::NTuple{4, Float64}` is the place, `(x0, y0, x1, y1)` in canvas
units with the origin at the lower left of the canvas. Axes are named by their place
among the `Axis` blocks of the figure, counted from 1. The kinds are

  - `:canvas`: the ink of a string outside the axes (tick label, axis label, legend entry,
    label), or what a legend draws beside its strings (the lines, markers and fills of its
    entries, its frame where it has one), reaches beyond the canvas; a legend is named by
    its place among the drawn legends of the figure where there are several;
  - `:frame`: the ink of a string drawn inside an axis reaches beyond the frame of that
    axis, where it is cut;
  - `:marker`: markers whose centres lie inside the frame of an axis are cut by it, one
    finding per axis with their number;
  - `:text`: the ink of two strings overlaps, or comes closer than the clearance asked;
    `box` is where their boxes meet;
  - `:data`: a string drawn inside an axis, or a legend that reaches into the frame of
    an axis, lies on a line or on markers of that axis or of a twin over the same frame;
    per axis whose data it lies on, one finding for the lines and one for the markers.
"""
struct LayoutFinding
    kind::Symbol
    message::String
    box::NTuple{4, Float64}
end

"""
    DrawnText

A string as drawn. `box` is the box of its ink, `(x0, y0, x1, y1)` in canvas units, with
sides parallel to the canvas. `string` is the text; `axis` the axis whose scene holds it,
or `nothing` for text outside the axes; `fontsize` the size of its largest glyph in
canvas units. `angle` is the turn of the string [rad], and `ink` the box of its ink in
the frame of the string, that is in canvas coordinates turned back by `angle`: for a
turned string the ink is that rectangle, which `box` only contains. `id` names the
string while the layout changes: the plot that draws it and its number among the strings
of that plot.
"""
struct DrawnText
    box::NTuple{4, Float64}
    string::String
    axis::Union{Axis, Nothing}
    fontsize::Float64
    angle::Float64
    ink::NTuple{4, Float64}
    id::Tuple{UInt, Int}
end

"""
    each_plot(f, scene::Scene)

Call `f(plot, scene)` for every visible plot of `scene` and of its child scenes, with the
scene that holds the plot, through [`each_plot_in`](@ref). The plots of a scene that is not
visible are not drawn and are passed over. Its child scenes are walked all the same: each
scene decides for the plots it holds, and a visible scene below a hidden one is drawn.
"""
function each_plot(f, scene::Scene)
    if scene.visible[]
        for plot in scene.plots
            each_plot_in(f, plot, scene)
        end
    end
    for child in scene.children
        each_plot(f, child)
    end
    return nothing
end

"""
    each_plot_in(f, plot, scene)

Call `f(plot, scene)` for `plot` and for the plots it is built from. A plot that is not
visible is passed over with all it is built from, and the plots below a `Text` plot are
left to that call: they are its own strokes.
"""
function each_plot_in(f, plot, scene)
    Makie.to_value(plot.visible) || return nothing
    f(plot, scene)
    # the plots below a text are its own strokes (fraction bars, radicals), no data
    plot isa Makie.Text && return nothing
    for child in plot.plots
        each_plot_in(f, child, scene)
    end
    return nothing
end

"Corners `(x0, y0, x1, y1)` of the rectangle `box`, as `Float64`."
function corners(box)
    lo, hi = minimum(box), maximum(box)
    return (Float64(lo[1]), Float64(lo[2]), Float64(hi[1]), Float64(hi[2]))
end

"The box `c` moved by the offset `o`."
shifted(c, o) = (c[1] + o[1], c[2] + o[2], c[3] + o[1], c[4] + o[2])

"Corners of the viewport of `scene` in canvas units: for the scene of an axis, its frame."
viewport_corners(scene) = corners(Rect2f(scene.viewport[]))

"Intersection of the boxes `a` and `b`; empty when a corner exceeds its opposite."
overlap(a, b) = (max(a[1], b[1]), max(a[2], b[2]), min(a[3], b[3]), min(a[4], b[4]))

"""
    overlaps(a, b; tol = LAYOUT_TOLERANCE) -> Bool

Whether the boxes `a` and `b` reach into each other by more than `tol` in both
directions. The depth counts, not the length of what they share: a box thinner than
`tol` that lies inside the other overlaps it.
"""
function overlaps(a, b; tol = LAYOUT_TOLERANCE)
    return min(a[3] - b[1], b[3] - a[1]) > tol && min(a[4] - b[2], b[4] - a[2]) > tol
end

"The box `a` widened by `d` on every side."
inflate(a, d) = (a[1] - d, a[2] - d, a[3] + d, a[4] + d)

"Whether the box `a` has an area."
has_area(a) = a[3] > a[1] && a[4] > a[2]

"The point `p` turned by `angle` [rad] about the origin."
function turned(p, angle)
    s, c = sincos(angle)
    return (c * p[1] - s * p[2], s * p[1] + c * p[2])
end

"The four corners, in canvas units, of the rectangle `ink` given in a frame turned by `angle`."
rectangle_corners(ink, angle) = (
    turned((ink[1], ink[2]), angle),
    turned((ink[3], ink[2]), angle),
    turned((ink[3], ink[4]), angle),
    turned((ink[1], ink[4]), angle),
)

"The box, with sides parallel to the canvas, of the rectangle `ink` turned by `angle`."
function hull(ink, angle)
    points = rectangle_corners(ink, angle)
    return (
        minimum(p -> p[1], points),
        minimum(p -> p[2], points),
        maximum(p -> p[1], points),
        maximum(p -> p[2], points),
    )
end

"""
    rectangles_meet(a, angle_a, b, angle_b; tol = LAYOUT_TOLERANCE) -> Bool

Whether two rectangles, each given in a frame turned by its angle, reach into each other
by more than `tol` along every direction that could separate them: the sides of the one
and of the other (separating-axis test). The depth counts, not the length of what they
share, so a rectangle thinner than `tol` that lies inside the other meets it. For equal
angles this is [`overlaps`](@ref) of two boxes.
"""
function rectangles_meet(a, angle_a, b, angle_b; tol = LAYOUT_TOLERANCE)
    points_a, points_b = rectangle_corners(a, angle_a), rectangle_corners(b, angle_b)
    for angle in (angle_a, angle_b)
        s, c = sincos(angle)
        # the two side directions of a rectangle turned by this angle
        for (ux, uy) in ((c, s), (-s, c))
            lo_a, hi_a = extrema(p -> ux * p[1] + uy * p[2], points_a)
            lo_b, hi_b = extrema(p -> ux * p[1] + uy * p[2], points_b)
            min(hi_a - lo_b, hi_b - lo_a) > tol || return false
        end
    end
    return true
end

"""
    same_frame(a::Axis, b::Axis) -> Bool

Whether what is drawn in `a` can lie on what is drawn in `b`: the same axis, or two whose
frames coincide to within `EDGE_TOLERANCE`, as those of an axis and its twin do. An inset
is another frame.
"""
function same_frame(a::Axis, b::Axis)
    a === b && return true
    fa, fb = viewport_corners(a.scene), viewport_corners(b.scene)
    return all(k -> abs(fa[k] - fb[k]) <= EDGE_TOLERANCE, 1:4)
end

"Strings of the text plot `plot` as they were given: plain, rich text or LaTeX strings."
function raw_strings(plot)
    # tick labels keep their strings in input_text, not in text
    raw =
        haskey(plot.attributes.outputs, :input_text) ? Makie.to_value(plot.input_text) :
        Makie.to_value(plot.text)
    return raw isa AbstractVector ? collect(raw) : [raw]
end

"Strings of the text plot `plot`, as Makie resolved them from its arguments."
text_strings(plot) = String[plain_string(s) for s in raw_strings(plot)]

"A string, rich text or LaTeX string as plain `String`."
plain_string(s::AbstractString) = String(s)
plain_string(s) = sprint(print, s)

"""
    per_glyph(values, i)

Entry `i` of an attribute of a glyph collection, which holds one value per glyph or one
for all of them, possibly wrapped in a container with the field `sv`. A fixed-size vector
is one value.
"""
per_glyph(values::AbstractVector, i) = values isa Makie.VecTypes ? values : values[i]
per_glyph(values, i) = hasproperty(values, :sv) ? per_glyph(values.sv, i) : values

"Entry `k` of an attribute given once or per element; a fixed-size vector is one value."
per_element(values, k) =
    values isa AbstractVector && !(values isa Makie.VecTypes) ? values[min(k, end)] : values

"Angle [rad] of a turn in the plane: a number, or a quaternion about the z-axis."
turn_angle(q) = q isa Number ? Float64(q) : 2 * atan(Float64(q[3]), Float64(q[4]))

"Whether the turn `q` lies in the plane of the canvas: a number, or a quaternion about z."
planar(q) = q isa Number || (abs(q[1]) <= 1.0e-6 && abs(q[2]) <= 1.0e-6)

"Glyph collections of the text plot `plot`, one per string."
function glyph_collections(plot)
    collections = Makie.to_value(plot.glyphcollections)
    return collections isa AbstractVector ? collections : [collections]
end

"""
    outline_widths(plot, j) -> Vector{Float64}

For each glyph of string `j` of the text plot `plot`, the width [canvas units] of the
outline it is drawn with, 0 for a glyph without one: a stroke of some width in a colour
that is seen, as the plot hands both to the backend glyph by glyph. A plain string and a
LaTeX string take the stroke of the plot, which holds it once or per string; rich text is
drawn without an outline whatever the plot says.
"""
function outline_widths(plot, j)
    block = Makie.to_value(plot.text_blocks)[j]
    widths = Makie.to_value(plot.text_strokewidth)
    colours = Makie.to_value(plot.text_strokecolor)
    return Float64[
        (per_glyph(widths, k) > 0 && !unseen(per_glyph(colours, k))) ?
        per_glyph(widths, k) : 0.0 for k in block
    ]
end

"""
    outlined(plot, j) -> Vector{Bool}

For each glyph of string `j` of the text plot `plot`, whether it is drawn with an outline
([`outline_widths`](@ref)).
"""
outlined(plot, j) = outline_widths(plot, j) .> 0

"The colour of glyph `i` of `collection`, or `nothing` where the collection holds none."
function glyph_colour(collection, i)
    colours = collection.colors
    hasproperty(colours, :sv) && (colours = colours.sv)
    colours isa AbstractVector || return colours
    return checkbounds(Bool, colours, i) ? colours[i] : nothing
end

"""
    inked(collection, i, outline::Bool) -> Bool

Whether glyph `i` of `collection` is drawn and leaves ink: CairoMakie skips the glyph 0,
a glyph of size 0 covers nothing, a space has an outline without area, and a glyph in a
fully transparent colour, which the `alpha` of the plot gives every glyph and rich text
or a colour per string gives some, shows only where it is drawn with an outline
(`outline`, see [`outlined`](@ref)).
"""
function inked(collection, i, outline::Bool)
    collection.glyphs[i] == 0 && return false
    (outline || !unseen(glyph_colour(collection, i))) || return false
    scale = per_glyph(collection.scales, i)
    (scale[1] > 0 && scale[2] > 0) || return false
    ink = collection.extents[i].ink_bounding_box
    lo, hi = minimum(ink), maximum(ink)
    return hi[1] > lo[1] && hi[2] > lo[2]
end

"""
    string_sizes(plot) -> Vector{Float64}

Size [canvas units] of each string of the text plot `plot`: that of its largest glyph
with ink, so that a size given to a part of rich text counts and an exponent does not
lower the size of its string. `NaN` for a string without ink. Only the glyphs are read,
not where they are placed.
"""
function string_sizes(plot)
    sizes = Float64[]
    for (j, collection) in enumerate(glyph_collections(plot))
        outline = outlined(plot, j)
        largest = NaN
        for i in eachindex(collection.glyphs)
            inked(collection, i, outline[i]) || continue
            size_i = Float64(maximum(per_glyph(collection.scales, i)))
            largest = isnan(largest) ? size_i : max(largest, size_i)
        end
        push!(sizes, largest)
    end
    return sizes
end

"""
    ink_rectangles(plot) -> Vector{Tuple{Float64, NTuple{4, Float64}}}

Turn [rad] and rectangle of the ink of each string of the text plot `plot`, the rectangle
`(u0, v0, u1, v1)` in the frame of the string: the coordinates in which the plot sizes its
glyphs, turned back by the turn. The rectangle is the union of the outlines of the glyphs
and of the strokes the plot draws with them (fraction bars, radicals), where Makie's own
boxes are those of the line. A glyph drawn with an outline is larger by half the width of
that stroke on every side, which is drawn astride the contour of the glyph. A stroke belongs to the string whose glyphs it lies nearest
to; one in a fully transparent colour or of no width, as a string that is not drawn has
them, is left out. A string without ink has a rectangle of infinite corners; a plot
without a glyph has none.
"""
function ink_rectangles(plot)
    collections = glyph_collections(plot)
    rectangles = Tuple{Float64, NTuple{4, Float64}}[]
    # a text plot without a glyph makes glyph_boundingboxes throw: no boxes, and no request
    any(collection -> !isempty(collection.glyphs), collections) || return rectangles
    # Makie's own boxes are those of the line (descender to ascender, advance to advance)
    placed = Makie.glyph_boundingboxes(plot)
    relative = Makie.fast_glyph_boundingboxes(plot)
    offsets = Makie.to_value(plot.offset)
    k = 0
    for (j, collection) in enumerate(collections)
        strokes = outline_widths(plot, j)
        outline = strokes .> 0
        offset = offsets isa AbstractVector{<:Number} ? offsets : offsets[min(j, end)]
        first_inked =
            findfirst(i -> inked(collection, i, outline[i]), eachindex(collection.glyphs))
        angle =
            first_inked === nothing ? 0.0 :
            turn_angle(per_glyph(collection.rotations, first_inked))
        u0 = v0 = Inf
        u1 = v1 = -Inf
        for i in eachindex(collection.glyphs)
            k += 1
            inked(collection, i, outline[i]) || continue
            # the placed and the relative box carry the offset of the text alike: their
            # difference is the anchor of the string without it
            anchor = minimum(placed[k]) .- minimum(relative[k])
            # origins carry the turn of the string; an outline turns about its origin
            origin = collection.origins[i]
            at = (anchor[1] + offset[1] + origin[1], anchor[2] + offset[2] + origin[2])
            # the ink of a glyph, in units of the font size about the origin of the glyph
            ink = collection.extents[i].ink_bounding_box
            lo, hi = minimum(ink), maximum(ink)
            scale = per_glyph(collection.scales, i)
            glyph_angle = turn_angle(per_glyph(collection.rotations, i))
            # an outline is drawn astride the contour: half its width lies outside
            half = strokes[i] / 2
            for (cx, sx) in ((lo[1], -1), (hi[1], 1)), (cy, sy) in ((lo[2], -1), (hi[2], 1))
                corner = turned(
                    (cx * scale[1] + sx * half, cy * scale[2] + sy * half),
                    glyph_angle,
                )
                u, v = turned((at[1] + corner[1], at[2] + corner[2]), -angle)
                u0, v0, u1, v1 = min(u0, u), min(v0, v), max(u1, u), max(v1, v)
            end
        end
        push!(rectangles, (angle, (u0, v0, u1, v1)))
    end
    # the strokes of the plot: each joins the string whose glyphs it lies nearest to, so
    # that the order of the strokes does not matter
    glyph_rectangles = copy(rectangles)
    for child in plot.plots
        child isa Makie.LineSegments || continue
        Makie.to_value(child.visible) || continue
        Makie.to_value(child.space) === :pixel || continue
        points = Makie.to_value(child.positions)
        colours = Makie.to_value(child.color)
        widths = Makie.to_value(child.linewidth)
        for n in 1:2:(length(points) - 1)
            p, q = points[n], points[n + 1]
            (all(isfinite, p) && all(isfinite, q)) || continue
            # a stroke takes the colour of its string: that of a string drawn fully
            # transparent is not drawn, and would pass to the nearest string that is
            (unseen(per_element(colours, n)) && unseen(per_element(colours, n + 1))) &&
                continue
            half = 0.5 * Float64(max(per_element(widths, n), per_element(widths, n + 1)))
            half > 0 || continue
            best, distance = 0, Inf
            for (j, (angle, ink)) in enumerate(glyph_rectangles)
                all(isfinite, ink) || continue
                m = turned(((p[1] + q[1]) / 2, (p[2] + q[2]) / 2), -angle)
                d = hypot(
                    max(ink[1] - m[1], 0.0, m[1] - ink[3]),
                    max(ink[2] - m[2], 0.0, m[2] - ink[4]),
                )
                d < distance && ((best, distance) = (j, d))
            end
            best == 0 && continue
            angle, ink = rectangles[best]
            a, b = turned((p[1], p[2]), -angle), turned((q[1], q[2]), -angle)
            span = hypot(b[1] - a[1], b[2] - a[2])
            span > 0 || continue
            # a stroke ends at its end points and is half its width wide on either side
            across = (-(b[2] - a[2]) / span * half, (b[1] - a[1]) / span * half)
            for end_point in (a, b), side in (-1, 1)
                u, v = end_point[1] + side * across[1], end_point[2] + side * across[2]
                ink = (min(ink[1], u), min(ink[2], v), max(ink[3], u), max(ink[4], v))
            end
            rectangles[best] = (angle, ink)
        end
    end
    return rectangles
end

"""
    measurable(plot, scene, axis) -> Bool

Whether the ink of the text plot `plot` of `scene` can be measured in canvas units: its
glyphs are sized in canvas units (`markerspace = :pixel`, or the units of a scene whose
camera is that of the canvas, as the scenes of the blocks are), it lies in such a scene
or in the scene of an `Axis` (`axis`), its marker is not transformed with the data, and
its turn lies in the plane of the canvas. Text in the scene of another kind of axis
(`PolarAxis`, `Axis3`, `LScene`) is not measured.
"""
function measurable(plot, scene, axis)
    on_canvas = Makie.cameracontrols(scene) isa Makie.PixelCamera
    (axis !== nothing || on_canvas) || return false
    space = Makie.to_value(plot.markerspace)
    (space === :pixel || (axis === nothing && space === :data)) || return false
    Makie.to_value(plot.transform_marker) && return false
    turns = Makie.to_value(plot.rotation)
    return turns isa AbstractVector ? all(planar, turns) : planar(turns)
end

"""
    drawn_texts(fig::Figure) -> Vector{DrawnText}

Every visible string of `fig` with ink whose ink can be measured
([`measurable`](@ref)), as a [`DrawnText`](@ref) in canvas units. Text drawn fully
transparent is left out, a whole plot ([`transparent`](@ref)) as well as single strings
and glyphs ([`inked`](@ref)).
"""
function drawn_texts(fig::Figure)
    axis_of_scene =
        Dict{Scene, Axis}(block.scene => block for block in fig.content if block isa Axis)
    texts = DrawnText[]
    each_plot(fig.scene) do plot, scene
        plot isa Makie.Text || return
        axis = get(axis_of_scene, scene, nothing)
        measurable(plot, scene, axis) || return
        transparent(plot) && return
        rectangles = ink_rectangles(plot)
        strings = text_strings(plot)
        length(strings) == length(rectangles) || (strings = fill("", length(rectangles)))
        sizes = string_sizes(plot)
        # a block scene has its origin at (0, 0); that of an axis is offset by its viewport
        origin = scene.viewport[].origin
        for (i, (angle, ink)) in enumerate(rectangles)
            all(isfinite, ink) || continue
            ink = shifted(ink, turned(origin, -angle))
            push!(
                texts,
                DrawnText(
                    hull(ink, angle),
                    strings[i],
                    axis,
                    sizes[i],
                    angle,
                    ink,
                    (objectid(plot), i),
                ),
            )
        end
    end
    return texts
end

"""
    rich_sizes!(sizes, text, size) -> sizes

Add to `sizes` the font sizes [canvas units] at which the rich text `text` sets what
stands on the lines of its string: every piece of text with something to show, at the
size the nearest part around it gives or else at `size`. A subscript, a superscript and
any other part that is not a plain span is a script and is left out with all it holds.
"""
function rich_sizes!(sizes, text::Makie.RichText, size)
    text.type === :span || return sizes
    given = get(text.attributes, :fontsize, size)
    own = given isa Number || given isa Makie.VecTypes ? Float64(maximum(given)) : size
    foreach(child -> rich_sizes!(sizes, child, own), text.children)
    return sizes
end
function rich_sizes!(sizes, text::AbstractString, size)
    all(isspace, text) || push!(sizes, size)
    return sizes
end

"""
    lettering(plot) -> Vector{Float64}

Sizes [canvas units] of the lettering of the text plot `plot`: for each string with ink
the size of its largest glyph, so that an exponent does not lower the size of its
string, and, for rich text, also the smallest size at which it sets text on a line of
the string ([`rich_sizes!`](@ref)), where that size is among those of its glyphs. A part
of rich text set smaller, a note after a title or a second line, is lettering of its own
size; a subscript or a superscript is not. In a LaTeX string only the largest glyph
counts. Only the strings and their glyphs are read, not where they are placed.
"""
function lettering(plot)
    sizes = Float64[]
    collections = glyph_collections(plot)
    raw = raw_strings(plot)
    given = Makie.to_value(plot.fontsize)
    for (j, collection) in enumerate(collections)
        outline = outlined(plot, j)
        scales = Float64[
            maximum(per_glyph(collection.scales, i)) for
            i in eachindex(collection.glyphs) if inked(collection, i, outline[i])
        ]
        isempty(scales) && continue
        largest = maximum(scales)
        push!(sizes, largest)
        (length(raw) == length(collections) && raw[j] isa Makie.RichText) || continue
        base = Float64(maximum(per_element(given, j)))
        # what the parts say is checked against what the glyphs show
        shown = filter(rich_sizes!(Float64[], raw[j], base)) do size
            return any(scale -> isapprox(scale, size; rtol = 1.0e-3), scales)
        end
        smallest = minimum(shown; init = largest)
        smallest < largest && push!(sizes, smallest)
    end
    return sizes
end

"""
    canvas_sized(plot, scene) -> Bool

Whether the glyphs of the text plot `plot` of `scene` are sized in canvas units:
`markerspace = :pixel`, or the units of a scene whose camera is that of the canvas, as
the scenes of the blocks are. Text sized in the units of the data is not.
"""
function canvas_sized(plot, scene)
    space = Makie.to_value(plot.markerspace)
    return space === :pixel ||
           (space === :data && Makie.cameracontrols(scene) isa Makie.PixelCamera)
end

"""
    lettering_sizes(fig::Figure) -> Vector{Float64}

Sizes [canvas units] of the lettering `fig` shows ([`lettering`](@ref)), outside the axes
and inside them: tick labels, axis labels, titles, legend entries and titles, the labels
of colour bars, `Label` blocks, annotations, and the text of other kinds of axes. They
are those of the visible text plots whose glyphs are sized in canvas units
([`canvas_sized`](@ref)) and that are not drawn fully transparent
([`transparent`](@ref)); a label that is hidden or empty leaves no string. Only the
glyphs of a plot are read, not where they are placed, so the result holds before the
limits of the axes are settled, and an annotation that lies outside its frame counts
all the same.
"""
function lettering_sizes(fig::Figure)
    sizes = Float64[]
    each_plot(fig.scene) do plot, scene
        plot isa Makie.Text || return
        canvas_sized(plot, scene) || return
        transparent(plot) && return
        append!(sizes, lettering(plot))
    end
    return sizes
end

"""
    clipped_segment(p, q, box) -> Union{Nothing, NTuple{2, NTuple{2, Float64}}}

The part of the segment from `p` to `q` inside the box `box` (Liang–Barsky clipping), or
`nothing` when none of it is.
"""
function clipped_segment(p, q, box)
    t0, t1 = 0.0, 1.0
    d = (q[1] - p[1], q[2] - p[2])
    for (delta, lo, hi, start) in
        ((d[1], box[1], box[3], p[1]), (d[2], box[2], box[4], p[2]))
        if delta == 0
            (lo <= start <= hi) || return nothing
        else
            ta, tb = (lo - start) / delta, (hi - start) / delta
            ta > tb && ((ta, tb) = (tb, ta))
            t0 = max(t0, ta)
            t1 = min(t1, tb)
            t0 > t1 && return nothing
        end
    end
    return ((p[1] + t0 * d[1], p[2] + t0 * d[2]), (p[1] + t1 * d[1], p[2] + t1 * d[2]))
end

"Whether the segment from `p` to `q` meets the box `box`."
segment_meets(p, q, box) = clipped_segment(p, q, box) !== nothing

"""
    canvas_positions(plot, scene) -> Vector{NTuple{2, Float64}}

Positions of the line or scatter plot `plot` of the scene of an axis, in canvas units.
The scene of an `Axis` maps the transformed positions to the canvas by one affine map,
which is taken from three projected points and applied to all of them: projecting a
million points one by one costs seconds. The arithmetic is done in `Float64` whatever the
positions are held in, since a view far into the data multiplies their rounding. A
position with a component that is not finite, its depth included, is not drawn and is
`(NaN, NaN)`.
"""
function canvas_positions(plot, scene)
    transformed = Makie.to_value(plot.positions_transformed)
    positions = fill((NaN, NaN), length(transformed))
    finite(p) = all(isfinite, p)
    first_finite = findfirst(finite, transformed)
    first_finite === nothing && return positions
    origin = scene.viewport[].origin
    base = Float64.(Tuple(transformed[first_finite]))
    # steps of the size of the data, so that the three points are well apart
    xs = extrema(Float64(p[1]) for p in transformed if finite(p))
    ys = extrema(Float64(p[2]) for p in transformed if finite(p))
    dx = xs[2] > xs[1] ? xs[2] - xs[1] : 1.0
    dy = ys[2] > ys[1] ? ys[2] - ys[1] : 1.0
    at(x, y) =
        Makie.project(scene, Makie.Point{length(base), Float64}(x, y, base[3:end]...))
    p0 = at(base[1], base[2])
    px = at(base[1] + dx, base[2])
    py = at(base[1], base[2] + dy)
    return affine_positions!(positions, transformed, base, (dx, dy), origin, p0, px, py)
end

"The loop of [`canvas_positions`](@ref), a function of its own so that it compiles for the types at hand."
function affine_positions!(positions, transformed, base, steps, origin, p0, px, py)
    ox, oy = Float64(origin[1]) + Float64(p0[1]), Float64(origin[2]) + Float64(p0[2])
    ax, ay = Float64(px[1]) - Float64(p0[1]), Float64(px[2]) - Float64(p0[2])
    bx, by = Float64(py[1]) - Float64(p0[1]), Float64(py[2]) - Float64(p0[2])
    for (k, point) in enumerate(transformed)
        all(isfinite, point) || continue
        u = (Float64(point[1]) - base[1]) / steps[1]
        v = (Float64(point[2]) - base[2]) / steps[2]
        positions[k] = (ox + u * ax + v * bx, oy + u * ay + v * by)
    end
    return positions
end

"Whether `color` is fully transparent: one such colour, or one per element, all of them."
unseen(color) = color isa Makie.Colorant && Makie.Colors.alpha(color) == 0
unseen(colors::AbstractVector) = !isempty(colors) && all(unseen, colors)

"""
    transparent(plot) -> Bool

Whether the plot `plot` leaves nothing on the canvas: its `alpha` is 0 or its colour, one
or one per element, is fully transparent, and, for markers and text, which can carry an
outline, that outline has no width or a fully transparent colour. `alpha` does not reach
the outline: markers drawn hollow, a transparent face inside a stroke, are drawn.
"""
function transparent(plot)
    (Makie.to_value(plot.alpha) == 0 || unseen(Makie.to_value(plot.color))) || return false
    plot isa Union{Makie.Scatter, Makie.Text} || return true
    all(<=(0), Makie.to_value(plot.strokewidth)) && return true
    return unseen(Makie.to_value(plot.strokecolor))
end

"""
    marker_reaches(plot) -> Function

A function of the index of a marker of the scatter plot `plot` that returns half its
extent across and along the canvas [canvas units], half its stroke included: a
`BezierPath` marker, as the markers given by name are held, by the box of its outline,
on the farther side where the outline is not centred on its point; any other by its full
size. A marker without a face, by the `alpha` or the colour of the plot, and without an
outline, by its own stroke width or the stroke colour of the plot, has no extent. The
turn and the offset of the markers are not looked at. The attributes of the plot are
read once.
"""
function marker_reaches(plot)
    sizes = Makie.to_value(plot.markersize)
    markers = Makie.to_value(plot.marker)
    strokes = Makie.to_value(plot.strokewidth)
    # the face of the markers and their outline, where the whole plot shows none
    faceless = Makie.to_value(plot.alpha) == 0 || unseen(Makie.to_value(plot.color))
    strokeless = unseen(Makie.to_value(plot.strokecolor))
    fractions = Dict{Any, NTuple{2, Float64}}()
    function reach(size, marker, stroke)
        outline = strokeless ? 0.0 : max(Float64(stroke), 0.0)
        # neither face nor outline: the marker is not drawn
        (faceless && outline == 0) && return (0.0, 0.0)
        width, height = size isa Number ? (size, size) : (size[1], size[2])
        fraction = get!(fractions, marker) do
            marker isa Makie.BezierPath || return (1.0, 1.0)
            box = Makie.bbox(marker)
            lo, hi = minimum(box), maximum(box)
            # twice the farther side: a path need not be centred on its point
            return (
                2.0 * max(abs(Float64(lo[1])), abs(Float64(hi[1]))),
                2.0 * max(abs(Float64(lo[2])), abs(Float64(hi[2]))),
            )
        end
        half = 0.5 * outline
        return (0.5 * fraction[1] * width + half, 0.5 * fraction[2] * height + half)
    end
    per_marker(values) = values isa AbstractVector && !(values isa Makie.VecTypes)
    # an attribute given per marker and empty: Makie draws no marker
    any(values -> per_marker(values) && isempty(values), (sizes, markers, strokes)) &&
        return _ -> (0.0, 0.0)
    if !per_marker(sizes) && !per_marker(markers) && !per_marker(strokes)
        # one size, one marker, one stroke: one reach for all
        constant = reach(sizes, markers, strokes)
        return _ -> constant
    end
    return k ->
        reach(per_element(sizes, k), per_element(markers, k), per_element(strokes, k))
end

"What can lie on data: its place on the canvas, the rectangle of its ink, its turn, its name."
const Cover = Tuple{NTuple{4, Float64}, NTuple{4, Float64}, Float64, String}

"""
    lines_on_covers!(on_line, points, step, frame, covers, reach)

Mark in `on_line` the `covers` that a segment of the line through `points` (every one,
or every second for `step = 2`) meets within `reach`, the line cut at `frame`. The loops
over the points of a plot are functions of their own, so that they compile for the types
at hand.
"""
function lines_on_covers!(
    on_line::BitVector,
    points::Vector{NTuple{2, Float64}},
    step::Int,
    frame::NTuple{4, Float64},
    covers::Vector{Cover},
    reach::Float64,
)
    for k in 1:step:(length(points) - 1)
        p, q = points[k], points[k + 1]
        (isfinite(p[1]) && isfinite(p[2]) && isfinite(q[1]) && isfinite(q[2])) || continue
        # the frame of the axis cuts the line
        part = clipped_segment(p, q, frame)
        part === nothing && continue
        for (c, (place, ink, angle, _)) in enumerate(covers)
            on_line[c] && continue
            near = clipped_segment(part[1], part[2], inflate(place, reach))
            near === nothing && continue
            on_line[c] = segment_meets(
                turned(near[1], -angle),
                turned(near[2], -angle),
                inflate(ink, reach),
            )
        end
    end
    return on_line
end

"""
    markers_on_covers!(on_markers, points, reaches, frame, covers, clearance)
        -> Tuple{Int, NTuple{4, Float64}}

Count in `on_markers` the markers at `points`, of the half extents `reaches(k)`, that
lie on each of the `covers` or within `clearance` of it, and return the number of
markers centred inside `frame` that it cuts with the box around them. A centre within
the tolerance of the edge of the frame is inside it. A marker counts against the covers
by what the frame leaves of its box, wherever its centre lies; against a turned string,
by the box that holds that part in the frame of the string.
"""
function markers_on_covers!(
    on_markers::Vector{Int},
    points::Vector{NTuple{2, Float64}},
    reaches,
    frame::NTuple{4, Float64},
    covers::Vector{Cover},
    clearance::Float64,
)
    cut = 0
    cutbox = (Inf, Inf, -Inf, -Inf)
    # a centre on the edge of the frame is inside it: the projection rounds
    inside = inflate(frame, LAYOUT_TOLERANCE)
    turns = NTuple{2, Float64}[abs.(sincos(angle)) for (_, _, angle, _) in covers]
    for (k, p) in enumerate(points)
        (isfinite(p[1]) && isfinite(p[2])) || continue
        across, along = reaches(k)::NTuple{2, Float64}
        # a marker of no extent is not drawn
        (across > 0 && along > 0) || continue
        marker = (p[1] - across, p[2] - along, p[1] + across, p[2] + along)
        # what the frame leaves of the marker
        drawn = overlap(marker, frame)
        has_area(drawn) || continue
        centred = inside[1] <= p[1] <= inside[3] && inside[2] <= p[2] <= inside[4]
        wide, high = drawn[3] - drawn[1], drawn[4] - drawn[2]
        # of a marker centred outside the frame a sliver does not count: in a direction
        # in which the frame cuts it, more than the tolerance has to show
        centred ||
            (
                (
                    wide > LAYOUT_TOLERANCE ||
                    (drawn[1], drawn[3]) == (marker[1], marker[3])
                ) &&
                (high > LAYOUT_TOLERANCE || (drawn[2], drawn[4]) == (marker[2], marker[4]))
            ) ||
            continue
        if centred && (
            min(p[1] - frame[1], frame[3] - p[1]) < across - LAYOUT_TOLERANCE ||
            min(p[2] - frame[2], frame[4] - p[2]) < along - LAYOUT_TOLERANCE
        )
            cut += 1
            cutbox = (
                min(cutbox[1], marker[1]),
                min(cutbox[2], marker[2]),
                max(cutbox[3], marker[3]),
                max(cutbox[4], marker[4]),
            )
        end
        for (c, (place, ink, angle, _)) in enumerate(covers)
            overlaps(inflate(place, clearance), drawn) || continue
            # the box, in the frame of the string, of the part that is drawn
            centre = turned(((drawn[1] + drawn[3]) / 2, (drawn[2] + drawn[4]) / 2), -angle)
            sine, cosine = turns[c]
            half_wide = (cosine * wide + sine * high) / 2
            half_high = (sine * wide + cosine * high) / 2
            turned_marker = (
                centre[1] - half_wide,
                centre[2] - half_high,
                centre[1] + half_wide,
                centre[2] + half_high,
            )
            overlaps(inflate(ink, clearance), turned_marker) && (on_markers[c] += 1)
        end
    end
    return cut, cutbox
end

"`s`, shortened with an ellipsis when longer than `MESSAGE_STRING_LENGTH` characters."
function abbreviated(s)
    length(s) > MESSAGE_STRING_LENGTH || return s
    return first(s, MESSAGE_STRING_LENGTH - 3) * "…"
end

"""
    legend_boxes(fig::Figure) -> Vector{Pair{Legend, NTuple{4, Float64}}}

Every legend among the blocks of `fig` that is drawn, with its box in canvas units: the
place the layout, or a bounding box of its own, gives it. The box is not what the legend
draws: it holds the gaps between the entries, the padding and the margin of the legend,
and the blank on either side of entries narrower than a width the legend was given; the
entries of one given less than they need reach beyond it. A legend that is hidden, or
whose box has no area, is left out.
"""
function legend_boxes(fig::Figure)
    found = Pair{Legend, NTuple{4, Float64}}[]
    for block in fig.content
        (block isa Legend && block.blockscene.visible[]) || continue
        box = corners(block.layoutobservables.computedbbox[])
        has_area(box) && push!(found, block => box)
    end
    return found
end

"""
    mark_box(plot, scene) -> Union{NTuple{4, Float64}, Nothing}

The box of what the primitive plot `plot` of `scene`, a scene in canvas units, leaves on
the canvas: of lines and segments, every one with half its width on either side and cut
square at its ends; of markers, with their size and their stroke ([`marker_reaches`](@ref));
of anything else, the box Makie gives it. `nothing` for a plot that draws nothing: without
a point, of no width, or fully transparent.
"""
function mark_box(plot, scene)
    box = (Inf, Inf, -Inf, -Inf)
    add(b) =
        (box = (min(box[1], b[1]), min(box[2], b[2]), max(box[3], b[3]), max(box[4], b[4])))
    if plot isa Union{Makie.Lines, Makie.LineSegments}
        transparent(plot) && return nothing
        widths = Makie.to_value(plot.linewidth)
        half = 0.5 * maximum(Float64(w) for w in widths if isfinite(w); init = 0.0)
        half > 0 || return nothing
        points = canvas_positions(plot, scene)
        for k in 1:(plot isa Makie.LineSegments ? 2 : 1):(length(points) - 1)
            p, q = points[k], points[k + 1]
            span = hypot(q[1] - p[1], q[2] - p[2])
            (isfinite(span) && span > 0) || continue
            # half the width, across the line and not along it
            dx = half * abs(q[2] - p[2]) / span
            dy = half * abs(q[1] - p[1]) / span
            add((
                min(p[1], q[1]) - dx,
                min(p[2], q[2]) - dy,
                max(p[1], q[1]) + dx,
                max(p[2], q[2]) + dy,
            ))
        end
    elseif plot isa Makie.Scatter
        transparent(plot) && return nothing
        reaches = marker_reaches(plot)
        for (k, p) in enumerate(canvas_positions(plot, scene))
            across, along = reaches(k)
            (all(isfinite, p) && across > 0 && along > 0) || continue
            add((p[1] - across, p[2] - along, p[1] + across, p[2] + along))
        end
    else
        Makie.to_value(plot.alpha) == 0 && return nothing
        # an image has values in place of a colour
        (haskey(plot.attributes, :color) && unseen(Makie.to_value(plot.color))) &&
            return nothing
        b = corners(Makie.Rect2d(Makie.boundingbox(plot)))
        all(isfinite, b) && add(b)
    end
    return has_area(box) ? box : nothing
end

"""
    legend_marks(fig::Figure)
        -> Vector{Pair{Legend, Vector{Pair{UInt, NTuple{4, Float64}}}}}

Every legend of [`legend_boxes`](@ref) with what it draws beside its strings: for each
primitive plot of its scene that leaves something on the canvas ([`mark_box`](@ref)), the
identity of the plot and its box in canvas units. These are the lines, markers and fills
of the entries, the patches behind them where they have a colour, and the frame and the
background of a legend with `framevisible = true`. Its strings are among
[`drawn_texts`](@ref).
"""
function legend_marks(fig::Figure)
    found = Pair{Legend, Vector{Pair{UInt, NTuple{4, Float64}}}}[]
    for (legend, _) in legend_boxes(fig)
        marks = Pair{UInt, NTuple{4, Float64}}[]
        each_plot(legend.scene) do plot, scene
            (plot isa Makie.Text || !isempty(plot.plots)) && return
            box = mark_box(plot, scene)
            box === nothing || push!(marks, objectid(plot) => box)
            return
        end
        push!(found, legend => marks)
    end
    return found
end

"Name of `axis` in messages: its place among the `Axis` blocks of `fig`, from 1."
function axis_name(fig::Figure, axis::Axis)
    axis_blocks = [block for block in fig.content if block isa Axis]
    return "axis " * string(findfirst(block -> block === axis, axis_blocks))
end

"""
    layout_findings(fig::Figure; clearance::Real = 0) -> Vector{LayoutFinding}

The defects of the layout of `fig` as drawn, one [`LayoutFinding`](@ref) each: strings
and legends beyond the canvas (`:canvas`), annotations cut by the frame of their axis (`:frame`),
markers cut by the frame (`:marker`), strings on strings (`:text`), and annotations or a
legend over the data of an axis (`:data`). An empty vector is a layout without them. The
limits of the axes are settled first, as an export does.

Strings are measured by the rectangle of their ink, turned as the string is: the union of
the outlines of their glyphs and of the strokes drawn with them (fraction bars,
radicals), exact to about a canvas unit. Tick labels turned by 45° are therefore judged
by their own rectangles, not by the boxes around them. Data are the `Lines` and
`LineSegments` of positive width, widened by half their largest width and cut at the
frame of the axis that draws them, and the markers of `Scatter` plots, widened by half
their extent in each direction and half their stroke: a `BezierPath` marker by its
outline, any other by its full size. Over the data a legend counts by its box, the gaps
between its entries included, as far as it reaches into the frame; against the canvas, by
what it draws. Filled areas, heat maps, images,
the grid, plots drawn fully transparent, text and markers sized in data units, lines and
markers placed in another space than that of the data, and text inside other kinds of
axes than `Axis` are not looked at, nor are the turn and the offset of markers; a legend
that is hidden does not count. Strings inside two axes are not compared: axes side by
side cut their own, and an inset is judged on its own, since what lies under it may be
covered by it. An axis and its twin over the same frame are judged together. Of an
annotation that leaves its frame only what is inside it counts against other strings and
the data, by the box around it when it is turned; one that lies wholly outside its frame
is not drawn and counts against nothing. `clearance` is the distance [canvas units] asked
between the ink of two strings and between ink and a line or a marker; at 0 only an
overlap counts.

The function reads parts of Makie that are not public API (glyph collections, glyph
boxes, the camera and the projection of a scene); the version of Makie is bounded in
`[compat]`, and the tests pin the behaviour relied on.

Throws `ArgumentError` when `clearance` is negative or not finite.

# Example
```julia
for finding in layout_findings(fig; clearance = 4)
    println(finding.kind, ": ", finding.message)
end
```
"""
function layout_findings(fig::Figure; clearance::Real = 0)
    (!(clearance isa Bool) && isfinite(clearance) && clearance >= 0) ||
        throw(ArgumentError("clearance must be non-negative and finite, got $clearance"))
    clearance = Float64(clearance)
    Makie.update_state_before_display!(fig)
    findings = LayoutFinding[]
    width, height = size(fig.scene)
    texts = drawn_texts(fig)
    frame_of(t) = viewport_corners(t.axis.scene)
    # text beyond the canvas, and annotations beyond the frame of their axis
    for t in texts
        b = t.box
        if t.axis === nothing
            if b[1] < -LAYOUT_TOLERANCE ||
               b[2] < -LAYOUT_TOLERANCE ||
               b[3] > width + LAYOUT_TOLERANCE ||
               b[4] > height + LAYOUT_TOLERANCE
                message = "\"$(abbreviated(t.string))\" reaches beyond the canvas"
                push!(findings, LayoutFinding(:canvas, message, b))
            end
        else
            f = frame_of(t)
            if b[1] < f[1] - LAYOUT_TOLERANCE ||
               b[2] < f[2] - LAYOUT_TOLERANCE ||
               b[3] > f[3] + LAYOUT_TOLERANCE ||
               b[4] > f[4] + LAYOUT_TOLERANCE
                message =
                    "annotation \"$(abbreviated(t.string))\" is cut by the frame of " *
                    axis_name(fig, t.axis)
                push!(findings, LayoutFinding(:frame, message, b))
            end
        end
    end
    # a legend beyond the canvas: the marks of its entries stand beside the labels and are
    # cut with them or alone. One finding for a legend, with the box around the marks cut
    legends = legend_boxes(fig)
    for (k, (_, marks)) in enumerate(legend_marks(fig))
        cut = [
            b for (_, b) in marks if b[1] < -LAYOUT_TOLERANCE ||
                b[2] < -LAYOUT_TOLERANCE ||
                b[3] > width + LAYOUT_TOLERANCE ||
                b[4] > height + LAYOUT_TOLERANCE
        ]
        isempty(cut) && continue
        name = length(legends) == 1 ? "the legend" : "legend $k"
        place = (
            minimum(b[1] for b in cut),
            minimum(b[2] for b in cut),
            maximum(b[3] for b in cut),
            maximum(b[4] for b in cut),
        )
        push!(findings, LayoutFinding(:canvas, "$name reaches beyond the canvas", place))
    end
    # what is drawn of a string: the frame of its axis cuts an annotation, and one whose
    # rectangle does not reach into the frame is not drawn at all
    seen(t) = t.axis === nothing ? t.box : overlap(t.box, frame_of(t))
    is_drawn = Bool[
        t.axis === nothing ||
            rectangles_meet(t.ink, t.angle, frame_of(t), 0.0; tol = 0.0) for t in texts
    ]
    # text on text
    for i in eachindex(texts), j in (i + 1):length(texts)
        a, b = texts[i], texts[j]
        (is_drawn[i] && is_drawn[j]) || continue
        # text of two axes is not compared, unless the two share a frame
        (a.axis !== nothing && b.axis !== nothing && !same_frame(a.axis, b.axis)) &&
            continue
        rectangles_meet(
            inflate(a.ink, clearance / 2),
            a.angle,
            inflate(b.ink, clearance / 2),
            b.angle,
        ) || continue
        place = overlap(inflate(a.box, clearance / 2), inflate(b.box, clearance / 2))
        # where the two meet has to be drawn: inside the frame of an annotation
        (
            has_area(overlap(place, inflate(seen(a), clearance / 2))) &&
            has_area(overlap(place, inflate(seen(b), clearance / 2)))
        ) || continue
        message = "\"$(abbreviated(a.string))\" overlaps \"$(abbreviated(b.string))\""
        push!(findings, LayoutFinding(:text, message, place))
    end
    # lines and markers under annotations and legends, markers cut by the frame
    for axis in fig.content
        axis isa Axis || continue
        axis.scene.visible[] || continue
        frame = viewport_corners(axis.scene)
        name_of_axis = axis_name(fig, axis)
        # what can lie on the data of this axis: its place on the canvas, the rectangle of
        # its ink with its turn, and its name
        covers = Cover[
            (seen(t), t.ink, t.angle, "annotation \"$(abbreviated(t.string))\"") for
            (t, shown) in zip(texts, is_drawn) if
            shown && t.axis !== nothing && same_frame(t.axis, axis) && has_area(seen(t))
        ]
        for (_, legend_box) in legends
            box = overlap(legend_box, frame)
            # a legend beside the axis that touches the frame by a hair is not on it
            (box[3] - box[1] > LAYOUT_TOLERANCE && box[4] - box[2] > LAYOUT_TOLERANCE) &&
                push!(covers, (box, box, 0.0, "legend"))
        end
        on_line = falses(length(covers))
        on_markers = zeros(Int, length(covers))
        cut = Ref(0)
        cutbox = Ref((Inf, Inf, -Inf, -Inf))
        each_plot(axis.scene) do primitive, scene
            primitive isa Union{Makie.Lines, Makie.LineSegments, Makie.Scatter} || return
            # positions in another space than that of the data are not projected
            Makie.to_value(primitive.space) === :data || return
            transparent(primitive) && return
            if primitive isa Union{Makie.Lines, Makie.LineSegments}
                all(on_line) && return
                widths = Makie.to_value(primitive.linewidth)
                # a width that is not finite belongs to a gap of the line
                thickest = maximum(Float64(w) for w in widths if isfinite(w); init = 0.0)
                # a line of width 0 is not drawn
                thickest > 0 || return
                points = canvas_positions(primitive, scene)
                reach = 0.5 * thickest + clearance
                step = primitive isa Makie.LineSegments ? 2 : 1
                # a line is drawn as far as its stroke reaches into the frame
                stroke_frame = inflate(frame, 0.5 * thickest)
                lines_on_covers!(on_line, points, step, stroke_frame, covers, reach)
            else
                # markers sized in the units of the data have no extent in canvas units
                Makie.to_value(primitive.markerspace) === :pixel || return
                points = canvas_positions(primitive, scene)
                reaches = marker_reaches(primitive)
                found, box = markers_on_covers!(
                    on_markers,
                    points,
                    reaches,
                    frame,
                    covers,
                    clearance,
                )
                cut[] += found
                cutbox[] = (
                    min(cutbox[][1], box[1]),
                    min(cutbox[][2], box[2]),
                    max(cutbox[][3], box[3]),
                    max(cutbox[][4], box[4]),
                )
            end
            return
        end
        if cut[] > 0
            markers = cut[] == 1 ? "marker" : "markers"
            verb = cut[] == 1 ? "is" : "are"
            message = "$(cut[]) $markers of $name_of_axis $verb cut by its frame"
            push!(findings, LayoutFinding(:marker, message, cutbox[]))
        end
        for (c, (place, _, _, name)) in enumerate(covers)
            if on_line[c]
                message = "$name lies on a line of $name_of_axis"
                push!(findings, LayoutFinding(:data, message, place))
            end
            if on_markers[c] > 0
                markers = on_markers[c] == 1 ? "marker" : "markers"
                message = "$name lies on $(on_markers[c]) $markers of $name_of_axis"
                push!(findings, LayoutFinding(:data, message, place))
            end
        end
    end
    return findings
end
