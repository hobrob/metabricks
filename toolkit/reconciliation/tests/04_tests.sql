-- Databricks SQL / Unity Catalog, SQL Warehouse or DBR 17.0+.
-- DEPLOYMENT: select the desired catalog and schema before running this file:
-- USE CATALOG your_catalog; USE SCHEMA your_schema;
-- All persistent objects use the current deployment schema. Inputs may be in any catalog.
-- IMPORTANT: execute as a SQL script (not a single statement); review grants separately.
-- Run only in a disposable development schema. Tests intentionally create and drop fixtures.
CREATE OR REPLACE TABLE recon_test_a (id INT, amount DECIMAL(10,2)) USING DELTA;
CREATE OR REPLACE TABLE recon_test_b (id INT, amount DECIMAL(10,2)) USING DELTA;
INSERT INTO recon_test_a VALUES (1,10.00),(1,10.00),(2,NULL);
INSERT INTO recon_test_b VALUES (1,10.00),(2,NULL),(3,30.00);
DECLARE OR REPLACE VARIABLE test_run STRING;
-- Substitute your deployment's full three-part name for the fixture identifiers.
CALL sp_reconcile_datasets(
 t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
 t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
 diagnostic_mode => 'ROW_DIFF',result_run_id => test_run);
SELECT run_id,status,t1_minus_t2_count,t2_minus_t1_count FROM recon_run WHERE run_id=test_run;
SELECT difference_direction,count(*) FROM recon_row_difference WHERE run_id=test_run GROUP BY difference_direction;
-- Expected: DATA_MISMATCH, one unmatched occurrence on each side.
-- For run summary: CALL sp_get_reconciliation_run(requested_run_id => test_run);
TRUNCATE TABLE recon_test_b;
INSERT INTO recon_test_b SELECT * FROM recon_test_a;
CALL sp_reconcile_datasets(
 t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
 t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
 diagnostic_mode => 'SUMMARY',result_run_id => test_run);
SELECT run_id,status,t1_minus_t2_count,t2_minus_t1_count FROM recon_run WHERE run_id=test_run;
-- Expected: MATCH, zero in both directions.
-- Schema mismatch fixture.
ALTER TABLE recon_test_b ADD COLUMN extra_col STRING;
CALL sp_reconcile_datasets(
 t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
 t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
 diagnostic_mode => 'SUMMARY',result_run_id => test_run);
SELECT run_id,status,schema_difference_count FROM recon_run WHERE run_id=test_run;
-- Expected SCHEMA_MISMATCH.
-- Note: run these statements sequentially in one SQL session for test_run persistence.
-- No automated runtime execution was performed by the author.

DROP TABLE recon_test_a;
DROP TABLE recon_test_b;
