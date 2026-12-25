# One `draw_atomic` method per Makie primitive. Each appends Asymptote code to `ctx.io`.

# ---------------------------------------------------------------- helpers

isfinite_point(p) = all(isfinite, p)

apply(m::Mat4, p) = (q = m * Vec4d(p[1], p[2], p[3], 1); Point3d(q[1], q[2], q[3]) / q[4])

world_matrix(plot) = Mat4d(plot.model[])

function world_points(plot)
    m = world_matrix(plot)
    return [apply(m, to_ndim(Point3d, p, 0)) for p in plot.positions_transformed[]]
end

plot_colors(plot) = Makie.compute_colors(plot.attributes)

getcolor(c::Colorant, i) = RGBAf(c)
getcolor(c::AbstractArray, i) = RGBAf(c[i])
at(x, i) = Makie.sv_getindex(x, i)

mean_color(a, b) = RGBAf((red(a) + red(b)) / 2, (green(a) + green(b)) / 2, (blue(a) + blue(b)) / 2, (alpha(a) + alpha(b)) / 2)

# ---------------------------------------------------------------- fallback

draw_atomic(ctx::Context, plot::Plot) =
    warn_once(ctx, typeof(plot).name, "AsymptoteMakie does not support $(Makie.plotfunc(plot)) plots yet, skipping.")
draw_atomic(::Context, ::Makie.PlotList) = nothing

# ---------------------------------------------------------------- lines

# Splits 1:n into runs of finite points.
function finite_runs(points)
    runs = UnitRange{Int}[]
    start = 0
    for i in eachindex(points)
        if isfinite_point(points[i])
            start == 0 && (start = i)
        elseif start != 0
            push!(runs, start:(i - 1)); start = 0
        end
    end
    start == 0 || push!(runs, start:length(points))
    return filter(r -> length(r) > 1, runs)
end

linestyle(::Nothing) = ""
function linestyle(style)
    pattern = diff(Float64.(style isa Makie.Linestyle ? style.value : style))
    return "+linetype(new real[]{$(join(asy.(pattern), ','))})"
end

# Asymptote draws lines as tubes that end in a disk (0), a half sphere (1), or an extension and a disk (2)
const LINECAPS = (butt = "+linecap(0)", round = "+linecap(1)", square = "+linecap(2)")
linecap(plot) = LINECAPS[findfirst(cap -> Makie.convert_attribute(cap, Makie.key"linecap"()) == plot.linecap[], (butt = :butt, round = :round, square = :square))]

function draw_path(ctx::Context, path::String, color, width, style = ""; command = "draw")
    # Asymptote draws lines without a width as thin as possible
    (alpha(color) == 0 || width <= 0) && return
    print(ctx.io, command, "(", path, ",", paint_line(ctx, color, width * ctx.pixel, style), has_marks(ctx) ? ",currentlight);\n" : ");\n")
    return
end

# Asymptote puts a sphere at every point where the direction of a curve changes, even by a rounding error.
# This draws a curve without corners more efficiently.
const CURVE_CODE = """
void curve(picture pic=currentpicture, path3 g, material m, light light=nolight) {
  pen p=(pen) m;
  pic.add(new void(frame f, transform3 t, picture pic, projection P) {
    path3 G=t*g;
    int n=length(G);
    if(is3D()) {
      begingroup3(f,"curve");
      real r=0.5*linewidth(p);
      for(int i=0; i < n; ++i) {
        tube T=tube(subpath(G,i,i+1),2r);
        for(surface s : T.s) draw(f,s,m,light);
        if(!prc() && !primitive() && opacity(p) == 1) _draw(f,T.center,m,light);
      }
      draw(f,shift(point(G,0))*align(-dir(G,0))*scale(r,r,1)*unitdisk,m,light);
      draw(f,shift(point(G,n))*align(dir(G,n))*scale(r,r,1)*unitdisk,m,light);
      endgroup3(f);
    }
    if(pic != null) draw(pic,project(G,P),p);
  },true);
  addPath(pic,g,p);
}
"""

