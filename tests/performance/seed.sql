-- Only for an empty, disposable Compose project.
BEGIN;
INSERT INTO releases (release_id,store_id,form_key,version,snapshot,published_by,draft_id,fingerprint)
SELECT gen_random_uuid(),store_id,'dairy',1,
       '{"schema_version":1,"title":"Приёмка","components":[{"id":"quantity","type":"number_input","min":1,"max":9999,"label":"Количество","required":true}]}',
       user_id,gen_random_uuid(),sha256(login::bytea)
FROM users WHERE login IN ('manager','other-manager');

UPDATE forms SET current_version=1 WHERE form_key='dairy';

INSERT INTO inspections (inspection_id,store_id,form_key,delivery_ref,line_no,employee_id,release_id,started_at,fingerprint)
SELECT gen_random_uuid(),u.store_id,'dairy','RUN-'||n,1,u.user_id,r.release_id,
       timestamptz '2026-12-01 00:00:00+00' + (n/3)*interval '1 second',sha256(n::text::bytea)
FROM generate_series(1,100000) AS n
JOIN users u ON u.login = CASE WHEN n%5=0 THEN 'other-employee'
                                WHEN n%2=0 THEN 'employee2' ELSE 'employee' END
JOIN releases r ON r.store_id=u.store_id;

DROP INDEX employee_journal;
DROP INDEX store_journal;
COMMIT;
ANALYZE;
