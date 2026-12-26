# ============================================================================
# 49_statistics_tests.jl
#
# pdf (probability distribution functions).
#   PART A (data-free) — the weighted-histogram kernel: normalisation, flatness.
#   PART B (data-backed) — density PDF of spiral_clumps (mass vs volume weighting).
# ============================================================================

const ST_PATH = joinpath(SIMULATION_PATH, "RAMSES/spiral_clumps")

@testset "pdf (statistics)" begin

# ------------------------------------------------------------------ PART A
@testset "weighted-pdf kernel (data-free)" begin
    # uniform samples, linear bins → flat density integrating to 1
    v = collect(LinRange(0, 10, 10_001)); w = ones(length(v))
    r = Mera._weighted_pdf(v, w; bins=10, valrange=(0, 10), logbins=false)
    @test length(r.pdf) == 10 && length(r.edges) == 11
    @test sum(r.pdf .* diff(r.edges)) ≈ 1 rtol=1e-6        # ∫ p dx = 1
    @test all(isapprox.(r.pdf, 0.1; atol=0.01))            # flat ≈ 1/10

    # log bins over positive data → normalised over log10 axis
    v3 = 10 .^ collect(LinRange(-2, 2, 5_000))
    r3 = Mera._weighted_pdf(v3, ones(length(v3)); bins=20, logbins=true)
    @test sum(r3.pdf .* diff(log10.(r3.edges))) ≈ 1 rtol=1e-6
    @test all(r3.pdf .>= 0)

    # weights matter: up-weighting the high end shifts probability mass there
    half = length(v) ÷ 2
    wend = copy(w); wend[half:end] .= 10
    rw = Mera._weighted_pdf(v, wend; bins=10, valrange=(0, 10), logbins=false)
    @test sum(rw.pdf[6:10] .* diff(rw.edges)[6:10]) > sum(rw.pdf[1:5] .* diff(rw.edges)[1:5])

    @test_throws ArgumentError Mera._weighted_pdf([1.0, 2.0], [1.0])   # length mismatch
end

# values a few ulps below the maximum (equal cells of a symmetric run, as in a 3-D Sedov blast)
# used to round into bin bins + 1, beyond the array; every weight must land in a bin
@testset "values just below the maximum stay in the last bin (data-free)" begin
    for hi in (3.0, 3.082880452956163, 7.0), bins in (37, 50, 60), logbins in (true, false)
        x = [0.0110709; hi; [prevfloat(hi, k) for k in 1:20]]
        r = Mera._weighted_pdf(x, ones(length(x)); bins=bins, logbins=logbins, norm=:count)
        @test sum(r.pdf) == length(x)
    end
end

@testset "normalizations (data-free)" begin
    v = collect(LinRange(0, 10, 10_001)); w = ones(length(v))
    kw = (; bins=10, valrange=(0, 10), logbins=false)
    d  = Mera._weighted_pdf(v, w; kw..., norm=:density)
    p  = Mera._weighted_pdf(v, w; kw..., norm=:probability)
    pk = Mera._weighted_pdf(v, w; kw..., norm=:peak)
    c  = Mera._weighted_pdf(v, w; kw..., norm=:count)
    @test sum(d.pdf .* diff(d.edges)) ≈ 1 rtol=1e-6     # :density   → area = 1
    @test sum(p.pdf) ≈ 1 rtol=1e-6                       # :probability → Σ = 1
    @test maximum(pk.pdf) ≈ 1                            # :peak      → max = 1
    @test sum(c.pdf) ≈ sum(w) rtol=1e-6                  # :count     → Σ = total weight
    @test_throws ErrorException Mera._weighted_pdf(v, w; kw..., norm=:bogus)

    # a range that starts at zero has no place on a log axis: it starts at the smallest value then
    a, b = Mera._weighted_pdf(v, w; bins=12), Mera._weighted_pdf(v, w; bins=12, valrange=(0, maximum(v)))
    @test a.edges == b.edges && a.pdf == b.pdf
    @test Mera._weighted_pdf(v, w; bins=12, valrange=(-1, maximum(v))).edges == a.edges
    @test_throws ArgumentError Mera._weighted_pdf(v, w; valrange=(2.0, 1.0))
    @test_throws ArgumentError Mera._weighted_pdf(v, w; valrange=(0, 1e-30))            # ends below all values
    # one value everywhere (uniform initial conditions) fills one bin
    for logbins in (true, false)
        one = Mera._weighted_pdf(fill(3.0, 5), ones(5); bins=10, logbins, norm=:probability)
        @test count(>(0), one.pdf) == 1 && sum(one.pdf) ≈ 1
    end
end

