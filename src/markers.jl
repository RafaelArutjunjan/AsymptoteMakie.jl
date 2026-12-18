# Scatter markers. Their outlines become flat smooth surfaces that face the viewer, round markers are dots.

# ---------------------------------------------------------------- shapes

function marker_outline(path::BezierPath)
    outline, current = Outline(), Segment[]
    start = p = Point2d(0)
    function finish()
        isempty(current) && return
        # also closes open paths
        p ≈ start || push!(current, line_segment(p, start))
        push!(outline, current)
        current = Segment[]
        return
    end
    line_to(q) = (p ≈ q || push!(current, line_segment(p, q)); p = q)
    curve_to(c) = (push!(current, (p, (Point2d(c.c1), Point2d(c.c2)), Point2d(c.p))); p = Point2d(c.p))
    for c in path.commands
        if c isa Makie.MoveTo
            finish()
            start = p = Point2d(c.p)
        elseif c isa Makie.LineTo
            line_to(Point2d(c.p))
        elseif c isa Makie.CurveTo
            curve_to(c)
        elseif c isa Makie.EllipticalArc
            arc = Makie.elliptical_arc_to_beziers(c).commands
            isempty(current) ? (start = p = Point2d(arc[1].p)) : line_to(Point2d(arc[1].p))
            foreach(curve_to, arc[2:end])
        else
            finish()
            p = start
        end
    end
    finish()
    return outline
end

# MoveTo works around https://github.com/MakieOrg/Makie.jl/issues/5372 for compatibility with Makie < v0.24.17.
const UNIT_CIRCLE = BezierPath([Makie.MoveTo(0.5, 0), Makie.EllipticalArc(Point2d(0), 0.5, 0.5, 0, 0, 2pi), Makie.ClosePath()])
const UNIT_SQUARE = BezierPath([Makie.MoveTo(-0.5, -0.5), Makie.LineTo(0.5, -0.5), Makie.LineTo(0.5, 0.5), Makie.LineTo(-0.5, 0.5), Makie.ClosePath()])

marker_outline(::Union{Type{<:Circle}, Circle}) = marker_outline(UNIT_CIRCLE)
marker_outline(::Union{Type{<:Rect}, Rect, Makie.FastPixel}) = marker_outline(UNIT_SQUARE)
marker_outline(_) = nothing

# Letters are centered, unlike in text
function marker_outline(char::Char, font, ctx::Context)
    font = CairoMakie.best_font(char, font)
    glyph = Makie.FreeTypeAbstraction.glyph_index(font, char)
    outline = get!(() -> glyph_outline(font, glyph), ctx.outlines, (objectid(font), UInt64(glyph)))
    box = Makie.FreeTypeAbstraction.inkboundingbox(Makie.FreeTypeAbstraction.get_extent(font, char))
    center = Vec2d(minimum(box)) + Vec2d(widths(box)) / 2
    return transform_outline(p -> p - center, outline)
end

transform_outline(f, outline::Outline) =
    [Segment[(f(p), isnothing(c) ? nothing : f.(c), f(q)) for (p, c, q) in contour] for contour in outline]

# The diameter of round markers without other features, or `nothing`
round_diameter(marker) = marker isa Type{<:Circle} || marker isa Circle ? 1.0 :
    marker === Makie.to_spritemarker(:circle) ? widths(Makie.bbox(marker))[1] : nothing

# The contour of a signed distance field with positive values inside, oriented like an image marker
function marker_outline(field::AbstractMatrix{<:Real})
    n, m = size(field)
    # continued up to the edges of the marker, where the shape ends
    padded = fill(-1.0, n + 4, m + 4)
    for i in 2:(n + 3), j in 2:(m + 3)
        v = field[clamp(i - 2, 1, n), clamp(j - 2, 1, m)]
        padded[i, j] = isfinite(v) ? v : -1.0
    end
    place(i, j) = Point2d(clamp(j - 2.5, 0, m) / m - 0.5, 0.5 - clamp(i - 2.5, 0, n) / n)
    inside(I) = padded[I...] > 0
    crossing((I, J)) = mix(place(I...), place(J...), padded[I...] / (padded[I...] - padded[J...]))
    # crossed edges, from the inner to the outer grid point, and the one that follows along the contour
    following = Dict{NTuple{2, NTuple{2, Int}}, NTuple{2, NTuple{2, Int}}}()
    for i in 1:(n + 3), j in 1:(m + 3)
        corners = ((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1))
        leaving = [k for k in 1:4 if inside(corners[k]) && !inside(corners[mod1(k + 1, 4)])]
        for k in leaving
            # separate corners stay separate
            l = k
            while inside(corners[mod1(l - 1, 4)])
                l -= 1
            end
            l = mod1(l, 4)
            following[(corners[k], corners[mod1(k + 1, 4)])] = (corners[l], corners[mod1(l - 1, 4)])
        end
    end
    outline = Outline()
    while !isempty(following)
        edge = first(keys(following))
        points = Point2d[]
        while haskey(following, edge)
            p = crossing(edge)
            isempty(points) || norm(p - points[end]) > 1.0e-6 ? push!(points, p) : nothing
            edge = pop!(following, edge)
        end
        length(points) > 1 && norm(points[1] - points[end]) <= 1.0e-6 && pop!(points)
        length(points) > 2 && push!(outline, [line_segment(points[k], points[mod1(k + 1, length(points))]) for k in eachindex(points)])
    end
    return outline
