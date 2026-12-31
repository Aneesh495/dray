# Native route schedule contract

For each assigned vehicle, the initial departure time is the maximum of
the vehicle shift start and its depot opening time. The final return
must be no later than the minimum of their closing times.

For each stop, compute arrival from the preceding departure plus the
matrix travel time, then choose the later of arrival and the customer's
ready time. This service start must not exceed the due time; departure
adds the service duration. Equality at the deadline is accepted.
Route duration is measured from actual initial departure, including
waiting, service, and the return leg. An idle vehicle makes no leg
and has zero duration and distance.

Matrix coordinates are checked separately before row-major indexing.
A missing entry, negative or nonfinite metric cannot be a feasible leg.
The numeric compatibility lookup retains its sentinel for heuristic
scoring; the route checks explicit validity instead of comparing the
sentinel. This avoids confusing a missing leg with a finite large value.
Demand is a signed change in cumulative onboard load, starting at zero;
negative cumulative load and peak load above capacity are infeasible.
This does not model pickup-delivery precedence, loading at the depot,
or exact decimal timing. Time and distances are binary64 values.

The fixed two-customer fixture departs at 20, arrives at 30, waits to 40,
departs at 45, reaches the next stop at 50 and departs at 55, and
returns at 65. It has duration 45 and distance 9. Tests also distinguish
the exact deadline from a 64-unit shift/depot cutoff, absent depots,
invalid outbound and return entries, and a nonzero diagonal on idle.
The Roc native evaluator is tested separately from the C CLI and
Python bindings; this is not a claim of cross-implementation equivalence.
