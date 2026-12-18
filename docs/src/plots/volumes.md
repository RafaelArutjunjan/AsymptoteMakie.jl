# Volumes, voxels and images

```@setup volumes
using AsymptoteMakie, Main.Figures
```

## contour of 3D data

Isosurfaces are smooth Bézier patches. Each has a single color, and its `alpha` is as transparent as for any other surface. GLMakie adds up the
opacity along the line of sight, so the same value looks more opaque there.

```@example volumes
potential(x, y, z) = 1 / hypot(x - 0.5, y, z) + 1 / hypot(x + 0.5, y, z)
r = range(-1.5, 1.5, 40)
fig = contour(
    -1.5 .. 1.5, -1.5 .. 1.5, -1.5 .. 1.5, [potential(x, y, z) for x in r, y in r, z in r];
    levels = [1.8, 2.5, 4.5], alpha = 0.35, colormap = :plasma, colorrange = (1.5, 5), axis = (type = Axis3, aspect = :data)
)
interactive(fig, "contour") # hide
```

## volume

Only `algorithm = :iso` is supported, for a single isosurface:

```@example volumes
r = range(-1, 1, 40)
cube = [x^2 + y^2 + z^2 for x in r, y in r, z in r]
fig = volume(-1 .. 1, -1 .. 1, -1 .. 1, cube; algorithm = :iso, isovalue = 1.7, isorange = 0.05, axis = (type = Axis3, aspect = :data))
interactive(fig, "volume") # hide
```

## volumeslices

```@example volumes
x, y, z = range(0, pi, 30), range(0, 2pi, 40), range(0, 3pi, 50)
vol = [cos(a) * sin(b) * sin(c) for a in x, b in y, c in z]
fig = volumeslices(x, y, z, vol; yz_index = 15, xz_index = 20, xy_index = 10, axis = (type = Axis3,))
interactive(fig, "volumeslices") # hide
```

## voxels

```@example volumes
chunk = [x^2 + y^2 + z^2 for x in -4:4, y in -4:4, z in -4:4]
fig = voxels(chunk; is_air = v -> v > 18, gap = 0.1, colormap = :viridis, axis = (type = Axis3, aspect = :data))
interactive(fig, "voxels") # hide
```

Voxels can have images on their sides. The images of this example are from [Kenney's Voxel Pack](https://www.kenney.nl/assets/voxel-pack).

```@example volumes
using FileIO
texture = load(Makie.assetpath("voxel_spritesheet.png"))
uvs = [Vec4f(x, x + 1 / 10, y, y + 1 / 9) for y in range(0, 1, 10)[1:(end - 1)] for x in range(0, 1, 11)[1:(end - 1)]]
# one image for each side: -x, -y, -z, +x, +y, +z
uv_map = Matrix{Vec4f}(undef, 4, 6)
uv_map[1, :] = uvs[[9, 9, 8, 9, 9, 8]]
uv_map[2, :] = uvs[[11, 11, 10, 11, 11, 10]]
uv_map[3, :] = uvs[[2, 2, 2, 2, 2, 18]]
uv_map[4, :] = uvs[[1, 1, 1, 1, 1, 1]]
chunk = UInt8[
    1 0 1; 0 0 0; 1 0 1;;;
    0 0 0; 0 0 0; 0 0 0;;;
    2 0 2; 0 0 0; 3 0 4;;;
]
fig = voxels(chunk; uvmap = uv_map, color = texture, axis = (type = LScene, show_axis = false))
interactive(fig, "voxel-images") # hide
```

## heatmap and image

Both lie in the plane ``z = 0``, and can be moved with `translate!` and `rotate!`. Every pixel is a rectangle, or a smooth transition with
`interpolate = true`.

```@example volumes
fig = Figure()
ax = LScene(fig[1, 1]; show_axis = false)
heatmap!(ax, 0 .. 2, 0 .. 2, [sin(x) * cos(y) for x in 0:0.3:6, y in 0:0.3:6])
# stands on the edge of the heatmap
cow = image!(ax, 0 .. 2, 0 .. 1.67, rotr90(load(Makie.assetpath("cow.png"))))
rotate!(cow, qrotation(Vec3f(1, 0, 0), pi / 2))
interactive(fig, "heatmap") # hide
```
