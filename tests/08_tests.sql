-- =====================================================================
-- 08_tests.sql — автотесты ограничений и триггеров (PASS / FAIL)
-- Запуск:  psql -d <db> -v ON_ERROR_STOP=1 -f sql/08_tests.sql
-- Каждая проверка выполняется во вложенной транзакции и откатывается: данные не меняются.
-- При любом FAIL скрипт завершается с ошибкой (удобно для CI).
-- =====================================================================
\set QUIET on
BEGIN;

CREATE TEMP TABLE test_results (n SERIAL, kind TEXT, label TEXT, expected TEXT, got TEXT, ok BOOLEAN);

-- Плохие данные ДОЛЖНЫ быть отклонены с нужным SQLSTATE
CREATE FUNCTION pg_temp.expect_error(p_label TEXT, p_stmt TEXT, p_sqlstate TEXT) RETURNS VOID
LANGUAGE plpgsql AS $$
DECLARE got TEXT;
BEGIN
    BEGIN
        EXECUTE p_stmt;
        RAISE EXCEPTION USING ERRCODE = 'XX999', MESSAGE = 'no error';   -- откат последствий оператора
    EXCEPTION WHEN OTHERS THEN
        got := SQLSTATE;
    END;
    INSERT INTO test_results (kind, label, expected, got, ok)
    VALUES ('reject', p_label, p_sqlstate, CASE got WHEN 'XX999' THEN 'принято' ELSE got END, got = p_sqlstate);
END $$;

-- Корректные данные ДОЛЖНЫ приниматься
CREATE FUNCTION pg_temp.expect_ok(p_label TEXT, p_stmt TEXT) RETURNS VOID
LANGUAGE plpgsql AS $$
DECLARE got TEXT; msg TEXT;
BEGIN
    BEGIN
        EXECUTE p_stmt;
        RAISE EXCEPTION USING ERRCODE = 'XX999', MESSAGE = 'ok';
    EXCEPTION WHEN OTHERS THEN
        got := SQLSTATE; msg := SQLERRM;
    END;
    INSERT INTO test_results (kind, label, expected, got, ok)
    VALUES ('accept', p_label, 'принято', CASE got WHEN 'XX999' THEN 'принято' ELSE got || ': ' || msg END, got = 'XX999');
END $$;

-- Подбираем подходящих людей из данных
SELECT
  (SELECT id FROM person WHERE sex_id = 1 AND death_date IS NULL AND birth_date BETWEEN '1980-01-01' AND '1990-12-31' ORDER BY id LIMIT 1) AS m_alive,
  (SELECT id FROM person WHERE sex_id = 1 AND death_date IS NULL AND birth_date BETWEEN '1980-01-01' AND '1990-12-31' ORDER BY id OFFSET 1 LIMIT 1) AS m_alive2,
  (SELECT id FROM person WHERE sex_id = 2 AND death_date IS NULL AND birth_date BETWEEN '1980-01-01' AND '1990-12-31' ORDER BY id LIMIT 1) AS f_alive,
  (SELECT id FROM person WHERE sex_id = 2 AND death_date IS NULL AND birth_date BETWEEN '2005-01-01' AND '2008-12-31' ORDER BY id LIMIT 1) AS f_young,
  (SELECT id FROM person WHERE sex_id = 2 AND death_date < DATE '1990-01-01' AND birth_date > DATE '1900-01-01' ORDER BY id LIMIT 1) AS f_dead,
  (SELECT death_date FROM person WHERE sex_id = 2 AND death_date < DATE '1990-01-01' AND birth_date > DATE '1900-01-01' ORDER BY id LIMIT 1) AS f_dead_on,
  (SELECT id FROM person WHERE sex_id = 1 AND birth_date BETWEEN '2005-01-01' AND '2008-12-31' ORDER BY id LIMIT 1) AS m_young,
  (SELECT pc.child_id FROM parent_child pc JOIN person p ON p.id = pc.parent_id JOIN relation_type rt ON rt.id = pc.relation_type
    JOIN person ch ON ch.id = pc.child_id
    WHERE rt.name = 'biological' AND p.sex_id = 2 AND ch.birth_date >= DATE '1960-01-01' ORDER BY pc.child_id LIMIT 1) AS kid_with_mother,
  (SELECT id FROM person WHERE sex_id = 2 AND birth_date < DATE '1930-01-01' AND id NOT IN (
        SELECT parent_id FROM parent_child) ORDER BY id LIMIT 1) AS other_mother,
  (SELECT person_id FROM person_marker ORDER BY person_id, marker_id LIMIT 1) AS geno_person,
  (SELECT marker_id FROM person_marker ORDER BY person_id, marker_id LIMIT 1) AS geno_marker,
  (SELECT id FROM person p WHERE NOT EXISTS (SELECT 1 FROM person_marker pm WHERE pm.person_id = p.id) ORDER BY id LIMIT 1) AS no_geno_person,
  (SELECT id FROM color WHERE category_id = (SELECT id FROM color_category WHERE name = 'Цвет глаз') ORDER BY id LIMIT 1) AS eye_c,
  (SELECT id FROM color WHERE category_id = (SELECT id FROM color_category WHERE name = 'Цвет волос') ORDER BY id LIMIT 1) AS hair_c
