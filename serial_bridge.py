#!/usr/bin/env python3
"""
Lokální můstek a server pro aplikaci Air Monitor.
Poskytuje HTTP rozhraní pro Flutter aplikaci:
- GET  /data                 - aktuální naměřené hodnoty z čidla
- GET  /api/wifi/scan        - reálné skenování Wi-Fi sítí přes ESP8266 i netsh na Windows
- POST /api/wifi/connect     - odeslání nových Wi-Fi údajů přímo do mikrokontroléru
- POST /api/wifi/disconnect  - odeslání příkazu k odpojení Wi-Fi do mikrokontroléru
- GET  /api/settings         - načtení kompletního trvalého nastavení (účet i sítě)
- GET  /api/settings/auth    - načtení přihlašovacích údajů správce
- POST /api/settings/auth    - trvalé uložení přihlašovacích údajů na server
- POST /api/auth/login       - ověření přihlašovacích údajů na serveru
- GET  /api/settings/wifi    - načtení uložených Wi-Fi konfigurací
- POST /api/settings/wifi    - trvalé uložení Wi-Fi konfigurací na server
- POST /api/serial/release   - dočasné uvolnění COM portu (např. pro upload z Arduino IDE)
- POST /api/serial/reconnect - opětovné připojení k sériovému portu
"""

import os
import sys
import time
import re
import json
import threading
import subprocess
from http.server import HTTPServer, BaseHTTPRequestHandler

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(line_buffering=True)

try:
    import serial
    import serial.tools.list_ports
except ImportError:
    serial = None

SETTINGS_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "app_settings.json")

DEFAULT_SETTINGS = {
    "auth": {
        "displayName": "administrátor",
        "username": "admin",
        "password": "admin"
    },
    "wifi": {
        "activeSsid": "jancik",
        "savedNetworks": [
            {
                "ssid": "jancik",
                "password": "••••••••",
                "savedAt": "2026-11-27T12:00:00.000Z",
                "isActive": True
            }
        ]
    }
}

settings_lock = threading.Lock()

def load_settings():
    with settings_lock:
        if os.path.exists(SETTINGS_FILE):
            try:
                with open(SETTINGS_FILE, "r", encoding="utf-8") as f:
                    data = json.load(f)
                    # Ověříme základní strukturu
                    if "auth" not in data:
                        data["auth"] = DEFAULT_SETTINGS["auth"]
                    if "wifi" not in data:
                        data["wifi"] = DEFAULT_SETTINGS["wifi"]
                    return data
            except Exception as e:
                print(f"[SETTINGS LOAD ERROR] {e}")
        # Pokud soubor neexistuje, inicializujeme výchozí
        try:
            with open(SETTINGS_FILE, "w", encoding="utf-8") as f:
                json.dump(DEFAULT_SETTINGS, f, ensure_ascii=False, indent=2)
            print(f"[SETTINGS INIT] Vytvořen výchozí soubor nastavení: {SETTINGS_FILE}")
        except Exception as e:
            print(f"[SETTINGS INIT ERROR] {e}")
        return DEFAULT_SETTINGS.copy()

def save_settings(data):
    with settings_lock:
        try:
            with open(SETTINGS_FILE, "w", encoding="utf-8") as f:
                json.dump(data, f, ensure_ascii=False, indent=2)
            print(f"[SETTINGS SAVED] Nastavení úspěšně perzistentně uloženo do {SETTINGS_FILE}")
            return True
        except Exception as e:
            print(f"[SETTINGS SAVE ERROR] {e}")
            return False

latest_reading = {
    "connected": False,
    "co2": None,
    "temperature": None,
    "humidity": None,
    "timestamp": None,
    "updated_at": None,
    "raw": "Čekání na data...",
    "error": None
}

esp_scanned_networks = {}
esp_scan_event = threading.Event()

serial_log_history = []
serial_log_lock = threading.Lock()

