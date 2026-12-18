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

## PRC and V3D

| | `pdf_mode = :prc` (default) | `pdf_mode = :v3d` |
|---|---|---|
| Viewer | Adobe Reader and Acrobat | only viewers that support V3D, such as Asymptote's own |
| Surfaces | exact Bézier patches | exact Bézier patches |
| Size | larger | about a quarter of it |
| Preview for other viewers | image of the 3D axes | image of the 3D axes |

PRC is the format that Adobe's viewers know, so it is the right choice for documents that others will open. V3D is Asymptote's own format. It is more
compact and also written by `export_asymptote("figure.v3d", fig)`.

## What other viewers show

Browsers and most other PDF viewers do not know 3D content. They show the **preview image**, which Asymptote draws with `render = 4` pixels per point
(576 dots per inch) by default. It is sharp, but a picture. Everything that is not a 3D axis, such as titles, legends and colorbars, is vector graphics in any case.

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
