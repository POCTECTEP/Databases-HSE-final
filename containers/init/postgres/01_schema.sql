DROP SCHEMA IF EXISTS dw CASCADE;
DROP MATERIALIZED VIEW IF EXISTS mv_pair_conflicts, mv_marker_stats;
DROP VIEW IF EXISTS v_pair_conflicts, v_person, v_parents;
DROP TABLE IF EXISTS person_marker, family, parent_child, event, person, marker, gene,
                     color, color_category, relation_type, city, sex CASCADE;
DROP FUNCTION IF EXISTS fn_ancestors(INT), fn_descendants(INT);
DROP FUNCTION IF EXISTS trg_person_check(), trg_parent_child_check(),
                        trg_family_check(), trg_event_check();

CREATE TABLE sex (
    id   SMALLINT PRIMARY KEY CHECK (id IN (1, 2, 3)),
    name VARCHAR(20) NOT NULL UNIQUE
);

CREATE TABLE color_category (
    id   SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name VARCHAR(50) NOT NULL UNIQUE
);

CREATE TABLE color (
    id          SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        VARCHAR(50) NOT NULL,
    category_id SMALLINT    NOT NULL REFERENCES color_category(id),
    hex_code    CHAR(7)     NOT NULL CHECK (hex_code ~ '^#[0-9A-Fa-f]{6}$'),
    CONSTRAINT uq_color_name UNIQUE (category_id, name)
);

CREATE TABLE city (
    id        INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name      VARCHAR(100) NOT NULL,
    country   VARCHAR(80)  NOT NULL,
    region    VARCHAR(100) NOT NULL,
    latitude  NUMERIC(8,5) CHECK (latitude  BETWEEN -90  AND 90),
    longitude NUMERIC(8,5) CHECK (longitude BETWEEN -180 AND 180),
    CONSTRAINT uq_city UNIQUE (name, region, country)
);

CREATE TABLE relation_type (
    id   SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name VARCHAR(30) NOT NULL UNIQUE
);

CREATE TABLE gene (
    id         SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name       VARCHAR(50) NOT NULL UNIQUE,
    chromosome SMALLINT    NOT NULL CHECK (chromosome BETWEEN 1 AND 24)
);

CREATE TABLE marker (
    id          INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    gene_id     SMALLINT    NOT NULL REFERENCES gene(id),
    rs_number   VARCHAR(20) NOT NULL UNIQUE CHECK (rs_number ~ '^rs[0-9]+$'),
    allele_1    CHAR(1)     NOT NULL CHECK (allele_1 IN ('A','C','G','T')),
    allele_2    CHAR(1)     NOT NULL CHECK (allele_2 IN ('A','C','G','T')),
    description TEXT,
    CONSTRAINT chk_marker_alleles_differ CHECK (allele_1 <> allele_2)
);

CREATE TABLE person (
    id            INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sex_id        SMALLINT     NOT NULL REFERENCES sex(id),
    eye_color_id  SMALLINT     REFERENCES color(id),
    hair_color_id SMALLINT     REFERENCES color(id),
    last_name     VARCHAR(100) NOT NULL,
    first_name    VARCHAR(100) NOT NULL,
    middle_name   VARCHAR(100),
    birth_date    DATE         NOT NULL,
    death_date    DATE,
    is_verified   BOOLEAN      NOT NULL DEFAULT FALSE,
    CONSTRAINT chk_person_birth CHECK (birth_date >= DATE '1700-01-01'),
    CONSTRAINT chk_person_death CHECK (death_date IS NULL OR death_date >= birth_date),
    CONSTRAINT chk_person_names CHECK (btrim(last_name) <> '' AND btrim(first_name) <> '')
);

