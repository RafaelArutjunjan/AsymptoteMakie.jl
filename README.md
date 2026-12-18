# AsymptoteMakie

A [Makie](https://docs.makie.org) backend that writes 3D figures with [Asymptote](https://asymptote.sourceforge.io).
Its main outputs are **interactive WebGL HTML** and **PDF files with an embedded 3D model** (PRC or V3D): `surface` plots become smooth Bézier patches and
spheres stay true spheres, so they remain smooth at any zoom.


```julia
using AsymptoteMakie

xs = range(-3, 3, 30)
fig, ax, plt = surface(xs, xs, (x, y) -> 2exp(-x^2 - y^2) * cos(2x); axis = (type = Axis3,))
save("figure.html", fig)   # also .pdf with interactive 3D content, .png and .jpg
export_asymptote("figure.asy", fig)   # also .v3d
```

Asymptote must be installed separately. If `asy` is not on your `PATH`:

```julia
AsymptoteMakie.activate!(asy = "/path/to/asy")
```

HTML files are self-contained and work offline. If you see small corners on curved shapes, lower the
tolerance (in pixels, default 0.5); raise it if a large figure rotates slowly:

```julia
save("figure.html", fig; tolerance = 0.1)
```

See `?AsymptoteMakie.ScreenConfig` for all options.

### Buttons and legends

In HTML files, drag to rotate and scroll to zoom. The button in the upper right corner, which appears when the mouse is over the
figure, resets the view. Click on an entry of a `Legend` to hide or show its plots. Use `controls = false` to turn both off.

## Fonts and themes

Figures look like in the other Makie backends. Themes, fonts, the colors and line widths of axes,
and the brightness of shaded objects are all taken from Makie. Text is drawn from the outlines of
the fonts that Makie uses, so any font that works in Makie works here, without LaTeX.

LaTeX strings use the font of MathTeXEngine, also without LaTeX. For example, for Fira Math:

```julia
fira = "/usr/local/texlive/2025/texmf-dist/fonts/opentype/public"
Makie.MathTeXEngine.set_texfont_family!(
    regular = "$fira/fira/FiraSans-Regular.otf", italic = "$fira/fira/FiraSans-Italic.otf",
    bold = "$fira/fira/FiraSans-Bold.otf", bolditalic = "$fira/fira/FiraSans-BoldItalic.otf",
    math = "$fira/firamath/FiraMath-Regular.otf",
)
set_theme!(fonts = (regular = "Fira Sans", bold = "Fira Sans Bold"))
```

### Axis labels

Labels are parallel to their axis. In HTML files, they stay so and remain readable while you rotate the
view. With `axis_labels = :embedded`, the x and y labels are fixed in space instead, as if painted next to
the axis. PDF and V3D files always use this, since their viewers cannot turn labels. A fixed angle, such as
`xlabelrotation = 0` in an `Axis3`, is also possible.

### Glossy look

By default, objects are shaded like in Makie. For shiny surfaces with more contrast, use Asymptote's own shading:

```julia
save("figure.html", fig; specular = 0.25)
AsymptoteMakie.activate!(specular = 0.25)   # for all figures
```

### Lights

HTML files and bitmaps support all light sources of Makie except `EnvironmentLight`, as well as `backlight` and `matcap`. Lights
that are fixed in space stay there while the view is rotated. PDF and V3D files and the glossy look only use directional and
ambient light, and show a warning for everything else.

### Size of HTML files

The content of HTML files is compressed and unpacked once when they are opened. Rotating the view is as fast as without
compression, and large files open faster. A surface of 300 × 300 points needs 5 MB instead of 60 MB. Use `compress = false` for
browsers from before 2023, or to read what Asymptote has written. Animations are always compressed.

### HTML animations

`record_html` writes an animation that can be rotated and zoomed while it is running. Everything can change: plots, colors,
axis limits, the camera, legends, colorbars and 2D axes.

```julia
phase = Observable(0.0)
xs = range(-3, 3, 30)
fig = Figure()
ax = Axis3(fig[1, 1])
surface!(ax, xs, xs, @lift([sin(x + $phase) * cos(y) for x in xs, y in xs]))

record_html(fig, "wave.html", range(0, 2pi, 60); framerate = 20) do t
    phase[] = t
end
```

Without a file name, the animation is returned instead, and VS Code shows it in the plot pane. Moving the mouse over the figure
shows a play button and a time slider. The file follows the camera of the animation until the view is rotated.
The button at the top right returns to it. Use `loop = false`, `autoplay = false` or `controls = false` to change this.

What stays the same is only stored once, so file sizes depend on how much changes. A surface of 30 × 30 points that changes in
60 frames needs about 5 MB in the file and 400 MB of memory in the browser. Surfaces are smooth, so they do not need many points.
For longer animations, the browser only keeps some of the frames and may play them more slowly.

### Bitmaps and animations

`save("figure.png", fig)` and `record` work as in the other backends. The resolution is set by `px_per_unit = 2`.
Asymptote needs a window to draw bitmaps and PDF files. It stays minimized in the background.

```julia
record(fig, "rotation.mp4", range(0, 2pi, 120)) do angle   # also .gif, .webm and .mkv
    ax.azimuth = angle
end
```

`record_pdf` writes an animation to a PDF file instead, for example for slides. All 2D content,
such as colorbars, legends and 2D axes, consists of vector graphics. The 3D axes of each frame, with their tick labels, are images:

```julia
record_pdf(fig, "rotation.pdf", range(0, 2pi, 60); framerate = 20) do angle
    ax.azimuth = angle
end
```

This file contains a player, which needs JavaScript as in Adobe Reader. With `mode = :pages`, every frame becomes a page,
for any viewer or for `\animategraphics` in LaTeX. Both need `pdflatex`.

### 2D figures

Figures without 3D axes are drawn by CairoMakie, so there is no need to switch backends. They can be saved as `.html`, `.pdf`,
`.svg`, `.eps`, `.png` and `.jpg`, and be recorded.

## What works

| Makie | Asymptote |
|---|---|
| `surface` | bicubic Bézier patches with vertex colors (`surface_mode = :linear` to turn off smoothing) |
| `mesh` | triangles with normals and vertex colors; a `Sphere`, `Cone` or `Cylinder` keeps its true shape |
| images and patterns as `color` of `mesh`, `meshscatter`, `surface` and `voxels` | one polygon for each pixel, with or without interpolation; sharp stripes for hatchings like `Pattern('/')` |
| `meshscatter` | true spheres, cones and cylinders, or triangles for other markers |
| `arrows3d` | true cylinders and cones |
| `arrows2d` | flat arrows of fixed size that turn towards the viewer, with any shape of tip, shaft and tail |
| `streamplot` | smooth lines with arrow heads, in 2D and 3D |
| `lines` | smooth Bézier tubes through the points, including dashes and per-point colors |
| `linesegments` | straight tubes |
| `scatter` | all marker shapes, letters, `BezierPath`s, distance fields and small images, with strokes, glow, rotation and any `markerspace` |
| `contour` of 3D data, `volume` with `algorithm = :iso` | smooth Bézier patches |
| `heatmap`, `image`, `volumeslices` | one rectangle for each pixel, with or without interpolation |
| `voxels` | the visible sides of the voxels, also with `gap` |
| `text` | outlines of the Makie fonts, always facing the viewer, or fixed in space with `markerspace = :data`; also rich text and LaTeX, with `strokewidth` |
| `textlabel` | text with a background of any shape, facing the viewer and in front of everything else |
| plots with another `space` than `:data`, like `text!(ax, 0.1, 0.9; space = :relative)` | drawn by CairoMakie at a fixed place on top of the 3D view (not in `.v3d` and `.asy`) |
| `overdraw`, `depth_shift` | in HTML files and bitmaps |
| `LScene`, `Axis3` | any number in HTML and PDF files and bitmaps, each with its own camera, and one in `.v3d` and `.asy` files; axes are redrawn in 3D so that they rotate with the data |
| `Colorbar`, `Legend`, `Label`, `Axis`, title of an `Axis3` | drawn by CairoMakie and placed on top of the 3D view (not in `.v3d` and `.asy`) |

Recipes built from these primitives work too.

### Clipping

Like in Makie, an `Axis3` only shows what is inside of its limits. Use `Axis3(...; clip = false)` to turn this off, or
`clip_planes` for other cuts:

```julia
surface(xs, xs, f; axis = (type = Axis3,), clip_planes = [Plane3f(Vec3f(1, 1, 0), 0f0)])
```

Surfaces, spheres, cylinders, cones and lines are cut into pieces that are still smooth, so edges stay sharp at any zoom.
Markers of `scatter`, texts, labels and voxels are shown or hidden as a whole.

## Limitations

- Colorbars, legends, other 2D blocks and plots in screen space are static: they do not rotate. Only legends react to the mouse.
  Plots that are not `visible` when the file is written cannot be shown later, and plots in 2D axes cannot be hidden.
  They are skipped in `.v3d` and `.asy` files, and when one of several 3D axes is picked with `axis`.
- In PDFs, a legend placed inside the 3D axis may be covered once the 3D view is activated.
- 3D axes cannot be saved as `.svg` or `.eps`. For `.v3d` and `.asy` files, use `export_asymptote`.
- Every frame of an animation takes about 0.2 to 0.5 seconds for each 3D axis. Its 3D content is not interactive in PDF files.
- `volume` with other algorithms than `:iso` is not supported. Use GLMakie for them.
- Everything in an HTML file is computed when it is written. Animations have a time slider, but there are no sliders for
  other parameters and no connection to Julia.
- In HTML animations, 3D axes cannot be added or removed. Everything has to be less than about nine times as far behind the
  first camera as its target is in front of it.
- In PDF, V3D and ASY files, other objects can hide a `textlabel`.
- Patterns lie on the screen in Makie. Here, they look the same in the initial view, but are then fixed to the object and
  rotate with it. Sides that were not visible at first can have distorted patterns. A `textlabel` has no patterns.
- Asymptote has no bitmaps. Images, textures and heatmaps with more than 100,000 pixels are reduced to this size (up to about 1 MB of HTML);
  change this with `max_pixels`. In PDF, V3D and ASY files, they have at most 900 different colors. A warning is shown
  whenever pixels or colors are lost.
- Isosurfaces go through the given data points. GLMakie shows them up to half a cell closer to the center, which is only
  visible for coarse data. Each level has a single color, and `isorange` is ignored, as isosurfaces are exact and have no thickness.
- Strokes of markers are centered on the outline, as in CairoMakie. In GLMakie, they are outside of it. Glow
  consists of 8 rings, and image markers are reduced to 32×32 pixels.
- Smooth `lines` are a guess based on the given points. Turns of more than 20 degrees are kept as sharp
  corners; change this angle with `smooth_lines`, or use `smooth_lines = 0` for straight segments.
- Smoothed surfaces can overshoot slightly next to sharp steps in the data.
- Between the vertices of a `mesh` or `surface`, colors are blended directly, not through the colormap as in GLMakie. This is only
  visible on coarse meshes.
- Both sides of a surface receive light. In GLMakie, its back is dark unless `backlight` is set.
- In PDF and V3D files, surfaces and meshes with `shading = false` and several colors are still shaded.
- If a label would be cut off in Makie, the 3D view becomes a bit smaller instead, except in bitmaps.
- Embedded axis labels appear mirrored when seen from behind.
- Streamplots in 3D have thousands of lines with Makie's default `gridsize = (32, 32, 32)`. This takes about
  15 seconds to write and rotates slowly. Use something like `gridsize = (10, 10, 10)`.
- In PDF and V3D files, the tips and tails of `arrows2d` are made of two crossed shapes because they cannot turn towards the
  viewer. They also keep their size there, while arrows that point towards the viewer shrink in HTML files, as in Makie.
  Use `arrows3d` for solid arrows that look right from every direction.
- Views with strong perspective (an `Axis3` with `perspectiveness` close to 1) are shown from further away, except in bitmaps.
- The axis of an `LScene` has fixed text sizes, and uses the text and line color of the theme instead of black.
- PDFs contain interactive 3D only for viewers that support it: Adobe Reader for `pdf_mode = :prc`,
  Asymptote's own viewers for `:v3d`. With `:v3d`, use `interactive = false` for a fixed view that is still drawn
  sharply at every zoom level. Viewers that ignore the `ReadOnly` flag of PDF annotations always let you rotate it.

## Tests

```bash
ASY=/path/to/asy julia --project -e 'using Pkg; Pkg.test()'
```
