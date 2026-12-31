module [
    Route,
    Solution,
    emptyRoute,
    emptySolution,
    evaluateRoute,
    evaluateSolution,
    isSolutionFeasible,
    totalSolutionDistance,
    totalSolutionCost,
]

import Types exposing [Distance, Time, Demand, NodeId, VehicleId, VehicleProfile]
import Problem exposing [Problem, getDistance, getTime, getCustomer, getDepot, validLeg, validNonnegative]

## A single vehicle delivery itinerary starting and ending at a depot
Route : {
    vehicleId : VehicleId,
    depotId : NodeId,
    customers : List NodeId,
    distance : Distance,
    duration : Time,
    load : Demand,
    capacityExcess : Demand,
    timeLateness : Time,
    isFeasible : Bool,
}

## A complete routing assignment across all vehicles in the fleet
Solution : {
    routes : List Route,
    unassigned : List NodeId,
    totalDistance : Distance,
    totalCost : F64,
    isFeasible : Bool,
}

## Create an empty route for a given vehicle profile
emptyRoute : VehicleProfile -> Route
emptyRoute = \vp -> {
    vehicleId: vp.id,
    depotId: vp.depotId,
    customers: [],
    distance: 0.0,
    duration: 0.0,
    load: 0,
    capacityExcess: 0,
    timeLateness: 0.0,
    isFeasible: Bool.true,
}

## Create an empty solution with no routes and no unassigned customers
emptySolution : {} -> Solution
emptySolution = \{} -> {
    routes: [],
    unassigned: [],
    totalDistance: 0.0,
    totalCost: 0.0,
    isFeasible: Bool.true,
}

## Evaluate the operational metrics, schedule feasibility, and cumulative load of a route
evaluateRoute : Problem, VehicleProfile, List NodeId -> Route
evaluateRoute = \problem, profile, customerIds ->
    depotId = profile.depotId
    matrix = problem.matrix

    # Active routes must depart inside both the depot and vehicle windows.
    # An idle vehicle has no travel or time charge.
    idle = emptyRoute profile
    when getDepot problem depotId is
        Err _ -> { idle & customers: customerIds, isFeasible: Bool.false }
        Ok depot ->
            start = Num.max profile.earliestStart depot.window.ready
            end = Num.min profile.latestEnd depot.window.due
            valid = validNonnegative profile.earliestStart && validNonnegative profile.latestEnd &&
                validNonnegative depot.window.ready && validNonnegative depot.window.due &&
                start <= end && profile.capacity >= 0 && depotId < matrix.dimension
            if List.is_empty customerIds then
                { idle & isFeasible: valid }
            else
                evaluateActiveRoute problem profile customerIds start end valid

evaluateActiveRoute : Problem, VehicleProfile, List NodeId, Time, Time, Bool -> Route
evaluateActiveRoute = \problem, profile, customerIds, start, end, valid ->
    depotId = profile.depotId
    matrix = problem.matrix

    # State carried during sequential stop evaluation
    initState = {
        currentNode: depotId,
        currentTime: start,
        currentLoad: 0,
        totalDist: 0.0,
        totalLateness: 0.0,
        capacityExcess: 0,
        validStops: valid,
        seen: [],
    }

    finalState = List.walk customerIds initState \acc, nextCustId ->
        when getCustomer problem nextCustId is
            Ok cust ->
                # Unknown customers never become a fictitious travel leg.
                legDist = getDistance matrix acc.currentNode nextCustId
                legTime = getTime matrix acc.currentNode nextCustId
                arrTime = acc.currentTime + legTime
                newDist = acc.totalDist + legDist
                # Time window handling: wait if arriving early, penalize if arriving late
                effectiveStart = if arrTime < cust.window.ready then cust.window.ready else arrTime
                lateness = if effectiveStart > cust.window.due then effectiveStart - cust.window.due else 0.0
                depTime = effectiveStart + cust.serviceDuration

                newLoad = acc.currentLoad + cust.demand
                excess = Num.max acc.capacityExcess (Num.max 0 (newLoad - profile.capacity))

                {
                    currentNode: nextCustId,
                    currentTime: depTime,
                    currentLoad: newLoad,
                    totalDist: newDist,
                    totalLateness: acc.totalLateness + lateness,
                    capacityExcess: excess,
                    validStops: acc.validStops && (List.contains acc.seen nextCustId == Bool.false) &&
                        validLeg matrix acc.currentNode nextCustId && validNonnegative cust.window.ready &&
                        validNonnegative cust.window.due && cust.window.ready <= cust.window.due &&
                        validNonnegative cust.serviceDuration && validNonnegative depTime && validNonnegative newDist && newLoad >= 0,
                    seen: List.append acc.seen nextCustId,
                }

            Err _ ->
                { acc & validStops: Bool.false }

    # Return leg from last customer back to depot
    returnDist = getDistance matrix finalState.currentNode depotId
    returnTime = getTime matrix finalState.currentNode depotId
    finishTime = finalState.currentTime + returnTime
    totalRouteDist = finalState.totalDist + returnDist

    # Check depot closing time lateness
    depotLateness =
        if finishTime > end then
            finishTime - end
        else
            0.0

    totalLateness = finalState.totalLateness + depotLateness
    isFeasible = finalState.validStops && validLeg matrix finalState.currentNode depotId &&
        validNonnegative finishTime && validNonnegative totalRouteDist &&
        (finalState.capacityExcess == 0) && (totalLateness <= 0.0)

    {
        vehicleId: profile.id,
        depotId,
        customers: customerIds,
        distance: totalRouteDist,
        duration: finishTime - start,
        load: finalState.currentLoad,
        capacityExcess: finalState.capacityExcess,
        timeLateness: totalLateness,
        isFeasible,
    }

