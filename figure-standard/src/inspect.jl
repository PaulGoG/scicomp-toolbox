# Inspection of a drawn figure: the ink of its strings, the lines and markers of its axes,
# and the findings of the layout check.

# Glyph collections and their boxes, the outputs of a plot and the projection of a scene
# are not public API of Makie; its version is bounded in [compat], and the tests of
# layout_findings pin the behaviour relied on.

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
    label) reaches beyond the canvas;
  - `:frame`: the ink of a string drawn inside an axis reaches beyond the frame of that
    axis, where it is cut;
  - `:marker`: markers of a scatter plot whose centres lie inside the frame are cut by it,
    one finding per scatter plot with the count;
  - `:text`: the ink boxes of two strings overlap, or come closer than the clearance asked;
    `box` is where they do;
  - `:data`: a string drawn inside an axis, or a legend whose centre lies inside the frame
    of an axis, lies on a line or on markers of that axis.
"""
struct LayoutFinding
    kind::Symbol
    message::String
    box::NTuple{4, Float64}
end

"""
    DrawnText

A string as drawn: `box`, the box of its ink `(x0, y0, x1, y1)` in canvas units; the
`string`; `axis`, the axis whose scene holds it, or `nothing` for text outside the axes;
and its `fontsize` in canvas units.
"""
struct DrawnText
    box::NTuple{4, Float64}
    string::String
    axis::Union{Axis, Nothing}
    fontsize::Float64
end

"""
    each_plot(f, scene::Scene)

Call `f(plot, scene)` for every plot of `scene` and of its child scenes, with the scene
that holds the plot, through [`each_plot_in`](@ref).
"""
function each_plot(f, scene::Scene)
    for plot in scene.plots
        each_plot_in(f, plot, scene)
    end
    for child in scene.children
        each_plot(f, child)
    end
    return nothing
end

"""
    each_plot_in(f, plot, scene)

Call `f(plot, scene)` for `plot` and for the plots it is built from, except those of a
`Text` plot.
"""
function each_plot_in(f, plot, scene)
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

"Whether the boxes `a` and `b` overlap by more than `tol` in both directions."
function overlaps(a, b; tol = LAYOUT_TOLERANCE)
    o = overlap(a, b)
    return o[3] - o[1] > tol && o[4] - o[2] > tol
end

"The box `a` widened by `d` on every side."
inflate(a, d) = (a[1] - d, a[2] - d, a[3] + d, a[4] + d)

"""
    share_frame(a::Axis, b::Axis) -> Bool

Whether what is drawn in `a` can lie on what is drawn in `b`: the same axis, or two whose
frames overlap, as those of an axis and its twin do.
"""
share_frame(a::Axis, b::Axis) =
    a === b || overlaps(viewport_corners(a.scene), viewport_corners(b.scene); tol = 0)

"""
    plot_strings(plot, n) -> Vector{String}

Strings of the text plot `plot`, one per box of [`ink_boxes`](@ref), `n` of them: the
text Makie resolved from its arguments. When their number is not `n`, `n` empty strings.
"""
function plot_strings(plot, n)
    strings = text_strings(plot)
    length(strings) == n || (strings = fill("", n))
    return strings
end

"Strings of the text plot `plot`, as Makie resolved them from its arguments."
function text_strings(plot)
    # tick labels keep their strings in input_text, not in text
    raw =
        haskey(plot.attributes.outputs, :input_text) ? Makie.to_value(plot.input_text) :
        Makie.to_value(plot.text)
    strings = raw isa AbstractVector ? collect(raw) : [raw]
    return String[plain_string(s) for s in strings]
end

"A string, rich text or LaTeX string as plain `String`."
plain_string(s::AbstractString) = String(s)
plain_string(s) = sprint(print, s)

"""
    per_glyph(values, i)

