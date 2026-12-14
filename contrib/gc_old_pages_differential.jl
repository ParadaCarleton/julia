# Print object-level GC statistics after every collection of the random churn in
# test/gc/old_pages_stress.jl, in the mode JULIA_GC_OLD_PAGES selects.
# Run with one thread, one GC thread and a large heap-target increment, so only the churn's
# explicit collections happen and two runs of one mode print the same trace.
include(joinpath(@__DIR__, "..", "test", "gc", "old_pages_stress.jl"))
Threads.nthreads() == 1 || error("run the differential trace with one thread")
@ccall jl_gc_enable_auto_full_collection(0::Cint)::Cint
println("seed\tstep\tkind\tlive_bytes\tpool_live_bytes\tfinalized\tpauses\tfull_sweeps")
for seed in parse.(Int, ARGS)
    record = function (state, step, kind)
        check(state, kind === :full)
        live = Base.gc_live_bytes()
        pool = pool_live_bytes()
        finalized = sum(count -> count[], state.finalizer.counts)
        num = Base.gc_num()
        println(seed, '\t', step, '\t', kind, '\t', live, '\t', pool, '\t', finalized, '\t', num.pause, '\t', num.full_sweep)
    end
    old_pages_stress(seed, 2^15, 60, record)
end
