#!/usr/bin/env python3
"""
Backend API server pro systém Air Monitor (Docker / Linux / Windows).
Poskytuje HTTP REST API pro čidla ESP8266 i webovou / mobilní aplikaci Flutter:
- Ukládání a agregace historie měření v SQLite databázi
- Trvalé ukládání účtu správce a konfigurace Wi-Fi v JSON souboru (/data)
- Volitelný simulátor čidla pro lokální testování bez hardwaru
- Volitelné čtení sériového portu na Linux hostiteli (SERIAL_PORT=/dev/ttyUSB0)
"""

import calendar
import datetime
import json
import math
import os
import random
import re
import sqlite3
import threading
import time
from flask import Flask, jsonify, make_response, request

DATA_DIR = os.environ.get("DATA_DIR", "/data")
os.makedirs(DATA_DIR, exist_ok=True)

DB_PATH = os.path.join(DATA_DIR, "air_monitor.db")
SETTINGS_FILE = os.path.join(DATA_DIR, "app_settings.json")

SIMULATOR_ENABLED = os.environ.get("SIMULATOR_ENABLED", "false").strip().lower() in ("1", "true", "yes", "on")
SERIAL_PORT = os.environ.get("SERIAL_PORT", "").strip()
SERIAL_BAUD = int(os.environ.get("SERIAL_BAUD", "115200"))

DEFAULT_SETTINGS = {
    "auth": {
        "displayName": os.environ.get("ADMIN_DISPLAY_NAME", "administrátor"),
        "username": os.environ.get("ADMIN_USERNAME", "admin"),
        "password": os.environ.get("ADMIN_PASSWORD", "admin"),
    },
    "wifi": {
        "activeSsid": os.environ.get("DEFAULT_WIFI_SSID", "jancik"),
        "savedNetworks": [
            {
                "ssid": os.environ.get("DEFAULT_WIFI_SSID", "jancik"),
                "password": "••••••••",
                "savedAt": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                "isActive": True,
            }
        ],
    },
}

app = Flask(__name__)

db_lock = threading.Lock()
settings_lock = threading.Lock()
serial_lock = threading.Lock()
active_serial = None

latest_lock = threading.Lock()
latest_reading = {
    "connected": False,
    "sensor_id": "default",
    "co2": None,
    "temperature": None,
    "humidity": None,
    "timestamp": None,
    "updated_at": None,
    "raw": "Čekání na první měření ze senzoru...",
    "error": None,
}