\gset
\o /dev/null

-- ===================== 1. Ограничения таблиц (CHECK / UNIQUE / NOT NULL / FK) =====================
SELECT pg_temp.expect_error('person: смерть раньше рождения',
  $$INSERT INTO person (sex_id, last_name, first_name, birth_date, death_date) VALUES (1,'Т','Т','1950-01-01','1940-01-01')$$, '23514');
SELECT pg_temp.expect_error('person: рождение раньше 1700 г.',
  $$INSERT INTO person (sex_id, last_name, first_name, birth_date) VALUES (1,'Т','Т','1650-01-01')$$, '23514');
SELECT pg_temp.expect_error('person: пустая фамилия',
  $$INSERT INTO person (sex_id, last_name, first_name, birth_date) VALUES (1,'  ','Т','1950-01-01')$$, '23514');
SELECT pg_temp.expect_error('person: NOT NULL birth_date',
  $$INSERT INTO person (sex_id, last_name, first_name) VALUES (1,'Т','Т')$$, '23502');
SELECT pg_temp.expect_error('person: несуществующий пол (FK)',
  $$INSERT INTO person (sex_id, last_name, first_name, birth_date) VALUES (9,'Т','Т','1950-01-01')$$, '23503');
SELECT pg_temp.expect_error('sex: id вне {1,2,3}', $$INSERT INTO sex (id, name) VALUES (9, 'Другой')$$, '23514');
SELECT pg_temp.expect_error('color: некорректный hex_code',
  $$INSERT INTO color (name, category_id, hex_code) VALUES ('Тест', 1, 'красный')$$, '23514');
SELECT pg_temp.expect_error('color: дубль имени в категории', $$INSERT INTO color (name, category_id, hex_code) SELECT name, category_id, '#000000' FROM color LIMIT 1$$, '23505');
SELECT pg_temp.expect_error('gene: хромосома 99', $$INSERT INTO gene (name, chromosome) VALUES ('X-TEST', 99)$$, '23514');
SELECT pg_temp.expect_error('marker: аллели совпадают',
  $$INSERT INTO marker (gene_id, rs_number, allele_1, allele_2) VALUES (1, 'rs1', 'A', 'A')$$, '23514');
SELECT pg_temp.expect_error('marker: некорректный rs_number',
  $$INSERT INTO marker (gene_id, rs_number, allele_1, allele_2) VALUES (1, 'abc', 'A', 'G')$$, '23514');
