# Databricks notebook source
"""Read-only ADF assessment and rule-based migration proposal."""

import hashlib
import json
import re
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import quote, urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

FAMILIES = ("pipelines", "datasets", "linkedservices", "triggers", "dataflows", "integrationruntimes")
FAMILY_REFERENCES = {
    "DatasetReference": "datasets", "LinkedServiceReference": "linkedservices",
    "PipelineReference": "pipelines", "DataFlowReference": "dataflows",
    "IntegrationRuntimeReference": "integrationruntimes",
}
ACTIVITIES = {"Copy", "ExecutePipeline", "IfCondition", "ForEach", "Until", "Wait",
              "ExecuteDataFlow", "DatabricksNotebook", "Script", "WebActivity", "SetVariable"}
NESTED = ("activities", "ifTrueActivities", "ifFalseActivities", "defaultActivities")
RULE_VERSION = "1.0"
SCHEMA_VERSION = "1.0"


def ident(kind, name):
    """Pseudonymize source identifiers; hashes are not anonymous for guessable names."""
    digest = hashlib.sha256(str(name).casefold().encode("utf-8")).hexdigest()[:20]
    return kind + ":" + digest


def classify_resource(obj):
    if not isinstance(obj, dict) or not isinstance(obj.get("properties"), dict):
        return None
    kind = obj.get("type")
    if isinstance(kind, str):
        kind = kind.rsplit("/", 1)[-1].lower()
        if kind in FAMILIES:
            return kind
    # Git exports frequently omit the resource type. Only unambiguous shapes
    # are inferred; a folder name alone is not evidence of a resource type.
    props = obj["properties"]
    if isinstance(props.get("activities"), list):
        return "pipelines"
    if isinstance(props.get("linkedServiceName"), dict) and "type" in props:
        return "datasets"
    return None


def load_offline(directory):
    root = Path(directory)
    if not root.is_dir():
        raise ValueError("Offline input directory is unavailable.")
    resources, errors = [], []
    files = sorted(root.rglob("*.json"))
    if not files:
        raise ValueError("Offline input contains no JSON files.")
    for path in files:
        source = ident("file", str(path.relative_to(root)))
        if path.is_symlink() or not path.resolve().is_relative_to(root.resolve()):
            errors.append({"source": source, "code": "unsupported_file_link"})
            continue
        try:
            obj = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, UnicodeError, json.JSONDecodeError):
            errors.append({"source": source, "code": "invalid_or_unreadable_json"})
            continue
        family = classify_resource(obj)
        if not family:
            errors.append({"source": source, "code": "unrecognized_resource"})
        else:
            resources.append((family, obj))
    # A folder export is not proof of an exhaustive factory inventory.
    coverage = {f: "unknown" for f in FAMILIES}
    return resources, coverage, errors


class _NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def _json_request(url, headers, data=None, attempts=4, opener=None, sleep=time.sleep):
    if opener is None:
        opener = build_opener(_NoRedirect()).open
    for attempt in range(attempts):
        try:
            req = Request(url, data=data, headers=headers)
            with opener(req, timeout=30) as response:
                return json.load(response)
        except HTTPError as exc:
            if exc.code not in (429, 500, 502, 503, 504) or attempt + 1 == attempts:
                raise RuntimeError("HTTP_" + str(exc.code)) from None
        except (URLError, TimeoutError, OSError):
            if attempt + 1 == attempts:
                raise RuntimeError("NETWORK_ERROR") from None
        except (ValueError, UnicodeError):
            raise RuntimeError("INVALID_RESPONSE") from None
        sleep(min(2 ** attempt, 8))
    raise RuntimeError("REQUEST_FAILED")


def azure_client_token(tenant, client_id, client_secret, request=_json_request):
    # Authority and resource are fixed to Azure public cloud to prevent sending
    # credentials or tokens to caller-supplied endpoints.
    from urllib.parse import urlencode
    if not all(isinstance(v, str) and v for v in (tenant, client_id, client_secret)):
        raise ValueError("Azure tenant, client ID and client secret are required.")
    if not re.fullmatch(r"[A-Za-z0-9.-]+", tenant):
        raise ValueError("Invalid tenant identifier.")
    body = urlencode({"client_id": client_id, "client_secret": client_secret,
                      "scope": "https://management.azure.com/.default",
                      "grant_type": "client_credentials"}).encode("utf-8")
    try:
        response = request("https://login.microsoftonline.com/" + tenant + "/oauth2/v2.0/token",
                           {"Content-Type": "application/x-www-form-urlencoded"}, body)
    except RuntimeError:
        raise RuntimeError("Azure authentication failed.") from None
    token = response.get("access_token") if isinstance(response, dict) else None
    if not isinstance(token, str) or not token:
        raise RuntimeError("Azure authentication returned no access token.")
    return token


