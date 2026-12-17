# Clip planes cut the geometry itself. Smooth surfaces and lines are cut into pieces that are smooth as well.

# Keeps the points with dot(normal, p) >= distance
struct ClipPlane
    normal::Vec3d
    distance::Float64
end

above(plane::ClipPlane, p) = dot(plane.normal, Vec3d(p)) - plane.distance

# An `Axis3` has planes at its limits by default. Like in Makie, they are in world space.
function clip_planes(ctx::Context, plot)
    plot.space[] === :data || return ClipPlane[]
    # points that lie on a plane are kept
    slack = 0.001 / view_frame(ctx.info)[4]
    return [ClipPlane(Vec3d(p.normal), p.distance - slack) for p in plot.clip_planes[] if !iszero(p.normal)]
end

is_inside(planes, p) = all(plane -> above(plane, p) >= 0, planes)

# How planes divide the convex hull of some points: `:inside`, `:outside`, or `:cut` if that is not clear
function side(planes, points)
    any(plane -> all(p -> above(plane, p) < 0, points), planes) && return :outside
    return all(p -> is_inside(planes, p), points) ? :inside : :cut
end

mix(a, b, t) = a + t * (b - a)
mix(::Nothing, ::Nothing, t) = nothing
mix(a::Colorant, b::Colorant, t) = RGBAf((mix(f(a), f(b), t) for f in (red, green, blue, alpha))...)

# ---------------------------------------------------------------- polygons

# Each vertex is a tuple with a position and other values, which are interpolated
function clip_polygon(vertices, planes)
    for plane in planes
        kept = empty(vertices)
        for (i, a) in enumerate(vertices)
            b = vertices[mod1(i + 1, length(vertices))]
            da, db = above(plane, a[1]), above(plane, b[1])
            da >= 0 && push!(kept, a)
            (da >= 0) == (db >= 0) || push!(kept, map((x, y) -> mix(x, y, da / (da - db)), a, b))
        end
        vertices = kept
        length(vertices) < 3 && return empty(vertices)
    end
    return vertices
end

function clip_triangles(points, faces, normals, colors, planes)
    inside = [is_inside(planes, p) for p in points]
    all(f -> all(i -> inside[i], f), faces) && return points, faces, normals, colors
    points, kept = copy(points), GLTriangleFace[]
    normals = isnothing(normals) ? nothing : copy(normals)
    colors = colors isa Colorant ? colors : RGBAf.(colors)
    for f in faces
        if all(i -> inside[i], f)
            push!(kept, f)
            continue
        end
        polygon = clip_polygon([(points[i], isnothing(normals) ? nothing : normals[i], colors isa Colorant ? nothing : colors[i]) for i in f], planes)
        n = length(points)
        for (p, normal, color) in polygon
            push!(points, p)
            isnothing(normal) || push!(normals, normal)
            isnothing(color) || push!(colors, color)
        end
        append!(kept, (GLTriangleFace(n + 1, n + i, n + i + 1) for i in 2:(length(polygon) - 1)))
    end
    return points, kept, normals, colors
end

# ---------------------------------------------------------------- lines

# The part from t0 to t1 (from 0 to 1) of a straight line that is kept, or `nothing`
function clip_segment(p, q, planes)
    t0, t1 = 0.0, 1.0
    for plane in planes
        a, b = above(plane, p), above(plane, q)
        a < 0 && b < 0 && return nothing
        a < 0 && (t0 = max(t0, a / (a - b)))
        b < 0 && (t1 = min(t1, a / (a - b)))
    end
    return t0 < t1 ? (t0, t1) : nothing
end

bezier(a, b, c, d, t) = (u = 1 - t; u^3 * a + 3u^2 * t * b + 3u * t^2 * c + t^3 * d)
bezier_velocity(a, b, c, d, t) = (u = 1 - t; 3u^2 * (b - a) + 6u * t * (c - b) + 3t^2 * (d - c))

# A sign change of `f` between a and b
function bisect(f, a, b)
    sign_a = f(a) >= 0
    for _ in 1:50
        m = (a + b) / 2
        (f(m) >= 0) == sign_a ? (a = m) : (b = m)
    end
    return (a + b) / 2
end

# Where a cubic with these Bernstein coefficients changes its sign between 0 and 1
function sign_changes(a, b, c, d)
    roots = Float64[]
    all(>=(0), (a, b, c, d)) && return roots
    all(<(0), (a, b, c, d)) && return roots
    # extrema split it into monotonic parts
    p, q, r = b - a, c - b, d - c
    A, B, D = p - 2q + r, q - p, (q - p)^2 - (p - 2q + r) * p
    extrema_ = if abs(A) <= 1.0e-12 * (abs(p) + abs(q) + abs(r))
        B == 0 ? () : (-p / 2B,)
    else
        D < 0 ? () : ((-B - sqrt(D)) / A, (-B + sqrt(D)) / A)
    end
    ts = sort!([0.0; filter(t -> 0 < t < 1, collect(Float64, extrema_)); 1.0])
    f(t) = bezier(a, b, c, d, t)
    for (t0, t1) in zip(ts, ts[2:end])
        (f(t0) >= 0) == (f(t1) >= 0) || push!(roots, bisect(f, t0, t1))
    end
    return roots
