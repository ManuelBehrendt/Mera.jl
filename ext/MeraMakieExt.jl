module MeraMakieExt

# Makie rendering for the composable report system. Loaded automatically when a Makie backend
# is present (`using CairoMakie` / `GLMakie` / `WGLMakie`) — declared as a weak dependency on
# `Makie` + an extension in Project.toml. Provides:
#
#   render(report, :plot; ncols=2)      → a Makie Figure with one panel per drawable card
#   render(report, :file; mode=:dir)    → uses _save_card_pngs to write one PNG per card
#
# Recipes per result-card kind use only the plain-data payload contract (see report.jl):
#   :map     data=(z, extent, pixsize)          → heatmap
#   :phase   data=(H, xedges, yedges)           → heatmap
#   :profile data=(x, y, count)                 → line
#   :sfr     data=(t, sfr)                       → stairs
#   :scalar  (not drawn — shown as text in the ascii dashboard)

using Mera
using Makie

# Loading Makie invalidates much of Mera's precompiled code (Makie adds methods to Base functions
# that Mera's code calls), so the first map of a session with Makie took 15-25 s instead of 0.1 s.
# Running the first steps again here stores a copy that is valid with Makie loaded.
Mera.PrecompileTools.@compile_workload begin
    try
        Mera._first_steps_workload()
    catch
    end
    try
        empty!(Mera._HINT_SHOWN)
    catch
    end
end

# the edges of the pixels of a map with the extent (xmin, xmax, ymin, ymax)
_pixel_edges(ex, z) = range(ex[1], ex[2], length=Base.size(z, 1) + 1), range(ex[3], ex[4], length=Base.size(z, 2) + 1)

# log10 heatmap that never throws on an all-NaN / all-non-positive field: maps positive values to
# log10 and supplies an explicit finite colorrange when nothing is finite (Makie's automatic
# colorrange errors on an all-NaN array — e.g. an empty selection or a degenerate coarse read).
function _loghm!(ax, xs, ys, A; colormap)
    L = map(v -> (isfinite(v) && v > 0) ? log10(v) : NaN, A)
    fin = filter(isfinite, vec(L))
    if isempty(fin)
        cr = (0.0, 1.0)
    else
        lo, hi = minimum(fin), maximum(fin)
        # At most 8 decades below the maximum: an RT photon density reaches 1e-45 in the dark, which
        # would spread the colours over 45 decades. Lower values take the lowest colour.
        lo = max(lo, hi - 8)
        # A uniform map (uniform initial conditions) varies only by rounding, which gives Makie a
        # zero-width range once it converts to Float32, or a colour bar of noise. Below 1e-4 dex
        # (0.02 %) show it as uniform: one dex centred on the value.
        if hi - lo < 1e-4
            mid = (lo + hi) / 2
            lo, hi = mid - 0.5, mid + 0.5
        end
        cr = (lo, hi)
    end
    Makie.heatmap!(ax, xs, ys, L; colormap, colorrange=cr)
end

# A map of a card, and whether it shows log10 of the values. A quantity with negative values (a
# velocity, a potential) is drawn as it is, with two colours that meet at zero if both signs occur.
function _draw_map!(ax, extent, z; colormap)
    xs, ys = _pixel_edges(extent, z)
    lo, hi = extrema(filter(isfinite, vec(z)); init=(Inf, -Inf))
    lo >= 0 && hi > 0 && return _loghm!(ax, xs, ys, z; colormap), true
    if lo < 0 < hi
        hi = max(-lo, hi); lo = -hi; colormap = :vik
    elseif lo >= hi                                            # one value, or none at all
        lo, hi = isfinite(lo) ? (lo - 0.5, lo + 0.5) : (0.0, 1.0)
    end
    return Makie.heatmap!(ax, xs, ys, z; colormap, colorrange=(lo, hi)), false
end

# a unit for an axis label: Mera's :standard is the code unit, so say that
_ulabel(u) = Mera._unit_label(u)

# true when a map varies only by rounding (below 1e-4 dex), the same test `_loghm!` uses
function _isuniform(A)
    v = [log10(x) for x in A if isfinite(x) && x > 0]
    return !isempty(v) && maximum(v) - minimum(v) < 1e-4
end

# draw one card into a grid position (creates its own Axis); returns the Axis or nothing
function _draw_card!(pos, c::Mera.ReportResultCard)
    m = c.meta
    if c.kind === :map
        lu = get(m, :length_unit, "kpc")                             # of the extent (card_compute)
        ax = Makie.Axis(pos[1, 1]; title=Mera._card_title(c), xlabel="x [$lu]", ylabel="y [$lu]", aspect=Makie.DataAspect())
        hm, islog = _draw_map!(ax, c.data.extent, c.data.z; colormap=Mera._seq_cmap(m.var))
        Makie.Colorbar(pos[1, 2], hm; label=(islog ? "log₁₀ " : "") * Mera._axis_label(m.var, m.unit))
        return ax
    elseif c.kind === :phase
        xe = c.data.xedges; ye = c.data.yedges; H = c.data.H
        logx = all(>(0), xe); logy = all(>(0), ye)               # log axes for positive (log-spaced) bins
        ax = Makie.Axis(pos[1, 1]; title=Mera._card_title(c), xlabel=Mera._axis_label(m.xvar, m.xunit),
                        ylabel=Mera._axis_label(m.yvar, m.yunit),
                        xscale = logx ? log10 : identity, yscale = logy ? log10 : identity)
        # roma (Crameri): many hues to tell the gas phases apart, perceptually uniform, colorblind-safe
        tot = sum(x -> isfinite(x) ? x : 0.0, H)                    # shares of the total weight
        hm = _loghm!(ax, xe, ye, tot > 0 ? H ./ tot : H; colormap=:roma)
        w = get(m, :weight, :none)
        Makie.Colorbar(pos[1, 2], hm; label=w === :none ? "log₁₀ count fraction" : "log₁₀ $(w) fraction")
        return ax
    elseif c.kind === :profile
        x = c.data.x; y = c.data.y
        ys = get(m, :yscale, :auto)
        pos_y = [v for v in y if isfinite(v) && v > 0]
        wide = !isempty(pos_y) && length(pos_y) == count(isfinite, y) &&        # all-positive…
               (maximum(pos_y) / minimum(pos_y) > 30)                            # …spanning ≳1.5 decades
        uselog = ys in (:log, :log10) || (ys === :auto && wide)
        ax = Makie.Axis(pos; title=Mera._card_title(c), xlabel=Mera._axis_label(m.xvar, m.xunit),
                        ylabel=m.yvar === nothing ? "count" : Mera._axis_label(m.yvar, m.unit),
                        yscale = uselog ? log10 : identity)
        # empty bins are NaN; join the bins that hold cells rather than break the line at every gap
        # (with more bins than cells across, every other bin is empty and nothing would be drawn)
        keep = isfinite.(y) .& (uselog ? (y .> 0) : trues(length(y)))
        Makie.lines!(ax, x[keep], y[keep])
        # a profile that is uniform up to rounding: centre the axis on the value (one dex on a log
        # axis, ±5 % on a linear one) instead of zooming into the rounding noise
        fy = filter(v -> isfinite(v) && (!uselog || v > 0), y)
        if !isempty(fy)
            lo, hi = extrema(fy); mid = (lo + hi) / 2
            if hi - lo <= 1e-4 * max(abs(mid), floatmin())
                Makie.ylims!(ax, uselog ? (mid / sqrt(10), mid * sqrt(10)) :
                                 mid == 0 ? (-1.0, 1.0) : (mid - 0.05 * abs(mid), mid + 0.05 * abs(mid)))
            end
        end
        return ax
    elseif c.kind === :sfr
        ax = Makie.Axis(pos; title=Mera._card_title(c), xlabel="t [Myr]", ylabel="SFR [$(_ulabel(m.unit))]")
        isempty(c.data.t) || Makie.stairs!(ax, c.data.t, c.data.sfr; step=:center)
        return ax
    end
    return nothing
