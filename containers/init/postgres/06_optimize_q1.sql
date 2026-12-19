WITH params AS (
    SELECT 3 AS min_conflicts
),
bio_pairs AS (
    SELECT pc.parent_id, pc.child_id, par.sex_id AS parent_sex_id
    FROM parent_child pc
    JOIN relation_type rt ON rt.id = pc.relation_type AND rt.name = 'biological'
    JOIN person par       ON par.id = pc.parent_id
),
flagged_pairs AS (
    SELECT bp.child_id, bp.parent_sex_id, COUNT(*) AS conflicts
    FROM bio_pairs bp
    JOIN person_marker pp ON pp.person_id = bp.parent_id AND pp.genotype_code IN (0, 2)
    JOIN person_marker cp ON cp.person_id = bp.child_id
                         AND cp.marker_id = pp.marker_id
                         AND cp.genotype_code = 2 - pp.genotype_code
    GROUP BY bp.child_id, bp.parent_id, bp.parent_sex_id
    HAVING COUNT(*) >= (SELECT min_conflicts FROM params)
),
child_verdict AS (
    SELECT child_id,
           MAX(conflicts) FILTER (WHERE parent_sex_id = 1) AS father_conflicts,
           MAX(conflicts) FILTER (WHERE parent_sex_id = 2) AS mother_conflicts
    FROM flagged_pairs
    GROUP BY child_id
)
SELECT cv.child_id,
       ch.last_name || ' ' || ch.first_name || ' (' || ch.birth_date || ')' AS child,
       cv.father_conflicts, cv.mother_conflicts,
       CASE
           WHEN cv.father_conflicts IS NOT NULL AND cv.mother_conflicts IS NOT NULL
               THEN 'не связан ни с одним из записанных родителей'
           WHEN cv.father_conflicts IS NOT NULL THEN 'подозрение: записанный отец не является биологическим'
           ELSE 'подозрение: записанная мать не является биологической'
       END AS verdict
FROM child_verdict cv
JOIN person ch ON ch.id = cv.child_id
ORDER BY COALESCE(cv.father_conflicts, 0) + COALESCE(cv.mother_conflicts, 0) DESC, cv.child_id
LIMIT 15;

DROP MATERIALIZED VIEW IF EXISTS mv_pair_conflicts;
CREATE MATERIALIZED VIEW mv_pair_conflicts AS
SELECT parent_id, child_id, parent_sex_id, markers_compared, conflicts
FROM v_pair_conflicts;
CREATE INDEX idx_mv_pair_conflicts_child ON mv_pair_conflicts (child_id);
ANALYZE mv_pair_conflicts;

WITH params AS (SELECT 3 AS min_conflicts),
child_verdict AS (
    SELECT child_id,
           MAX(conflicts) FILTER (WHERE parent_sex_id = 1) AS father_conflicts,
           MAX(conflicts) FILTER (WHERE parent_sex_id = 2) AS mother_conflicts
    FROM mv_pair_conflicts
    GROUP BY child_id
)
SELECT cv.child_id,
       ch.last_name || ' ' || ch.first_name || ' (' || ch.birth_date || ')' AS child,
       cv.father_conflicts, cv.mother_conflicts
FROM child_verdict cv
CROSS JOIN params p
JOIN person ch ON ch.id = cv.child_id
WHERE cv.father_conflicts >= p.min_conflicts OR cv.mother_conflicts >= p.min_conflicts
ORDER BY COALESCE(cv.father_conflicts, 0) + COALESCE(cv.mother_conflicts, 0) DESC, cv.child_id
LIMIT 15;