def load_azure(subscription, resource_group, factory, token_provider, request=_json_request):
    if not all(isinstance(x, str) and x.strip() for x in (subscription, resource_group, factory)):
        raise ValueError("Azure subscription, resource group and factory are required.")
    base = ("https://management.azure.com/subscriptions/" + quote(subscription, safe="") +
            "/resourceGroups/" + quote(resource_group, safe="") +
            "/providers/Microsoft.DataFactory/factories/" + quote(factory, safe="") + "/")
    base_path = urlsplit(base).path.lower()
    token = token_provider()
    resources, coverage, errors = [], {}, []
    for family in FAMILIES:
        url = base + family + "?api-version=2018-06-01"
        seen = set()
        refreshed = False
        try:
            while url:
                parts = urlsplit(url)
                if (parts.scheme != "https" or parts.netloc.lower() != "management.azure.com"
                        or parts.path.lower() != base_path + family
                        or parts.fragment or url in seen):
                    raise RuntimeError("INVALID_PAGINATION")
                seen.add(url)
                try:
                    data = request(url, {"Authorization": "Bearer " + token, "Accept": "application/json"})
                except RuntimeError as exc:
                    if str(exc) != "HTTP_401" or refreshed:
                        raise
                    token = token_provider()
                    refreshed = True
                    data = request(url, {"Authorization": "Bearer " + token, "Accept": "application/json"})
                if not isinstance(data, dict) or not isinstance(data.get("value"), list):
                    raise RuntimeError("INVALID_RESPONSE")
                resources.extend((family, obj) for obj in data["value"])
                url = data.get("nextLink")
                if url is not None and not isinstance(url, str):
                    raise RuntimeError("INVALID_PAGINATION")
            coverage[family] = "complete"
        except RuntimeError as exc:
            coverage[family] = "incomplete"
            code = str(exc) if re.fullmatch(r"(HTTP_[0-9]{3}|NETWORK_ERROR|INVALID_RESPONSE|INVALID_PAGINATION|REQUEST_FAILED)", str(exc)) else "REQUEST_FAILED"
            errors.append({"source": family, "code": code})
    return resources, coverage, errors


