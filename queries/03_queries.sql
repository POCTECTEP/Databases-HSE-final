-- =====================================================================
-- 03_queries.sql — аналитические запросы
-- =====================================================================

-- ---------------------------------------------------------------------
-- Q1 (CTE). Проверка отцовства/материнства по генотипам (законы Менделя).
-- Если у родителя 0 альтернативных аллелей, а у ребёнка 2 (или наоборот) — это конфликт:
-- при настоящем родстве так не бывает (кроме редких ошибок генотипирования).
-- 4 CTE: params -> bio_pairs -> pair_stats (агрегация COUNT) -> child_verdict
-- ---------------------------------------------------------------------
WITH params AS (
    SELECT 3 AS min_conflicts   -- ошибки генотипирования дают 0-2 конфликта, порог подобран в 09_validate_detection.sql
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
           MAX(conflicts) FILTER (WHERE parent_sex_id = 1)         AS father_conflicts,
           MAX(conflicts) FILTER (WHERE parent_sex_id = 2)         AS mother_conflicts,
           MAX(markers_compared)                                   AS markers_compared
    FROM pair_stats
    GROUP BY child_id
)
SELECT cv.child_id,
       ch.last_name || ' ' || ch.first_name || ' (' || ch.birth_date || ')' AS child,
       cv.father_conflicts, cv.mother_conflicts, cv.markers_compared,
       CASE
           WHEN cv.father_conflicts >= p.min_conflicts AND cv.mother_conflicts >= p.min_conflicts
               THEN 'не связан ни с одним из записанных родителей'
           WHEN cv.father_conflicts >= p.min_conflicts THEN 'подозрение: записанный отец не является биологическим'
           ELSE 'подозрение: записанная мать не является биологической'
       END AS verdict
FROM child_verdict cv
CROSS JOIN params p
JOIN person ch ON ch.id = cv.child_id
WHERE cv.father_conflicts >= p.min_conflicts OR cv.mother_conflicts >= p.min_conflicts
ORDER BY COALESCE(cv.father_conflicts, 0) + COALESCE(cv.mother_conflicts, 0) DESC, cv.child_id
LIMIT 15;

-- ---------------------------------------------------------------------
-- Q2 (рекурсивный CTE + агрегация). Топ-5 родов по числу потомков основателя.
-- founders — люди без родителей в базе, мужчины, рождённые до 1860;
-- tree — рекурсивный обход «родитель -> ребёнок» с номером поколения.
-- ---------------------------------------------------------------------
WITH RECURSIVE founders AS (
    SELECT p.id, p.last_name, p.first_name, p.birth_date
    FROM person p
    WHERE p.sex_id = 1
      AND p.birth_date < DATE '1860-01-01'
      AND NOT EXISTS (SELECT 1 FROM parent_child pc WHERE pc.child_id = p.id)
),
tree AS (
    SELECT f.id AS founder_id, pc.child_id AS person_id, 1 AS generation
    FROM founders f
    JOIN parent_child pc ON pc.parent_id = f.id
    UNION
    SELECT t.founder_id, pc.child_id, t.generation + 1
    FROM tree t
    JOIN parent_child pc ON pc.parent_id = t.person_id
),
clan AS (
    SELECT t.founder_id,
           COUNT(DISTINCT t.person_id)                                     AS descendants,
           MAX(t.generation)                                               AS generations,
           COUNT(DISTINCT t.person_id) FILTER (WHERE p.death_date IS NULL) AS alive,
           COUNT(DISTINCT t.person_id) FILTER (WHERE EXISTS (
               SELECT 1 FROM person_marker pm WHERE pm.person_id = t.person_id)) AS genotyped
    FROM tree t
    JOIN person p ON p.id = t.person_id
    GROUP BY t.founder_id
)
SELECT f.last_name || ' ' || f.first_name AS founder,
       EXTRACT(YEAR FROM f.birth_date)::INT AS born,
       c.descendants, c.generations, c.alive, c.genotyped,
       ROUND(100.0 * c.alive / c.descendants, 1) AS alive_pct
FROM clan c
JOIN founders f ON f.id = c.founder_id
ORDER BY c.descendants DESC
LIMIT 5;

-- ---------------------------------------------------------------------
-- Q3 (JOIN). Карточка человека: пол, цвета, место рождения, супруг(а), число детей.
-- INNER JOIN: person—sex; LEFT JOIN: color (дважды), event—city, family—супруг, дети.
-- Люди, рождённые в 1950-1959, живые.
-- ---------------------------------------------------------------------
SELECT p.id,
       p.last_name || ' ' || p.first_name || COALESCE(' ' || p.middle_name, '') AS full_name,
       s.name                         AS sex,
       ec.name                        AS eye_color,
       hc.name                        AS hair_color,
       bc.name                        AS birth_city,
       sp.last_name || ' ' || sp.first_name AS spouse,
       f.status                       AS marriage_status,
       COALESCE(kids.cnt, 0)          AS children
FROM person p
INNER JOIN sex s            ON s.id = p.sex_id
LEFT JOIN  color ec         ON ec.id = p.eye_color_id
LEFT JOIN  color hc         ON hc.id = p.hair_color_id
LEFT JOIN  event be         ON be.person_id = p.id AND be.event_type = 'birth'
LEFT JOIN  city bc          ON bc.id = be.city_id
LEFT JOIN  family f         ON (f.husband_id = p.id OR f.wife_id = p.id)
LEFT JOIN  person sp        ON sp.id = CASE WHEN f.husband_id = p.id THEN f.wife_id ELSE f.husband_id END
LEFT JOIN  (SELECT parent_id, COUNT(*) AS cnt FROM parent_child GROUP BY parent_id) kids
                            ON kids.parent_id = p.id
