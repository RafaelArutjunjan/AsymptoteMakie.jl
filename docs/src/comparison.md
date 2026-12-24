# Comparison with other backends

Every image on this page was drawn from the same code with each backend when the documentation was built. The images of AsymptoteMakie are
interactive: click on them to rotate.

```@setup compare
using AsymptoteMakie, Main.Figures
import CairoMakie, GLMakie
```

| | CairoMakie | GLMakie | AsymptoteMakie |
|---|---|---|---|
| Result | vector graphics, images | window, images | interactive 3D files, images |
| Objects hide each other | one plot on top of another | yes | yes |
| `surface` | triangles | triangles | smooth Bézier patches |
| Spheres, cylinders, cones | triangles | triangles | true shape |
| `lines` | straight segments | straight segments | smooth curves |
| Light is computed | at each vertex | at each pixel | at each pixel |
| Light sources | directional and ambient | all | all except `EnvironmentLight`; only directional and ambient in PDF files or with `specular > 0` |
| Interactive without Julia | no | no | yes: HTML, and [3D models in PDF](pdf.md) |
| 3D model in a PDF document | no, only a flat drawing | no | yes (PRC or V3D) |
| Reacts to `Observable`s | no | yes | no, but [animations](@ref "HTML animations") |
| `volume` | no | yes | only `:iso` |
| 2D figures | yes | yes | yes, by CairoMakie |

## Objects that hide each other

CairoMakie draws one plot after the other. Within a plot, it sorts the triangles by distance, but the last plot is always on top of the
others. Two linked rings are therefore impossible: each of them has to be in front of the other one somewhere.

```@example compare
function rings()
    us, vs = range(0, 2pi, 48), range(0, 2pi, 24)
    x = [(1 + 0.35cos(v)) * cos(u) for u in us, v in vs]
    y = [(1 + 0.35cos(v)) * sin(u) for u in us, v in vs]
    z = [0.35sin(v) for u in us, v in vs]
    fig = Figure(size = (450, 400))
    ax = LScene(fig[1, 1]; show_axis = false)
    surface!(ax, x .- 0.5, y, z; color = fill(RGBf(0.85, 0.3, 0.2), 48, 24))
    surface!(ax, x .+ 0.5, -z, y; color = fill(RGBf(0.2, 0.45, 0.8), 48, 24))
    return fig
end
compare(rings, "rings") # hide
```

The same happens when surfaces intersect, or when lines and points are partly behind something:

```@example compare
function intersection()
    xs = range(-1, 1, 20)
    fig = Figure(size = (450, 400))
    ax = Axis3(fig[1, 1])
    surface!(ax, xs, xs, (x, y) -> x * y; colormap = :viridis)
    surface!(ax, xs, xs, (x, y) -> 0.3 - 0.6x^2 - 0.3y; colormap = :magma)
    lines!(ax, [Point3f(0.6cos(t), 0.6sin(t), t / 7 - 0.9) for t in range(0, 4pi, 60)]; color = :red, linewidth = 5)
    return fig
end
compare(intersection, "intersection") # hide
```

GLMakie draws this correctly of course, but only as a rasterized image.

## Smooth surfaces

Makie gets the values of a surface on a grid. The other backends connect them with flat triangles. The shading hides this in the middle of a
surface, but not at its edges. AsymptoteMakie puts a smooth surface through the same points. Here is a surface with only 13 × 13 points. The
second row shows a part of it, drawn again with a higher resolution.

```@example compare
function peak()
    xs = range(-3, 3, 13)
    return surface(
        xs, xs, (x, y) -> 2exp(-x^2 - y^2) + 0.5cos(x) * sin(y);
        figure = (size = (450, 400),), axis = (type = Axis3,)
    )
end
compare(peak, "peak"; zoom = (0.36, 0.15, 0.25)) # hide
```

This means that you need fewer points for a smooth figure. What happens between the points is of course a guess, which is good for smooth
data and less good for jumps. See [Smooth surfaces can overshoot](@ref).

## Round shapes

A `Sphere`, `Cylinder` or `Cone` stays what it is. This also applies to `meshscatter` and `arrows3d`.

```@example compare
function ball()
    fig = Figure(size = (450, 400))
    mesh!(LScene(fig[1, 1]; show_axis = false), Sphere(Point3f(0), 1.0f0); color = :orange)
    return fig
end
compare(ball, "ball"; zoom = (0.24, 0.2, 0.2)) # hide
```

## Smooth lines

A helix with 21 points for each turn. AsymptoteMakie connects them with a smooth curve.

```@example compare
function helix()
    ts = 0:0.3:13
    return lines(
        cos.(ts), sin.(ts), ts;
        color = ts, linewidth = 8, figure = (size = (450, 400),), axis = (type = Axis3,)
    )
end
compare(helix, "helix"; zoom = (0.18, 0.5, 0.22)) # hide
```

## Transparent objects

CairoMakie draws a mesh as many separate triangles, whose edges become visible if they are transparent. GLMakie and AsymptoteMakie
mix the colors of everything behind a pixel. GLMakie uses an approximation for this that does not depend on the order of the objects. In
AsymptoteMakie, nearer colors are mixed on top of those behind them, so you can see where the spheres intersect.

