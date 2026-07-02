/* =====================================================================
   EMPLOYEE ATTENDANCE MANAGEMENT SYSTEM - DATABASE SCHEMA
   Engine: SQLite 3.45+ (syntax is ANSI-standard and portable to
   PostgreSQL / MySQL 8+ with only minor AUTOINCREMENT changes)
   Normalization level: 3NF
   ===================================================================== */

PRAGMA foreign_keys = ON;

DROP TABLE IF EXISTS attendance;
DROP TABLE IF EXISTS employees;
DROP TABLE IF EXISTS shifts;
DROP TABLE IF EXISTS departments;

/* ---------------------------------------------------------------------
   1. DEPARTMENTS  (lookup table -> removes repeating dept strings)
   --------------------------------------------------------------------- */
CREATE TABLE departments (
    department_id     INTEGER PRIMARY KEY AUTOINCREMENT,
    department_name   TEXT NOT NULL UNIQUE,
    department_head   TEXT
);

/* ---------------------------------------------------------------------
   2. SHIFTS  (lookup table -> defines the expected work window used to
      compute "late" / "early departure" flags)
   --------------------------------------------------------------------- */
CREATE TABLE shifts (
    shift_id           INTEGER PRIMARY KEY AUTOINCREMENT,
    shift_name         TEXT NOT NULL UNIQUE,
    shift_start_time   TEXT NOT NULL,   -- 'HH:MM' scheduled start
    shift_end_time     TEXT NOT NULL,   -- 'HH:MM' scheduled end
    CHECK (shift_start_time < shift_end_time)
);

/* ---------------------------------------------------------------------
   3. EMPLOYEES
   --------------------------------------------------------------------- */
CREATE TABLE employees (
    employee_id        INTEGER PRIMARY KEY AUTOINCREMENT,
    employee_code      TEXT NOT NULL UNIQUE,          -- business key, e.g. EMP0001
    first_name         TEXT NOT NULL,
    last_name          TEXT NOT NULL,
    email              TEXT NOT NULL UNIQUE,
    department_id      INTEGER NOT NULL,
    shift_id           INTEGER NOT NULL,
    designation        TEXT NOT NULL,
    date_joined        TEXT NOT NULL,                  -- ISO date
    employment_status  TEXT NOT NULL DEFAULT 'Active'
                        CHECK (employment_status IN ('Active','Inactive')),
    CONSTRAINT fk_emp_dept FOREIGN KEY (department_id)
        REFERENCES departments(department_id) ON UPDATE CASCADE,
    CONSTRAINT fk_emp_shift FOREIGN KEY (shift_id)
        REFERENCES shifts(shift_id) ON UPDATE CASCADE
);

/* ---------------------------------------------------------------------
   4. ATTENDANCE  (fact table - one row per employee per calendar day)
   NOTE: a composite UNIQUE(employee_id, attendance_date) is deliberately
   NOT enforced here. In real HRMS extracts (biometric device syncs,
   manual corrections, payroll re-imports) duplicate day-rows are a
   common data-quality defect. Leaving the constraint off lets us
   demonstrate the "duplicate attendance identification" query (Q6)
   against realistic dirty data. Once the cleanup job in Q6 has been
   run, the constraint below should be added in production:
     ALTER TABLE attendance ADD CONSTRAINT uq_emp_date
       UNIQUE (employee_id, attendance_date);
   --------------------------------------------------------------------- */
CREATE TABLE attendance (
    attendance_id      INTEGER PRIMARY KEY AUTOINCREMENT,
    employee_id        INTEGER NOT NULL,
    attendance_date    TEXT NOT NULL,                  -- ISO date 'YYYY-MM-DD'
    check_in_time      TEXT,                            -- 'HH:MM', NULL if Absent
    check_out_time     TEXT,                            -- 'HH:MM', NULL if Absent
    status             TEXT NOT NULL
                        CHECK (status IN ('Present','Absent','Half Day','Leave','Holiday')),
    CONSTRAINT fk_att_emp FOREIGN KEY (employee_id)
        REFERENCES employees(employee_id) ON DELETE CASCADE,
    CONSTRAINT chk_checkout_after_checkin
        CHECK (check_out_time IS NULL OR check_in_time IS NULL OR check_out_time > check_in_time)
);

/* ---------------------------------------------------------------------
   INDEXES - chosen based on the query workload in section 03_queries.sql
   --------------------------------------------------------------------- */
CREATE INDEX idx_attendance_emp_date   ON attendance(employee_id, attendance_date);
CREATE INDEX idx_attendance_date       ON attendance(attendance_date);
CREATE INDEX idx_attendance_status     ON attendance(status);
CREATE INDEX idx_employees_department  ON employees(department_id);
CREATE INDEX idx_employees_shift       ON employees(shift_id);
