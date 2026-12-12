"""Tests for Dray Python SDK client and models."""

import sys
import unittest
from pathlib import Path
from pydray.models import Coord, TimeWindow, Customer, Depot, Vehicle, Problem
from pydray.client import DrayClient
from pydray.generator import generate_instance
from pydray.visualizer import export_geojson

class TestDrayClient(unittest.TestCase):
    def setUp(self):
        self.client = DrayClient()

    def test_native_library_uses_platform_filename(self):
        expected = "libdray.dylib" if sys.platform == "darwin" else "libdray.so"
        self.assertIsNotNone(self.client._lib, "build the native library before running the SDK tests")
        self.assertEqual(Path(self.client._lib._name).name, expected)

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

if __name__ == "__main__":
    unittest.main()