def log_serial_message(line_str: str):
    with serial_log_lock:
        serial_log_history.append({
            "timestamp": time.strftime("%H:%M:%S"),
            "text": line_str
        })
        if len(serial_log_history) > 300:
            serial_log_history.pop(0)

active_serial = None
serial_lock = threading.Lock()
serial_paused = False

def fetch_initial_reading():
    global latest_reading
    import urllib.request
    for url in ["http://100.118.214.116:5000/api/data", "http://192.168.68.128:5000/api/data"]:
        try:
            with urllib.request.urlopen(url, timeout=2.0) as resp:
                if resp.status == 200:
                    data = json.loads(resp.read().decode("utf-8"))
                    if "co2" in data and data["co2"]:
                        if latest_reading["co2"] is None:
                            latest_reading["co2"] = data["co2"]
                            latest_reading["temperature"] = data.get("temperature", 24.0)
                            latest_reading["humidity"] = data.get("humidity", 40.0)
                            latest_reading["timestamp"] = time.strftime("%Y-%m-%d %H:%M:%S")
                            latest_reading["updated_at"] = time.strftime("%H:%M:%S")
                            latest_reading["connected"] = True
                            print(f"[INIT] Načtena výchozí data ze serveru: CO2={latest_reading['co2']} ppm")
                            break
        except Exception:
            pass

def parse_line(line: str):
    global latest_reading, esp_scanned_networks, esp_scan_event
    line = line.strip()
    if not line:
        return
    
    # Uložíme zprávu do vyrovnávací paměti pro Sériový monitor a vypíšeme do konzole
    log_serial_message(line)
    print(f"[COM3] {line}")

    latest_reading["raw"] = line
    latest_reading["timestamp"] = time.strftime("%Y-%m-%d %H:%M:%S")
    latest_reading["updated_at"] = time.strftime("%H:%M:%S")

    # Kontrola Wi-Fi skenu z ESP8266
    if line.startswith("WIFI_NET:"):
        parts = line[9:].split("|")
        if len(parts) >= 3:
            net_ssid = parts[0].strip()
            if net_ssid:
                try:
                    pct = int(parts[1].strip())
                    is_sec = int(parts[2].strip()) != 0
                    esp_scanned_networks[net_ssid] = {
                        "ssid": net_ssid,
                        "signalPercent": pct,
                        "isSecure": is_sec
                    }
                except ValueError:
                    pass
        return

    if "[WIFI_SCAN_DONE]" in line:
        esp_scan_event.set()
        return

    if ("chyba" in line.lower() or "error" in line.lower()) and "server" not in line.lower():
        latest_reading["error"] = line
        return

    # Parsování měření CO2, teploty a vlhkosti (české i anglické názvy)
    m = re.search(r"CO2:\s*(\d+)\s*ppm.*?Tepl(?:ota|)?:\s*([\d\.]+)\s*C.*?Vlhk(?:ost|)?:\s*([\d\.]+)", line, re.IGNORECASE)
    if not m:
        m = re.search(r"CO2:\s*(\d+)\s*ppm.*?Temp:\s*([\d\.]+)\s*C.*?Hum:\s*([\d\.]+)", line, re.IGNORECASE)

    if m:
        latest_reading["co2"] = int(m.group(1))
        latest_reading["temperature"] = float(m.group(2))
        latest_reading["humidity"] = float(m.group(3))
        latest_reading["error"] = None
        print(f"[{latest_reading['timestamp']}] CO2={latest_reading['co2']} ppm | T={latest_reading['temperature']} °C | RH={latest_reading['humidity']} %")
        forward_to_remote_server(latest_reading["co2"], latest_reading["temperature"], latest_reading["humidity"])

last_forward_time = 0
FORWARD_TARGETS = [
    "http://localhost:5000/api/data",
    "http://100.118.214.116:5000/api/data",
    "http://192.168.68.128:5000/api/data",
]