Entry `i` of an attribute of a glyph collection, which holds one value per glyph or one
for all of them, possibly wrapped in a container with the field `sv`.
"""
per_glyph(values::AbstractVector, i) = values[i]
per_glyph(values, i) = hasproperty(values, :sv) ? per_glyph(values.sv, i) : values

"Angle [rad] of a turn in the plane: a number, or a quaternion about the z-axis."
turn_angle(q) = q isa Number ? Float64(q) : 2 * atan(q[3], q[4])

"""
    ink_boxes(plot) -> Vector{NTuple{4, Float64}}

Boxes `(x0, y0, x1, y1)` of the ink of the strings of the text plot `plot`, one per
string, in the space the plot sizes its glyphs in: the union of the outlines of the
glyphs. A string without ink has a box of infinite corners, and a plot without a glyph
has no boxes.
"""
function ink_boxes(plot)
    collections = Makie.to_value(plot.glyphcollections)
    collections isa AbstractVector || (collections = [collections])
    # a text plot without a glyph makes glyph_boundingboxes throw: no boxes, and no request
    any(collection -> !isempty(collection.glyphs), collections) ||
        return NTuple{4, Float64}[]
    # Makie's own boxes are those of the line (descender to ascender, advance to advance)
    placed = Makie.glyph_boundingboxes(plot)
    relative = Makie.fast_glyph_boundingboxes(plot)
    offsets = Makie.to_value(plot.offset)
    boxes = NTuple{4, Float64}[]
    k = 0
    for (j, collection) in enumerate(collections)
        offset = offsets isa AbstractVector{<:Number} ? offsets : offsets[min(j, end)]
        x0 = y0 = Inf
        x1 = y1 = -Inf
        for i in eachindex(collection.glyphs)
            k += 1
            # the placed and the relative box carry the offset of the text alike: their
            # difference is the anchor of the string without it
            anchor = minimum(placed[k]) .- minimum(relative[k])
            anchor = (anchor[1] + offset[1], anchor[2] + offset[2])
            # the ink of a glyph, in units of the font size about the origin of the glyph
            ink = collection.extents[i].ink_bounding_box
            lo, hi = minimum(ink), maximum(ink)
            (hi[1] > lo[1] && hi[2] > lo[2]) || continue
            scale = per_glyph(collection.scales, i)
            angle = turn_angle(per_glyph(collection.rotations, i))
            origin = collection.origins[i]
            for cx in (lo[1], hi[1]), cy in (lo[2], hi[2])
                # origins carry the turn of the string; an outline turns about its origin
                u = cx * scale[1]
                v = cy * scale[2]
                x = anchor[1] + origin[1] + cos(angle) * u - sin(angle) * v
                y = anchor[2] + origin[2] + sin(angle) * u + cos(angle) * v
                x0, y0, x1, y1 = min(x0, x), min(y0, y), max(x1, x), max(y1, y)
            end
        end
        push!(boxes, (x0, y0, x1, y1))
    end
    return boxes
end

"""
    drawn_texts(fig::Figure) -> Vector{DrawnText}

Every visible string of `fig` with ink, as a [`DrawnText`](@ref) whose box is in canvas
units. In the scene of an axis only text sized in canvas units (`markerspace = :pixel`)
is taken.
"""
function drawn_texts(fig::Figure)
    axis_of_scene =
        Dict{Scene, Axis}(block.scene => block for block in fig.content if block isa Axis)
    texts = DrawnText[]
    each_plot(fig.scene) do plot, scene
        plot isa Makie.Text || return
        Makie.to_value(plot.visible) || return
        axis = get(axis_of_scene, scene, nothing)
        # in the scene of an axis only text sized in canvas units is measured
        axis !== nothing && Makie.to_value(plot.markerspace) != :pixel && return
        boxes = ink_boxes(plot)
        strings = plot_strings(plot, length(boxes))
        # a block scene has its origin at (0, 0); that of an axis is offset by its viewport
        origin = scene.viewport[].origin
        sizes = Makie.to_value(plot.fontsize)
        for (i, box) in enumerate(boxes)
            all(isfinite, box) || continue
            size_i = sizes isa AbstractVector ? sizes[min(i, end)] : sizes
            size_i = size_i isa Number ? Float64(size_i) : Float64(maximum(size_i))
            push!(texts, DrawnText(shifted(box, origin), strings[i], axis, size_i))
        end
    end
    return texts
end

"""
    annotation_sizes(fig::Figure) -> Vector{Float64}

