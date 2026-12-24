using CairoMakie, DelimitedFiles
D = ARGS[1]
xy = readdlm(joinpath(D, "map_xy.csv"), ',', Int); xz = readdlm(joinpath(D, "map_xz.csv"), ',', Int)
n = size(xy, 1); L = 48.0                        # box in kpc
ax_kpc = range(-L/2 + L/2n, L/2 - L/2n, length=n)
lvls = 6:13
cmap = cgrad(:viridis, length(lvls), categorical=true)
fig = Figure(size=(820, 1000))
a1 = Axis(fig[1, 1], aspect=DataAspect(), title="Finest level along the line of sight, face-on",
          xlabel="x [kpc]", ylabel="y [kpc]")
heatmap!(a1, ax_kpc, ax_kpc, Float64.(xy), colormap=cmap, colorrange=(5.5, 13.5))
zc = findall(z -> abs(z) <= 4, ax_kpc)
a2 = Axis(fig[2, 1], aspect=DataAspect(), title="Edge-on, |z| ≤ 4 kpc",
          xlabel="x [kpc]", ylabel="z [kpc]")
hm = heatmap!(a2, ax_kpc, ax_kpc[zc], Float64.(xz[:, zc]), colormap=cmap, colorrange=(5.5, 13.5))
Colorbar(fig[1:2, 2], hm, ticks=(collect(lvls), ["$l ($(l == 13 ? 5.9 : round(Int, 48000/2^l)) pc)" for l in lvls]),
         label="level (cell size)")
rowsize!(fig.layout, 2, Auto(0.22))
save(ARGS[2], fig, px_per_unit=1.4)