CREATE TABLE parent_child (
    parent_id     INT      NOT NULL REFERENCES person(id) ON DELETE CASCADE,
    child_id      INT      NOT NULL REFERENCES person(id) ON DELETE CASCADE,
    relation_type SMALLINT NOT NULL REFERENCES relation_type(id),
    PRIMARY KEY (parent_id, child_id),
    CONSTRAINT chk_parent_child_not_self CHECK (parent_id <> child_id)
);

CREATE TABLE family (
    id            INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    husband_id    INT  NOT NULL REFERENCES person(id) ON DELETE CASCADE,
    wife_id       INT  NOT NULL REFERENCES person(id) ON DELETE CASCADE,
    marriage_date DATE NOT NULL,
    divorce_date  DATE,
    status        VARCHAR(10) NOT NULL DEFAULT 'married'
                  CHECK (status IN ('married','divorced','widowed')),
    CONSTRAINT chk_family_spouses_differ CHECK (husband_id <> wife_id),
    CONSTRAINT chk_family_divorce_after  CHECK (divorce_date IS NULL OR divorce_date >= marriage_date),
    CONSTRAINT chk_family_status_divorce CHECK ((status = 'divorced') = (divorce_date IS NOT NULL)),
    CONSTRAINT uq_family UNIQUE (husband_id, wife_id, marriage_date)
);

CREATE TABLE event (
    id          INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    person_id   INT         NOT NULL REFERENCES person(id) ON DELETE CASCADE,
    event_type  VARCHAR(20) NOT NULL
                CHECK (event_type IN ('birth','death','baptism','education','occupation',
                                      'military','residence','immigration','census','award')),
    event_date  DATE        NOT NULL,
    city_id     INT         REFERENCES city(id),
    description TEXT
);

CREATE TABLE person_marker (
    person_id     INT      NOT NULL REFERENCES person(id) ON DELETE CASCADE,
    marker_id     INT      NOT NULL REFERENCES marker(id),
    genotype_code SMALLINT NOT NULL CHECK (genotype_code IN (0, 1, 2)),
    PRIMARY KEY (person_id, marker_id)
);

CREATE FUNCTION trg_person_check() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.eye_color_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM color c JOIN color_category cc ON cc.id = c.category_id
        WHERE c.id = NEW.eye_color_id AND cc.name = 'Цвет глаз') THEN
        RAISE EXCEPTION 'eye_color_id=% не относится к категории «Цвет глаз»', NEW.eye_color_id
            USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.hair_color_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM color c JOIN color_category cc ON cc.id = c.category_id
        WHERE c.id = NEW.hair_color_id AND cc.name = 'Цвет волос') THEN
        RAISE EXCEPTION 'hair_color_id=% не относится к категории «Цвет волос»', NEW.hair_color_id
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER person_check BEFORE INSERT OR UPDATE OF eye_color_id, hair_color_id ON person
    FOR EACH ROW EXECUTE FUNCTION trg_person_check();

CREATE FUNCTION trg_parent_child_check() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    c_birth DATE;
    p_birth DATE;
    p_sex   SMALLINT;
    bio_id  SMALLINT;
BEGIN
    SELECT birth_date INTO c_birth FROM person WHERE id = NEW.child_id;
    SELECT birth_date, sex_id INTO p_birth, p_sex FROM person WHERE id = NEW.parent_id;

    IF p_birth + INTERVAL '12 years' > c_birth THEN
        RAISE EXCEPTION 'Родитель (id=%) должен быть старше ребёнка (id=%) минимум на 12 лет',
            NEW.parent_id, NEW.child_id USING ERRCODE = 'check_violation';
    END IF;

    SELECT id INTO bio_id FROM relation_type WHERE name = 'biological';
    IF NEW.relation_type = bio_id AND p_sex IN (1, 2) AND EXISTS (
        SELECT 1 FROM parent_child pc JOIN person pp ON pp.id = pc.parent_id
        WHERE pc.child_id = NEW.child_id AND pc.relation_type = bio_id
          AND pp.sex_id = p_sex AND pc.parent_id <> NEW.parent_id) THEN
        RAISE EXCEPTION 'У ребёнка (id=%) уже есть биологический родитель того же пола', NEW.child_id
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER parent_child_check BEFORE INSERT OR UPDATE ON parent_child
    FOR EACH ROW EXECUTE FUNCTION trg_parent_child_check();