Font sizes [canvas units] of the visible strings drawn inside the axes of `fig`, one per
string that is not blank: text plots in the scene of an `Axis` whose `markerspace` is
`:pixel`. Only the font size, the visibility and the strings of a plot are read, not its
glyph boxes, so the result holds before the limits of the axes are settled.
"""
function annotation_sizes(fig::Figure)
    sizes = Float64[]
    for block in fig.content
        block isa Axis || continue
        for plot in block.scene.plots
            each_plot_in(plot, block.scene) do primitive, _
                primitive isa Makie.Text || return
                Makie.to_value(primitive.visible) || return
                Makie.to_value(primitive.markerspace) == :pixel || return
                fontsizes = Makie.to_value(primitive.fontsize)
                for (i, s) in enumerate(text_strings(primitive))
                    all(isspace, s) && continue
                    size_i =
                        fontsizes isa AbstractVector ? fontsizes[min(i, end)] : fontsizes
                    size_i = size_i isa Number ? Float64(size_i) : Float64(maximum(size_i))
                    push!(sizes, size_i)
                end
                return
            end
        end
    end
    return sizes
end

"Whether the segment from `p` to `q` meets the box `box` (Liang–Barsky clipping)."
function segment_meets(p, q, box)
    t0, t1 = 0.0, 1.0
    d = (q[1] - p[1], q[2] - p[2])
    for (delta, lo, hi, start) in
        ((d[1], box[1], box[3], p[1]), (d[2], box[2], box[4], p[2]))
        if delta == 0
            (lo <= start <= hi) || return false
        else
            ta, tb = (lo - start) / delta, (hi - start) / delta
            ta > tb && ((ta, tb) = (tb, ta))
            t0 = max(t0, ta)
            t1 = min(t1, tb)
            t0 > t1 && return false
        end
    end
    return true
end

"Positions of the line or scatter plot `plot` of `scene`, in canvas units."
function canvas_positions(plot, scene)
    origin = scene.viewport[].origin
    transformed = Makie.to_value(plot.positions_transformed)
    return [
        begin
            pixel = Makie.project(scene, point)
            (Float64(pixel[1]) + origin[1], Float64(pixel[2]) + origin[2])
        end for point in transformed
    ]
end

"""
    marker_reach(plot, i) -> Float64

Half the extent [canvas units] of marker `i` of the scatter plot `plot`, half its stroke
included: a `BezierPath` marker by its outline, any other by its full size.
"""
function marker_reach(plot, i)
    markersize = Makie.to_value(plot.markersize)
    markersize =
        markersize isa AbstractVector && !(markersize isa Makie.VecTypes) ?
        markersize[min(i, end)] : markersize
    extent = markersize isa Number ? Float64(markersize) : Float64(maximum(markersize))
    marker = Makie.to_value(plot.marker)
    marker = marker isa AbstractVector ? marker[min(i, end)] : marker
    fraction =
        marker isa Makie.BezierPath ? Float64(maximum(Makie.widths(Makie.bbox(marker)))) :
        1.0
    return 0.5 * fraction * extent + 0.5 * Float64(Makie.to_value(plot.strokewidth))
end

"`s`, shortened with an ellipsis when longer than `MESSAGE_STRING_LENGTH` characters."
function abbreviated(s)
    length(s) > MESSAGE_STRING_LENGTH || return s
    return first(s, MESSAGE_STRING_LENGTH - 3) * "…"
end

"Name of `axis` in messages: its place among the `Axis` blocks of `fig`, from 1."
function axis_name(fig::Figure, axis::Axis)
    axis_blocks = [block for block in fig.content if block isa Axis]
    return "axis " * string(findfirst(block -> block === axis, axis_blocks))
end

"""
    layout_findings(fig::Figure; clearance::Real = 0) -> Vector{LayoutFinding}