end

_drawable(r::Mera.QuickReport) =
    [c for c in r.cards if !(c.func in (:skipped, :error)) && c.kind !== :scalar]

# render(report, :plot; ncols=2, size=…) → Figure
function Mera._plot_report(r::Mera.QuickReport; ncols::Int=2, size=nothing)
    cards = _drawable(r)
    isempty(cards) && error("render(report, :plot): no drawable cards (only scalars / skipped / errored).")
    nrows = cld(length(cards), ncols)
    cw, ch = 380, 330                                            # compact per-cell width/height
    sz = size === nothing ? (ncols * cw, nrows * ch) : size      # adapt to the card count
    fig = Makie.Figure(; size=sz, figure_padding=8)
    for (i, c) in enumerate(cards)
        row = cld(i, ncols); col = mod1(i, ncols)
        _draw_card!(fig[row, col], c)
    end
    Makie.rowgap!(fig.layout, 6); Makie.colgap!(fig.layout, 6)   # pack cells tightly
    return fig
end

# per-card PNGs for render(report, :file; mode=:dir)
function Mera._save_card_pngs(r::Mera.QuickReport, dir::AbstractString)
    files = String[]
    for c in _drawable(r)
        fig = Makie.Figure(; size=(560, 460))
        _draw_card!(fig[1, 1], c)
        f = joinpath(dir, "$(c.label).png")
        Makie.save(f, fig); push!(files, f)
    end
    return files
end