```@example compare
function transparent()
    fig = Figure(size = (450, 400))
    ax = LScene(fig[1, 1]; show_axis = false)
    for (i, color) in enumerate((:red, :green, :blue))
        center = 0.6Point3f(cos(2pi * i / 3), sin(2pi * i / 3), 0)
        mesh!(ax, Sphere(center, 1.0f0); color = (color, 0.4), transparency = true)
    end
    return fig
end
compare(transparent, "transparent") # hide
```

## Light

CairoMakie knows ambient and directional light. In GLMakie and AsymptoteMakie, light can also come from a point in the scene, here from an orange
lamp at the back and a blue one on the left. CairoMakie ignores them, and draws the floor over the spheres:

```@example compare
function lamps()
    lights = [
        AmbientLight(RGBf(0.1, 0.1, 0.1)),
        PointLight(RGBf(0.8, 0.45, 0.15), Point3f(-1.5, -1.5, 1)),
        PointLight(RGBf(0.15, 0.4, 0.9), Point3f(1.5, -1.5, 1)),
    ]
    fig = Figure(size = (450, 400), backgroundcolor = :black)
    ax = LScene(fig[1, 1]; show_axis = false, scenekw = (; lights))
    mesh!(ax, Rect3f(Point3f(-2, -2, -0.1), Vec3f(4, 4, 0.1)); color = :white)
    meshscatter!(ax, [Point3f(x, y, 0.3) for x in -1:1 for y in -1:1]; markersize = 0.3, color = :white)
    return fig
end
compare(lamps, "lamps") # hide
```

## Isosurfaces

CairoMakie cannot draw the contours of 3D data. The blue circle here has a radius of 1, which is also the radius of the outer contour of
``\sqrt{x^2+y^2+z^2}``, seen from above. With AsymptoteMakie, they have the same size.

```@example compare
function level()
    r = range(-1.5, 1.5, 60)
    fig = Figure(size = (450, 400))
    ax = LScene(fig[1, 1]; show_axis = false)
    contour!(ax, -1.5 .. 1.5, -1.5 .. 1.5, -1.5 .. 1.5, [hypot(x, y, z) for x in r, y in r, z in r]; levels = [0.5, 1.0], alpha = 1)
    lines!(ax, [Point3f(cos(t), sin(t), 0) for t in range(0, 2pi, 60)]; color = :blue, linewidth = 4, overdraw = true)
    cam3d!(ax.scene; center = false, fov = 20)
    update_cam!(ax.scene, Vec3f(0, 0, 10), Vec3f(0), Vec3f(0, 1, 0))
    return fig
end
compare(level, "level"; backends = (:GLMakie, :AsymptoteMakie)) # hide
```

GLMakie draws a contour as a layer around the level, whose thickness is set by `isorange`. Its outer side is therefore a bit further out, here by about 5%. `volume` with `algorithm = :iso` does not have this difference.

## Files

This is what the surface from above needs in different files, for different numbers of points:

```@example compare
using Markdown # hide
function sizes(n) # hide
    xs = range(-3, 3, n) # hide
    return mktempdir() do dir # hide
        map((("a.pdf", CairoMakie), ("b.png", GLMakie), ("c.html", AsymptoteMakie), ("d.pdf", AsymptoteMakie))) do (name, backend) # hide
            fig, _ = surface(xs, xs, (x, y) -> 2exp(-x^2 - y^2) + 0.5cos(x) * sin(y); figure = (size = (450, 400),), axis = (type = Axis3,)) # hide
            save(joinpath(dir, name), fig; backend) # hide
            x = filesize(joinpath(dir, name)) / 1000 # hide
            x < 1000 ? "$(round(Int, x)) kB" : "$(round(x / 1000; digits = 1)) MB" # hide
        end # hide
    end # hide
end # hide
Markdown.parse(join([ # hide
    "| Points | CairoMakie, PDF | GLMakie, PNG | AsymptoteMakie, HTML | AsymptoteMakie, PDF |", "|---|---|---|---|---|", # hide
    ("| $n × $n | " * join(sizes(n), " | ") * " |" for n in (13, 30, 100))..., # hide
], "\n")) # hide
```

- **CairoMakie** writes every triangle as a separate vector graphic. This is sharp at any zoom, but always seen from the same side.
- **GLMakie** writes an image with a fixed resolution.
- **AsymptoteMakie** writes the 3D objects themselves. In HTML files, the browser draws them again for every view.

!!! note "PDF files and vector graphics"
    The 3D content of a PDF file from AsymptoteMakie is only visible in viewers that support it, such as Adobe Reader. With the default
    `pdf_mode = :prc`, all others show an **image** of the 3D axes, with 576 dots per inch by default (see `render` in the [options](api.md)). Titles, colorbars, legends and 2D axes are always
    vector graphics. If you need a 3D plot as vector graphics for every viewer, or an SVG file, use CairoMakie and accept its limits from above.

## When to use something else

- **Interactive work with Julia**: GLMakie and WGLMakie update at once when data changes. AsymptoteMakie computes a whole figure first, which takes
  about 0.3 seconds for small ones and 15 seconds for a surface with 300 × 300 points.
- **Large data**: 50,000 scatter points take about 2 seconds for each frame while rotating. GLMakie has no problem with them.
- **Volume rendering**: only isosurfaces are supported.
- **Vector graphics of simple 3D plots**: CairoMakie is fine as long as plots do not cover each other.
