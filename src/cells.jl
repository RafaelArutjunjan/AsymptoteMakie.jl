# Heatmaps, images and voxels: many flat faces with their own color

# Draws polygons, given as indices of `points`. Each has an index into `normals` and into `palette`.
function draw_facets(ctx::Context, plot, points, polygons, normals, normal_index, palette, color_index, planes)
    if side(planes, points) !== :inside
        points, all_polygons = copy(points), polygons
        polygons, kept = empty(polygons), Int[]
        for (i, polygon) in enumerate(all_polygons)
            where_ = side(planes, view(points, polygon))
            where_ === :outside && continue
            if where_ === :cut
                vertices = clip_polygon([(points[k],) for k in polygon], planes)
                isempty(vertices) && continue
                polygon = collect(length(points) .+ eachindex(vertices))
                append!(points, first.(vertices))
            end
            push!(polygons, polygon)
            push!(kept, i)
        end
        normal_index, color_index = normal_index[kept], color_index[kept]
    end
    isempty(polygons) && return
    # Without shading, PDF and V3D files need one object for each color
    if !has_vertex_colors(ctx) && !plot_is_lit(plot)
        for (k, color) in enumerate(palette)
            selected = findall(==(k), color_index)
            isempty(selected) || write_facets(ctx, plot, points, polygons[selected], normals, normal_index[selected], [color], ones(Int, length(selected)))
        end
        return
    end
    return write_facets(ctx, plot, points, polygons, normals, normal_index, palette, color_index)
end

function write_facets(ctx::Context, plot, points, polygons, normals, normal_index, palette, color_index)
    # Only the points that are needed. WebGL and PRC have a single normal and color for each point.
    numbers, used = Dict{NTuple{3, Int}, Int}(), Point3d[]
    number(i, n, c) = get!(() -> (push!(used, points[i]); length(used)), numbers, (i, n, c))
    faces, face_normals, face_colors = GLTriangleFace[], GLTriangleFace[], GLTriangleFace[]
    for (polygon, n, c) in zip(polygons, normal_index, color_index), i in 2:(length(polygon) - 1)
        push!(faces, GLTriangleFace((number(polygon[k], n, c) for k in (1, i, i + 1))...))
        push!(face_normals, GLTriangleFace(n, n, n))
        push!(face_colors, GLTriangleFace(c, c, c))
    end
    io = ctx.io
    print(io, "{\nint[][] f=")
    print_array(io, "int[]", faces)
    print(io, ";\ntriple[] v=")
    print_array(io, "triple", used)
    print(io, ";\ntriple[] n=")
    print_array(io, "triple", normals)
    print(io, ";\nint[][] nf=")
    print_array(io, "int[]", face_normals)
    if length(palette) == 1
        print(io, ";\ndraw(v,f,n,nf,", material(ctx, plot, palette[1]), ",light=", lighting(ctx, plot), ");\n}\n")
        return
    end
    print(io, ";\npen[] c=")
    print_array(io, "pen", palette)
    print(io, ";\nint[][] cf=")
    print_array(io, "int[]", face_colors)
    print(io, ";\ncoloredtriangles(v,f,n,nf,", material(ctx, plot, RGBAf(1, 1, 1, minimum(alpha, palette)); vertex_colors = true), ",c,cf,", lighting(ctx, plot), ");\n}\n")
    return
end

# ---------------------------------------------------------------- heatmap and image

# Whether meshes with several colors can be drawn without shading
has_vertex_colors(ctx::Context) = ctx.format in (:html, :png)

plot_is_lit(::Union{Heatmap, Image}) = false
plot_is_lit(plot) = plot.use_shading[]
lighting(ctx::Context, ::Union{Heatmap, Image}) = unlit(ctx)
material(ctx::Context, ::Union{Heatmap, Image}, color; vertex_colors = false) =
    paint(ctx, vertex_colors && (has_marks(ctx) || makie_shading(ctx)) ? RGBAf(0, 0, 0, alpha(color)) : color)

describe(::Heatmap) = "a heatmap"
describe(::Image) = "an image"

