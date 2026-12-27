%sql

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
 -- One result row contains the run header and bounded, ordered samples from each
 -- evidence family. VARIANT payloads remain available independently of JSON output.
 WITH ranked_rows AS (
   SELECT *,row_number() OVER(ORDER BY difference_direction,difference_ordinal) AS rn
   FROM recon_row_difference WHERE run_id=requested_run_id
 ), row_samples AS (
   SELECT run_id,
     collect_list(named_struct('direction',difference_direction,'ordinal',difference_ordinal,
       'hash',row_hash,'row_data',row_data)) AS row_evidence,
     to_json(array_sort(collect_list(named_struct('n',rn,'direction',difference_direction,
       'ordinal',difference_ordinal,'hash',row_hash,
       'payload',IF(include_payload_json,to_json(row_data),CAST(NULL AS STRING))))) ) AS row_evidence_json
   FROM ranked_rows WHERE rn<=max_row_differences GROUP BY run_id
 ), ranked_keys AS (
   SELECT *,row_number() OVER(ORDER BY row_status,key_hash) AS rn
   FROM recon_key_difference WHERE run_id=requested_run_id
 ), key_samples AS (
   SELECT run_id,collect_list(named_struct('status',row_status,'key',key_data,
       't1_row',t1_row_data,'t2_row',t2_row_data)) AS key_evidence,
     to_json(array_sort(collect_list(named_struct('n',rn,'status',row_status,
       'key',to_json(key_data),'t1_row',to_json(t1_row_data),'t2_row',to_json(t2_row_data))))) AS key_evidence_json
   FROM ranked_keys WHERE rn<=max_key_differences GROUP BY run_id
 ), ranked_cells AS (
   SELECT *,row_number() OVER(ORDER BY key_hash,ordinal_position) AS rn
   FROM recon_cell_difference WHERE run_id=requested_run_id
 ), cell_samples AS (
   SELECT run_id,collect_list(named_struct('key',key_data,'ordinal',ordinal_position,
       'column',column_name,'t1_value',t1_value,'t2_value',t2_value,
       'difference_type',difference_type)) AS cell_evidence,
     to_json(array_sort(collect_list(named_struct('n',rn,'key',to_json(key_data),
       'ordinal',ordinal_position,'column',column_name,'t1_value',t1_value,
       't2_value',t2_value,'difference_type',difference_type)))) AS cell_evidence_json
   FROM ranked_cells WHERE rn<=max_cell_differences GROUP BY run_id
 ), schema_samples AS (
   SELECT run_id,to_json(array_sort(collect_list(named_struct(
     'ordinal',ordinal_position,'t1_name',t1_column_name,'t2_name',t2_column_name,
     't1_type',t1_data_type,'t2_type',t2_data_type,'t1_nullable',t1_nullable,
     't2_nullable',t2_nullable,'status',comparison_status,'detail',detail_message)))) AS schema_differences_json
   FROM recon_schema_difference WHERE run_id=requested_run_id GROUP BY run_id
 ), column_samples AS (
   SELECT run_id,to_json(array_sort(collect_list(named_struct(
     'ordinal',ordinal_position,'name',column_name,'type',data_type,'status',column_status,
     'rank',mismatch_rank,'t1_diff',t1_directional_diff_count,'t2_diff',t2_directional_diff_count,
     't1_nulls',t1_null_count,'t2_nulls',t2_null_count,'t1_distinct',t1_distinct_count,
     't2_distinct',t2_distinct_count,'t1_min',t1_min,'t2_min',t2_min,
     't1_max',t1_max,'t2_max',t2_max,'t1_sum',t1_sum,'t2_sum',t2_sum,
     't1_avg',t1_avg,'t2_avg',t2_avg)))) AS column_profiles_json
   FROM recon_column_profile WHERE run_id=requested_run_id GROUP BY run_id
 ), duplicate_samples AS (
   SELECT run_id,to_json(array_sort(collect_list(named_struct(
     'side',dataset_side,'key_hash',key_hash,'key',to_json(key_data),'occurrences',occurrence_count)))) AS duplicate_keys_json
   FROM recon_duplicate_key WHERE run_id=requested_run_id GROUP BY run_id
 ), phase_samples AS (
   SELECT run_id,to_json(array_sort(collect_list(named_struct(
     'sequence',phase_sequence,'phase',phase_name,'status',phase_status,
     'started',started_at,'completed',completed_at,'elapsed_ms',elapsed_ms,
     'rows_read',rows_read,'rows_written',rows_written,'sqlstate',error_sqlstate,
     'error',error_message,'metadata',to_json(phase_metadata))))) AS phases_json
   FROM recon_execution_phase WHERE run_id=requested_run_id GROUP BY run_id
 ), value_samples AS (
   SELECT run_id,to_json(array_sort(collect_list(named_struct(
     'ordinal',ordinal_position,'column',column_name,'rank',value_rank,
     't1_value',t1_value,'t2_value',t2_value,'difference_type',difference_type,
     'occurrences',occurrence_count,'pct',pct_of_column_mismatches)))) AS value_profiles_json
   FROM recon_value_profile WHERE run_id=requested_run_id GROUP BY run_id
 ), slice_samples AS (
   SELECT run_id,to_json(array_sort(collect_list(named_struct(
     'level',slice_level,'slice',to_json(slice_data),'t1_count',t1_row_count,'t2_count',t2_row_count,
     'count_diff',row_count_diff,'t1_only',t1_only_count,'t2_only',t2_only_count,
     'status',slice_status)))) AS slice_profiles_json
   FROM recon_slice_profile WHERE run_id=requested_run_id GROUP BY run_id
 )
 SELECT r.*,
   rs.row_evidence,rs.row_evidence_json,
   ks.key_evidence,ks.key_evidence_json,
   cs.cell_evidence,cs.cell_evidence_json,
   ss.schema_differences_json,cp.column_profiles_json,ds.duplicate_keys_json,
   ps.phases_json,vs.value_profiles_json,sl.slice_profiles_json,
   (SELECT count(*) FROM recon_row_difference d WHERE d.run_id=requested_run_id) AS persisted_row_difference_count,
   (SELECT count(*) FROM recon_key_difference d WHERE d.run_id=requested_run_id) AS persisted_key_difference_count,
   (SELECT count(*) FROM recon_cell_difference d WHERE d.run_id=requested_run_id) AS persisted_cell_difference_count,
   CASE WHEN r.status='MATCH' THEN 'NOT_GENERATED_EXACT_MATCH'
        WHEN r.diagnostic_mode='SUMMARY' THEN 'NOT_REQUESTED'
        WHEN r.status IN ('RUNNING','ERROR') THEN 'INCOMPLETE_OR_FAILED'
        WHEN rs.run_id IS NOT NULL OR ks.run_id IS NOT NULL OR cs.run_id IS NOT NULL
          OR ss.run_id IS NOT NULL OR cp.run_id IS NOT NULL OR ds.run_id IS NOT NULL
          OR ps.run_id IS NOT NULL OR vs.run_id IS NOT NULL OR sl.run_id IS NOT NULL THEN 'AVAILABLE'
   WHEN r.detail_expires_at<current_timestamp() THEN 'EXPIRED_OR_PENDING_CLEANUP'
        ELSE 'NOT_GENERATED' END -- AS evidence_state
 FROM recon_run r
 LEFT JOIN row_samples rs ON r.run_id=rs.run_id
 LEFT JOIN key_samples ks ON r.run_id=ks.run_id
 LEFT JOIN cell_samples cs ON r.run_id=cs.run_id
 LEFT JOIN schema_samples ss ON r.run_id=ss.run_id
 LEFT JOIN column_samples cp ON r.run_id=cp.run_id
 LEFT JOIN duplicate_samples ds ON r.run_id=ds.run_id
 LEFT JOIN phase_samples ps ON r.run_id=ps.run_id
 LEFT JOIN value_samples vs ON r.run_id=vs.run_id
 LEFT JOIN slice_samples sl ON r.run_id=sl.run_id
 WHERE r.run_id=requested_run_id;