CREATE FUNCTION trg_family_check() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN SELECT id, sex_id, birth_date, death_date FROM person
             WHERE id IN (NEW.husband_id, NEW.wife_id) LOOP
        IF r.id = NEW.husband_id AND r.sex_id <> 1 THEN
            RAISE EXCEPTION 'Муж (id=%) должен быть мужского пола', r.id USING ERRCODE = 'check_violation';
        END IF;
        IF r.id = NEW.wife_id AND r.sex_id <> 2 THEN
            RAISE EXCEPTION 'Жена (id=%) должна быть женского пола', r.id USING ERRCODE = 'check_violation';
        END IF;
        IF r.birth_date + INTERVAL '14 years' > NEW.marriage_date THEN
            RAISE EXCEPTION 'Супругу (id=%) на дату брака меньше 14 лет', r.id USING ERRCODE = 'check_violation';
        END IF;
        IF r.death_date IS NOT NULL AND r.death_date < NEW.marriage_date THEN
            RAISE EXCEPTION 'Супруг (id=%) умер до даты брака', r.id USING ERRCODE = 'check_violation';
        END IF;
    END LOOP;
    RETURN NEW;
END $$;
CREATE TRIGGER family_check BEFORE INSERT OR UPDATE OF husband_id, wife_id, marriage_date ON family
    FOR EACH ROW EXECUTE FUNCTION trg_family_check();

CREATE FUNCTION trg_event_check() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    b DATE;
    d DATE;
BEGIN
    SELECT birth_date, death_date INTO b, d FROM person WHERE id = NEW.person_id;
    IF NEW.event_date < b OR (d IS NOT NULL AND NEW.event_date > d) THEN
        RAISE EXCEPTION 'Событие (%) вне периода жизни человека id=%', NEW.event_type, NEW.person_id
            USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.event_type = 'birth' AND NEW.event_date <> b THEN
        RAISE EXCEPTION 'Дата события birth должна совпадать с person.birth_date (id=%)', NEW.person_id
            USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.event_type = 'death' AND (d IS NULL OR NEW.event_date <> d) THEN
        RAISE EXCEPTION 'Событие death требует person.death_date и совпадающую дату (id=%)', NEW.person_id
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER event_check BEFORE INSERT OR UPDATE OF person_id, event_type, event_date ON event
    FOR EACH ROW EXECUTE FUNCTION trg_event_check();

CREATE FUNCTION fn_ancestors(p_person_id INT)
RETURNS TABLE (ancestor_id INT, generation INT)
LANGUAGE sql STABLE AS $$
    WITH RECURSIVE anc (ancestor_id, generation) AS (
        SELECT pc.parent_id, 1 FROM parent_child pc WHERE pc.child_id = p_person_id
        UNION ALL
        SELECT pc.parent_id, a.generation + 1
        FROM anc a JOIN parent_child pc ON pc.child_id = a.ancestor_id
    )
    SELECT ancestor_id, generation FROM anc;
$$;

CREATE FUNCTION fn_descendants(p_person_id INT)
RETURNS TABLE (descendant_id INT, generation INT)
LANGUAGE sql STABLE AS $$
    WITH RECURSIVE d (descendant_id, generation) AS (
        SELECT pc.child_id, 1 FROM parent_child pc WHERE pc.parent_id = p_person_id
        UNION ALL
        SELECT pc.child_id, d.generation + 1
        FROM d JOIN parent_child pc ON pc.parent_id = d.descendant_id
    )
    SELECT descendant_id, generation FROM d;
$$;

