-- =====================================================================
-- 09_validate_detection.sql — проверка Q1 на «эталоне» синтетических данных.
-- Запускать из КОРНЯ репозитория:  psql -d <db> -f sql/09_validate_detection.sql
-- (генератор записал заложенные аномалии в docs/synthetic_ground_truth.csv)
-- =====================================================================
CREATE TEMP TABLE truth (
    kind               TEXT,
    child_id           INT,
    recorded_father_id INT,
    recorded_mother_id INT,
    true_father_id     INT
);
\copy truth FROM 'docs/synthetic_ground_truth.csv' WITH (FORMAT csv, HEADER true)

\echo '--- чувствительность и ложные срабатывания при разных порогах (min_conflicts)'
WITH thresholds AS (SELECT generate_series(3, 8) AS thr),
hidden_truth AS (                      -- аномалии, которые вообще можно проверить (оба генотипированы)
    SELECT DISTINCT t.child_id
    FROM truth t
    WHERE t.kind IN ('non_paternity', 'hidden_adoption')
      AND EXISTS (SELECT 1 FROM v_pair_conflicts v
                  WHERE v.child_id = t.child_id
                    AND (t.kind = 'hidden_adoption' OR v.parent_sex_id = 1))
),
res AS (
    SELECT th.thr,
           (SELECT COUNT(*) FROM hidden_truth) AS testable_anomalies,
           (SELECT COUNT(DISTINCT v.child_id) FROM v_pair_conflicts v
             WHERE v.conflicts >= th.thr
               AND v.child_id IN (SELECT child_id FROM hidden_truth)) AS found,
           (SELECT COUNT(DISTINCT v.child_id) FROM v_pair_conflicts v
             WHERE v.conflicts >= th.thr
               AND v.child_id NOT IN (SELECT child_id FROM truth
                                      WHERE kind IN ('non_paternity','hidden_adoption'))) AS false_positives
    FROM thresholds th
)
SELECT thr AS min_conflicts, testable_anomalies, found, false_positives,
       ROUND(100.0 * found / testable_anomalies, 1) AS recall_pct
FROM res ORDER BY thr;

\echo '--- обнаруженные записи об открытом усыновлении (relation_type = adoptive) не считаются аномалией'
SELECT COUNT(*) AS recorded_adoptions FROM truth WHERE kind = 'adoption';