WHERE p.birth_date >= DATE '1950-01-01' AND p.birth_date < DATE '1960-01-01'
  AND p.death_date IS NULL
ORDER BY p.birth_date, p.id
LIMIT 20;

-- Q3b. Браки: возраст супругов на момент свадьбы, число общих детей (INNER + LEFT JOIN)
SELECT f.id,
       h.last_name || ' ' || h.first_name AS husband,
       w.last_name || ' ' || w.first_name AS wife,
       f.marriage_date, f.status,
       ROUND((f.marriage_date - h.birth_date) / 365.25, 1) AS husband_age,
       ROUND((f.marriage_date - w.birth_date) / 365.25, 1) AS wife_age,
       COUNT(c.child_id)                                   AS joint_children
FROM family f
INNER JOIN person h ON h.id = f.husband_id
INNER JOIN person w ON w.id = f.wife_id
LEFT JOIN (SELECT pf.child_id, pf.parent_id AS father_id, pm.parent_id AS mother_id
           FROM parent_child pf
           JOIN parent_child pm ON pm.child_id = pf.child_id) c
       ON c.father_id = f.husband_id AND c.mother_id = f.wife_id
GROUP BY f.id, h.last_name, h.first_name, w.last_name, w.first_name,
         f.marriage_date, f.status, h.birth_date, w.birth_date
HAVING COUNT(c.child_id) >= 6
ORDER BY joint_children DESC, f.marriage_date
LIMIT 10;

-- ---------------------------------------------------------------------
-- Q4a (окна). Интервалы между рождениями детей одной матери:
--   ROW_NUMBER, LAG, COUNT() OVER, RANK — PARTITION BY мать, ORDER BY дата рождения
-- ---------------------------------------------------------------------
WITH mother_children AS (
    SELECT pc.parent_id AS mother_id, c.id AS child_id, c.first_name, c.birth_date,
           ROW_NUMBER() OVER (PARTITION BY pc.parent_id ORDER BY c.birth_date) AS birth_order,
           LAG(c.birth_date) OVER (PARTITION BY pc.parent_id ORDER BY c.birth_date) AS prev_birth,
           COUNT(*) OVER (PARTITION BY pc.parent_id) AS children_total
    FROM parent_child pc
    JOIN person m ON m.id = pc.parent_id AND m.sex_id = 2
    JOIN person c ON c.id = pc.child_id
    JOIN relation_type rt ON rt.id = pc.relation_type AND rt.name = 'biological'
)
SELECT mother_id, child_id, first_name, birth_date, birth_order, children_total,
       ROUND((birth_date - prev_birth) / 365.25, 2) AS years_since_previous,
       RANK() OVER (PARTITION BY mother_id ORDER BY (birth_date - prev_birth) DESC NULLS LAST) AS gap_rank
FROM mother_children
WHERE children_total >= 8
ORDER BY mother_id, birth_order
LIMIT 24;

-- ---------------------------------------------------------------------
-- Q4b (окна). Рождаемость по десятилетиям: LAG (прирост), SUM() OVER (нарастающий итог),
--             AVG() OVER (скользящее среднее по 3 десятилетиям)
-- ---------------------------------------------------------------------
WITH births AS (
    SELECT (EXTRACT(YEAR FROM birth_date)::INT / 10) * 10 AS decade, COUNT(*) AS born
    FROM person
    GROUP BY 1
)
SELECT decade, born,
       LAG(born) OVER (ORDER BY decade)                                           AS prev_decade,
       ROUND(100.0 * (born - LAG(born) OVER (ORDER BY decade))
             / NULLIF(LAG(born) OVER (ORDER BY decade), 0), 1)                    AS growth_pct,
       SUM(born) OVER (ORDER BY decade)                                           AS running_total,
       ROUND(AVG(born) OVER (ORDER BY decade ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 1) AS moving_avg_3
FROM births
ORDER BY decade;

-- ---------------------------------------------------------------------
-- Q4c (окна). Цвет глаз в зависимости от генотипа HERC2 (rs12913832):
--   доля цвета внутри генотипа (SUM() OVER PARTITION BY) и ранг цвета (RANK() OVER PARTITION BY)
-- ---------------------------------------------------------------------
WITH eye_by_genotype AS (
    SELECT pm.genotype_code, c.name AS eye_color, COUNT(*) AS persons
    FROM person p
    JOIN person_marker pm ON pm.person_id = p.id
    JOIN marker m         ON m.id = pm.marker_id AND m.rs_number = 'rs12913832'
    JOIN color c          ON c.id = p.eye_color_id
    GROUP BY pm.genotype_code, c.name
)
SELECT genotype_code,
       CASE genotype_code WHEN 0 THEN 'A/A' WHEN 1 THEN 'A/G' ELSE 'G/G' END AS genotype,
       eye_color, persons,
       ROUND(100.0 * persons / SUM(persons) OVER (PARTITION BY genotype_code), 1) AS share_pct,
       RANK() OVER (PARTITION BY genotype_code ORDER BY persons DESC)              AS rank_in_genotype
FROM eye_by_genotype
ORDER BY genotype_code, rank_in_genotype;