def _forward_reading_thread(co2, temp, hum):
    import urllib.request
    payload = json.dumps({"co2": co2, "temperature": temp, "humidity": hum}).encode("utf-8")
    for url in FORWARD_TARGETS:
        try:
            req = urllib.request.Request(url, data=payload, headers={"Content-Type": "application/json"}, method="POST")
            with urllib.request.urlopen(req, timeout=1.5) as resp:
                if resp.status == 200:
                    continue
        except Exception:
            pass

def forward_to_remote_server(co2, temp, hum):
    global last_forward_time
    if time.time() - last_forward_time >= 4.0:
        last_forward_time = time.time()
        threading.Thread(target=_forward_reading_thread, args=(co2, temp, hum), daemon=True).start()

def send_serial_command(command: str) -> bool:
    global active_serial
    with serial_lock:
        if active_serial and active_serial.is_open:
            try:
                msg = (command.strip() + "\n").encode("utf-8")
                active_serial.write(msg)
                active_serial.flush()
                log_serial_message(f"> {command.strip()}")
                print(f"[SERIAL OUT] Odesláno: {command.strip()}")
                return True
            except Exception as e:
                print(f"[SERIAL OUT CHYBA] {e}")
                return False
        else:
            print("[SERIAL OUT CHYBA] Port není otevřen.")
            return False

def scan_real_wifi():
    """Kombinované reálné skenování přes ESP8266 hardware a Windows netsh"""
    global esp_scanned_networks, esp_scan_event
    esp_scanned_networks.clear()
    esp_scan_event.clear()

    # 1. Požádáme hardware ESP8266 o skenování jeho vlastní 2.4 GHz anténou
    has_serial = send_serial_command("WIFI:SCAN")

    # 2. Paralelně spustíme i Windows systémový sken přes netsh
    netsh_networks = {}
    try:
        out = subprocess.check_output(
            ["netsh", "wlan", "show", "networks", "mode=bssid"],
            shell=True,
            timeout=8
        ).decode("cp1250", errors="ignore")

        lines = out.split("\n")
        current_ssid = None
        current_secure = True

        for raw_line in lines:
            line = raw_line.strip()
            if line.startswith("SSID ") and ":" in line:
                parts = line.split(":", 1)
                ssid = parts[1].strip()
                if ssid:
                    current_ssid = ssid
                    current_secure = True
                else:
                    current_ssid = None
            elif current_ssid:
                if line.startswith("Authentication") and ":" in line:
                    auth = line.split(":", 1)[1].strip().lower()
                    if "open" in auth:
                        current_secure = False
                elif line.startswith("Signal") and ":" in line:
                    sig_str = line.split(":", 1)[1].replace("%", "").strip()
                    try:
                        sig = int(sig_str)
                    except ValueError:
                        sig = 50
                    existing = netsh_networks.get(current_ssid, {}).get("signalPercent", 0)
                    if sig > existing:
                        netsh_networks[current_ssid] = {
                            "ssid": current_ssid,
                            "signalPercent": sig,
                            "isSecure": current_secure
                        }
    except Exception as e:
        print(f"[SCAN CHYBA netsh] {e}")

    # Pokud ESP provádí sken, počkáme maximálně 2 sekundy na dokončení
    if has_serial:
        esp_scan_event.wait(timeout=2.0)

    # 3. Sloučení nalezených sítí (z ESP8266 i Windows adaptéru)
    merged = {}
    for ssid, item in netsh_networks.items():
        merged[ssid] = item

    for ssid, item in esp_scanned_networks.items():
        if ssid in merged:
            merged[ssid]["signalPercent"] = max(merged[ssid]["signalPercent"], item["signalPercent"])
        else:
            merged[ssid] = item

    results = list(merged.values())
    results.sort(key=lambda x: x["signalPercent"], reverse=True)
    print(f"[WIFI SCAN] Celkem nalezeno {len(results)} unikátních sítí v dosahu.")
    return results

