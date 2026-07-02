/* =====================================================================
   EMPLOYEE ATTENDANCE — BUSINESS INSIGHT QUERIES
   ===================================================================== */

/* ---------------------------------------------------------------------
   Q1. TOP 10 EMPLOYEES WITH THE HIGHEST WORKING HOURS
   Technique: aggregate join + window-free ORDER/LIMIT (index on
   attendance(employee_id, attendance_date) supports the GROUP BY scan)
   --------------------------------------------------------------------- */
SELECT
    e.employee_code,
    e.first_name || ' ' || e.last_name AS employee_name,
    d.department_name,
    ROUND(SUM(
        (CAST(SUBSTR(a.check_out_time,1,2) AS INTEGER)*60 + CAST(SUBSTR(a.check_out_time,4,2) AS INTEGER))
      - (CAST(SUBSTR(a.check_in_time,1,2)  AS INTEGER)*60 + CAST(SUBSTR(a.check_in_time,4,2)  AS INTEGER))
    ) / 60.0, 2) AS total_hours_worked
FROM attendance a
JOIN employees e   ON e.employee_id = a.employee_id
JOIN departments d ON d.department_id = e.department_id
WHERE a.status = 'Present' AND a.check_in_time IS NOT NULL AND a.check_out_time IS NOT NULL
GROUP BY e.employee_id, e.employee_code, e.first_name, e.last_name, d.department_name
ORDER BY total_hours_worked DESC
LIMIT 10;


/* ---------------------------------------------------------------------
   Q2. EMPLOYEES WITH FREQUENT LATE ARRIVALS
   Technique: CASE-based flag inside CTE, then aggregate + HAVING.
   "Late" = check-in more than 15 minutes after the employee's shift start.
   --------------------------------------------------------------------- */
WITH late_flags AS (
    SELECT
        a.employee_id,
        a.attendance_date,
        CASE
            WHEN a.status = 'Present'
             AND (CAST(SUBSTR(a.check_in_time,1,2) AS INTEGER)*60 + CAST(SUBSTR(a.check_in_time,4,2) AS INTEGER))
                 > (CAST(SUBSTR(s.shift_start_time,1,2) AS INTEGER)*60 + CAST(SUBSTR(s.shift_start_time,4,2) AS INTEGER) + 15)
            THEN 1 ELSE 0
        END AS is_late
    FROM attendance a
    JOIN employees e ON e.employee_id = a.employee_id
    JOIN shifts s    ON s.shift_id   = e.shift_id
)
SELECT
    e.employee_code,
    e.first_name || ' ' || e.last_name AS employee_name,
    d.department_name,
    COUNT(*) FILTER (WHERE lf.is_late = 1)                              AS late_days,
    COUNT(*)                                                            AS total_present_days,
    ROUND(100.0 * COUNT(*) FILTER (WHERE lf.is_late = 1) / COUNT(*), 1) AS late_pct
FROM late_flags lf
JOIN employees e   ON e.employee_id = lf.employee_id
JOIN departments d ON d.department_id = e.department_id
GROUP BY e.employee_id, e.employee_code, e.first_name, e.last_name, d.department_name
HAVING COUNT(*) FILTER (WHERE lf.is_late = 1) >= 15         -- threshold: "frequent" = 15+ late days
ORDER BY late_days DESC;


/* ---------------------------------------------------------------------
   Q3. DEPARTMENT-WISE ATTENDANCE PERCENTAGE
   Technique: CTE to count scheduled vs present days per department,
   CASE inside SUM acts as a conditional aggregate.
   --------------------------------------------------------------------- */
WITH dept_days AS (
    SELECT
        d.department_id,
        d.department_name,
        COUNT(*) AS total_marked_days,
        SUM(CASE WHEN a.status = 'Present'  THEN 1 ELSE 0 END) AS present_days,
        SUM(CASE WHEN a.status = 'Half Day' THEN 1 ELSE 0 END) AS half_days,
        SUM(CASE WHEN a.status = 'Absent'   THEN 1 ELSE 0 END) AS absent_days,
        SUM(CASE WHEN a.status = 'Leave'    THEN 1 ELSE 0 END) AS leave_days
    FROM attendance a
    JOIN employees e   ON e.employee_id = a.employee_id
    JOIN departments d ON d.department_id = e.department_id
    GROUP BY d.department_id, d.department_name
)
SELECT
    department_name,
    total_marked_days,
    present_days,
    half_days,
    absent_days,
    leave_days,
    ROUND(100.0 * (present_days + 0.5 * half_days) / total_marked_days, 2) AS attendance_pct
FROM dept_days
ORDER BY attendance_pct DESC;


/* ---------------------------------------------------------------------
   Q4. MONTHLY ATTENDANCE TRENDS
   Technique: date truncation via SUBSTR + window function (LAG) to show
   month-over-month percentage-point change.
   --------------------------------------------------------------------- */
WITH monthly AS (
    SELECT
        SUBSTR(a.attendance_date, 1, 7) AS year_month,
        COUNT(*) AS total_marked_days,
        SUM(CASE WHEN a.status = 'Present' THEN 1 ELSE 0 END) AS present_days
    FROM attendance a
    GROUP BY SUBSTR(a.attendance_date, 1, 7)
),
monthly_pct AS (
    SELECT
        year_month,
        total_marked_days,
        present_days,
        ROUND(100.0 * present_days / total_marked_days, 2) AS attendance_pct
    FROM monthly
)
SELECT
    year_month,
    total_marked_days,
    present_days,
    attendance_pct,
    ROUND(attendance_pct - LAG(attendance_pct) OVER (ORDER BY year_month), 2) AS mom_change_pct
