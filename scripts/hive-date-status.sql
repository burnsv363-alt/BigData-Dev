-- Hive MapReduce job on queue hive reading /input/job1 so totals reconcile with Job 1 (StatusCountJob).
-- Date is the day/month/year text from the log. Status is the HTTP code.
-- Rows that do not match the access-log shape are dropped, same idea as Job 1.
SET hive.execution.engine=mr;
SET mapreduce.job.queuename=hive;
SET mapred.job.queue.name=hive;
SET mapreduce.job.name=hive_date_status;
SET hive.auto.convert.join=false;
SET mapreduce.input.fileinputformat.split.maxsize=4194304;

CREATE DATABASE IF NOT EXISTS project4;
USE project4;

DROP TABLE IF EXISTS calgary_raw;
CREATE EXTERNAL TABLE calgary_raw (line STRING)
STORED AS TEXTFILE
LOCATION '/input/job1';

DROP TABLE IF EXISTS calgary_by_date_status;
CREATE TABLE calgary_by_date_status (
  dt STRING,
  status_code STRING,
  cnt BIGINT
);

INSERT OVERWRITE TABLE calgary_by_date_status
SELECT dt, status_code, COUNT(*) AS cnt
FROM (
  SELECT
    regexp_extract(line, '\\[([0-9]{2}/[A-Za-z]{3}/[0-9]{4}):', 1) AS dt,
    regexp_extract(line, 'HTTP/[0-9].[0-9]. ([0-9]{3}) ', 1) AS status_code
  FROM calgary_raw
  WHERE line RLIKE '^[A-Za-z0-9._-]+ +[^ ]+ +[^ ]+ +\\[[0-9]{2}/[A-Za-z]{3}/[0-9]{4}:[0-9]{2}:[0-9]{2}:[0-9]{2} [+-][0-9]{4}\\]..[A-Z]+ [^ ]+ HTTP/[0-9].[0-9]. [0-9]{3} '
) parsed
GROUP BY dt, status_code;

SELECT status_code, SUM(cnt) AS cnt
FROM calgary_by_date_status
GROUP BY status_code
ORDER BY status_code;