# Asymptote replaces the material of triangles with vertex colors by their mean color, which also changes the shading.
colored_triangles_code(config::ScreenConfig) = """
void coloredtriangles(picture pic=currentpicture, triple[] v, int[][] vi, triple[] n, int[][] ni, material m, pen[] p,
                      int[][] pi, light light=currentlight) {
  pic.add(new void(frame f, transform3 t, picture pic, projection P) {
    triple[] V=t*v;
    triple[] N=n;
    int[][] Ni=ni;
    if(ni.length > 0) {
      transform3 T=transpose(inverse(shiftless(t)));
      N=sequence(new triple(int i) {return unit(T*n[i]);},n.length);
    } else {
      N=new triple[];
      Ni=new int[vi.length][3];
      computeNormals(V,vi,N,Ni);
    }
    if(is3D()) {
      if(prc()) draw(f,V,vi,N,Ni,m,p,pi,light);
      else {
        material M=material(m,light);
        draw(f,V,vi,O,N,Ni,M.p,M.opacity,M.shininess,M.metallic,M.fresnel0,$(has_new_renderer(config) ? "M.lightOn," : "")p,pi,Embedded.type);
      }
    }
    if(pic != null) for(int[] vii : vi) for(int i : vii) pic.addPoint(project(V[i],P));
  },true);
  for(int[] vii : vi) for(int i : vii) pic.addPoint(v[i]);
}
"""

straight_path(points) = join((asy(p) for p in points), "--")

# Unit speed tangent at `b` of the parabola through three points, or `nothing` at corners
# that turn by more than `max_angle` degrees.
function line_tangent(a, b, c, max_angle)
    h1, h2 = norm(b - a), norm(c - b)
    (h1 > 0 && h2 > 0) || return nothing
    d1, d2 = Vec3d(b - a) / h1, Vec3d(c - b) / h2
    dot(d1, d2) >= cosd(max_angle) || return nothing
    return (h2 * d1 + h1 * d2) / (h1 + h2)
end

function line_tangents(points, max_angle)
    n = length(points)
    tangents = Vector{Union{Nothing, Vec3d}}(nothing, n)
    max_angle > 0 || return tangents
    for i in 2:(n - 1)
        tangents[i] = line_tangent(points[i - 1], points[i], points[i + 1], max_angle)
    end
    if n > 3 && points[1] ≈ points[n] # closed loop
        tangents[1] = tangents[n] = line_tangent(points[n - 1], points[1], points[2], max_angle)
    end
    return tangents
end

# The inner Bezier control points between p and q, or `nothing` for a straight segment.
# `h` is the length of the line between them.
function line_controls(p, q, u, v, h = norm(q - p))
    isnothing(u) && isnothing(v) && return nothing
    h > 0 || return nothing
    d = Vec3d(q - p) / h
    # at ends and corners, continue the curve like a parabola
    u, v = something(u, 2d - something(v, d)), something(v, 2d - something(u, d))
    return (p + h / 3 * u, q - h / 3 * v)
end

function connector(p, q, u, v, h = norm(q - p))
    c = line_controls(p, q, u, v, h)
    return isnothing(c) ? "--" : "..controls $(asy(c[1])) and $(asy(c[2]))..\n"
end

# Can the curve from point i to point k replace the points in between? `s` are distances along the line.
function can_skip(ps, ts, s, i, k, tolerance)
    any(isnothing, @view ts[(i + 1):(k - 1)]) && return false
    h = s[k] - s[i]
    c = line_controls(ps[i], ps[k], ts[i], ts[k], h)
    isnothing(c) && return false
    a, b, c, d = Vec3d(ps[i]), Vec3d(c[1]), Vec3d(c[2]), Vec3d(ps[k])
    return all((i + 1):(k - 1)) do m
        t = (s[m] - s[i]) / h
        u = 1 - t
        delta = Vec3d(ps[m]) - (u^3 * a + 3u^2 * t * b + 3u * t^2 * c + t^3 * d)
        v = u^2 * (b - a) + 2u * t * (c - b) + t^2 * (d - c)
        # only the distance from the curve matters
        dot(v, v) > 0 && (delta -= dot(delta, v) / dot(v, v) * v)
        return norm(delta) <= tolerance
    end