def assess(resources, coverage, errors, source_mode, run_id=None, collected_at=None):
    if source_mode not in ("offline", "azure"):
        raise ValueError("Source mode must be offline or azure.")
    errors = list(errors)
    index = {}
    for family, obj in resources:
        if family not in FAMILIES or not isinstance(obj, dict) or not isinstance(obj.get("name"), str) or not isinstance(obj.get("properties"), dict):
            errors.append({"source": family if family in FAMILIES else "resource", "code": "invalid_resource"})
            continue
        rid = ident(family, obj["name"])
        if rid in index:
            errors.append({"source": rid, "code": "duplicate_identity"})
            continue
        index[rid] = (family, obj)
    if not index:
        safe_codes = sorted({e.get("code") for e in errors
                             if isinstance(e.get("code"), str)
                             and re.fullmatch(r"[A-Za-z0-9_]{1,60}", e["code"])})
        suffix = " Collection errors: " + ", ".join(safe_codes) + "." if safe_codes else ""
        raise ValueError("No usable ADF resources were collected." + suffix)
    items, edges, warnings = [], [], []

    def edge(source, target, relation, conditions=None):
        item = {"source": source, "target": target, "relation": relation}
        if conditions is not None:
            item["conditions"] = sorted(set(c for c in conditions if c in ("Succeeded", "Failed", "Skipped", "Completed")))
            if len(item["conditions"]) != len(set(c for c in conditions if isinstance(c, str))):
                warnings.append({"source": source, "code": "unknown_dependency_condition"})
        edges.append(item)

    def walk_refs(value, source):
        if isinstance(value, dict):
            ref_type = value.get("type")
            name = value.get("referenceName")
            if isinstance(ref_type, str) and ref_type in FAMILY_REFERENCES:
                family = FAMILY_REFERENCES[ref_type]
                if isinstance(name, str) and not name.startswith("@"):
                    edge(source, ident(family, name), "references")
                else:
                    warnings.append({"source": source, "code": "dynamic_reference"})
            if ref_type == "Expression" or (isinstance(name, str) and name.startswith("@")):
                warnings.append({"source": source, "code": "dynamic_expression"})
            for child in value.values():
                walk_refs(child, source)
        elif isinstance(value, list):
            for child in value:
                walk_refs(child, source)
        elif isinstance(value, str) and value.startswith("@"):
            warnings.append({"source": source, "code": "dynamic_expression"})

    def activities(seq, pipeline, parent, scope):
        if not isinstance(seq, list):
            warnings.append({"source": pipeline, "code": "invalid_activity_list"})
            return
        names = {a.get("name") for a in seq if isinstance(a, dict) and isinstance(a.get("name"), str)}
        seen_names = set()
        for a in seq:
            if not isinstance(a, dict) or not isinstance(a.get("name"), str):
                warnings.append({"source": pipeline, "code": "invalid_activity"})
                continue
            aid = ident("activity", pipeline + "/" + scope + "/" + a["name"])
            if a["name"].casefold() in seen_names:
                errors.append({"source": aid, "code": "duplicate_activity"})
                continue
            seen_names.add(a["name"].casefold())
            typ = a.get("type")
            known = isinstance(typ, str) and typ in ACTIVITIES
            items.append({"id": aid, "family": "activity", "type": typ if known else "unknown",
                          "pipeline": pipeline, "parent": parent, "known": known})
            edge(parent, aid, "contains")
            if not known:
                warnings.append({"source": aid, "code": "unsupported_activity"})
            for dep in a.get("dependsOn", []) if isinstance(a.get("dependsOn", []), list) else []:
                if isinstance(dep, dict) and isinstance(dep.get("activity"), str):
                    target = ident("activity", pipeline + "/" + scope + "/" + dep["activity"])
                    edge(aid, target, "depends_on", dep.get("dependencyConditions", []) if isinstance(dep.get("dependencyConditions", []), list) else [])
                    if dep["activity"] not in names:
                        warnings.append({"source": aid, "code": "unresolved_activity_dependency"})
            props = a.get("typeProperties") if isinstance(a.get("typeProperties"), dict) else {}
            for field in NESTED:
                if field in props:
                    activities(props[field], pipeline, aid, scope + "/" + a["name"] + "/" + field)
            for case in props.get("cases", []) if isinstance(props.get("cases", []), list) else []:
                if isinstance(case, dict) and "activities" in case:
                    activities(case["activities"], pipeline, aid, scope + "/" + a["name"] + "/case/" + str(case.get("value", "")))
            # Nested structures are traversed separately to avoid attributing their references to the parent.
            for k, v in a.items():
                if k != "typeProperties":
                    walk_refs(v, aid)
            for k, v in props.items():
                if k not in NESTED and k != "cases":
                    walk_refs(v, aid)

    for rid, (family, obj) in sorted(index.items()):
        props = obj["properties"]
        record = {"id": rid, "family": family}
        if family == "pipelines":
            record["parameter_count"] = len(props.get("parameters", {})) if isinstance(props.get("parameters", {}), dict) else 0
            record["variable_count"] = len(props.get("variables", {})) if isinstance(props.get("variables", {}), dict) else 0
            activities(props.get("activities", []), rid, rid, "root")
            for k, v in props.items():
                if k != "activities":
                    walk_refs(v, rid)
        else:
            # Type is only surfaced for a fixed allowlist; arbitrary strings may contain secrets.
            typ = props.get("type")
            known_types = {"AzureBlob", "AzureBlobStorage", "AzureSqlTable", "DelimitedText", "Json",
                           "Parquet", "ScheduleTrigger", "TumblingWindowTrigger", "Managed", "SelfHosted",
                           "MappingDataFlow", "AzureSqlDatabase", "AzureDataLakeStorage", "AzureBlobFS"}
            record["type"] = typ if isinstance(typ, str) and typ in known_types else "unknown"
            if not isinstance(typ, str) or typ not in known_types:
                warnings.append({"source": rid, "code": "unsupported_resource_type"})
            walk_refs(props, rid)
        items.append(record)

    ids = {x["id"] for x in items}
    collection_complete = not errors and all(coverage.get(f) == "complete" for f in FAMILIES)
    for e in edges:
        if e["target"] in ids:
            e["resolution"] = "resolved"
        elif e["relation"] == "depends_on":
            e["resolution"] = "missing"
        elif collection_complete:
            e["resolution"] = "missing"
        else:
            e["resolution"] = "unresolved_incomplete_collection"
    # Cycle detection reports membership rather than recursively emitting paths.
    graph = {}
    for e in edges:
        if e["relation"] in ("contains", "depends_on", "references") and e["resolution"] == "resolved":
            graph.setdefault(e["source"], set()).add(e["target"])
    visiting, done, cycle_nodes = set(), set(), set()

    def visit(node, path):
        if node in visiting:
            cycle_nodes.update(path[path.index(node):])
            return
        if node in done:
            return
        visiting.add(node)
        for neighbor in sorted(graph.get(node, ())):
            visit(neighbor, path + [neighbor] if neighbor not in path else path)
        visiting.remove(node)
        done.add(node)

    for node in sorted(graph):
        visit(node, [node])
    warnings.extend({"source": n, "code": "dependency_cycle"} for n in sorted(cycle_nodes))
    unknown = len(warnings) + len(errors) + sum(e["resolution"] != "resolved" for e in edges)
    count = sum(x["family"] == "activity" for x in items)
    complexity = {"rule_version": RULE_VERSION, "activity_count": count,
                  "unresolved_or_warning_count": unknown,
                  "classification": "needs_investigation" if unknown or not collection_complete else ("high" if count > 20 else "moderate" if count > 5 else "low"),
                  "reason": "Incomplete coverage or findings require review." if unknown or not collection_complete else "Activity count heuristic: low <=5, moderate 6-20, high >20."}
    return {"schema_version": SCHEMA_VERSION, "run_id": run_id or str(uuid.uuid4()),
            "collected_at": collected_at or datetime.now(timezone.utc).isoformat(),
            "source_mode": source_mode, "coverage": dict(sorted(coverage.items())),
            "status": "complete" if collection_complete else "partial",
            "resources": sorted(items, key=lambda x: x["id"]),
            "edges": sorted(edges, key=lambda x: (x["source"], x["target"], x["relation"])),
            "warnings": sorted(warnings, key=lambda x: (x["source"], x["code"])),
            "errors": errors, "complexity": complexity}


