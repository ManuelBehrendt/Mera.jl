# 97_reader_blocks_tests.jl: the hydro, gravity and rt readers jump to their own block.
#
# For every level, a RAMSES amr, hydro, gravity or rt file holds one block per domain. The readers
# compute where their own block starts and seek there (src/read_data/RAMSES/reader_blocks.jl),
# instead of skipping the other blocks record by record. Both ways must give the same bits.
#
# 1. Data-free: files written here block by block as RAMSES writes them are the oracle, with
#    empty blocks, empty levels, boundary regions and a skipped variable. A file with a block
#    of another size must be noticed, and read correctly record by record.
# 2. A RAMSES output in which one file is changed like that: the getter returns the same table, and an
#    error for a file that ends too early.
# 3. The public RAMSES fixtures: every getter reads each of them the same both ways, and no file
#    falls back to record by record.


@testset "readers jump to their own block" begin

    ndim, twotondim, nvar = 3, 8, 3
    var_corr = [1, 0, 2]      # read the first and the third variable, skip the second

    # grids per domain (rows: 4 domains, then 2 boundary regions) and level (columns);
    # level 3 is empty everywhere, domain 3 has no grids at level 2
    ngridfile = Int32[2 1 0 3
                      0 4 0 1
                      1 0 0 2
                      3 2 0 0
                      0 1 0 0
                      1 0 0 1]
    ndom, nlev = size(ngridfile)

    xg_of(j, l, n, d) = [1000j + 10l + d + i / 10 for i in 1:n]
    son_of(j, l, n, ind) = Int32[100j + 10l + ind + i for i in 1:n]
    var_of(j, l, n, ind, v) = [j + l / 10 + ind / 100 + v / 1000 + i / 10^4 for i in 1:n]

    # odd = (j, l): that block's variables are written as Float32, as no reader expects
    function write_files(dir; odd = nothing)
        amr, var = joinpath(dir, "amr"), joinpath(dir, "var")
        fa, fv = Mera.FortranFiles.FortranFile(amr, "w"), Mera.FortranFiles.FortranFile(var, "w")
        for l in 1:nlev, j in 1:ndom
            n = Int(ngridfile[j, l])
            if n > 0
                for _ in 1:3; write(fa, Int32.(1:n)); end                  # ind_grid, next, prev
                for d in 1:ndim; write(fa, xg_of(j, l, n, d)); end
                for _ in 1:(1 + 2ndim); write(fa, Int32.(1:n)); end        # father, neighbours
                for ind in 1:twotondim; write(fa, son_of(j, l, n, ind)); end
                for _ in 1:2twotondim; write(fa, zeros(Int32, n)); end     # cpu map, flags
            end
            write(fv, Int32(l)); write(fv, Int32(n))
            n > 0 || continue
            for ind in 1:twotondim, v in 1:nvar
                x = var_of(j, l, n, ind, v)
                write(fv, (j, l) == odd ? Float32.(x) : x)
            end
        end
        close(fa); close(fv)
        return amr, var
    end

    # read every level of domain `icpu`; false if the fast way gave up
    function read_domain(amr, var, icpu, fast)
        fa, fv = Mera.FortranFiles.FortranFile(amr), Mera.FortranFiles.FortranFile(var)
        got = []
        try
            for l in 1:nlev
                n = ngridfile[icpu, l]
                xg, son = zeros(n, ndim), zeros(Int32, n, twotondim)
                vara = zeros(n, twotondim, 2)
                ok = Mera.read_amr_level!(fa, ngridfile, icpu, l, ndim, twotondim, xg, son, fast) &&
                     Mera.read_var_level!(fv, ngridfile, icpu, l, twotondim, nvar, var_corr, vara, fast)
                ok || return false
                push!(got, (xg, son, vara, position(fa.io), position(fv.io)))
            end
        finally
            close(fa); close(fv)
        end
        return got
    end

    expected(icpu, l) = begin
        n = Int(ngridfile[icpu, l])
        xg = reduce(hcat, [xg_of(icpu, l, n, d) for d in 1:ndim]; init = zeros(n, 0))
        son = reduce(hcat, [son_of(icpu, l, n, ind) for ind in 1:twotondim]; init = zeros(Int32, n, 0))
        vara = zeros(n, twotondim, 2)
        for ind in 1:twotondim, v in 1:nvar
            var_corr[v] > 0 && (vara[:, ind, var_corr[v]] = var_of(icpu, l, n, ind, v))
        end
        (xg, son, vara)
    end

    @testset "data-free: the bits RAMSES wrote" begin
        mktempdir() do dir
            amr, var = write_files(dir)
            for icpu in 1:4
                fast, slow = read_domain(amr, var, icpu, true), read_domain(amr, var, icpu, false)
                @test fast !== false
                for l in 1:nlev
                    @test fast[l][1:3] == slow[l][1:3] == expected(icpu, l)
                    @test fast[l][4:5] == slow[l][4:5]      # both stop at the next level
                end
            end
        end
    end

    @testset "data-free: a block of another size is noticed" begin
        mktempdir() do dir
            amr, var = write_files(dir; odd = (2, 2))
            for icpu in (1, 3, 4)     # domain 2 itself cannot be read either way
                @test read_domain(amr, var, icpu, true) === false
                slow = read_domain(amr, var, icpu, false)
                @test all(l -> slow[l][1:3] == expected(icpu, l), 1:nlev)
            end
        end
    end

    same(a, b) = begin
        ca, cb = Mera.IndexedTables.columns(a), Mera.IndexedTables.columns(b)
        keys(ca) == keys(cb) && all(k -> isequal(ca[k], cb[k]), keys(ca))
    end

    # The variable file of the last domain, written again with the cells it copies from the other
    # domains as Float32 at the finest level of the file. No reader needs them, but the domain's own
    # block now begins earlier than computed, after the coarser levels were read.
    function shorten_copies!(file, info, nheader, nvar)
        record(io) = (n = read(io, Int32); x = read(io, n); read(io, Int32); x)
        record!(io, x) = (write(io, Int32(length(x))); write(io, x); write(io, Int32(length(x))))
        blocks = Matrix{Vector{Vector{UInt8}}}(undef, info.ncpu + info.grid_info.nboundary, info.grid_info.nlevelmax)
        header = open(file) do io
            records = [record(io) for _ in 1:nheader]
            for i in eachindex(blocks)                               # level by level, domain by domain
                level, ngrid = record(io), record(io)
                blocks[i] = [level, ngrid, (record(io) for _ in 1:(all(iszero, ngrid) ? 0 : 8nvar))...]
            end
            @assert eof(io)
            records
        end
        copies = view(blocks, 1:info.ncpu-1, :)
        finest = findlast(level -> any(block -> length(block) > 2, view(copies, :, level)), axes(copies, 2))
        for block in view(copies, :, finest), i in 3:length(block)
            block[i] = collect(reinterpret(UInt8, Float32.(reinterpret(Float64, block[i]))))
        end
        open(io -> foreach(x -> record!(io, x), [header; reduce(vcat, vec(blocks))]), file, "w")
    end

    outputs = [("mini_ramses", joinpath(pkgdir(Mera), "assets", "mini_ramses"), 2, Function[gethydro])]
    PUBLIC_AVAILABLE && push!(outputs, ("sedov3d_grav_part", PUBLIC_FIXTURES[:sedov3d_grav_part].path, 7,
                                        [gethydro, getgravity]))
    @testset "a file that is laid out otherwise is read again, record by record: $name" for (name, path, output, getters) in outputs
        dir = joinpath(mktempdir(), "run"); mkpath(dir)
        folder = "output_" * lpad(output, 5, '0')
        cp(joinpath(path, folder), joinpath(dir, folder))
        chmod(dir, 0o755; recursive=true)
        quiet = (verbose=false, show_progress=false)
        info = getinfo(output, dir; verbose=false)
        for getter in getters
            right = getter(info; quiet...)
            paths = Mera.createpath(output, dir)
            kind, nheader, nvar = getter === gethydro ? (paths.hydro, 6, info.nvarh) :
                                                        (paths.gravity, 4, length(info.gravity_variable_list))
            file = Mera.getproc2string(kind, info.ncpu)
            shorten_copies!(file, info, nheader, nvar)
            before = Mera.FILES_READ_RECORD_BY_RECORD[]
            again = @test_logs (:warn, r"is not laid out as expected") match_mode=:any getter(info; quiet...)
            @test Mera.FILES_READ_RECORD_BY_RECORD[] == before + 1
            @test length(right.data) > 0 && same(again.data, right.data)

            # a file that ends too early: an error that names it, never a table without its cells
            write(file, read(file)[1:end÷2])
            printed = joinpath(dir, "printed.txt")
            @test_throws CompositeException open(io -> redirect_stdout(() -> getter(info; quiet...), io), printed, "w")
            @test occursin("Error processing file $(info.ncpu): ", read(printed, String))
        end
    end

    if !PUBLIC_AVAILABLE
        @info "RAMSES-PUBLIC fixtures not present at $PUBLIC_PATH: skipping the fixture comparison."
    else
        lastoutput(path) = maximum(parse(Int, d[8:end]) for d in readdir(path) if startswith(d, "output_"))
        cases = [(:sedov3d_amr, [gethydro]),
                 (:sedov3d_grav_part, [gethydro, getgravity]),
                 (:cosmo3d, [gethydro, getgravity]),
                 (:stromgren3d, [gethydro, getrt]),
                 (:ramses_rt_dirac, [gethydro, getrt]),
                 (:sedov3d_bisection, [gethydro]),
                 (:sedov3d_iogroups, [gethydro])]
        fallbacks = Mera.FILES_READ_RECORD_BY_RECORD[]
        @testset "fixture $name" for (name, getters) in cases
            path = PUBLIC_FIXTURES[name].path
            info = getinfo(lastoutput(path), path, verbose = false)
            for getter in getters, kw in ((;), (; lmax = max(info.levelmin, info.levelmax - 1)),
                                          (; xrange = [0.1, 0.6], yrange = [0.2, 0.9], zrange = [0.0, 0.7]))
                read_with(seek) = try
                    Mera.READ_OWN_BLOCKS[] = seek
                    getter(info; kw..., verbose = false, show_progress = false)
                finally
                    Mera.READ_OWN_BLOCKS[] = true
                end
                fast, slow = read_with(true), read_with(false)
                @test length(fast.data) > 0
                @test same(fast.data, slow.data)
            end
        end
        @test Mera.FILES_READ_RECORD_BY_RECORD[] == fallbacks
    end
end