# ---- quicklookplot: the first-look dashboard --------------------------------------------
# Gas Σ along z, x, y + stellar / dark-matter Σ when particles are
# present · ρ–T phase diagram · a text census (cells, particles, masses, SFR, ranges). Panels fill a
# 3-column grid in order, so the dashboard grows with the components actually in the output. Each panel
# uses a meaningful perceptually-uniform colormap (see `Mera._QL_CMAP`); pass `colormap=` to override.
# Lengths, masses and densities are shown in the units `quicklook` picked for the run (`summary.units`).
function Mera._plot_quicklook(q::Mera.QuickLookResult; size=nothing, colormap=nothing)
    q.maps === nothing && error("quicklookplot: no maps to plot (header-only call, or no datatypes " *
                                "produced a map). Call quicklook(output) with at least one of " *
                                "datatypes = [:hydro,:stars,:dm].")
    cmapof(k) = colormap === nothing ? get(Mera._QL_CMAP, k, :viridis) : colormap   # per-component, unless overridden
    s = q.summary
    nf = Mera._qnum
    m = q.maps
    u = get(s, :units, nothing)
    u === nothing && (u = Mera._display_units(q.info))
    lenunit = u.length[2]
    lenfac = getfield(q.info.scale, u.length[1])                     # code length → the shown unit
    # Panels are named by the line of sight, not by "face-on" / "edge-on". Those describe a disc
    # seen from a particular angle and mean nothing for a blast wave, a cluster or a turbulent box,
    # which is most of what a first look is pointed at.
    xy, yz, xz = ("x", "y"), ("y", "z"), ("x", "z")
    lbl = Dict(:z => ("Gas Σ (along z)", xy...), :x => ("Gas Σ (along x)", yz...),
               :y => ("Gas Σ (along y)", xz...),
               :stars => ("Stars Σ (along z)", xy...), :stars_x => ("Stars Σ (along x)", yz...),
               :stars_y => ("Stars Σ (along y)", xz...),
               :dm => ("Dark matter Σ (along z)", xy...), :dm_x => ("Dark matter Σ (along x)", yz...),
               :dm_y => ("Dark matter Σ (along y)", xz...),
               :bmag => ("|B| (along z)", xy...), :xHII => ("ionised fraction (along z)", xy...))
    # gas of one density everywhere (a static test medium) gives the same flat map along every axis:
    # draw it once and say so, rather than spend three panels on one colour
    gaskeys = [k for k in (:z, :x, :y) if haskey(m, k)]
    flatgas = length(gaskeys) > 1 && all(k -> _isuniform(m[k].maps[:sd]), gaskeys)
    flatgas && (lbl[gaskeys[1]] = ("Gas Σ (uniform along every axis)", lbl[gaskeys[1]][2:3]...))
    specs = Any[]
    for k in (:z, :x, :y, :stars, :stars_x, :stars_y, :dm, :dm_x, :dm_y, :bmag, :xHII)
        flatgas && k in gaskeys[2:end] && continue
        haskey(m, k) && push!(specs, (m[k], lbl[k]..., k))
    end
    havephase = q.phase !== nothing
    npanels = length(specs) + (havephase ? 1 : 0) + 1                # + census
    ncols   = min(3, max(1, npanels)); nrows = cld(npanels, ncols)
    sz = size === nothing ? (ncols * 380, 96 + nrows * 330) : size   # roomy, adaptive to content
    fig = Makie.Figure(; size=sz, fontsize=13, figure_padding=(16, 12, 10, 16),
                       backgroundcolor=:white)
    tag = q.sampled ? "  [coarse ≤ lvl $(q.lmax_used)]" : ""
    Makie.Label(fig[0, 1:ncols], "Mera quicklook — output $(s.output)$(tag)";
                fontsize=19, font=:bold, color=(:black, 0.85), padding=(0, 0, 8, 2))
    gpos(i) = (cld(i, ncols), mod1(i, ncols))                        # row-major fill of a tight grid

    AX = (titlesize=13, titlefont=:regular, titlegap=4,
          xlabelsize=11, ylabelsize=11, xticklabelsize=9, yticklabelsize=9,
          xgridvisible=false, ygridvisible=false,
          xticks=Makie.LinearTicks(4), yticks=Makie.LinearTicks(4))
    cb(pos, h; label) = Makie.Colorbar(pos, h; label, width=11, labelsize=10,
                                       ticklabelsize=9, ticksize=3)
    cblabel(key) = key === :bmag ? "log₁₀ ⟨|B|⟩ [$(u.bfield[2])]" :
                   key === :xHII ? "log₁₀ ⟨xHII⟩" : "log₁₀ Σ [$(u.sigma[2])]"

    for (i, (proj, title, hx, vx, key)) in enumerate(specs)
        r, c = gpos(i)
        mapkey = key in (:bmag, :xHII) ? key : :sd      # |B| and xHII panels project themselves
        mp = proj.maps[mapkey]; ex = proj.extent .* lenfac
        ax = Makie.Axis(fig[r, c][1, 1]; title=title, xlabel="$hx [$lenunit]", ylabel="$vx [$lenunit]",
                        aspect=Makie.DataAspect(), AX...)
        hm = _loghm!(ax, _pixel_edges(ex, mp)..., mp; colormap=cmapof(key))
        sp = get(s, :sink_pos_code, nothing)                          # sinks, as open circles
        if sp !== nothing && !isempty(sp.x)
            o = get(s, :map_center_code, nothing)                     # maps rolled in a periodic box:
            Lb = q.info.boxlen                                        # positions from that centre
            wrap(a, i) = o === nothing ? a : mod.(a .- o[i] .+ Lb / 2, Lb) .- Lb / 2
            px, py, pz = wrap(sp.x, 1), wrap(sp.y, 2), wrap(sp.z, 3)
            h, v = key in (:x, :stars_x, :dm_x) ? (py, pz) :
                   key in (:y, :stars_y, :dm_y) ? (px, pz) : (px, py)
            Makie.scatter!(ax, h .* lenfac, v .* lenfac; marker=:circle,
                           color=:transparent, strokecolor=:white, strokewidth=1.5, markersize=12)
        end
        cb(fig[r, c][1, 2], hm; label=cblabel(key))
    end
    if havephase
        r, c = gpos(length(specs) + 1); ph = q.phase
        ax2 = Makie.Axis(fig[r, c][1, 1]; title="ρ–T phase",
                         xlabel="$(u.density[3]) [$(u.density[2])]", ylabel="T [K]",
                         xscale=log10, yscale=log10, titlesize=13, titlegap=4,
                         xlabelsize=11, ylabelsize=11, xticklabelsize=9, yticklabelsize=9,
                         xgridvisible=true, ygridvisible=true,
                         xgridcolor=(:gray, 0.12), ygridcolor=(:gray, 0.12))
        tot = sum(x -> isfinite(x) ? x : 0.0, ph.H)                 # show the share of the gas mass
        hm2 = _loghm!(ax2, ph.xedges, ph.yedges, tot > 0 ? ph.H ./ tot : ph.H; colormap=cmapof(:phase))
        cb(fig[r, c][1, 2], hm2; label="log₁₀ mass fraction")
    end

    # text census (not a bar plot) — adapts to which components were read; kept short per line so it
    # never overflows the panel, and rendered in a light "info card" for a cleaner look.
    rt, ct = gpos(npanels); L = String[]
    inmass(v) = nf(v * u.mass[3])
    gasp = get(s, :ngas_particles, 0)                 # gas read as particles (GADGET, AREPO)
    if get(s, :gas_mass_Msol, nothing) !== nothing && gasp == 0
        push!(L, "CELLS"); push!(L, "  $(s.ncells) read" * (q.sampled ? "  (coarse)" : "  (full)"))
    end
    if get(s, :npart, 0) > 0
        get(s, :gas_mass_Msol, nothing) !== nothing && gasp == 0 && push!(L, "")
        push!(L, "PARTICLES")
        push!(L, "  total  $(s.npart)")
        gasp > 0 && push!(L, "  gas    $(gasp)")
        push!(L, "  stars  $(s.nstars)"); push!(L, "  DM     $(s.ndm)")
        get(s, :ntracers, 0) > 0 && push!(L, "  tracer $(s.ntracers)")
        get(s, :particle_subsample, 1.0) < 1.0 && push!(L, "  ⚠ ×$(round(1/s.particle_subsample, digits=1)) subsample")
    end
    push!(L, ""); push!(L, "MASS [$(u.mass[2])]")
    get(s, :gas_mass_Msol, nothing) !== nothing && push!(L, "  gas    $(inmass(s.gas_mass_Msol))")   # exact (mass-conserving)
    if get(s, :stellar_mass_Msol, nothing) !== nothing
        s.nstars > 0 && push!(L, "  stars  $(inmass(s.stellar_mass_Msol))")
        s.ndm > 0 && push!(L, "  DM     $(inmass(s.dm_mass_Msol))")
        if get(s, :nstars, 0) > 0 && get(s, :sfr10, nothing) !== nothing
            push!(L, ""); push!(L, "SFR [M⊙/yr]")
            push!(L, "  10 Myr   $(nf(s.sfr10))"); push!(L, "  100 Myr  $(nf(s.sfr100))")
        end
    end
    if get(s, :nH_range, nothing) !== nothing
        push!(L, ""); push!(L, "RANGES" * (q.sampled ? " (smoothed)" : ""))
        d = u.density
        push!(L, "  $(rpad(d[3], 4))$(nf(s.nH_range[1] * d[4]))…$(nf(s.nH_range[2] * d[4])) $(d[2])")
        push!(L, "  T   $(nf(s.T_range_K[1]))…$(nf(s.T_range_K[2])) K")
    end
    if get(s, :ionised_fraction, nothing) !== nothing          # RT run
        push!(L, ""); push!(L, "IONISED")
        push!(L, "  $(nf(100 * s.ionised_fraction)) % of the gas mass")
    end
    if get(s, :bmag_range_muG, nothing) !== nothing            # MHD run
        b = u.bfield
        push!(L, ""); push!(L, "MAGNETIC")
        push!(L, "  |B|  $(nf(s.bmag_range_muG[1] * b[3]))…$(nf(s.bmag_range_muG[2] * b[3])) $(b[2])")
        push!(L, "  β    $(nf(s.beta_range[1]))…$(nf(s.beta_range[2]))")
    end
    if get(s, :sink_count, 0) > 0
        push!(L, ""); push!(L, "SINKS (○ on the maps)")
        push!(L, "  number $(s.sink_count)")
        push!(L, "  mass   $(inmass(s.sink_mass_Msol)) $(u.mass[2])")
    end
    axt = Makie.Axis(fig[rt, ct]; title="census", titlesize=13, titlegap=4,
                     backgroundcolor=(:gray, 0.05))
    Makie.hidedecorations!(axt); Makie.hidespines!(axt)
    Makie.text!(axt, 0.04, 0.97; text=join(L, "\n"), align=(:left, :top), space=:relative,
                font="DejaVu Sans Mono", fontsize=11, color=(:black, 0.8))
    Makie.xlims!(axt, 0, 1); Makie.ylims!(axt, 0, 1)

    Makie.colgap!(fig.layout, 16); Makie.rowgap!(fig.layout, 14)
    return fig
end