end

# Indices of the points that are needed to draw a piece of a line. Long lines, like those of
# streamplots, have far more points than a smooth curve needs.
function needed_points(ps, ts, s, range, tolerance)
    kept = [first(range)]
    while kept[end] < last(range)
        i = kept[end]
        k = i + 1
        while k < last(range)
            next = min(i + 2 * (k - i), last(range))
            can_skip(ps, ts, s, i, next, tolerance) || break
            k = next
        end
        push!(kept, k)
    end
    return kept
end

# Splits 1:n into pieces that share their end points and have nearly the same color and the same width
function uniform_pieces(n, color, width)
    color_range(a, b) = maximum(f -> abs(f(a) - f(b)), (red, green, blue, alpha))
    pieces = UnitRange{Int}[]
    start = 1
    for i in 2:n
        (i == n || color_range(color(start), color(i + 1)) > 0.02 || width(start) != width(i)) || continue
        push!(pieces, start:i)
        start = i
    end
    return pieces
end

function draw_atomic(ctx::Context, plot::Lines)
    points = world_points(plot)
    colors, widths_, style = plot_colors(plot), plot.linewidth[], linestyle(plot.linestyle[])
    uniform = colors isa Colorant && widths_ isa Real
    ends = linecap(plot)
    # 0.01 pixels, so that skipped points cannot be noticed after zooming in either
    tolerance = 0.01 / view_frame(ctx.info)[4]
    planes = clip_planes(ctx, plot)
    for run in finite_runs(points)
        ts = line_tangents(points[run], smoothing_angle(ctx.config))
        distances = cumsum([0.0; norm.(diff(points[run]))])
        line = LineNode[
            (p = points[i], t = ts[k], s = distances[k], color = getcolor(colors, i), width = at(widths_, i))
                for (k, i) in enumerate(run)
        ]
        for piece in clip_line(line, planes)
            draw_line(ctx, piece, uniform, tolerance, style, ends)
        end
    end
    return
end

function draw_line(ctx::Context, line::Vector{LineNode}, uniform, tolerance, style, ends)
    ps, ts, s = [n.p for n in line], [n.t for n in line], [n.s for n in line]
    pieces = uniform ? [1:length(ps)] : uniform_pieces(length(ps), i -> line[i].color, i -> line[i].width)
    for piece in pieces
        kept = needed_points(ps, ts, s, piece, tolerance)
        path = asy(ps[kept[1]]) * join(
            connector(ps[i], ps[k], ts[i], ts[k], s[k] - s[i]) * asy(ps[k]) for (i, k) in zip(kept, kept[2:end])
        )
        a, b = first(piece), last(piece)
        # at sharp corners between two pieces, round caps fill the gap
        corner(i) = 1 < i < length(ps) && isnothing(ts[i])
        cap = corner(a) || corner(b) ? LINECAPS.round : ends
        smooth = isempty(style) && cap == LINECAPS.butt && !any(i -> isnothing(ts[i]), kept[2:(end - 1)])
        mean = mean_color(line[a].color, line[b].color)
        draw_path(ctx, path, mean, line[a].width, style * cap; command = smooth ? "curve" : "draw")
    end
    return
end

function draw_atomic(ctx::Context, plot::LineSegments)
    points = world_points(plot)
    colors, widths_, style = plot_colors(plot), plot.linewidth[], linestyle(plot.linestyle[]) * linecap(plot)
    planes = clip_planes(ctx, plot)
    for i in 1:2:(length(points) - 1)
        p, q = points[i], points[i + 1]
        isfinite_point(p) && isfinite_point(q) || continue
        part = clip_segment(p, q, planes)
        isnothing(part) && continue
        c = mix(getcolor(colors, i), getcolor(colors, i + 1), sum(part) / 2)
        draw_path(ctx, straight_path(map(t -> mix(p, q, t), part)), c, at(widths_, i), style)
    end
    return
end

# the value given by the user, unless it was computed by the recipe that contains the plot
raw_input(plot, name) = haskey(plot.attributes.inputs, name) ? plot.attributes.inputs[name].value : plot.attributes[name][]

# ---------------------------------------------------------------- mesh

