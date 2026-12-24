using Mera, DelimitedFiles
sim = "/data1/mabe/Simulations/MilkyWay/RAMSES_files/L13_SN5_CD_only"
info = getinfo(390, sim, verbose=false)
t = @elapsed gas = gethydro(info, [:rho], lmax=13, max_threads=16, verbose=false, show_progress=false)
println("read ", length(gas.data), " cells in ", round(t, digits=1), " s")
cx = Mera.IndexedTables.select(gas.data, :cx); cy = Mera.IndexedTables.select(gas.data, :cy)
cz = Mera.IndexedTables.select(gas.data, :cz); lv = Mera.IndexedTables.select(gas.data, :level)
const P = 10                                   # map resolution 2^10 pixels across the box
function maxlevel(a, b, lv)
    m = zeros(Int8, 2^P, 2^P)
    @inbounds for i in eachindex(lv)
        l = lv[i]
        if l >= P
            s = l - P
            x = ((a[i] - 1) >> s) + 1; y = ((b[i] - 1) >> s) + 1
            m[x, y] = max(m[x, y], Int8(l))
        else
            w = 1 << (P - l)
            for x in (a[i]-1)*w+1:a[i]*w, y in (b[i]-1)*w+1:b[i]*w
                m[x, y] = max(m[x, y], Int8(l))
            end
        end
    end
    m
end
writedlm("map_xy.csv", maxlevel(cx, cy, lv), ',')
writedlm("map_xz.csv", maxlevel(cx, cz, lv), ',')
println("done")