def get_db_connection():
    conn = sqlite3.connect(DB_PATH, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    return conn


def init_db():
    with db_lock:
        conn = get_db_connection()
        try:
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS readings (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    sensor_id TEXT NOT NULL DEFAULT 'default',
                    co2 INTEGER NOT NULL,
                    temperature REAL NOT NULL,
                    humidity REAL NOT NULL,
                    created_at TEXT NOT NULL
                )
                """
            )
            conn.execute(
                "CREATE INDEX IF NOT EXISTS idx_readings_created_at ON readings (created_at)"
            )
            conn.execute(
                "CREATE INDEX IF NOT EXISTS idx_readings_sensor_time ON readings (sensor_id, created_at)"
            )
            conn.commit()

            row = conn.execute(
                "SELECT sensor_id, co2, temperature, humidity, created_at "
                "FROM readings ORDER BY id DESC LIMIT 1"
            ).fetchone()
            if row:
                dt = _parse_iso(row["created_at"])
                with latest_lock:
                    latest_reading["connected"] = True
                    latest_reading["sensor_id"] = row["sensor_id"]
                    latest_reading["co2"] = row["co2"]
                    latest_reading["temperature"] = row["temperature"]
                    latest_reading["humidity"] = row["humidity"]
                    latest_reading["timestamp"] = dt.strftime("%Y-%m-%d %H:%M:%S")
                    latest_reading["updated_at"] = dt.strftime("%H:%M:%S")
                    latest_reading["raw"] = "Načteno z databáze"
        finally:
            conn.close()


def _parse_iso(value: str) -> datetime.datetime:
    try:
        return datetime.datetime.fromisoformat(value)
    except Exception:
        return datetime.datetime.now()


def load_settings():
    with settings_lock:
        if os.path.exists(SETTINGS_FILE):
            try:
                with open(SETTINGS_FILE, "r", encoding="utf-8") as f:
                    data = json.load(f)
                if "auth" not in data:
                    data["auth"] = DEFAULT_SETTINGS["auth"].copy()
                if "wifi" not in data:
                    data["wifi"] = DEFAULT_SETTINGS["wifi"].copy()
                return data
            except Exception as e:
                print(f"[SETTINGS LOAD ERROR] {e}", flush=True)

        data = json.loads(json.dumps(DEFAULT_SETTINGS))
        try:
            with open(SETTINGS_FILE, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False, indent=2)
            print(f"[SETTINGS INIT] Vytvořen výchozí soubor nastavení: {SETTINGS_FILE}", flush=True)
        except Exception as e:
            print(f"[SETTINGS INIT ERROR] {e}", flush=True)
        return data


def save_settings(data):
    with settings_lock:
        try:
            with open(SETTINGS_FILE, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False, indent=2)
            return True
        except Exception as e:
            print(f"[SETTINGS SAVE ERROR] {e}", flush=True)
            return False


def record_reading(co2: int, temperature: float, humidity: float, sensor_id: str = "default", source: str = "http"):
    now = datetime.datetime.now()
    iso_now = now.strftime("%Y-%m-%dT%H:%M:%S")

    with db_lock:
        conn = get_db_connection()
        try:
            conn.execute(
                "INSERT INTO readings (sensor_id, co2, temperature, humidity, created_at) VALUES (?, ?, ?, ?, ?)",
                (sensor_id, int(co2), round(float(temperature), 2), round(float(humidity), 2), iso_now),
            )
            conn.commit()
        finally:
            conn.close()

    with latest_lock:
        latest_reading["connected"] = True
        latest_reading["sensor_id"] = sensor_id
        latest_reading["co2"] = int(co2)
        latest_reading["temperature"] = round(float(temperature), 1)
        latest_reading["humidity"] = round(float(humidity), 1)
        latest_reading["timestamp"] = now.strftime("%Y-%m-%d %H:%M:%S")
        latest_reading["updated_at"] = now.strftime("%H:%M:%S")
        latest_reading["raw"] = f"[{source.upper()}] CO2={co2} ppm | T={temperature:.1f} C | RH={humidity:.1f} %"
        latest_reading["error"] = None


def simulator_worker():
    """Generuje realistická testovací data, pokud je zapnutý SIMULATOR_ENABLED=true."""
    print("[SIMULATOR] Simulátor čidla spuštěn (interval 5s).", flush=True)
    phase = 0.0
    while True:
        time.sleep(5)
        phase += 0.25
        co2 = int(680 + 260 * math.sin(phase) + random.randint(-20, 20))
        temp = round(22.4 + 0.6 * math.sin(phase * 0.4) + random.uniform(-0.1, 0.1), 1)
        hum = round(45.0 + 3.0 * math.cos(phase * 0.3) + random.uniform(-0.3, 0.3), 1)
        record_reading(co2=co2, temperature=temp, humidity=hum, sensor_id="simulator", source="sim")


def serial_worker():
    """Volitelné přímé čtení USB portu na Linux hostiteli (pokud je nastaveno SERIAL_PORT)."""
    global active_serial
    if not SERIAL_PORT:
        return
    try:
        import serial
    except ImportError:
        print("[SERIAL] Knihovna pyserial není dostupná.", flush=True)
        return

    last_save = 0.0
    while True:
        try:
            print(f"[SERIAL] Připojování k {SERIAL_PORT} ({SERIAL_BAUD} Bd)...", flush=True)
            ser = serial.Serial(SERIAL_PORT, SERIAL_BAUD, timeout=2)
            with serial_lock:
                active_serial = ser
            print(f"[SERIAL] Port {SERIAL_PORT} připojen.", flush=True)

            while ser.is_open:
                raw_line = ser.readline().decode("utf-8", errors="ignore").strip()
                if not raw_line:
                    continue
                m = re.search(
                    r"CO2:\s*(\d+)\s*ppm.*?Tepl(?:ota|)?:\s*([\d\.]+)\s*C.*?Vlhk(?:ost|)?:\s*([\d\.]+)",
                    raw_line,
                    re.IGNORECASE,
                )
                if not m:
                    m = re.search(
                        r"CO2:\s*(\d+)\s*ppm.*?Temp:\s*([\d\.]+)\s*C.*?Hum:\s*([\d\.]+)",
                        raw_line,
                        re.IGNORECASE,
                    )
                if m and (time.time() - last_save >= 4.0):
                    last_save = time.time()
                    record_reading(int(m.group(1)), float(m.group(2)), float(m.group(3)), source="usb")
        except Exception as e:
            with serial_lock:
                active_serial = None
            print(f"[SERIAL CHYBA] {e}", flush=True)
            time.sleep(5)


@app.after_request
def add_cors_headers(response):
    response.headers["Access-Control-Allow-Origin"] = "*"
    response.headers["Access-Control-Allow-Methods"] = "GET, POST, OPTIONS"
    response.headers["Access-Control-Allow-Headers"] = "Content-Type, Authorization"
    return response


@app.route("/health", methods=["GET"])
def health():
    return jsonify({"status": "ok", "simulator": SIMULATOR_ENABLED})


@app.route("/", methods=["GET"])
@app.route("/data", methods=["GET", "POST", "OPTIONS"])
@app.route("/api/data", methods=["GET", "POST", "OPTIONS"])
@app.route("/api/live", methods=["GET"])
def handle_data():
    if request.method == "OPTIONS":
        return make_response("", 200)

    if request.method == "POST":
        payload = request.get_json(silent=True) or {}
        try:
            co2 = int(payload.get("co2"))
            temp = float(payload.get("temperature", payload.get("temp", 0.0)))
            hum = float(payload.get("humidity", payload.get("hum", 0.0)))
            sensor_id = str(payload.get("sensor_id", "default")).strip() or "default"
        except (TypeError, ValueError):
            return jsonify({"error": "Neplatný formát měření (očekáváno co2, temperature, humidity)"}), 400

        if co2 <= 0:
            return jsonify({"error": "Hodnota CO2 musí být kladná"}), 400

        record_reading(co2=co2, temperature=temp, humidity=hum, sensor_id=sensor_id, source="http")
        return jsonify({"status": "ok"})

    with latest_lock:
        return jsonify(dict(latest_reading))


@app.route("/api/sensors", methods=["GET"])
def list_sensors():
    with db_lock:
        conn = get_db_connection()
        try:
            rows = conn.execute(
                """
                SELECT r.sensor_id, r.co2, r.temperature, r.humidity, r.created_at
                FROM readings r
                INNER JOIN (
                    SELECT sensor_id, MAX(id) AS max_id
                    FROM readings
                    GROUP BY sensor_id
                ) latest ON r.id = latest.max_id
                ORDER BY r.sensor_id ASC
                """
            ).fetchall()
            return jsonify([dict(r) for r in rows])
        finally:
            conn.close()


@app.route("/api/history/recent", methods=["GET"])
def history_recent():
    limit = min(max(request.args.get("limit", default=60, type=int), 1), 500)
    sensor_id = request.args.get("sensor_id", default="", type=str).strip()

    with db_lock:
        conn = get_db_connection()
        try:
            if sensor_id:
                rows = conn.execute(
                    "SELECT co2, temperature, humidity, created_at FROM readings "
                    "WHERE sensor_id = ? ORDER BY id DESC LIMIT ?",
                    (sensor_id, limit),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT co2, temperature, humidity, created_at FROM readings "
                    "ORDER BY id DESC LIMIT ?",
                    (limit,),
                ).fetchall()
            result = [
                {
                    "timestamp": r["created_at"],
                    "co2": r["co2"],
                    "temperature": round(r["temperature"], 1),
                    "humidity": round(r["humidity"], 1),
                }
                for r in reversed(rows)
            ]
            return jsonify(result)
        finally:
            conn.close()


@app.route("/api/history", methods=["GET"])
def history_aggregated():
    period = request.args.get("period", default="week", type=str).lower()
    now = datetime.datetime.now()
    year = request.args.get("year", default=now.year, type=int)
    month = request.args.get("month", default=now.month, type=int)
    sensor_id = request.args.get("sensor_id", default="", type=str).strip()

    sensor_clause = "AND sensor_id = ?" if sensor_id else ""
    params_extra = [sensor_id] if sensor_id else []

    with db_lock:
        conn = get_db_connection()
        try:
            points = []
            if period == "week":
                day_names = ["Po", "Út", "St", "Čt", "Pá", "So", "Ne"]
                start_date = (now - datetime.timedelta(days=6)).date()
                end_date = now.date()
                rows = conn.execute(
                    f"""
                    SELECT substr(created_at, 1, 10) AS day_str,
                           ROUND(AVG(co2)) AS avg_co2,
                           ROUND(AVG(temperature), 1) AS avg_temp,
                           ROUND(AVG(humidity), 1) AS avg_hum
                    FROM readings
                    WHERE substr(created_at, 1, 10) >= ? AND substr(created_at, 1, 10) <= ?
                    {sensor_clause}
                    GROUP BY day_str
                    """,
                    [start_date.isoformat(), end_date.isoformat(), *params_extra],
                ).fetchall()
                by_day = {r["day_str"]: r for r in rows}

                for i in range(6, -1, -1):
                    d = (now - datetime.timedelta(days=i)).date()
                    key = d.isoformat()
                    label = f"{day_names[d.weekday()]} {d.day}.{d.month}."
                    r = by_day.get(key)
                    points.append(
                        {
                            "timestamp": f"{key}T12:00:00",
                            "co2": int(r["avg_co2"]) if r else 0,
                            "temperature": float(r["avg_temp"]) if r else 0.0,
                            "humidity": float(r["avg_hum"]) if r else 0.0,
                            "label": label,
                        }
                    )

            elif period == "month":
                month = min(max(month, 1), 12)
                days_in_month = calendar.monthrange(year, month)[1]
                prefix = f"{year:04d}-{month:02d}"
                rows = conn.execute(
                    f"""
                    SELECT substr(created_at, 1, 10) AS day_str,
                           ROUND(AVG(co2)) AS avg_co2,
                           ROUND(AVG(temperature), 1) AS avg_temp,
                           ROUND(AVG(humidity), 1) AS avg_hum
                    FROM readings
                    WHERE substr(created_at, 1, 7) = ?
                    {sensor_clause}
                    GROUP BY day_str
                    """,
                    [prefix, *params_extra],
                ).fetchall()
                by_day = {r["day_str"]: r for r in rows}

                for day in range(1, days_in_month + 1):
                    key = f"{year:04d}-{month:02d}-{day:02d}"
                    r = by_day.get(key)
                    points.append(
                        {
                            "timestamp": f"{key}T12:00:00",
                            "co2": int(r["avg_co2"]) if r else 0,
                            "temperature": float(r["avg_temp"]) if r else 0.0,
                            "humidity": float(r["avg_hum"]) if r else 0.0,
                            "label": f"{day}.",
                        }
                    )

            else:
                month_names = ["Led", "Úno", "Bře", "Dub", "Kvě", "Čvn", "Čvc", "Srp", "Zář", "Říj", "Lis", "Pro"]
                prefix = f"{year:04d}"
                rows = conn.execute(
                    f"""
                    SELECT substr(created_at, 1, 7) AS ym_str,
                           ROUND(AVG(co2)) AS avg_co2,
                           ROUND(AVG(temperature), 1) AS avg_temp,
                           ROUND(AVG(humidity), 1) AS avg_hum
                    FROM readings
                    WHERE substr(created_at, 1, 4) = ?
                    {sensor_clause}
                    GROUP BY ym_str
                    """,
                    [prefix, *params_extra],
                ).fetchall()
                by_month = {r["ym_str"]: r for r in rows}

                for m in range(1, 13):
                    key = f"{year:04d}-{m:02d}"
                    r = by_month.get(key)
                    points.append(
                        {
                            "timestamp": f"{key}-15T12:00:00",
                            "co2": int(r["avg_co2"]) if r else 0,
                            "temperature": float(r["avg_temp"]) if r else 0.0,
                            "humidity": float(r["avg_hum"]) if r else 0.0,
                            "label": month_names[m - 1],
                        }
                    )

            has_real_data = any(p["co2"] > 0 for p in points)
            return jsonify({"hasData": has_real_data, "points": points})
        finally:
            conn.close()


@app.route("/api/settings", methods=["GET"])
def get_all_settings():
    return jsonify(load_settings())


@app.route("/api/settings/auth", methods=["GET", "POST", "OPTIONS"])
@app.route("/api/auth", methods=["GET"])
@app.route("/api/auth/update", methods=["POST", "OPTIONS"])
def handle_auth_settings():
    if request.method == "OPTIONS":
        return make_response("", 200)

    if request.method == "GET":
        settings = load_settings()
        return jsonify(settings.get("auth", DEFAULT_SETTINGS["auth"]))

    data = request.get_json(silent=True) or {}
    settings = load_settings()
    settings.setdefault("auth", DEFAULT_SETTINGS["auth"].copy())

    if "displayName" in data and str(data["displayName"]).strip():
        settings["auth"]["displayName"] = str(data["displayName"]).strip()
    if "username" in data and str(data["username"]).strip():
        settings["auth"]["username"] = str(data["username"]).strip()
    if "password" in data and str(data["password"]).strip():
        settings["auth"]["password"] = str(data["password"])

    ok = save_settings(settings)
    return jsonify({"success": ok, "auth": settings["auth"]}), (200 if ok else 500)


@app.route("/api/auth/login", methods=["POST", "OPTIONS"])
@app.route("/auth/login", methods=["POST", "OPTIONS"])
def handle_login():
    if request.method == "OPTIONS":
        return make_response("", 200)

    data = request.get_json(silent=True) or {}
    username = str(data.get("username", "")).strip()
    password = str(data.get("password", ""))

    settings = load_settings()
    auth = settings.get("auth", DEFAULT_SETTINGS["auth"])

    if username == auth.get("username") and password == auth.get("password"):
        return jsonify(
            {
                "success": True,
                "displayName": auth.get("displayName", "administrátor"),
                "username": username,
            }
        )
    return jsonify({"success": False, "error": "Nesprávné uživatelské jméno nebo heslo"}), 401


@app.route("/api/settings/wifi", methods=["GET", "POST", "OPTIONS"])
@app.route("/api/wifi", methods=["GET"])
@app.route("/api/wifi/save", methods=["POST", "OPTIONS"])
def handle_wifi_settings():
    if request.method == "OPTIONS":
        return make_response("", 200)

    if request.method == "GET":
        settings = load_settings()
        return jsonify(settings.get("wifi", DEFAULT_SETTINGS["wifi"]))

    data = request.get_json(silent=True) or {}
    settings = load_settings()
    settings.setdefault("wifi", DEFAULT_SETTINGS["wifi"].copy())

    if "activeSsid" in data:
        settings["wifi"]["activeSsid"] = data["activeSsid"]
    if "savedNetworks" in data and isinstance(data["savedNetworks"], list):
        settings["wifi"]["savedNetworks"] = data["savedNetworks"]

    ok = save_settings(settings)
    return jsonify({"success": ok, "wifi": settings["wifi"]}), (200 if ok else 500)


@app.route("/api/wifi/scan", methods=["GET"])
@app.route("/wifi/scan", methods=["GET"])
def handle_wifi_scan():
    settings = load_settings()
    saved = settings.get("wifi", {}).get("savedNetworks", [])
    results = [
        {
            "ssid": net.get("ssid", ""),
            "signalPercent": 90 if net.get("isActive") else 60,
            "isSecure": True,
        }
        for net in saved
        if net.get("ssid")
    ]
    return jsonify(results)


@app.route("/api/wifi/connect", methods=["POST", "OPTIONS"])
@app.route("/wifi/connect", methods=["POST", "OPTIONS"])
def handle_wifi_connect():
    if request.method == "OPTIONS":
        return make_response("", 200)

    data = request.get_json(silent=True) or {}
    ssid = str(data.get("ssid", "")).strip()
    password = str(data.get("password", "")).strip()
    if not ssid:
        return jsonify({"error": "Missing ssid"}), 400

    settings = load_settings()
    settings.setdefault("wifi", {})["activeSsid"] = ssid
    save_settings(settings)

    sent_serial = False
    with serial_lock:
        if active_serial and active_serial.is_open:
            try:
                active_serial.write(f"WIFI:{ssid}:{password}\n".encode("utf-8"))
                active_serial.flush()
                sent_serial = True
            except Exception:
                pass

    return jsonify({"success": True, "ssid": ssid, "forwardedToSerial": sent_serial})


@app.route("/api/wifi/disconnect", methods=["POST", "OPTIONS"])
@app.route("/wifi/disconnect", methods=["POST", "OPTIONS"])
def handle_wifi_disconnect():
    if request.method == "OPTIONS":
        return make_response("", 200)

    settings = load_settings()
    settings.setdefault("wifi", {})["activeSsid"] = None
    save_settings(settings)

    with serial_lock:
        if active_serial and active_serial.is_open:
            try:
                active_serial.write(b"WIFI:DISCONNECT\n")
                active_serial.flush()
            except Exception:
                pass

    return jsonify({"success": True, "disconnected": True})


def bootstrap():
    init_db()
    load_settings()
    if SIMULATOR_ENABLED:
        threading.Thread(target=simulator_worker, daemon=True).start()
    if SERIAL_PORT:
        threading.Thread(target=serial_worker, daemon=True).start()


bootstrap()

if __name__ == "__main__":
    port = int(os.environ.get("PORT", "5000"))
    print(f"[SERVER] Air Monitor backend běží na http://0.0.0.0:{port}", flush=True)
    app.run(host="0.0.0.0", port=port, threaded=True)