end

# A point of a line with its tangent, its distance along the line, color and width
const LineNode = @NamedTuple{p::Point3d, t::Union{Nothing, Vec3d}, s::Float64, color::RGBAf, width::Float64}

# Cuts a smooth line into the pieces on one side of the plane
function clip_line(line::Vector{LineNode}, plane::ClipPlane)
    all(n -> above(plane, n.p) >= 0, line) && all(n -> isnothing(n.t), line) && return [line]
    pieces, current = Vector{LineNode}[], LineNode[]
    finish() = (length(current) > 1 && push!(pieces, current); current = LineNode[])
    for (i, a) in enumerate(line)
        above(plane, a.p) >= 0 && push!(current, a)
        i == length(line) && break
        b = line[i + 1]
        h = b.s - a.s
        c = line_controls(a.p, b.p, a.t, b.t, h)
        points = isnothing(c) ? (a.p, mix(a.p, b.p, 1 / 3), mix(a.p, b.p, 2 / 3), b.p) : (a.p, Point3d(c[1]), Point3d(c[2]), b.p)
        for t in sign_changes((above(plane, p) for p in points)...)
            tangent = isnothing(c) ? nothing : Vec3d(bezier_velocity(Vec3d.(points)..., t)) / h
            node = (p = Point3d(bezier(Vec3d.(points)..., t)), t = tangent, s = a.s + t * h, color = mix(a.color, b.color, t), width = a.width)
            entering = isempty(current)
            push!(current, node)
            entering || finish()
        end
        above(plane, b.p) >= 0 || finish()
    end
    finish()
    return pieces
end

clip_line(line::Vector{LineNode}, planes::Vector{ClipPlane}) =
    foldl((lines, plane) -> reduce(vcat, (clip_line(l, plane) for l in lines); init = Vector{LineNode}[]), planes; init = [line])

# ---------------------------------------------------------------- Bezier patches

const Patch = Matrix{Point3d}
const PatchColors = Union{Nothing, NTuple{4, RGBAf}}

# The control values of the cubic through four values at 0, 1/3, 2/3 and 1
cubic_controls(a, b, c, d) = (a, (-5a + 18b - 9c + 2d) / 6, (2a - 9b + 18c - 5d) / 6, d)

patch_point(C::AbstractMatrix{Float64}, u, v) = bezier((bezier(C[1, b], C[2, b], C[3, b], C[4, b], u) for b in 1:4)..., v)
patch_point(C::Patch, u, v) = Point3d(bezier((bezier((Vec3d(C[a, b]) for a in 1:4)..., u) for b in 1:4)..., v))

# The bicubic patch with the point `f(x, y)` at x and y = 0, 1/3, 2/3 and 1
function fit_patch(f)
    C = [Vec3d(f(i / 3, j / 3)) for i in 0:3, j in 0:3]
    for j in 1:4
        C[:, j] .= cubic_controls(C[1, j], C[2, j], C[3, j], C[4, j])
    end
    for i in 1:4
        C[i, :] .= cubic_controls(C[i, 1], C[i, 2], C[i, 3], C[i, 4])
    end
    return Point3d.(C)
end

# The part of a patch for `map(x, y) = (u, v)`
function part_of_patch(C::Patch, colors::PatchColors, map)
    part = fit_patch((x, y) -> patch_point(C, map(x, y)...))
    isnothing(colors) && return part, nothing
    color(x, y) = ((u, v) = map(x, y); mix(mix(colors[1], colors[2], u), mix(colors[4], colors[3], u), v))
    return part, (color(0, 0), color(1, 0), color(1, 1), color(0, 1))
end

# How steep `F` is along a direction at its flattest point, from 0 to 1. This is 0 unless it only increases or only
# decreases. Flat patches are divided, but not endlessly.
function steepness(F, dims, depth)
    d = diff(F; dims)
    all(>=(0), d) || all(<=(0), d) || return 0.0
    low, high = extrema(abs, d)
    high == 0 && return 0.0
    other = maximum(abs, diff(F; dims = 3 - dims))
    return low >= 0.1 * max(high, other) || depth >= 4 ? max(low / max(high, other), eps()) : 0.0
end

