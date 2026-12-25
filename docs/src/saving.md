# Saving and animations

```@setup saving
using AsymptoteMakie, Main.Figures
cd(mktempdir())
```

## File formats

| File | Content | Can be rotated |
|---|---|---|
| `.html` | self-contained page with everything | in every browser |
| `.pdf` | 3D model in the PRC format, and an image of it for other viewers | in Adobe Reader |
| `.pdf` with `pdf_mode = :v3d` | 3D model in the V3D format, with an image for other viewers only since Asymptote 3.14 | in [Okular with a plugin](https://github.com/vectorgraphics/Okular-v3d-Plugins) |
| `.png`, `.jpg` | image | |
| `.svg`, `.eps` | vector graphics, only for figures without 3D axes | |
| `.v3d`, `.asy` with [`export_asymptote`](@ref) | one 3D axis without 2D content, for Asymptote | in Asymptote's viewer |

[Options](api.md) can be given for a single file or for all:

```julia
save("figure.html", fig; tolerance = 0.2)
AsymptoteMakie.activate!(tolerance = 0.2)
```

Asymptote draws images and PDF files with OpenGL. Before version 3.12, it needs a screen for this, where its window stays minimized. HTML files never need one.

### HTML files

They contain the viewer and can be opened without an internet connection. To show one in a web page, use an `iframe`:

```html
<iframe src="figure.html" width="600" height="450" style="border: none"></iframe>
```

Browsers only draw about 16 of them at once.

Curved shapes are split into triangles when the page is drawn, depending on the zoom. If you see corners, use a smaller `tolerance`.
If a large figure rotates slowly, use a larger one. The content is compressed. For browsers from before 2023, use `compress = false`.

### PDF files

See [3D in PDF documents](pdf.md) for an example and for what to expect from other viewers. Adobe Reader asks for permission before it shows 3D content. Other viewers show the image, whose resolution is set by `render`. Files with `pdf_mode = :v3d` have no such image. With
`pdf_mode = :v3d` and `interactive = false`, the view cannot be rotated, but is still drawn sharply at any zoom by viewers that support V3D.

## HTML animations

[`record_html`](@ref) works like `record`, but the result can be rotated while it is running. Everything can change: data, colors, limits, the
camera, and 2D content.

```@example saving
phase = Observable(0.0)
xs = range(-3, 3, 25)
fig = Figure(size = (600, 450))
ax = Axis3(fig[1, 1]; limits = (-3, 3, -3, 3, -1, 1))
surface!(ax, xs, xs, @lift([sin(x + $phase) * cos(y) for x in xs, y in xs]); colorrange = (-1, 1))

record_html(fig, "wave.html", range(0, 2pi, 31)[1:30]; framerate = 15) do t
    phase[] = t
end
animation(fig, "wave.html", "wave") # hide
```

Moving the mouse over it shows a play button and a slider. What does not change is stored only once. A surface with 30 × 30 points that changes in 60
frames needs about 5 MB in the file and 400 MB of memory in the browser.

The number of 3D axes cannot change, and there are no sliders for other parameters than time.

## Videos and PDF animations

`record` works as in the other backends, for `.mp4`, `.gif`, `.webm` and `.mkv`. Each frame takes about 1 to 2 seconds for each 3D axis with the default `px_per_unit = 4`, and about 0.2 to 0.5 seconds with `px_per_unit = 2`.

```julia
record(fig, "rotation.mp4", range(0, 2pi, 120)) do angle
    ax.azimuth = angle
end
```

[`record_pdf`](@ref) writes a PDF file that plays in Adobe Reader, for example for slides. The 3D axes of each frame are images, and everything in 2D is vector
graphics. With `mode = :pages`, every frame becomes a page, for other viewers or for `\animategraphics` in LaTeX. Both need `pdflatex`.

```julia
record_pdf(fig, "rotation.pdf", range(0, 2pi, 60); framerate = 20) do angle
    ax.azimuth = angle
end
```