# The most colors of an image in files that need an object for each of them. Asymptote loses objects of large bitmaps if there
# are more than 1024 materials.
const MAX_OBJECTS = 900

# Asymptote has no textures, so every pixel is a rectangle. Large images are reduced by averaging blocks of pixels.
function reduce_image(ctx::Context, plot, x, y, colors)
    step = ceil(Int, sqrt(length(colors) / ctx.config.max_pixels))
    step > 1 || return x, y, colors
    n, m = cld.(size(colors), step)
    @warn "AsymptoteMakie has reduced $(describe(plot)) from $(join(size(colors), '×')) to $n×$m pixels to limit the file size. " *
        "Use a larger `max_pixels` (now $(ctx.config.max_pixels)) for more details."
    blocks(k, i) = ((i - 1) * step + 1):min(i * step, size(colors, k))
    edges(v, k) = [v[1]; [v[last(blocks(k, i)) + 1] for i in 1:cld(size(colors, k), step)]]
    return edges(x, 1), edges(y, 2), [average_color(view(colors, blocks(1, i), blocks(2, j))) for i in 1:n, j in 1:m]
end

function average_color(colors)
    weight = sum(alpha, colors)
    weight > 0 || return RGBAf(0, 0, 0, 0)
    mean(f) = sum(c -> alpha(c) * f(c), colors) / weight
    return RGBAf(mean(red), mean(green), mean(blue), weight / length(colors))
end

# Evenly spaced pixels can be given by the two ends of the axes
function pixel_edges(plot, colors)
    return map((plot.x[], plot.y[]), size(colors)) do v, n
        length(v) == n + 1 && !(v isa Makie.EndPoints) && return collect(Float64, v)
        return collect(range(Float64(first(v)), Float64(last(v)); length = n + 1))
    end
end

pixel_colors(plot::Heatmap) = RGBAf.(plot_colors(plot))
function pixel_colors(plot::Image)
    colors = RGBAf.(plot_colors(plot))
    n, m = size(colors)
    # Like in CairoMakie. The default flips the image because textures are stored from bottom to top.
    T = plot.uv_transform[]
    M = [T[1, 1] T[1, 2] T[1, 3]; T[2, 1] T[2, 2] T[2, 3]; 0 0 1] * [1 0 0; 0 -1 1; 0 0 1]
    # u and v from 0 to 1 in the plot to a pixel
    function source(u, v)
        p = M * [u, v, 1]
        return colors[clamp(floor(Int, p[1] * n) + 1, 1, n), clamp(floor(Int, p[2] * m) + 1, 1, m)]
    end
    # width and height of the image may be swapped
    k, l = abs(M[1, 1]) >= abs(M[1, 2]) ? (n, m) : (m, n)
    return [source((i - 0.5) / k, (j - 0.5) / l) for i in 1:k, j in 1:l]
end

