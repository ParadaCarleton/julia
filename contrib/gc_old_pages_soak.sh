# Soak the GC old-page fix (beta2 experiment build, mode 1) with many stress-test seeds at every thread count.
# Each thread count runs nproc/threads processes at once, so every configuration uses the whole box.
set -uo pipefail
mkdir -p out /tmp/fork /tmp/dl
run=$(gh run list --repo ParadaCarleton/julia --branch experiment/gc-old-pages-modes --workflow "Old-page sweep checks" --status success --limit 1 --json databaseId --jq '.[0].databaseId')
gh run download "$run" --repo ParadaCarleton/julia --name julia-gc-old-pages-linux-x86_64 --dir /tmp/dl || { echo "NO tarball in run $run"; exit 1; }
tar --use-compress-program=unzstd -xf /tmp/dl/julia-gc-old-pages-linux-x86_64.tar.zst -C /tmp/fork
J=$(ls -d /tmp/fork/julia-*/bin/julia | head -1)
"$J" -e 'println("BUILD ", VERSION, " ", Base.GIT_VERSION_INFO.commit_short, " from run '"$run"'")'
cat > /tmp/soak.jl <<'EOF'
using Test
include(joinpath(pwd(), "test", "gc", "old_pages_stress.jl"))
first_seed, last_seed, num_slots, num_steps = parse.(Int, ARGS[1:4])
checker = (state, step, kind) -> check(state, kind === :full)
failures = 0
for seed in first_seed:last_seed
    passed = try
        @testset "seed $seed" begin
            state = old_pages_stress(seed, num_slots, num_steps, checker)
            @test state.finalized > 0 && state.weak_cleared > 0
        end
        true
    catch
        false
    end
    global failures += !passed
    passed || println("SEED $seed FAIL")
    GC.gc(true)
end
println("SOAK threads $(Threads.nthreads()) gc_threads $(Threads.ngcthreads()) slots $num_slots steps $num_steps seeds $first_seed-$last_seed failures $failures")
EOF
cores=$(nproc)
for threads in 8 4 2 1; do
    for concurrent in 0 1; do
        # the stress mutator is mostly serial (a 4-thread process uses about 1.5 cores), so run twice as many processes as cores allow
        processes=$(( 2 * cores / threads )); [ $processes -le $cores ] || processes=$cores
        for p in $(seq 0 $(( processes - 1 ))); do
            base=$(( threads * 100000 + concurrent * 10000 + p * 1000 ))
            log=out/soak-t$threads-c$concurrent-p$p.log
            ( JULIA_GC_OLD_PAGES=1 "$J" --startup-file=no -t $threads --gcthreads=$threads,$concurrent /tmp/soak.jl $base $(( base + 99 )) 32768 60 > $log 2>&1
              JULIA_GC_OLD_PAGES=1 "$J" --startup-file=no -t $threads --gcthreads=$threads,$concurrent /tmp/soak.jl $(( base + 500 )) $(( base + 509 )) 262144 120 >> $log 2>&1
              echo "EXIT $?" >> $log ) &
        done
        wait
        rg --no-filename '^(SOAK|SEED|EXIT [^0])|signal|Assertion' out/soak-t$threads-c$concurrent-*.log
    done
done
echo "TOTAL failing seeds: $(rg -c '^SEED .* FAIL' out/ | awk -F: '{s += $2} END {print s + 0}'); crashed processes: $(rg -l 'signal \(|EXIT [1-9]' out/ | wc -l)"