# Spheres, cylinders and cones are only triangulated by Makie. Asymptote draws the true shapes, as
# transformed versions of its unit solids.
sphere_matrix(center, scale) = Makie.translationmatrix(Vec3d(center)) * Makie.scalematrix(Vec3d(scale))

# Maps the z axis from 0 to 1 to the line from p to q, and lengths perpendicular to it to `radius`
function axis_matrix(p, q, radius)
    d = Vec3d(q - p)
    rotation = iszero(d) ? Mat4d(I) : Mat4d(Makie.rotationmatrix4(Makie.rotation_between(Vec3d(0, 0, 1), normalize(d))))
    return Makie.translationmatrix(Vec3d(p)) * rotation * Makie.scalematrix(Vec3d(radius, radius, norm(d)))
end

# Matrix and Asymptote surfaces, or `nothing` for other shapes
solid(_) = nothing
solid(s::Sphere) = (sphere_matrix(origin(s), Vec3d(radius(s))), ("unitsphere",))
solid(c::GeometryBasics.Cylinder) =
    (axis_matrix(origin(c), GeometryBasics.extremity(c), radius(c)), ("unitcylinder", "unitdisk", "shift(Z)*unitdisk"))
# a single surface, such that the side and the base share their edge
solid(c::GeometryBasics.Cone) = (axis_matrix(c.origin, c.tip, c.radius), ("unitsolidcone",))
# with few vertices, as in a pyramid, the edges are intended
solid(t::GeometryBasics.Tessellation) = minimum(t.nvertices) >= 12 ? solid(t.primitive) : nothing
solid(::Union{Type{Sphere}, Makie.Automatic}) = solid(Sphere(Point3d(0), 1.0))
solid(marker::Symbol) = marker === :Sphere ? solid(Sphere) : nothing

# Asymptote has special versions of round shapes. They cannot be skewed, but Asymptote only checks for equal
# radii. An `Axis3` with different scales skews rotated markers, which then have to be drawn as patches.
function is_skewed(m::Mat4)
    x, y, z = (Vec3d(m[1, i], m[2, i], m[3, i]) for i in 1:3)
    return any(((a, b),) -> abs(dot(a, b)) > 1.0e-6 * norm(a) * norm(b), ((x, y), (y, z), (z, x)))
end

function draw_solid(ctx::Context, plot, surfaces, matrix::Mat4, color, planes)
    alpha(color) == 0 && return
    material_code, light = material(ctx, plot, color), lighting(ctx, plot)
    for s in surfaces
        patches = isempty(planes) ? Patch[] : [[apply(matrix, p) for p in C] for C in UNIT_PATCHES[s]]
        if any(C -> side(planes, C) !== :inside, patches)
            parts = [first(part) for C in patches for part in clip_patch(C, nothing, planes, cut_tolerance(ctx))]
            isempty(parts) && continue
            print(ctx.io, "{\nsurface s;\n")
            foreach(C -> print(ctx.io, "s.push(patch(", patch_code(C), "));\n"), parts)
            print(ctx.io, "draw(s,", material_code, ",light=", light, ");\n}\n")
            continue
        end
        # there is no special version of the cone
        s != "unitsolidcone" && is_skewed(matrix) && (s = "surface(...($s).s)")
        print(ctx.io, "draw(", asy(matrix), "*", s, ",", material_code, ",light=", light, ");\n")
    end
    return
end

# Asymptote wants normals in world space; non-uniform scaling needs the inverse transpose.
function transform_normals(m::Mat4, normals)
    n = transpose(inv(Mat3d(m[Vec(1, 2, 3), Vec(1, 2, 3)])))
    return map(normals) do v
        w = n * Vec3d(v)
        l = norm(w)
        isfinite(l) && l > 0 ? w / l : Vec3d(0, 0, 1)
    end
end

function draw_triangles(ctx::Context, plot, points, faces, normals, colors)
    # Asymptote has no NaN vertices
    faces = filter(f -> all(i -> isfinite_point(points[i]), f), faces)
    points, faces, normals, colors = clip_triangles(points, faces, normals, colors, clip_planes(ctx, plot))
    isempty(faces) && return
    return write_triangles(ctx, plot, [isfinite_point(p) ? p : Point3d(0) for p in points], faces, normals, colors)
