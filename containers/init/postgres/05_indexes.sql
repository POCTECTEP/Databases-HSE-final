CREATE INDEX idx_parent_child_child   ON parent_child (child_id);

CREATE INDEX idx_person_marker_marker ON person_marker (marker_id) INCLUDE (person_id, genotype_code);

CREATE INDEX idx_event_person         ON event (person_id);
CREATE INDEX idx_event_city           ON event (city_id);

CREATE INDEX idx_family_husband       ON family (husband_id);
CREATE INDEX idx_family_wife          ON family (wife_id);

CREATE INDEX idx_person_birth_date    ON person (birth_date);

ANALYZE;