# Adds the pieces of a patch on one side of the plane to `pieces`. `tolerance` is the largest error of the cut.
function clip_patch!(pieces, C::Patch, colors::PatchColors, plane::ClipPlane, tolerance)
    F = [above(plane, p) for p in C]
    # u and v from (0, 0) to (1, 1) relative to a part of the patch
    function divide(F, u0, v0, size, depth)
        whole(x, y) = (u0 + size * x, v0 + size * y)
        all(>=(0), F) && return push!(pieces, part_of_patch(C, colors, whole))
        all(<(0), F) && return
        # How well the cut can be described by y as a function of x, and the other way around.
        # Where the cut is parallel to y, its slope would be infinite.
        along_y, along_x = steepness(F, 2, depth), steepness(F, 1, depth)
        if along_y > 0 && along_y >= along_x && cut_strips(F, whole)
            return
        elseif along_x > 0 && cut_strips(permutedims(F), (x, y) -> whole(y, x); swapped = true)
            return
        elseif depth == 7
            patch_point(F, 0.5, 0.5) >= 0 && push!(pieces, part_of_patch(C, colors, whole))
            return
        end
        for i in 0:1, j in 0:1
            part = [patch_point(F, (i + a / 3) / 2, (j + b / 3) / 2) for a in 0:3, b in 0:3]
            part = mapslices(x -> collect(cubic_controls(x...)), part; dims = 1)
            part = mapslices(x -> collect(cubic_controls(x...)), part; dims = 2)
            divide(part, u0 + i * size / 2, v0 + j * size / 2, size / 2, depth + 1)
        end
        return
    end
    # F only increases or only decreases along y, so there is at most one cut for each x
    function cut_strips(F, whole; swapped = false)
        bottom, top = sign_changes(F[:, 1]...), sign_changes(F[:, 4]...)
        (length(bottom) > 1 || length(top) > 1) && return false
        xs = sort!([0.0; bottom; top; 1.0])
        for (a, b) in zip(xs, xs[2:end])
            b - a > 1.0e-9 || continue
            low, high = (patch_point(F, (a + b) / 2, y) >= 0 for y in (0.0, 1.0))
            if low && high
                emit((x, y) -> whole(a + (b - a) * x, y), swapped)
            elseif low || high
                cut_strip(F, whole, a, b, high, swapped, 0)
            end
        end
        return true
    end
    function cut_strip(F, whole, a, b, high, swapped, depth)
        function cut(x)
            low, up = patch_point(F, x, 0.0), patch_point(F, x, 1.0)
            (low >= 0) == (up >= 0) && return abs(low) < abs(up) ? 0.0 : 1.0
            return bisect(y -> patch_point(F, x, y), 0.0, 1.0)
        end
        function exact(x, y)
            x = a + (b - a) * x
            c = cut(x)
            return whole(x, high ? c + (1 - c) * y : c * y)
        end
        part = fit_patch((x, y) -> patch_point(C, exact(x, y)...))
        good = all(Iterators.product((1 / 6, 1 / 2, 5 / 6), (0, 1 / 2, 1))) do (x, y)
            norm(patch_point(part, x, y) - patch_point(C, exact(x, y)...)) < tolerance
        end
        if good || depth == 6
            emit(exact, swapped)
        else
            cut_strip(F, whole, a, (a + b) / 2, high, swapped, depth + 1)
            cut_strip(F, whole, (a + b) / 2, b, high, swapped, depth + 1)
        end
        return
    end
    emit(map, swapped) = push!(pieces, part_of_patch(C, colors, swapped ? (x, y) -> map(y, x) : map))
    divide(F, 0.0, 0.0, 1.0, 0)
    return pieces
end

# The visible parts of a patch and the colors of their corners
function clip_patch(C::Patch, colors::PatchColors, planes, tolerance)
    pieces = Tuple{Patch, PatchColors}[]
    where_ = side(planes, C)
    where_ === :outside && return pieces
    push!(pieces, (C, colors))
    where_ === :inside && return pieces
    for plane in planes
        next = empty(pieces)
        for (part, c) in pieces
            all(p -> above(plane, p) >= 0, part) ? push!(next, (part, c)) : clip_patch!(next, part, c, plane, tolerance)
        end
        pieces = next
    end
    return pieces
end

cut_tolerance(ctx::Context) = 0.02 / view_frame(ctx.info)[4]

# ---------------------------------------------------------------- round shapes

# The surfaces that Asymptote uses for its unit solids: a profile from (r, z) to (r, z) around the z axis
const ARC = 4 / 3 * (sqrt(2) - 1)
const QUARTER_CIRCLE = ((1.0, 0.0), (1.0, ARC), (ARC, 1.0), (0.0, 1.0))
straight_profile((r, z), (s, w)) = ntuple(i -> (mix(r, s, (i - 1) / 3), mix(z, w, (i - 1) / 3)), 4)
revolve(profile) = [
    [Point3d(r * (c * x - s * y), r * (s * x + c * y), z) for (x, y) in QUARTER_CIRCLE, (r, z) in profile]
        for (c, s) in ((1, 0), (0, 1), (-1, 0), (0, -1))
]
const UNIT_PATCHES = Dict{String, Vector{Patch}}(
    "unitsphere" => [revolve(QUARTER_CIRCLE); revolve(map(((r, z),) -> (r, -z), QUARTER_CIRCLE))],
    "unitcylinder" => revolve(straight_profile((1, 0), (1, 1))),
    "unitdisk" => revolve(straight_profile((1, 0), (0, 0))),
    "shift(Z)*unitdisk" => revolve(straight_profile((1, 1), (0, 1))),
    "unitsolidcone" => [revolve(straight_profile((1, 0), (0, 1))); revolve(straight_profile((1, 0), (0, 0)))],
)
