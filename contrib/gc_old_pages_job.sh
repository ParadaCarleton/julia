# Build, then check and time the old-page sweep (modes: see gc_old_pages_mode in src/gc-stock.c).
set -uo pipefail
export BOXRUN_PLAIN_JULIA=1
cores=$(nproc)
mkdir -p out
start=$(date +%s)
make -j"${MAKE_JOBS:-$cores}" > out/build.log 2>&1 || { tail -60 out/build.log; echo "BUILD failed"; exit 1; }
echo "BUILD done in $(( $(date +%s) - start )) s"
J=$PWD/usr/bin/julia
modes="1 0 2 3"
"$J" --startup-file=no -e 'exit(isdefined(Base, :CancellationTokenSource) ? 0 : 1)' && modes="$modes 4"
# mutation check: modes 1 (fix) and 0 (stock) pass every test; each mutant fails at least one
for mode in $modes; do
    JULIA_GC_OLD_PAGES=$mode "$J" --startup-file=no -t 4 contrib/gc_old_pages_tests.jl > out/tests-mode-$mode.log 2>&1
    echo "TESTS mode $mode exit $?: $(rg -N '^TEST ' out/tests-mode-$mode.log | tr '\n' ' ')"
    JULIA_GC_OLD_PAGES=$mode JULIA_NUM_GC_THREADS=4,1 "$J" --startup-file=no -t 4 test/gc/old_pages_stress.jl > out/stress-mode-$mode.log 2>&1
    echo "STRESS mode $mode exit $?: $(rg -N 'old pages under random churn|Error|error' out/stress-mode-$mode.log | head -3 | tr '\n' ' ')"
done
# differential: counts after every collection must match stock; byte gaps must stay near the stock-to-stock gap
no_aslr=""; setarch "$(uname -m)" -R true 2>/dev/null && no_aslr="setarch $(uname -m) -R"
for run in $modes 0; do
    label=$run; [ -e out/trace-mode-$run.tsv ] && label=$run-again
    JULIA_GC_OLD_PAGES=$run $no_aslr "$J" --startup-file=no -t 1 --gcthreads=1 --heap-target-increment=64G contrib/gc_old_pages_differential.jl 1 2 3 4 > out/trace-mode-$label.tsv 2> out/trace-mode-$label.err
    echo "TRACE mode $label exit $?: $(tail -2 out/trace-mode-$label.err | tr '\n' ' ')"
done
"$J" --startup-file=no contrib/gc_old_pages_compare.jl out/trace-mode-0.tsv out/trace-mode-0-again.tsv $(for m in $modes; do [ "$m" = 0 ] || echo out/trace-mode-$m.tsv; done)
# timing: fix against stock, interleaved, fresh processes
for round in 1 2; do
    for mode in 1 0; do
        JULIA_GC_OLD_PAGES=$mode "$J" --startup-file=no -t "$cores" --gcthreads="$cores" contrib/gc_page_walk_repro.jl 2>&1 | tee out/repro-mode-$mode-round-$round.log | sed "s/^/REPRO round $round: /"
    done
done
# a distribution for later timing jobs
make -j"${MAKE_JOBS:-$cores}" binary-dist > out/binary-dist.log 2>&1 && tar --use-compress-program='zstd -T0 -10' -cf out/julia-gc-old-pages-linux-x86_64.tar.zst julia-*/ && echo "DIST $(du -h out/julia-gc-old-pages-linux-x86_64.tar.zst | cut -f1)"