end

# ---------------------------------------------------------------- strokes

left_normal(d) = Vec2d(-d[2], d[1]) / norm(d)

function end_directions((p, c, q)::Segment)
    isnothing(c) && return q - p, q - p
    first_nonzero(ds...) = ds[something(findfirst(d -> norm(d) > 1.0e-9, ds), length(ds))]
    return first_nonzero(c[1] - p, c[2] - p, q - p), first_nonzero(q - c[2], q - c[1], q - p)
end

function halves((p, c, q)::Segment)
    isnothing(c) && return ((p, c, q),)
    a, m, d = mix(p, c[1], 0.5), mix(c[1], c[2], 0.5), mix(c[2], q, 0.5)
    b, e = mix(a, m, 0.5), mix(m, d, 0.5)
    middle = mix(b, e, 0.5)
    return ((p, (a, b), middle), (middle, (e, d), q))
end

# The curve at a constant distance to the left
function offset_segment(segment::Segment, distance)
    (p, c, q), (d0, d1) = segment, end_directions(segment)
    a, b = p + distance * left_normal(d0), q + distance * left_normal(d1)
    isnothing(c) && return line_segment(a, b)
    ratio = norm(q - p) > 0 ? norm(b - a) / norm(q - p) : 1.0
    return (a, (a + ratio * (c[1] - p), b + ratio * (c[2] - q)), b)
end

reverse_segment((p, c, q)::Segment) = (q, isnothing(c) ? nothing : reverse(c), p)

# The area of a line along the outline: a strip for each segment, and a triangle or miter at corners
function stroke_outline(outline::Outline, width; closed = true)
    parts, w = Outline(), width / 2
    for contour in outline
        segments = [half for s in contour if norm(s[3] - s[1]) > 1.0e-9 || !isnothing(s[2]) for half in halves(s)]
        for (i, s) in enumerate(segments)
            left, right = offset_segment(s, w), reverse_segment(offset_segment(s, -w))
            push!(parts, Segment[left, line_segment(left[3], right[1]), right, line_segment(right[3], left[1])])
            closed || i < length(segments) || continue
            v, next = s[3], segments[mod1(i + 1, length(segments))]
            a, b = left_normal(end_directions(s)[2]), left_normal(end_directions(next)[1])
            dot(a, b) > 0.9999 && continue
            # the outer side of the corner
            side = a[1] * b[2] - a[2] * b[1] > 0 ? -w : w
            corners = [v, v + side * a]
            # like in Cairo, sharp tips are up to 10 times longer than the line is wide
            (1 + dot(a, b)) / 2 > 1 / 10^2 && push!(corners, v + side * (a + b) / (1 + dot(a, b)))
            push!(corners, v + side * b)
            push!(parts, Segment[line_segment(corners[k], corners[mod1(k + 1, length(corners))]) for k in eachindex(corners)])
        end
    end
    return parts
end

# The glow of a marker fades from its edge outwards. It is drawn as this number of rings.
const GLOW_RINGS = 8

signed_area(contour) = sum((p[1] * q[2] - p[2] * q[1]) / 2 for (p, _, q) in contour)