## Evaluate an entire multi-route fleet solution
evaluateSolution : Problem, List (List NodeId), List NodeId -> Solution
evaluateSolution = \problem, routeCustomerLists, unassigned ->
    fleet = problem.fleet

    # Routes are positional: an omitted trailing vehicle is idle, but a
    # route without a real vehicle is invalid, never assigned a fake profile.
    routes = List.walk_with_index routeCustomerLists [] \acc, custIds, idx ->
        when List.get fleet idx is
            Ok vp -> List.append acc (evaluateRoute problem vp custIds)
            Err _ -> acc

    totalDist = List.walk routes 0.0 \acc, r -> acc + r.distance

    totalCost = List.walk_with_index routes 0.0 \acc, r, idx ->
        when List.get fleet idx is
            Ok vp ->
                fixed = if List.is_empty r.customers then 0.0 else vp.fixedCost
                distCost = r.distance * vp.distanceCostPerUnit
                capPenalty = Num.to_f64 r.capacityExcess * 1000.0
                timePenalty = r.timeLateness * 100.0
                acc + fixed + distCost + capPenalty + timePenalty
            Err _ -> acc

    # Every problem customer must occur once across assigned and unassigned
    # identifiers. Unknown identifiers and extra routes are separate errors.
    allIds = List.concat (List.join routeCustomerLists) unassigned
    missingOrRepeated = List.walk problem.customers 0 \acc, cust ->
        occurrences = List.walk allIds 0 \n, id -> if id == cust.id then n + 1 else n
        difference = if occurrences > 1 then occurrences - 1 else 1 - occurrences
        acc + difference
    unknownIds = List.walk allIds 0 \acc, id ->
        when getCustomer problem id is
            Ok _ -> acc
            Err _ -> acc + 1
    extraRoutes = if List.len routeCustomerLists > List.len fleet then List.len routeCustomerLists - List.len fleet else 0
    cardinalityMismatch = if List.len allIds == List.len problem.customers then 0 else 1
    structuralErrors = missingOrRepeated + unknownIds + extraRoutes + cardinalityMismatch

    unassignedPenalty = Num.to_f64 (List.len unassigned) * 10000.0
    structuralPenalty = Num.to_f64 structuralErrors * 10000.0
    allRoutesFeasible = List.walk routes Bool.true \acc, r -> acc && r.isFeasible
    isFeasible = allRoutesFeasible && List.is_empty unassigned && structuralErrors == 0

    {
        routes,
        unassigned,
        totalDistance: totalDist,
        totalCost: totalCost + unassignedPenalty + structuralPenalty,
        isFeasible,
    }

## Check if solution violates zero constraints
isSolutionFeasible : Solution -> Bool
isSolutionFeasible = \sol -> sol.isFeasible

## Sum of distances across all active routes
totalSolutionDistance : Solution -> Distance
totalSolutionDistance = \sol -> sol.totalDistance

## Objective function cost
totalSolutionCost : Solution -> F64
totalSolutionCost = \sol -> sol.totalCost

expect
    d0 = { id: 0, coord: { x: 0.0, y: 0.0 }, window: { ready: 0.0, due: 1000.0 } }
    c1 = { id: 1, coord: { x: 10.0, y: 0.0 }, demand: 5, window: { ready: 0.0, due: 500.0 }, serviceDuration: 10.0 }
    v1 = { id: 1, capacity: 20, depotId: 0, earliestStart: 0.0, latestEnd: 1000.0, fixedCost: 50.0, distanceCostPerUnit: 1.0 }

    mat = {
        dimension: 2,
        distances: [0.0, 10.0, 10.0, 0.0],
        travelTimes: [0.0, 10.0, 10.0, 0.0],
    }

    prob = Problem.createProblem [d0] [c1] [v1] mat

    r = evaluateRoute prob v1 [1]

    # Total distance: 0 -> 1 (10) + 1 -> 0 (10) = 20
    distOk = r.distance > 19.999 && r.distance < 20.001
    loadOk = r.load == 5
    feasOk = r.isFeasible == Bool.true

    distOk && loadOk && feasOk

