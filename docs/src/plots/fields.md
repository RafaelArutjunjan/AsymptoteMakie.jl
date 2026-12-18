# Arrows and streamlines

```@setup fields
using AsymptoteMakie, Main.Figures
```

## arrows3d

Tails are true cylinders and tips true cones:

```@example fields
using LinearAlgebra
ps = [Point3f(x, y, z) for x in -4:2:4 for y in -4:2:4 for z in -4:2:4]
ns = map(p -> 0.4 * Vec3f(p[2], p[3], p[1]), ps)
fig = arrows3d(
    ps, ns;
    color = norm.(ns), align = :center, shaftradius = 0.1, tipradius = 0.25, tiplength = 0.5, axis = (type = Axis3,)
)
interactive(fig, "arrows3d") # hide
```

## arrows2d

These arrows are flat and turn towards the viewer. Their width is given in pixels.

```@example fields
xs = range(-2, 2, 8)
ps = [Point3f(x, y, sin(x) * cos(y)) for x in xs for y in xs]
ns = [0.4normalize(Vec3f(-sin(x) * cos(y) / 2, cos(x) * sin(y) / 2, 1)) for x in xs for y in xs]
fig = Figure()
ax = Axis3(fig[1, 1]; aspect = :data)
surface!(ax, range(-2, 2, 30), range(-2, 2, 30), (x, y) -> sin(x) * cos(y))
arrows2d!(ax, ps, ns; color = :crimson)
interactive(fig, "arrows2d") # hide
```

In PDF files, they are made of two crossed shapes, as nothing can turn towards the viewer there. Use `arrows3d` for those.

## streamplot

```@example fields
flow(p) = Point3f(-p[2], p[1], 0.4 - 0.3p[3])
fig = Figure()
ax = Axis3(fig[1, 1])
streamplot!(ax, flow, -1 .. 1, -1 .. 1, -1 .. 1; gridsize = (7, 7, 7), colormap = :plasma, linewidth = 2, arrow_size = 0.06)
interactive(fig, "streamplot") # hide
```

Makie's default for 3D is `gridsize = (32, 32, 32)`. This leads to thousands of lines, takes about 15 seconds to write and rotates slowly, so use
a smaller one.
