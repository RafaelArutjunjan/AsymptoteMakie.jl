# Differences to other backends

Figures should look as you expect from Makie. This page lists what is different, and why. The most noticeable differences come first.

```@setup differences
using AsymptoteMakie, Main.Figures
import CairoMakie, GLMakie
```

## Shapes

These differences are about plots in 3D axes. Plots in 2D axes are drawn by CairoMakie. A `lines` plot in an `Axis` therefore has straight
segments between its points, and is not smoothed.

### Smooth surfaces can overshoot

A smooth surface through a sudden step swings a little beyond it on both sides, like every smooth curve through such points:

```@example differences
step() = surface(
    1:8, 1:8, [Float64(x > 4) for x in 1:8, y in 1:8];
    figure = (size = (450, 400),), axis = (type = Axis3,)
)
compare(step, "step") # hide
```

The surface always goes through the given points. Near the limits of an axis, it can reach a bit beyond them, so lines of the grid may shine through. For data with steps, use more points near them or `surface_mode = :linear`:

```@example differences
compare(step, "step-linear"; backends = (:AsymptoteMakie,), surface_mode = :linear) # hide
```

### Smooth lines are a guess

`lines` only gets points, so AsymptoteMakie has to decide whether they belong to a curve or a polygon. A turn of up to 20 degrees belongs to a curve, and everything else is a
corner. `smooth_lines` changes this angle, and `smooth_lines = 0` gives straight segments. From left to right, these polygons turn by 45, 24, and 15
degrees at each point. Only the last one becomes a circle:

```@example differences
function polygons()
    fig = Figure(size = (700, 260))
    ax = LScene(fig[1, 1]; show_axis = false)
    for (i, n) in enumerate((8, 15, 24))
        lines!(ax, [Point3f(cos(t) + 2.5i, 0, sin(t)) for t in range(0, 2pi, n + 1)]; linewidth = 4, color = Cycled(i))
    end
    cam3d!(ax.scene; center = false, fov = 20)
    update_cam!(ax.scene, Vec3f(5, -8, 0), Vec3f(5, 0, 0), Vec3f(0, 0, 1))
    return fig
end
interactive(polygons(), "polygons") # hide
```

### Isosurfaces have no thickness

`contour` of 3D data draws the exact surface for each level, with a single color, so `isorange` has no effect. In GLMakie, it is a layer whose outer side is
further out, see the [comparison](@ref "Isosurfaces"). `volume` with `algorithm = :iso` is up to half a cell closer to the center in GLMakie, which is
only visible for coarse data.

## Colors and light

### Both sides of a surface are lit

A surface has a front and a back, depending on the order of its points. In the other backends, the back only gets ambient light, unless `backlight` is set.
Here are two identical surfaces, with the order of the `x` values reversed in the one behind:

```@example differences
function sides()
    xs = range(-1, 1, 20)
    color = fill(RGBf(0.3, 0.5, 0.8), 20, 20)
    fig = Figure(size = (450, 400))
    ax = LScene(fig[1, 1]; show_axis = false)
    surface!(ax, reverse(xs), xs, (x, y) -> -x^2 - y^2; color)
    surface!(ax, xs .+ 2.2, xs, [-x^2 - y^2 for x in xs, y in xs]; color)
    return fig
end
compare(sides, "sides") # hide
```

### Colors between points

Between the points of a `mesh` or `surface`, the **colors** are mixed, as in CairoMakie. GLMakie mixes the **values** and then looks up the color, so more colors of
the colormap appear. This is only visible for coarse data. If it matters, use more points.

This is also why GLMakie looks different in the step example [above](@ref "Smooth surfaces can overshoot"): across the steep part it
passes through all the colors between purple and yellow, such as green, while CairoMakie and AsymptoteMakie mix purple and yellow directly. Neither is
wrong, but the result of GLMakie says more about the data in between.

```@example differences
function corners()
    fig = Figure(size = (450, 400))
    ax = LScene(fig[1, 1]; show_axis = false)
    points = Point3f[(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]
    mesh!(ax, points, [1 2 3; 3 4 1]; color = [0.0, 1.0, 0.0, 1.0], shading = NoShading)
    return fig
end
compare(corners, "corners") # hide
```

### Patterns

A `Pattern` lies on the screen in Makie. Here, it looks the same at first, but is fixed to the object and rotates with it. Sides that were not visible at first can have
distorted patterns.

### Images have a limited size

Asymptote has no bitmaps, so every pixel is a polygon. Images and heatmaps with more than `max_pixels = 100_000` pixels are reduced to this size. In PDF, V3D and ASY
files, they also have at most 900 different colors. A warning appears whenever something is lost.

## Axes, labels and markers

- **Axis labels** turn with their axis and stay readable while you rotate an HTML file. In PDF and V3D files, they are fixed in space, so they are mirrored when seen from
  behind. `axis_labels = :embedded` does the same in HTML files.
- **The axis of an `LScene`** is drawn as a box, which looks different from the grid in GLMakie. It has fixed text sizes, and uses the text and line color of the theme instead of black.
- **Labels that would be cut off** in Makie make the 3D view a bit smaller instead, except in images.
- **Strong perspective**: an `Axis3` with a `perspectiveness` close to 1 is shown from further away, except in images, as Asymptote cannot draw objects close to the camera.
- **Strokes of markers** are centered on their outline, as in CairoMakie. In GLMakie, they are outside of it.
- **Glow** consists of 8 rings, and markers made of images are reduced to 32 × 32 pixels.
- **Clipping** hides markers, texts and voxels as a whole instead of cutting them.

## Interaction

Everything in an HTML file is computed when it is written:

- There is no connection to Julia. `Slider`, `Button` and the like appear, but do nothing.
- Only 3D views and legends react to the mouse. Plots in 2D axes cannot be hidden with the legend.
- Plots that are not `visible` when the file is written cannot be shown later.
- 2D content, including plots with `space = :pixel` or `:relative`, does not move with the view.

## PDF and V3D files

Their viewers have their own rules, so some things only work in HTML files and images:

- Only ambient and directional light. `backlight` and `matcap` have no effect.
- `overdraw` and `depth_shift` have no effect, and other objects can hide a `textlabel`.
- Surfaces and meshes with several colors are always shaded, also with `shading = NoShading`.
- The tips of `arrows2d` consist of two crossed shapes.
- A legend inside of a 3D axis may be covered once the 3D view is activated.
- 3D axes cannot be saved as `.svg` or `.eps`.
