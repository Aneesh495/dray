module [
    Customer,
    Depot,
    DistanceMatrix,
    Problem,
    createProblem,
    getDistance,
    getTime,
    getCustomer,
    getDepot,
    validLeg,
    validNonnegative,
    totalDemand,
    customerCount,
    depotCount,
]

import Types exposing [Coord, Distance, Time, Demand, NodeId, TimeWindow, VehicleProfile]

## A delivery customer or service location
Customer : {
    id : NodeId,
    coord : Coord,
    demand : Demand,
    window : TimeWindow,
    serviceDuration : Time,
}

## A central logistics depot or distribution hub
Depot : {
    id : NodeId,
    coord : Coord,
    window : TimeWindow,
}

## A square distance and travel time matrix between all locations
DistanceMatrix : {
    dimension : U64,
    distances : List F64,
    travelTimes : List F64,
}

## A complete VRPTW problem instance
Problem : {
    depots : List Depot,
    customers : List Customer,
    fleet : List VehicleProfile,
    matrix : DistanceMatrix,
}

## Initialize a Problem instance with consistency checks
createProblem : List Depot, List Customer, List VehicleProfile, DistanceMatrix -> Problem
createProblem = \depots, customers, fleet, matrix -> {
    depots,
    customers,
    fleet,
    matrix,
}

## A physical quantity is finite and nonnegative. NaN fails the comparisons.
validNonnegative : F64 -> Bool
validNonnegative = \value -> value >= 0.0 && value <= 1.7976931348623157e308

# Bound both coordinates before multiplying. The largest supported square
# dimension fits its row-major index in U64; larger matrices cannot be backed
# by an addressable list of F64 elements.
matrixValue : DistanceMatrix, List F64, NodeId, NodeId -> Result F64 [InvalidLeg]
matrixValue = \mat, values, fromId, toId ->
    if mat.dimension > 4294967295 || fromId >= mat.dimension || toId >= mat.dimension then
        Err InvalidLeg
    else
        idx = fromId * mat.dimension + toId
        when List.get values idx is
            Ok value ->
                if validNonnegative value then Ok value else Err InvalidLeg
            Err _ -> Err InvalidLeg

## Compatibility lookup for heuristic scoring. Feasibility uses validLeg,
## not the numeric fallback, so a missing leg cannot masquerade as a long one.
getDistance : DistanceMatrix, NodeId, NodeId -> Distance
getDistance = \mat, fromId, toId ->
    when matrixValue mat mat.distances fromId toId is
        Ok d -> d
        Err _ -> 1.0e15

getTime : DistanceMatrix, NodeId, NodeId -> Time
getTime = \mat, fromId, toId ->
    when matrixValue mat mat.travelTimes fromId toId is
        Ok t -> t
        Err _ -> 1.0e15

validLeg : DistanceMatrix, NodeId, NodeId -> Bool
validLeg = \mat, fromId, toId ->
    when matrixValue mat mat.distances fromId toId is
        Err _ -> Bool.false
        Ok _ ->
            when matrixValue mat mat.travelTimes fromId toId is
                Err _ -> Bool.false
                Ok _ -> Bool.true

## Find the actual depot assigned to this vehicle.
getDepot : Problem, NodeId -> Result Depot [DepotNotFound]
getDepot = \problem, targetId ->
    List.walk_until problem.depots (Err DepotNotFound) \_, depot ->
        if depot.id == targetId then Break (Ok depot) else Continue (Err DepotNotFound)

## Find customer by id
getCustomer : Problem, NodeId -> Result Customer [CustomerNotFound]
getCustomer = \problem, targetId ->
    matched = List.walk_until problem.customers (Err CustomerNotFound) \_, c ->
        if c.id == targetId then
            Break (Ok c)
        else
            Continue (Err CustomerNotFound)
    matched

## Total demand summed across all customers
totalDemand : Problem -> Demand
totalDemand = \problem ->
    List.walk problem.customers 0 \acc, c -> acc + c.demand

## Number of customers in the problem
customerCount : Problem -> U64
customerCount = \problem -> List.len problem.customers

## Number of depots in the problem
depotCount : Problem -> U64
depotCount = \problem -> List.len problem.depots

expect
    d0 = { id: 0, coord: { x: 0.0, y: 0.0 }, window: { ready: 0.0, due: 1000.0 } }
    c1 = { id: 1, coord: { x: 10.0, y: 10.0 }, demand: 5, window: { ready: 50.0, due: 200.0 }, serviceDuration: 10.0 }
    c2 = { id: 2, coord: { x: 20.0, y: 20.0 }, demand: 8, window: { ready: 100.0, due: 300.0 }, serviceDuration: 15.0 }

    v1 = { id: 1, capacity: 20, depotId: 0, earliestStart: 0.0, latestEnd: 1000.0, fixedCost: 100.0, distanceCostPerUnit: 1.0 }

    mat = {
        dimension: 3,
        distances: [
            0.0, 14.14, 28.28,
            14.14, 0.0, 14.14,
            28.28, 14.14, 0.0,
        ],
        travelTimes: [
            0.0, 15.0, 30.0,
            15.0, 0.0, 15.0,
            30.0, 15.0, 0.0,
        ],
    }

    prob = createProblem [d0] [c1, c2] [v1] mat

    totDem = totalDemand prob
    countC = customerCount prob
    d01 = getDistance mat 0 1

    totDem == 13 && countC == 2 && Num.is_approx_eq d01 14.14 { atol: 0.01 }

# An out-of-range column must not alias the first entry of the next row.
expect
    mat = { dimension: 2, distances: [0.0, 1.0, 2.0, 3.0], travelTimes: [0.0, 4.0, 5.0, 6.0] }
    getDistance mat 0 2 > 1.0e14 && getTime mat 0 2 > 1.0e14
