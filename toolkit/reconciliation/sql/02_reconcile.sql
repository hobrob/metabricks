-- Databricks SQL / Unity Catalog, SQL Warehouse or DBR 17.0+.
-- DEPLOYMENT: select the desired catalog and schema before running this file:
-- USE CATALOG your_catalog; USE SCHEMA your_schema;
-- All persistent objects use the current deployment schema. Inputs may be in any catalog.
-- IMPORTANT: execute as a SQL script (not a single statement); review grants separately.
-- Reviewed core subset: exact multiset comparison and persisted row evidence; NOT full V1.
-- Unsupported advanced modes fail closed rather than silently returning incomplete diagnostics.
-- OUT parameter intentionally precedes defaulted IN parameters (Databricks parameter rule).
CREATE OR REPLACE PROCEDURE sp_reconcile_datasets(
 IN t1_relation STRING, IN t2_relation STRING,
 OUT result_run_id STRING,
 IN key_columns ARRAY<STRING> DEFAULT CAST(array() AS ARRAY<STRING>),
 IN slice_expressions ARRAY<STRING> DEFAULT CAST(array() AS ARRAY<STRING>),
 IN order_by_spec ARRAY<STRING> DEFAULT CAST(array() AS ARRAY<STRING>),
 IN diagnostic_mode STRING DEFAULT 'ROW_DIFF',
 IN max_display_rows INT DEFAULT 1000,
 IN top_n_values INT DEFAULT 20,
 IN hash_enabled BOOLEAN DEFAULT true,
 IN detail_retention_days INT DEFAULT 30,
 IN summary_retention_days INT DEFAULT 395)
