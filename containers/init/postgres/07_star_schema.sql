DROP SCHEMA IF EXISTS dw CASCADE;
CREATE SCHEMA dw;

CREATE TABLE dw.dim_date (
    date_key     INT PRIMARY KEY,
    full_date    DATE        NOT NULL UNIQUE,
    year         SMALLINT    NOT NULL,
    decade       SMALLINT    NOT NULL,
    quarter      SMALLINT    NOT NULL CHECK (quarter BETWEEN 1 AND 4),
    month        SMALLINT    NOT NULL CHECK (month BETWEEN 1 AND 12),
    month_name   VARCHAR(12) NOT NULL,
    day_of_month SMALLINT    NOT NULL,
    day_of_week  SMALLINT    NOT NULL CHECK (day_of_week BETWEEN 1 AND 7)
);

CREATE TABLE dw.dim_person (
    person_key   INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    person_id    INT          NOT NULL UNIQUE,
    full_name    VARCHAR(320) NOT NULL,
    sex          VARCHAR(20)  NOT NULL,
    eye_color    VARCHAR(50),
    hair_color   VARCHAR(50),
    birth_date   DATE         NOT NULL,
    birth_year   SMALLINT     NOT NULL,
    birth_decade SMALLINT     NOT NULL,
    birth_city   VARCHAR(100),
    death_date   DATE,
    is_alive     BOOLEAN      NOT NULL,
    is_verified  BOOLEAN      NOT NULL,
    pedigree_depth SMALLINT
);

CREATE TABLE dw.dim_marker (
    marker_key  INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    marker_id   INT         NOT NULL UNIQUE,
    rs_number   VARCHAR(20) NOT NULL,
    gene_name   VARCHAR(50) NOT NULL,
    chromosome  SMALLINT    NOT NULL,
    ref_allele  CHAR(1)     NOT NULL,
    alt_allele  CHAR(1)     NOT NULL,
    description TEXT
);

CREATE TABLE dw.dim_city (
    city_key  INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    city_id   INT          NOT NULL UNIQUE,
    name      VARCHAR(100) NOT NULL,
    region    VARCHAR(100) NOT NULL,
    country   VARCHAR(80)  NOT NULL
);

CREATE TABLE dw.dim_event_type (
    event_type_key SMALLINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code           VARCHAR(20) NOT NULL UNIQUE,
    category       VARCHAR(20) NOT NULL
);

CREATE TABLE dw.fact_genotype (
    person_key      INT      NOT NULL REFERENCES dw.dim_person(person_key),
    marker_key      INT      NOT NULL REFERENCES dw.dim_marker(marker_key),
    birth_date_key  INT      NOT NULL REFERENCES dw.dim_date(date_key),
    birth_city_key  INT      REFERENCES dw.dim_city(city_key),
    alt_allele_count SMALLINT NOT NULL CHECK (alt_allele_count IN (0, 1, 2)),
    is_heterozygous BOOLEAN  NOT NULL,
    is_homozygous_alt BOOLEAN NOT NULL,
    PRIMARY KEY (person_key, marker_key)
);
CREATE INDEX idx_fact_genotype_marker ON dw.fact_genotype (marker_key);
CREATE INDEX idx_fact_genotype_date   ON dw.fact_genotype (birth_date_key);

CREATE TABLE dw.fact_life_event (
    event_id       INT      PRIMARY KEY,
    person_key     INT      NOT NULL REFERENCES dw.dim_person(person_key),
    date_key       INT      NOT NULL REFERENCES dw.dim_date(date_key),
    city_key       INT      REFERENCES dw.dim_city(city_key),
    event_type_key SMALLINT NOT NULL REFERENCES dw.dim_event_type(event_type_key),
    age_at_event   NUMERIC(5,1) NOT NULL
);
CREATE INDEX idx_fact_life_event_person ON dw.fact_life_event (person_key);
CREATE INDEX idx_fact_life_event_date   ON dw.fact_life_event (date_key);
CREATE INDEX idx_fact_life_event_type   ON dw.fact_life_event (event_type_key);

INSERT INTO dw.dim_date
SELECT to_char(d, 'YYYYMMDD')::int, d::date,
       EXTRACT(year FROM d), (EXTRACT(year FROM d)::int / 10) * 10, EXTRACT(quarter FROM d),
       EXTRACT(month FROM d), trim(to_char(d, 'TMMonth')), EXTRACT(day FROM d), EXTRACT(isodow FROM d)
FROM generate_series(DATE '1830-01-01', DATE '2027-12-31', INTERVAL '1 day') AS g(d);