# ---- fluxmapplot -------------------------------------------------------------------------
# flux lives in the git-ignored src/dev on the maintainer's machine and is absent from the
# public package, so FluxMapType may not exist. Defining a method on a type that is not
# there fails at extension load and would take the whole Makie extension down with it.
if isdefined(Mera, :FluxMapType)
    function Mera._plot_fluxmap(fm::Mera.FluxMapType; size=(640, 460), colormap=nothing, clip::Real=0.95)
        fig = Makie.Figure(; size=size)
        xc = (fm.xedges[1:end-1] .+ fm.xedges[2:end]) ./ 2
        yc = (fm.yedges[1:end-1] .+ fm.yedges[2:end]) ./ 2
        ylab = fm.surface === :sphere ? "cos θ" : "z"
        ax = Makie.Axis(fig[1, 1]; title="flux map [$(fm.surface), $(fm.quantity)]",
                        xlabel="φ [deg]", ylabel=ylab)
        if fm.quantity === :vr
            # symmetric diverging range clipped at the `clip` percentile of |v⊥| so a few extreme cells
            # don't wash out the bulk inflow/outflow contrast (default 95th, exposed as a kwarg).
            a = sort!(filter(x -> isfinite(x) && x != 0, abs.(vec(fm.map))))
            m = isempty(a) ? 1.0 : a[clamp(round(Int, clamp(clip, 0.5, 1.0)*length(a)), 1, length(a))]
            cmap = colormap === nothing ? :vik : colormap     # perceptually-uniform diverging, colorblind-safe
            hm = Makie.heatmap!(ax, xc, yc, fm.map; colormap=cmap, colorrange=(-m, m))
            Makie.Colorbar(fig[1, 2], hm; label="mean v⊥ [km/s]  (blue = inflow, red-brown = outflow)")
        else
            cmap = colormap === nothing ? :viridis : colormap
            hm = Makie.heatmap!(ax, xc, yc, fm.map; colormap=cmap)
            Makie.Colorbar(fig[1, 2], hm; label="Ṁ per bin [$(fm.unit)]")
        end
        return fig
    end

end

# ---- clumpplot: catalog overlay (COM markers sized by mass) ------------------------------
# Where the clumps lie on a map, in the unit `pu` of the catalog. An off-axis map has axes of its own,
# with the middle of its box ranges at zero; any other map is taken as a view along z.
function _clump_places(cat, proj, pu)
    com = [collect(Float64, c.com) for c in cat.clumps]
    (proj === nothing || isempty(proj.los)) && return getindex.(com, 1), getindex.(com, 2)
    middle = [proj.ranges[i] + proj.ranges[i+1] for i in (1, 3, 5)] ./ 2 .* proj.boxlen .* getunit(proj.info, pu)
    along(axis) = [sum((p .- middle) .* axis) for p in com]
    return along(proj.cam_right), along(proj.up)
end

function Mera._plot_clumps(cat::Mera.ClumpCatalog; background=nothing, sizeby::Symbol=:mass,
                           colormap=:viridis, max_markersize::Real=28, size=(640, 560))
    m = cat.meta; pu = get(m, :pos_unit, :kpc)
    cx, cy = _clump_places(cat, background, pu)
    mass = [Float64(c.mass) for c in cat.clumps]
    szval = sizeby === :radius ? [Float64(c.radius) for c in cat.clumps] :
            sizeby === :n_members ? [Float64(c.n_members) for c in cat.clumps] : mass
    smax = maximum(szval); ms = 6 .+ (max_markersize - 6) .* sqrt.(szval ./ (smax > 0 ? smax : 1))
    fig = Makie.Figure(; size=size, fontsize=13)
    ax = Makie.Axis(fig[1, 1]; title="ClumpCatalog — $(cat.nclumps) clumps", xlabel="x [$(pu)]",
                    ylabel="y [$(pu)]", aspect=Makie.DataAspect())
    if background !== nothing                                    # overlay on a projection (e.g. Σ)
        bg = first(values(background.maps))
        _loghm!(ax, _pixel_edges(getextent(background, pu), bg)..., bg; colormap=:binary)
    end
    sc = Makie.scatter!(ax, cx, cy; markersize=ms, color=log10.(mass), colormap=colormap,
                        strokewidth=0.5, strokecolor=:black)
    Makie.Colorbar(fig[1, 2], sc; label="log₁₀ clump mass [$(get(m,:mass_unit,:Msol))]", width=10)
    return fig
end

# ---- massfunctionplot: differential or cumulative clump mass function --------------------
function Mera._plot_massfunction(cat::Mera.ClumpCatalog; cumulative::Bool=false, nbins::Int=20, size=(560, 460))
    x, y = Mera.clump_massfunction(cat; nbins=nbins, scale=:log, cumulative=cumulative)
    mu = get(cat.meta, :mass_unit, :Msol)
    fig = Makie.Figure(; size=size, fontsize=13)
    ax = Makie.Axis(fig[1, 1]; title="Clump mass function ($(cat.nclumps) clumps)",
                    xlabel="clump mass [$(mu)]", ylabel=cumulative ? "N(≥M)" : "dN per bin",
                    xscale=log10, yscale=log10)
    keep = (x .> 0) .& (y .> 0)
    any(keep) && Makie.scatterlines!(ax, x[keep], Float64.(y[keep]))
    return fig
end

# ── I/O benchmark plotting (Mera.plot_results) ───────────────────────────────────────────────
# Visualise a run_benchmark(...) result. Moved in-package (was a hand-shipped io_performance_plots.jl
# users had to download) so the workflow is just `using Mera, CairoMakie; plot_results(run_benchmark(p))`.
function _io_plot_iops!(ax, samples, stats)
    tc = sort(collect(keys(samples)))
    μ  = [Mera.mean(samples[t]) for t in tc]
    σ  = [stats[t][2] for t in tc]; ci = [stats[t][3] for t in tc]
    Makie.errorbars!(ax, tc, μ, σ, color=:gray, linewidth=2, label="Std dev")
    Makie.errorbars!(ax, tc, μ, ci, color=:red, linewidth=6, label="95% CI")
    Makie.scatter!(ax, tc, μ, color=:black, markersize=10, label="Mean IOPS")
    Makie.lines!(ax, tc, μ[1] .* tc, color=:blue, linestyle=:dash, label="Ideal linear")
    Makie.axislegend(ax, position=:rt)
    ax.xlabel = "Threads"; ax.ylabel = "IOPS"; ax.title = "IOPS Scaling"
end

function _io_plot_throughput!(ax, samples; bins=30)
    tc  = sort(collect(keys(samples))); allv = vcat(values(samples)...)
    edges = range(minimum(allv), maximum(allv), length=bins+1)
    palette = Makie.resample_cmap(:tab10, max(length(tc), 2))
    for (i, t) in enumerate(tc)
        h    = Mera.fit(Mera.Histogram, samples[t], edges; closed=:right)
        dens = h.weights ./ (sum(h.weights) * step(edges))
        Makie.stairs!(ax, edges[1:end-1], dens; color=palette[i], linewidth=3, label="Threads: $t")
    end
    Makie.axislegend(ax, position=:rt)
    ax.xlabel = "Throughput (MB/s)"; ax.ylabel = "PDF"; ax.title = "Throughput Distribution"
end

function _io_plot_openclose!(ax, samples, stats, unit, factor)
    tc  = sort(collect(keys(samples)))
    μ   = [Mera.mean(samples[t])*factor   for t in tc]
    med = [Mera.median(samples[t])*factor for t in tc]
    ci  = [stats[t][3]*factor for t in tc]
    Makie.errorbars!(ax, tc, μ, ci, color=:red, linewidth=6, label="95% CI")
    Makie.scatter!(ax, tc, μ,   color=:black,  markersize=10, label="Mean")
    Makie.scatter!(ax, tc, med, color=:orange, marker=:diamond, markersize=10, label="Median")
    Makie.axislegend(ax, position=:rt)
    ax.xlabel = "Threads"; ax.ylabel = "Open/Close Time ($unit)"; ax.title = "File Open/Close vs Threads"
