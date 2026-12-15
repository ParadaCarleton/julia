# Run with every thread: julia -t 16 --gcthreads=16 gc_page_walk_repro.jl
using Profile

"""Hold `bytes` of two-element vectors alive, allocated on every thread."""
function hold(bytes::Integer)::Vector{Vector{Vector{Float64}}}
    count = (bytes ÷ Threads.nthreads()) ÷ 80
    held = [Vector{Float64}[] for _ in 1:Threads.nthreads()]
    Threads.@threads :static for thread in 1:Threads.nthreads()
        held[thread] = [Float64[index, index] for index in 1:count]
    end
    return held
end

"""Allocate `bytes` of 1000-element vectors on every thread; each dies at once."""
function churn(bytes::Integer)::Nothing
    count = (bytes ÷ Threads.nthreads()) ÷ 8032
    Threads.@threads :static for thread in 1:Threads.nthreads()
        for index in 1:count
            vector = Vector{Float64}(undef, 1000)
            vector[1] = index
            Base.donotdelete(vector)
        end
    end
    return nothing
end

println("old pages mode $(get(ENV, "JULIA_GC_OLD_PAGES", "1")): Julia $VERSION, $(Threads.nthreads()) threads, $(Threads.ngcthreads()) GC threads")
for live_gib in (0, 1, 2, 4)
    held = hold(live_gib * 2^30)
    churn(2^28)
    before = Base.gc_num()
    stats = @timed churn(16 * 2^30)
    after = Base.gc_num()
    collections = stats.gcstats.pause
    page_walk = (after.total_sweep_page_walk_time - before.total_sweep_page_walk_time) / 1.0e9
    println(
        "live small objects $live_gib GiB: $collections collections, ",
        "$(round(1000 * stats.gctime / collections; digits=1)) ms per collection, ",
        "of which page walk $(round(1000 * page_walk / collections; digits=1)) ms; ",
        "gc $(round(stats.gctime; digits=2)) s of $(round(stats.time; digits=2)) s",
    )
    if live_gib == 4
        # Count the innermost runtime function of samples on the collecting thread.
        Profile.clear()
        Profile.@profile churn(4 * 2^30)
        data, lookup = Profile.retrieve()
        counts, start = Dict{Symbol,Int}(), 1
        for index in eachindex(data)
            Profile.is_block_end(data, index) || continue
            frames = [frame for ip in data[start:(index - Profile.nmeta - 2)] for frame in get(lookup, ip, ())]
            start = index + 1
            any(frame -> frame.func === :_jl_gc_collect, frames) || continue
            name = first(frames).func
            counts[name] = get(counts, name, 0) + 1
        end
        total = sum(values(counts); init=0)
        println("collecting-thread samples: $total")
        for (name, samples) in first(sort!(collect(counts); by=last, rev=true), 6)
            println("  $(round(100 * samples / total; digits=1))%  $name")
        end
    end
    Base.donotdelete(held)  # keep the live objects alive through every measurement
    held = nothing
    GC.gc(true)
end
