# Route omp through the billion-context proxy
function omp --wraps omp
    bili omp -- $argv
end