end

function Mera._plot_io_benchmark(res::Mera.IOBenchmark; bins=30)
    fig = Makie.Figure(size=(1200, 800), fontsize=12)
    _io_plot_iops!(Makie.Axis(fig[1, 1]), res.iops.samples, res.iops.stats)
    _io_plot_throughput!(Makie.Axis(fig[1, 2]), res.throughput.samples; bins=bins)
    _io_plot_openclose!(Makie.Axis(fig[2, 1:2]), res.openclose.samples, res.openclose.stats,
                        res.openclose.unit, res.openclose.factor)
    Makie.Label(fig[0, :], "File I/O Benchmark Results", fontsize=16, font=:bold)
    Makie.Label(fig[3, :], "Runs: $(res.runs)  Total time: $(Mera.fmt_time(res.total_elapsed))",
                fontsize=10, color=:gray)
    return fig
end


# ---- gridoverlay!: draw AMR cell boundaries (from gridoverlay) onto an axis ---------------
function Mera.gridoverlay!(ax, go; color=(:white, 0.3), linewidth::Real=0.4)
    pts = Makie.Point2f[]
    for s in go.segments
        push!(pts, Makie.Point2f(s[1], s[2])); push!(pts, Makie.Point2f(s[3], s[4]))
    end
    Makie.linesegments!(ax, pts; color=color, linewidth=linewidth)
end

# ── overviewplot: one-figure visual statistics overview (AMR cells / particles) ──────────────
# which values of `x` can be drawn on an axis, linear or logarithmic
_ov_usable(x, log) = log ? isfinite.(x) .& (x .> 0) : isfinite.(x)
# the bin edges for the values `x`, and the bin of each value. The edges of a logarithmic axis are
# returned as log10, like the values on the axis. Same edges as in `profile` and `phase`, so data with
# one value up to rounding (isothermal gas) fill one bin.
function _ov_bins(x, nb, log)
    edges::Vector{Float64} = Mera._bin_edges(x, nothing, log ? :log : :linear, nb; verbose=false)
    return (log ? log10.(edges) : edges), [clamp(searchsortedlast(edges, v), 1, nb) for v in x]
end
_ov_mid(edges) = (edges[1:end-1] .+ edges[2:end]) ./ 2
# weighted 1-D histogram of `x` in `nb` bins (weights `w`, or counts): the bin centres and the sums
function _ov_hist1d(x, w, nb; log=false)
    use = findall(_ov_usable(x, log)); isempty(use) && return Float64[], Float64[]
    edges, bin = _ov_bins(x[use], nb, log); h = zeros(nb)
    for (k, b) in zip(use, bin); h[b] += w === nothing ? 1.0 : w[k]; end
    return _ov_mid(edges), h
end
# the same in two dimensions, `log` says which of the axes are logarithmic
function _ov_hist2d(x, y, w, nb; log=(false, false))
    use = findall(_ov_usable(x, log[1]) .& _ov_usable(y, log[2])); H = zeros(nb, nb)
    isempty(use) && return Float64[], Float64[], H
    (xe, i), (ye, j) = _ov_bins(x[use], nb, log[1]), _ov_bins(y[use], nb, log[2])
    for (k, a, b) in zip(use, i, j); H[a, b] += w === nothing ? 1.0 : w[k]; end
    return _ov_mid(xe), _ov_mid(ye), H
end
_ov_loghm(H) = map(v -> v > 0 ? log10(v) : NaN, H)   # log10 with empty bins → NaN (transparent)

function Mera._plot_overview(gas::Mera.HydroDataType; size=(960, 720))
    cn = propertynames(gas.data.columns)
    n  = length(gas.data)
    lvals = (:level in cn) ? Int.(Mera.getvar(gas, :level)) : fill(Int(gas.lmax), n)   # uniform grid → one level
    mass = Mera.getvar(gas, :mass, :Msol)
    lmin, lmax = minimum(lvals), maximum(lvals); nlev = lmax - lmin + 1
    cells = zeros(Int, nlev); mpl = zeros(nlev)                       # single pass: cells & mass per level
    @inbounds for k in 1:n
        i = lvals[k] - lmin + 1; (1 <= i <= nlev) || continue
        cells[i] += 1; mpl[i] += mass[k]
    end
    levs = collect(lmin:lmax); pop = cells .> 0
    nH = Mera.getvar(gas, :rho, :nH)
    T = (:p in cn || :u in cn) ? Mera.getvar(gas, :T) : nothing   # ideal-gas T when pressure/energy present
    fig = Makie.Figure(; size=size, fontsize=13)
    Makie.Label(fig[0, 1:2], "Mera overview - hydro: $(n) cells, levels $(lmin)-$(lmax), " *
                "Mtot = $(round(sum(mass), sigdigits=4)) Msol"; fontsize=16, font=:bold)
    a1 = Makie.Axis(fig[1,1]; title="cells per level", xlabel="level", ylabel="N cells", yscale=log10, xticks=levs)
    Makie.barplot!(a1, levs[pop], cells[pop]; color=:steelblue)
    a2 = Makie.Axis(fig[1,2]; title="mass per level", xlabel="level", ylabel="M [M⊙]", yscale=log10, xticks=levs)
    Makie.barplot!(a2, levs[pop], max.(mpl[pop], eps()); color=:darkorange)
    a3 = Makie.Axis(fig[2,1]; title="density PDF (mass-weighted)", xlabel="log₁₀ nH [cm⁻³]", ylabel="M [M⊙]")
    c, h = _ov_hist1d(nH, mass, 50; log=true); !isempty(c) && Makie.stairs!(a3, c, h; step=:center, color=:black)
    if T !== nothing
        a4 = Makie.Axis(fig[2,2][1,1]; title="ρ–T phase (mass-weighted)", xlabel="log₁₀ nH [cm⁻³]", ylabel="log₁₀ T [K]")
        xc, yc, H = _ov_hist2d(nH, T, mass, 60; log=(true, true))
        hm = Makie.heatmap!(a4, xc, yc, _ov_loghm(H); colormap=:inferno)
        Makie.Colorbar(fig[2,2][1,2], hm; label="log₁₀ M [M⊙]", width=10)
    else
        a4 = Makie.Axis(fig[2,2]; title="(no temperature available)"); Makie.hidedecorations!(a4)
    end
    return fig
end