LANGUAGE SQL SQL SECURITY INVOKER MODIFIES SQL DATA
AS
BEGIN
 DECLARE v_run STRING DEFAULT uuid();
 DECLARE v_start TIMESTAMP DEFAULT current_timestamp();
 DECLARE v_phase STRING DEFAULT 'VALIDATION';
 DECLARE v_sql STRING;
 DECLARE v_n1 BIGINT;
 DECLARE v_n2 BIGINT;
 DECLARE v_d1 BIGINT;
 DECLARE v_d2 BIGINT;
 DECLARE v_schema1 STRING;
 DECLARE v_schema2 STRING;
 DECLARE v_state STRING;
 DECLARE v_msg STRING;
 DECLARE v_t1 STRING;
 DECLARE v_t2 STRING;
 DECLARE v_mode STRING;
 DECLARE v_cat1 STRING;
 DECLARE v_cat2 STRING;
 DECLARE v_sch1 STRING;
 DECLARE v_sch2 STRING;
 DECLARE v_tbl1 STRING;
 DECLARE v_tbl2 STRING;
 DECLARE EXIT HANDLER FOR SQLEXCEPTION
 BEGIN
   GET DIAGNOSTICS CONDITION 1 v_state = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
   UPDATE recon_run SET status='ERROR', failing_phase=v_phase,
    error_sqlstate=v_state, error_message=left(regexp_replace(v_msg, '[\r\n]+', ' '), 512),
    completed_at=current_timestamp(),elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),updated_at=current_timestamp()
   WHERE run_id=v_run;
   SET result_run_id=v_run;
 END;
 SET result_run_id=v_run;
 SET v_mode=upper(diagnostic_mode);
 work: BEGIN
 INSERT INTO recon_run(run_id,status,t1_relation,t2_relation,executed_by,started_at,diagnostic_mode,
  key_columns,slice_expressions,order_by_spec,hash_enabled,exact_match_short_circuit,
  max_display_rows,top_n_values,detail_retention_days,summary_retention_days,
  detail_expires_at,summary_expires_at,created_at,updated_at)
 VALUES(v_run,'RUNNING',t1_relation,t2_relation,current_user(),v_start,v_mode,
  key_columns,slice_expressions,order_by_spec,hash_enabled,true,
  max_display_rows,top_n_values,detail_retention_days,summary_retention_days,
  timestampadd(DAY,detail_retention_days,v_start),timestampadd(DAY,summary_retention_days,v_start),v_start,v_start);

 -- Accept only three-part unquoted names. Restriction prevents SQL injection in dynamic statements.
 -- Validation failures are recorded as ERROR only after a run header exists.
 IF NOT (t1_relation RLIKE '^[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*$'
      AND t2_relation RLIKE '^[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*$') THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Inputs must be unquoted catalog.schema.table identifiers';
 END IF;
 IF v_mode IS NULL OR v_mode NOT IN ('SUMMARY','ROW_DIFF')
    OR detail_retention_days IS NULL OR detail_retention_days < 1
    OR summary_retention_days IS NULL OR summary_retention_days < detail_retention_days
    OR max_display_rows IS NULL OR max_display_rows < 0
    OR top_n_values IS NULL OR top_n_values < 1 THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Unsupported mode or invalid limits/retention';
 END IF;
 IF coalesce(size(key_columns),0)>0 OR coalesce(size(slice_expressions),0)>0 THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Key and slice diagnostics not yet implemented in this release';
 END IF;
 SET v_cat1=split_part(t1_relation,'.',1);
 SET v_sch1=split_part(t1_relation,'.',2);
 SET v_tbl1=split_part(t1_relation,'.',3);
 SET v_cat2=split_part(t2_relation,'.',1);
 SET v_sch2=split_part(t2_relation,'.',2);
 SET v_tbl2=split_part(t2_relation,'.',3);
 SET v_t1=concat('`',replace(t1_relation,'.','`.`'),'`');
 SET v_t2=concat('`',replace(t2_relation,'.','`.`'),'`');
 -- Schema comparison: ordinal, exact type and nullability, before touching data.
 SET v_phase='SCHEMA';
 SET v_sql=concat('SELECT to_json(array_sort(collect_list(named_struct(''p'',ordinal_position,''n'',column_name,''t'',full_data_type,''nullable'',is_nullable)))) FROM `',v_cat1,'`.information_schema.columns WHERE table_catalog = :cat AND table_schema = :sch AND table_name = :tbl');
 EXECUTE IMMEDIATE v_sql INTO v_schema1 USING v_cat1 AS cat,v_sch1 AS sch,v_tbl1 AS tbl;
 SET v_sql=concat('SELECT to_json(array_sort(collect_list(named_struct(''p'',ordinal_position,''n'',column_name,''t'',full_data_type,''nullable'',is_nullable)))) FROM `',v_cat2,'`.information_schema.columns WHERE table_catalog = :cat AND table_schema = :sch AND table_name = :tbl');
 EXECUTE IMMEDIATE v_sql INTO v_schema2 USING v_cat2 AS cat,v_sch2 AS sch,v_tbl2 AS tbl;
 IF v_schema1 IS NULL OR v_schema2 IS NULL OR v_schema1='[]' OR v_schema2='[]' OR v_schema1<>v_schema2 THEN
   UPDATE recon_run SET status='SCHEMA_MISMATCH',schema_difference_count=1,
    completed_at=current_timestamp(),elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),updated_at=current_timestamp()
   WHERE run_id=v_run;
   LEAVE work;
 END IF;
 SET v_phase='COUNT';
 SET v_sql=concat('SELECT count(*) FROM ',v_t1);
 EXECUTE IMMEDIATE v_sql INTO v_n1;
 SET v_sql=concat('SELECT count(*) FROM ',v_t2);
 EXECUTE IMMEDIATE v_sql INTO v_n2;
 SET v_phase='EXCEPT_ALL';
 SET v_sql=concat('SELECT count(*) FROM (SELECT * FROM ',v_t1,' EXCEPT ALL SELECT * FROM ',v_t2,')');
 EXECUTE IMMEDIATE v_sql INTO v_d1;
 SET v_sql=concat('SELECT count(*) FROM (SELECT * FROM ',v_t2,' EXCEPT ALL SELECT * FROM ',v_t1,')');
 EXECUTE IMMEDIATE v_sql INTO v_d2;
 UPDATE recon_run SET status=IF(v_d1=0 AND v_d2=0,'MATCH','RUNNING'),
  t1_row_count=v_n1,t2_row_count=v_n2,row_count_diff=v_n1-v_n2,
  t1_minus_t2_count=v_d1,t2_minus_t1_count=v_d2,
  t1_difference_pct=IF(v_n1=0,NULL,100.0*v_d1/v_n1),
  t2_difference_pct=IF(v_n2=0,NULL,100.0*v_d2/v_n2),schema_difference_count=0,
  completed_at=current_timestamp(),elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),updated_at=current_timestamp()
 WHERE run_id=v_run;
 IF v_d1=0 AND v_d2=0 THEN LEAVE work; END IF;
 IF v_mode='SUMMARY' THEN
   UPDATE recon_run SET status='DATA_MISMATCH',updated_at=current_timestamp() WHERE run_id=v_run;
   LEAVE work;
 END IF;
 SET v_phase='ROW_EVIDENCE';
 -- Duplicate occurrences are retained: EXCEPT ALL is deliberately NOT DISTINCT.
 -- VARIANT captures all fields; row hash is diagnostic only.
 SET v_sql=concat('INSERT INTO recon_row_difference(run_id,difference_direction,difference_ordinal,row_hash,row_data,created_at,expires_at) ',
 'SELECT :rid, ''T1_ONLY'',row_number() OVER(ORDER BY to_json(struct(*))),IF(:hash_flag,sha2(to_json(struct(*)),256),NULL),to_variant_object(struct(*)),current_timestamp(),timestampadd(DAY,:days,current_timestamp()) ',
 'FROM (SELECT * FROM ',v_t1,' EXCEPT ALL SELECT * FROM ',v_t2,')');
 EXECUTE IMMEDIATE v_sql USING v_run AS rid,detail_retention_days AS days,hash_enabled AS hash_flag;
 SET v_sql=concat('INSERT INTO recon_row_difference(run_id,difference_direction,difference_ordinal,row_hash,row_data,created_at,expires_at) ',
 'SELECT :rid, ''T2_ONLY'',row_number() OVER(ORDER BY to_json(struct(*))),IF(:hash_flag,sha2(to_json(struct(*)),256),NULL),to_variant_object(struct(*)),current_timestamp(),timestampadd(DAY,:days,current_timestamp()) ',
 'FROM (SELECT * FROM ',v_t2,' EXCEPT ALL SELECT * FROM ',v_t1,')');
 EXECUTE IMMEDIATE v_sql USING v_run AS rid,detail_retention_days AS days,hash_enabled AS hash_flag;
 UPDATE recon_run SET status='DATA_MISMATCH',updated_at=current_timestamp() WHERE run_id=v_run;
 END work;
END;
-- NOTE: V1 diagnostic modes COLUMN_PROFILE, KEYED_DIFF, VALUE_PROFILE and SLICE_PROFILE
-- are intentionally rejected until implemented; never interpret this file as full spec coverage.
