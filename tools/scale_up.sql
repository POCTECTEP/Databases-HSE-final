SET session_replication_role = replica;

INSERT INTO person (id, sex_id, eye_color_id, hair_color_id, last_name, first_name, middle_name,
                    birth_date, death_date, is_verified)
OVERRIDING SYSTEM VALUE
SELECT p.id + k * 100000, p.sex_id, p.eye_color_id, p.hair_color_id, p.last_name, p.first_name,
       p.middle_name, p.birth_date, p.death_date, p.is_verified
FROM person p CROSS JOIN generate_series(1, :factor - 1) AS k
WHERE p.id < 100000;

INSERT INTO parent_child (parent_id, child_id, relation_type)
SELECT pc.parent_id + k * 100000, pc.child_id + k * 100000, pc.relation_type
FROM parent_child pc CROSS JOIN generate_series(1, :factor - 1) AS k
WHERE pc.parent_id < 100000;

INSERT INTO person_marker (person_id, marker_id, genotype_code)
SELECT pm.person_id + k * 100000, pm.marker_id, pm.genotype_code
FROM person_marker pm CROSS JOIN generate_series(1, :factor - 1) AS k
WHERE pm.person_id < 100000;

INSERT INTO event (id, person_id, event_type, event_date, city_id, description)
OVERRIDING SYSTEM VALUE
SELECT e.id + k * 1000000, e.person_id + k * 100000, e.event_type, e.event_date, e.city_id, e.description
FROM event e CROSS JOIN generate_series(1, :factor - 1) AS k
WHERE e.person_id < 100000;

INSERT INTO family (id, husband_id, wife_id, marriage_date, divorce_date, status)
OVERRIDING SYSTEM VALUE
SELECT f.id + k * 100000, f.husband_id + k * 100000, f.wife_id + k * 100000,
       f.marriage_date, f.divorce_date, f.status
FROM family f CROSS JOIN generate_series(1, :factor - 1) AS k
WHERE f.husband_id < 100000;

SET session_replication_role = DEFAULT;
VACUUM ANALYZE;
SELECT (SELECT count(*) FROM person) AS persons, (SELECT count(*) FROM parent_child) AS parent_child,
       (SELECT count(*) FROM person_marker) AS person_marker, (SELECT count(*) FROM event) AS events;
