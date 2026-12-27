%sql
-- Databricks SQL / Unity Catalog, DBR 17.0+ stored procedures.
-- Run on a SQL Warehouse that supports session-scoped temporary tables.
-- DEPLOYMENT: select the desired catalog and schema before running this file:
-- USE CATALOG your_catalog; USE SCHEMA your_schema;
-- All persistent objects use the current deployment schema. Inputs may be in any catalog.
-- IMPORTANT: execute as a SQL script (not a single statement); review grants separately.
-- Implemented modes: SUMMARY, ROW_DIFF, COLUMN_PROFILE, KEYED_DIFF, VALUE_PROFILE, SLICE_PROFILE, ALL.
-- ALL runs row and column diagnostics, plus keyed/value and slice diagnostics when configured.
-- OUT parameter intentionally precedes defaulted IN parameters (Databricks parameter rule).
CREATE OR REPLACE PROCEDURE sp_reconcile_datasets(
 IN t1_relation STRING, IN t2_relation STRING,
 OUT result_run_id STRING,
 IN key_columns ARRAY<STRING> default null,-- DEFAULT CAST(array() AS ARRAY<STRING>),
 IN slice_expressions ARRAY<STRING> default null,-- DEFAULT CAST(array() AS ARRAY<STRING>),
 IN order_by_spec ARRAY<STRING> default null,-- DEFAULT CAST(array() AS ARRAY<STRING>),
 IN diagnostic_mode STRING DEFAULT 'ROW_DIFF',
 IN max_display_rows INT DEFAULT 1000,
 IN top_n_values INT DEFAULT 20,
 IN hash_enabled BOOLEAN DEFAULT true,
 IN detail_retention_days INT DEFAULT 30,
 IN summary_retention_days INT DEFAULT 395,
 IN include_cell_differences BOOLEAN DEFAULT false)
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
 DECLARE v_schema_diff_count INT;
 DECLARE v_column_name STRING;
 DECLARE v_column_type STRING;
 DECLARE v_column_sql STRING;
 DECLARE v_numeric BOOLEAN;
 DECLARE v_slice_expression STRING;
 DECLARE v_slice_column STRING;
 DECLARE v_slice_sql STRING;
 DECLARE v_slice_count BIGINT;
 DECLARE v_slice_column_count INT;
 DECLARE v_key_sql STRING;
 DECLARE v_key_column_sql STRING;
 DECLARE v_key_column_count INT;
 DECLARE v_key_type STRING;
 DECLARE v_key_temp STRING;
 DECLARE v_unsupported_columns STRING;
 DECLARE v_state STRING;
 DECLARE v_msg STRING;
 DECLARE v_phase_sequence INT DEFAULT 0;
 DECLARE v_phase_started TIMESTAMP;
 DECLARE v_snapshot1 STRING;
 DECLARE v_snapshot2 STRING;
 DECLARE v_cleanup_failed BOOLEAN DEFAULT false;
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
   BEGIN
     DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET v_cleanup_failed=true;
     IF v_snapshot1 IS NOT NULL THEN
       EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot1,'`');
     END IF;
     IF v_snapshot2 IS NOT NULL THEN
       EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot2,'`');
     END IF;
     IF v_key_temp IS NOT NULL THEN
       EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_key_temp,'`');
     END IF;
   END;
   UPDATE recon_run SET status='ERROR', failing_phase=v_phase,
    error_sqlstate=v_state, error_message=left(regexp_replace(
     IF(v_cleanup_failed,concat(v_msg,'; temporary workspace cleanup failed; close the SQL session to release temporary data'),v_msg),
     '[\r\n]+', ' '), 512),
    completed_at=current_timestamp(),elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),updated_at=current_timestamp()
   WHERE run_id=v_run;
   UPDATE recon_execution_phase SET phase_status='ERROR',completed_at=current_timestamp(),
    elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),
    error_sqlstate=v_state,error_message=left(regexp_replace(v_msg, '[\r\n]+', ' '), 512)
   WHERE run_id=v_run AND phase_status='RUNNING';
   SET result_run_id=v_run;
   RESIGNAL;
 END;

 SET result_run_id=v_run;
 SET v_mode=upper(diagnostic_mode);
 work: BEGIN
 INSERT INTO recon_run(run_id,status,t1_relation,t2_relation,executed_by,started_at,diagnostic_mode,
  key_columns,slice_expressions,order_by_spec,hash_enabled,exact_match_short_circuit,
  max_display_rows,top_n_values,detail_retention_days,summary_retention_days,full_cell_detail,
  detail_expires_at,summary_expires_at,created_at,updated_at)
 VALUES(v_run,'RUNNING',t1_relation,t2_relation,current_user(),v_start,v_mode,
  key_columns,slice_expressions,order_by_spec,hash_enabled,true,
  max_display_rows,top_n_values,detail_retention_days,summary_retention_days,include_cell_differences,
  timestampadd(DAY,detail_retention_days,v_start),timestampadd(DAY,summary_retention_days,v_start),v_start,v_start);

 SET v_phase_sequence=1;
 SET v_phase_started=current_timestamp();
 INSERT INTO recon_execution_phase(run_id,phase_sequence,phase_name,phase_status,started_at,created_at)
 VALUES(v_run,v_phase_sequence,v_phase,'RUNNING',v_phase_started,v_phase_started);

 -- This release accepts simple unquoted identifiers only. Each segment is validated
 -- before interpolation into SQL; scalar metadata values remain bound parameters.
 IF NOT (t1_relation RLIKE '^[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*$'
      AND t2_relation RLIKE '^[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*$') THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Inputs must be unquoted catalog.schema.table identifiers';
 END IF;
 IF v_mode IS NULL OR v_mode NOT IN ('SUMMARY','ROW_DIFF','COLUMN_PROFILE','KEYED_DIFF','VALUE_PROFILE','SLICE_PROFILE','ALL')
    OR detail_retention_days IS NULL OR detail_retention_days < 1
    OR summary_retention_days IS NULL OR summary_retention_days < detail_retention_days
    OR max_display_rows IS NULL OR max_display_rows < 0
    OR top_n_values IS NULL OR top_n_values < 1 THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Unsupported mode or invalid limits/retention';
 END IF;
 IF v_mode IN ('KEYED_DIFF','VALUE_PROFILE') AND coalesce(size(key_columns),0)=0 THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='KEYED_DIFF and VALUE_PROFILE require one or more key columns';
 END IF;
 IF v_mode NOT IN ('KEYED_DIFF','VALUE_PROFILE','ALL') AND coalesce(size(key_columns),0)>0 THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Key columns are only accepted in keyed diagnostic modes';
 END IF;
 IF include_cell_differences IS NULL THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='include_cell_differences cannot be NULL';
 END IF;
 IF v_mode NOT IN ('KEYED_DIFF','ALL') AND include_cell_differences THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Cell details are only accepted in KEYED_DIFF or ALL mode';
 END IF;
 IF v_mode='ALL' AND include_cell_differences AND coalesce(size(key_columns),0)=0 THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='ALL cell details require one or more key columns';
 END IF;
 IF v_mode='SLICE_PROFILE' AND coalesce(size(slice_expressions),0)=0 THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='SLICE_PROFILE requires at least one slice expression';
 END IF;
 IF v_mode NOT IN ('SLICE_PROFILE','ALL') AND coalesce(size(slice_expressions),0)>0 THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Slice expressions are only accepted in SLICE_PROFILE mode';
 END IF;
 IF coalesce(size(order_by_spec),0)>0 THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Custom row ordering is not yet implemented in this release';
 END IF;
 UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
  elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp())
 WHERE run_id=v_run AND phase_sequence=v_phase_sequence;
 SET v_cat1=split_part(t1_relation,'.',1);
 SET v_sch1=split_part(t1_relation,'.',2);
 SET v_tbl1=split_part(t1_relation,'.',3);
 SET v_cat2=split_part(t2_relation,'.',1);
 SET v_sch2=split_part(t2_relation,'.',2);
 SET v_tbl2=split_part(t2_relation,'.',3);
 SET v_t1=concat('`',lower(v_cat1),'`.`',lower(v_sch1),'`.`',lower(v_tbl1),'`');
 SET v_t2=concat('`',lower(v_cat2),'`.`',lower(v_sch2),'`.`',lower(v_tbl2),'`');
 -- Schema comparison: ordinal, exact type and nullability, before touching data.
 SET v_phase='SCHEMA';
 SET v_phase_sequence=v_phase_sequence+1;
 SET v_phase_started=current_timestamp();
 INSERT INTO recon_execution_phase(run_id,phase_sequence,phase_name,phase_status,started_at,created_at)
 VALUES(v_run,v_phase_sequence,v_phase,'RUNNING',v_phase_started,v_phase_started);
 SET v_sql=concat('SELECT to_json(array_sort(collect_list(named_struct(\'p\',ordinal_position,\'n\',column_name,\'t\',full_data_type,\'d\',data_type,\'nullable\',is_nullable)))) FROM `',lower(v_cat1),'`.information_schema.columns WHERE table_catalog = :cat AND table_schema = :sch AND table_name = :tbl');
 EXECUTE IMMEDIATE v_sql INTO v_schema1 USING lower(v_cat1) AS cat,lower(v_sch1) AS sch,lower(v_tbl1) AS tbl;
 SET v_sql=concat('SELECT to_json(array_sort(collect_list(named_struct(\'p\',ordinal_position,\'n\',column_name,\'t\',full_data_type,\'d\',data_type,\'nullable\',is_nullable)))) FROM `',lower(v_cat2),'`.information_schema.columns WHERE table_catalog = :cat AND table_schema = :sch AND table_name = :tbl');
 EXECUTE IMMEDIATE v_sql INTO v_schema2 USING lower(v_cat2) AS cat,lower(v_sch2) AS sch,lower(v_tbl2) AS tbl;
 IF v_schema1 IS NULL OR v_schema2 IS NULL OR v_schema1='[]' OR v_schema2='[]' THEN
   SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Input relation is missing, inaccessible, or has no visible columns';
 END IF;
 IF v_schema1<>v_schema2 THEN
   SET v_sql=concat(
     'INSERT INTO recon_schema_difference(run_id,ordinal_position,t1_column_name,t2_column_name,t1_data_type,t2_data_type,t1_nullable,t2_nullable,comparison_status,detail_message,created_at) ',
     'SELECT :rid,coalesce(a.ordinal_position,b.ordinal_position),a.column_name,b.column_name,a.full_data_type,b.full_data_type,a.is_nullable,b.is_nullable,',
     'CASE WHEN a.ordinal_position IS NULL THEN \'T2_ONLY_COLUMN\' WHEN b.ordinal_position IS NULL THEN \'T1_ONLY_COLUMN\' ',
     'WHEN NOT(a.column_name <=> b.column_name) THEN \'COLUMN_NAME_MISMATCH\' ',
     'WHEN NOT(a.full_data_type <=> b.full_data_type) THEN \'DATA_TYPE_MISMATCH\' ',
     'WHEN NOT(a.is_nullable <=> b.is_nullable) THEN \'NULLABILITY_MISMATCH\' ELSE \'SCHEMA_MISMATCH\' END,',
     '\Ordinal schema differs\,current_timestamp() ',
     'FROM (SELECT * FROM `',lower(v_cat1),'`.information_schema.columns WHERE table_catalog=:cat1 AND table_schema=:sch1 AND table_name=:tbl1) a ',
     'FULL OUTER JOIN (SELECT * FROM `',lower(v_cat2),'`.information_schema.columns WHERE table_catalog=:cat2 AND table_schema=:sch2 AND table_name=:tbl2) b ',
     'ON a.ordinal_position=b.ordinal_position ',
     'WHERE a.ordinal_position IS NULL OR b.ordinal_position IS NULL OR NOT(a.column_name <=> b.column_name) ',
     'OR NOT(a.full_data_type <=> b.full_data_type) OR NOT(a.is_nullable <=> b.is_nullable)');
   EXECUTE IMMEDIATE v_sql USING v_run AS rid,lower(v_cat1) AS cat1,lower(v_sch1) AS sch1,lower(v_tbl1) AS tbl1,
     lower(v_cat2) AS cat2,lower(v_sch2) AS sch2,lower(v_tbl2) AS tbl2;
   SET v_schema_diff_count=(SELECT count(*) FROM recon_schema_difference WHERE run_id=v_run);
   UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
    elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),
    rows_written=v_schema_diff_count
   WHERE run_id=v_run AND phase_sequence=v_phase_sequence;
   UPDATE recon_run SET status='SCHEMA_MISMATCH',schema_difference_count=v_schema_diff_count,
    completed_at=current_timestamp(),elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),updated_at=current_timestamp()
   WHERE run_id=v_run;
   LEAVE work;
 END IF;
 UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
  elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),rows_written=0
 WHERE run_id=v_run AND phase_sequence=v_phase_sequence;

 -- Capture each input once so subsequent phases read stable per-run data.
 -- Captures are sequential and are not an atomic cross-input point-in-time snapshot.
 SET v_phase='SNAPSHOT';
 SET v_phase_sequence=v_phase_sequence+1;
 SET v_phase_started=current_timestamp();
 INSERT INTO recon_execution_phase(run_id,phase_sequence,phase_name,phase_status,started_at,created_at)
 VALUES(v_run,v_phase_sequence,v_phase,'RUNNING',v_phase_started,v_phase_started);
 SET v_snapshot1=concat('recon_work_',replace(v_run,'-',''),'_t1');
 SET v_snapshot2=concat('recon_work_',replace(v_run,'-',''),'_t2');
 SET v_sql=concat('CREATE TEMP TABLE `',v_snapshot1,'` AS SELECT * FROM ',v_t1);
 EXECUTE IMMEDIATE v_sql;
 SET v_sql=concat('CREATE TEMP TABLE `',v_snapshot2,'` AS SELECT * FROM ',v_t2);
 EXECUTE IMMEDIATE v_sql;
 SET v_t1=concat('`',v_snapshot1,'`');
 SET v_t2=concat('`',v_snapshot2,'`');
 UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
  elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),
  phase_metadata=parse_json('{"capture":"sequential, non-atomic across inputs"}')
 WHERE run_id=v_run AND phase_sequence=v_phase_sequence;

 SET v_phase='COUNT';
 SET v_phase_sequence=v_phase_sequence+1;
 SET v_phase_started=current_timestamp();
 INSERT INTO recon_execution_phase(run_id,phase_sequence,phase_name,phase_status,started_at,created_at)
 VALUES(v_run,v_phase_sequence,v_phase,'RUNNING',v_phase_started,v_phase_started);
 SET v_sql=concat('SELECT count(*) FROM ',v_t1);
 EXECUTE IMMEDIATE v_sql INTO v_n1;
 SET v_sql=concat('SELECT count(*) FROM ',v_t2);
 EXECUTE IMMEDIATE v_sql INTO v_n2;
 UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
  elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),rows_read=v_n1+v_n2
 WHERE run_id=v_run AND phase_sequence=v_phase_sequence;

 SET v_phase='EXCEPT_ALL';
 SET v_phase_sequence=v_phase_sequence+1;
 SET v_phase_started=current_timestamp();
 INSERT INTO recon_execution_phase(run_id,phase_sequence,phase_name,phase_status,started_at,created_at)
 VALUES(v_run,v_phase_sequence,v_phase,'RUNNING',v_phase_started,v_phase_started);
 SET v_sql=concat('SELECT count(*) FROM (SELECT * FROM ',v_t1,' EXCEPT ALL SELECT * FROM ',v_t2,')');
 EXECUTE IMMEDIATE v_sql INTO v_d1;
 SET v_sql=concat('SELECT count(*) FROM (SELECT * FROM ',v_t2,' EXCEPT ALL SELECT * FROM ',v_t1,')');
 EXECUTE IMMEDIATE v_sql INTO v_d2;
 UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
  elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),rows_read=v_n1+v_n2
 WHERE run_id=v_run AND phase_sequence=v_phase_sequence;
 UPDATE recon_run SET status=IF(v_d1=0 AND v_d2=0,'MATCH','RUNNING'),
  t1_row_count=v_n1,t2_row_count=v_n2,row_count_diff=v_n1-v_n2,
  t1_minus_t2_count=v_d1,t2_minus_t1_count=v_d2,
  t1_difference_pct=IF(v_n1=0,NULL,100.0*v_d1/v_n1),
  t2_difference_pct=IF(v_n2=0,NULL,100.0*v_d2/v_n2),schema_difference_count=0,updated_at=current_timestamp()
 WHERE run_id=v_run;
 IF v_d1=0 AND v_d2=0 THEN
   EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot1,'`');
   EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot2,'`');
   UPDATE recon_run SET completed_at=current_timestamp(),elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),updated_at=current_timestamp()
   WHERE run_id=v_run;
   LEAVE work;
 END IF;
 IF v_mode IN ('COLUMN_PROFILE','ALL') THEN
   SET v_phase='COLUMN_PROFILE';
   SET v_phase_sequence=v_phase_sequence+1;
   SET v_phase_started=current_timestamp();
   INSERT INTO recon_execution_phase(run_id,phase_sequence,phase_name,phase_status,started_at,created_at)
   VALUES(v_run,v_phase_sequence,v_phase,'RUNNING',v_phase_started,v_phase_started);
   FOR c AS
     SELECT col.p AS ordinal_position,col.n AS column_name,col.t AS full_data_type,col.d AS data_type
     FROM (
       SELECT explode(from_json(v_schema1,
         'ARRAY<STRUCT<p:INT,n:STRING,t:STRING,d:STRING,nullable:STRING>>')) AS col
     ) parsed
     ORDER BY col.p
   DO
     SET v_column_name=c.column_name;
     SET v_column_type=c.full_data_type;
     SET v_column_sql=concat('`',replace(v_column_name,'`','``'),'`');
     SET v_numeric=upper(c.data_type) IN ('TINYINT','SMALLINT','INT','BIGINT','FLOAT','DOUBLE','DECIMAL');
     IF upper(c.data_type) NOT IN ('BOOLEAN','TINYINT','SMALLINT','INT','BIGINT','FLOAT','DOUBLE','DECIMAL',
                                   'STRING','CHAR','VARCHAR','DATE','TIMESTAMP','TIMESTAMP_NTZ') THEN
       SET v_sql=concat(
         'INSERT INTO recon_column_profile(run_id,ordinal_position,column_name,data_type,column_status,created_at) ',
         'VALUES(:rid,:pos,:name,:dtype,\'UNSUPPORTED_TYPE\',current_timestamp())');
       EXECUTE IMMEDIATE v_sql USING v_run AS rid,c.ordinal_position AS pos,
         v_column_name AS name,v_column_type AS dtype;
     ELSE
       SET v_sql=concat(
         'INSERT INTO recon_column_profile(run_id,ordinal_position,column_name,data_type,column_status,',
         't1_directional_diff_count,t2_directional_diff_count,t1_difference_pct,t2_difference_pct,',
         't1_null_count,t2_null_count,null_count_diff,t1_distinct_count,t2_distinct_count,distinct_count_diff,',
         't1_min,t2_min,t1_max,t2_max,t1_sum,t2_sum,sum_diff,t1_avg,t2_avg,created_at) ',
         'SELECT :rid,:pos,:name,:dtype,IF(d.t1_diff+d.t2_diff=0,\'MATCH\',\'DIFFERENT\'),',
         'd.t1_diff,d.t2_diff,IF(:n1=0,NULL,100.0*d.t1_diff/:n1),IF(:n2=0,NULL,100.0*d.t2_diff/:n2),',
         '(SELECT count_if(',v_column_sql,' IS NULL) FROM ',v_t1,'),',
         '(SELECT count_if(',v_column_sql,' IS NULL) FROM ',v_t2,'),',
         '(SELECT count_if(',v_column_sql,' IS NULL) FROM ',v_t1,')-(SELECT count_if(',v_column_sql,' IS NULL) FROM ',v_t2,'),',
         '(SELECT count(DISTINCT ',v_column_sql,') FROM ',v_t1,'),',
         '(SELECT count(DISTINCT ',v_column_sql,') FROM ',v_t2,'),',
         '(SELECT count(DISTINCT ',v_column_sql,') FROM ',v_t1,')-(SELECT count(DISTINCT ',v_column_sql,') FROM ',v_t2,'),',
         IF(upper(c.data_type)='BOOLEAN',
           'CAST(NULL AS STRING),CAST(NULL AS STRING),CAST(NULL AS STRING),CAST(NULL AS STRING),',
           concat('CAST((SELECT min(',v_column_sql,') FROM ',v_t1,') AS STRING),',
             'CAST((SELECT min(',v_column_sql,') FROM ',v_t2,') AS STRING),',
             'CAST((SELECT max(',v_column_sql,') FROM ',v_t1,') AS STRING),',
             'CAST((SELECT max(',v_column_sql,') FROM ',v_t2,') AS STRING),')),
         IF(v_numeric,concat('try_cast((SELECT sum(',v_column_sql,') FROM ',v_t1,') AS DECIMAL(38,10)),',
           'try_cast((SELECT sum(',v_column_sql,') FROM ',v_t2,') AS DECIMAL(38,10)),',
           'try_cast((SELECT sum(',v_column_sql,') FROM ',v_t1,') AS DECIMAL(38,10))-',
           'try_cast((SELECT sum(',v_column_sql,') FROM ',v_t2,') AS DECIMAL(38,10)),',
           'try_cast((SELECT avg(',v_column_sql,') FROM ',v_t1,') AS DECIMAL(38,10)),',
           'try_cast((SELECT avg(',v_column_sql,') FROM ',v_t2,') AS DECIMAL(38,10))'),
           'CAST(NULL AS DECIMAL(38,10)),CAST(NULL AS DECIMAL(38,10)),CAST(NULL AS DECIMAL(38,10)),',
           'CAST(NULL AS DECIMAL(38,10)),CAST(NULL AS DECIMAL(38,10))'),
         ',current_timestamp() FROM (',
         'SELECT (SELECT count(*) FROM (SELECT ',v_column_sql,' FROM ',v_t1,' EXCEPT ALL SELECT ',v_column_sql,' FROM ',v_t2,')) AS t1_diff,',
         '(SELECT count(*) FROM (SELECT ',v_column_sql,' FROM ',v_t2,' EXCEPT ALL SELECT ',v_column_sql,' FROM ',v_t1,')) AS t2_diff) d');
       EXECUTE IMMEDIATE v_sql USING v_run AS rid,c.ordinal_position AS pos,
         v_column_name AS name,v_column_type AS dtype,v_n1 AS n1,v_n2 AS n2;
     END IF;
   END FOR;
   SET v_sql=concat(
     'MERGE INTO recon_column_profile target USING (',
     'SELECT run_id,ordinal_position,row_number() OVER(ORDER BY ',
     'coalesce(t1_directional_diff_count,0)+coalesce(t2_directional_diff_count,0) DESC,ordinal_position) AS profile_rank ',
     'FROM recon_column_profile WHERE run_id=:rid',
     ') source ON target.run_id=source.run_id AND target.ordinal_position=source.ordinal_position ',
     'WHEN MATCHED THEN UPDATE SET mismatch_rank=source.profile_rank');
   EXECUTE IMMEDIATE v_sql USING v_run AS rid;
   UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
     elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),
     rows_written=(SELECT count(*) FROM recon_column_profile WHERE run_id=v_run)
   WHERE run_id=v_run AND phase_sequence=v_phase_sequence;
   IF v_mode='COLUMN_PROFILE' THEN
     EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot1,'`');
     EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot2,'`');
     UPDATE recon_run SET status='DATA_MISMATCH',completed_at=current_timestamp(),
      elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),updated_at=current_timestamp()
     WHERE run_id=v_run;
     LEAVE work;
   END IF;
 END IF;
 IF v_mode IN ('KEYED_DIFF','VALUE_PROFILE') OR (v_mode='ALL' AND coalesce(size(key_columns),0)>0) THEN
   SET v_phase=IF(v_mode='ALL','KEYED_DIFF',v_mode);
   SET v_phase_sequence=v_phase_sequence+1;
   SET v_phase_started=current_timestamp();
   INSERT INTO recon_execution_phase(run_id,phase_sequence,phase_name,phase_status,started_at,created_at)
   VALUES(v_run,v_phase_sequence,v_phase,'RUNNING',v_phase_started,v_phase_started);
   IF size(array_distinct(transform(coalesce(key_columns, array()),x -> lower(x))))<>coalesce(size(key_columns),0) THEN
     SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Key column names must be unique';
   END IF;
   SET v_key_sql='named_struct(';
   FOR k AS SELECT posexplode(coalesce(key_columns, array())) AS (key_position,key_column)
   DO
     IF k.key_column IS NULL OR NOT(k.key_column RLIKE '^[A-Za-z_][A-Za-z0-9_]*$') THEN
       SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Key columns must be simple unquoted column names';
     END IF;
     SET v_key_column_count=(
       SELECT count(*) FROM (
         SELECT explode(from_json(v_schema1,
           'ARRAY<STRUCT<p:INT,n:STRING,t:STRING,d:STRING,nullable:STRING>>')) AS col
       ) parsed WHERE lower(parsed.col.n)=lower(k.key_column)
     );
     SET v_key_type=(
       SELECT max(parsed.col.d) FROM (
         SELECT explode(from_json(v_schema1,
           'ARRAY<STRUCT<p:INT,n:STRING,t:STRING,d:STRING,nullable:STRING>>')) AS col
       ) parsed WHERE lower(parsed.col.n)=lower(k.key_column)
     );
     IF v_key_column_count<>1 THEN
       SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Key column does not exist in the aligned input schema';
     END IF;
     IF upper(v_key_type) NOT IN ('BOOLEAN','TINYINT','SMALLINT','INT','BIGINT','FLOAT','DOUBLE',
                                  'DECIMAL','STRING','CHAR','VARCHAR','DATE','TIMESTAMP','TIMESTAMP_NTZ') THEN
       SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Complex or unsupported key column types are not supported';
     END IF;
     SET v_key_column_sql=concat('`',replace(k.key_column,'`','``'),'`');
     SET v_key_sql=concat(v_key_sql,IF(k.key_position=0,'',','),
       '''k',cast(k.key_position+1 AS STRING),''',',v_key_column_sql);
   END FOR;
   SET v_key_sql=concat(v_key_sql,')');
   SET v_key_temp=concat('recon_keys_',replace(v_run,'-',''));
   SET v_sql=concat(
     'CREATE TEMP TABLE `',v_key_temp,'` AS WITH ',
     't1_groups AS (SELECT ',v_key_sql,' AS key_value,count(*) AS key_count,first(struct(*)) AS row_value FROM ',v_t1,' GROUP BY ',v_key_sql,'),',
     't2_groups AS (SELECT ',v_key_sql,' AS key_value,count(*) AS key_count,first(struct(*)) AS row_value FROM ',v_t2,' GROUP BY ',v_key_sql,') ',
     'SELECT coalesce(a.key_value,b.key_value) AS key_value,a.key_count AS t1_count,b.key_count AS t2_count,',
     'a.row_value AS t1_row,b.row_value AS t2_row FROM t1_groups a FULL OUTER JOIN t2_groups b ',
     'ON a.key_value <=> b.key_value');
   EXECUTE IMMEDIATE v_sql;
   SET v_sql=concat(
     'INSERT INTO recon_duplicate_key(run_id,dataset_side,key_hash,key_data,occurrence_count,created_at,expires_at) ',
     'SELECT :rid,''T1'',sha2(to_json(key_value),256),to_variant_object(key_value),t1_count,current_timestamp(),',
     'timestampadd(DAY,:days,current_timestamp()) FROM `',v_key_temp,'` WHERE t1_count>1');
   EXECUTE IMMEDIATE v_sql USING v_run AS rid,detail_retention_days AS days;
   SET v_sql=concat(
     'INSERT INTO recon_duplicate_key(run_id,dataset_side,key_hash,key_data,occurrence_count,created_at,expires_at) ',
     'SELECT :rid,''T2'',sha2(to_json(key_value),256),to_variant_object(key_value),t2_count,current_timestamp(),',
     'timestampadd(DAY,:days,current_timestamp()) FROM `',v_key_temp,'` WHERE t2_count>1');
   EXECUTE IMMEDIATE v_sql USING v_run AS rid,detail_retention_days AS days;
   IF v_mode IN ('KEYED_DIFF','ALL') THEN
     SET v_sql=concat(
       'INSERT INTO recon_key_difference(run_id,row_status,key_hash,key_data,t1_row_hash,t2_row_hash,',
       't1_row_data,t2_row_data,created_at,expires_at) ',
       'SELECT :rid,CASE WHEN t1_count>1 OR t2_count>1 THEN ''DUPLICATE_KEY_UNPAIRED'' ',
       'WHEN t1_count=1 AND t2_count IS NULL THEN ''T1_ONLY'' ',
       'WHEN t1_count IS NULL AND t2_count=1 THEN ''T2_ONLY'' ELSE ''VALUE_MISMATCH'' END,',
       'sha2(to_json(key_value),256),to_variant_object(key_value),',
       'IF(:hash_flag AND t1_count=1,sha2(to_json(t1_row),256),NULL),',
       'IF(:hash_flag AND t2_count=1,sha2(to_json(t2_row),256),NULL),',
       'IF(t1_count=1,to_variant_object(t1_row),CAST(NULL AS VARIANT)),',
       'IF(t2_count=1,to_variant_object(t2_row),CAST(NULL AS VARIANT)),',
       'current_timestamp(),timestampadd(DAY,:days,current_timestamp()) ',
       'FROM `',v_key_temp,'` WHERE t1_count>1 OR t2_count>1 OR ',
       '(t1_count=1 AND t2_count IS NULL) OR (t1_count IS NULL AND t2_count=1) OR ',
       '(t1_count=1 AND t2_count=1 AND NOT(t1_row <=> t2_row))');
     EXECUTE IMMEDIATE v_sql USING v_run AS rid,hash_enabled AS hash_flag,detail_retention_days AS days;
   END IF;
   IF v_mode IN ('KEYED_DIFF','ALL') THEN
     UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
       elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),
       rows_written=(SELECT count(*) FROM recon_key_difference WHERE run_id=v_run)
         +(SELECT count(*) FROM recon_duplicate_key WHERE run_id=v_run)
     WHERE run_id=v_run AND phase_sequence=v_phase_sequence;
   END IF;
   IF v_mode IN ('VALUE_PROFILE','ALL') THEN
     IF v_mode='VALUE_PROFILE' THEN
       UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
         elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),
         rows_written=(SELECT count(*) FROM recon_duplicate_key WHERE run_id=v_run)
       WHERE run_id=v_run AND phase_sequence=v_phase_sequence;
     END IF;
     SET v_phase='VALUE_PROFILE';
     SET v_phase_sequence=v_phase_sequence+1;
     SET v_phase_started=current_timestamp();
     INSERT INTO recon_execution_phase(run_id,phase_sequence,phase_name,phase_status,started_at,created_at)
     VALUES(v_run,v_phase_sequence,v_phase,'RUNNING',v_phase_started,v_phase_started);
     FOR c AS
       SELECT col.p AS ordinal_position,col.n AS column_name,col.t AS full_data_type,col.d AS data_type
       FROM (
         SELECT explode(from_json(v_schema1,
           'ARRAY<STRUCT<p:INT,n:STRING,t:STRING,d:STRING,nullable:STRING>>')) AS col
       ) parsed
       ORDER BY col.p
     DO
       IF upper(c.data_type) NOT IN ('BOOLEAN','TINYINT','SMALLINT','INT','BIGINT','FLOAT','DOUBLE',
                                     'DECIMAL','STRING','CHAR','VARCHAR','DATE','TIMESTAMP','TIMESTAMP_NTZ') THEN
         SET v_unsupported_columns=concat_ws(', ',v_unsupported_columns,c.column_name);
       ELSE
         SET v_column_sql=concat('`',replace(c.column_name,'`','``'),'`');
         SET v_sql=concat(
           'INSERT INTO recon_value_profile(run_id,ordinal_position,column_name,value_rank,t1_value,t2_value,',
           'difference_type,occurrence_count,pct_of_column_mismatches,created_at,expires_at) ',
           'WITH transitions AS (SELECT CAST(t1_row.',v_column_sql,' AS STRING) AS t1_value,',
           'CAST(t2_row.',v_column_sql,' AS STRING) AS t2_value,',
           'CASE WHEN t1_row.',v_column_sql,' IS NULL THEN ''T1_NULL'' ',
           'WHEN t2_row.',v_column_sql,' IS NULL THEN ''T2_NULL'' ELSE ''VALUE'' END AS difference_type,',
           'count(*) AS occurrence_count FROM `',v_key_temp,'` ',
           'WHERE t1_count=1 AND t2_count=1 AND NOT(t1_row <=> t2_row) ',
           'AND NOT(t1_row.',v_column_sql,' <=> t2_row.',v_column_sql,') ',
           'GROUP BY CAST(t1_row.',v_column_sql,' AS STRING),CAST(t2_row.',v_column_sql,' AS STRING),',
           'CASE WHEN t1_row.',v_column_sql,' IS NULL THEN ''T1_NULL'' ',
           'WHEN t2_row.',v_column_sql,' IS NULL THEN ''T2_NULL'' ELSE ''VALUE'' END),',
           'ranked AS (SELECT *,row_number() OVER(ORDER BY occurrence_count DESC,difference_type,',
           't1_value NULLS FIRST,t2_value NULLS FIRST) AS value_rank,',
           'sum(occurrence_count) OVER() AS column_mismatches FROM transitions) ',
           'SELECT :rid,:pos,:name,value_rank,t1_value,t2_value,difference_type,occurrence_count,',
           '100.0*occurrence_count/column_mismatches,current_timestamp(),',
           'timestampadd(DAY,:days,current_timestamp()) FROM ranked WHERE value_rank<=:top_n');
         EXECUTE IMMEDIATE v_sql USING v_run AS rid,c.ordinal_position AS pos,
           c.column_name AS name,detail_retention_days AS days,top_n_values AS top_n;
       END IF;
     END FOR;
     UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
       elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),
       rows_written=(SELECT count(*) FROM recon_value_profile WHERE run_id=v_run),
       phase_metadata=IF(v_unsupported_columns IS NULL,NULL,
         to_variant_object(named_struct('unsupported_columns',v_unsupported_columns)))
     WHERE run_id=v_run AND phase_sequence=v_phase_sequence;
   END IF;
   IF include_cell_differences THEN
     SET v_phase='CELL_DIFFERENCE';
     SET v_phase_sequence=v_phase_sequence+1;
     SET v_phase_started=current_timestamp();
     INSERT INTO recon_execution_phase(run_id,phase_sequence,phase_name,phase_status,started_at,created_at)
     VALUES(v_run,v_phase_sequence,v_phase,'RUNNING',v_phase_started,v_phase_started);
     FOR c AS
       SELECT col.p AS ordinal_position,col.n AS column_name,col.t AS full_data_type,col.d AS data_type
       FROM (
         SELECT explode(from_json(v_schema1,
           'ARRAY<STRUCT<p:INT,n:STRING,t:STRING,d:STRING,nullable:STRING>>')) AS col
       ) parsed
       ORDER BY col.p
     DO
       SET v_column_sql=concat('`',replace(c.column_name,'`','``'),'`');
       SET v_sql=concat(
         'INSERT INTO recon_cell_difference(run_id,key_hash,key_data,ordinal_position,column_name,data_type,',
         't1_value,t2_value,difference_type,created_at,expires_at) ',
         'SELECT :rid,sha2(to_json(key_value),256),to_variant_object(key_value),:pos,:name,:dtype,',
         'CAST(t1_row.',v_column_sql,' AS STRING),CAST(t2_row.',v_column_sql,' AS STRING),',
         'CASE WHEN t1_row.',v_column_sql,' IS NULL THEN ''T1_NULL'' ',
         'WHEN t2_row.',v_column_sql,' IS NULL THEN ''T2_NULL'' ELSE ''VALUE'' END,',
         'current_timestamp(),timestampadd(DAY,:days,current_timestamp()) FROM `',v_key_temp,'` ',
         'WHERE t1_count=1 AND t2_count=1 AND NOT(t1_row <=> t2_row) ',
         'AND NOT(t1_row.',v_column_sql,' <=> t2_row.',v_column_sql,')');
       EXECUTE IMMEDIATE v_sql USING v_run AS rid,c.ordinal_position AS pos,
         c.column_name AS name,c.full_data_type AS dtype,detail_retention_days AS days;
     END FOR;
     UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
       elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),
       rows_written=(SELECT count(*) FROM recon_cell_difference WHERE run_id=v_run)
     WHERE run_id=v_run AND phase_sequence=v_phase_sequence;
   END IF;
   EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_key_temp,'`');
   IF v_mode<>'ALL' THEN
     EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot1,'`');
     EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot2,'`');
     UPDATE recon_run SET status='DATA_MISMATCH',completed_at=current_timestamp(),
      elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),updated_at=current_timestamp()
     WHERE run_id=v_run;
     LEAVE work;
   END IF;
 END IF;
 IF v_mode IN ('SLICE_PROFILE','ALL') AND coalesce(size(slice_expressions),0)>0 THEN
   SET v_phase='SLICE_PROFILE';
   SET v_phase_sequence=v_phase_sequence+1;
   SET v_phase_started=current_timestamp();
   INSERT INTO recon_execution_phase(run_id,phase_sequence,phase_name,phase_status,started_at,created_at)
   VALUES(v_run,v_phase_sequence,v_phase,'RUNNING',v_phase_started,v_phase_started);
   FOR s AS SELECT posexplode(slice_expressions) AS (slice_level,slice_expression)
   DO
     SET v_slice_expression=s.slice_expression;
     IF NOT (v_slice_expression RLIKE '^[A-Za-z_][A-Za-z0-9_]*$'
          OR upper(v_slice_expression) RLIKE '^DATE\\([A-Za-z_][A-Za-z0-9_]*\\)$') THEN
       SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Slice expression must be a column name or DATE(column_name)';
     END IF;
     SET v_slice_column=IF(upper(v_slice_expression) RLIKE '^DATE\\(',
       regexp_extract(v_slice_expression,'(?i)^DATE\\(([A-Za-z_][A-Za-z0-9_]*)\\)$',1),
       v_slice_expression);
     SET v_slice_column_count=(
       SELECT count(*) FROM (
         SELECT explode(from_json(v_schema1,
           'ARRAY<STRUCT<p:INT,n:STRING,t:STRING,d:STRING,nullable:STRING>>')) AS col
       ) parsed WHERE lower(parsed.col.n)=lower(v_slice_column)
     );
     IF v_slice_column_count<>1 THEN
       SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Slice column does not exist in the aligned input schema';
     END IF;
     SET v_slice_sql=concat('`',replace(v_slice_column,'`','``'),'`');
     IF upper(v_slice_expression) RLIKE '^DATE\\(' THEN
       SET v_slice_sql=concat('DATE(',v_slice_sql,')');
     END IF;
     SET v_sql=concat('SELECT count(*) FROM (SELECT ',v_slice_sql,' AS slice_value FROM ',v_t1,
       ' UNION SELECT ',v_slice_sql,' AS slice_value FROM ',v_t2,')');
     EXECUTE IMMEDIATE v_sql INTO v_slice_count;
     IF v_slice_count>max_display_rows THEN
       SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Slice cardinality exceeds max_display_rows limit';
     END IF;
     SET v_sql=concat(
       'INSERT INTO recon_slice_profile(run_id,slice_level,slice_hash,slice_data,t1_row_count,t2_row_count,',
       'row_count_diff,t1_only_count,t2_only_count,slice_status,created_at,expires_at) ',
       'WITH t1_counts AS (SELECT ',v_slice_sql,' AS slice_value,count(*) AS row_count FROM ',v_t1,' GROUP BY ',v_slice_sql,'),',
       't2_counts AS (SELECT ',v_slice_sql,' AS slice_value,count(*) AS row_count FROM ',v_t2,' GROUP BY ',v_slice_sql,'),',
       't1_only AS (SELECT slice_value,count(*) AS diff_count FROM (SELECT ',v_slice_sql,' AS slice_value,struct(*) AS row_data FROM ',v_t1,
         ' EXCEPT ALL SELECT ',v_slice_sql,' AS slice_value,struct(*) AS row_data FROM ',v_t2,') d GROUP BY slice_value),',
       't2_only AS (SELECT slice_value,count(*) AS diff_count FROM (SELECT ',v_slice_sql,' AS slice_value,struct(*) AS row_data FROM ',v_t2,
         ' EXCEPT ALL SELECT ',v_slice_sql,' AS slice_value,struct(*) AS row_data FROM ',v_t1,') d GROUP BY slice_value),',
       'metrics AS (SELECT coalesce(a.slice_value,b.slice_value) AS slice_value,coalesce(a.row_count,0) AS t1_count,',
         'coalesce(b.row_count,0) AS t2_count FROM t1_counts a FULL OUTER JOIN t2_counts b ON a.slice_value <=> b.slice_value) ',
       'SELECT :rid,:level,sha2(to_json(named_struct(''value'',m.slice_value)),256),',
       'to_variant_object(named_struct(''expression'',:expr,''value'',m.slice_value)),m.t1_count,m.t2_count,',
       'm.t1_count-m.t2_count,coalesce(a.diff_count,0),coalesce(b.diff_count,0),',
       'IF(coalesce(a.diff_count,0)+coalesce(b.diff_count,0)=0,''MATCH'',''DATA_MISMATCH''),',
       'current_timestamp(),timestampadd(DAY,:days,current_timestamp()) ',
       'FROM metrics m LEFT JOIN t1_only a ON m.slice_value <=> a.slice_value ',
       'LEFT JOIN t2_only b ON m.slice_value <=> b.slice_value');
     EXECUTE IMMEDIATE v_sql USING v_run AS rid,s.slice_level+1 AS level,
       v_slice_expression AS expr,detail_retention_days AS days;
   END FOR;
   UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
     elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),
     rows_written=(SELECT count(*) FROM recon_slice_profile WHERE run_id=v_run)
   WHERE run_id=v_run AND phase_sequence=v_phase_sequence;
   IF v_mode='SLICE_PROFILE' THEN
     EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot1,'`');
     EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot2,'`');
     UPDATE recon_run SET status='DATA_MISMATCH',completed_at=current_timestamp(),
      elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),updated_at=current_timestamp()
     WHERE run_id=v_run;
     LEAVE work;
   END IF;
 END IF;
 IF v_mode='SUMMARY' THEN
   EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot1,'`');
   EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot2,'`');
   UPDATE recon_run SET status='DATA_MISMATCH',completed_at=current_timestamp(),
    elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),updated_at=current_timestamp() WHERE run_id=v_run;
   LEAVE work;
 END IF;
 SET v_phase='ROW_EVIDENCE';
 SET v_phase_sequence=v_phase_sequence+1;
 SET v_phase_started=current_timestamp();
 INSERT INTO recon_execution_phase(run_id,phase_sequence,phase_name,phase_status,started_at,created_at)
 VALUES(v_run,v_phase_sequence,v_phase,'RUNNING',v_phase_started,v_phase_started);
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
 UPDATE recon_execution_phase SET phase_status='SUCCEEDED',completed_at=current_timestamp(),
  elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),
  rows_written=(SELECT count(*) FROM recon_row_difference WHERE run_id=v_run)
 WHERE run_id=v_run AND phase_sequence=v_phase_sequence;
 EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot1,'`');
 EXECUTE IMMEDIATE concat('DROP TEMP TABLE IF EXISTS `',v_snapshot2,'`');
 UPDATE recon_run SET status='DATA_MISMATCH',completed_at=current_timestamp(),
  elapsed_ms=timestampdiff(MILLISECOND,started_at,current_timestamp()),updated_at=current_timestamp() WHERE run_id=v_run;
 END work;
END;
-- NOTE: Canonical hashing, custom ordering, quoted identifiers and combinatorial slices
-- remain incomplete; see implementation-status.md for compatibility caveats.