# The area between two distances outside of an outline, with round corners
function ring_outline(outline::Outline, inner, outer)
    parts = Outline()
    # in fonts and Makie's markers, holes have the opposite orientation
    side = -sign(signed_area(argmax(c -> abs(signed_area(c)), outline)))
    for contour in outline
        segments = [half for s in contour if norm(s[3] - s[1]) > 1.0e-9 || !isnothing(s[2]) for half in halves(s)]
        for (i, s) in enumerate(segments)
            a, b = offset_segment(s, side * inner), reverse_segment(offset_segment(s, side * outer))
            push!(parts, Segment[a, line_segment(a[3], b[1]), b, line_segment(b[3], a[1])])
            v, next = s[3], segments[mod1(i + 1, length(segments))]
            n1, n2 = side * left_normal(end_directions(s)[2]), side * left_normal(end_directions(next)[1])
            angle = atan(n1[1] * n2[2] - n1[2] * n2[1], dot(n1, n2))
            # only at corners that point outwards
            abs(angle) > 0.01 && angle * side < 0 || continue
            steps = ceil(Int, abs(angle) / 0.3)
            arc = [Vec2d(cos(t) * n1[1] - sin(t) * n1[2], sin(t) * n1[1] + cos(t) * n1[2]) for t in range(0, angle, steps + 1)]
            corners = [[v + outer * n for n in arc]; inner > 0 ? [v + inner * n for n in reverse(arc)] : [v]]
            push!(parts, Segment[line_segment(corners[k], corners[mod1(k + 1, length(corners))]) for k in eachindex(corners)])
        end
    end
    return parts
end

# ---------------------------------------------------------------- scatter

# The size of a marker with size 1 in pixels, for all marker spaces except `:data`
function pixels_per_unit(ctx::Context, space)
    w, h = widths(ctx.info.view.viewport)
    return space === :relative ? Vec3d(w, h, 1) : space === :clip ? Vec3d(w / 2, h / 2, 1) : Vec3d(1)
end

path_code(groups) = "new path[][]{" * join(("{" * join((contour_code(identity, c) for c in g), ',') * "}" for g in groups), ",\n") * "}"

# The colored parts of an image marker, with the first index from top to bottom
function image_parts(ctx::Context, image)
    colors = RGBAf.(image)
    step = ceil(Int, maximum(size(colors)) / 32)
    if step > 1
        n, m = cld.(size(colors), step)
        warn_once(ctx, :imagemarker, "AsymptoteMakie has reduced an image marker from $(join(size(colors), '×')) to $n×$m pixels.")
        block(k, i) = ((i - 1) * step + 1):min(i * step, size(colors, k))
        colors = [average_color(view(colors, block(1, i), block(2, j))) for i in 1:n, j in 1:m]
    end
    n, m = size(colors)
    palette, index, _ = make_palette(vec(colors), 256)
    index = reshape(index, n, m)
    square(i, j) = transform_outline(p -> Point2d((p[1] + j - 0.5) / m - 0.5, 0.5 - (p[2] + i - 0.5) / n), marker_outline(UNIT_SQUARE))
    return [(color, [square(Tuple(I)...) for I in findall(==(k), index)]) for (k, color) in enumerate(palette) if alpha(color) > 0]
end

