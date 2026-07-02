/* =====================================================================
   EMPLOYEE ATTENDANCE — BUSINESS INSIGHT QUERIES (SQL SERVER / T-SQL)
   Run against the AttendanceDB database created by attendance_sqlserver.sql
   ===================================================================== */
USE AttendanceDB;
GO

/* ---------------------------------------------------------------------
   Q1. TOP 10 EMPLOYEES WITH THE HIGHEST WORKING HOURS
   --------------------------------------------------------------------- */
SELECT TOP 10
    e.employee_code,
    e.first_name + ' ' + e.last_name AS employee_name,
    d.department_name,
    ROUND(SUM(
        (CAST(SUBSTRING(a.check_out_time,1,2) AS INT)*60 + CAST(SUBSTRING(a.check_out_time,4,2) AS INT))
      - (CAST(SUBSTRING(a.check_in_time,1,2)  AS INT)*60 + CAST(SUBSTRING(a.check_in_time,4,2)  AS INT))
    ) / 60.0, 2) AS total_hours_worked
FROM dbo.attendance a
JOIN dbo.employees e   ON e.employee_id = a.employee_id
JOIN dbo.departments d ON d.department_id = e.department_id
WHERE a.status = 'Present' AND a.check_in_time IS NOT NULL AND a.check_out_time IS NOT NULL
GROUP BY e.employee_id, e.employee_code, e.first_name, e.last_name, d.department_name
ORDER BY total_hours_worked DESC;
GO

/* ---------------------------------------------------------------------
   Q2. EMPLOYEES WITH FREQUENT LATE ARRIVALS
   (T-SQL has no FILTER clause -> use SUM(CASE WHEN...) instead)
   --------------------------------------------------------------------- */
WITH late_flags AS (
    SELECT
        a.employee_id,
        a.attendance_date,
        CASE
            WHEN a.status = 'Present'
             AND (CAST(SUBSTRING(a.check_in_time,1,2) AS INT)*60 + CAST(SUBSTRING(a.check_in_time,4,2) AS INT))
                 > (CAST(SUBSTRING(s.shift_start_time,1,2) AS INT)*60 + CAST(SUBSTRING(s.shift_start_time,4,2) AS INT) + 15)
            THEN 1 ELSE 0
        END AS is_late
    FROM dbo.attendance a
    JOIN dbo.employees e ON e.employee_id = a.employee_id
    JOIN dbo.shifts s    ON s.shift_id   = e.shift_id
)
SELECT
    e.employee_code,
    e.first_name + ' ' + e.last_name AS employee_name,
    d.department_name,
    SUM(lf.is_late)                                            AS late_days,
    COUNT(*)                                                   AS total_present_days,
    ROUND(100.0 * SUM(lf.is_late) / COUNT(*), 1)               AS late_pct
FROM late_flags lf
JOIN dbo.employees e   ON e.employee_id = lf.employee_id
JOIN dbo.departments d ON d.department_id = e.department_id
GROUP BY e.employee_id, e.employee_code, e.first_name, e.last_name, d.department_name
HAVING SUM(lf.is_late) >= 15
ORDER BY late_days DESC;
GO

/* ---------------------------------------------------------------------
   Q3. DEPARTMENT-WISE ATTENDANCE PERCENTAGE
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
    FROM dbo.attendance a
    JOIN dbo.employees e   ON e.employee_id = a.employee_id
    JOIN dbo.departments d ON d.department_id = e.department_id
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
GO

/* ---------------------------------------------------------------------
   Q4. MONTHLY ATTENDANCE TRENDS
   --------------------------------------------------------------------- */