end

function write_triangles(ctx::Context, plot, points, faces, normals, colors)
    io = ctx.io
    print(io, "{\nint[][] f=")
    print_array(io, "int[]", faces)
    print(io, ";\ntriple[] v=")
    print_array(io, "triple", points)
    if isnothing(normals)
        print(io, ";\ntriple[] n;\nint[][] nf;\n")
    else
        print(io, ";\ntriple[] n=")
        print_array(io, "triple", normals)
        print(io, ";\nint[][] nf=f;\n")
    end
    if colors isa Colorant
        print(io, "draw(v,f,n,nf,", material(ctx, plot, colors), ",light=", lighting(ctx, plot), ");\n}\n")
    else
        print(io, "pen[] c=")
        print_array(io, "pen", colors)
        opacity = minimum(alpha, colors)
        print(io, ";\ncoloredtriangles(v,f,n,nf,", material(ctx, plot, RGBAf(1, 1, 1, opacity); vertex_colors = true), ",c,f,", lighting(ctx, plot), ");\n}\n")
    end
    return
end

function draw_atomic(ctx::Context, plot::Makie.Mesh)
    colors = plot_colors(plot)
    shape = solid(plot.arg1[])
    if !isnothing(shape) && colors isa Colorant && Makie.transform_func(plot) in (identity, (identity, identity, identity))
        matrix, surfaces = shape
        return draw_solid(ctx, plot, surfaces, world_matrix(plot) * matrix, colors, clip_planes(ctx, plot))
    end
    points, faces, normals = world_points(plot), plot.faces[], plot.normals[]
    isnothing(normals) || (normals = transform_normals(world_matrix(plot), normals))
    if is_texture(colors)
        uvs = plot.texturecoordinates[]
        isnothing(uvs) && !is_pattern(plot) && return warn_once(ctx, :uv, "Skipping a textured mesh without texture coordinates.")
        texture = make_texture(plot, colors)
        return draw_textured(ctx, plot, texture_polygons(ctx, plot, texture, plot.pattern_uv_transform[], points, faces, normals, uvs), texture)
    end
    return draw_triangles(ctx, plot, points, faces, normals, colors)
end

draw_atomic(ctx::Context, plot::MeshScatter) = draw_markers(ctx, plot, raw_input(plot, :marker))

# `shape` is the marker before Makie has turned it into a mesh
function draw_markers(ctx::Context, plot::MeshScatter, shape)
    colors = plot_colors(plot)
    texture = is_texture(colors) ? make_texture(plot, colors) : nothing
    uvs, uv_transforms = plot.uv[], plot.pattern_uv_transform[]
    if !isnothing(texture) && !is_pattern(plot) && isnothing(uvs)
        warn_once(ctx, :uv, "The marker of a textured meshscatter has no texture coordinates, so only a corner of the image is visible.")
        uvs, uv_transforms = fill(Vec2f(0), length(plot.vertex_position[])), nothing
    end
    textured = Vector{TextureVertex}[]
    sizes, rotations = plot.markersize[], plot.rotation[]
    shape, planes = solid(shape), clip_planes(ctx, plot)
    marker = plot.marker[]
    model = world_matrix(plot)
    # Like in the other backends, `transform_marker` decides if the scaling of the axis affects markers
    marker_model = Mat4d(I)
    if plot.transform_marker[]
        marker_model = Makie.translationmatrix(-Vec3d(model[1, 4], model[2, 4], model[3, 4])) * model
    end
    for (i, p) in enumerate(plot.positions_transformed[])
        isfinite_point(p) || continue
        center = apply(model, to_ndim(Point3d, p, 0))
        m = Makie.translationmatrix(Vec3d(center)) * marker_model *
            Mat4d(Makie.rotationmatrix4(at(rotations, i))) * Makie.scalematrix(Vec3d(at(sizes, i)))
        if !isnothing(texture)
            # `marker` has round shapes as many triangles
            append!(
                textured, texture_polygons(
                    ctx, plot, texture, isnothing(uv_transforms) ? nothing : at(uv_transforms, i), [apply(m, v) for v in plot.vertex_position[]],
                    plot.faces[], isnothing(plot.normal[]) ? nothing : transform_normals(m, plot.normal[]), uvs
                )
            )
            continue
        end
        color = getcolor(colors, i)
        if !isnothing(shape)
            matrix, surfaces = shape
            draw_solid(ctx, plot, surfaces, m * matrix, color, planes)
        else
            points = [apply(m, v) for v in coordinates(marker)]
            normals = GeometryBasics.normals(marker)
            draw_triangles(
                ctx, plot, points, decompose(GLTriangleFace, marker),
                isnothing(normals) ? nothing : transform_normals(m, normals), color
            )
        end
    end
    isnothing(texture) || draw_textured(ctx, plot, textured, texture)
    return
