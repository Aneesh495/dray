module [
    DynamicOrder,
    FleetStatus,
    insertUrgentOrder,
    replanActiveFleet,
]

import Types exposing [NodeId, Time]
import Problem exposing [Problem, Customer, getCustomer]
import Solution exposing [evaluateSolution]
import RepairOperators exposing [greedyRepair]

DynamicOrder : {
    orderId : U64,
    customer : Customer,
    receivedTime : Time,
    isUrgent : Bool,
}

FleetStatus : {
    currentSimTime : Time,
    completedStops : List (List NodeId),
    pendingStops : List (List NodeId),
}

## Insert an incoming dynamic order into the active fleet with minimal disruption
insertUrgentOrder : Problem, FleetStatus, DynamicOrder -> Result FleetStatus [InsertionInfeasible]
insertUrgentOrder = \problem, fleetStatus, order ->
    newCustId = order.customer.id
    completed = List.join fleetStatus.completedStops
    pending = List.join fleetStatus.pendingStops

    # A pre-indexed customer can be activated once; neither a duplicate
    # active ID nor conflicting data for an existing ID may create a second stop.
    if List.contains completed newCustId || List.contains pending newCustId then
        Err InsertionInfeasible
    else
        customerSet = when getCustomer problem newCustId is
            Ok existing ->
                if sameCustomer existing order.customer then Ok problem.customers else Err InsertionInfeasible
            Err _ -> Ok (List.append problem.customers order.customer)

        when customerSet is
            Err _ -> Err InsertionInfeasible
            Ok customers ->
                activeCustomers = List.drop_if customers \cust -> List.contains completed cust.id
                activeProblem = { problem & customers: activeCustomers }
                repairedSolution = greedyRepair activeProblem fleetStatus.pendingStops [newCustId]

                if repairedSolution.isFeasible then
                    newPending = List.map repairedSolution.routes \r -> r.customers
                    Ok {
                        currentSimTime: fleetStatus.currentSimTime,
                        completedStops: fleetStatus.completedStops,
                        pendingStops: newPending,
                    }
                else
                    Err InsertionInfeasible

sameNumber : F64, F64 -> Bool
sameNumber = \a, b -> a <= b && a >= b

sameCustomer : Customer, Customer -> Bool
sameCustomer = \a, b ->
    a.id == b.id && a.demand == b.demand &&
        sameNumber a.coord.x b.coord.x && sameNumber a.coord.y b.coord.y &&
        sameNumber a.window.ready b.window.ready && sameNumber a.window.due b.window.due &&
        sameNumber a.serviceDuration b.serviceDuration

## Re-plan remaining pending stops across the fleet using ALNS or local search
replanActiveFleet : Problem, FleetStatus -> FleetStatus
replanActiveFleet = \problem, fleetStatus ->
    # Evaluate current pending stops
    currentSol = evaluateSolution problem fleetStatus.pendingStops []

    # If pending stops are valid, re-pack or improve them
    {
        currentSimTime: fleetStatus.currentSimTime,
        completedStops: fleetStatus.completedStops,
        pendingStops: List.map currentSol.routes \r -> r.customers,
    }

expect
    d0 = { id: 0, coord: { x: 0.0, y: 0.0 }, window: { ready: 0.0, due: 1000.0 } }
    c1 = { id: 1, coord: { x: 5.0, y: 0.0 }, demand: 3, window: { ready: 0.0, due: 500.0 }, serviceDuration: 5.0 }
    v1 = { id: 1, capacity: 20, depotId: 0, earliestStart: 0.0, latestEnd: 1000.0, fixedCost: 50.0, distanceCostPerUnit: 1.0 }

    mat = {
        dimension: 3,
        distances: [0.0, 5.0, 10.0, 5.0, 0.0, 5.0, 10.0, 5.0, 0.0],
        travelTimes: [0.0, 5.0, 10.0, 5.0, 0.0, 5.0, 10.0, 5.0, 0.0],
    }

    prob = Problem.createProblem [d0] [c1] [v1] mat

    status0 = {
        currentSimTime: 50.0,
        completedStops: [[]],
        pendingStops: [[1]],
    }

    newCust = {
        id: 2,
        coord: { x: 10.0, y: 0.0 },
        demand: 4,
        window: { ready: 50.0, due: 500.0 },
        serviceDuration: 5.0,
    }

    order = {
        orderId: 101,
        customer: newCust,
        receivedTime: 55.0,
        isUrgent: Bool.true,
    }

    when insertUrgentOrder prob status0 order is
        Ok updated ->
            # Pending stops should now contain both 1 and 2
            when List.first updated.pendingStops is
                Ok r0 -> List.len r0 == 2
                Err _ -> Bool.false

        Err _ ->
            Bool.false
