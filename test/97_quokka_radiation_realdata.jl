# Radiation fields on a real Quokka run. Quokka's RadhydroShell problem (release 25.03, 64³, one
# radiation group, CGS) heats a dusty shell around a star cluster. The plotfiles store the
# radiation energy density and flux of each group (:Erad_0, :Fradx_0, ...); getvar must turn
# them into the same fields RAMSES-RT gives:
#   - :rad_energy_density is the sum of the groups, in erg cm⁻³;
#   - :reducedflux1 = |F|/(cE) lies in [0, 1]. Quokka runs with a reduced speed of light
#     ĉ = 1.72e8 cm/s, but it stores the true flux F, so the bound uses c, not ĉ;
#   - :rad_temperature = (u/a)^¼ is a few tens of K for this problem.
#
# Inert without the data: point MERA_QUOKKA_RADSHELL_DATA at the folder of plotfiles.
using Mera, Test

const RS_PATH  = get(ENV, "MERA_QUOKKA_RADSHELL_DATA",
                     "/Volumes/Backup_Ext/Simulations/CodeCompare/QuokkaRadShell")
const RS_AVAIL = isdir(joinpath(RS_PATH, "plt01720"))

@testset "Quokka radiation fields (real data)" begin
    if !RS_AVAIL
        @test_skip "Quokka RadhydroShell data not found (set MERA_QUOKKA_RADSHELL_DATA)"
    else
        @test Mera.detect_simcode(RS_PATH) === :quokka
        info = getinfo(1720, RS_PATH; gamma=5/3, verbose=false)
        gas  = gethydro(info; verbose=false, show_progress=false)
        @test length(gas.data) == 64^3

        E = getvar(gas, :Erad_0)
        u = getvar(gas, :rad_energy_density)
        @test all(E .> 0)
        @test u ≈ E                                   # one group, CGS: the column itself

        f = getvar(gas, :reducedflux1)
        @test all(0 .<= f .<= 1)
        @test maximum(f) > 0.9                        # free streaming far from the shell
        F = hypot.(getvar(gas, :Fradx_0), getvar(gas, :Frady_0), getvar(gas, :Fradz_0))
        @test maximum(F ./ (1.72e8 .* E)) > 100       # the stored flux is not scaled by ĉ

        T = getvar(gas, :rad_temperature)
        a = 7.565731356724124e-15                     # a_rad, as the plotfile records it
        @test T ≈ (u ./ a) .^ 0.25 rtol=1e-6
        @test 20 < minimum(T) && maximum(T) < 100

        @test_throws Exception getvar(gas, :reducedflux2)   # the run has one group
    end
end