function draw_atomic(ctx::Context, plot::Union{Heatmap, Image})
    colors = pixel_colors(plot)
    isempty(colors) && return
    x, y, colors = reduce_image(ctx, plot, pixel_edges(plot, colors)..., colors)
    interpolated = plot.interpolate[] && length(colors) > 1
    if interpolated
        x, y, colors = smooth_pixels(x, y, colors)
        # Meshes with several colors are always shaded in PDF and V3D files, so small cells are used there
        if !has_vertex_colors(ctx)
            colors = [average_color(view(colors, i:(i + 1), j:(j + 1))) for i in 1:(length(x) - 1), j in 1:(length(y) - 1)]
            interpolated = false
        end
    end
    n, m = length(x), length(y)
    tf, model = Makie.transform_func(plot), world_matrix(plot)
    points = [apply(model, to_ndim(Point3d, Makie.apply_transform(tf, Point3d(x[i], y[j], 0)), 0)) for i in 1:n, j in 1:m] |> vec
    normal = only(transform_normals(model, [Vec3d(0, 0, 1)]))
    index(i, j) = i + (j - 1) * n
    cells = [[index(i, j), index(i + 1, j), index(i + 1, j + 1), index(i, j + 1)] for i in 1:(n - 1), j in 1:(m - 1)] |> vec
    cells = filter(c -> all(k -> isfinite_point(points[k]), c), cells)
    if interpolated
        faces = [GLTriangleFace(c[1], c[k], c[k + 1]) for c in cells for k in 2:3 if any(i -> alpha(colors[i]) > 0, c)]
        return draw_triangles(ctx, plot, points, faces, fill(normal, n * m), vec(colors))
    end
    # cell (i, j) starts at point (i, j)
    cell_color(c) = colors[CartesianIndices((n, m))[c[1]]]
    cells = filter(c -> alpha(cell_color(c)) > 0, cells)
    isempty(cells) && return
    cell_colors = map(cell_color, cells)
    palette, color_index, rounded = make_palette(cell_colors, has_vertex_colors(ctx) ? typemax(Int) : MAX_OBJECTS)
    rounded && @warn "AsymptoteMakie has rounded the colors of $(describe(plot)), from $(length(unique(cell_colors))) to " *
        "$(length(palette)) different colors. PDF, V3D and ASY files need a separate object for each color. HTML files and bitmaps keep all colors."
    return draw_facets(ctx, plot, points, cells, [normal], ones(Int, length(cells)), palette, color_index, clip_planes(ctx, plot))
end

# The different colors, the index of each color, and whether colors were rounded to have few enough.
function make_palette(colors, max_colors)
    level = 255
    while true
        quantized(c) = RGBAf((round(f(c) * level) / level for f in (red, green, blue, alpha))...)
        numbers = Dict{RGBAf, Int}()
        index = [get!(() -> length(numbers) + 1, numbers, quantized(c)) for c in colors]
        (length(numbers) <= max_colors || level <= 7) && return first.(sort!(collect(numbers); by = last)), index, level < 255
        level ÷= 2
    end
    return
end

# Points and colors that show linear interpolation between the centers of pixels
function smooth_pixels(x, y, colors)
    # The colors of triangles are not interpolated like those of rectangles. This is hidden by small triangles.
    parts = clamp(ceil(Int, 128 / maximum(size(colors))), 1, 16)
    # positions in pixels, from 0 to n
    positions(n) = n == 1 ? [0.0, 1.0] : [0.0; range(0.5, n - 0.5; length = (n - 1) * parts + 1); Float64(n)]
    function at_position(v, s)
        i = clamp(floor(Int, s) + 1, 1, length(v) - 1)
        return mix(v[i], v[i + 1], s - (i - 1))
    end
    neighbors(s, n) = (i = clamp(floor(Int, s + 0.5), 1, n); (i, min(i + 1, n), clamp(s + 0.5 - i, 0, 1)))
    n, m = size(colors)
    px, py = positions(n), positions(m)
    smooth = map(Iterators.product(px, py)) do (s, t)
        (i, k, a), (j, l, b) = neighbors(s, n), neighbors(t, m)
        return mix(mix(colors[i, j], colors[k, j], a), mix(colors[i, l], colors[k, l], a), b)
    end
    return [at_position(x, s) for s in px], [at_position(y, t) for t in py], smooth
end

# ---------------------------------------------------------------- voxels

const SIDES = ((-1, 0, 0), (0, -1, 0), (0, 0, -1), (1, 0, 0), (0, 1, 0), (0, 0, 1))

# The corners of a side of the unit cube, counterclockwise when seen from outside
function side_corners(direction)
    k = findfirst(!iszero, direction)
    a, b = direction[k] > 0 ? (mod1(k + 1, 3), mod1(k + 2, 3)) : (mod1(k + 2, 3), mod1(k + 1, 3))
    return map(((0, 0), (1, 0), (1, 1), (0, 1))) do (s, t)
        ntuple(i -> i == k ? Int(direction[k] > 0) : i == a ? s : t, 3)
    end
end

