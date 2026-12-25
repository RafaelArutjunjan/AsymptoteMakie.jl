# AsymptoteMakie

AsymptoteMakie is a backend for [Makie](https://docs.makie.org) that writes 3D figures with
[Asymptote](https://asymptote.sourceforge.io). Where other backends save a picture from one side, it saves the
**3D geometry** of a figure. There are two main results:

- a single **HTML file** that can be rotated and zoomed in any browser, without Julia and without an internet connection, for everyday work;
- a **PDF file with an embedded 3D model** (PRC or V3D), for papers, reports and slides. In Adobe Reader it can be rotated, and the
  model is exact, which CairoMakie cannot do for 3D plots. See [3D in PDF documents](pdf.md).

!!! note "2D graphics are drawn by CairoMakie"
    AsymptoteMakie is for **3D axes** (`Axis3` and `LScene`). Everything else in a figure, such as 2D axes, titles, labels, legends and colorbars, is
    drawn by CairoMakie, and a figure without any 3D axis is saved by CairoMakie entirely. It looks exactly as it would with CairoMakie, including its
    limits. The only exception is that `lines` are smoothed like in 3D axes, see [Lines in 2D axes](@ref). The 2D parts of a figure with 3D axes
    are stored as vector graphics on top of the 3D view.

```@setup index
using AsymptoteMakie, Main.Figures
```

```@example index
using AsymptoteMakie

xs = range(-3, 3, 30)
fig = Figure(size = (700, 500))
ax = Axis3(fig[1, 1]; title = "Drag me", zlabel = L"f(x, y)")
plt = surface!(ax, xs, xs, (x, y) -> 2exp(-x^2 - y^2) * cos(2x); label = "surface")
ts = range(0, 4pi, 60)
lines!(ax, 2.5cos.(ts), 2.5sin.(ts), ts ./ 8 .+ 0.3; color = :crimson, linewidth = 4, label = "helix")
Colorbar(fig[1, 2], plt)
axislegend(ax)
fig
interactive(fig, "home"; index = true) # hide
```

All figures of this documentation that look like this one are interactive: click on them, then drag to rotate and scroll to zoom.
A click on an entry of the legend hides its plot.

## Why another backend?

- **Surfaces, spheres and lines are smooth at any zoom.** They are stored as Bézier patches and curves instead of triangles and
  straight segments.
- **Nearer objects hide those behind them, also in files that are not images.** CairoMakie writes vector graphics, but can only draw one plot
  on top of another.
- **The light is right.** Every pixel is shaded, with all light sources that GLMakie has except for `EnvironmentLight`.
- **Interactive and self-contained files**, both as HTML and as [PDF files with an embedded 3D model](pdf.md).

The page [Comparison with other backends](comparison.md) shows this side by side. GLMakie remains the better choice for interactive
work with Julia, for very large data and for volume rendering. See [When to use something else](@ref).

## Installation

The package is not registered yet:

```julia
using Pkg
Pkg.add(url = "https://github.com/RafaelArutjunjan/AsymptoteMakie.jl")
```

Asymptote must be installed separately. It is part of TeX Live and available from
[its website](https://asymptote.sourceforge.io). The package is tested with the versions 3.04 (TeX Live 2025), 3.09 (TeX Live 2026)
and 3.16. It changes the code of Asymptote's WebGL viewer, so a much newer version may not work. A warning or an error tells you if that is the case.

If `asy` is not on your `PATH`:

```julia
AsymptoteMakie.activate!(asy = "/path/to/asy")
```

## First steps

`using AsymptoteMakie` also loads Makie and makes this backend the active one. Everything else works as you know it from Makie:

```julia
using AsymptoteMakie

fig, ax, plt = surface(0:0.1:3, 0:0.1:3, (x, y) -> sin(x * y); axis = (type = Axis3,))

save("figure.html", fig)   # interactive
save("figure.pdf", fig)    # interactive in Adobe Reader
save("figure.png", fig)    # an ordinary image
```

In VS Code, figures appear in the plot pane, where they can be rotated. In notebooks, they appear below the cell. From the REPL,
`display(fig)` opens a browser.

If another backend is loaded as well, `AsymptoteMakie.activate!()` switches back to this one, and
`save("figure.html", fig; backend = AsymptoteMakie)` uses it for a single file.

Figures without 3D axes are drawn by CairoMakie (see above), so there is no need to switch backends for them.