FROM monthly_pct
ORDER BY year_month;


/* ---------------------------------------------------------------------
   Q5. CONSECUTIVE ABSENTEE DETECTION
   Technique: classic "gaps and islands" pattern — window function
   ROW_NUMBER() twice (or date arithmetic) to group consecutive absence
   dates into streaks, then filter streaks of length >= 3.
   --------------------------------------------------------------------- */
WITH absences AS (
    SELECT employee_id, attendance_date
    FROM attendance
    WHERE status = 'Absent'
),
numbered AS (
    SELECT
        employee_id,
        attendance_date,
        ROW_NUMBER() OVER (PARTITION BY employee_id ORDER BY attendance_date) AS rn
    FROM absences
),
grouped AS (
    SELECT
        employee_id,
        attendance_date,
        DATE(attendance_date, '-' || rn || ' days') AS streak_group   -- constant per streak
    FROM numbered
),
streaks AS (
    SELECT
        employee_id,
        streak_group,
        MIN(attendance_date) AS streak_start,
        MAX(attendance_date) AS streak_end,
        COUNT(*)             AS consecutive_days
    FROM grouped
    GROUP BY employee_id, streak_group
    HAVING COUNT(*) >= 3
)
SELECT
    e.employee_code,
    e.first_name || ' ' || e.last_name AS employee_name,
    d.department_name,
    st.streak_start,
    st.streak_end,
    st.consecutive_days
FROM streaks st
JOIN employees e   ON e.employee_id = st.employee_id
JOIN departments d ON d.department_id = e.department_id
ORDER BY st.consecutive_days DESC, e.employee_code;


/* ---------------------------------------------------------------------
   Q6. DUPLICATE ATTENDANCE IDENTIFICATION
   Technique: window function COUNT(*) OVER (PARTITION BY ...) flags
   every row that shares employee_id + date with another row, without
   collapsing the result set (so each duplicate row is individually
   visible for manual review/cleanup).
   --------------------------------------------------------------------- */
WITH dup_flagged AS (
    SELECT
        a.attendance_id,
        a.employee_id,
        a.attendance_date,
        a.check_in_time,
        a.check_out_time,
        a.status,
        COUNT(*) OVER (PARTITION BY a.employee_id, a.attendance_date) AS row_count_for_day,
        ROW_NUMBER() OVER (PARTITION BY a.employee_id, a.attendance_date ORDER BY a.attendance_id) AS rn
    FROM attendance a
)
SELECT
    e.employee_code,
    e.first_name || ' ' || e.last_name AS employee_name,
    df.attendance_date,
    df.attendance_id,
    df.check_in_time,
    df.check_out_time,
    df.row_count_for_day,
    CASE WHEN df.rn = 1 THEN 'Keep (first record)' ELSE 'Duplicate - review/delete' END AS recommended_action
FROM dup_flagged df
JOIN employees e ON e.employee_id = df.employee_id
WHERE df.row_count_for_day > 1
ORDER BY df.employee_id, df.attendance_date, df.rn;


/* ---------------------------------------------------------------------
   Q7. EMPLOYEES WHO WORKED ON WEEKENDS
   Technique: SQLite STRFTIME('%w', date) → 0=Sun, 6=Sat; CASE labels
   the day name; aggregated per employee.
   --------------------------------------------------------------------- */
SELECT
    e.employee_code,
    e.first_name || ' ' || e.last_name AS employee_name,
    d.department_name,
    COUNT(*) AS weekend_days_worked,
    MIN(a.attendance_date) AS first_weekend_worked,
    MAX(a.attendance_date) AS last_weekend_worked
FROM attendance a
JOIN employees e   ON e.employee_id = a.employee_id
JOIN departments d ON d.department_id = e.department_id
WHERE a.status IN ('Present','Half Day')
  AND STRFTIME('%w', a.attendance_date) IN ('0','6')     -- Sunday or Saturday
GROUP BY e.employee_id, e.employee_code, e.first_name, e.last_name, d.department_name
ORDER BY weekend_days_worked DESC;


/* ---------------------------------------------------------------------
   Q8. AVERAGE LOGIN / LOGOUT TIME BY DEPARTMENT
   Technique: convert HH:MM to minutes-since-midnight, AVG(), convert
   back to HH:MM for readability.
   --------------------------------------------------------------------- */
WITH minutes_cte AS (
    SELECT
        e.department_id,
        (CAST(SUBSTR(a.check_in_time,1,2)  AS INTEGER)*60 + CAST(SUBSTR(a.check_in_time,4,2)  AS INTEGER)) AS login_minutes,
        (CAST(SUBSTR(a.check_out_time,1,2) AS INTEGER)*60 + CAST(SUBSTR(a.check_out_time,4,2) AS INTEGER)) AS logout_minutes
    FROM attendance a
    JOIN employees e ON e.employee_id = a.employee_id
    WHERE a.status = 'Present' AND a.check_in_time IS NOT NULL AND a.check_out_time IS NOT NULL
)
SELECT
    d.department_name,
    PRINTF('%02d:%02d', CAST(AVG(login_minutes)  AS INTEGER)/60, CAST(AVG(login_minutes)  AS INTEGER)%60) AS avg_login_time,
    PRINTF('%02d:%02d', CAST(AVG(logout_minutes) AS INTEGER)/60, CAST(AVG(logout_minutes) AS INTEGER)%60) AS avg_logout_time,
    ROUND(AVG(logout_minutes - login_minutes)/60.0, 2) AS avg_hours_worked
FROM minutes_cte m
JOIN departments d ON d.department_id = m.department_id
GROUP BY d.department_name
ORDER BY d.department_name;
