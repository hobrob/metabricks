-- Databricks SQL / Unity Catalog / DBR 17.0+.
-- Select the deployment catalog and schema before executing this script.
-- All persistent objects use this deployment schema. Inputs may be in any catalog.

-- The deployment schema must already exist. USE CATALOG and USE SCHEMA before running.

CREATE TABLE IF NOT EXISTS recon_run (
  run_id STRING NOT NULL,
  status STRING NOT NULL,
  t1_relation STRING NOT NULL,
  t2_relation STRING NOT NULL,
  executed_by STRING,
  started_at TIMESTAMP NOT NULL,
  completed_at TIMESTAMP,
  elapsed_ms BIGINT,
  diagnostic_mode STRING,
  parameters VARIANT,
  key_columns ARRAY<STRING>,
  slice_expressions ARRAY<STRING>,
  order_by_spec ARRAY<STRING>,
  hash_enabled BOOLEAN,
  full_cell_detail BOOLEAN,
  exact_match_short_circuit BOOLEAN,
  max_display_rows INT,
  top_n_values INT,
  detail_retention_days INT,
  summary_retention_days INT,
  t1_row_count BIGINT,
  t2_row_count BIGINT,
  row_count_diff BIGINT,
  t1_minus_t2_count BIGINT,
  t2_minus_t1_count BIGINT,
  t1_difference_pct DECIMAL(20,8),
  t2_difference_pct DECIMAL(20,8),
  schema_difference_count INT,
  failing_phase STRING,
  error_sqlstate STRING,
  error_message STRING,
  detail_expires_at TIMESTAMP,
  summary_expires_at TIMESTAMP,
  created_at TIMESTAMP NOT NULL,
  updated_at TIMESTAMP NOT NULL
) USING DELTA CLUSTER BY (run_id);

CREATE TABLE IF NOT EXISTS recon_schema_difference (
  run_id STRING NOT NULL,
  ordinal_position INT,
  t1_column_name STRING,
  t2_column_name STRING,
  t1_data_type STRING,
  t2_data_type STRING,
  t1_nullable STRING,
  t2_nullable STRING,
  comparison_status STRING NOT NULL,
  detail_message STRING,
  created_at TIMESTAMP NOT NULL
) USING DELTA CLUSTER BY (run_id);

CREATE TABLE IF NOT EXISTS recon_row_difference (
  run_id STRING NOT NULL,
  difference_direction STRING NOT NULL,
  difference_ordinal BIGINT,
  row_hash STRING,
  row_data VARIANT NOT NULL,
  created_at TIMESTAMP NOT NULL,
  expires_at TIMESTAMP NOT NULL
) USING DELTA CLUSTER BY (run_id);

CREATE TABLE IF NOT EXISTS recon_column_profile (
  run_id STRING NOT NULL,
  ordinal_position INT NOT NULL,
  column_name STRING NOT NULL,
  data_type STRING NOT NULL,
  column_status STRING NOT NULL,
  mismatch_rank INT,
  t1_directional_diff_count BIGINT,
  t2_directional_diff_count BIGINT,
  t1_difference_pct DECIMAL(20,8),
  t2_difference_pct DECIMAL(20,8),
  t1_null_count BIGINT,
  t2_null_count BIGINT,
  null_count_diff BIGINT,
  t1_distinct_count BIGINT,
  t2_distinct_count BIGINT,
  distinct_count_diff BIGINT,
  t1_min STRING,
  t2_min STRING,
  t1_max STRING,
  t2_max STRING,
  t1_sum DECIMAL(38,10),
  t2_sum DECIMAL(38,10),
  sum_diff DECIMAL(38,10),
  t1_avg DECIMAL(38,10),
  t2_avg DECIMAL(38,10),
  profile_metadata VARIANT,
  created_at TIMESTAMP NOT NULL
) USING DELTA CLUSTER BY (run_id);

CREATE TABLE IF NOT EXISTS recon_key_difference (
  run_id STRING NOT NULL,
  row_status STRING NOT NULL,
  key_hash STRING,
  key_data VARIANT NOT NULL,
  t1_row_hash STRING,
  t2_row_hash STRING,
  t1_row_data VARIANT,
  t2_row_data VARIANT,
  created_at TIMESTAMP NOT NULL,
  expires_at TIMESTAMP NOT NULL
) USING DELTA CLUSTER BY (run_id);