function Mera._plot_overview(p::Mera.PartDataType; size=(960, 720))
    n = length(p.data); cn = propertynames(p.data.columns)
    fam = (:family in cn) ? Int.(Mera.getvar(p, :family)) : zeros(Int, n)
    m = Mera.getvar(p, :mass, :Msol); x = Mera.getvar(p, :x, :kpc); y = Mera.getvar(p, :y, :kpc); v = Mera.getvar(p, :v, :km_s)
    fams = sort(unique(fam)); counts = [count(==(f), fam) for f in fams]
    fig = Makie.Figure(; size=size, fontsize=13)
    Makie.Label(fig[0, 1:2], "Mera overview - particles: $(n), Mtot = $(round(sum(m), sigdigits=4)) Msol";
                fontsize=16, font=:bold)
    a1 = Makie.Axis(fig[1,1]; title="census (per family)", xlabel="family", ylabel="N", yscale=log10,
                    xticks=(Float64.(fams), string.(fams)))
    Makie.barplot!(a1, Float64.(fams), max.(counts, 1); color=:teal)
    a2 = Makie.Axis(fig[1,2]; title="mass distribution", xlabel="log₁₀ m [M⊙]", ylabel="N", yscale=log10)
    c, h = _ov_hist1d(m, nothing, 50; log=true); !isempty(c) && Makie.stairs!(a2, c, max.(h, 0.5); step=:center, color=:black)
    a3 = Makie.Axis(fig[2,1][1,1]; title="projected density (x–y)", xlabel="x [kpc]", ylabel="y [kpc]", aspect=Makie.DataAspect())
    xc, yc, H = _ov_hist2d(x, y, nothing, 80); hm = Makie.heatmap!(a3, xc, yc, _ov_loghm(H); colormap=:viridis)
    Makie.Colorbar(fig[2,1][1,2], hm; label="log₁₀ N", width=10)
    a4 = Makie.Axis(fig[2,2]; title="speed distribution", xlabel="|v| [km/s]", ylabel="N")
    c2, h2 = _ov_hist1d(v, nothing, 50); !isempty(c2) && Makie.stairs!(a4, c2, h2; step=:center, color=:black)
    return fig
end

function Mera._plot_overview(grav::Mera.GravDataType; size=(960, 720))
    cn = propertynames(grav.data.columns)
    n  = length(grav.data)
    lvals = (:level in cn) ? Int.(Mera.getvar(grav, :level)) : fill(Int(grav.lmax), n)   # uniform grid → one level
    lmin, lmax = minimum(lvals), maximum(lvals); nlev = lmax - lmin + 1
    cells = zeros(Int, nlev)
    @inbounds for k in 1:n
        i = lvals[k] - lmin + 1; (1 <= i <= nlev) && (cells[i] += 1)
    end
    levs = collect(lmin:lmax); pop = cells .> 0
    amag = Mera.getvar(grav, :a_magnitude)     # |a| (code units)
    epot = Mera.getvar(grav, :epot)            # gravitational potential (code; negative = bound)
    fig = Makie.Figure(; size=size, fontsize=13)
    Makie.Label(fig[0, 1:2], "Mera overview - gravity: $(n) cells, levels $(lmin)-$(lmax)"; fontsize=16, font=:bold)
    a1 = Makie.Axis(fig[1,1]; title="cells per level", xlabel="level", ylabel="N cells", yscale=log10, xticks=levs)
    Makie.barplot!(a1, levs[pop], cells[pop]; color=:steelblue)
    a2 = Makie.Axis(fig[1,2]; title="acceleration |a| (code)", xlabel="log10 |a|", ylabel="N", yscale=log10)
    c, h = _ov_hist1d(amag, nothing, 50; log=true); !isempty(c) && Makie.stairs!(a2, c, max.(h, 0.5); step=:center, color=:black)
    a3 = Makie.Axis(fig[2,1]; title="potential epot (code)", xlabel="epot", ylabel="N", yscale=log10)
    c2, h2 = _ov_hist1d(epot, nothing, 50); !isempty(c2) && Makie.stairs!(a3, c2, max.(h2, 0.5); step=:center, color=:black)
    a4 = Makie.Axis(fig[2,2][1,1]; title="|a| - potential", xlabel="log10 |a| (code)", ylabel="epot (code)")
    xc, yc, H = _ov_hist2d(amag, epot, nothing, 60; log=(true, false)); hm = Makie.heatmap!(a4, xc, yc, _ov_loghm(H); colormap=:viridis)
    Makie.Colorbar(fig[2,2][1,2], hm; label="log10 N", width=10)
    return fig
end

Mera._plot_overview(d::Mera.DataSetType; kwargs...) =
    error("overviewplot: no visual overview defined for $(typeof(d)) — supported: HydroDataType, GravDataType, PartDataType.")

# ── benchmark_report figure (Mera.benchmarkplot) ─────────────────────────────────────────────
# One picture for a whole benchmark run. Panels are added only for the stages that ran, so a
# storage-only run gives one panel rather than three empty ones.

# Speedup against threads, with perfect scaling drawn as the diagonal. The gap between
# the diagonal and the measurement is the whole point: it shows at a glance how much of
# each added thread is actually being converted into speed.
function _bench_speedup!(ax, sw)
    t = Float64.(sw.threads)

    # perfect scaling, and the region lost to it
    Makie.lines!(ax, t, t, color=(:grey40, 0.9), linestyle=:dash, label="ideal (100%)")
    Makie.band!(ax, t, Float64.(sw.speedup), t, color=(:grey70, 0.18))

    # what Amdahl says this code can ever reach, given the serial fraction measured
    if isfinite(sw.max_speedup)
        p = sw.parallel_fraction
        fine = range(minimum(t), maximum(t), length=100)
        Makie.lines!(ax, fine, [1 / ((1 - p) + p / n) for n in fine],
                     color=:indianred, linestyle=:dot,
                     label="Amdahl fit (p=$(round(p, digits=2)))")
        Makie.hlines!(ax, [sw.max_speedup], color=(:indianred, 0.5), linestyle=:dashdot,
                      label="ceiling $(round(sw.max_speedup, digits=2))x")
    end

    Makie.lines!(ax, t, Float64.(sw.speedup), color=:steelblue)
    Makie.scatter!(ax, t, Float64.(sw.speedup), color=:steelblue, markersize=10,
                   label="measured")

    ib = findfirst(==(sw.best), sw.threads)
    is = findfirst(==(sw.sweet_spot), sw.threads)
    ib !== nothing && Makie.scatter!(ax, [t[ib]], [sw.speedup[ib]], color=:seagreen,
                                     markersize=18, marker=:star5, label="fastest ($(sw.best))")
    is !== nothing && sw.sweet_spot != sw.best &&
        Makie.scatter!(ax, [t[is]], [sw.speedup[is]], color=:darkorange,
                       markersize=15, marker=:diamond, label="sweet spot ($(sw.sweet_spot))")
    Makie.axislegend(ax, position=:lt, framevisible=true, labelsize=8,
                     backgroundcolor=(:white, 0.75), padding=(4, 4, 2, 2),
                     rowgap=0, patchsize=(14, 8))
end

# Efficiency is the same information stated as "what fraction of each thread is doing
# useful work", which is the number that tells you when to stop adding them.
function _bench_efficiency!(ax, sw)
    t = Float64.(sw.threads)
    eff = 100 .* Float64.(sw.efficiency)
    Makie.hlines!(ax, [100.0], color=(:grey40, 0.9), linestyle=:dash)
    Makie.text!(ax, last(t), 100, text="perfect ", align=(:right, :bottom),
                fontsize=9, color=:grey40, offset=(0, 2))
    Makie.barplot!(ax, t, eff, color=[e >= 50 ? :seagreen : e >= 25 ? :goldenrod : :indianred
                                      for e in eff], width=t .* 0.5)
    for (x, e) in zip(t, eff)
        Makie.text!(ax, x, e, text=string(round(Int, e), "%"), align=(:center, :bottom),
                    fontsize=9, offset=(0, 3))
    end
    Makie.ylims!(ax, 0, 118)