def propose(assessment):
    rules = {
        "Copy": ("Databricks ingestion pattern", "Review connectors, data types, authentication and reconciliation."),
        "ExecutePipeline": ("Databricks Jobs orchestration", "Review child workflow parameters and failure semantics."),
        "IfCondition": ("Databricks Jobs conditional orchestration", "Review expression and branch semantics."),
        "ForEach": ("Databricks Jobs iteration pattern", "Review parallelism, iteration and retry behavior."),
        "Until": ("Orchestration loop pattern", "Review termination, retry and timeout behavior."),
        "ExecuteDataFlow": ("SQL or notebook transformation", "Review transformations and data equivalence."),
        "DatabricksNotebook": ("Databricks Jobs notebook task", "Review compute, parameters and permissions."),
        "Script": ("Databricks SQL or notebook", "Review SQL dialect, execution context and side effects."),
        "Wait": ("Databricks orchestration pattern", "Review scheduling and wait semantics."),
        "SetVariable": ("Workflow state pattern", "Review mutable state and concurrency."),
        "WebActivity": ("External integration pattern", "Review authentication, network access and side effects."),
    }
    recommendations = []
    for item in assessment["resources"]:
        if item["family"] not in ("pipelines", "activity", "triggers"):
            continue
        typ = item.get("type")
        if item["family"] == "pipelines":
            pattern, review, classification = "Databricks Jobs workflow", "Review scheduling, retries, dependencies and observability.", "candidate"
        elif item["family"] == "triggers":
            pattern, review, classification = "Databricks Jobs scheduling", "Review time zone, trigger and event semantics.", "needs_investigation"
        elif typ in rules:
            pattern, review = rules[typ]
            classification = "candidate"
        else:
            pattern, review, classification = "Manual assessment", "Activity type is unsupported; inspect its semantics.", "unsupported"
        if classification == "candidate" and (
            assessment["status"] != "complete"
            or assessment["warnings"]
            or any(e["resolution"] != "resolved" for e in assessment["edges"])
        ):
            classification = "needs_investigation"
        recommendations.append({"source": item["id"], "classification": classification,
            "pattern": pattern, "rule_version": RULE_VERSION,
            "rationale": "Static resource type suggests a possible pattern, not an equivalent implementation.",
            "prerequisites": ["Review access and configuration"], "assumptions": ["Static definitions may not capture runtime behavior"],
            "review_items": [review]})
    findings = [{"source": w["source"], "review": w["code"]} for w in assessment["warnings"]]
    findings += [{"source": e["source"], "review": e["resolution"]} for e in assessment["edges"] if e["resolution"] != "resolved"]
    if assessment["status"] != "complete":
        findings.append({"source": "assessment", "review": "incomplete_discovery"})
    return {"schema_version": SCHEMA_VERSION, "assessment_run_id": assessment["run_id"],
            "rule_version": RULE_VERSION, "recommendations": recommendations,
            "review_items": findings,
            "suggested_order": [
                {"step": "Resolve discovery and dependency gaps", "reason": "Incomplete inputs can hide migration dependencies."},
                {"step": "Review orchestration and security", "reason": "Execution order and access underpin the target design."},
                {"step": "Assess data movement and transformations", "reason": "Select patterns after dependencies and access are understood."},
                {"step": "Validate results with reconciliation", "reason": "Compare source and replacement data before adoption."},
            ]}


