module [ExactResult, solve]

import Types exposing [NodeId]
import Problem exposing [Problem, validNonnegative]
import Solution exposing [Solution, evaluateSolution]

## A bounded exhaustive evaluation certificate. Counts refer to full
## ordered assignments visited, not elapsed time or heuristic iterations.
ExactResult : { solution : Solution, evaluated : U64, feasible : U64 }

SearchState : { best : [NoPlan, Found Solution], evaluated : U64, feasible : U64 }

## At most five customers and three labeled vehicle slots.
solve : Problem -> Result ExactResult [TooLarge, NoFeasiblePlan, InvalidCost]
solve = \problem ->
    slots = List.len problem.fleet
    count = List.len problem.customers
    if count > 5 || slots > 3 then
        Err TooLarge
    else
        validCosts = List.walk problem.fleet Bool.true \acc, vp ->
            acc && validNonnegative vp.fixedCost && validNonnegative vp.distanceCostPerUnit
        if validCosts == Bool.false then
            Err InvalidCost
        else
            ids = List.map problem.customers \c -> c.id
            ordered = List.sort_with ids \a, b -> if a < b then LT else if a > b then GT else EQ
            initial = { best: NoPlan, evaluated: 0, feasible: 0 }
            result = search problem slots ordered [] [] initial
            when result.best is
                NoPlan -> Err NoFeasiblePlan
                Found solution -> Ok { solution, evaluated: result.evaluated, feasible: result.feasible }

# Each branch either closes the current labeled vehicle route or appends
# exactly one remaining customer. Empty routes retain their own slot.
# Every permutation/cut combination is visited once. For equal objective
# values the first complete assignment in this deterministic order wins.
search : Problem, U64, List NodeId, List NodeId, List (List NodeId), SearchState -> SearchState
search = \problem, slots, remaining, current, finished, acc ->
    used = List.len finished
    if used == slots then
        if List.is_empty remaining && List.is_empty current then
            candidate = evaluateSolution problem finished []
            advanced = { acc & evaluated: acc.evaluated + 1 }
            if candidate.isFeasible && validNonnegative candidate.totalCost then
                next = { advanced & feasible: advanced.feasible + 1 }
                when next.best is
                    NoPlan -> { next & best: Found candidate }
                    Found best ->
                        if candidate.totalCost < best.totalCost then
                            { next & best: Found candidate }
                        else
                            next
            else
                advanced
        else
            acc
    else
        closed =
            if used + 1 < slots || List.is_empty remaining then
                search problem slots remaining [] (List.append finished current) acc
            else
                acc
        List.walk_with_index remaining closed \state, id, idx ->
            search problem slots (List.drop_at remaining idx) (List.append current id) finished state
