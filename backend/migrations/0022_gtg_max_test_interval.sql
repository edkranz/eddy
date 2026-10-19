-- GTG max-test reminders (#16 - Max test reminders): days between max tests for a program, 7..60 (validated by sync
-- and MCP). A test is due once max_tested_at is older than this, or there has never been one.
ALTER TABLE gtg_programs ADD COLUMN max_test_interval_days INTEGER NOT NULL DEFAULT 14;
