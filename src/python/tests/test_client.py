"""Tests for Dray Python SDK client and models."""

import sys
import unittest
from unittest.mock import MagicMock
from pathlib import Path
from pydray.models import Coord, TimeWindow, Customer, Depot, Vehicle, Problem, Route, Solution
from pydray.client import CDrayConfig, DrayClient
from pydray.generator import generate_instance
from pydray.visualizer import export_geojson

class TestDrayClient(unittest.TestCase):
    def setUp(self):
        self.client = DrayClient()

    def test_native_library_uses_platform_filename(self):
        expected = "libdray.dylib" if sys.platform == "darwin" else "libdray.so"
        self.assertIsNotNone(self.client._lib, "build the native library before running the SDK tests")
        self.assertEqual(Path(self.client._lib._name).name, expected)

    def test_native_add_failure_cannot_become_a_successful_partial_solution(self):
        problem = generate_instance(num_customers=1, num_vehicles=1, vehicle_capacity=50, seed=1)
        native = MagicMock()
        native.dray_problem_create.return_value = 1
        native.dray_problem_add_customer.return_value = False
        native.dray_default_config.return_value = CDrayConfig()
        native.dray_solve.side_effect = AssertionError("continued after native setup failure")
        self.client._lib = native
        with self.assertRaisesRegex(RuntimeError, "could not add customer"):
            self.client.solve(problem)
        native.dray_solve.assert_not_called()
        native.dray_problem_free.assert_called_once_with(1)

    def test_solve_rejects_invalid_iteration_counts_before_native_calls(self):
        problem = generate_instance(num_customers=1, num_vehicles=1, seed=1)
        native = MagicMock()
        self.client._lib = native
        for value in (-1, 2**64, 1.5, True):
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, "iterations"):
                self.client.solve(problem, iterations=value)
        native.dray_problem_create.assert_not_called()

    def test_solve_simple_instance(self):
        d0 = Depot(id=0, coord=Coord(0.0, 0.0), window=TimeWindow(0.0, 1000.0))
        c1 = Customer(id=1, coord=Coord(1000.0, 0.0), demand=5, window=TimeWindow(0.0, 500.0), service_duration=10.0)
        c2 = Customer(id=2, coord=Coord(2000.0, 0.0), demand=8, window=TimeWindow(0.0, 500.0), service_duration=10.0)
        v1 = Vehicle(id=1, capacity=20, depot_id=0, earliest_start=0.0, latest_end=1000.0, fixed_cost=50.0)

        prob = Problem(depots=[d0], customers=[c1, c2], fleet=[v1])
        sol = self.client.solve(prob, iterations=10)

        self.assertTrue(sol.is_feasible)
        self.assertAlmostEqual(sol.total_distance, 4000.0, delta=10.0)
        self.assertEqual(len(sol.routes), 1)
        self.assertEqual(sol.routes[0].customers, [1, 2])

    def test_native_euclidean_distance_preserves_small_finite_coordinates(self):
        for scale in (1.0, 1e-200):
            with self.subTest(scale=scale):
                window = TimeWindow(0.0, 1000.0)
                problem = Problem(
                    depots=[Depot(0, Coord(0.0, 0.0), window)],
                    customers=[Customer(1, Coord(3*scale, 4*scale), 1, window, 0.0)],
                    fleet=[Vehicle(id=1, capacity=10, depot_id=0, earliest_start=0.0, latest_end=1000.0)],
                )
                solution = self.client.solve(problem, iterations=0)
                self.assertTrue(solution.is_feasible)
                self.assertEqual(solution.routes[0].customers, [1])
                self.assertAlmostEqual(solution.total_distance / scale, 10.0, places=12)
                self.assertAlmostEqual(solution.routes[0].distance / scale, 10.0, places=12)

    def test_solution_reports_the_ids_that_could_not_be_assigned(self):
        window = TimeWindow(0.0, 1000.0)
        problem = Problem(
            depots=[Depot(id=0, coord=Coord(0.0, 0.0), window=window)],
            customers=[
                Customer(id=1, coord=Coord(100.0, 0.0), demand=20, window=window, service_duration=0.0),
                Customer(id=2, coord=Coord(200.0, 0.0), demand=2, window=window, service_duration=0.0),
                Customer(id=3, coord=Coord(300.0, 0.0), demand=30, window=window, service_duration=0.0),
            ],
            fleet=[Vehicle(id=7, capacity=10, depot_id=0, earliest_start=0.0, latest_end=1000.0)],
        )
        solution = self.client.solve(problem, iterations=0)
        self.assertFalse(solution.is_feasible)
        self.assertEqual(solution.routes[0].customers, [2])
        self.assertEqual(solution.metrics.unassigned_count, 2)
        self.assertEqual(solution.unassigned, [1, 3])

    def test_generator_and_geojson_export(self):
        prob = generate_instance(num_customers=10, num_vehicles=3, vehicle_capacity=50, seed=123)
        self.assertEqual(len(prob.customers), 10)
        self.assertEqual(len(prob.fleet), 3)

        sol = self.client.solve(prob, iterations=20)
        geo = export_geojson(prob, sol)
        self.assertEqual(geo["type"], "FeatureCollection")
        self.assertTrue(len(geo["features"]) > 10)

class TestGeneratorInputs(unittest.TestCase):
    def test_invalid_counts_and_capacity_do_not_create_misleading_instances(self):
        for field, values in (("num_customers", (-1, 1.5, True)),
                              ("num_vehicles", (-1, 1.5, True)),
                              ("vehicle_capacity", (0, -1, 1.5, True))):
            for value in values:
                with self.subTest(field=field, value=value), self.assertRaisesRegex(ValueError, field):
                    generate_instance(**{field: value})

    def test_empty_problem_and_deterministic_valid_generation(self):
        problem = generate_instance(num_customers=0, num_vehicles=0)
        self.assertEqual(problem.customers, [])
        self.assertEqual(problem.fleet, [])
        self.assertEqual(generate_instance(seed=23), generate_instance(seed=23))


class TestRouteGeoJSON(unittest.TestCase):
    def test_customer_id_does_not_override_the_depot_coordinates(self):
        window = TimeWindow(0.0, 500.0)
        problem = Problem(
            depots=[Depot(7, Coord(1000.0, 2000.0), window)],
            customers=[Customer(7, Coord(3000.0, 4000.0), 4, window, 0.0)],
            fleet=[],
        )
        route = Route(2, 7, [7], 6000.0, 20.0, 4, 0, 0.0, True)
        geometry = export_geojson(problem, Solution(routes=[route]))["features"][-1]["geometry"]
        self.assertEqual(geometry["coordinates"], [[1.0, 2.0], [3.0, 4.0], [1.0, 2.0]])


if __name__ == "__main__":
    unittest.main()