def serial_worker(port_name="COM3", baud=115200):
    global latest_reading, active_serial, serial_paused
    if not serial:
        print("Knihovna pyserial není nainstalována. Spusťte: pip install pyserial")
        return

    while True:
        if serial_paused:
            time.sleep(1)
            continue

        try:
            print(f"Připojování k sériovému portu {port_name} ({baud} Bd)...")
            ser = serial.Serial(port_name, baud, timeout=2)
            with serial_lock:
                active_serial = ser
            latest_reading["connected"] = True
            print(f"[OK] Sériový port {port_name} úspěšně připojen a připraven k obousměrné komunikaci.")

            # Automatická synchronizace aktivní Wi-Fi sítě z nastavení do mikrokontroléru
            try:
                time.sleep(1.5)
                settings = load_settings()
                act_ssid = settings.get("wifi", {}).get("activeSsid")
                if act_ssid:
                    act_pass = ""
                    for net in settings.get("wifi", {}).get("savedNetworks", []):
                        if net.get("ssid") == act_ssid:
                            act_pass = net.get("password", "")
                            break
                    send_serial_command(f"WIFI:{act_ssid}:{act_pass}")
                    print(f"[WIFI AUTO-SYNC] Odeslána aktivní síť do mikrokontroléru: {act_ssid}")
            except Exception as e:
                print(f"[WIFI AUTO-SYNC CHYBA] {e}")
            
            while ser.is_open and not serial_paused:
                line = ser.readline().decode("utf-8", errors="ignore")
                if line:
                    parse_line(line)
        except Exception as e:
            with serial_lock:
                active_serial = None
            latest_reading["connected"] = False
            latest_reading["error"] = str(e)
            time.sleep(3)

