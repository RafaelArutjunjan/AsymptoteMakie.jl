# 3D in PDF documents

A PDF file from AsymptoteMakie can contain the **3D model itself**, not only a picture of it. In Adobe Reader, the figure can be rotated and
zoomed. This is exact: surfaces, spheres and lines are stored with their true shape, and
the depth and light are computed by the viewer for every view. CairoMakie writes 3D plots into PDF files as a flat drawing from one side. For papers,
reports and slides, this is often the main reason to use AsymptoteMakie, while the [HTML view](index.md) is more convenient in daily work.

```@setup pdf
using AsymptoteMakie, Main.Figures
```

```@example pdf
xs = range(-3, 3, 40)
fig = Figure(size = (600, 450))
ax = Axis3(fig[1, 1]; title = "3D in a PDF file", zlabel = L"f(x, y)")
plt = surface!(ax, xs, xs, (x, y) -> sin(x) * cos(y) + 0.3x)
meshscatter!(ax, [Point3f(-2, 1.5, 1.3)]; markersize = 0.4, color = :crimson)
Colorbar(fig[1, 2], plt)
pdf_figure(fig, "model") # hide
```

The image above is only the preview. Click it to download the PDF file, and open it in **Adobe Reader**. The colorbar, title and labels are vector
graphics, and only the 3D axes are interactive.

```julia
save("figure.pdf", fig)                      # 3D model in the PRC format
save("figure.pdf", fig; pdf_mode = :v3d)     # 3D model in the V3D format
```

## Which format to choose

- **For files that others will open, use PRC**, the default. It can be rotated in Adobe Reader, and shows an image everywhere else.
- **For your own work with a special viewer, use V3D** and Okular with a plugin, see [below](@ref "Viewing V3D files in Okular"). This is the best way to view
  3D figures in PDF files on Linux, where there is no current version of Adobe Reader.
- **For interactive figures without any special viewer**, use [HTML files](saving.md) instead.

| Viewer | `pdf_mode = :prc` (default) | `pdf_mode = :v3d` |
|---|---|---|
| Adobe Reader and Acrobat on Windows and macOS | can be rotated and zoomed, after 3D content was allowed | not supported |
| Okular with the V3D plugin | preview image, or can be rotated with the [fork](@ref "Viewing V3D files in Okular") | can be rotated and zoomed |
| Browsers and most other viewers | preview image | preview image with Asymptote 3.14 or newer, otherwise **empty space** instead of the 3D axes |

In all of them, everything that is not a 3D axis, such as titles, legends and colorbars, is shown as vector graphics.

The two formats also store different things:

| | PRC | V3D |
|---|---|---|
| Shape of surfaces | exact Bézier patches | exact Bézier patches |
| Colors of a `surface` | one color for each patch, the mean of its corners | smooth transitions between the points |
| Preview image | yes, with the resolution `render` | only with Asymptote 3.14 or newer |
| Rotation can be turned off | no | yes, with `interactive = false` |

With PRC, a surface with few points and a colormap can therefore look like a mosaic of patches once the 3D view is activated, although the
preview image is smooth. More points make this less visible. This is a limit of the format, see the
[manual of Asymptote](https://asymptote.sourceforge.io/doc/three.html), which calls PRC a legacy format. V3D files of small figures are much smaller if they have no preview image.

### Adobe Reader

Adobe Reader does not show 3D content at once, for security reasons. Click on the figure and allow 3D content for the document, or allow it
for all documents in the preferences under *Multimedia & 3D*. AsymptoteMakie is developed on Linux, where this could not be tested.

### Viewing V3D files in Okular

[Okular](https://okular.kde.org) can show V3D models inside of PDF files with the [V3D plugin](https://github.com/vectorgraphics/Okular-v3d-Plugins) of the Asymptote developers. The plugin
has to match the version of Okular.

The branch [`feature/dev` of this fork](https://github.com/RafaelArutjunjan/Okular-v3d-Plugins/tree/feature/dev) is recommended, which currently gives the best results outside of Adobe Reader. Compared with the original plugin, it

- draws smooth edges instead of jagged ones,
- rotates figures faster when they are zoomed in,
- fixes meshes that were drawn in black,
- also shows PRC models, so the default format can be rotated in Okular as well,
- respects `interactive = false`, which keeps the view fixed but still draws it sharply at every zoom,
- plays the animations of [`record_pdf`](@ref) more smoothly.

The branch has to be built from source, with the versions 25.12 and 26.04 of Okular. Its README describes the steps.

### Preview image

Browsers and most other viewers do not know 3D content. For PRC files, and V3D files from Asymptote 3.14 or newer, they show the **preview image**, which Asymptote draws with `render = 4` pixels per point
(576 dots per inch) by default. It is sharp, but a picture, and makes up most of the size of small files. A lower value of `render` makes them smaller.

!!! warning "Including the file in a LaTeX document"
    A PDF file with a 3D model keeps it when it is opened directly. If it is included in another document with `\includegraphics` or `\includepdf`,
    the 3D content is **dropped** and only the preview remains (tested with `pdflatex`). To get interactive 3D figures into a LaTeX document,
    use the LaTeX package that comes with Asymptote (`asymptote.sty`), or hand in the 3D PDF file as a separate file. This has not been tested with
    AsymptoteMakie yet.

## Limits of 3D in PDF

The viewers of PDF files have their own rules, so a few things work in HTML files and images only. They are listed under
[PDF and V3D files](@ref). The most important ones are that only ambient and directional lights are used, that `overdraw` has no effect, and that
meshes with several colors are always shaded.

Large figures are slow in Adobe Reader, too. A surface of 100 × 100 points is no problem, see the [file sizes](@ref "Files").