def render(assessment, proposal=None):
    lines = ["ADF assessment", "Run: " + assessment["run_id"], "Coverage: " + assessment["status"],
             "Resources and activities: " + str(len(assessment["resources"])),
             "Relationships: " + str(len(assessment["edges"])),
             "Warnings: " + str(len(assessment["warnings"])),
             "Collection errors: " + str(len(assessment["errors"])),
             "Complexity: " + assessment["complexity"]["classification"]]
    if proposal is not None:
        lines += ["", "Migration proposal", "Recommendations: " + str(len(proposal["recommendations"])),
                  "Review items: " + str(len(proposal["review_items"]))]
    return "\n".join(lines)


def write_outputs(directory, assessment, proposal):
    root = Path(directory)
    if not root.is_dir():
        raise ValueError("Output directory does not exist.")
    run = assessment["run_id"]
    if not re.fullmatch(r"[0-9a-f-]{36}", run):
        raise ValueError("Invalid run ID.")
    outputs = {"assessment": assessment}
    if proposal is not None:
        outputs["proposal"] = proposal
    (root / ("adf_assessment_" + run + ".json")).write_text(json.dumps(outputs, indent=2) + "\n", encoding="utf-8")
    (root / ("adf_assessment_" + run + ".txt")).write_text(render(assessment, proposal) + "\n", encoding="utf-8")


# COMMAND ----------

# Widgets are only initialized when executed as a Databricks notebook.
if "dbutils" in globals():
    dbutils.widgets.dropdown("source_mode", "offline", ["offline", "azure"])
    dbutils.widgets.dropdown("stage", "assessment", ["assessment", "proposal"])
    for widget in ("input_directory", "output_directory", "tenant_id", "client_id",
                   "secret_scope", "secret_key", "subscription_id", "resource_group", "factory_name"):
        dbutils.widgets.text(widget, "")

# COMMAND ----------

if "dbutils" in globals():
    mode = dbutils.widgets.get("source_mode")
    stage = dbutils.widgets.get("stage")
    if stage not in ("assessment", "proposal"):
        raise ValueError("Unsupported stage.")
    output = dbutils.widgets.get("output_directory").strip()
    if mode == "offline":
        resources, coverage, errors = load_offline(dbutils.widgets.get("input_directory").strip())
    elif mode == "azure":
        tenant = dbutils.widgets.get("tenant_id").strip()
        client_id = dbutils.widgets.get("client_id").strip()
        scope, key = dbutils.widgets.get("secret_scope").strip(), dbutils.widgets.get("secret_key").strip()
        if not scope or not key:
            raise ValueError("Azure mode requires a secret scope and key for the service-principal secret.")
        def token_provider():
            try:
                secret = dbutils.secrets.get(scope=scope, key=key)
            except Exception:
                raise RuntimeError("Unable to read the configured Azure credential secret.") from None
            return azure_client_token(tenant, client_id, secret)

        resources, coverage, errors = load_azure(
            dbutils.widgets.get("subscription_id").strip(), dbutils.widgets.get("resource_group").strip(),
            dbutils.widgets.get("factory_name").strip(),
            token_provider)
    else:
        raise ValueError("Unsupported source mode.")
    assessment = assess(resources, coverage, errors, mode)
    proposal = propose(assessment) if stage == "proposal" else None
    print(render(assessment, proposal))
    print(json.dumps({"assessment": assessment, "proposal": proposal}, indent=2))
    if output:
        write_outputs(output, assessment, proposal)