TERMINAL_HTML = """<!DOCTYPE html>
<html lang="cs">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Air Monitor – Sériový monitor COM3</title>
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
  body { background: #121212; color: #e0e0e0; display: flex; flex-direction: column; height: 100vh; overflow: hidden; }
  header { background: #0087CD; color: white; padding: 12px 20px; display: flex; justify-content: space-between; align-items: center; }
  header h1 { font-size: 16px; font-weight: 700; letter-spacing: 0.5px; text-transform: uppercase; }
  .badge { background: #004d73; padding: 4px 10px; font-size: 12px; font-weight: bold; border-radius: 2px; }
  .badge.online { background: #107c41; }
  .badge.offline { background: #a80000; }
  #controls { background: #1e1e1e; padding: 10px 20px; display: flex; gap: 10px; align-items: center; border-bottom: 1px solid #333; flex-wrap: wrap; }
  button { background: #2d2d2d; color: #fff; border: 1px solid #444; padding: 7px 14px; font-size: 13px; cursor: pointer; border-radius: 0; font-weight: 500; }
  button:hover { background: #3d3d3d; }
  button.primary { background: #0087CD; border-color: #0087CD; font-weight: bold; }
  button.primary:hover { background: #006da5; }
  #terminal { flex: 1; background: #0c0c0c; color: #4af626; font-family: "Consolas", "Courier New", monospace; font-size: 14px; line-height: 1.5; padding: 16px; overflow-y: auto; white-space: pre-wrap; word-break: break-all; }
  .log-line { margin-bottom: 3px; }
  .log-time { color: #777; margin-right: 8px; font-size: 12px; }
  .log-err { color: #ff5555; font-weight: bold; }
  .log-ok { color: #55ff55; }
  .log-co2 { color: #ffff55; }
  .log-cmd { color: #55ffff; font-weight: bold; }
  #input-bar { background: #1e1e1e; padding: 12px 20px; display: flex; gap: 10px; border-top: 1px solid #333; }
  #input-bar input { flex: 1; background: #0c0c0c; border: 1px solid #444; color: #fff; padding: 8px 12px; font-size: 14px; font-family: "Consolas", monospace; border-radius: 0; }
  #input-bar input:focus { outline: none; border-color: #0087CD; }
  label { font-size: 13px; color: #aaa; display: flex; align-items: center; gap: 6px; cursor: pointer; user-select: none; }
</style>
</head>
<body>
<header>
  <h1>Air Monitor – Sériový monitor & můstek COM3</h1>
  <div id="statusBadge" class="badge online">PŘIPOJENO • 115200 Bd</div>
</header>
<div id="controls">
  <button class="primary" onclick="sendCommand('c')">⚡ Provést kalibraci (c)</button>
  <button onclick="sendCommand('WIFI:SCAN')">🔍 Skenovat Wi-Fi</button>
  <button onclick="sendCommand('WIFI:DISCONNECT')">❌ Odpojit Wi-Fi</button>
  <button onclick="clearTerminal()">🗑️ Vymazat okno</button>
  <label><input type="checkbox" id="autoscroll" checked> Automatické posouvání</label>
</div>
<div id="terminal"></div>
<div id="input-bar">
  <input type="text" id="cmdInput" placeholder="Zadejte příkaz (např. 'c' pro kalibraci senzoru)..." onkeydown="if(event.key==='Enter') sendInput();">
  <button class="primary" onclick="sendInput()">Odeslat</button>
</div>
<script>
  let lastIndex = 0;
  const terminal = document.getElementById('terminal');
  const autoscroll = document.getElementById('autoscroll');
  const cmdInput = document.getElementById('cmdInput');
  const statusBadge = document.getElementById('statusBadge');

  function clearTerminal() {
    terminal.innerHTML = '';
    lastIndex = 0;
  }

  function appendLine(time, text) {
    const div = document.createElement('div');
    div.className = 'log-line';
    let colorClass = '';
    if (text.startsWith('>')) colorClass = 'log-cmd';
    else if (text.includes('CHYBA') || text.includes('error')) colorClass = 'log-err';
    else if (text.includes('[OK]')) colorClass = 'log-ok';
    else if (text.includes('CO2:')) colorClass = 'log-co2';
    
    div.innerHTML = '<span class="log-time">[' + time + ']</span><span class="' + colorClass + '">' + escapeHtml(text) + '</span>';
    terminal.appendChild(div);
    if (autoscroll.checked) {
      terminal.scrollTop = terminal.scrollHeight;
    }
  }

  function escapeHtml(str) {
    return str.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  }

  async function fetchLog() {
    try {
      const res = await fetch('/api/serial/log');
      if (res.ok) {
        const data = await res.json();
        statusBadge.className = 'badge ' + (data.connected ? 'online' : 'offline');
        statusBadge.innerText = data.connected ? 'PŘIPOJENO • 115200 Bd' : 'ODPOJENO';
        const lines = data.lines || [];
        if (lines.length > lastIndex) {
          for (let i = lastIndex; i < lines.length; i++) {
            appendLine(lines[i].timestamp, lines[i].text);
          }
          lastIndex = lines.length;
        }
      }
    } catch(e) {}
  }

  async function sendCommand(cmd) {
    if (!cmd) return;
    try {
      await fetch('/api/serial/send', {
        method: 'POST',
        headers: {'Content-Type': 'application/json'},
        body: JSON.stringify({command: cmd})
      });
    } catch (e) {
      appendLine(new Date().toTimeString().split(' ')[0], '[CHYBA] Selhalo odeslani: ' + e);
    }
  }

  function sendInput() {
    const val = cmdInput.value.trim();
    if (val) {
      sendCommand(val);
      cmdInput.value = '';
    }
  }

  setInterval(fetchLog, 750);
  fetchLog();
</script>
</body>
</html>
"""