end

# ---------------------------------------------------------------- surface

grid_coordinate(x::AbstractMatrix, i, j, dim) = x[i, j]
grid_coordinate(x, i, j, dim) = x[dim == 1 ? i : j]

function surface_grid(plot::Surface)
    x, y, z = plot.x[], plot.y[], plot.z[]
    tf = Makie.transform_func(plot)
    m = world_matrix(plot)
    return [
        apply(m, Makie.apply_transform(tf, Point3d(grid_coordinate(x, i, j, 1), grid_coordinate(y, i, j, 2), z[i, j])))
            for i in axes(z, 1), j in axes(z, 2)
    ]
end

const NAN_POINT = Point3d(NaN)

# Derivative along one grid direction in index units: central in the interior and
# second order one-sided at the ends or next to gaps.
function grid_tangent(get, i)
    a, b, c = get(i - 1), get(i), get(i + 1)
    isfinite_point(b) || return Vec3d(0)
    left, right = isfinite_point(a), isfinite_point(c)
    left && right && return Vec3d(c - a) / 2
    if right
        d = get(i + 2)
        return isfinite_point(d) ? Vec3d(-3b + 4c - d) / 2 : Vec3d(c - b)
    elseif left
        d = get(i - 2)
        return isfinite_point(d) ? Vec3d(3b - 4a + d) / 2 : Vec3d(b - a)
    end
    return Vec3d(0)
end

function bezier_tangents(P)
    n, m = size(P)
    inside(i, j) = 1 <= i <= n && 1 <= j <= m
    get(A, i, j, default) = inside(i, j) ? A[i, j] : default
    U = [grid_tangent(k -> get(P, k, j, NAN_POINT), i) for i in 1:n, j in 1:m]
    V = [grid_tangent(k -> get(P, i, k, NAN_POINT), j) for i in 1:n, j in 1:m]
    # twist: derivative of U along the second direction, skipping gaps
    W = [
        grid_tangent(k -> inside(i, k) && isfinite_point(P[i, k]) ? Point3d(U[i, k]) : NAN_POINT, j)
            for i in 1:n, j in 1:m
    ]
    return U, V, W
end

# 4x4 control points of the bicubic Hermite patch between grid nodes (i, j) and (i+1, j+1)
function bezier_patch(P, U, V, W, i, j)
    C = Matrix{Point3d}(undef, 4, 4)
    for (di, a, b, su) in ((0, 1, 2, 1), (1, 4, 3, -1)), (dj, c, d, sv) in ((0, 1, 2, 1), (1, 4, 3, -1))
        p, u, v, w = P[i + di, j + dj], U[i + di, j + dj], V[i + di, j + dj], W[i + di, j + dj]
        C[a, c] = p
        C[b, c] = p + su * u / 3
        C[a, d] = p + sv * v / 3
        C[b, d] = p + su * u / 3 + sv * v / 3 + su * sv * w / 9
    end
    return C
end

patch_code(C::Patch) = "new triple[][]{" * join(("{" * join((asy(C[a, b]) for b in 1:4), ',') * "}" for a in 1:4), ',') * "}"

