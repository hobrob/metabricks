import copy
import importlib.util
import json
import contextlib
import io
import runpy
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("migration_notebook", ROOT / "migration_notebook.py")
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)


class MigrationTests(unittest.TestCase):
    def setUp(self):
        self.resources, self.coverage, self.errors = m.load_offline(ROOT / "sample")
        self.assessment = m.assess(self.resources, self.coverage, self.errors, "offline",
                                   run_id="00000000-0000-0000-0000-000000000001",
                                   collected_at="2026-01-01T00:00:00+00:00")

    def test_sample_inventory_edges_and_proposal(self):
        a = self.assessment
        self.assertEqual(len(a["resources"]), 9)
        self.assertEqual(len(a["edges"]), 10)
        self.assertEqual(a["status"], "partial")
        self.assertEqual(a["complexity"]["classification"], "needs_investigation")
        self.assertTrue(any(w["code"] == "dynamic_expression" for w in a["warnings"]))
        self.assertTrue(all(e["resolution"] == "resolved" for e in a["edges"]))
        condition = next(e for e in a["edges"] if e["relation"] == "depends_on")
        self.assertEqual(condition["conditions"], ["Succeeded"])
        p = m.propose(a)
        self.assertEqual(len(p["recommendations"]), 6)
        self.assertTrue(any(x["pattern"] == "Databricks ingestion pattern" for x in p["recommendations"]))
        self.assertTrue(any(x["review"] == "incomplete_discovery" for x in p["review_items"]))

    def test_offline_failures_and_duplicates_are_visible(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d)
            (p / "a.json").write_text(json.dumps(self.resources[0][1]))
            (p / "b.json").write_text(json.dumps(self.resources[0][1]))
            (p / "c.json").write_text("{")
            (p / "d.json").write_text('{"resources":[]}')
            r, c, e = m.load_offline(p)
            result = m.assess(r, c, e, "offline")
            codes = {x["code"] for x in result["errors"]}
            self.assertEqual(codes, {"duplicate_identity", "invalid_or_unreadable_json", "unrecognized_resource"})
            self.assertEqual(result["status"], "partial")
        with tempfile.TemporaryDirectory() as d:
            with self.assertRaises(ValueError):
                m.load_offline(d)

    def test_unknown_dynamic_missing_and_cycle(self):
        pipeline = {"name": "cycle", "type": "Microsoft.DataFactory/factories/pipelines",
                    "properties": {"activities": [
                        {"name": "a", "type": "Mystery", "dependsOn": [{"activity": "b", "dependencyConditions": ["Failed"]}],
                         "inputs": [{"type": "DatasetReference", "referenceName": "@pipeline().parameters.dataset"}]},
                        {"name": "b", "type": "Wait", "dependsOn": [{"activity": "a", "dependencyConditions": ["Completed"]}]},
                        {"name": "c", "type": "Copy", "inputs": [{"type": "DatasetReference", "referenceName": "missing"}]}]}}
        result = m.assess([("pipelines", pipeline)], {f: "complete" for f in m.FAMILIES}, [], "azure")
        codes = [x["code"] for x in result["warnings"]]
        self.assertEqual(codes.count("dependency_cycle"), 2)
        self.assertIn("dynamic_reference", codes)
        self.assertIn("unsupported_activity", codes)
        self.assertTrue(any(x["resolution"] == "missing" for x in result["edges"]))
        self.assertTrue(any(x["classification"] == "unsupported" for x in m.propose(result)["recommendations"]))

    def test_azure_pagination_partial_and_equivalence(self):
        requests = []
        by_family = {f: [o for family, o in self.resources if family == f] for f in m.FAMILIES}

        def fake(url, headers):
            requests.append(url)
            family = url.split("?")[0].rsplit("/", 1)[-1]
            if family == "pipelines" and "page=2" not in url:
                return {"value": [], "nextLink": url + "&page=2"}
            return {"value": copy.deepcopy(by_family[family])}

        resources, coverage, errors = m.load_azure("sub", "rg", "factory", lambda: "token", fake)
        self.assertEqual(len(requests), 7)
        result = m.assess(resources, coverage, errors, "azure")
        self.assertEqual(result["resources"], self.assessment["resources"])
        self.assertEqual(result["edges"], self.assessment["edges"])
        self.assertEqual(result["status"], "complete")

        def failure(url, headers):
            if "/datasets?" in url:
                raise RuntimeError("HTTP_403")
            return fake(url, headers)

        resources, coverage, errors = m.load_azure("sub", "rg", "factory", lambda: "token", failure)
        partial = m.assess(resources, coverage, errors, "azure")
        self.assertEqual(partial["status"], "partial")
        self.assertIn("HTTP_403", [x["code"] for x in partial["errors"]])
        self.assertTrue(any(x["resolution"] == "unresolved_incomplete_collection" for x in partial["edges"]))

    def test_untrusted_pagination_rejected_without_sending_token(self):
        calls = []

        def fake(url, headers):
            calls.append(url)
            return {"value": [], "nextLink": "https://attacker.invalid/leak"}

        _, coverage, errors = m.load_azure("sub", "rg", "factory", lambda: "secret", fake)
        self.assertEqual(len(calls), 6)
        self.assertTrue(all(x == "incomplete" for x in coverage.values()))
        self.assertTrue(all(x["code"] == "INVALID_PAGINATION" for x in errors))

    def test_retry_and_nontransient_http(self):
        from urllib.error import HTTPError
        attempts = []
        class Reply:
            def __enter__(self): return self
            def __exit__(self, *args): pass
            def read(self, *args): return b'{"value":[]}'
        def retry(req, timeout):
            attempts.append(1)
            if len(attempts) < 3:
                raise HTTPError(req.full_url, 429, "secret", {}, None)
            return Reply()
        self.assertEqual(m._json_request("https://example.invalid", {}, opener=retry, sleep=lambda _: None), {"value": []})
        self.assertEqual(len(attempts), 3)
        def denied(req, timeout):
            raise HTTPError(req.full_url, 403, "secret", {}, None)
        with self.assertRaisesRegex(RuntimeError, "^HTTP_403$"):
            m._json_request("https://example.invalid", {}, opener=denied, sleep=lambda _: None)

    def test_sensitive_data_never_in_output_or_errors(self):
        asset = {"name": "sensitive-account", "type": "Microsoft.DataFactory/factories/linkedservices",
                 "properties": {"type": "AzureBlobStorage", "typeProperties": {
                     "connectionString": "secret-connection", "password": "secret-password",
                     "url": "https://secret-host", "expression": "@secret-expression"}}}
        result = m.assess([("linkedservices", asset)], {f: "complete" for f in m.FAMILIES}, [], "azure")
        content = json.dumps([result, m.propose(result)])
        for secret in ("sensitive-account", "secret-connection", "secret-password", "secret-host", "secret-expression"):
            self.assertNotIn(secret, content)

    def test_output_is_optional_and_stage_one_independent(self):
        with tempfile.TemporaryDirectory() as d:
            m.write_outputs(d, self.assessment, None)
            data = json.loads(next(Path(d).glob("*.json")).read_text())
            self.assertNotIn("proposal", data)
            self.assertIn("assessment", data)

    def test_auth_failure_and_token_refresh(self):
        def denied(*args):
            raise RuntimeError("HTTP_403")
        with self.assertRaisesRegex(RuntimeError, "^Azure authentication failed\\.$"):
            m.azure_client_token("tenant", "client", "secret", denied)
        tokens = iter(["old", "new"])
        seen = []
        def request(url, headers):
            seen.append(headers["Authorization"])
            if headers["Authorization"] == "Bearer old":
                raise RuntimeError("HTTP_401")
            return {"value": []}
        _, coverage, errors = m.load_azure("sub", "rg", "factory", lambda: next(tokens), request)
        self.assertEqual(len(seen), 7)
        self.assertFalse(errors)
        self.assertTrue(all(v == "complete" for v in coverage.values()))

    def test_no_usable_resources_reports_safe_error_code(self):
        with self.assertRaisesRegex(ValueError, "HTTP_403"):
            m.assess([], {f: "incomplete" for f in m.FAMILIES},
                     [{"source": "pipelines", "code": "HTTP_403"}], "azure")

    def test_failed_second_page_remains_partial(self):
        def request(url, headers):
            if "/pipelines?" in url:
                if "page=2" in url:
                    raise RuntimeError("HTTP_403")
                return {"value": [self.resources[-1][1]], "nextLink": url + "&page=2"}
            return {"value": []}
        resources, coverage, errors = m.load_azure("sub", "rg", "factory", lambda: "token", request)
        self.assertEqual(len(resources), 1)
        self.assertEqual(coverage["pipelines"], "incomplete")
        self.assertEqual(errors[0]["code"], "HTTP_403")

    def test_duplicate_activity_is_reported(self):
        obj = {"name": "pipe", "properties": {"activities": [
            {"name": "task", "type": "Wait"}, {"name": "task", "type": "Wait"}]}}
        result = m.assess([("pipelines", obj)], {f: "complete" for f in m.FAMILIES}, [], "azure")
        self.assertEqual(result["status"], "partial")
        self.assertIn("duplicate_activity", [x["code"] for x in result["errors"]])

    def test_notebook_entrypoint_with_widget_stub(self):
        class Widgets:
            def dropdown(self, *args): pass
            def text(self, *args): pass
            def get(self, name):
                return {"source_mode": "offline", "stage": "proposal",
                        "input_directory": str(ROOT / "sample")}.get(name, "")
        class DBUtils:
            widgets = Widgets()
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            runpy.run_path(str(ROOT / "migration_notebook.py"), init_globals={"dbutils": DBUtils()})
        self.assertIn("Migration proposal", output.getvalue())
        self.assertIn('"assessment"', output.getvalue())
        self.assertNotIn("crypto_daily", output.getvalue())


if __name__ == "__main__":
    unittest.main()
