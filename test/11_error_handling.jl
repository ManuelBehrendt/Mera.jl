# 11_error_handling.jl  --  Error Handling & API Misuse Tests
# ===========================================================
#
# Scope
# -----
# How Mera responds to INVALID inputs.  Every assertion in this file is
# either:
#   * @test_throws        (Mera must raise for the bad input), or
#   * graceful-degradation (Mera must return zero / empty without
#     crashing on degenerate-but-valid input).
#
# This file is the authoritative reference for "what error does Mera
# throw when ..." -- look here before adding new error-mode tests
# elsewhere.
#
# What is INTENTIONALLY NOT here
# ------------------------------
#   * Data integrity (NaN / Inf / positivity / level bounds / in-box
#     coordinates) -- see 08_physics_and_contracts.jl ("Physical
#     Validity" testset).  These are about *valid* data being correctly
#     read, not about Mera handling *invalid input*.
#   * Type-correctness sanity (`isa HydroDataType` etc.) -- already
#     implicitly exercised by every other testset that uses the type.
#   * Successful-call sanity (`@test_nowarn getvar(:rho)`) -- a non-
#     erroring call is the baseline for everything else.
#
# Required simulation datasets
# ----------------------------
#   :spiral_clumps  (spiral_clumps/output_00100)
#       Primary fixture.
#   :spiral_ugrid   (spiral_ugrid/output_00001)
#       Used by the "getclumps on a sim without clumps" testset.
#
# If DATA_AVAILABLE is false the whole file is skipped via @test_skip.