The defects of the layout of `fig` as drawn, one [`LayoutFinding`](@ref) each: strings
beyond the canvas (`:canvas`), annotations cut by the frame of their axis (`:frame`),
markers cut by the frame (`:marker`), strings on strings (`:text`), and annotations or a
legend over the data of an axis (`:data`). An empty vector is a layout without them. The
limits of the axes are settled first, as an export does.

Strings are measured by the box of their ink, exact to about a canvas unit for upright
strings and strings turned by a quarter, and larger than the ink for oblique ones. Data
are the `Lines` and `LineSegments` of positive width, widened by half their width, and the
markers of `Scatter` plots, widened by half their extent and half their stroke: a
`BezierPath` marker by its outline, any other by its full size. Filled areas, heat maps,
images, the grid, and text and markers sized in data units are not looked at. Two strings inside two
axes apart are not compared, since each axis cuts its own; an axis and its twin over the
same frame are judged together. Of an annotation that leaves its frame only the part
inside it is compared with other strings and with the data. Lines and markers placed in another space than that of the
data are not looked at. `clearance` is the
distance [canvas units] asked between two ink boxes and between ink and a line or a
marker; at 0 only an overlap counts.

The function reads parts of Makie that are not public API (glyph collections, glyph
boxes, the projection of a scene); the version of Makie is bounded in `[compat]`, and the
tests pin the behaviour relied on.

Throws `ArgumentError` when `clearance` is negative or not finite.

