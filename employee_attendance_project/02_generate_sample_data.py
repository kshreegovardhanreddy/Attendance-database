"""
Generates the sample Employee Attendance database (SQLite).
Creates realistic patterns so every analytical query has meaningful output:
  - late arrivals, weekend work, consecutive absences, duplicate rows.
No external packages required (offline-safe).
"""
import sqlite3, random, datetime as dt

random.seed(42)

DB_PATH = "/home/claude/attendance_project/attendance.db"
SCHEMA_PATH = "/home/claude/attendance_project/01_schema.sql"

conn = sqlite3.connect(DB_PATH)
conn.executescript(open(SCHEMA_PATH).read())
cur = conn.cursor()

# ---------------------------------------------------------------
# 1. DEPARTMENTS
# ---------------------------------------------------------------
departments = [
    ("Engineering", "Aditi Sharma"),
    ("Sales", "Rohan Mehta"),
    ("Human Resources", "Neha Kapoor"),
    ("Finance", "Vikram Rao"),
    ("Customer Support", "Sara Iyer"),
    ("Marketing", "Karan Malhotra"),
]
cur.executemany("INSERT INTO departments (department_name, department_head) VALUES (?,?)", departments)

# ---------------------------------------------------------------
# 2. SHIFTS
# ---------------------------------------------------------------
shifts = [
    ("General Shift", "09:00", "18:00"),
    ("Early Shift",   "07:00", "16:00"),
    ("Evening Shift", "13:00", "22:00"),
]
cur.executemany("INSERT INTO shifts (shift_name, shift_start_time, shift_end_time) VALUES (?,?,?)", shifts)

# ---------------------------------------------------------------
# 3. EMPLOYEES  (60 employees)
# ---------------------------------------------------------------
first_names = ["Aarav","Vivaan","Aditya","Vihaan","Arjun","Sai","Reyansh","Krishna","Ishaan","Rohan",
               "Ananya","Diya","Ira","Myra","Sara","Aadhya","Kiara","Anika","Navya","Riya",
               "Kabir","Advait","Yash","Dhruv","Arnav","Nikhil","Sanjay","Rahul","Amit","Varun",
               "Priya","Neha","Pooja","Shreya","Tanvi","Kavya","Meera","Isha","Radhika","Simran"]
last_names = ["Sharma","Verma","Gupta","Mehta","Patel","Rao","Iyer","Nair","Kapoor","Malhotra",
              "Reddy","Kumar","Singh","Chopra","Bhatt","Joshi","Desai","Pillai","Menon","Agarwal"]

employees = []
for i in range(1, 61):
    fn = random.choice(first_names)
    ln = random.choice(last_names)
    email = f"{fn.lower()}.{ln.lower()}{i}@company.com"
    dept_id = random.randint(1, len(departments))
    shift_id = random.randint(1, len(shifts))
    designation = random.choice(["Analyst","Senior Analyst","Associate","Team Lead","Manager","Executive"])
    join_date = dt.date(2023, random.randint(1,12), random.randint(1,28)).isoformat()
    status = "Active" if random.random() > 0.05 else "Inactive"
    employees.append((f"EMP{i:04d}", fn, ln, email, dept_id, shift_id, designation, join_date, status))

cur.executemany("""INSERT INTO employees
    (employee_code, first_name, last_name, email, department_id, shift_id, designation, date_joined, employment_status)
    VALUES (?,?,?,?,?,?,?,?,?)""", employees)

conn.commit()

cur.execute("""SELECT e.employee_id, s.shift_start_time FROM employees e JOIN shifts s ON e.shift_id = s.shift_id""")
emp_shift_start = {row[0]: row[1] for row in cur.fetchall()}
employee_ids = list(emp_shift_start.keys())

# ---------------------------------------------------------------
# 4. ATTENDANCE  (2026-01-01 to 2026-06-30)
# ---------------------------------------------------------------
start_date = dt.date(2026, 1, 1)
end_date = dt.date(2026, 6, 30)

chronically_late_emps = random.sample(employee_ids, 8)
streak_absence_emps = random.sample(employee_ids, 5)
weekend_worker_emps = random.sample(employee_ids, 10)

attendance_rows = []

def minutes_to_hhmm(total_minutes):
    total_minutes %= (24*60)
    return f"{total_minutes//60:02d}:{total_minutes%60:02d}"

def hhmm_to_minutes(hhmm):
    h, m = map(int, hhmm.split(":"))
    return h*60+m

d = start_date
while d <= end_date:
    weekday = d.weekday()
    is_weekend = weekday >= 5
    for emp_id in employee_ids:
        shift_start_min = hhmm_to_minutes(emp_shift_start[emp_id])

        if is_weekend:
            if emp_id in weekend_worker_emps and random.random() < 0.35:
                pass
            else:
                continue

        if emp_id in streak_absence_emps and dt.date(2026,3,10) <= d <= dt.date(2026,3,13):
            attendance_rows.append((emp_id, d.isoformat(), None, None, "Absent"))
            continue

        r = random.random()
        if r < 0.05:
            attendance_rows.append((emp_id, d.isoformat(), None, None, "Absent"))
            continue
        elif r < 0.08:
            attendance_rows.append((emp_id, d.isoformat(), None, None, "Leave"))
            continue
        elif r < 0.11:
            cin = shift_start_min + random.randint(-5, 20)
            cout = min(cin + random.randint(150, 240), 23*60 + 55)
            attendance_rows.append((emp_id, d.isoformat(), minutes_to_hhmm(cin), minutes_to_hhmm(cout), "Half Day"))
            continue

        late_chance = 0.7 if emp_id in chronically_late_emps else 0.15
        if random.random() < late_chance:
            cin = shift_start_min + random.randint(16, 75)
        else:
            cin = shift_start_min + random.randint(-15, 15)

        work_minutes = random.randint(420, 600)
        cout = min(cin + work_minutes, 23*60 + 55)  # keep within the same calendar day
        attendance_rows.append((emp_id, d.isoformat(), minutes_to_hhmm(cin), minutes_to_hhmm(cout), "Present"))

    d += dt.timedelta(days=1)

cur.executemany("""INSERT INTO attendance (employee_id, attendance_date, check_in_time, check_out_time, status)
                    VALUES (?,?,?,?,?)""", attendance_rows)
conn.commit()

print(f"Inserted {len(employees)} employees and {len(attendance_rows)} attendance rows (pre-duplicate injection).")

# ---------------------------------------------------------------
# 5. Inject deliberate DUPLICATE rows (simulating biometric double-sync)
# ---------------------------------------------------------------
cur.execute("""SELECT employee_id, attendance_date, check_in_time, check_out_time, status
               FROM attendance WHERE status='Present' ORDER BY RANDOM() LIMIT 25""")
dupes = cur.fetchall()
cur.executemany("""INSERT INTO attendance (employee_id, attendance_date, check_in_time, check_out_time, status)
                    VALUES (?,?,?,?,?)""", dupes)
conn.commit()

cur.execute("SELECT COUNT(*) FROM attendance")
total = cur.fetchone()[0]
print(f"Final attendance row count (including {len(dupes)} injected duplicates): {total}")

conn.close()
