using Test
using AsymptoteMakie
using AsymptoteMakie: bezier_patch, bezier_tangents, finite_runs, asy
using LinearAlgebra
import GeometryBasics
using GeometryBasics: Point2d, Point3d, Rect3f, Vec2d, Vec3d
using AsymptoteMakie.Colors: alpha, red
using Base.CoreLogging: NullLogger, with_logger

# Set ASY to the executable to also run Asymptote, e.g. ASY=/path/to/asy
const ASY = get(ENV, "ASY", something(Sys.which("asy"), ""))
const ASY_WORKS = !isempty(ASY) && success(pipeline(`$ASY --version`; stdout = devnull, stderr = devnull))

source(fig; kw...) = read(export_asymptote(joinpath(mktempdir(), "f.asy"), fig; kw...), String)
scene3d(f) = (fig = Figure(); f(LScene(fig[1, 1]; show_axis = false)); fig)
count_matches(needle, s) = length(collect(eachmatch(needle, s)))

function inflate(data)
    out = Vector{UInt8}(undef, 10^7)
    n = Ref{Culong}(length(out))
    @assert 0 == @ccall AsymptoteMakie.libz.uncompress(out::Ptr{UInt8}, n::Ref{Culong}, data::Ptr{UInt8}, length(data)::Culong)::Cint
    return String(resize!(out, n[]))
end

bernstein(t) = ((1 - t)^3, 3t * (1 - t)^2, 3t^2 * (1 - t), t^3)
evaluate(C, u, v) = sum(bernstein(u)[a] * bernstein(v)[b] * C[a, b] for a in 1:4, b in 1:4)

# Opens a page in a browser, see `browser_checks.js`. Returns the numbers it reports, and its errors.
const BROWSER = something(Sys.which("google-chrome"), Sys.which("chromium"), Sys.which("chromium-browser"), "")
function browse(html)
    return mktempdir() do dir
        path = joinpath(dir, "page.html")
        script = read(joinpath(@__DIR__, "browser_checks.js"), String)
        write(path, replace(html, "</body>\n</html>" => "<script>$script</script></body>\n</html>"))
        flags = `--headless=new --no-sandbox --no-first-run --user-data-dir=$dir/user --use-angle=swiftshader --enable-unsafe-swiftshader`
        page = read(pipeline(`$BROWSER $flags --window-size=500,400 --virtual-time-budget=20000 --dump-dom file://$path`; stderr = devnull), String)
        m = match(r"<pre id=\"result\">(.*?) errors=(\d+) (.*?)</pre>"s, page)
        isnothing(m) && return Dict{String, Float64}(), "no result"
        return Dict(String(first(x)) => parse(Float64, last(x)) for x in split.(split(m[1]), '=')), m[3]
    end
end

# Accepts the same output as the plot pane of VS Code
struct PlotPane <: AbstractDisplay end
const PANE = Ref("")
Base.displayable(::PlotPane, ::MIME"juliavscode/html") = true
Base.display(::PlotPane, x) = (PANE[] = sprint(show, MIME("juliavscode/html"), x); nothing)