INSERT INTO dw.dim_city (city_id, name, region, country)
SELECT id, name, region, country FROM public.city;

INSERT INTO dw.dim_event_type (code, category)
VALUES ('birth','vital'), ('death','vital'), ('baptism','religious'), ('education','social'),
       ('occupation','social'), ('military','social'), ('residence','movement'),
       ('immigration','movement'), ('census','social'), ('award','social');

INSERT INTO dw.dim_marker (marker_id, rs_number, gene_name, chromosome, ref_allele, alt_allele, description)
SELECT m.id, m.rs_number, g.name, g.chromosome, m.allele_1, m.allele_2, m.description
FROM public.marker m JOIN public.gene g ON g.id = m.gene_id;

INSERT INTO dw.dim_person (person_id, full_name, sex, eye_color, hair_color, birth_date, birth_year,
                           birth_decade, birth_city, death_date, is_alive, is_verified, pedigree_depth)
WITH RECURSIVE gen (person_id, generation) AS (
    SELECT p.id, 1
    FROM public.person p
    WHERE NOT EXISTS (SELECT 1 FROM public.parent_child pc WHERE pc.child_id = p.id)
    UNION ALL
    SELECT pc.child_id, g.generation + 1
    FROM gen g JOIN public.parent_child pc ON pc.parent_id = g.person_id
),
gmax AS (SELECT person_id, MAX(generation) AS generation FROM gen GROUP BY person_id)
SELECT p.id, concat_ws(' ', p.last_name, p.first_name, p.middle_name), s.name, ec.name, hc.name,
       p.birth_date, EXTRACT(year FROM p.birth_date), (EXTRACT(year FROM p.birth_date)::int / 10) * 10,
       bc.name, p.death_date, p.death_date IS NULL, p.is_verified, gm.generation
FROM public.person p
JOIN public.sex s         ON s.id = p.sex_id
LEFT JOIN public.color ec ON ec.id = p.eye_color_id
LEFT JOIN public.color hc ON hc.id = p.hair_color_id
LEFT JOIN public.event be ON be.person_id = p.id AND be.event_type = 'birth'
LEFT JOIN public.city bc  ON bc.id = be.city_id
LEFT JOIN gmax gm         ON gm.person_id = p.id;

INSERT INTO dw.fact_genotype
SELECT dp.person_key, dm.marker_key, to_char(dp.birth_date, 'YYYYMMDD')::int, dc.city_key,
       pm.genotype_code, pm.genotype_code = 1, pm.genotype_code = 2
FROM public.person_marker pm
JOIN dw.dim_person dp ON dp.person_id = pm.person_id
JOIN dw.dim_marker dm ON dm.marker_id = pm.marker_id
LEFT JOIN public.event be ON be.person_id = pm.person_id AND be.event_type = 'birth'
LEFT JOIN dw.dim_city dc  ON dc.city_id = be.city_id;

INSERT INTO dw.fact_life_event
SELECT e.id, dp.person_key, to_char(e.event_date, 'YYYYMMDD')::int, dc.city_key, det.event_type_key,
       ROUND((e.event_date - dp.birth_date) / 365.25, 1)
FROM public.event e
JOIN dw.dim_person dp      ON dp.person_id = e.person_id
JOIN dw.dim_event_type det ON det.code = e.event_type
LEFT JOIN dw.dim_city dc   ON dc.city_id = e.city_id;

ANALYZE;

SELECT dp.birth_decade,
       COUNT(*)                                             AS genotyped,
       ROUND(AVG(f.alt_allele_count) / 2.0, 3)              AS alt_allele_freq,
       ROUND(100.0 * AVG(f.is_homozygous_alt::int), 1)      AS pct_homozygous_alt
FROM dw.fact_genotype f
JOIN dw.dim_person dp ON dp.person_key = f.person_key
JOIN dw.dim_marker dm ON dm.marker_key = f.marker_key
WHERE dm.rs_number = 'rs12913832'
GROUP BY dp.birth_decade
HAVING COUNT(*) >= 20
ORDER BY dp.birth_decade;

SELECT det.code AS event_type, dp.sex, COUNT(*) AS events, ROUND(AVG(f.age_at_event), 1) AS avg_age
FROM dw.fact_life_event f
JOIN dw.dim_event_type det ON det.event_type_key = f.event_type_key
JOIN dw.dim_person dp      ON dp.person_key = f.person_key
WHERE det.code IN ('baptism', 'education', 'occupation', 'military', 'death')
GROUP BY det.code, dp.sex
ORDER BY det.code, dp.sex;
