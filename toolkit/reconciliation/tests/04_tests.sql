-- Run as one SQL script in a disposable Unity Catalog schema after deploying
-- 01_bootstrap.sql, 02_reconcile.sql, and 03_get_reconciliation_run.sql.
-- These assertions cover implemented SUMMARY, ROW_DIFF, COLUMN_PROFILE,
-- KEYED_DIFF, VALUE_PROFILE and SLICE_PROFILE modes.
CREATE OR REPLACE TABLE recon_test_a (id INT, amount DECIMAL(10,2), event_ts TIMESTAMP) USING DELTA;
CREATE OR REPLACE TABLE recon_test_b (id INT, amount DECIMAL(10,2), event_ts TIMESTAMP) USING DELTA;
INSERT INTO recon_test_a VALUES
 (1,10.00,TIMESTAMP '2026-12-23 12:00:00'),
 (1,10.00,TIMESTAMP '2026-12-23 12:00:00'),
 (2,NULL,TIMESTAMP '2026-12-23 12:00:00');
INSERT INTO recon_test_b VALUES
 (1,10.00,TIMESTAMP '2026-12-23 12:00:00'),
 (2,NULL,TIMESTAMP '2026-12-23 12:00:00'),
 (3,30.00,TIMESTAMP '2026-12-24 12:00:00');
DECLARE OR REPLACE VARIABLE test_run STRING;
CALL sp_reconcile_datasets(
 t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
 t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
 diagnostic_mode => 'ROW_DIFF',result_run_id => test_run);
SELECT assert_true((SELECT status='DATA_MISMATCH'
  AND t1_minus_t2_count=1 AND t2_minus_t1_count=1
  AND row_count_diff=0 FROM recon_run WHERE run_id=test_run),
  'Duplicate-sensitive mismatch counts are incorrect');
SELECT assert_true((SELECT count(*)=2 FROM recon_row_difference WHERE run_id=test_run),
  'Expected one unmatched occurrence in each direction');
SELECT assert_true((SELECT count(*)=1 FROM recon_row_difference
  WHERE run_id=test_run AND difference_direction='T1_ONLY'),
  'Expected one T1-only occurrence');
SELECT assert_true((SELECT count(*)=1 FROM recon_row_difference
  WHERE run_id=test_run AND difference_direction='T2_ONLY'),
  'Expected one T2-only occurrence');

CALL sp_reconcile_datasets(
 t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
 t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
 diagnostic_mode => 'COLUMN_PROFILE',result_run_id => test_run);
SELECT assert_true((SELECT count(*)=3 FROM recon_column_profile WHERE run_id=test_run),
  'Expected one profile per aligned column');
SELECT assert_true((SELECT t1_directional_diff_count=1 AND t2_directional_diff_count=1
  FROM recon_column_profile WHERE run_id=test_run AND column_name='amount'),
  'Column directional occurrence counts are incorrect');
SELECT assert_true((SELECT t1_null_count=1 AND t2_null_count=1
  AND t1_distinct_count=1 AND t2_distinct_count=2
  FROM recon_column_profile WHERE run_id=test_run AND column_name='amount'),
  'Column NULL or distinct counts are incorrect');

CALL sp_reconcile_datasets(
 t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
 t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
 slice_expressions => array('DATE(event_ts)'),
 diagnostic_mode => 'SLICE_PROFILE',result_run_id => test_run);
SELECT assert_true((SELECT count(*)=2 FROM recon_slice_profile WHERE run_id=test_run),
  'DATE slice should produce one row per observed date');
SELECT assert_true((SELECT t1_row_count=3 AND t2_row_count=2
  AND t1_only_count=1 AND t2_only_count=0
  FROM recon_slice_profile WHERE run_id=test_run AND slice_level=1),
  'First DATE slice occurrence counts are incorrect');

-- Changed rows with a unique key pair safely; duplicate keys are reported, not paired.
UPDATE recon_test_b SET amount=15.00 WHERE id=2;
CALL sp_reconcile_datasets(
 t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
 t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
 key_columns => array('id'),diagnostic_mode => 'KEYED_DIFF',
 include_cell_differences => true,result_run_id => test_run);
SELECT assert_true((SELECT count(*)=1 FROM recon_duplicate_key
  WHERE run_id=test_run AND dataset_side='T1' AND occurrence_count=2),
  'T1 duplicate key evidence is incorrect');
SELECT assert_true((SELECT count(*)=1 FROM recon_key_difference
  WHERE run_id=test_run AND row_status='DUPLICATE_KEY_UNPAIRED'),
  'Ambiguous duplicate key was paired or omitted');
SELECT assert_true((SELECT count(*)=1 FROM recon_key_difference
  WHERE run_id=test_run AND row_status='VALUE_MISMATCH'),
  'Unique changed key was not classified as a value mismatch');
SELECT assert_true((SELECT count(*)=1 FROM recon_cell_difference
  WHERE run_id=test_run AND column_name='amount' AND difference_type='T1_NULL'
    AND t2_value='15.00'),
  'Full cell evidence did not capture the NULL-to-value transition');
CALL sp_reconcile_datasets(
 t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
 t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
 key_columns => array('id'),diagnostic_mode => 'VALUE_PROFILE',
 top_n_values => 10,result_run_id => test_run);