# Surfaces with a texture consist of small flat faces, since Asymptote only has colors at the corners of patches
function draw_textured_surface(ctx::Context, plot::Surface, P, texture::Texture)
    n, m = size(P)
    bezier_mode = ctx.config.surface_mode === :bezier
    U, V, W = bezier_mode ? bezier_tangents(P) : (nothing, nothing, nothing)
    transform = plot.uv_transform[]
    if is_pattern(plot)
        view = ctx.info.view
        transform = Makie.pattern_uv_transform(
            raw_input(plot, :uv_transform), Mat4f(view.projectionview * world_matrix(plot)), Vec2f(widths(view.viewport)), plot.color[]
        )
    end
    # finer than the grid where the surface is curved
    parts = bezier_mode ? clamp(ceil(Int, 100 / maximum(size(P))), 1, 8) : 1
    polygons = Vector{TextureVertex}[]
    for j in 1:(m - 1), i in 1:(n - 1)
        corners = ((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1))
        all(c -> isfinite_point(P[c...]), corners) || continue
        C = bezier_mode ? bezier_patch(P, U, V, W, i, j) : flat_patch(P, i, j)
        vertices = map(Iterators.product(0:parts, 0:parts)) do (a, b)
            u, v = a / parts, b / parts
            p = patch_point(C, u, v)
            uv = is_pattern(plot) ? to_pattern(ctx, texture, transform, p) :
                to_texture(texture, transform, ((i - 1 + u) / (n - 1), 1 - (j - 1 + v) / (m - 1)))
            return TextureVertex(p, patch_normal(C, u, v), uv)
        end
        for b in 1:parts, a in 1:parts
            push!(polygons, [vertices[a, b], vertices[a + 1, b], vertices[a + 1, b + 1], vertices[a, b + 1]])
        end
    end
    return draw_textured(ctx, plot, polygons, texture)
end

flat_patch(P, i, j) =
    [mix(mix(P[i, j], P[i + 1, j], a), mix(P[i, j + 1], P[i + 1, j + 1], a), b) for a in 0:(1 / 3):1, b in 0:(1 / 3):1]

function patch_normal(C::Patch, u, v)
    velocity(f) = (f(1.0e-4) - f(-1.0e-4))
    return unit_normal(cross(Vec3d(velocity(t -> patch_point(C, u + t, v))), Vec3d(velocity(t -> patch_point(C, u, v + t)))))
end

function draw_atomic(ctx::Context, plot::Surface)
    P = surface_grid(plot)
    n, m = size(P)
    colors = plot_colors(plot)
    if is_texture(colors) && (is_pattern(plot) || size(colors) != (n, m))
        return draw_textured_surface(ctx, plot, P, make_texture(plot, colors))
    end
    colors isa Colorant || (colors = RGBAf.(colors))
    bezier = ctx.config.surface_mode === :bezier
    U, V, W = bezier ? bezier_tangents(P) : (nothing, nothing, nothing)
    # A smooth surface can be slightly higher than its points. This must not leave holes at the limits of an axis.
    planes = filter(plane -> any(p -> isfinite_point(p) && above(plane, p) < 0, P), clip_planes(ctx, plot))
    tolerance = cut_tolerance(ctx)
    io = ctx.io
    print(io, "{\nsurface s;\n")
    for j in 1:(m - 1), i in 1:(n - 1)
        corners = ((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1))
        all(c -> isfinite_point(P[c...]), corners) || continue
        corner_colors = colors isa AbstractMatrix ? map(c -> colors[c...], corners) : nothing
        C = bezier ? bezier_patch(P, U, V, W, i, j) : flat_patch(P, i, j)
        for (part, c) in clip_patch(C, corner_colors, planes, tolerance)
            print(io, "s.push(patch(")
            print(io, !bezier && part === C ? join((asy(P[c...]) for c in corners), "--") * "--cycle" : patch_code(part))
            isnothing(c) || print(io, ",new pen[]{", join(asy.(c), ','), "}")
            print(io, "));\n")
        end
    end
    base = colors isa Colorant ? colors : RGBAf(1, 1, 1, minimum(alpha, colors))
    print(io, "draw(s,", material(ctx, plot, base; vertex_colors = !(colors isa Colorant)), ",light=", lighting(ctx, plot), ");\n}\n")
    return
end