expect
    # Empty route has zero distance
    v1 = { id: 1, capacity: 20, depotId: 0, earliestStart: 0.0, latestEnd: 1000.0, fixedCost: 50.0, distanceCostPerUnit: 1.0 }
    r0 = emptyRoute v1
    r0.distance >= 0.0 && r0.distance < 0.001 && r0.isFeasible == Bool.true


expect
    d0 = { id: 0, coord: { x: 0.0, y: 0.0 }, window: { ready: 0.0, due: 1000.0 } }
    c1 = { id: 1, coord: { x: 10.0, y: 0.0 }, demand: 5, window: { ready: 0.0, due: 500.0 }, serviceDuration: 10.0 }
    v1 = { id: 1, capacity: 20, depotId: 0, earliestStart: 0.0, latestEnd: 1000.0, fixedCost: 7.0, distanceCostPerUnit: 2.0 }
    mat = { dimension: 2, distances: [0.0, 10.0, 10.0, 0.0], travelTimes: [0.0, 10.0, 10.0, 0.0] }
    prob = Problem.createProblem [d0] [c1] [v1] mat
    valid = evaluateSolution prob [[1]] []
    valid.isFeasible && valid.totalCost > 46.999 && valid.totalCost < 47.001

expect
    d0 = { id: 0, coord: { x: 0.0, y: 0.0 }, window: { ready: 0.0, due: 1000.0 } }
    c1 = { id: 1, coord: { x: 10.0, y: 0.0 }, demand: 5, window: { ready: 0.0, due: 500.0 }, serviceDuration: 10.0 }
    v1 = { id: 1, capacity: 20, depotId: 0, earliestStart: 0.0, latestEnd: 1000.0, fixedCost: 7.0, distanceCostPerUnit: 2.0 }
    mat = { dimension: 2, distances: [0.0, 10.0, 10.0, 0.0], travelTimes: [0.0, 10.0, 10.0, 0.0] }
    prob = Problem.createProblem [d0] [c1] [v1] mat
    (evaluateSolution prob [[]] []).isFeasible == Bool.false

expect
    d0 = { id: 0, coord: { x: 0.0, y: 0.0 }, window: { ready: 0.0, due: 1000.0 } }
    c1 = { id: 1, coord: { x: 10.0, y: 0.0 }, demand: 5, window: { ready: 0.0, due: 500.0 }, serviceDuration: 10.0 }
    v1 = { id: 1, capacity: 20, depotId: 0, earliestStart: 0.0, latestEnd: 1000.0, fixedCost: 7.0, distanceCostPerUnit: 2.0 }
    mat = { dimension: 2, distances: [0.0, 10.0, 10.0, 0.0], travelTimes: [0.0, 10.0, 10.0, 0.0] }
    prob = Problem.createProblem [d0] [c1] [v1] mat
    (evaluateSolution prob [[1, 1]] []).isFeasible == Bool.false

expect
    d0 = { id: 0, coord: { x: 0.0, y: 0.0 }, window: { ready: 0.0, due: 1000.0 } }
    c1 = { id: 1, coord: { x: 10.0, y: 0.0 }, demand: 5, window: { ready: 0.0, due: 500.0 }, serviceDuration: 10.0 }
    v1 = { id: 1, capacity: 20, depotId: 0, earliestStart: 0.0, latestEnd: 1000.0, fixedCost: 7.0, distanceCostPerUnit: 2.0 }
    mat = { dimension: 2, distances: [0.0, 10.0, 10.0, 0.0], travelTimes: [0.0, 10.0, 10.0, 0.0] }
    prob = Problem.createProblem [d0] [c1] [v1] mat
    (evaluateRoute prob v1 [1, 9]).isFeasible == Bool.false &&
        (evaluateSolution prob [[], [1]] []).isFeasible == Bool.false