SELECT assert_true((SELECT count(*)=1 FROM recon_value_profile
  WHERE run_id=test_run AND column_name='amount' AND t1_value IS NULL
    AND t2_value='15.00' AND difference_type='T1_NULL' AND occurrence_count=1),
  'Top-N value profile did not capture the unique NULL-to-value transition');
CALL sp_reconcile_datasets(
 t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
 t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
 key_columns => array('id'),slice_expressions => array('DATE(event_ts)'),
 diagnostic_mode => 'ALL',include_cell_differences => true,result_run_id => test_run);
SELECT assert_true((SELECT count(*)=4 FROM recon_row_difference WHERE run_id=test_run),
  'ALL did not persist all directional row occurrences');
SELECT assert_true((SELECT count(*)=3 FROM recon_key_difference WHERE run_id=test_run)
  AND (SELECT count(*)=1 FROM recon_value_profile WHERE run_id=test_run)
  AND (SELECT count(*)=2 FROM recon_slice_profile WHERE run_id=test_run)
  AND (SELECT count(*)=1 FROM recon_cell_difference WHERE run_id=test_run),
  'ALL did not run each configured diagnostic family');
CALL sp_get_reconciliation_run(requested_run_id => test_run);

TRUNCATE TABLE recon_test_b;
INSERT INTO recon_test_b SELECT * FROM recon_test_a;
CALL sp_reconcile_datasets(
 t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
 t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
 diagnostic_mode => 'SUMMARY',result_run_id => test_run);
SELECT assert_true((SELECT status='MATCH' AND t1_minus_t2_count=0
  AND t2_minus_t1_count=0 AND completed_at IS NOT NULL
  FROM recon_run WHERE run_id=test_run),'Exact duplicate and NULL match failed');
SELECT assert_true((SELECT count(*)=0 FROM recon_row_difference WHERE run_id=test_run),
  'Exact match must not persist row-difference evidence');

-- Empty relations are an exact match, including a zero denominator percentage.
TRUNCATE TABLE recon_test_a;
TRUNCATE TABLE recon_test_b;
CALL sp_reconcile_datasets(
 t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
 t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
 diagnostic_mode => 'ROW_DIFF',result_run_id => test_run);
SELECT assert_true((SELECT status='MATCH' AND t1_row_count=0 AND t2_row_count=0
  AND t1_difference_pct IS NULL AND t2_difference_pct IS NULL
  FROM recon_run WHERE run_id=test_run),'Empty-input match failed');

-- Schema mismatch must persist ordinal-level details before stopping.
INSERT INTO recon_test_a VALUES (7,1.00,TIMESTAMP '2026-12-25 12:00:00');
INSERT INTO recon_test_b VALUES (7,1.00,TIMESTAMP '2026-12-25 12:00:00');
ALTER TABLE recon_test_b ADD COLUMN extra_col STRING;
CALL sp_reconcile_datasets(
 t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
 t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
 diagnostic_mode => 'SUMMARY',result_run_id => test_run);
SELECT assert_true((SELECT status='SCHEMA_MISMATCH'
  AND schema_difference_count=1 FROM recon_run WHERE run_id=test_run),
  'Schema mismatch status or count is incorrect');
SELECT assert_true((SELECT count(*)=1 FROM recon_schema_difference
  WHERE run_id=test_run AND comparison_status='T2_ONLY_COLUMN'
  AND t2_column_name='extra_col'),'Schema difference detail was not persisted');

-- Unsupported modes must fail closed, persist ERROR, and propagate to the caller.
BEGIN
 DECLARE error_caught BOOLEAN DEFAULT false;
 BEGIN
  DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET error_caught=true;
  CALL sp_reconcile_datasets(
   t1_relation => current_catalog() || '.' || current_schema() || '.recon_test_a',
   t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
   diagnostic_mode => 'NOT_A_MODE',result_run_id => test_run);
 END;
 IF NOT error_caught THEN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Unsupported diagnostic mode did not propagate an error';
 END IF;
END;
SELECT assert_true((SELECT status='ERROR' AND failing_phase='VALIDATION'
  FROM recon_run WHERE diagnostic_mode='NOT_A_MODE' AND t1_relation LIKE '%recon_test_a'
  ORDER BY started_at DESC LIMIT 1),'Unsupported mode did not persist an ERROR run');

-- Invalid identifiers must also fail, be logged when possible, and not be interpolated.
BEGIN
 DECLARE error_caught BOOLEAN DEFAULT false;
 BEGIN
  DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET error_caught=true;
  CALL sp_reconcile_datasets(
   t1_relation => 'not-a-qualified-relation',
   t2_relation => current_catalog() || '.' || current_schema() || '.recon_test_b',
   diagnostic_mode => 'SUMMARY',result_run_id => test_run);
 END;
 IF NOT error_caught THEN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid identifier did not propagate an error';
 END IF;
END;
SELECT assert_true((SELECT status='ERROR' AND failing_phase='VALIDATION'
  FROM recon_run WHERE t1_relation='not-a-qualified-relation'
  ORDER BY started_at DESC LIMIT 1),'Invalid input did not persist an ERROR run');

CALL sp_purge_reconciliation_runs();
SELECT assert_true((SELECT status='SUCCEEDED' FROM recon_housekeeping_log
  ORDER BY started_at DESC LIMIT 1),'Retention procedure did not finish successfully');

DROP TABLE recon_test_a;
DROP TABLE recon_test_b;
