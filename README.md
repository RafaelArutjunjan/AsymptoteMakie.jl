# AsymptoteMakie.jl

A [Makie](https://docs.makie.org) backend that saves 3D figures as smooth **geometry** instead of rasterized images or flat triangulations, using [Asymptote](https://asymptote.sourceforge.io). Surfaces in 3D become smooth Bézier patches and lines become smooth curves, so figures stay sharp at any zoom.

[![Documentation](https://img.shields.io/badge/docs-dev-blue.svg)](https://RafaelArutjunjan.github.io/AsymptoteMakie.jl/dev)

AsymptoteMakie is primarily designed to output two kinds of files:

- **PDF with embedded 3D model** (PRC or V3D): an exact 3D figure for papers, reports and slides, which can be rotated in Adobe Reader (PRC) or [Okular with a plugin](https://github.com/vectorgraphics/Okular-v3d-Plugins) (V3D). With PRC, pdf viewers without 3D functionality show a rasterized preview image instead. With V3D, they leave the 3D view empty, unless the file was written with Asymptote 3.14 or newer. See [which format to choose](https://RafaelArutjunjan.github.io/AsymptoteMakie.jl/dev/pdf/).
- **Interactive HTML**: a single file that can be rotated and zoomed in any browser, offline and without Julia. Better suited for everyday interactive work in IDEs.

## Why _another_ backend?

**Correct depth in vector output.** [CairoMakie](https://docs.makie.org/stable/explanations/backends/cairomakie) writes vector graphics, but draws one plot after the other, so objects that are partly in front of each other come out wrong. [GLMakie](https://docs.makie.org/stable/explanations/backends/glmakie) gets occlusion right, but only as pixels. AsymptoteMakie gets occlusion right _and_ keeps the vector geometry:

<p align="center"><img src="docs/src/assets/readme/rings.png" width="840" alt="Two linked rings in CairoMakie, GLMakie and AsymptoteMakie"></p>

**Smooth shapes from few points.** The other backends connect the points of a surface with flat triangles. AsymptoteMakie puts a smooth
surface through the same points (as an opinionated but optional default). Here is the top of a surface with only 13 × 13 points:

<p align="center"><img src="docs/src/assets/readme/peak-zoom.png" width="840" alt="The top of a coarse surface in CairoMakie, GLMakie and AsymptoteMakie"></p>

It should be stressed that [CairoMakie](https://docs.makie.org/stable/explanations/backends/cairomakie) is unable to represent smooth 2D Bézier patches and therefore fundamentally limited to discretizing surfaces into piecewise flat patches!

**Makie as usual.** Themes, fonts, LaTeX strings, lights, legends and colorbars look like in the other backends. AsymptoteMakie currently draws everything that is explicitly 2D, such as colorbars, legends and 2D axes through [CairoMakie](https://docs.makie.org/stable/explanations/backends/cairomakie) as vector graphics on top of the 3D view.

[GLMakie](https://docs.makie.org/stable/explanations/backends/glmakie) remains the better choice for very large data (i.e. numbers of vertices) and for volume rendering.

## Installation

Currently, the package is not registered, so install it via:

```julia
using Pkg
Pkg.add(url = "https://github.com/RafaelArutjunjan/AsymptoteMakie.jl")
```

[Asymptote](https://asymptote.sourceforge.io) must be installed separately (it comes with TeX Live; tested with versions 3.04, 3.09 and 3.16). If `asy`
is not on your `PATH`:

```julia
AsymptoteMakie.activate!(asy = "/path/to/asy")
```

Before version 3.12, Asymptote needs a window for bitmaps and PDF files. It stays minimized in the background.

## Output formats

| Extension | Content | Interactive |
|---|---|---|
| `.html` | WebGL page with the whole figure | in any browser |
| `.pdf` | 3D model (PRC with a preview image by default, or `pdf_mode = :v3d`); 2D parts as vector graphics | PRC in Adobe Reader, V3D in [Okular with a plugin](https://github.com/vectorgraphics/Okular-v3d-Plugins) |
| `.v3d`, `.asy` | Asymptote's 3D format and source code, with `export_asymptote` | with Asymptote |
| `.mp4`, `.gif`, `.webm`, `.mkv` | videos with `record` | no |
| `.png`, `.jpg` | bitmap, with `px_per_unit = 4` (4 pixels per unit of the figure size) | no |

Animations can also be written as HTML with `record_html`, which can be rotated while they play and in which everything can change, or as
PDF with `record_pdf`, for example for slides:

```julia
record_html(fig, "rotation.html", range(0, 2pi, 60); framerate = 20) do angle
    ax.azimuth = angle
end
```

In VS Code, figures are shown as interactive HTML in the plot pane. Figures without 3D axes are drawn through [CairoMakie](https://docs.makie.org/stable/explanations/backends/cairomakie) by AsymptoteMakie and can also be saved as `.svg` and `.eps`.

## Options

Options are passed to `save` or set for all figures with `AsymptoteMakie.activate!`. See `?AsymptoteMakie.ScreenConfig` for all of them.

| Option | Default | Meaning |
|---|---|---|
| `tolerance` | `0.4` | how far, in pixels, curves and surfaces in HTML files may deviate from their exact shape; lower it if you see corners |
| `autosmooth` | `true` | draw `lines` as smooth curves through their points, in 3D and in 2D axes |
| `smoothing_angle` | `20` | points where a line turns by more than this many degrees stay corners, so coarse data keeps its straight segments |
| `surface_mode` | `:bezier` | `:linear` for flat-sided patches that never overshoot the data |
| `pdf_mode` | `:prc` | 3D format in PDF files: `:prc` for Adobe Reader, `:v3d` for Okular with a plugin |
| `specular` | `0` | glossy highlights, for example `0.25`; `0` shades like Makie |
| `compress` | `true` | compress the content of HTML files, which are then about 3 to 30 times smaller and open faster |
| `controls` | `true` | reset button and clickable legend entries in HTML files |

## What works

| Makie | Asymptote |
|---|---|
| `surface` | bicubic Bézier patches with vertex colors |
| `mesh` | triangles with normals and vertex colors; a `Sphere`, `Cone` or `Cylinder` keeps its true shape |
| `meshscatter` | true spheres, cones and cylinders, or triangles for other markers |
| `lines`, `linesegments` | smooth Bézier tubes, including dashes and per-point colors; straight tubes |
| `scatter`, `text`, `textlabel` | all marker shapes, fonts, rich text and LaTeX, facing the viewer or fixed in space |
| `arrows2d`, `arrows3d`, `streamplot` | flat arrows that turn towards the viewer, true cylinders and cones, smooth stream lines |
| `contour` of 3D data, `volume` with `algorithm = :iso` | smooth Bézier patches |
| `heatmap`, `image`, `volumeslices`, `voxels`, textures | one polygon for each pixel or visible side |
| `Axis3`, `LScene` | any number per figure, each with its own camera; clipping at the axis limits and with `clip_planes` |
| `Colorbar`, `Legend`, `Axis` and other 2D blocks | drawn through [CairoMakie](https://docs.makie.org/stable/explanations/backends/cairomakie) on top of the 3D view; in HTML files, legend entries hide their plots |
| lights | all of Makie's lights except `EnvironmentLight` in HTML files and bitmaps; only ambient and directional light in PDF files or with `specular > 0` |

Recipes built from these work too. The [documentation](https://RafaelArutjunjan.github.io/AsymptoteMakie.jl/dev/plots/overview/) shows each plot type as an interactive figure next to its code.

## Limitations

- Everything in an HTML file is computed when it is written: there is no connection to Julia and no sliders except the time slider of animations.
- `volume` plots are only supported with the `:iso` algorithm.
- 2D content is rendered via [CairoMakie](https://docs.makie.org/stable/explanations/backends/cairomakie) and not exported through Asymptote. However, 2D content (lines in particular) also uses `autosmooth = true` by default.
- Smooth lines and surfaces are a guess between the given points and can overshoot next to sharp steps; use `surface_mode = :linear` or `autosmooth = false` where undesirable.
- Images and heatmaps are reduced to 100,000 pixels (`max_pixels`), and in PDF files to 900 colors, with a warning.
- Large figures are slow to write: about 15 seconds for a surface of 300 × 300 points.

The documentation describes all [differences to the other backends](https://RafaelArutjunjan.github.io/AsymptoteMakie.jl/dev/differences/) in detail.
