-- =====================================================================
-- 04_explain.sql — анализ плана выполнения Q1 (проверка родства по генотипам)
-- Самый тяжёлый запрос проекта: соединяет пары «родитель-ребёнок» с генотипами дважды.
-- Запускать ДО и ПОСЛЕ 05_indexes.sql / 06_optimize_q1.sql и сравнивать планы.
-- Для наглядной разницы используйте увеличенную БД:
--     psql -d gene_big -v factor=20 -f tools/scale_up.sql
-- =====================================================================
EXPLAIN (ANALYZE, BUFFERS)
WITH params AS (
    SELECT 3 AS min_conflicts
),
bio_pairs AS (
    SELECT pc.parent_id, pc.child_id, par.sex_id AS parent_sex_id
    FROM parent_child pc
    JOIN relation_type rt ON rt.id = pc.relation_type AND rt.name = 'biological'
    JOIN person par       ON par.id = pc.parent_id
),
pair_stats AS (
    SELECT bp.child_id, bp.parent_id, bp.parent_sex_id,
           COUNT(*) AS markers_compared,
           COUNT(*) FILTER (WHERE (pp.genotype_code = 0 AND cp.genotype_code = 2)
                               OR (pp.genotype_code = 2 AND cp.genotype_code = 0)) AS conflicts
    FROM bio_pairs bp
    JOIN person_marker pp ON pp.person_id = bp.parent_id
    JOIN person_marker cp ON cp.person_id = bp.child_id AND cp.marker_id = pp.marker_id
    GROUP BY bp.child_id, bp.parent_id, bp.parent_sex_id
),
child_verdict AS (
    SELECT child_id,
           MAX(conflicts) FILTER (WHERE parent_sex_id = 1) AS father_conflicts,
           MAX(conflicts) FILTER (WHERE parent_sex_id = 2) AS mother_conflicts,
           MAX(markers_compared)                           AS markers_compared
    FROM pair_stats
    GROUP BY child_id
)
SELECT cv.child_id, cv.father_conflicts, cv.mother_conflicts
FROM child_verdict cv
CROSS JOIN params p
WHERE cv.father_conflicts >= p.min_conflicts OR cv.mother_conflicts >= p.min_conflicts
ORDER BY COALESCE(cv.father_conflicts, 0) + COALESCE(cv.mother_conflicts, 0) DESC, cv.child_id
LIMIT 15;
