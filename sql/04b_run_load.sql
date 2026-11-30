-- 04b_run_load.sql - run this single statement on its own (pgAdmin: Query Tool, F5).
-- Run it twice to prove reruns are safe: two SUCCESS rows in council.load_audit with the same counts.
CALL council.validate_and_promote();