# The texture coordinates of a corner, in the same orientation as in GLMakie
function side_uv(direction, corner)
    k, s = findfirst(!iszero, direction), sum(direction)
    flip(x, sign) = sign > 0 ? x : 1 - x
    k == 1 && return (flip(corner[2], s), corner[3])
    k == 2 && return (flip(corner[1], -s), corner[3])
    return (corner[1], flip(corner[2], s))
end

# One for each voxel id, or also for each of `SIDES` as second index
function voxel_uv_transforms(plot::Makie.Voxels)
    transforms = plot.uv_transform[]
    isnothing(transforms) && !isnothing(plot.uvmap[]) && (transforms = Makie.uvmap_to_uv_transform(plot.uvmap[]))
    return isnothing(transforms) ? nothing : Makie.convert_attribute(transforms, Makie.key"uv_transform"())
end

function draw_atomic(ctx::Context, plot::Makie.Voxels)
    ids = plot.chunk_u8[]
    palette = haskey(plot.attributes, :voxel_colormap) ? plot.voxel_colormap[] : plot.voxel_color[]
    textured = is_texture(palette)
    palette = RGBAf.(palette)
    planes, model, tf = clip_planes(ctx, plot), world_matrix(plot), Makie.transform_func(plot)
    lo = Vec3d(first.((plot.x[], plot.y[], plot.z[]))...)
    step = (Vec3d(last.((plot.x[], plot.y[], plot.z[]))...) - lo) ./ size(ids)
    gap = plot.gap[] > 0.01 ? Float64(plot.gap[]) : 0.0
    corner(I, c) = apply(model, Makie.apply_transform(tf, Point3d(lo .+ step .* (Vec3d(Tuple(I)...) .- 1 .+ gap / 2 .+ (1 - gap) .* Vec3d(c...)))))
    # like in the other backends, voxels are never cut
    visible(I) = ids[I] != 0 && (textured || alpha(palette[ids[I]]) > 0) && is_inside(planes, corner(I, (0.5, 0.5, 0.5)))
    shown = map(visible, CartesianIndices(ids))
    opaque_texture = textured && all(c -> alpha(c) >= 1, palette)
    is_opaque(I) = textured ? opaque_texture : alpha(palette[ids[I]]) >= 1

    points, polygons, normal_index, color_index = Point3d[], Vector{Int}[], Int[], Int[]
    numbers = Dict{NTuple{3, Int}, Int}()
    corners = map(side_corners, SIDES)
    for I in CartesianIndices(ids)
        shown[I] || continue
        for (k, direction) in enumerate(SIDES)
            J = I + CartesianIndex(direction)
            if gap == 0 && checkbounds(Bool, ids, J) && shown[J]
                # sides between voxels are only visible through transparent voxels
                is_opaque(J) && continue
                is_opaque(I) || k <= 3 || continue
            end
            push!(polygons, map(collect(corners[k])) do c
                number() = (push!(points, corner(I, c)); length(points))
                gap == 0 ? get!(number, numbers, Tuple(I) .+ c) : number()
            end)
            push!(normal_index, k)
            push!(color_index, ids[I])
        end
    end
    isempty(polygons) && return
    # mirrored axes are possible
    normals = transform_normals(model * Makie.scalematrix(Vec3d(sign.(step)...)), [Vec3d(s...) for s in SIDES])
    if textured
        texture = ImageTexture(palette, plot.interpolate[], false)
        transforms = voxel_uv_transforms(plot)
        faces = map(polygons, normal_index, color_index) do polygon, k, id
            transform = isnothing(transforms) ? nothing : transforms[id, transforms isa AbstractMatrix ? k : 1]
            return [TextureVertex(points[i], normals[k], to_texture(texture, transform, side_uv(SIDES[k], c))) for (i, c) in zip(polygon, corners[k])]
        end
        return draw_textured(ctx, plot, faces, texture)
    end
    used = sort!(unique(color_index))
    position = Dict(id => i for (i, id) in enumerate(used))
    return draw_facets(ctx, plot, points, polygons, normals, normal_index, palette[used], [position[id] for id in color_index], ClipPlane[])
end