# Independent literal partition oracle over all pairs of length-zero,
# length-one and length-two lists of two customers and an unknown identifier.
expect
    d0 = { id: 0, coord: { x: 0.0, y: 0.0 }, window: { ready: 0.0, due: 1000.0 } }
    c1 = { id: 1, coord: { x: 10.0, y: 0.0 }, demand: 5, window: { ready: 0.0, due: 500.0 }, serviceDuration: 10.0 }
    c2 = { id: 2, coord: { x: 20.0, y: 0.0 }, demand: 7, window: { ready: 0.0, due: 500.0 }, serviceDuration: 10.0 }
    v1 = { id: 1, capacity: 30, depotId: 0, earliestStart: 0.0, latestEnd: 1000.0, fixedCost: 7.0, distanceCostPerUnit: 2.0 }
    v2 = { id: 2, capacity: 30, depotId: 0, earliestStart: 0.0, latestEnd: 1000.0, fixedCost: 11.0, distanceCostPerUnit: 3.0 }
    mat = {
        dimension: 3,
        distances: [0.0, 10.0, 20.0, 10.0, 0.0, 10.0, 20.0, 10.0, 0.0],
        travelTimes: [0.0, 10.0, 20.0, 10.0, 0.0, 10.0, 20.0, 10.0, 0.0],
    }
    prob = Problem.createProblem [d0] [c1, c2] [v1, v2] mat
    choices = [[], [1], [2], [9], [1, 1], [1, 2], [1, 9], [2, 1], [2, 2], [2, 9], [9, 1], [9, 2], [9, 9]]
    verified = List.walk choices Bool.true \acc, a ->
        List.walk choices acc \good, b ->
            expected = (List.is_empty a && (b == [1, 2] || b == [2, 1])) ||
                (List.is_empty b && (a == [1, 2] || a == [2, 1])) ||
                (a == [1] && b == [2]) || (a == [2] && b == [1])
            good && (evaluateSolution prob [a, b] []).isFeasible == expected
    pairCost = (evaluateSolution prob [[1], [2]] []).totalCost
    verified && List.len choices == 13 && pairCost > 177.999 && pairCost < 178.001

# The depot opens at 20; the first customer waits until 40.
scheduleFixture : {} -> { problem : Problem, profile : VehicleProfile }
scheduleFixture = \{} ->
    d0 = { id: 0, coord: { x: 0.0, y: 0.0 }, window: { ready: 20.0, due: 65.0 } }
    c1 = { id: 1, coord: { x: 1.0, y: 0.0 }, demand: 4, window: { ready: 40.0, due: 40.0 }, serviceDuration: 5.0 }
    c2 = { id: 2, coord: { x: 2.0, y: 0.0 }, demand: 3, window: { ready: 0.0, due: 50.0 }, serviceDuration: 5.0 }
    vp = { id: 1, capacity: 7, depotId: 0, earliestStart: 0.0, latestEnd: 100.0, fixedCost: 7.0, distanceCostPerUnit: 2.0 }
    mat = { dimension: 3, distances: [9.0, 2.0, 3.0, 2.0, 0.0, 4.0, 3.0, 4.0, 0.0], travelTimes: [9.0, 10.0, 10.0, 10.0, 0.0, 5.0, 10.0, 5.0, 0.0] }
    { problem: Problem.createProblem [d0] [c1, c2] [vp] mat, profile: vp }

expect
    { problem, profile } = scheduleFixture {}
    route = evaluateRoute problem profile [1, 2]
    route.isFeasible && route.duration > 44.999 && route.duration < 45.001 && route.distance > 8.999 && route.distance < 9.001

expect
    { problem, profile } = scheduleFixture {}
    route = evaluateRoute problem { profile & earliestStart: 31.0 } [1, 2]
    route.isFeasible == Bool.false

expect
    { problem, profile } = scheduleFixture {}
    route = evaluateRoute problem { profile & latestEnd: 64.0 } [1, 2]
    route.isFeasible == Bool.false

expect
    { problem, profile } = scheduleFixture {}
    route = evaluateRoute problem profile []
    route.isFeasible && route.distance < 0.001 && route.duration < 0.001

expect
    { problem, profile } = scheduleFixture {}
    (evaluateRoute { problem & depots: [] } profile [1, 2]).isFeasible == Bool.false

expect
    { problem, profile } = scheduleFixture {}
    oldMatrix = problem.matrix
    matrix = { oldMatrix & travelTimes: [9.0, -10.0, 10.0, 10.0, 0.0, 5.0, 10.0, 5.0, 0.0] }
    (evaluateRoute { problem & matrix } profile [1, 2]).isFeasible == Bool.false

expect
    { problem, profile } = scheduleFixture {}
    oldMatrix = problem.matrix
    matrix = { oldMatrix & distances: [9.0, 2.0, 3.0, 2.0, 0.0, 4.0, -3.0, 4.0, 0.0] }
    (evaluateRoute { problem & matrix } profile [1, 2]).isFeasible == Bool.false

expect
    { problem, profile } = scheduleFixture {}
    depot = { id: 0, coord: { x: 0.0, y: 0.0 }, window: { ready: 20.0, due: 64.0 } }
    (evaluateRoute { problem & depots: [depot] } profile [1, 2]).isFeasible == Bool.false
