-- Databricks SQL / Unity Catalog, SQL Warehouse or DBR 17.0+.
-- DEPLOYMENT: select the desired catalog and schema before running this file:
-- USE CATALOG your_catalog; USE SCHEMA your_schema;
-- All persistent objects use the current deployment schema. Inputs may be in any catalog.
-- IMPORTANT: execute as a SQL script (not a single statement); review grants separately.
CREATE OR REPLACE PROCEDURE sp_get_reconciliation_run(
 IN requested_run_id STRING,
 IN max_row_differences INT DEFAULT 1000,
 IN max_key_differences INT DEFAULT 1000,
 IN max_cell_differences INT DEFAULT 5000,
 IN include_payload_json BOOLEAN DEFAULT false)
LANGUAGE SQL SQL SECURITY INVOKER AS
BEGIN
 DECLARE n BIGINT;
 IF requested_run_id IS NULL OR max_row_differences IS NULL OR max_row_differences < 0
    OR max_key_differences IS NULL OR max_key_differences < 0
    OR max_cell_differences IS NULL OR max_cell_differences < 0 THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid run ID or limits';
 END IF;
 SET n = (SELECT count(*) FROM recon_run WHERE run_id=requested_run_id);
 IF n<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected exactly one run'; END IF;
 -- Databricks returns the LAST query result of a stored procedure.
 -- Return one coherent result set, with bounded row evidence encoded as JSON.
 WITH ranked_rows AS (
   SELECT run_id,difference_direction,difference_ordinal,row_hash,
     IF(include_payload_json,to_json(row_data),NULL) AS payload_json,
     row_number() OVER(PARTITION BY run_id ORDER BY difference_direction,difference_ordinal) AS rn
   FROM recon_row_difference WHERE run_id=requested_run_id
 ), row_samples AS (
   SELECT run_id,to_json(collect_list(named_struct(
     'direction',difference_direction,'ordinal',difference_ordinal,
     'hash',row_hash,'payload_json',payload_json))) AS row_differences_json
   FROM ranked_rows WHERE rn<=max_row_differences GROUP BY run_id
 )
 SELECT r.*, s.row_differences_json,
   (SELECT count(*) FROM recon_row_difference d WHERE d.run_id=requested_run_id) AS persisted_row_difference_count,
   CASE WHEN r.detail_expires_at<current_timestamp() THEN 'EXPIRED_OR_PENDING_CLEANUP'
        WHEN r.status='MATCH' THEN 'NOT_GENERATED_EXACT_MATCH'
        WHEN r.diagnostic_mode='SUMMARY' THEN 'NOT_REQUESTED'
        ELSE 'SEE_PERSISTED_ROWS' END AS evidence_state
 FROM recon_run r LEFT JOIN row_samples s ON r.run_id=s.run_id
 WHERE r.run_id=requested_run_id;
END;