class BridgeRequestHandler(BaseHTTPRequestHandler):
    def _send_cors(self, code=200, content_type="application/json; charset=utf-8"):
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, Authorization")
        self.end_headers()

    def do_OPTIONS(self):
        self._send_cors(200)

    def do_GET(self):
        path = self.path.split("?")[0].rstrip("/")
        if path in ["", "/data", "/api/live"]:
            self._send_cors(200)
            self.wfile.write(json.dumps(latest_reading, ensure_ascii=False).encode("utf-8"))
        elif path in ["/terminal", "/monitor", "/serial"]:
            self._send_cors(200, content_type="text/html; charset=utf-8")
            self.wfile.write(TERMINAL_HTML.encode("utf-8"))
        elif path in ["/api/serial/log", "/serial/log"]:
            with serial_log_lock:
                logs = list(serial_log_history)
            self._send_cors(200)
            self.wfile.write(json.dumps({
                "connected": latest_reading.get("connected", False),
                "lines": logs
            }, ensure_ascii=False).encode("utf-8"))
        elif path in ["/api/wifi/scan", "/wifi/scan"]:
            networks = scan_real_wifi()
            self._send_cors(200)
            self.wfile.write(json.dumps(networks, ensure_ascii=False).encode("utf-8"))
        elif path in ["/api/settings", "/settings"]:
            settings = load_settings()
            self._send_cors(200)
            self.wfile.write(json.dumps(settings, ensure_ascii=False).encode("utf-8"))
        elif path in ["/api/settings/auth", "/api/auth"]:
            settings = load_settings()
            self._send_cors(200)
            self.wfile.write(json.dumps(settings.get("auth", DEFAULT_SETTINGS["auth"]), ensure_ascii=False).encode("utf-8"))
        elif path in ["/api/settings/wifi", "/api/wifi"]:
            settings = load_settings()
            self._send_cors(200)
            self.wfile.write(json.dumps(settings.get("wifi", DEFAULT_SETTINGS["wifi"]), ensure_ascii=False).encode("utf-8"))
        else:
            self._send_cors(404)
            self.wfile.write(b'{"error": "Not Found"}')

    def do_POST(self):
        path = self.path.split("?")[0].rstrip("/")
        content_length = int(self.headers.get("Content-Length", 0))
        post_data = self.rfile.read(content_length).decode("utf-8", errors="ignore") if content_length > 0 else ""

        # 1. Trvalé uložení přihlašovacích údajů účtu na server
        if path in ["/api/settings/auth", "/api/auth/update"]:
            try:
                data = json.loads(post_data) if post_data else {}
                settings = load_settings()
                if "auth" not in settings:
                    settings["auth"] = DEFAULT_SETTINGS["auth"].copy()

                if "displayName" in data and str(data["displayName"]).strip():
                    settings["auth"]["displayName"] = str(data["displayName"]).strip()
                if "username" in data and str(data["username"]).strip():
                    settings["auth"]["username"] = str(data["username"]).strip()
                if "password" in data and str(data["password"]).strip():
                    settings["auth"]["password"] = str(data["password"])

                ok = save_settings(settings)
                self._send_cors(200 if ok else 500)
                self.wfile.write(json.dumps({"success": ok, "auth": settings["auth"]}, ensure_ascii=False).encode("utf-8"))
            except Exception as e:
                self._send_cors(400)
                self.wfile.write(json.dumps({"error": str(e)}).encode("utf-8"))

        # 2. Ověření přihlášení správce na serveru
        elif path in ["/api/auth/login", "/auth/login"]:
            try:
                data = json.loads(post_data) if post_data else {}
                username = str(data.get("username", "")).strip()
                password = str(data.get("password", ""))

                settings = load_settings()
                auth = settings.get("auth", DEFAULT_SETTINGS["auth"])

                if username == auth.get("username") and password == auth.get("password"):
                    self._send_cors(200)
                    self.wfile.write(json.dumps({
                        "success": True,
                        "displayName": auth.get("displayName", "administrátor"),
                        "username": username
                    }, ensure_ascii=False).encode("utf-8"))
                else:
                    self._send_cors(401)
                    self.wfile.write(json.dumps({
                        "success": False,
                        "error": "Nesprávné uživatelské jméno nebo heslo"
                    }, ensure_ascii=False).encode("utf-8"))
            except Exception as e:
                self._send_cors(400)
                self.wfile.write(json.dumps({"error": str(e)}).encode("utf-8"))

        # 3. Trvalé uložení konfigurace Wi-Fi na server
        elif path in ["/api/settings/wifi", "/api/wifi/save"]:
            try:
                data = json.loads(post_data) if post_data else {}
                settings = load_settings()
                if "wifi" not in settings:
                    settings["wifi"] = DEFAULT_SETTINGS["wifi"].copy()

                if "activeSsid" in data:
                    settings["wifi"]["activeSsid"] = data["activeSsid"]
                if "savedNetworks" in data and isinstance(data["savedNetworks"], list):
                    settings["wifi"]["savedNetworks"] = data["savedNetworks"]

                ok = save_settings(settings)
                self._send_cors(200 if ok else 500)
                self.wfile.write(json.dumps({"success": ok, "wifi": settings["wifi"]}, ensure_ascii=False).encode("utf-8"))
            except Exception as e:
                self._send_cors(400)
                self.wfile.write(json.dumps({"error": str(e)}).encode("utf-8"))

        # 4. Připojení k Wi-Fi síti přes hardware
        elif path in ["/api/wifi/connect", "/wifi/connect"]:
            try:
                data = json.loads(post_data) if post_data else {}
                ssid = data.get("ssid", "").strip()
                password = data.get("password", "").strip()
                if not ssid:
                    self._send_cors(400)
                    self.wfile.write(b'{"error": "Missing ssid"}')
                    return

                # Aktualizujeme aktivní síť v perzistentním nastavení
                settings = load_settings()
                settings.setdefault("wifi", {})["activeSsid"] = ssid
                save_settings(settings)

                # Odešleme sériový příkaz do mikrokontroléru
                cmd = f"WIFI:{ssid}:{password}"
                ok = send_serial_command(cmd)
                self._send_cors(200)
                self.wfile.write(json.dumps({"success": ok, "ssid": ssid}, ensure_ascii=False).encode("utf-8"))
            except Exception as e:
                self._send_cors(500)
                self.wfile.write(json.dumps({"error": str(e)}).encode("utf-8"))

        # 5. Odpojení od Wi-Fi sítě přes hardware
        elif path in ["/api/wifi/disconnect", "/wifi/disconnect"]:
            settings = load_settings()
            settings.setdefault("wifi", {})["activeSsid"] = None
            save_settings(settings)

            ok = send_serial_command("WIFI:DISCONNECT")
            self._send_cors(200)
            self.wfile.write(json.dumps({"success": ok, "disconnected": True}).encode("utf-8"))

        # 6. Přijetí naměřených dat z ESP8266 přes Wi-Fi
        elif path in ["/data", "/api/data"]:
            try:
                data = json.loads(post_data) if post_data else {}
                if "co2" in data and data["co2"]:
                    latest_reading["co2"] = int(data["co2"])
                    latest_reading["temperature"] = float(data.get("temperature", data.get("temp", 0)))
                    latest_reading["humidity"] = float(data.get("humidity", data.get("hum", 0)))
                    latest_reading["timestamp"] = time.strftime("%Y-%m-%d %H:%M:%S")
                    latest_reading["updated_at"] = time.strftime("%H:%M:%S")
                    latest_reading["connected"] = True
                    latest_reading["error"] = None
                    print(f"[WIFI IN] CO2={latest_reading['co2']} ppm | T={latest_reading['temperature']} °C | RH={latest_reading['humidity']} %")
                    forward_to_remote_server(latest_reading["co2"], latest_reading["temperature"], latest_reading["humidity"])
                self._send_cors(200)
                self.wfile.write(b'{"status": "ok"}')
            except Exception as e:
                self._send_cors(400)
                self.wfile.write(json.dumps({"error": str(e)}).encode("utf-8"))

        # 7. Kalibrace senzoru na čerstvý vzduch (420 ppm)
        elif path in ["/api/calibrate", "/calibrate"]:
            ok = send_serial_command("c")
            self._send_cors(200 if ok else 500)
            self.wfile.write(json.dumps({
                "success": ok,
                "message": "Prikaz kalibrace na 420 ppm byl odeslan do senzoru" if ok else "Chyba komunikace se senzorem"
            }, ensure_ascii=False).encode("utf-8"))

        # 8. Odeslání libovolného příkazu na sériový port COM3 (z webového monitoru)
        elif path in ["/api/serial/send", "/serial/send"]:
            try:
                data = json.loads(post_data) if post_data else {}
                cmd = data.get("command", data.get("cmd", data.get("text", ""))).strip()
                if not cmd and post_data and not post_data.startswith("{"):
                    cmd = post_data.strip()
                ok = send_serial_command(cmd) if cmd else False
                self._send_cors(200 if ok else 400)
                self.wfile.write(json.dumps({"success": ok, "command": cmd}, ensure_ascii=False).encode("utf-8"))
            except Exception as e:
                self._send_cors(400)
                self.wfile.write(json.dumps({"error": str(e)}).encode("utf-8"))

        # 9. Uvolnění / opětovné připojení sériového portu (např. při nahrávání v Arduino IDE)
        elif path in ["/api/serial/release", "/serial/release"]:
            global serial_paused, active_serial
            with serial_lock:
                serial_paused = True
                if active_serial and active_serial.is_open:
                    try:
                        active_serial.close()
                    except Exception:
                        pass
                    active_serial = None
            print("[SERIAL] Sériový port COM3 uvolněn pro Arduino IDE.")
            self._send_cors(200)
            self.wfile.write(b'{"success": true, "message": "COM port uvolnen"}')

        elif path in ["/api/serial/reconnect", "/serial/reconnect"]:
            with serial_lock:
                serial_paused = False
            print("[SERIAL] Obnovuji připojení k sériovému portu COM3.")
            self._send_cors(200)
            self.wfile.write(b'{"success": true, "message": "COM port se znovu pripojuje"}')

        else:
            self._send_cors(404)
            self.wfile.write(b'{"error": "Not Found"}')

    def log_message(self, format, *args):
        return