# The default `norm=:density` with `logbins` is a density per dex, so `sum(pdf) != 1` — it is
# `sum(pdf .* Δlog10)` that is 1. Easy to misread as a normalization bug; pin it, including the
# bin-count independence that is the whole point of the density form.
@testset "log-density normalization: sum(pdf)·Δlog10 == 1, not sum(pdf) (data-free)" begin
    v = 10 .^ collect(LinRange(-2, 3, 20_001))          # 5 dex, uniform in log10
    w = ones(length(v))
    for bins in (30, 60, 240)
        r = Mera._weighted_pdf(v, w; bins=bins, logbins=true, norm=:density)
        dlog10 = diff(log10.(r.edges))
        @test sum(r.pdf .* dlog10) ≈ 1 rtol=1e-6         # unit area in log10 space
        @test !isapprox(sum(r.pdf), 1; rtol=1e-2)        # the raw sum is 1/Δlog10, i.e. bins/5
        @test sum(r.pdf) ≈ bins / 5 rtol=1e-3
        # a flat log-distribution ⇒ flat density at 1/5 per dex, independent of `bins`
        @test sum(r.pdf) / bins ≈ 0.2 rtol=1e-3
    end
    # :probability is the per-bin mass form for callers who do want sum == 1
    @test sum(Mera._weighted_pdf(v, w; bins=60, logbins=true, norm=:probability).pdf) ≈ 1 rtol=1e-6
end

# ------------------------------------------------------------------ PART B
if DATA_AVAILABLE && isdir(ST_PATH)
    g = gethydro(getinfo(100, ST_PATH, verbose=false), verbose=false, show_progress=false)

    @testset "density PDF (mass vs volume)" begin
        P  = pdf(g, :rho; weight=:mass,   bins=40)
        Pv = pdf(g, :rho; weight=:volume, bins=40)
        @test length(P.centers) == 40 && length(P.edges) == 41
        @test sum(P.pdf  .* diff(log10.(P.edges)))  ≈ 1 rtol=1e-6     # normalised (per dex)
        @test sum(Pv.pdf .* diff(log10.(Pv.edges))) ≈ 1 rtol=1e-6
        @test all(P.pdf .>= 0) && all(Pv.pdf .>= 0)
        @test P.pdf != Pv.pdf                                        # weighting changes it
        # mass sits at higher density than volume: mass-weighted mean log-density is larger
        meanlog(Q) = sum(log10.(Q.centers) .* Q.pdf .* diff(log10.(Q.edges)))
        @test meanlog(P) > meanlog(Pv)
    end

    @testset "options: linear bins, range, mask, cells weight" begin
        @test pdf(g, :rho; weight=:cells, bins=25).pdf |> length == 25
        Pl = pdf(g, :rho; logbins=false, bins=30, valrange=(0.0, 1.0))
        @test sum(Pl.pdf .* diff(Pl.edges)) ≈ 1 rtol=1e-6
    end

    @testset "gravity (signed field) + 2D map (N-PDF) + matrix" begin
        grav = getgravity(getinfo(100, ST_PATH, verbose=false), verbose=false, show_progress=false)
        @test_throws ErrorException pdf(grav, :epot; logbins=true)          # signed → needs linear
        @test length(pdf(grav, :epot; weight=:volume, logbins=false, bins=20).centers) == 20

        pr = projection(g, :sd, verbose=false, show_progress=false)         # 2D map
        N  = pdf(pr, :sd; bins=30)                                          # column-density PDF (area-weighted)
        @test length(N.centers) == 30
        @test sum(N.pdf .* diff(log10.(N.edges))) ≈ 1 rtol=1e-6
        @test pdf(pr, :sd; weight=:value, bins=30).pdf != N.pdf
        @test_throws ArgumentError pdf(pr, :not_a_map)

        M = pdf(pr.maps[:sd]; bins=25)                                      # raw matrix form
        @test length(M.centers) == 25
    end
else
    @testset "pdf data-backed (skipped: spiral_clumps unavailable)" begin
        @test_skip "spiral_clumps not found under SIMULATION_PATH"
    end
end

# pdf is generic over data types — particles and RT live in other fixtures
let pp = joinpath(SIMULATION_PATH, "RAMSES/spiral_ugrid")
    if DATA_AVAILABLE && isdir(pp)
        @testset "particles" begin
            part = getparticles(getinfo(1, pp, verbose=false), verbose=false, show_progress=false)
            @test length(pdf(part, :vx; weight=:mass, logbins=false, bins=20).centers) == 20
        end
    end
end
let rp = joinpath(SIMULATION_PATH, "RAMSES/rt_stromgren")
    if DATA_AVAILABLE && isdir(rp)
        @testset "RT" begin
            rt = getrt(getinfo(4, rp, verbose=false), verbose=false, show_progress=false)
            @test length(pdf(rt, :Np1; weight=:volume, bins=20).centers) == 20
        end
    end
end

end