WITH monthly AS (
    SELECT
        FORMAT(a.attendance_date, 'yyyy-MM') AS year_month,
        COUNT(*) AS total_marked_days,
        SUM(CASE WHEN a.status = 'Present' THEN 1 ELSE 0 END) AS present_days
    FROM dbo.attendance a
    GROUP BY FORMAT(a.attendance_date, 'yyyy-MM')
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
GO

/* ---------------------------------------------------------------------
   Q5. CONSECUTIVE ABSENTEE DETECTION (gaps and islands)
   --------------------------------------------------------------------- */
WITH absences AS (
    SELECT employee_id, attendance_date
    FROM dbo.attendance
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
        DATEADD(day, -rn, attendance_date) AS streak_group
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
    e.first_name + ' ' + e.last_name AS employee_name,
    d.department_name,
    st.streak_start,
    st.streak_end,
    st.consecutive_days
FROM streaks st
JOIN dbo.employees e   ON e.employee_id = st.employee_id
JOIN dbo.departments d ON d.department_id = e.department_id
ORDER BY st.consecutive_days DESC, e.employee_code;
GO

/* ---------------------------------------------------------------------
   Q6. DUPLICATE ATTENDANCE IDENTIFICATION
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
    FROM dbo.attendance a
)
SELECT
    e.employee_code,
    e.first_name + ' ' + e.last_name AS employee_name,
    df.attendance_date,
    df.attendance_id,
    df.check_in_time,
    df.check_out_time,
    df.row_count_for_day,
    CASE WHEN df.rn = 1 THEN 'Keep (first record)' ELSE 'Duplicate - review/delete' END AS recommended_action
FROM dup_flagged df
JOIN dbo.employees e ON e.employee_id = df.employee_id
WHERE df.row_count_for_day > 1
ORDER BY df.employee_id, df.attendance_date, df.rn;
GO

/* ---------------------------------------------------------------------
   Q7. EMPLOYEES WHO WORKED ON WEEKENDS
   (locale/DATEFIRST-independent: DATENAME(WEEKDAY,...) instead of DATEPART)
   --------------------------------------------------------------------- */
SELECT
    e.employee_code,
    e.first_name + ' ' + e.last_name AS employee_name,
    d.department_name,
    COUNT(*) AS weekend_days_worked,
    MIN(a.attendance_date) AS first_weekend_worked,
    MAX(a.attendance_date) AS last_weekend_worked
FROM dbo.attendance a
JOIN dbo.employees e   ON e.employee_id = a.employee_id
JOIN dbo.departments d ON d.department_id = e.department_id
WHERE a.status IN ('Present','Half Day')
  AND DATENAME(WEEKDAY, a.attendance_date) IN ('Saturday','Sunday')
GROUP BY e.employee_id, e.employee_code, e.first_name, e.last_name, d.department_name
ORDER BY weekend_days_worked DESC;
GO

/* ---------------------------------------------------------------------
   Q8. AVERAGE LOGIN / LOGOUT TIME BY DEPARTMENT
   --------------------------------------------------------------------- */
WITH minutes_cte AS (
    SELECT
        e.department_id,
        (CAST(SUBSTRING(a.check_in_time,1,2)  AS INT)*60 + CAST(SUBSTRING(a.check_in_time,4,2)  AS INT)) AS login_minutes,
        (CAST(SUBSTRING(a.check_out_time,1,2) AS INT)*60 + CAST(SUBSTRING(a.check_out_time,4,2) AS INT)) AS logout_minutes
    FROM dbo.attendance a
    JOIN dbo.employees e ON e.employee_id = a.employee_id
    WHERE a.status = 'Present' AND a.check_in_time IS NOT NULL AND a.check_out_time IS NOT NULL
)
SELECT
    d.department_name,
    RIGHT('0' + CAST(AVG(login_minutes)/60 AS VARCHAR), 2) + ':' + RIGHT('0' + CAST(AVG(login_minutes)%60 AS VARCHAR), 2)  AS avg_login_time,
    RIGHT('0' + CAST(AVG(logout_minutes)/60 AS VARCHAR), 2) + ':' + RIGHT('0' + CAST(AVG(logout_minutes)%60 AS VARCHAR), 2) AS avg_logout_time,
    ROUND(AVG(logout_minutes - login_minutes) / 60.0, 2) AS avg_hours_worked
FROM minutes_cte m
JOIN dbo.departments d ON d.department_id = m.department_id
GROUP BY d.department_name
ORDER BY d.department_name;
GO