end

# Read time with the spread across repeats, so a noisy node is visible rather than hidden.
# The marker is the MINIMUM, which is the estimate reported everywhere else, so the bar can
# only ever extend upward from it. That is not an asymmetric error bar: it is the fastest
# run, with a whisker reaching the slowest. The title says so, because a one-sided bar
# otherwise reads as a plotting bug.
function _bench_sweep!(ax, sw)
    t = Float64.(sw.threads)
    if hasproperty(sw, :all_runs) && sw.runs > 1
        lo = [minimum(r) for r in sw.all_runs]
        hi = [maximum(r) for r in sw.all_runs]
        Makie.rangebars!(ax, t, lo, hi, color=:steelblue, whiskerwidth=8)
    end
    Makie.lines!(ax, t, sw.times, color=:steelblue)
    Makie.scatter!(ax, t, sw.times, color=:steelblue, markersize=10)
    ib = findfirst(==(sw.best), sw.threads)
    ib !== nothing && Makie.scatter!(ax, [t[ib]], [sw.times[ib]], color=:seagreen,
                                     markersize=18, marker=:star5)
end

# Pick one unit for the pair from the larger value, so a small fixture does not print
# "0.0 GB" and a large one does not print six digits of MB.
function _byte_unit(maxv)
    maxv >= 1024^3 && return (1024^3, "GB", 2)
    maxv >= 1024^2 && return (1024^2, "MB", 1)
    return (1024.0, "KB", 1)
end
_time_unit(maxv) = maxv >= 1 ? (1.0, "s", 2) : (1e-3, "ms", 1)

# Bars with the value written above each one. Makie autoscales to the data, so a label
# drawn at the bar top lands outside the axis; the explicit headroom keeps it visible.
function _bench_bars!(ax, vals, labels, div, unit, digits, title)
    scaled = vals ./ div
    Makie.barplot!(ax, 1:length(scaled), scaled, color=[:indianred, :seagreen], width=0.6)
    for (i, v) in enumerate(scaled)
        Makie.text!(ax, i, v, text=string(round(v, digits=digits), " ", unit),
                    align=(:center, :bottom), fontsize=11, offset=(0, 4))
    end
    ax.xticks = (1:length(scaled), labels)
    Makie.ylims!(ax, 0, maximum(scaled) * 1.18)
    ax.ylabel = unit
    isempty(title) || (ax.title = title)
end

const _BENCH_LBL = ["RAMSES", "MERA file"]

function _bench_readtime!(ax, c)
    v = [c.read_time, c.warm_read]
    d, u, n = _time_unit(maximum(v))
    _bench_bars!(ax, v, _BENCH_LBL, d, u, n,
                 c.warm_read > 0 ? "Read time: $(round(c.read_time/c.warm_read, digits=1))x faster" : "")
end

function _bench_memory!(ax, c)
    v = [c.ramses_allocated, c.mera_allocated]
    d, u, n = _byte_unit(maximum(v))
    _bench_bars!(ax, v, _BENCH_LBL, d, u, n,
                 c.mera_allocated > 0 ? "Memory churned: $(round(c.ramses_allocated/c.mera_allocated, digits=1))x less" : "")
end

function _bench_disk!(ax, c)
    v = [c.size_ramses, c.size_mera]
    d, u, n = _byte_unit(maximum(v))
    _bench_bars!(ax, v, _BENCH_LBL, d, u, n,
                 c.size_ramses > 0 ? "On disk: $(round(Int, 100*(1 - c.size_mera/c.size_ramses)))% smaller" : "")
end

function _bench_iops!(ax, st)
    ks = sort(collect(keys(st.iops.stats)))
    ys = [st.iops.stats[k][1] for k in ks]
    Makie.lines!(ax, ks, ys, color=:purple)
    Makie.scatter!(ax, ks, ys, color=:purple, markersize=10)
end

function Mera._plot_benchmark_report(r::Mera.BenchmarkReport; size=(1000, 760))
    panels = Any[]
    r.sweep      !== nothing && append!(panels, [:speedup, :efficiency, :sweep])
    r.conversion !== nothing && append!(panels, [:readtime, :memory, :disk])
    r.storage    !== nothing && push!(panels, :iops)
    isempty(panels) && error("nothing to plot: the report has no completed stages.")

    ncols = length(panels) <= 2 ? length(panels) : 2
    nrows = cld(length(panels), ncols)
    fig = Makie.Figure(size=size)

    for (i, p) in enumerate(panels)
        row, col = fldmod1(i, ncols)
        if p === :speedup
            ax = Makie.Axis(fig[row, col], xlabel="threads", ylabel="speedup",
                            title="Does threading pay? (:$(r.sweep.component))",
                            xscale=Makie.log2)
            ax.xticks = (Float64.(r.sweep.threads), string.(r.sweep.threads))
            _bench_speedup!(ax, r.sweep)
        elseif p === :efficiency
            ax = Makie.Axis(fig[row, col], xlabel="threads", ylabel="efficiency [%]",
                            title="Work per thread", xscale=Makie.log2)
            ax.xticks = (Float64.(r.sweep.threads), string.(r.sweep.threads))
            _bench_efficiency!(ax, r.sweep)
        elseif p === :sweep
            ax = Makie.Axis(fig[row, col], xlabel="threads", ylabel="read time [s]",
                            title="Read time" * (r.sweep.runs > 1 ?
                                    " (fastest of $(r.sweep.runs), bar to slowest)" : ""),
                            xscale=Makie.log2)
            ax.xticks = (Float64.(r.sweep.threads), string.(r.sweep.threads))
            _bench_sweep!(ax, r.sweep)
        elseif p === :readtime
            ax = Makie.Axis(fig[row, col], ylabel="time [s]")
            _bench_readtime!(ax, r.conversion)
        elseif p === :memory
            ax = Makie.Axis(fig[row, col], ylabel="allocated [MB]")
            _bench_memory!(ax, r.conversion)
        elseif p === :disk
            ax = Makie.Axis(fig[row, col], ylabel="size [GB]")
            _bench_disk!(ax, r.conversion)
        elseif p === :iops
            ax = Makie.Axis(fig[row, col], xlabel="threads", ylabel="IOPS",
                            title="Storage scaling", xscale=Makie.log2)
            ks = sort(collect(keys(r.storage.iops.stats)))
            ax.xticks = (Float64.(ks), string.(ks))
            _bench_iops!(ax, r.storage)
        end
    end

    Makie.Label(fig[0, :],
        "Mera benchmark: $(r.info.ncpu) CPU files, $(r.nfiles_total) files, " *
        "$(Mera._fmt_bytes(r.bytes)) on $(isempty(r.filesystem.type) ? "unknown fs" : r.filesystem.type)",
        fontsize=14, font=:bold)
    return fig
