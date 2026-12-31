# Bounded exact ordered-fleet reference

The regular engine's construction, ALNS and local-search pipeline is a
heuristic; its output is not a certificate of global optimality.
`Engine.exactSmallSolve` adds a separate native exhaustive reference
for at most five customers and three labeled vehicle slots.

For n distinct customer identifiers and m positive slots the complete
ordered assignments are n! times binomial(n+m-1,m-1). Each can be
represented uniquely by a permutation and a weak composition of its
length across the vehicles; empty routes occupy their own slot.
The recursive search chooses the next remaining identifier or closes
the current slot, with the final slot closed only when all customers
are assigned. It evaluates every full assignment using the current
native schedule and fleet feasibility rules. Only feasible solutions
with finite nonnegative costs are eligible; negative/nonfinite vehicle
costs are rejected before search. The result reports complete assignments
visited and feasible assignments. It is not a separate proof checker
for the physical model or floating-point arithmetic.

Ascending identifier order and a fixed close-before-append traversal
make cost ties deterministic, independent of customer input order.
There is no branch-and-bound pruning, so the search stays deliberately
small: at five customers and three vehicles at most 2,520 complete
assignments. Memory consists of recursion state and the current best
solution, not a materialized list of permutations. No real dispatcher
or network adapter is invoked. The native tests use literal two- and
three-customer optima and enumerate six and 24 assignments respectively.

Additional controls include a unique feasible partition up to ordering,
an impossible capacity, and all 2,520 complete assignments at the
supported five-customer/three-vehicle limit, with literal cost seven.
