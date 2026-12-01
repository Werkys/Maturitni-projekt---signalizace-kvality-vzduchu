# Nasazení systému Air Monitor v Dockeru

Tento balíček obsahuje kompletní serverovou část (Python API + SQLite databáze pro ukládání historie měření) i webovou aplikaci (Flutter Web přes Nginx).

## 1. Požadavky
- Nainstalovaný **Docker** a **Docker Compose** (Linux server, NAS, Raspberry Pi nebo Windows Docker Desktop).

## 2. Rychlé spuštění (zákazník / firma / lokální test)

1. Zkopírujte konfigurační soubor:
   ```bash
   cp .env.example .env
   ```
2. V souboru `.env` upravte případně porty nebo výchozí heslo správce:
   - `APP_PORT=8080` – adresa webového rozhraní (`http://<IP-SERVERU>:8080`)
   - `BACKEND_PORT=5000` – port API, kam posílají data senzory ESP8266 (`http://<IP-SERVERU>:5000/api/data`)
   - `SIMULATOR_ENABLED=true` – pokud chcete systém jen vyzkoušet bez připojeného fyzického čidla
3. Spusťte kontejnery:
   ```bash
   docker compose up -d --build
   ```
4. Otevřete prohlížeč na `http://localhost:8080` (nebo `http://<IP-SERVERU>:8080` z telefonu či jiného PC v síti).

## 3. Připojení čidel ESP8266
Senzory ESP8266 mohou posílat data metodou HTTP `POST` na kteroukoli z těchto adres:
- `http://<IP-SERVERU>:5000/api/data`
- nebo přes hlavní port aplikace `http://<IP-SERVERU>:8080/api/data`

Formát JSON:
```json
{"co2": 650, "temperature": 22.4, "humidity": 44.5}
```

## 4. Lokální testování s USB kabelem na Windows (`COM3`)
Docker Desktop na Windows nemá přímý přístup k portu `COM3`. Pokud chcete při lokálním testování posílat data z kabelu na `COM3` přímo do Dockeru:
1. Spusťte Docker (`docker compose up -d --build`).
2. Na Windows spusťte můstek na vedlejším portu, který bude automaticky přeposílat data do Docker backendu (`http://localhost:5000/api/data`):
   ```powershell
   py serial_bridge.py COM3 --http-port 8081
   ```

## 5. Trvalé uložení dat
Všechna měření (`air_monitor.db`) i změněné heslo správce (`app_settings.json`) jsou uloženy v Docker volume `air_monitor_data`. Při restartu nebo aktualizaci kontejnerů se data neztratí.