@testset "AsymptoteMakie" begin
    @testset "Writer" begin
        @test asy(Point3d(1, 2, 3)) == "(1.0,2.0,3.0)"
        @test_throws ArgumentError asy(NaN)
        @test asy(GeometryBasics.GLTriangleFace(1, 2, 3)) == "{0,1,2}"
    end

    @testset "Bezier surfaces" begin
        # quadratic surfaces are reproduced exactly
        f(x, y) = Point3d(x, y, x^2 - x * y + 2y^2)
        P = [f(x, y) for x in 0:4, y in 0:3]
        U, V, W = bezier_tangents(P)
        for i in 1:4, j in 1:3
            C = bezier_patch(P, U, V, W, i, j)
            @test C[1, 1] == P[i, j] && C[4, 4] == P[i + 1, j + 1]
            @test evaluate(C, 0.3, 0.6) ≈ f(i - 1 + 0.3, j - 1 + 0.6)
        end
        # gaps do not leak into neighbouring patches
        P[3, 2] = Point3d(NaN)
        U, V, W = bezier_tangents(P)
        @test all(p -> all(isfinite, p), bezier_patch(P, U, V, W, 1, 1))
    end

    @testset "Smooth lines" begin
        line_tangents, line_controls = AsymptoteMakie.line_tangents, AsymptoteMakie.line_controls
        helix(t) = Point3d(cos(t), sin(t), t / 4)
        # largest distance from the exact radius, checked halfway between the points
        function radius_error(ps, ts)
            return maximum(1:(length(ps) - 1)) do i
                c = line_controls(ps[i], ps[i + 1], ts[i], ts[i + 1])
                m = isnothing(c) ? (ps[i] + ps[i + 1]) / 2 : (ps[i] + 3c[1] + 3c[2] + ps[i + 1]) / 8
                abs(hypot(m[1], m[2]) - 1)
            end
        end
        ps = helix.(range(0, 4pi, 60))
        smooth, straight = radius_error(ps, line_tangents(ps, 20)), radius_error(ps, line_tangents(ps, 0))
        @test smooth < straight / 20

        # corners stay sharp, straight lines stay straight
        square = Point3d[(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0), (0, 0, 0)]
        @test all(isnothing, line_tangents(square, 20))
        # closed loops have no kink where they meet
        circle = [Point3d(cos(t), sin(t), 0) for t in range(0, 2pi, 41)]
        ts = line_tangents(circle, 20)
        @test ts[1] == ts[end] && normalize(ts[1]) ≈ Vec3d(0, 1, 0)
        # repeated points are harmless
        @test all(isnothing, line_tangents(fill(Point3d(0), 4), 20))

        curved(source) = occursin(r"^(draw|curve)\(.*\.\.controls"m, source) # text has curves, too
        fig, = lines(Point3f.(ps))
        @test curved(source(fig))
        @test !curved(source(fig; autosmooth = false))
        fig, = lines(Point3f.(square))
        @test !curved(source(fig))

        # many points are replaced by few curves that stay close to them
        dense = helix.(range(0, 4pi, 5000))
        ts = line_tangents(dense, 20)
        s = cumsum([0.0; norm.(diff(dense))])
        kept = AsymptoteMakie.needed_points(dense, ts, s, 1:5000, 1.0e-4)
        @test kept[1] == 1 && kept[end] == 5000 && issorted(kept) && length(kept) < 60
        for (i, k) in zip(kept, kept[2:end])
            c = line_controls(dense[i], dense[k], ts[i], ts[k], s[k] - s[i])
            m = (dense[i] + 3c[1] + 3c[2] + dense[k]) / 8
            @test abs(hypot(m[1], m[2]) - 1) < 2.0e-4
        end
        # corners are kept
        s = cumsum([0.0; norm.(diff(square))])
        @test AsymptoteMakie.needed_points(square, line_tangents(square, 20), s, 1:5, 0.1) == 1:5

        pieces = AsymptoteMakie.uniform_pieces
        gray(i) = RGBAf(i / 100, 0, 0, 1)
        @test pieces(9, i -> gray(1), i -> 1) == [1:9]
        @test pieces(4, i -> gray(50i), i -> 1) == [1:2, 2:3, 3:4]
        @test pieces(5, i -> gray(1), i -> i < 3 ? 1 : 2) == [1:3, 3:5]
        @test count_matches(r"linecap\(1\)", source(lines(Point3f.(ps); linecap = :round))) == 1
    end

    @testset "Primitives" begin
        nan = Point3d(NaN)
        o = Point3d(0)
        @test finite_runs([o, o, nan, o, nan, o, o, o]) == [1:2, 6:8]

        z = [x * y for x in 1.0:5, y in 1.0:4]
        z[2, 2] = NaN
        @test count_matches(r"s\.push", source(surface(1:5, 1:4, z))) == 12 - 4

        fig, ax, _ = mesh(Sphere(Point3f(0), 1.0f0); color = :red)
        @test occursin("*unitsphere", source(fig))
        fig, ax, _ = mesh(Rect3f(Point3f(0), Vec3f(1)); color = :red)
        @test occursin("draw(v,f,n,nf", source(fig))
        fig, ax, _ = meshscatter(rand(Point3f, 7))
        @test count_matches(r"unitsphere", source(fig)) == 7
    end

    @testset "Solids" begin
        matrix, _ = AsymptoteMakie.solid(Makie.Cone(Point3f(1, 2, 3), Point3f(1, 6, 3), 0.5f0))
        at(p) = AsymptoteMakie.apply(matrix, p)
        @test at(Point3d(0)) ≈ Point3d(1, 2, 3) && at(Point3d(0, 0, 1)) ≈ Point3d(1, 6, 3)
        @test norm(at(Point3d(1, 0, 0)) - at(Point3d(0))) ≈ 0.5
        # pointing down, where a rotation from the z axis is not unique
        matrix, _ = AsymptoteMakie.solid(Makie.Cylinder(Point3f(0), Point3f(0, 0, -2), 1.0f0))
        @test at(Point3d(0, 0, 1)) ≈ Point3d(0, 0, -2)
        @test isnothing(AsymptoteMakie.solid(Rect3f(Point3f(0), Vec3f(1))))

        # the size of a sphere used as a marker counts
        fig, = meshscatter([Point3f(0)]; marker = Sphere(Point3f(0), 0.5f0), markersize = 1, axis = (show_axis = false,))
        @test occursin("{0.5,0.0,0.0,0.0}", source(fig))
    end

    @testset "Arrows and streamplots" begin
        ps = [Point3f(x, y, 0) for x in 1:3 for y in 1:2]
        vs = [Vec3f(0, 0, 1) for _ in ps]
        fig, ax, _ = arrows3d(ps, vs; color = 1:6)
        @test count_matches(r"\*unitsolidcone", source(fig)) == 6
        @test count_matches(r"\*unitcylinder", source(fig)) == 6
        arrows3d!(ax, ps, vs; taillength = 0.1)
        @test count_matches(r"\*unitcylinder", source(fig)) == 18
        # few corners are intended
        @test count_matches(r"\*unitsolidcone", source(arrows3d(ps, vs; quality = 4))) == 0
        fig, _, plt = arrows3d(ps, vs)
        plt.visible = false
        @test count_matches(r"\*unitsolidcone", source(fig)) == 0

        fig = Figure()
        ax = Axis3(fig[1, 1]; viewmode = :fit)
        arrows2d!(ax, ps, vs; tipcolor = [:red; fill(:blue, 5)])
        # two triangles for each tip
        @test count_matches(r"^draw\(surface\(.*rgb\(1.0,0.0,0.0\)"m, source(fig)) == 2
        @test count_matches(r"^draw\(surface\(.*rgb\(0.0,0.0,1.0\)"m, source(fig)) == 10

        swirl(x::Point3) = Point3f(-x[2], x[1], 0.3)
        fig, _, plt = streamplot(swirl, -1 .. 1, -1 .. 1, -1 .. 1; gridsize = (5, 5, 5), axis = (type = Axis3,))
        code = source(fig)
        @test count_matches(r"\*unitsolidcone", code) == length(plt.arrow_positions[]) > 0
        # A skewed cylinder cannot use Asymptote's special shapes, which would have tilted ends
        cylinder = GeometryBasics.Cylinder(Point3d(0), Point3d(0, 0, 1), 0.5)
        for (scale, n) in ((1, 0), (2, 3))
            fig, ax, plt = meshscatter(
                [Point3f(0)]; marker = cylinder, rotation = Vec3f(1, 0, 1), transform_marker = true, axis = (type = LScene,)
            )
            scale!(plt, 1, 1, scale)
            @test count_matches(r"\*surface\(\.\.\.", source(fig)) == n
        end
        @test occursin(r"^curve\("m, code)
        fig = Figure()
        plt = streamplot!(Axis3(fig[1, 1]), x -> Point2f(-x[2], x[1]), -1 .. 1, -1 .. 1; gridsize = (8, 8), color = x -> RGBAf(0, 1, 0, 1))
        @test count_matches(r"^draw\(surface\(.*rgb\(0.0,1.0,0.0\)"m, source(fig)) == 2length(plt.arrow_positions[])
        # other heads
        fig, ax, plt = streamplot(x -> Point2f(-x[2], x[1]), -1 .. 1, -1 .. 1; gridsize = (8, 8), arrow_head = '➤', axis = (type = Axis3,))
        @test count_matches(r"^flatshape\("m, source(fig)) == 2length(plt.arrow_positions[])
    end

    @testset "Shapes of arrows2d" begin
        ps, vs = [Point3f(x, 0, 0) for x in 1:3], fill(Vec3f(0, 0, 1), 3)
        shapes(; kw...) = count_matches(r"^flatshape\("m, source(scene3d(ax -> arrows2d!(ax, ps, vs; kw...))))
        @test shapes() == 0
        # two crossed shapes for each part
        @test shapes(; taillength = 10) == 6
        polygon = Point2f[(0, -0.5), (1, 0), (0, 0.5), (0.3, 0)]
        for tip in (polygon, Circle(Point2f(0.5, 0), 0.5f0), Rect2f(0, -0.5, 1, 1), (l, w, metrics) -> Point2f[(0, 0), (l, 0), (0, w)])
            @test shapes(; tip) == 6
        end
        @test shapes(; shaft = polygon, tip = polygon, tail = polygon, taillength = 10) == 18
        @test shapes(; taillength = 10, visible = false) == 0
        # functions get the actual sizes
        sizes = Ref{Any}()
        shapes(; tip = (l, w, metrics) -> (sizes[] = (l, w, metrics); polygon), tiplength = 12, tipwidth = 9)
        @test sizes[][1] / sizes[][2] ≈ 12 / 9 && sizes[][1] == sizes[][3].tiplength

        # in HTML files, every part turns on its own
        fig = scene3d(ax -> arrows2d!(ax, ps, vs; taillength = 10))
        Makie.update_state_before_display!(fig)
        info = only(AsymptoteMakie.select_scenes(Makie.get_scene(fig), fig, nothing))
        code, ctx = AsymptoteMakie.asymptote_code(info, Makie.merge_screen_config(AsymptoteMakie.ScreenConfig, Dict{Symbol, Any}()), :html)
        @test length(ctx.arrows) == count_matches(r"^flatshape\("m, code) == 9
        @test count(a -> a.is_shaft, ctx.arrows) == 3
        # the length of an arrow and the sizes of its parts have the same unit
        @test all(a -> a.sizes[1] > a.sizes[2] + a.sizes[3] > 5, ctx.arrows)
    end

    @testset "Heatmaps, images and voxels" begin
        draws(code) = count_matches(r"\ndraw\(v,f,n,nf", code)
        # evenly spaced axes are stored as two endpoints
        code = source(scene3d(ax -> heatmap!(ax, rand(7, 5))))
        @test 1 < draws(code) <= 35 && occursin("light=nolight", code) # one object for each color
        P = AsymptoteMakie
        plot = heatmap(rand(7, 5)).plot
        @test P.pixel_edges(plot, P.pixel_colors(plot)) == (0.5:7.5, 0.5:5.5)
        plot = heatmap([0, 1, 3, 9], 1:3, rand(3, 2)).plot
        @test P.pixel_edges(plot, P.pixel_colors(plot)) == ([0, 1, 3, 9], 1:3)
        # orientation of images
        pixels = [RGBf(i / 3, j / 2, 0) for i in 1:3, j in 1:2]
        @test P.pixel_colors(image(pixels).plot) ≈ RGBAf.(pixels)
        @test P.pixel_colors(image(pixels; uv_transform = :rotr90).plot) |> size == (2, 3)
        # interpolation between the centers
        x, y, colors = P.smooth_pixels(0:2, 0:1, RGBAf.([0.0; 1.0;;], 0, 0, 1))
        @test extrema(x) == (0, 2) && extrema(y) == (0, 1)
        @test red(colors[findfirst(≈(1), x), 1]) ≈ 0.5
        # averages of blocks
        @test P.average_color([RGBAf(1, 0, 0, 1), RGBAf(0, 1, 0, 0)]) ≈ RGBAf(1, 0, 0, 0.5)
        code = @test_logs (:warn, r"has reduced an image from 20×20 to 10×10 pixels") source(scene3d(ax -> image!(ax, rand(RGBf, 20, 20); interpolate = false)); max_pixels = 100)
        @test 1 < draws(code) <= 100
        @test length(P.make_palette(rand(RGBAf, 2000), 500)[1]) <= 8^4
        @test_throws ArgumentError source(scene3d(ax -> heatmap!(ax, rand(2, 2))); max_pixels = 0)
        @test_logs (:warn, r"has reduced a heatmap") source(scene3d(ax -> heatmap!(ax, rand(20, 20))); max_pixels = 100)
        # only warns when something is lost
        @test_logs source(scene3d(ax -> heatmap!(ax, rand(20, 20))))
        many_colors = scene3d(ax -> image!(ax, rand(RGBf, 80, 80); interpolate = false))
        info = only(P.select_scenes(Makie.get_scene(many_colors), many_colors, nothing))
        config = Makie.merge_screen_config(P.ScreenConfig, Dict{Symbol, Any}())
        @test_logs P.asymptote_code(info, config, :html)
        for format in (:asy, :pdf)
            @test_logs (:warn, r"has rounded the colors of an image, from \d+ to \d+") P.asymptote_code(info, config, format)
        end

        # only outer sides, as two triangles
        sides(code) = length(collect(eachmatch(r"\{\d+,\d+,\d+\}|\(\d+,\d+,\d+\)", split(split(code, "int[][] f=")[2], ";")[1]))) ÷ 2
        voxel_code(values; kw...) = source(scene3d(ax -> voxels!(ax, values; kw...)))
        @test sides(voxel_code(ones(3, 3, 3))) == 54
        @test sides(voxel_code(ones(2, 1, 1); gap = 0.2)) == 12
        @test sides(voxel_code([1.0; NaN; 1.0;;;])) == 12
        @test sides(voxel_code(ones(2, 1, 1); colormap = [(:red, 0.5), (:red, 0.5)])) == 11
        # voxels are kept by their center
        @test sides(voxel_code(ones(3, 1, 1); clip_planes = [Plane3f(Vec3f(1, 0, 0), -0.1f0)])) == 10
        for corners in P.side_corners.(P.SIDES)
            a, b, c = Vec3d.(corners[1:3])
            @test dot(cross(b - a, c - b), a .- 0.5) > 0
        end
    end

    @testset "Isosurfaces" begin
        P = AsymptoteMakie
        r = range(-1, 1, 21)
        ball = [sqrt(x^2 + y^2 + z^2) for x in r, y in r, z in r]
        patches = P.isosurface(P.ScalarField(ball), 0.5, 0.02)
        radius(p) = norm((p .- 11) ./ 10)
        points = [P.patch_point(C, u, v) for C in patches for u in 0:0.25:1 for v in 0:0.25:1]
        @test !isempty(points)
        @test all(p -> isapprox(radius(p), 0.5; atol = 0.005), points)
        # closed: each edge belongs to two patches
        edges = [round.(sum(e) / 4; digits = 4) for C in patches for e in (C[1, :], C[4, :], C[:, 1], C[:, 4])]
        @test all(e -> count(==(e), edges) == 2, edges)
        # small objects are not lost
        @test !isempty(P.isosurface(P.ScalarField(ball), 0.12, 0.02))
        charges = [1 / hypot(x - 0.5, y, z) + 1 / hypot(x + 0.5, y, z) for x in range(-1.5, 1.5, 60), y in range(-1.5, 1.5, 60), z in range(-1.5, 1.5, 60)]
        spheres = P.isosurface(P.ScalarField(charges), 4.5, 0.02)
        heights = [P.patch_point(C, u, v)[3] for C in spheres for u in 0:0.5:1 for v in 0:0.5:1]
        @test 10.5 < maximum(heights) - minimum(heights) < 11.5
        @test isempty(P.isosurface(P.ScalarField(ball), 5.0, 0.02))
        # gaps
        half = copy(ball)
        half[12:end, :, :] .= NaN
        @test maximum(p[1] for C in P.isosurface(P.ScalarField(half), 0.5, 0.02) for p in C) < 12.5

        code = source(scene3d(ax -> contour!(ax, -1 .. 1, -1 .. 1, -1 .. 1, ball; levels = [0.3, 0.6])))
        @test count("draw(s,", code) == 2
        # surfaces end where the data ends
        code = source(scene3d(ax -> contour!(ax, -1 .. 1, -1 .. 1, -1 .. 1, ball; levels = [1.2])))
        pushed = join(filter(startswith("s.push("), split(code, '\n')))
        coordinates = [parse(Float64, x) for m in eachmatch(r"\(([-\d.e]+),([-\d.e]+),([-\d.e]+)\)", pushed) for x in m.captures]
        @test maximum(abs, coordinates) ≈ 1 atol = 0.01
        @test_logs source(scene3d(ax -> volume!(ax, -1 .. 1, -1 .. 1, -1 .. 1, ball; algorithm = :iso, isovalue = 0.5)))
        @test_logs (:warn, r"volume") source(scene3d(ax -> volume!(ax, ball; algorithm = :mip)))
    end

    @testset "Markers" begin
        P = AsymptoteMakie
        area(outline) = abs(sum(c -> sum(((p, _, q),) -> (p[1] * q[2] - p[2] * q[1]) / 2, c), outline))
        markers(code) = count("marker((", code)
        scatter_code(; kw...) = source(scene3d(ax -> scatter!(ax, rand(Point3f, 5); kw...)))
        @test area(P.marker_outline(P.UNIT_SQUARE)) ≈ 1
        for (name, marker) in Makie.default_marker_map()
            marker isa BezierPath && @test !isempty(P.marker_outline(marker))
        end
        # simple round markers stay dots
        @test count("dot((", scatter_code()) == 5
        @test markers(scatter_code()) == 0
        @test markers(scatter_code(marker = :rect)) == 5
        @test markers(scatter_code(marker = :rect, strokewidth = 2)) == 10
        @test markers(scatter_code(marker = Circle, strokewidth = 2)) == 10
        @test markers(scatter_code(marker = 'a')) == 5
        @test markers(scatter_code(marker = [:rect, :circle, :cross, 'b', :star5])) == 4
        @test markers(scatter_code(marker = :rect, markersize = [1, 2, NaN, 4, 5])) == 4
        # shapes are only written once
        @test count("path[][] g", scatter_code(marker = :rect, strokewidth = 2)) - count("path[][] g", scatter_code()) == 2
        # strokes are centered on the outline
        band = P.stroke_outline(P.marker_outline(P.UNIT_SQUARE), 0.2)
        @test maximum(q[1] for c in band for (q, _, _) in c) ≈ 0.6
        @test sum(area([c]) for c in band) ≈ 4 * 0.2 + 4 * 0.1^2
        # image markers
        image_marker = [RGBAf(i / 4, j / 3, 0, i == j ? 0 : 1) for i in 1:4, j in 1:3]
        @test markers(scatter_code(marker = image_marker)) == 5 * 9
        # parts that are not supported
        # rings that fade outwards, around the marker and its stroke
        glow = scatter_code(marker = :rect, glowwidth = 3, glowcolor = :red)
        @test count("path[][] g", glow) - count("path[][] g", scatter_code(marker = :rect)) == P.GLOW_RINGS
        ring = P.ring_outline(P.marker_outline(P.UNIT_SQUARE), 0.1, 0.3)
        @test sum(abs(area([c])) for c in ring) ≈ 4 * 0.2 + pi * (0.3^2 - 0.1^2) rtol = 0.01
        # sizes relative to the axis
        @test markers(@test_logs scatter_code(marker = :rect, markersize = 0.1, markerspace = :relative)) == 5
        @test markers(@test_logs scatter_code(marker = :rect, markersize = 0.1, markerspace = :clip)) == 5
        # distance fields, with positive values inside
        disk = [10 - hypot(i - 20.5, j - 20.5) for i in 1:40, j in 1:40]
        @test area(P.marker_outline(disk)) ≈ pi * (10 / 40)^2 rtol = 0.01
        @test area(P.marker_outline([min(d, 5 - d) for d in disk])) ≈ pi * (10^2 - 5^2) / 40^2 rtol = 0.02
        @test area(P.marker_outline(ones(3, 3))) ≈ 1 rtol = 1.0e-5
        @test isempty(P.marker_outline(-ones(3, 3)))
        # the first index runs from top to bottom
        @test all(q[2] > 0 && q[1] < 0 for (q, _, _) in only(P.marker_outline([i < 3 && j < 2 ? 1.0 : -1.0 for i in 1:6, j in 1:6])))
        @test markers(@test_logs scatter_code(marker = Float32.(disk), strokewidth = 1)) == 10
    end

    @testset "Textures and patterns" begin
        P = AsymptoteMakie
        # a square with one color for each corner pixel, seen from the front
        points = [Point3f(0, 0, 0), Point3f(1, 0, 0), Point3f(1, 1, 0), Point3f(0, 1, 0)]
        square = GeometryBasics.Mesh(
            points, [GeometryBasics.GLTriangleFace(1, 2, 3), GeometryBasics.GLTriangleFace(1, 3, 4)];
            uv = Vec2f[(0, 0), (1, 0), (1, 1), (0, 1)], normal = fill(Vec3f(0, 0, 1), 4)
        )
        pixels = RGBf[RGBf(1, 0, 0) RGBf(0, 1, 0); RGBf(0, 0, 1) RGBf(1, 1, 0)]
        near = @test_logs source(scene3d(ax -> mesh!(ax, square; color = pixels, interpolate = false)))
        for color in pixels
            @test occursin(P.asy(color), near)
        end
        pattern = Makie.Pattern('/'; linecolor = :red, backgroundcolor = :white)
        ball = Sphere(Point3f(0), 1.0f0)
        for draw in (
                ax -> mesh!(ax, ball; color = pattern),
                ax -> surface!(ax, -1:0.5:1, -1:0.5:1, (x, y) -> x * y; color = pattern),
                ax -> meshscatter!(ax, rand(Point3f, 3); color = pattern),
                ax -> voxels!(ax, fill(0x01, 2, 2, 2); color = pixels, uv_transform = [(Vec2f(0), Vec2f(1))]),
                ax -> surface!(ax, -1:0.5:1, -1:0.5:1, (x, y) -> x * y; color = pixels),
                ax -> meshscatter!(ax, rand(Point3f, 3); marker = square, color = pixels),
            )
            code = @test_logs source(scene3d(draw))
            @test occursin(P.asy(RGBf(1, 0, 0)), code)
        end
        @test_logs (:warn, r"reduced a texture") source(
            scene3d(ax -> mesh!(ax, square; color = rand(RGBf, 100, 100))); max_pixels = 5000
        )
    end

    @testset "Labels and screen space" begin
        label_code(; kw...) = source(scene3d(ax -> textlabel!(ax, rand(Point3f, 3); text = ["a", "b", "c"], kw...)))
        plain = label_code(draw_on_top = false)
        # a background and a stroke for each label
        @test count("marker((", plain) == 6
        @test count("glyphs(lift=", plain) == 3
        @test count("marker((", label_code(draw_on_top = false, strokewidth = 0)) == 3
        @test_logs (:warn, r"textlabel") label_code()
        # other ways to give the texts
        @test count("glyphs(lift=", source(scene3d(ax -> textlabel!(ax, [("a", Point3f(0)), ("b", Point3f(1))]; draw_on_top = false)))) == 2
        # dashes cover a part of the outline
        P = AsymptoteMakie
        band_area(outline) = sum(c -> abs(sum(((p, _, q),) -> (p[1] * q[2] - p[2] * q[1]) / 2, c)), outline)
        rectangle = P.polygon_outline(Point2d[(0, 0), (30, 0), (30, 20), (0, 20)])
        @test band_area(P.dashed_stroke(rectangle, [0, 2, 4], 1.0)) ≈ 50 rtol = 0.05
        # line breaks are not drawn
        glyphs(text) = count("cycle", source(scene3d(ax -> text!(ax, Point3f(0); text))))
        @test glyphs("a\nb") == glyphs("ab")
        fixed(space) = source(scene3d(ax -> text!(ax, Point3f(0); text = "abc", markerspace = space, fontsize = 0.2)))
        @test occursin("fixedglyphs(", split(fixed(:data), "currentlight=")[2])
        @test @test_logs(fixed(:relative)) isa String

        # plots at a fixed place of the screen are drawn by CairoMakie
        fig = Figure()
        ax = Axis3(fig[1, 1])
        plt = surface!(ax, 1:5, 1:5, rand(5, 5))
        Makie.update_state_before_display!(fig)
        empty_svg = AsymptoteMakie.render_overlay(fig.scene, fig, [ax.scene], MIME"image/svg+xml"())
        scatter!(ax, Point2f(0.5); space = :relative, color = RGBf(1, 0, 0))
        svg = AsymptoteMakie.render_overlay(fig.scene, fig, [ax.scene], MIME"image/svg+xml"())
        @test length(svg) > length(empty_svg)
        @test plt.visible[] && ax.scene.visible[]
        @test_logs (:warn, r"space") source(fig)
    end

    @testset "Clipping" begin
        P = AsymptoteMakie
        plane = P.ClipPlane(Vec3d(1, 0, 0), 0.25)
        @test P.clip_segment(Point3d(0), Point3d(1, 0, 0), [plane]) == (0.25, 1.0)
        @test isnothing(P.clip_segment(Point3d(0), Point3d(0, 1, 0), [plane]))
        @test P.sign_changes(-1.0, -1 / 3, 1 / 3, 1.0) ≈ [0.5]
        @test length(P.sign_changes(1.0, -3.0, 3.0, -1.0)) == 3

        # triangles
        points = [Point3d(0), Point3d(1, 0, 0), Point3d(0, 1, 0)]
        ps, faces, _, colors = P.clip_triangles(points, [P.GLTriangleFace(1, 2, 3)], nothing, RGBAf.([0, 1, 0], 0, 0, 1), [plane])
        @test sum(f -> norm(cross(ps[f[2]] - ps[f[1]], ps[f[3]] - ps[f[1]])) / 2, faces) ≈ 0.75^2 / 2
        @test all(i -> red(colors[i]) ≈ ps[i][1], unique(reduce(vcat, collect.(faces))))

        # a clipped sphere stays a sphere, and its edge is on the planes
        planes = [plane, P.ClipPlane(normalize(Vec3d(-1, 1, 2)), -0.3)]
        patches = [part for C in P.UNIT_PATCHES["unitsphere"] for (part, _) in P.clip_patch(C, nothing, planes, 1.0e-4)]
        samples = [P.patch_point(C, u, v) for C in patches for u in 0:0.1:1, v in 0:0.1:1]
        @test maximum(p -> abs(norm(p) - 1), samples) < 1.0e-3
        @test minimum(p -> minimum(q -> P.above(q, p), planes), samples) > -1.0e-3
        @test all(q -> minimum(p -> abs(P.above(q, p)), samples) < 1.0e-3, planes)
        area(C) = sum(
            norm(cross(P.patch_point(C, u + 0.05, v) - P.patch_point(C, u - 0.05, v), P.patch_point(C, u, v + 0.05) - P.patch_point(C, u, v - 0.05)))
                for u in 0.05:0.1:1, v in 0.05:0.1:1
        )
        # nothing is missing: the area of a spherical cap
        cap = [part for C in P.UNIT_PATCHES["unitsphere"] for (part, _) in P.clip_patch(C, nothing, [plane], 1.0e-4)]
        @test sum(area, cap) ≈ 2π * 0.75 rtol = 0.01

        # An Axis3 clips at its limits, and data at the limits is complete
        fig, ax, _ = surface(0:4, 0:4, [x * y for x in 0:4, y in 0:4]; axis = (type = Axis3,))
        pieces(fig) = count_matches(r"s\.push\(patch", source(fig))
        limits!(ax, 0, 4, 0, 4, 0, 16)
        @test pieces(fig) == 16
        limits!(ax, 0, 1.5, 0, 4, 0, 16)
        @test pieces(fig) == 8
        limits!(ax, 0, 2.5, 0, 4, 0, 16)
        @test pieces(fig) == 12
        fig, ax, _ = surface(0:4, 0:4, [x * y for x in 0:4, y in 0:4]; axis = (type = Axis3, clip = false))
        limits!(ax, 0, 1.5, 0, 4, 0, 16)
        @test pieces(fig) == 16

        # The smooth surface next to a step is slightly outside of the limits, which only matters if its points are, too
        fig, ax, _ = surface(1:6, 1:6, [Float64(x > 3) for x in 1:6, y in 1:6]; axis = (type = Axis3,))
        limits!(ax, 1, 6, 1, 6, 0, 1)
        @test pieces(fig) == 25

        dots(; kw...) = count_matches(r"dot\("i, source(scatter(Point3f[(0, 0, 0), (1, 1, 1)]; axis = (type = Axis3,), kw...)))
        @test dots() - dots(clip_planes = [Plane3f(Vec3f(1, 0, 0), 0.0f0)]) == 1
    end

    @testset "Axis labels" begin
        angle = AsymptoteMakie.readable_angle
        @test angle(Vec2d(1, 1)) ≈ angle(Vec2d(-1, -1)) ≈ pi / 4
        @test angle(Vec2d(1, -1)) ≈ -pi / 4
        # vertical text is read from bottom to top
        @test all(v -> isapprox(angle(v), pi / 2; atol = 0.02), (Vec2d(0, 1), Vec2d(0, -1), Vec2d(0.01, -1)))

        fig = Figure()
        ax = Axis3(fig[1, 1]; xlabel = "some label")
        info = AsymptoteMakie.SceneInfo(ax.scene, ax)
        function labels(format; kw...)
            config = Makie.merge_screen_config(AsymptoteMakie.ScreenConfig, Dict{Symbol, Any}(kw))
            code, ctx = AsymptoteMakie.asymptote_code(info, config, format)
            return code, ctx.labels
        end
        Makie.update_state_before_display!(fig)
        code, aligned = labels(:html)
        @test sort(collect(keys(aligned))) == [1, 2, 3] && !occursin(r"^fixedglyphs\("m, code)
        code, aligned = labels(:html; axis_labels = :embedded)
        @test collect(keys(aligned)) == [3] && count_matches(r"^fixedglyphs\("m, code) == 2
        code, aligned = labels(:pdf)
        @test isempty(aligned) && count_matches(r"^fixedglyphs\("m, code) == 2
        # an angle set by the user is used as it is
        ax.xlabelrotation = 0
        info = AsymptoteMakie.SceneInfo(ax.scene, ax)
        @test sort(collect(keys(labels(:html)[2]))) == [2, 3]
        @test_throws ArgumentError labels(:html; axis_labels = :other)
    end

    @testset "Axis3 scaling is applied once" begin
        fig = Figure()
        ax = Axis3(fig[1, 1]; aspect = (1, 1, 1), limits = (0, 10, 0, 10, 0, 10))
        scatter!(ax, [Point3f(10, 0, 5)])
        @test occursin("dot((1.0,-1.0,0.0)", replace(source(fig), "-0.0" => "0.0"))
    end

    @testset "Text" begin
        outline(name, char) = (f = Makie.to_font(name); AsymptoteMakie.glyph_outline(f, Makie.FreeTypeAbstraction.glyph_index(f, char)))
        @test length(outline("TeX Gyre Heros Makie", 'l')) == 1
        @test length(outline("TeX Gyre Heros Makie", '8')) == 3
        @test isempty(outline("TeX Gyre Heros Makie", ' '))
        # every contour is closed
        for char in "aQ&ß", c in outline("TeX Gyre Heros Makie", char)
            @test all(i -> c[i][3] == c[mod1(i + 1, length(c))][1], 1:(length(c) - 1))
        end
        # an outline is drawn on top of the filled letters, one part at a time
        stroked(; kw...) = source(scene3d(ax -> text!(ax, Point3f(0); text = "l", color = :blue, kw...)))
        @test !occursin("rgb(1.0,0.0,0.0)", stroked())
        code = split(stroked(strokewidth = 2, strokecolor = :red), "currentlight=")[2]
        @test occursin("rgb(1.0,0.0,0.0)", code) && count_matches(r"^glyphs\(lift="m, code) == 1
        # two quadratic control points in a row, as in TrueType fonts
        square = Point2d[(0, 0), (1, 0), (1, 1), (0, 1)]
        @test length(AsymptoteMakie.contour_segments(square, [0, 0, 0, 0])) == 4
        @test length(AsymptoteMakie.contour_segments(square, [1, 0, 0, 1])) == 3

        # fonts, colors, and all kinds of strings end up in the file
        function text_source(text; kw...)
            fig = Figure()
            ax = LScene(fig[1, 1]; show_axis = false)
            text!(ax, Point3f(0); text, kw...)
            return source(fig)
        end
        @test text_source("abc") != text_source("abc"; font = :bold)
        @test occursin("rgb(1.0,0.0,0.0)", text_source("abc"; color = :red))
        rich_text = text_source(rich("a", rich("b"; color = :red), superscript("2")))
        @test occursin("rgb(1.0,0.0,0.0)", rich_text) && occursin("rgb(0.0,0.0,0.0)", rich_text)
        @test count_matches(r"^glyphs\("m, text_source(L"\frac{a}{b}")) >= 1
        @test count_matches(r"^glyphs\("m, text_source("")) == 0
        # drawing rotated text with Cairo changes the state of fonts
        before = text_source("abc"; rotation = 1)
        Makie.colorbuffer(text(0, 0; text = "abc", rotation = 1).figure; backend = AsymptoteMakie.CairoMakie)
        @test text_source("abc"; rotation = 1) == before
    end

    @testset "Themes" begin
        info(fig, ax) = (Makie.update_state_before_display!(fig); AsymptoteMakie.SceneInfo(ax.scene, ax))
        with_theme(theme_black()) do
            fig = Figure()
            i = info(fig, Axis3(fig[1, 1]))
            @test AsymptoteMakie.background(i) == RGBf(0, 0, 0)
            x = i.axis.dimensions[1]
            @test x.labelstyle.color == x.ticklabelstyle.color == RGBAf(1, 1, 1, 1)
            @test x.spinecolors == (RGBAf(1, 1, 1, 1), RGBAf(1, 1, 1, 1), RGBAf(1, 1, 1, 1), nothing)
            # the axis of an LScene is black in all themes of Makie
            fig, = scatter(rand(Point3f, 5))
            i = only(AsymptoteMakie.select_scenes(fig.scene, fig, nothing))
            @test i.axis.dimensions[1].labelstyle.color == RGBAf(1, 1, 1, 1)
        end
        fig = Figure(fonts = (; regular = "DejaVu Sans"))
        ax = Axis3(
            fig[1, 1]; xgridcolor = :red, xgridwidth = 3, ylabelfont = :bold, zticklabelsize = 20, zlabelcolor = :blue,
            yspinesvisible = false, xypanelcolor = (:green, 0.5), front_spines = true, xspinecolor_4 = :orange
        )
        i = info(fig, ax)
        x, y, z = i.axis.dimensions
        @test x.gridcolor == RGBAf(1, 0, 0, 1) && x.gridwidth == 3
        @test y.labelstyle.font === :bold && !y.showspines
        @test z.ticklabelstyle.size == 20 && z.labelstyle.color == RGBAf(0, 0, 1, 1)
        @test x.spinecolors[4] == RGBAf(Makie.to_color(:orange))
        @test alpha(i.axis.panels[3]) == 0.5f0 && alpha(i.axis.panels[1]) == 0
        @test occursin("light=nolight", source(fig))
        @test Makie.to_value(i.fonts.regular) == "DejaVu Sans"
        # formats without 2D content show the title in 3D
        glyph_count() = count_matches(r"^glyphs\("m, source(fig))
        without_title = glyph_count()
        ax.title = "title"
        @test glyph_count() == without_title + 1
    end

    @testset "Lighting" begin
        points = AsymptoteMakie.sphere_points(60)
        @test norm(sum(points)) < 0.1
        for n in (Vec3d(0, 0, 1), Vec3d(1, 0, 0), normalize(Vec3d(1, -2, 1)))
            @test sum(p -> max(dot(p, n), 0), points) * 4 / 60 ≈ 1 atol = 0.02
        end
        @test AsymptoteMakie.highlight(0, 32).specular == 0

        fig, ax, _ = mesh(Sphere(Point3f(0), 1.0f0); specular = 0.1)
        info = AsymptoteMakie.SceneInfo(ax.scene, ax)
        config(; kw...) = Makie.merge_screen_config(AsymptoteMakie.ScreenConfig, Dict{Symbol, Any}(kw))
        dull, glossy = config(tolerance = 0.1), config(specular = 0.4)
        # what is left of the viewer is enough for these changes
        needed = (:tolerance, :lighting, :shading, :position)
        html = "<script>" * join(first(AsymptoteMakie.viewer_patches(dull)[k]) for k in needed)
        patch(html, config) = with_logger(() -> String(AsymptoteMakie.patch_viewer(html, AsymptoteMakie.Context(info, config, :html))), NullLogger())
        @test occursin("0.1*Math.hypot(", patch(html, dull)) && occursin("roughness == 0.0", patch(html, dull))
        # the glossy look keeps Asymptote's shading
        @test occursin("color=makieShade(", patch(html, dull)) && !occursin("color=makieShade(", patch(html, glossy))
        # one warning with everything that is missing, but animations would not work at all
        context_(; kw...) = AsymptoteMakie.Context(info, dull, :html; kw...)
        @test_logs (:warn, r"different \(controls, .*orientation.*\)") AsymptoteMakie.patch_viewer("", context_())
        motion = AsymptoteMakie.Motion(info, Set{Any}(), Dict{UInt64, Tuple{Int, Matrix{RGBf}}}())
        @test_throws r"HTML animations do not work with this version of Asymptote" AsymptoteMakie.patch_viewer("", context_(; motion))
        @test occursin("specularpen=gray(0.2),shininess=0.75,fresnel0=0.04", source(fig; specular = 0.4))
        @test_throws ArgumentError config(specular = -1)

        P = AsymptoteMakie
        context(format, info = info) = P.Context(info, dull, format)
        # ambient light and three rows per light, relative to the camera
        lights = [
            PointLight(RGBf(1, 0, 0), Vec3f(0, 0, 1), Vec2f(2, 8)), DirectionalLight(RGBf(1, 1, 1), Vec3f(0, 0, -1)),
            SpotLight(RGBf(0, 1, 0), Vec3f(1), Vec3f(0, 0, -1), Vec2f(0.1, 0.2)),
            RectLight(RGBf(0, 0, 1), Vec3f(0, 0, 2), Vec3f(1, 0, 0), Vec3f(0, 1, 0), Vec3f(0, 0, -1)),
        ]
        lit = LScene(Figure()[1, 1]; show_axis = false, scenekw = (; lights))
        mesh!(lit, Sphere(Point3f(0), 1.0f0))
        Makie.update_state_before_display!(lit.scene)
        lit_info = P.SceneInfo(lit.scene, lit)
        rows = P.light_rows(context(:html, lit_info), 2.0)
        @test length(rows) == 1 + 3 * 4
        @test [rows[i][2][1] for i in 4:3:13] == [2, 1, 3, 4]
        @test norm(rows[2][1]) ≈ 2 * norm(lit_info.eye - Vec3d(0, 0, 1))
        @test rows[3][2] ≈ Vec3d(2 / 2, 8 / 4, 0)
        # PDF files only have directional lights
        @test_logs (:warn, r"PointLight") P.light_code(context(:pdf, lit_info))

        # `overdraw`, `depth_shift` and layers of legends are stored in the material
        plot(; kw...) = mesh!(ax, Sphere(Point3f(0), 1.0f0); kw...)
        shift(plot, format) = (c = context(format); P.with_marks(() -> P.material(c, plot, RGBAf(1, 0, 0, 1)), c, plot))
        @test occursin("metallic=1000.0", shift(plot(overdraw = true), :html))
        @test occursin(r"metallic=-?[\d.e-]+", shift(plot(depth_shift = -0.1f0), :html))
        @test !occursin("metallic", shift(plot(), :html))
        @test !occursin("metallic", @test_logs (:warn, r"overdraw") shift(plot(overdraw = true), :pdf))
        # without shading, a color is not changed by `diffuse`
        @test shift(plot(shading = NoShading), :html) == "rgb(1.0,0.0,0.0)"
        # the matcap and the backlight are a part of `fresnel0`
        @test occursin("fresnel0=-17.5", shift(plot(matcap = fill(RGBf(1, 0, 0), 4, 4), backlight = 0.5f0), :html))
        @test_logs (:warn, r"matcap") shift(plot(matcap = fill(RGBf(1, 0, 0), 4, 4)), :pdf)
    end

    @testset "Scene selection" begin
        fig = Figure()
        a, b = LScene(fig[1, 1]), LScene(fig[1, 2])
        scatter!(a, rand(Point3f, 3)); scatter!(b, rand(Point3f, 5))
        @test_throws ArgumentError source(fig)
        @test count_matches(r"^dot\("m, source(fig; axis = b)) == 5
        infos = AsymptoteMakie.select_scenes(fig.scene, fig, nothing)
        @test [i.scene for i in infos] == [a.scene, b.scene]
        @test only(AsymptoteMakie.select_scenes(fig.scene, fig, b)).scene === b.scene
        # all of them are on one page of a PDF
        code, _ = AsymptoteMakie.asymptote_code(infos, Makie.merge_screen_config(AsymptoteMakie.ScreenConfig, Dict{Symbol, Any}()), :pdf)
        @test count("frame view=", code) == count("currentprojection=", code) == 2 && count("add(page);", code) == 1
        @test count_matches(r"^dot\("m, code) == 8
        @test_throws ArgumentError source(lines(1:3))
        @test_throws ArgumentError export_asymptote("x.xyz", fig)
    end

    @testset "Recipes without `visible`" begin
        @test occursin("draw(", source(scene3d(ax -> triplot!(ax, rand(9), rand(9)))))
        fig = Figure()
        bracket!(Axis3(fig[1, 1]), 0, 0, 1, 1; text = "b")
        @test occursin("glyphs(", source(fig))
    end

    @testset "Colorbars and legends" begin
        fig = Figure(backgroundcolor = :gray90)
        ax = Axis3(fig[1, 1])
        plt = surface!(ax, 1:5, 1:5, rand(5, 5); label = "surface")
        Colorbar(fig[1, 2], plt)
        Legend(fig[2, 1], ax)
        Makie.update_state_before_display!(fig)
        svg = String(AsymptoteMakie.render_overlay(fig.scene, fig, [ax.scene], MIME"image/svg+xml"()))
        @test occursin("<svg", svg)
        @test !occursin("feImage", svg) # not supported by browsers
        # the figure is left as it was
        @test ax.scene.visible[] && ax.blockscene.visible[] && plt.rasterize[] == false
        @test fig.scene.backgroundcolor[] == Makie.to_color(:gray90)
        # they are skipped, with a warning, in formats without 2D content
        @test_logs (:warn, r"skipping: Colorbar, Legend") source(fig)
        @test occursin("background=", @test_logs (:warn,) source(fig))

        # plots can be hidden by clicking on their entry
        P = AsymptoteMakie
        lines!(ax, rand(Point3f, 3); label = "a")
        scatter!(ax, rand(Point3f, 3); label = "a")
        other = scatter!(ax, rand(Point3f, 3); label = "hidden", visible = false)
        fig[2, 2] = Legend(fig, ax; merge = true)
        Makie.update_state_before_display!(fig)
        legend = only(filter(b -> b isa Legend && b.layoutobservables.gridcontent[].span.cols == 2:2, fig.content))
        entries = P.legend_entries([legend], [ax.scene])
        @test [last.(e.plots) for e in entries] == [[1], [2, 3]] # not the hidden one
        @test first(only(entries[1].plots)) === plt
        inside = legend.layoutobservables.computedbbox[]
        @test all(e -> minimum(e.area) in inside && maximum(e.area) in inside, entries)
        @test minimum(entries[1].area)[2] > minimum(entries[2].area)[2]
        @test isempty(P.legend_entries([legend], Scene[]))
        page = P.compose_html([""], nothing, [P.SceneInfo(ax.scene, ax)]; entries)
        @test occursin("data-layers=\"2,3\"", page) && occursin("id=\"reset\"", page)
        @test !occursin("<button", P.compose_html([""], nothing, [P.SceneInfo(ax.scene, ax)]; controls = false))
    end

    @testset "2D figures" begin
        AsymptoteMakie.activate!()
        fig = lines(1:3).figure
        dir = mktempdir()
        for (extension, start) in ("html" => "<!DOCTYPE html>", "pdf" => "%PDF", "svg" => "<?xml", "eps" => "%!PS", "png" => "\x89PNG", "jpg" => "\xff\xd8")
            path = joinpath(dir, "fig.$extension")
            save(path, fig)
            @test startswith(read(path, String), start)
        end
        @test size(Makie.colorbuffer(fig; px_per_unit = 1)) == (450, 600)
        path = record(i -> nothing, fig, joinpath(dir, "fig.mp4"), 1:2)
        @test filesize(path) > 0
        @test_throws ArgumentError save(joinpath(dir, "fig.svg"), surface(rand(3, 3); axis = (type = Axis3,)))
        @test_throws ArgumentError save(joinpath(dir, "fig.png"), fig; px_per_unit = 0)
    end

    @testset "Smooth lines in 2D" begin
        curves(svg) = count(r" C -?[0-9]", svg)
        cairo_svg(fig) = sprint((io, x) -> show(io, MIME"image/svg+xml"(), x; backend = AsymptoteMakie.CairoMakie), fig)
        svg(fig; kw...) = (path = joinpath(mktempdir(), "fig.svg"); save(path, fig; kw...); read(path, String))
        function figure(n)
            xs = range(0, 2pi, n)
            fig = Figure(size = (400, 300))
            ax = Axis(fig[1, 1])
            lines!(ax, xs, sin.(xs))
            lines!(ax, xs, cos.(xs); color = xs, linewidth = 3)   # one gradient per segment
            stairs!(ax, xs, sin.(xs) ./ 2)                         # corners of 90 degrees
            return fig
        end
        coarse, dense = figure(13), figure(100)
        @test curves(svg(dense; autosmooth = false)) == curves(cairo_svg(dense))
        # all 98 inner points of both curves are smooth, the stairs keep their corners
        @test curves(svg(dense)) >= curves(cairo_svg(dense)) + 2 * 98
        # the coarse curves turn by up to 58 degrees at some points, which stay corners
        straight, smooth, smoother = curves(svg(coarse; autosmooth = false)), curves(svg(coarse)), curves(svg(coarse; smoothing_angle = 60))
        @test straight < smooth < smoother
        @test smoother >= straight + 2 * 11
        @test AsymptoteMakie.SMOOTH_2D[] == 0
        # CairoMakie on its own is not changed
        @test curves(cairo_svg(dense)) == curves(svg(dense; autosmooth = false))
        # next to a 3D axis, in the overlay of HTML files
        xs = range(0, 2pi, 15)
        surface!(Axis3(dense[1, 2]), xs, xs, (x, y) -> sin(x))
        config(; kw...) = Makie.merge_screen_config(AsymptoteMakie.ScreenConfig, Dict{Symbol, Any}(kw))
        overlay(c) = AsymptoteMakie.with_smooth_2d(c) do
            String(AsymptoteMakie.render_overlay(dense.scene, dense, [content(dense[1, 2]).scene], MIME"image/svg+xml"()))
        end
        @test curves(overlay(config())) >= curves(overlay(config(; autosmooth = false))) + 2 * 98
        @test_throws ArgumentError config(; smoothing_angle = 200)
    end

    @testset "Reading images" begin
        # rows from bottom to top: red, green / blue, white
        data = UInt8[255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255]
        function ascii85(bytes)
            out = IOBuffer()
            for k in 1:4:length(bytes)
                value = foldl((v, b) -> 256v + b, Int.(bytes[k:(k + 3)]))
                value == 0 ? print(out, 'z') : join(out, Char(33 + d) for d in reverse(digits(value; base = 85, pad = 5)))
            end
            return String(take!(out))
        end
        eps = "%!PS\n/DeviceRGB setcolorspace\n/Width 2\n/Height 2\n/ASCII85Decode filter\n>>\nimage\n$(ascii85(data))~>\nshowpage\n"
        image = AsymptoteMakie.read_image(Vector{UInt8}(eps))
        @test image == [RGBf(0, 0, 1) RGBf(1, 1, 1); RGBf(1, 0, 0) RGBf(0, 1, 0)]
        @test_throws ErrorException AsymptoteMakie.read_image(Vector{UInt8}("%!PS\nshowpage\n"))
        @test AsymptoteMakie.decode_ascii85(b"9jqo^Bl") == b"Man i"[1:5]
        @test AsymptoteMakie.decode_ascii85(b"z") == zeros(UInt8, 4)
    end

    if ASY_WORKS
        @testset "Bitmaps and animations" begin
            # every window of Asymptote has to stay in the background
            dir = mktempdir()
            log, script = joinpath(dir, "log"), joinpath(dir, "asy")
            write(script, "#!/bin/sh\necho \"\$@\" >> '$log'\nexec '$ASY' \"\$@\"\n")
            chmod(script, 0o755)
            AsymptoteMakie.activate!(asy = Sys.iswindows() ? ASY : script)
            fig = Figure(size = (400, 200), backgroundcolor = :gray90)
            ax = Axis3(fig[1, 1]; perspectiveness = 1.0)
            meshscatter!(ax, Point3f(0); color = :red, shading = false, markersize = 0.5)
            lscene = LScene(fig[1, 2]; show_axis = false)
            meshscatter!(lscene, Point3f(0); color = :blue, shading = false)
            near(c, d) = all(f -> abs(f(c) - f(d)) < 0.02, (AsymptoteMakie.red, AsymptoteMakie.green, AsymptoteMakie.blue))
            pixel(image, p, scale) = image[round(Int, size(image, 1) - scale * p[2]), round(Int, scale * p[1])]
            center(scene) = minimum(scene.viewport[]) .+ widths(scene.viewport[]) ./ 2
            for scale in (1, 2)
                image = Makie.colorbuffer(fig; px_per_unit = scale)
                @test size(image) == (200scale, 400scale)
                @test near(pixel(image, center(ax.scene), scale), RGBf(1, 0, 0))
                @test near(pixel(image, center(lscene.scene), scale), RGBf(0, 0, 1))
                @test near(image[1, 1], RGBf(0.9, 0.9, 0.9))
            end
            # only a part of the figure
            @test all(abs.(size(Makie.colorbuffer(ax.scene; px_per_unit = 1)) .- reverse(widths(ax.scene.viewport[]))) .<= 2)
            # `record` only passes the scene of the figure
            Figure()
            @test AsymptoteMakie.find_figure(fig.scene) === fig
            for extension in ("mp4", "gif")
                @test filesize(record(a -> (ax.azimuth = a), fig, joinpath(dir, "a.$extension"), (0.1, 0.5))) > 0
            end
            calls = count(!contains("--version"), eachline(log))
            @test calls == 6 # one to find the shaders, two for each figure size and one for each video
            save(joinpath(dir, "a.pdf"), fig)
            @test Sys.iswindows() || all(l -> contains(l, "-iconify") || l == "--version", eachline(log))

            # shaders: a sphere with `overdraw` is visible through a larger one, and a point light only reaches one side
            lit = LScene(Figure(size = (200, 200))[1, 1]; show_axis = false, scenekw = (; lights = [AmbientLight(RGBf(0, 0, 0)), PointLight(RGBf(1, 1, 1), Vec3f(0, 0, 5))]))
            mesh!(lit, Sphere(Point3f(0), 1.0f0); color = :white)
            scatter!(lit, Point3f(0); color = :red, overdraw = true, markersize = 30)
            update_cam!(lit.scene, Vec3f(4, 0, 0), Vec3f(0), Vec3f(0, 0, 1))
            image = Makie.colorbuffer(lit.scene; px_per_unit = 1)
            # Asymptote loses a part of large bitmaps if there are more than 1024 materials
            fig = Figure(; size = (300, 300))
            image!(LScene(fig[1, 1]; show_axis = false), 0 .. 1, 0 .. 1, [RGBf(i / 50, j / 50, 0) for i in 1:50, j in 1:50])
            @test count(c -> near(c, RGBf(1, 1, 1)), Makie.colorbuffer(fig; px_per_unit = 8)[1000:1300, 1000:1300]) == 0
            # a scene with its own background
            fig = Figure(; size = (200, 200))
            dark = LScene(fig[1, 1]; show_axis = false, scenekw = (backgroundcolor = :black, clear = true))
            mesh!(dark, Sphere(Point3f(0), 1.0f0); color = :white)
            @test extrema(AsymptoteMakie.Colors.red, Makie.colorbuffer(fig; px_per_unit = 1)[60:140, 60:140])[2] > 0.5
            m, n = size(image) .÷ 2
            @test near(image[m, n], RGBf(1, 0, 0))
            @test red(image[m - 40, n]) > 0.5 && red(image[m + 40, n]) < 0.1

            @test_throws ErrorException save(joinpath(dir, "a.png"), fig; preamble = "syntax error")
            @test_throws ArgumentError record_pdf(identity, fig, joinpath(dir, "a.mp4"), 1:2)
            @test_throws ArgumentError record_pdf(identity, fig, joinpath(dir, "a.pdf"), 1:2; mode = :video)
            if !isnothing(Sys.which("pdflatex"))
                @test_throws ArgumentError record_pdf(io -> nothing, fig, joinpath(dir, "a.pdf"))
                path = record_pdf(a -> (ax.azimuth = a), fig, joinpath(dir, "pages.pdf"), (0.1, 0.5); mode = :pages)
                @test startswith(read(path, String), "%PDF")
                path = record_pdf(fig, joinpath(dir, "player.pdf")) do io
                    recordframe!(io)
                end
                @test startswith(read(path, String), "%PDF")
            end
        end
        @testset "Shading of vertex colors" begin
            # a mesh with the same color at each vertex looks like one with a single color
            shape = Makie.GeometryBasics.normal_mesh(Makie.GeometryBasics.Tessellation(Sphere(Point3f(0), 1.0f0), 24))
            color = RGBf(0.5, 0.6, 0.2)
            image(c; kw...) = Float64.(AsymptoteMakie.Colors.Gray.(Makie.colorbuffer(
                scene3d(ax -> mesh!(ax, shape; color = c, kw...)); backend = AsymptoteMakie, px_per_unit = 0.5)))
            for kw in ((;), (; diffuse = Vec3f(0.3)), (; shading = NoShading))
                single, several = image(color; kw...), image(fill(color, length(shape.position)); kw...)
                @test maximum(abs, single - several) < 0.03
                middle = several[(2end ÷ 5):(3end ÷ 5), (2end ÷ 5):(3end ÷ 5)] # only the sphere
                @test (maximum(middle) - minimum(middle) > 0.03) == !haskey(kw, :shading)
            end
        end
        @testset "Compressed HTML files" begin
            AsymptoteMakie.activate!(asy = ASY)
            xs = range(-2, 2, 12)
            fig = Figure(size = (400, 300))
            ax = Axis3(fig[1, 1]; perspectiveness = 0.3, title = "title")
            surface!(ax, xs, xs, [x * y for x in xs, y in xs]; label = "surface")
            meshscatter!(ax, [Point3f(x, 0, 1) for x in xs]; color = xs, markersize = 0.2)
            scatter!(ax, xs, xs, xs; color = xs)
            mesh!(ax, Rect3f(Point3f(0), Vec3f(1)); color = 1:24)
            lines!(ax, xs, sin.(xs), xs; color = xs)
            axislegend(ax)
            dir = mktempdir()
            small, large = joinpath(dir, "small.html"), joinpath(dir, "large.html")
            save(small, fig)
            save(large, fig; compress = false)
            @test filesize(small) < 0.5 * filesize(large)
            # lines without a width are invisible
            code(width) = (f = Figure(); lines!(Axis3(f[1, 1]), 1:3, 1:3, 1:3; linewidth = width, color = (:red, 0.5)); export_asymptote(joinpath(dir, "a.asy"), f); read(joinpath(dir, "a.asy"), String))
            @test occursin("opacity(0.5)", code(1)) && !occursin("opacity(0.5)", code(0))
            # the viewer gets the same objects in the same order
            node = Sys.which("node")
            if isnothing(node)
                @info "Compressed HTML files are only compared with uncompressed ones if Node.js is installed."
            else
                @test success(pipeline(`$node $(joinpath(@__DIR__, "compare_pages.js")) $large $small`; stdout, stderr))
            end
        end
        @testset "HTML animations" begin
            dir = mktempdir()
            log, script = joinpath(dir, "log"), joinpath(dir, "asy")
            write(script, "#!/bin/sh\necho \"\$@\" >> '$log'\nexec '$ASY' \"\$@\"\n")
            chmod(script, 0o755)
            AsymptoteMakie.activate!(asy = Sys.iswindows() ? ASY : script)
            # the line of general information, and the scripts of all frames
            function contents(html)
                lines = split(match(r"id=\"animation\">\n(.*?)</script>"s, html)[1], '\n'; keepempty = false)
                return first(lines), [inflate(parentmodule(AsymptoteMakie.base64encode).base64decode(l)) for l in lines[2:end]]
            end
            zoom(code) = parse(Float64, match(r",zoom:([^,]*),", code)[1])
            camera(code) = (m = match(r"camera:\[([^\]]*)\]", code); isnothing(m) ? nothing : reshape(parse.(Float64, split(m[1], ',')), 4, 4))

            fig = Figure(size = (400, 300))
            ax = Axis3(fig[1, 1]; title = "fixed")
            surface!(ax, 1:8, 1:8, [sin(x) * cos(y) for x in 1:8, y in 1:8])
            position = Observable(Point3f(3))
            # a true sphere is stored as such, while newer versions of Asymptote need 128 patches for an ellipsoid
            meshscatter!(ax, @lift([$position]); markersize = 0.3, transform_marker = false)
            animation = record_html(x -> (position[] = Point3f(x, 3, 1)), fig, (2, 3, 4, 2); framerate = 5, loop = false)
            @test animation isa AsymptoteMakie.HTMLAnimation
            info, codes = contents(animation.html)
            @test occursin("\"frames\":4", info) && occursin("\"framerate\":5.0", info) && occursin("\"loop\":false", info)
            @test length(codes) == 4 + 1 # the title is only stored once
            # what does not change is only stored in the first frame, and returning to a state needs nothing new
            @test length(codes[2]) < length(codes[1]) / 5 && length(codes[4]) < length(codes[2])
            @test all(c -> isnothing(camera(c)), codes[1:4]) && allequal(zoom.(codes[1:4]))
            if !Sys.iswindows()
                calls = filter(!=("--version"), readlines(log))
                @test length(calls) == 3 # equal frames are only drawn once
                @test all(contains("-noView -f html"), calls) # without any window
            end
            # like figures
            @test occursin("4 frames", repr(MIME("text/plain"), animation))
            @test startswith(repr(MIME("text/html"), animation), "<iframe")
            for mime in ("juliavscode/html", "application/vnd.julia-vscode.plotpane+html")
                @test showable(mime, animation)
                @test !occursin("window.top.asygl", sprint(show, MIME(mime), animation))
            end
            path = save(joinpath(dir, "a.html"), animation)
            @test read(path, String) == animation.html
            @test_throws ArgumentError save(joinpath(dir, "a.png"), animation)

            # moving cameras only move the objects
            for perspectiveness in (0.0, 0.5)
                ax.perspectiveness = perspectiveness
                record_html(a -> (ax.azimuth = a), fig, path, (0.2, 0.7); controls = false)
                html = read(path, String)
                @test !occursin("<button", html)
                _, codes = contents(html)
                K = camera(codes[2])
                @test camera(codes[1])[1:3, 1:3] ≈ I
                @test K[1:3, 1:3]' * K[1:3, 1:3] ≈ I atol = 1.0e-6
                @test acos(clamp((tr(K[1:3, 1:3]) - 1) / 2, -1, 1)) ≈ 0.5 atol = 1.0e-4
                @test length(codes[2]) < length(codes[1])
            end
            # Asymptote needs some space between the camera and everything else, the animation does not
            ax.perspectiveness = 1.0
            @test length(last(contents(record_html(identity, fig, 1:2).html))) == 3
            # seen from far away, the target has the same place and size
            info = only(AsymptoteMakie.select_scenes(fig.scene, fig, nothing))
            far = AsymptoteMakie.seen_from_afar(info, 10)
            @test AsymptoteMakie.to_pixel(far, info.lookat) ≈ AsymptoteMakie.to_pixel(info, info.lookat)
            @test AsymptoteMakie.view_frame(far)[4] ≈ AsymptoteMakie.view_frame(info)[4] rtol = 1.0e-3
            # several axes, and figures without any
            Axis3(fig[1, 2])
            ax2d = Axis(fig[2, 1:2])
            html = record_html(i -> (ax2d.title = "$i"), fig, 1:2).html
            @test count("class=\"scene\"", html) == 2 && length(last(contents(html))) == 2 * 2 + 2
            flat, _, plt = lines(1:3)
            html = record_html(i -> (plt.color = i), flat, (:red, :red, :blue)).html
            @test !occursin("webGLStart", html) && length(last(contents(html))) == 2

            @test_throws ArgumentError record_html(identity, fig, joinpath(dir, "a.mp4"), 1:2)
            @test_throws ArgumentError record_html(io -> nothing, fig)
            @test_throws ArgumentError record_html(i -> i == 2 && Axis3(fig[1, 3]), fig, 1:2)
            @test_throws ErrorException record_html(identity, fig, 1:2; preamble = "syntax error")
        end
        @testset "In a browser" begin
            AsymptoteMakie.activate!(asy = ASY)
            # all changes to the viewer fit to this version of Asymptote
            config(; kw...) = Makie.merge_screen_config(AsymptoteMakie.ScreenConfig, Dict{Symbol, Any}(kw))
            info = AsymptoteMakie.SceneInfo(LScene(Figure()[1, 1]).scene, nothing)
            html = String(AsymptoteMakie.run_asymptote(AsymptoteMakie.asymptote_code(info, config(), :html), config(), :html; patch = false))
            viewer = html[AsymptoteMakie.viewer_script(html)]
            names = AsymptoteMakie.viewer_names(viewer)
            @test issetequal(keys(names), string.(keys(AsymptoteMakie.VIEWER_NAMES)))
            for c in (config(), config(specular = 0.3)), (_, change) in pairs(merge(AsymptoteMakie.viewer_patches(c), AsymptoteMakie.ANIMATION_PATCHES))
                @test !isnothing(AsymptoteMakie.change_viewer(viewer, change, names))
            end
            @test !isnothing(AsymptoteMakie.image_shaders(config()))

            fig = Figure(size = (400, 300))
            ax = LScene(fig[1, 1]; show_axis = false)
            xs = range(-2, 2, 8)
            surface!(ax, xs, xs, [sin(x) * cos(y) for x in xs, y in xs]; label = "surface")
            mesh!(ax, Rect3f(Point3f(-1, -1, 1), Vec3f(1)); color = repeat([:red, :green, :blue], 8))
            position = Observable(Point3f(0, 0, 2))
            meshscatter!(ax, @lift([$position]); markersize = 0.5, color = :purple)
            axislegend(ax)
            if isempty(BROWSER)
                @info "HTML files are only opened if Chrome or Chromium is installed."
            else
                path = joinpath(mktempdir(), "a.html")
                save(path, fig)
                seen, errors = browse(read(path, String))
                @test isempty(errors)
                @test seen["colored"] > 0.05
                @test seen["drag"] > 0.1 && seen["reset"] < 0.01
                @test seen["hide"] > 0.1 && seen["show"] < 0.01
                seen, errors = browse(record_html(x -> (position[] = Point3f(x, 0, 2)), fig, (0, 1.5); autoplay = false).html)
                @test isempty(errors)
                @test seen["colored"] > 0.05
                @test seen["next"] > 0.02 && seen["back"] < 0.01
                @test seen["drag"] > 0.1 && seen["reset"] < 0.01
            end
        end
        @testset "Asymptote" begin
            AsymptoteMakie.activate!(asy = ASY)
            fig = Figure()
            ax = Axis3(fig[1, 1]; title = "100% _test_", zlabel = L"\frac{x}{y}")
            surface!(ax, 1:5, 1:5, rand(5, 5))
            wireframe!(ax, Rect3f(Point3f(1), Vec3f(1)))
            mesh!(ax, Rect3f(Point3f(1), Vec3f(1)); color = (:red, 0.5))
            lines!(ax, rand(Point3f, 5); linestyle = :dash, color = 1:5)
            path = joinpath(mktempdir(), "fig.html")
            save(path, fig)
            @test occursin("webGLStart", read(path, String))
            @test !occursin("src=&quot;https", read(path, String)) # works offline
            export_asymptote(path, fig; tolerance = 0.3)
            @test occursin("0.3*Math.hypot(", read(path, String))
            @test_throws ArgumentError export_asymptote(path, fig; tolerance = 0)
            @test startswith(repr(MIME("text/html"), fig), "<iframe")
            @testset "VS Code" begin
                pane(x, mime = "juliavscode/html") = sprint(show, MIME(mime), x)
                for mime in ("juliavscode/html", "application/vnd.julia-vscode.plotpane+html")
                    @test showable(mime, fig)
                    html = pane(fig, mime)
                    @test occursin("webGLStart", html)
                    @test !occursin("window.top.asygl", html) && count("window.top", html) == 2 # not accessible in VS Code
                end
                # figures without 3D content, also the empty one at the start of a script
                for flat in (Figure(), lines(1:3), Scene())
                    @test occursin("data:image/svg+xml", pane(flat))
                    @test !occursin("webGLStart", pane(flat))
                end
                # `display` uses the pane, with the given options
                pushdisplay(PlotPane())
                try
                    display(fig; tolerance = 0.3)
                    @test occursin("0.3*Math.hypot(", PANE[])
                    display(fig)
                    @test occursin("$(AsymptoteMakie.default_config().tolerance[])*Math.hypot(", PANE[]) # only for that call
                finally
                    popdisplay()
                end
            end
            @test occursin("id=\"overlay\"", read(path, String)) # the title
            ax.titlevisible = false
            save(path, fig)
            @test !occursin("id=\"overlay\"", read(path, String))
            @test occursin("roughness == 0.0", read(path, String))
            Colorbar(fig[1, 2])
            save(path, fig)
            @test occursin("id=\"overlay\"", read(path, String))
            @test filesize(export_asymptote(joinpath(mktempdir(), "fig.v3d"), fig)) > 0
            @test_throws ErrorException export_asymptote(path, fig; preamble = "syntax error")
            # needs the camera to move away, and one that does not
            for perspectiveness in (1.0, 0.5)
                ax.perspectiveness = perspectiveness
                @test filesize(export_asymptote(path, fig)) > 0
            end
            # several 3D axes: one viewer for each, and the 2D content only once
            surface!(Axis3(fig[2, 1]), 1:5, 1:5, rand(5, 5))
            save(path, fig)
            html = read(path, String)
            @test count("class=\"scene\"", html) == 2 && count("id=\"overlay\"", html) == 1
            @test_throws ErrorException export_asymptote(path, fig; preamble = "syntax error")
            @test_throws ArgumentError export_asymptote(joinpath(mktempdir(), "fig.v3d"), fig)
            for pdf_mode in (:prc, :v3d)
                pdf = export_asymptote(joinpath(mktempdir(), "fig.pdf"), fig; pdf_mode)
                @test filesize(pdf) > 0
            end
            # only V3D views that are not interactive are read-only
            @test AsymptoteMakie.default_config().interactive[]
            for (pdf_mode, interactive, flags) in ((:v3d, false, 68), (:v3d, true, 4), (:prc, false, 4))
                preamble = raw"texpreamble(\"\pdfobjcompresslevel=0 \");" # to find the flags in the file
                pdf = export_asymptote(joinpath(mktempdir(), "fig.pdf"), fig; pdf_mode, interactive, preamble)
                @test occursin(Regex("/Subtype */RichMedia\\s*/F $flags\\b"), read(pdf, String))
            end
        end
    else
        @info "No working Asymptote found, skipping the rendering tests. Set ASY to its path."
    end
end
