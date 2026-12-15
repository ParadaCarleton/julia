# Run the old-page tests of test/gc.jl alone, in the mode JULIA_GC_OLD_PAGES selects.
# Print one `TEST name pass|fail` line per test.
using Test
code = Meta.parseall(read(joinpath(@__DIR__, "..", "test", "gc.jl"), String))
function wanted(ex)
    # look through macros such as `@noinline`
    while ex isa Expr && ex.head === :macrocall
        ex = ex.args[end]
    end
    ex isa Expr && ex.head in (:function, :(=)) && ex.args[1] isa Expr || return false
    name = string(ex.args[1].args[1])
    return startswith(name, "old_pages_") || name == "pool_live_bytes"
end
foreach(ex -> Core.eval(Main, ex), filter(wanted, code.args))
tests = [
    "live_bytes" => old_pages_live_bytes_test,
    "finalizer" => old_pages_finalizer_test,
    "fragmentation" => () -> old_pages_fragmentation_test(ntuple(UInt64, Val(250))),
]
isdefined(Base, :CancellationTokenSource) && push!(tests, "weak_processing" => old_pages_weak_processing_test)
@ccall jl_gc_enable_auto_full_collection(0::Cint)::Cint
for (name, test) in tests
    # a failing top-level test set prints its failures, then throws
    passed = try
        @testset "$name" begin
            test()
        end
        true
    catch
        false
    end
    println("TEST $name ", passed ? "pass" : "fail")
    GC.gc(true)
end