# Example
```julia
for finding in layout_findings(fig; clearance = 4)
    println(finding.kind, ": ", finding.message)
end
```
"""
function layout_findings(fig::Figure; clearance::Real = 0)
    (isfinite(clearance) && clearance >= 0) ||
        throw(ArgumentError("clearance must be non-negative and finite, got $clearance"))
    Makie.update_state_before_display!(fig)
    findings = LayoutFinding[]
    width, height = size(fig.scene)
    texts = drawn_texts(fig)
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
            f = viewport_corners(t.axis.scene)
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
    # what is drawn of a string: the frame of its axis cuts an annotation
    seen(t) = t.axis === nothing ? t.box : overlap(t.box, viewport_corners(t.axis.scene))
    drawn(box) = box[3] > box[1] && box[4] > box[2]
    # text on text
    for i in eachindex(texts), j in (i + 1):length(texts)
        a, b = texts[i], texts[j]
        # text in two axes apart is cut apart by their frames
        (a.axis !== nothing && b.axis !== nothing && !share_frame(a.axis, b.axis)) &&
            continue
        box_a, box_b = seen(a), seen(b)
        (drawn(box_a) && drawn(box_b)) || continue
        near_a, near_b = inflate(box_a, clearance / 2), inflate(box_b, clearance / 2)
        overlaps(near_a, near_b) || continue
        message = "\"$(abbreviated(a.string))\" overlaps \"$(abbreviated(b.string))\""
        push!(findings, LayoutFinding(:text, message, overlap(near_a, near_b)))
    end
    # lines and markers under annotations and legends, markers cut by the frame
    legends = [block for block in fig.content if block isa Legend]
    for axis in fig.content
        axis isa Axis || continue
        frame = viewport_corners(axis.scene)
        name_of_axis = axis_name(fig, axis)
        covers = Tuple{NTuple{4, Float64}, String}[
            (seen(t), "annotation \"$(abbreviated(t.string))\"") for t in texts if
            t.axis !== nothing && share_frame(t.axis, axis) && drawn(seen(t))
        ]
        for legend in legends
            box = corners(legend.layoutobservables.computedbbox[])
            centre = ((box[1] + box[3]) / 2, (box[2] + box[4]) / 2)
            frame[1] <= centre[1] <= frame[3] &&
                frame[2] <= centre[2] <= frame[4] &&
                push!(covers, (box, "legend"))
        end
        for plot in axis.scene.plots
            each_plot_in(plot, axis.scene) do primitive, scene
                Makie.to_value(primitive.visible) || return
                # positions in another space than that of the data are not projected
                primitive isa Union{Makie.Lines, Makie.LineSegments, Makie.Scatter} ||
                    return
                Makie.to_value(primitive.space) === :data || return
                if primitive isa Union{Makie.Lines, Makie.LineSegments}
                    isempty(covers) && return
                    # a line of width 0 is not drawn
                    maximum(Makie.to_value(primitive.linewidth); init = 0.0) > 0 || return
                    points = canvas_positions(primitive, scene)
                    widths = Makie.to_value(primitive.linewidth)
                    reach = 0.5 * Float64(maximum(widths; init = 0.0)) + clearance
                    step = primitive isa Makie.LineSegments ? 2 : 1
                    for (box, name) in covers
                        target = inflate(box, reach)
                        hit = false
                        for k in 1:step:(length(points) - 1)
                            p, q = points[k], points[k + 1]
                            (all(isfinite, p) && all(isfinite, q)) || continue
                            if segment_meets(p, q, target)
                                hit = true
                                break
                            end
                        end
                        hit || continue
                        message = "$name lies on a line of $name_of_axis"
                        push!(findings, LayoutFinding(:data, message, box))
                    end
                elseif primitive isa Makie.Scatter
                    # markers sized in the units of the data have no extent in canvas units
                    Makie.to_value(primitive.markerspace) === :pixel || return
                    points = canvas_positions(primitive, scene)
                    cut = 0
                    cutbox = (Inf, Inf, -Inf, -Inf)
                    hits = zeros(Int, length(covers))
                    for (k, p) in enumerate(points)
                        all(isfinite, p) || continue
                        reach = marker_reach(primitive, k)
                        inside =
                            frame[1] <= p[1] <= frame[3] && frame[2] <= p[2] <= frame[4]
                        inside || continue
                        distance = min(
                            p[1] - frame[1],
                            frame[3] - p[1],
                            p[2] - frame[2],
                            frame[4] - p[2],
                        )
                        if distance < reach - LAYOUT_TOLERANCE
                            cut += 1
                            cutbox = (
                                min(cutbox[1], p[1] - reach),
                                min(cutbox[2], p[2] - reach),
                                max(cutbox[3], p[1] + reach),
                                max(cutbox[4], p[2] + reach),
                            )
                        end
                        marker = (p[1] - reach, p[2] - reach, p[1] + reach, p[2] + reach)
                        for (c, (box, _)) in enumerate(covers)
                            overlaps(inflate(box, clearance), marker) && (hits[c] += 1)
                        end
                    end
                    if cut > 0
                        markers = cut == 1 ? "marker" : "markers"
                        verb = cut == 1 ? "is" : "are"
                        message = "$cut $markers of $name_of_axis $verb cut by its frame"
                        push!(findings, LayoutFinding(:marker, message, cutbox))
                    end
                    for (c, (box, name)) in enumerate(covers)
                        hits[c] > 0 || continue
                        markers = hits[c] == 1 ? "marker" : "markers"
                        message = "$name lies on $(hits[c]) $markers of $name_of_axis"
                        push!(findings, LayoutFinding(:data, message, box))
                    end
                end
                return
            end
        end
    end
    # several lines under one annotation are one finding
    return unique(finding -> (finding.kind, finding.message), findings)
end