CREATE TABLE IF NOT EXISTS recon_cell_difference (
  run_id STRING NOT NULL,
  key_hash STRING NOT NULL,
  key_data VARIANT NOT NULL,
  ordinal_position INT NOT NULL,
  column_name STRING NOT NULL,
  data_type STRING,
  t1_value STRING,
  t2_value STRING,
  difference_type STRING NOT NULL,
  created_at TIMESTAMP NOT NULL,
  expires_at TIMESTAMP NOT NULL
) USING DELTA CLUSTER BY (run_id);

CREATE TABLE IF NOT EXISTS recon_value_profile (
  run_id STRING NOT NULL,
  ordinal_position INT NOT NULL,
  column_name STRING NOT NULL,
  value_rank INT NOT NULL,
  t1_value STRING,
  t2_value STRING,
  difference_type STRING NOT NULL,
  occurrence_count BIGINT NOT NULL,
  pct_of_column_mismatches DECIMAL(20,8),
  created_at TIMESTAMP NOT NULL,
  expires_at TIMESTAMP NOT NULL
) USING DELTA CLUSTER BY (run_id);

CREATE TABLE IF NOT EXISTS recon_slice_profile (
  run_id STRING NOT NULL,
  slice_level INT NOT NULL,
  slice_hash STRING NOT NULL,
  slice_data VARIANT NOT NULL,
  t1_row_count BIGINT NOT NULL,
  t2_row_count BIGINT NOT NULL,
  row_count_diff BIGINT NOT NULL,
  t1_only_count BIGINT,
  t2_only_count BIGINT,
  slice_status STRING NOT NULL,
  created_at TIMESTAMP NOT NULL,
  expires_at TIMESTAMP NOT NULL
) USING DELTA CLUSTER BY (run_id);

CREATE TABLE IF NOT EXISTS recon_duplicate_key (
  run_id STRING NOT NULL,
  dataset_side STRING NOT NULL,
  key_hash STRING NOT NULL,
  key_data VARIANT NOT NULL,
  occurrence_count BIGINT NOT NULL,
  created_at TIMESTAMP NOT NULL,
  expires_at TIMESTAMP NOT NULL
) USING DELTA CLUSTER BY (run_id);

CREATE TABLE IF NOT EXISTS recon_execution_phase (
  run_id STRING NOT NULL,
  phase_sequence INT NOT NULL,
  phase_name STRING NOT NULL,
  phase_status STRING NOT NULL,
  started_at TIMESTAMP NOT NULL,
  completed_at TIMESTAMP,
  elapsed_ms BIGINT,
  rows_read BIGINT,
  rows_written BIGINT,
  phase_metadata VARIANT,
  error_sqlstate STRING,
  error_message STRING,
  created_at TIMESTAMP NOT NULL
) USING DELTA CLUSTER BY (run_id);

CREATE TABLE IF NOT EXISTS recon_housekeeping_log (
  housekeeping_id STRING NOT NULL,
  started_at TIMESTAMP NOT NULL,
  completed_at TIMESTAMP,
  status STRING NOT NULL,
  evidence_rows_deleted BIGINT,
  summary_runs_deleted BIGINT,
  error_sqlstate STRING,
  error_message STRING
) USING DELTA CLUSTER BY (housekeeping_id);

CREATE OR REPLACE VIEW v_recon_run_summary AS
SELECT run_id,status,t1_relation,t2_relation,executed_by,started_at,completed_at,elapsed_ms,
 t1_row_count,t2_row_count,row_count_diff,t1_minus_t2_count,t2_minus_t1_count,
 t1_difference_pct,t2_difference_pct,
 schema_difference_count,diagnostic_mode,detail_expires_at,summary_expires_at,
 failing_phase,error_sqlstate,error_message FROM recon_run;
CREATE OR REPLACE VIEW v_recon_latest_run AS
SELECT * EXCEPT (latest_rank) FROM (
 SELECT r.*, ROW_NUMBER() OVER(PARTITION BY t1_relation,t2_relation ORDER BY started_at DESC,run_id DESC) latest_rank
 FROM v_recon_run_summary r) WHERE latest_rank=1;
-- SECURITY: grant SELECT on summary views separately from sensitive evidence tables.
-- This bootstrap records housekeeping runs but does not create a schedule or delete data.
-- Schedule and operationally validate idempotent cleanup separately in each deployment.