@testset "Error Handling" begin

    if !DATA_AVAILABLE
        @warn "Skipping Error Handling tests - simulation data not available"
        @test_skip "Simulation data not available"
        return
    end

    info  = load_test_info(:spiral_clumps)
    hydro = load_test_hydro(:spiral_clumps)

    # ========================================================================
    # Invalid paths
    # ========================================================================
    @testset "Invalid Paths" begin

        @testset "Non-existent Directory" begin
            @test_throws ErrorException getinfo(100, "/nonexistent/simulation/path",
                                                verbose=false)
        end

        @testset "Invalid Output Number" begin
            @test_throws ErrorException getinfo(99999, info.path, verbose=false)
        end

        @testset "Negative Output Number" begin
            @test_throws ErrorException getinfo(-1, SIMULATION_PATH, verbose=false)
        end

        @testset "Empty Path String" begin
            @test_throws Exception getinfo(100, "", verbose=false)
        end

        @testset "loaddata: bad path" begin
            @test_throws Exception loaddata(99999, path="/nope/nada/zilch",
                                            datatype=:hydro, verbose=false)
        end
    end

    # ========================================================================
    # Out-of-range and invalid kwarg values
    # ========================================================================
    @testset "Invalid Kwarg Values" begin

        @testset "gethydro: lmax above levelmax (clamped or error)" begin
            # Either Mera silently caps lmax at levelmax, or it errors.
            # Both are acceptable; the call must not segfault and must
            # not silently produce more refinement than exists.
            outcome = try
                h = gethydro(info, lmax=info.levelmax + 5,
                             verbose=false, show_progress=false)
                maximum(getvar(h, :level)) <= info.levelmax ? :clamped : :extra_refinement
            catch
                :errored
            end
            @test outcome in (:clamped, :errored)
        end

        @testset "gethydro: lmax below levelmin (empty result or error)" begin
            # If lmax < levelmin then NO cell is at a level <= lmax (every
            # cell sits at level >= levelmin by definition).  A successful
            # return must therefore yield an empty data table; anything
            # else is a real bug (e.g. silently ignoring lmax= and
            # returning the full dataset).  Previously the outcome literal
            # `:ok_or_clamped` accepted ANY non-throwing return without
            # further verification.
            outcome = try
                h = gethydro(info, lmax=info.levelmin - 1,
                             verbose=false, show_progress=false)
                length(h.data) == 0 ? :empty : :spurious_cells
            catch
                :errored
            end
            @test outcome in (:empty, :errored)
        end

        @testset "Non-existent variable" begin
            @test_throws Exception getvar(hydro, :nonexistent_variable)
        end

        @testset "Unknown unit on getvar" begin
            @test_throws Exception getvar(hydro, :rho, :no_such_unit)
        end

        @testset "Unknown unit on msum" begin
            @test_throws Exception msum(hydro, :no_such_unit)
        end

        @testset "Projection: unknown variable" begin
            @test_throws Exception projection(hydro, :totally_made_up_var,
                verbose=false, show_progress=false)
        end

        @testset "Projection: negative resolution" begin
            @test_throws Exception projection(hydro, :rho, res=-1,
                verbose=false, show_progress=false)
        end

        @testset "Projection: invalid direction" begin
            @test_throws Exception projection(hydro, :rho, direction=:invalid,
                verbose=false, show_progress=false)
        end

        @testset "Projection: unsupported mode" begin
            # a typo such as mode=:Sum used to give the weighted mean without a word
            for view in ((;), (los=[1, 1, 1],))
                @test_throws "mode must be :standard" projection(hydro, :rho; mode=:Sum, view...,
                                                                 verbose=false, show_progress=false)
            end
        end

        @testset "Projection: unsupported weighting" begin
            # weighting=[:foo] currently raises a "variable foo not found"
            # error inside the value lookup -- not the most informative
            # error message but it does fail loudly.
            outcome = try
                projection(hydro, :vx, weighting=[:bogus_weight_xyz],
                           verbose=false, show_progress=false)
                :silent_pass
            catch
                :errored
            end
            @test outcome === :errored
        end
    end

    # ========================================================================
    # Region API misuse
    # ========================================================================
    @testset "Region API Misuse" begin

        @testset "an unknown shape is named" begin
            @test_throws "unknown shape :wibble" subregion(hydro, :wibble, xrange=[0.4, 0.6], verbose=false)
            @test_throws "unknown shape :cuboid" shellregion(hydro, :cuboid, radius=[0.1, 0.2], verbose=false)
        end

        @testset "subregion :sphere: missing radius" begin
            @test_throws Exception subregion(hydro, :sphere,
                center=[:boxcenter], range_unit=:standard, verbose=false)
        end

        @testset "shellregion :sphere: missing radius array" begin
            @test_throws Exception shellregion(hydro, :sphere,
                center=[:boxcenter], range_unit=:standard, verbose=false)
        end

        @testset "subregion: a center with four numbers" begin
            @test_throws "center must be" subregion(hydro, :cuboid,
                xrange=[0.4, 0.6], yrange=[0.4, 0.6], zrange=[0.4, 0.6],
                center=[0.5, 0.5, 0.5, 0.5], verbose=false)
        end
    end

    # ========================================================================
    # Graceful degradation on degenerate (but valid) inputs
    # ========================================================================
    @testset "Graceful Degradation" begin
        boxlen_kpc = hydro.info.boxlen * hydro.info.scale.kpc

        @testset "Subregion outside box: zero cells, no crash" begin
            far = 10 * boxlen_kpc
            sub = subregion(hydro, :cuboid,
                xrange=[far, far + boxlen_kpc],
                yrange=[far, far + boxlen_kpc],
                zrange=[far, far + boxlen_kpc],
                center=[:boxcenter], range_unit=:kpc, verbose=false)
            @test length(sub.data) == 0
            @test msum(sub) == 0
        end

        @testset "Zero-width range: thin slab only, no crash" begin
            # xrange=[0.5, 0.5] selects a single plane in standard units.
            # In AMR Mera returns the SLAB of cells whose centres lie on
            # that plane -- ~N²-ish cells for an N-per-dim grid, so on
            # the spiral_clumps test load this is a small fraction (~3%)
            # of the full dataset, not zero.  A bug that returned the
            # FULL dataset (e.g. silently ignoring xrange) would pass the
            # previous `isa HydroDataType` check; assert size < total/2
            # to catch it while leaving room for any reasonable slab.
            sub = subregion(hydro, :cuboid,
                xrange=[0.5, 0.5],
                range_unit=:standard, verbose=false)
            @test sub isa Mera.HydroDataType
            @test length(sub.data) < length(hydro.data) / 2
        end
    end

    # ========================================================================
    # Missing-feature errors (no clumps in fixture, etc.)
    # ========================================================================
    @testset "Missing-Feature Errors" begin

        @testset "getclumps on a sim without clumps" begin
            # spiral_ugrid has no clump output files.
            ds = DATASETS[:spiral_ugrid]
            if isdir(ds.path) && !ds.has_clumps
                info_ug = getinfo(ds.output, ds.path, verbose=false)
                @test_throws Exception getclumps(info_ug, verbose=false)
            else
                @test_skip "spiral_ugrid not available"
            end
        end
    end

end
