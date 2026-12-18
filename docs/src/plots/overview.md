# Overview

Recipes of Makie consist of a few basic plots. If those work, the recipe does too, also if it is your own. This is how AsymptoteMakie draws
them in 3D axes (`Axis3` and `LScene`):

| Makie | Drawn as |
|---|---|
| [`surface`](surfaces.md) | smooth Bézier patches |
| [`wireframe`, `contour3d`](surfaces.md) | lines |
| [`mesh`, `poly`, `band`](meshes.md) | triangles with smooth shading; a `Sphere`, `Cylinder` or `Cone` keeps its shape |
| [`meshscatter`](meshes.md) | true spheres, cylinders and cones, or triangles |
| [`lines`, `linesegments`](lines.md) | smooth or straight tubes, also dashed |
| [`scatter`](lines.md) | flat markers that face the viewer |
| [`text`, `textlabel`](lines.md) | outlines of the fonts |
| [`arrows3d`, `arrows2d`](fields.md) | true cylinders and cones, or flat arrows that turn towards the viewer |
| [`streamplot`](fields.md) | smooth lines with arrow heads |
| [`contour` of 3D data, `volume` with `:iso`](volumes.md) | smooth Bézier patches |
| [`volumeslices`, `heatmap`, `image`](volumes.md) | a rectangle for each pixel |
| [`voxels`](volumes.md) | the visible sides of the cubes |
| [`Colorbar`, `Legend`, `Label`, `Axis`](axes.md) | vector graphics by CairoMakie, on top of the 3D view |

Every plot on these pages can also be saved as a PDF file with an embedded 3D model, see [3D in PDF documents](@ref). Many examples on these pages are based on the [documentation of Makie](https://docs.makie.org), which also describes all attributes.

Not supported are `volume` with other algorithms than `:iso`, and `EnvironmentLight`. A warning appears whenever something is skipped.

## 2D figures

Plots in an `Axis` are drawn by CairoMakie, so all of them work. They can be next to 3D axes:

```@setup overview
using AsymptoteMakie, Main.Figures
```

```@example overview
xs = range(-3, 3, 40)
f(x, y) = sin(x) * cos(y)
fig = Figure(size = (800, 400))
surface!(Axis3(fig[1, 1]; title = "Axis3"), xs, xs, f)
ax = Axis(fig[1, 2]; title = "Axis", aspect = DataAspect())
contourf!(ax, xs, xs, f)
fig
interactive(fig, "two-axes") # hide
```