SELECT pg_temp.expect_error('marker: аллель вне ACGT',
  $$INSERT INTO marker (gene_id, rs_number, allele_1, allele_2) VALUES (1, 'rs777', 'A', 'N')$$, '23514');
SELECT pg_temp.expect_error('person_marker: код генотипа 3',
  format($$INSERT INTO person_marker VALUES (%s, %s, 3)$$, :no_geno_person, :geno_marker), '23514');
SELECT pg_temp.expect_error('person_marker: дубль (person, marker) — PK',
  format($$INSERT INTO person_marker VALUES (%s, %s, 1)$$, :geno_person, :geno_marker), '23505');
SELECT pg_temp.expect_error('person_marker: несуществующий человек (FK)',
  $$INSERT INTO person_marker VALUES (-1, 1, 1)$$, '23503');
SELECT pg_temp.expect_error('parent_child: человек сам себе родитель',
  format($$INSERT INTO parent_child VALUES (%s, %s, 1)$$, :m_alive, :m_alive), '23514');
SELECT pg_temp.expect_error('family: муж и жена — один человек',
  format($$INSERT INTO family (husband_id, wife_id, marriage_date) VALUES (%s, %s, '2015-01-01')$$, :m_alive, :m_alive), '23514');
SELECT pg_temp.expect_error('family: status=divorced без даты развода',
  format($$INSERT INTO family (husband_id, wife_id, marriage_date, status) VALUES (%s, %s, '2015-01-01', 'divorced')$$, :m_alive, :f_alive), '23514');
SELECT pg_temp.expect_error('family: дата развода раньше брака',
  format($$INSERT INTO family (husband_id, wife_id, marriage_date, divorce_date, status) VALUES (%s, %s, '2015-01-01', '2014-01-01', 'divorced')$$, :m_alive, :f_alive), '23514');
SELECT pg_temp.expect_error('family: неизвестный статус',
  format($$INSERT INTO family (husband_id, wife_id, marriage_date, status) VALUES (%s, %s, '2015-01-01', 'single')$$, :m_alive, :f_alive), '23514');
SELECT pg_temp.expect_error('family: дубль брака — UNIQUE',
  $$INSERT INTO family (husband_id, wife_id, marriage_date) SELECT husband_id, wife_id, marriage_date FROM family LIMIT 1$$, '23505');
SELECT pg_temp.expect_error('event: неизвестный тип события',
  format($$INSERT INTO event (person_id, event_type, event_date) VALUES (%s, 'wedding', '2015-01-01')$$, :m_alive), '23514');

-- ===================== 2. Триггеры =====================
SELECT pg_temp.expect_error('person_check: цвет волос в поле «цвет глаз»',
  format($$INSERT INTO person (sex_id, eye_color_id, last_name, first_name, birth_date) VALUES (1, %s, 'Т','Т','1950-01-01')$$, :hair_c), '23514');
SELECT pg_temp.expect_error('person_check: цвет глаз в поле «цвет волос»',
  format($$INSERT INTO person (sex_id, hair_color_id, last_name, first_name, birth_date) VALUES (1, %s, 'Т','Т','1950-01-01')$$, :eye_c), '23514');
SELECT pg_temp.expect_error('parent_child_check: родитель младше ребёнка',
  format($$INSERT INTO parent_child VALUES (%s, %s, 2)$$, :m_young, :m_alive), '23514');
SELECT pg_temp.expect_error('parent_child_check: вторая биологическая мать (возраст в порядке)',
  format($$INSERT INTO parent_child VALUES (%s, %s, 1)$$, :other_mother, :kid_with_mother), '23514');
SELECT pg_temp.expect_error('family_check: жена мужского пола',
  format($$INSERT INTO family (husband_id, wife_id, marriage_date) VALUES (%s, %s, '2015-01-01')$$, :m_alive, :m_alive2), '23514');