def stdin_listener():
    """Umožňuje psát příkazy z terminálu (stejně jako v Arduino Serial Monitoru)"""
    try:
        while True:
            line = sys.stdin.readline()
            if not line:
                break
            cmd = line.strip()
            if cmd:
                send_serial_command(cmd)
    except Exception:
        pass

def run_server(port=8080):
    server = HTTPServer(("0.0.0.0", port), BridgeRequestHandler)
    print(f"Lokální HTTP server běží na http://localhost:{port}")
    print(f"Sériový monitor je dostupný ve webovém prohlížeči na: http://localhost:{port}/terminal")
    print("Můžete také psát příkazy (např. 'c' pro kalibraci) přímo sem do tohoto okna terminálu.")
    server.serve_forever()

if __name__ == "__main__":
    import argparse

    parser = argparse.ArgumentParser(description="Lokální můstek pro COM3 a Air Monitor")
    parser.add_argument("serial_port", nargs="?", default="COM3", help="Sériový port (výchozí COM3)")
    parser.add_argument("--http-port", type=int, default=8080, help="HTTP port můstku (výchozí 8080)")
    parser.add_argument("--target", action="append", default=[], help="Další cílová URL pro přeposílání dat")
    args = parser.parse_args()

    if args.target:
        FORWARD_TARGETS = list(args.target) + FORWARD_TARGETS

    port_arg = args.serial_port
    
    # Načtení a případná inicializace nastavení ze souboru
    load_settings()

    # Načtení posledních známých dat ze serveru pro okamžitý start
    threading.Thread(target=fetch_initial_reading, daemon=True).start()

    # Posluchač klávesnice v okně terminálu
    threading.Thread(target=stdin_listener, daemon=True).start()

    t = threading.Thread(target=serial_worker, args=(port_arg,), daemon=True)
    t.start()
    try:
        run_server(args.http_port)
    except KeyboardInterrupt:
        print("\nUkončeno.")