function draw_atomic(ctx::Context, plot::Scatter)
    space = plot.markerspace[]
    pixels = pixels_per_unit(ctx, space)
    attributes = plot.attributes
    colors, sizes, offsets, rotations = plot_colors(plot), plot.markersize[], plot.marker_offset[], attributes[:converted_rotation][]
    markers, strokecolors, strokewidths = plot.marker[], plot.strokecolor[], plot.strokewidth[]
    planes, transform_marker = clip_planes(ctx, plot), plot.transform_marker[]
    model = transform_marker ? Mat3d(world_matrix(plot)[Vec(1, 2, 3), Vec(1, 2, 3)]) : Mat3d(I)
    faces_viewer = space !== :data || attributes[:billboard][]
    # paths are written in pixels
    unit = space === :data ? ctx.unit * view_frame(ctx.info)[4] : ctx.pixel
    names, outlines = Dict{Any, String}(), Dict{Any, Outline}()
    # Asymptote code for a shape, which is only written once
    function shape(key, groups)
        return get!(names, key) do
            name = "m$(length(names) + 1)"
            print(ctx.io, "path[][] g", name, "=", path_code(groups()), ";\nsurface ", name, "=flatsurface(g", name, ");\n")
            return name
        end
    end
    print(ctx.io, "{\n")
    for (i, p) in enumerate(world_points(plot))
        isfinite_point(p) && is_inside(planes, p) || continue
        marker = markers isa AbstractVector ? markers[i] : markers
        size, offset, rotation = Vec2d(at(sizes, i)), to_ndim(Vec3d, at(offsets, i), 0), at(rotations, i)
        all(isfinite, size) && all(!iszero, size) || continue
        strokewidth, strokecolor = Float64(at(strokewidths, i)), RGBAf(to_color(at(strokecolors, i)))
        has_stroke = strokewidth > 0 && alpha(strokecolor) > 0
        glowwidth, glowcolor = Float64(at(plot.glowwidth[], i)), RGBAf(to_color(at(plot.glowcolor[], i)))
        has_glow = glowwidth > 0 && alpha(glowcolor) > 0
        color = colors isa AbstractMatrix ? RGBAf(0, 0, 0, 1) : getcolor(colors, i)

        diameter = round_diameter(marker)
        if !isnothing(diameter) && !has_stroke && !has_glow && size[1] == size[2] && iszero(offset) && space === :pixel && !transform_marker
            alpha(color) > 0 && print(ctx.io, "dot(", asy(p), ",", paint_line(ctx, color, diameter * size[1] * ctx.pixel), ",", unlit(ctx), ");\n")
            continue
        end

        # directions of the marker, in pixels or data units
        x, y = (pixels .* (rotation * (model * v)) for v in (Vec3d(size[1], 0, 0), Vec3d(0, size[2], 0)))
        origin = pixels .* (model * offset)
        place(q) = Point2d(q[1] * x[1] + q[2] * y[1], q[1] * x[2] + q[2] * y[2]) * unit
        growth = space === :data ? 1.0 : depth_growth(ctx, p)
        function draw(name, matrix, color, lift)
            if faces_viewer
                A = "(" * join(asy.(growth .* (origin[1] * unit, origin[2] * unit, matrix...)), ",") * ")"
                print(ctx.io, "marker(", asy(p), ",", name, ",g", name, ",", A, ",", paint(ctx, color), ",", asy(lift), space === :data ? ",false" : "", ");\n")
            else
                # fixed in space, and visible from both sides
                a, b = matrix[1] * normalize(x) / unit, matrix[4] * normalize(y) / unit
                n = normalize(cross(x, y)) / unit
                for side in (iszero(lift) ? (0,) : (lift, -lift))
                    M = Mat4d(a..., 0, b..., 0, n..., 0, (p + origin + side * n)..., 1)
                    print(ctx.io, "draw(", asy(M), "*", name, ",", paint(ctx, color), ",light=", unlit(ctx), ");\n")
                end
            end
            return
        end
        # from the outline with size 1 to pixels
        linear = faces_viewer ? (x[1], y[1], x[2], y[2]) .* unit : (norm(x) * unit, 0.0, 0.0, norm(y) * unit)
        if marker isa AbstractMatrix{<:Colorant}
            parts = get!(() -> image_parts(ctx, marker), ctx.images, objectid(marker))
            for (k, (c, squares)) in enumerate(parts)
                draw(shape((objectid(marker), k), () -> squares), linear, c, 0.0)
            end
            continue
        end
        font = plot.font[]
        key = marker isa AbstractMatrix ? objectid(marker) : marker
        outline = get!(outlines, key) do
            marker isa Char ? marker_outline(marker, font, ctx) : marker_outline(marker)
        end
        isempty(outline) && continue
        alpha(color) > 0 && draw(shape(key, () -> [outline]), linear, color, 0.0)
        has_stroke || has_glow || continue
        placed = faces_viewer ? transform_outline(place, outline) :
            transform_outline(q -> Point2d(q[1] * linear[1], q[2] * linear[4]), outline)
        if has_glow
            edges = range(has_stroke ? strokewidth / 2 : 0.0; step = glowwidth / GLOW_RINGS, length = GLOW_RINGS + 1) .* ctx.pixel
            for k in 1:GLOW_RINGS
                name = shape((key, linear, strokewidth, glowwidth, k), () -> [[c] for c in ring_outline(placed, edges[k], edges[k + 1])])
                draw(name, (1.0, 0.0, 0.0, 1.0), RGBAf(RGBf(glowcolor), alpha(glowcolor) * (1 - (k - 0.5) / GLOW_RINGS)), 0.0)
            end
        end
        if has_stroke
            name = shape((key, linear, strokewidth), () -> [[c] for c in stroke_outline(placed, strokewidth * ctx.pixel)])
            draw(name, (1.0, 0.0, 0.0, 1.0), strokecolor, 0.3 * ctx.pixel)
        end
    end
    print(ctx.io, "}\n")
    return
end