CREATE VIEW v_person AS
SELECT p.id AS person_id,
       concat_ws(' ', p.last_name, p.first_name, p.middle_name) AS full_name,
       s.name  AS sex,
       ec.name AS eye_color,
       hc.name AS hair_color,
       p.birth_date, p.death_date,
       bc.name AS birth_city,
       EXTRACT(YEAR FROM age(COALESCE(p.death_date, CURRENT_DATE), p.birth_date))::INT AS age_years,
       (p.death_date IS NULL) AS is_alive,
       p.is_verified
FROM person p
JOIN sex s              ON s.id = p.sex_id
LEFT JOIN color ec      ON ec.id = p.eye_color_id
LEFT JOIN color hc      ON hc.id = p.hair_color_id
LEFT JOIN event be      ON be.person_id = p.id AND be.event_type = 'birth'
LEFT JOIN city bc       ON bc.id = be.city_id;

CREATE VIEW v_parents AS
SELECT pc.child_id,
       MAX(pc.parent_id) FILTER (WHERE par.sex_id = 1) AS father_id,
       MAX(pc.parent_id) FILTER (WHERE par.sex_id = 2) AS mother_id
FROM parent_child pc
JOIN relation_type rt ON rt.id = pc.relation_type AND rt.name = 'biological'
JOIN person par       ON par.id = pc.parent_id
GROUP BY pc.child_id;

CREATE VIEW v_pair_conflicts AS
SELECT pc.parent_id, pc.child_id, par.sex_id AS parent_sex_id,
       COUNT(*) AS markers_compared,
       COUNT(*) FILTER (WHERE (pp.genotype_code = 0 AND cp.genotype_code = 2)
                           OR (pp.genotype_code = 2 AND cp.genotype_code = 0)) AS conflicts
FROM parent_child pc
JOIN relation_type rt ON rt.id = pc.relation_type AND rt.name = 'biological'
JOIN person par       ON par.id = pc.parent_id
JOIN person_marker pp ON pp.person_id = pc.parent_id
JOIN person_marker cp ON cp.person_id = pc.child_id AND cp.marker_id = pp.marker_id
GROUP BY pc.parent_id, pc.child_id, par.sex_id;

CREATE MATERIALIZED VIEW mv_marker_stats AS
SELECT m.id AS marker_id, m.rs_number, g.name AS gene, g.chromosome,
       COUNT(*)                                            AS persons_cnt,
       ROUND(SUM(pm.genotype_code) / (2.0 * COUNT(*)), 4)  AS alt_allele_freq,
       ROUND(AVG((pm.genotype_code = 1)::INT), 4)          AS observed_heterozygosity,
       ROUND(2 * (SUM(pm.genotype_code) / (2.0 * COUNT(*)))
               * (1 - SUM(pm.genotype_code) / (2.0 * COUNT(*))), 4) AS expected_heterozygosity
FROM marker m
JOIN gene g          ON g.id = m.gene_id
JOIN person_marker pm ON pm.marker_id = m.id
GROUP BY m.id, m.rs_number, g.name, g.chromosome;
CREATE UNIQUE INDEX uq_mv_marker_stats ON mv_marker_stats (marker_id);

COMMENT ON TABLE person        IS 'Люди родословной';
COMMENT ON TABLE parent_child  IS 'Связь родитель-ребёнок с типом (биологическая, приёмная, ...)';
COMMENT ON TABLE family        IS 'Браки; статус: married / divorced / widowed';
COMMENT ON TABLE event         IS 'События жизни; birth/death дублируют даты person только ради места события';
COMMENT ON TABLE marker        IS 'SNP-маркеры: allele_1 — референсный, allele_2 — альтернативный аллель';
COMMENT ON TABLE person_marker IS 'Генотип человека по маркеру: код = число альтернативных аллелей (0/1/2)';
COMMENT ON TABLE sex           IS 'Справочник: 1 = мужской, 2 = женский, 3 = не указан';