SELECT pg_temp.expect_error('family_check: супруге меньше 14 лет',
  format($$INSERT INTO family (husband_id, wife_id, marriage_date) VALUES (%s, %s, '2010-01-01')$$, :m_alive, :f_young), '23514');
SELECT pg_temp.expect_error('family_check: супруга умерла до брака',
  format($$INSERT INTO family (husband_id, wife_id, marriage_date) VALUES (%s, %s, %L)$$, :m_alive, :f_dead, (:'f_dead_on'::date + 400)), '23514');
SELECT pg_temp.expect_error('event_check: событие до рождения',
  format($$INSERT INTO event (person_id, event_type, event_date) SELECT id, 'residence', birth_date - 1 FROM person WHERE id = %s$$, :m_alive), '23514');
SELECT pg_temp.expect_error('event_check: событие после смерти',
  format($$INSERT INTO event (person_id, event_type, event_date) SELECT id, 'residence', death_date + 1 FROM person WHERE id = %s$$, :f_dead), '23514');
SELECT pg_temp.expect_error('event_check: birth с чужой датой',
  format($$INSERT INTO event (person_id, event_type, event_date) SELECT id, 'birth', birth_date + 1 FROM person WHERE id = %s$$, :m_alive), '23514');
SELECT pg_temp.expect_error('event_check: death у живого человека',
  format($$INSERT INTO event (person_id, event_type, event_date) VALUES (%s, 'death', '2020-01-01')$$, :m_alive), '23514');

-- ===================== 3. Корректные данные принимаются =====================
SELECT pg_temp.expect_ok('person: корректная запись с цветами',
  format($$INSERT INTO person (sex_id, eye_color_id, hair_color_id, last_name, first_name, birth_date) VALUES (2, %s, %s, 'Тестова','Анна','1990-05-05')$$, :eye_c, :hair_c));
SELECT pg_temp.expect_ok('family: корректный брак',
  format($$INSERT INTO family (husband_id, wife_id, marriage_date) VALUES (%s, %s, '2015-06-01')$$, :m_alive, :f_alive));
SELECT pg_temp.expect_ok('family: корректный развод',
  format($$INSERT INTO family (husband_id, wife_id, marriage_date, divorce_date, status) VALUES (%s, %s, '2012-06-01', '2014-06-01', 'divorced')$$, :m_alive, :f_alive));
SELECT pg_temp.expect_ok('event: корректное событие',
  format($$INSERT INTO event (person_id, event_type, event_date) VALUES (%s, 'residence', '2015-01-01')$$, :m_alive));
SELECT pg_temp.expect_ok('person_marker: корректный генотип',
  format($$INSERT INTO person_marker VALUES (%s, %s, 2)$$, :no_geno_person, :geno_marker));
SELECT pg_temp.expect_ok('parent_child: приёмный родитель (adoptive)',
  format($$INSERT INTO parent_child SELECT %s, %s, id FROM relation_type WHERE name = 'adoptive'$$, :other_mother, :kid_with_mother));
SELECT pg_temp.expect_ok('fn_ancestors/fn_descendants работают',
  format($$SELECT (SELECT count(*) FROM fn_ancestors(%s)), (SELECT count(*) FROM fn_descendants(%s))$$, :m_alive, :other_mother));

-- ===================== Итог =====================
\o
SELECT n, CASE WHEN ok THEN 'PASS' ELSE 'FAIL' END AS result, kind, label,
       CASE WHEN ok THEN '' ELSE 'ожидали ' || expected || ', получили ' || got END AS details
FROM test_results ORDER BY n;

SELECT COUNT(*) AS total, COUNT(*) FILTER (WHERE ok) AS passed, COUNT(*) FILTER (WHERE NOT ok) AS failed
FROM test_results;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM test_results WHERE NOT ok) THEN
        RAISE EXCEPTION 'Есть непройденные тесты — см. FAIL выше';
    END IF;
END $$;

ROLLBACK;
