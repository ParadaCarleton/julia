# Compare differential traces against a reference trace: `julia gc_old_pages_compare.jl REFERENCE TRACE...`.
# Print one `DIFF` line per trace: rows whose counts differ, and the largest byte gaps.
# Address-dependent hash tables in the runtime let two runs of one mode differ by a few bytes,
# so compare byte gaps against the gap between two stock runs.
function rows(path)
    lines = readlines(path)
    header = split(lines[1], '\t')
    return [Dict(zip(header, split(line, '\t'))) for line in lines[2:end] if count('\t', line) == length(header) - 1]
end
gap(a, b, column) = abs(parse(Int, a[column]) - parse(Int, b[column]))
reference = rows(ARGS[1])
for path in ARGS[2:end]
    trace = rows(path)
    n = min(length(trace), length(reference))
    exact = ("seed", "step", "kind", "finalized", "pauses", "full_sweeps")
    differing = count(i -> any(c -> trace[i][c] != reference[i][c], exact), 1:n)
    first_diff = findfirst(i -> any(c -> trace[i][c] != reference[i][c], exact), 1:n)
    where_diff = first_diff === nothing ? "none" : "seed $(reference[first_diff]["seed"]) step $(reference[first_diff]["step"])"
    live_gap = maximum(i -> gap(trace[i], reference[i], "live_bytes"), 1:n; init=0)
    pool_gap = maximum(i -> gap(trace[i], reference[i], "pool_live_bytes"), 1:n; init=0)
    println("DIFF $(basename(path)): rows $(length(trace)) of $(length(reference)); count rows differing $differing of $n (first: $where_diff); ",
        "largest gap: live_bytes $live_gap, pool_live_bytes $pool_gap")
end