END;

-- Schedule this procedure as a separate, least-privilege job. Cleanup is
-- idempotent but consists of independent Delta statements, not one transaction.
CREATE OR REPLACE PROCEDURE sp_purge_reconciliation_runs()
LANGUAGE SQL SQL SECURITY INVOKER MODIFIES SQL DATA
AS
BEGIN
 DECLARE v_id STRING DEFAULT uuid();
 DECLARE v_started TIMESTAMP DEFAULT current_timestamp();
 DECLARE v_state STRING;
 DECLARE v_message STRING;
 DECLARE v_deleted BIGINT DEFAULT 0;
 DECLARE v_total_details BIGINT DEFAULT 0;
 DECLARE v_deleted_runs BIGINT DEFAULT 0;
 DECLARE EXIT HANDLER FOR SQLEXCEPTION
 BEGIN
   GET DIAGNOSTICS CONDITION 1 v_state = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
   UPDATE recon_housekeeping_log
   SET status='ERROR',completed_at=current_timestamp(),error_sqlstate=v_state,
       error_message=left(regexp_replace(v_message,'[\r\n]+',' '),512)
   WHERE housekeeping_id=v_id;
   RESIGNAL;
 END;

 INSERT INTO recon_housekeeping_log(housekeeping_id,started_at,status)
 VALUES(v_id,v_started,'RUNNING');

 DELETE FROM recon_row_difference
 WHERE expires_at<=current_timestamp()
   AND run_id NOT IN (SELECT run_id FROM recon_run WHERE status='RUNNING');
 GET DIAGNOSTICS v_deleted=ROW_COUNT;
 SET v_total_details=v_total_details+v_deleted;

 DELETE FROM recon_key_difference
 WHERE expires_at<=current_timestamp()
   AND run_id NOT IN (SELECT run_id FROM recon_run WHERE status='RUNNING');
 GET DIAGNOSTICS v_deleted=ROW_COUNT;
 SET v_total_details=v_total_details+v_deleted;

 DELETE FROM recon_cell_difference
 WHERE expires_at<=current_timestamp()
   AND run_id NOT IN (SELECT run_id FROM recon_run WHERE status='RUNNING');
 GET DIAGNOSTICS v_deleted=ROW_COUNT;
 SET v_total_details=v_total_details+v_deleted;

 DELETE FROM recon_value_profile
 WHERE expires_at<=current_timestamp()
   AND run_id NOT IN (SELECT run_id FROM recon_run WHERE status='RUNNING');
 GET DIAGNOSTICS v_deleted=ROW_COUNT;
 SET v_total_details=v_total_details+v_deleted;

 DELETE FROM recon_slice_profile
 WHERE expires_at<=current_timestamp()
   AND run_id NOT IN (SELECT run_id FROM recon_run WHERE status='RUNNING');
 GET DIAGNOSTICS v_deleted=ROW_COUNT;
 SET v_total_details=v_total_details+v_deleted;

 DELETE FROM recon_duplicate_key
 WHERE expires_at<=current_timestamp()
   AND run_id NOT IN (SELECT run_id FROM recon_run WHERE status='RUNNING');
 GET DIAGNOSTICS v_deleted=ROW_COUNT;
 SET v_total_details=v_total_details+v_deleted;

 DELETE FROM recon_schema_difference
 WHERE run_id IN (
   SELECT run_id FROM recon_run
   WHERE status<>'RUNNING' AND summary_expires_at<=current_timestamp()
 );
 GET DIAGNOSTICS v_deleted=ROW_COUNT;
 SET v_total_details=v_total_details+v_deleted;

 DELETE FROM recon_column_profile
 WHERE run_id IN (
   SELECT run_id FROM recon_run
   WHERE status<>'RUNNING' AND summary_expires_at<=current_timestamp()
 );
 GET DIAGNOSTICS v_deleted=ROW_COUNT;
 SET v_total_details=v_total_details+v_deleted;

 DELETE FROM recon_execution_phase
 WHERE run_id IN (
   SELECT run_id FROM recon_run
   WHERE status<>'RUNNING' AND summary_expires_at<=current_timestamp()
 );
 GET DIAGNOSTICS v_deleted=ROW_COUNT;

 DELETE FROM recon_run
 WHERE status<>'RUNNING' AND summary_expires_at<=current_timestamp();
 GET DIAGNOSTICS v_deleted_runs=ROW_COUNT;

 UPDATE recon_housekeeping_log
 SET status='SUCCEEDED',completed_at=current_timestamp(),
     evidence_rows_deleted=v_total_details,
     summary_runs_deleted=v_deleted_runs
 WHERE housekeeping_id=v_id;
END;