end

# ── level series (Mera.levelsplot) ───────────────────────────────────────────────────────────
function Mera._plot_levels(reports::AbstractVector; size=(1000, 700))
    lv  = [r.lmax for r in reports]
    fig = Makie.Figure(size=size)

    ax1 = Makie.Axis(fig[1, 1], xlabel="lmax", ylabel="read time [s]", yscale=log10,
                     title="Read time")
    Makie.lines!(ax1, lv, [r.ramses for r in reports], color=:indianred)
    Makie.scatter!(ax1, lv, [r.ramses for r in reports], color=:indianred, label="RAMSES")
    Makie.lines!(ax1, lv, [r.mera for r in reports], color=:seagreen)
    Makie.scatter!(ax1, lv, [r.mera for r in reports], color=:seagreen, label="MERA file")
    Makie.axislegend(ax1, position=:lt, framevisible=false, labelsize=9)

    ax2 = Makie.Axis(fig[1, 2], xlabel="lmax", ylabel="times faster", yscale=log10,
                     title="Re-read speedup")
    sp = [r.ramses / r.mera for r in reports]
    Makie.lines!(ax2, lv, sp, color=:steelblue)
    Makie.scatter!(ax2, lv, sp, color=:steelblue, markersize=10)
    for (x, y) in zip(lv, sp)
        Makie.text!(ax2, x, y, text=string(round(Int, y), "x"), fontsize=9,
                    align=(:center, :bottom), offset=(0, 5))
    end
    # headroom for the label above the highest point, which the autoscale clips
    Makie.ylims!(ax2, minimum(sp) * 0.8, maximum(sp) * 1.6)

    ax3 = Makie.Axis(fig[2, 1], xlabel="lmax", ylabel="allocated [GB]", yscale=log10,
                     title="Memory churned to load the same data")
    Makie.lines!(ax3, lv, [r.alloc_r/1024^3 for r in reports], color=:indianred)
    Makie.scatter!(ax3, lv, [r.alloc_r/1024^3 for r in reports], color=:indianred, label="RAMSES")
    Makie.lines!(ax3, lv, [r.alloc_m/1024^3 for r in reports], color=:seagreen)
    Makie.scatter!(ax3, lv, [r.alloc_m/1024^3 for r in reports], color=:seagreen, label="MERA file")
    Makie.axislegend(ax3, position=:lt, framevisible=false, labelsize=9)

    ax4 = Makie.Axis(fig[2, 2], xlabel="lmax", ylabel="MERA file [GB]",
                     title="What the converted file costs on disk")
    Makie.barplot!(ax4, lv, [r.size_mera/1024^3 for r in reports], color=:seagreen, width=0.6)

    for ax in (ax1, ax2, ax3, ax4)
        ax.xticks = (Float64.(lv), string.(Int.(lv)))
    end
    Makie.Label(fig[0, :], "Cost against refinement level", fontsize=15, font=:bold)
    return fig
end


# ── AMR structure (Mera.amrplot) ─────────────────────────────────────────────────────────────
function Mera._plot_amr(ov::NamedTuple; unit::Symbol=:standard, size=(1500, 480))
    t      = ov.table
    col(k) = collect(Mera.IndexedTables.select(t, k))
    lv     = col(:level)
    pos(v) = [x > 0 ? Float64(x) : NaN for x in v]          # log axes cannot show zero
    scale, unit = getunit(ov.info, :length, unit; uname=true)
    ulabel = unit === :standard ? "code units" : string(unit)
    sizes  = [Mera.Printf.@sprintf("%.3g", c * scale) for c in col(:cellsize)]

    fig = Makie.Figure(size=size)

    # One bar per lmax: the cells that gethydro(info, lmax=L) returns, split by the level they
    # sit on. Below L only leaf cells count; on L itself every cell, refined or not.
    leaf, upto = col(:cells), col(:cells_upto)
    nl = length(lv)
    levcol = Makie.cgrad(:viridis, max(nl, 2), categorical=true)
    xs, ys, grp = Int[], Float64[], Int[]
    for (j, L) in enumerate(lv), k in 1:j
        push!(xs, L); push!(grp, k)
        push!(ys, k < j ? leaf[k] : upto[j] - sum(leaf[1:j-1]; init=0))
    end
    big = maximum(upto) >= 10^6
    ys ./= big ? 1e6 : 1.0
    ax1 = Makie.Axis(fig[1, 1], title="Cells loaded with lmax, by level",
                     xlabel="lmax", ylabel=big ? "million cells" : "cells",
                     xticks=(Float64.(lv), string.(lv)))
    Makie.barplot!(ax1, xs, ys, stack=grp, color=[levcol[k] for k in grp])
    Makie.axislegend(ax1, [Makie.PolyElement(color=levcol[k]) for k in nl:-1:1],
                     ["level $(lv[k]), cells of $(sizes[k]) $(unit === :standard ? "" : ulabel)"
                      for k in nl:-1:1], position=:lt, framevisible=false, labelsize=10, rowgap=0)

    own = 8 .* Float64.(ov.grids[:, lv])                      # cells of the own domain
    own[own .== 0] .= NaN
    ax2 = Makie.Axis(fig[1, 2], title="Own cells of every domain", xlabel="domain (cpu file)",
                     ylabel="level", yticks=(Float64.(lv), string.(lv)))
    hm = Makie.heatmap!(ax2, 1:Base.size(own, 1), lv, log10.(own), colormap=:viridis)
    Makie.Colorbar(fig[1, 3], hm, label="log10 cells")

    ax3 = Makie.Axis(fig[1, 4], title="Grids in the files: own and copies", xlabel="level",
                     ylabel="grids", yscale=log10, xticks=(Float64.(lv), string.(lv)))
    G = Float64.(col(:grids)); C = Float64.(col(:copies))
    x = vcat(lv, lv); y = pos(vcat(G, C)); grp = vcat(fill(1, length(lv)), fill(2, length(lv)))
    lo3, hi3 = _logrange(vcat(G, C))
    Makie.barplot!(ax3, x, y, dodge=grp, fillto=lo3, color=[:steelblue, :darkorange][grp])
    # the share of empty blocks is what a reader jumps over without reading
    for (l, e, g, c) in zip(lv, col(:emptyblocks), G, C)
        Makie.text!(ax3, l, max(g, c, lo3), text=string(round(100e, digits=1), "%\nempty"),
                    align=(:center, :bottom), offset=(0, 4), fontsize=10)
    end
    Makie.ylims!(ax3, lo3, hi3 * 60)
    Makie.axislegend(ax3, [Makie.PolyElement(color=:steelblue), Makie.PolyElement(color=:darkorange)],
                     ["own grids", "copies of other domains"], position=:lt,
                     framevisible=false, labelsize=11)
    Makie.colsize!(fig.layout, 2, Makie.Relative(0.32))
    return fig
end

# Limits of a log axis that shows every positive value, with a little room below.
function _logrange(v)
    p = [Float64(x) for x in v if x > 0]
    isempty(p) && return (0.5, 10.0)
    return (minimum(p) / 3, maximum(p))
end

end # module
