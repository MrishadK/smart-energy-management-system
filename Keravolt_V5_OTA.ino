// Keravolt Home Continuous v5 -- ESP32 Arduino core 3.x, classic ESP32
// Wi-Fi OTA after one USB upload with a dual-OTA partition layout. No deep/light sleep.
// Preserve existing REST schema, MQTT topics and BLE wire protocol.
// Libraries: NimBLE-Arduino (v2.x), ArduinoJson, PZEM004Tv30, PubSubClient
#define ENABLE_BLE 1 // Set to 0 to disable BLE completely and test WiFi/Cloud only

#include <Arduino.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include <ArduinoJson.h>
#include <PZEM004Tv30.h>
#include <PubSubClient.h>
#if ENABLE_BLE
#include <NimBLEDevice.h>
#endif
#include <algorithm>
#include <math.h>
#include <atomic>
#include <Preferences.h>
#include <ArduinoOTA.h>
#include <esp_ota_ops.h>

// Credentials & endpoints
const char* ssids[] = {"YOUR_WIFI_SSID_1", "YOUR_WIFI_SSID_2"};
const char* passwords[] = {"YOUR_WIFI_PASS_1", "YOUR_WIFI_PASS_2"};
const char* supabaseUrlConfig = "https://bhnvknbfimtalosfczcf.supabase.co/rest/v1/device_config?device_id=eq.ESP32_MAIN_GATEWAY&select=*";
const char* supabaseUrlTelemetry = "https://bhnvknbfimtalosfczcf.supabase.co/rest/v1/telemetry_data";
const char* supabaseKey = "sb_publishable_mawijktJzll6vYXXxFQcoA_dvUapj30";
const char* deviceJWT = "";
const char* mqtt_server = "YOUR_MQTT_BROKER_HOST";
const char* mqtt_user = "YOUR_MQTT_USERNAME";
const char* mqtt_password = "YOUR_MQTT_PASSWORD";
const char* mqtt_topic = "keravolt/live";
const char* deviceID = "ESP32_MAIN_GATEWAY";

// Hardware & sensor flags
constexpr bool AUTO_HARDWARE_COMMISSIONED = false;
constexpr bool SOLAR_V_SENSOR_CONNECTED = true;
constexpr bool BATTERY_V_SENSOR_CONNECTED = true;
// One-point correction in actual battery volts (after the voltage divider multiplier).
// Set to multimeter voltage minus the uncorrected Keravolt reading.
constexpr float BATTERY_VOLTAGE_OFFSET_V = 0.20f;
constexpr float SOLAR_VOLTAGE_OFFSET_V = 0.0f;
// Keep existing in-app voltage multiplier calibration. Disable if using local two-point calibration.
constexpr bool USE_CLOUD_VOLTAGE_CALIBRATION = true;
constexpr float BATTERY_MULTIPLIER = 6.6f, SOLAR_MULTIPLIER = 16.0f;
constexpr float ACS_ZERO_V = 1.25f, ACS_V_PER_A = 0.033f;
constexpr float ACS_DIRECTION = 1.0f; // -1 if the sensor is installed in reverse
constexpr float CURRENT_DEADBAND_A = 0.15f; // below this absolute accuracy dominates
constexpr bool RELAY_ACTIVE_LOW = true; // BC547 inversion; confirm with mains disconnected
constexpr bool SERIAL_CAL_DIAGNOSTICS = true;
constexpr uint32_t SAMPLE_MS = 1000;
constexpr uint32_t ENERGY_SAVE_MS = 300000;
constexpr uint32_t MAX_SAMPLE_GAP_MS = 3000;
constexpr bool CURRENT_SENSOR_CONNECTED = true;
constexpr bool PZEM_CONNECTED = true;
constexpr bool ENABLE_EXTRA_DB_FIELDS = false;
constexpr bool SENSOR_ON_SOLAR_SIDE = true;
constexpr bool USE_CLOUD_CURRENT_CALIBRATION = true;
constexpr float NEGATIVE_NOISE_TOLERANCE_A = 0.50f;
constexpr char OTA_HOSTNAME[] = "keravolt-gateway";
constexpr char OTA_PASSWORD[] = "YOUR_OTA_PASSWORD";
constexpr uint16_t OTA_PORT = 3232;
constexpr char FW_VERSION[] = "5.0";
std::atomic<bool> otaUpdating{false};
bool otaAvailable = false;
bool otaStarted = false;

// Thresholds & ratings
constexpr float AUTO_LOW_V = 12.0f, AUTO_HIGH_V = 13.5f;
constexpr uint32_t AUTO_DWELL_MS = 120000, AUTO_HOLD_MS = 600000;
constexpr bool AUTO_CHARGER_RELAY_ON = true;
constexpr float PANEL_RATED_W = 360.0f;
constexpr float BATTERY_AH = 100.0f;
constexpr float BATTERY_NOMINAL_V = 12.0f;
constexpr float CURRENT_LIMIT_A = 30.0f;

// Intervals
constexpr uint32_t TELEMETRY_INTERVAL_MS = 10000;
constexpr uint32_t CONFIG_INTERVAL_MS    = 5000;
constexpr uint32_t MQTT_PUBLISH_MS       = 2000;

// BLE
const char* BLE_CONTROL_KEY = "YOUR_16CHAR_KEY!";
const char* SERVICE_UUID    = "a9e10000-4b65-7261-766f-6c7400000001";
const char* TELEMETRY_UUID  = "a9e10001-4b65-7261-766f-6c7400000001";
const char* CONTROL_UUID    = "a9e10002-4b65-7261-766f-6c7400000001";

// Pins
constexpr int PIN_SOLAR_VOLTAGE = 35, PIN_BATTERY_VOLTAGE = 34, PIN_CURRENT_SENSOR = 32;
constexpr int PIN_GRID_RELAY = 4, PIN_WIFI_LED = 2, PZEM_RX_PIN = 16, PZEM_TX_PIN = 17;

HardwareSerial pzemSerial(2);
PZEM004Tv30 pzem(pzemSerial, PZEM_RX_PIN, PZEM_TX_PIN);
WiFiClientSecure mqttTLS;
PubSubClient mqttClient(mqttTLS);

#if ENABLE_BLE
NimBLECharacteristic* bleTelemetry = nullptr;
std::atomic<bool> bleConnected{false}, restartAdvertising{false};
#endif
std::atomic<int> bleRequest{-1};
SemaphoreHandle_t dataLock;

struct Calibration {
  float solar = SOLAR_MULTIPLIER, battery = BATTERY_MULTIPLIER, offset = ACS_ZERO_V, sensitivity = ACS_V_PER_A;
  bool relay = false;
};

struct Reading {
  float sv = NAN, bv = NAN, sc = NAN, bc = NAN, sp = NAN, bp = NAN;
  float gv = NAN, gc = NAN, gp = NAN, gf = NAN, energy = NAN, pf = NAN;
  double solarSessionKWh = 0, gridSessionKWh = 0;
  double solarLifetimeKWh = 0, gridLifetimeKWh = 0;
  float solarPeakW = 0, gridPeakW = 0;
  float solarAvgW = NAN, gridAvgW = NAN;
  float solarAdcV = NAN, batteryAdcV = NAN, currentAdcV = NAN;
  uint32_t batterySpreadMv = 0, solarSpreadMv = 0, currentSpreadMv = 0;
  bool batteryNoisy = false, solarNoisy = false, currentNoisy = false;
  bool currentValid = false, autoMode = false, autoReady = false, relay = false;
  int autoProposal = -1;
  uint32_t seq = 0, sampledAt = 0;
};

Calibration calibration;
Reading reading;
uint32_t bootId;
Preferences energyPrefs;
bool energyPrefsReady = false;
double savedSolarKWh = 0, savedGridKWh = 0;
std::atomic<uint32_t> bleCommandEpoch{0};
std::atomic<bool> cloudUploadOK{false}, cloudConfigOK{false}, mqttOnline{false};
std::atomic<uint32_t> lastUploadMs{0};

// Averages over the most recent 60 sample slots, excluding invalid readings.
struct RollingPower {
  float values[60] = {};
  bool valid[60] = {};
  unsigned index = 0, count = 0;
  double sum = 0;
  float add(float value) {
    if (valid[index]) { sum -= values[index]; --count; }
    valid[index] = isfinite(value);
    if (valid[index]) { values[index] = value; sum += value; ++count; }
    index = (index + 1) % 60;
    return count ? float(sum / count) : NAN;
  }
};

// watts * milliseconds / 3.6e9 = kWh; never integrate across invalid samples or long gaps.
double integrateKWh(float a, float b, uint32_t dt) {
  if (!isfinite(a) || !isfinite(b) || a < 0 || b < 0 || !dt || dt > MAX_SAMPLE_GAP_MS) return 0;
  return (double(a) + double(b)) * 0.5 * double(dt) / 3600000000.0;
}
int relayLevel(bool active) { return active == RELAY_ACTIVE_LOW ? LOW : HIGH; }

bool autoMode = false, localOverride = false, cloudSeen = false;
String lastCloudRevision;
bool lastCloudRelay = false, lastCloudAuto = false;
uint32_t lastRelayChange = 0, candidateSince = 0;
int candidate = -1;

void applyRelayLocked(bool target) {
  if (calibration.relay != target) {
    digitalWrite(PIN_GRID_RELAY, relayLevel(target));
    calibration.relay = target;
    lastRelayChange = millis();
  }
  reading.relay = target;
}

void selectModeLocked(int cmd) {
  autoMode = (cmd == 2);
  candidate = -1;
  if (cmd == 0 || cmd == 1) applyRelayLocked(cmd == 1);
  reading.autoMode = autoMode;
}

#if ENABLE_BLE
class ControlCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* ch, NimBLEConnInfo&) override {
    auto v = ch->getValue();
    if (otaUpdating.load() || v.size() != 17 || memcmp(v.data(), BLE_CONTROL_KEY, 16) != 0) return;
    char cmd = static_cast<char>(v.data()[16]);
    if (cmd >= '0' && cmd <= '2') { bleCommandEpoch.fetch_add(1); bleRequest.store(cmd - '0'); }
  }
};

class ServerCallbacks : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer*, NimBLEConnInfo&) override { bleConnected = true; }
  void onDisconnect(NimBLEServer*, NimBLEConnInfo&, int) override {
    bleConnected = false;
    restartAdvertising = true;
  }
};

void setupBLE() {
  NimBLEDevice::init("Keravolt_Gateway");
  NimBLEDevice::setMTU(247);
  NimBLEDevice::setSecurityAuth(true, false, true);
  NimBLEDevice::setSecurityIOCap(BLE_HS_IO_NO_INPUT_OUTPUT);

  NimBLEServer* server = NimBLEDevice::createServer();
  server->setCallbacks(new ServerCallbacks());

  NimBLEService* service = server->createService(SERVICE_UUID);
  bleTelemetry = service->createCharacteristic(TELEMETRY_UUID, NIMBLE_PROPERTY::NOTIFY);
  NimBLECharacteristic* control = service->createCharacteristic(
      CONTROL_UUID, NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_ENC);
  control->setCallbacks(new ControlCallbacks());
  service->start();

  NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
  adv->enableScanResponse(true);
  adv->addServiceUUID(SERVICE_UUID);
  adv->setName("Keravolt_Gateway");
  adv->start();
}
#endif

// ADC1 calibrated millivolts. Do not discard a usable central estimate merely
// because inverter ripple makes the outer samples noisy. Reject clipping or an
// excessively dispersed central population, and expose quality diagnostics.
float adcVoltage(int pin, uint32_t& spreadMv, bool& noisy) {
  constexpr int MAX_N = 81;
  const int n = pin == PIN_BATTERY_VOLTAGE ? 81 : 41;
  uint32_t v[MAX_N];
  for (int i = 0; i < 4; ++i) { analogReadMilliVolts(pin); delay(2); }
  for (int i = 0; i < n; ++i) {
    v[i] = analogReadMilliVolts(pin);
    delay(2);
  }
  std::sort(v, v + n);
  const int mid = n / 2;
  const uint32_t median = v[mid];
  spreadMv = v[n - 1 - n / 10] - v[n / 10];
  const uint32_t iqr = v[3 * n / 4] - v[n / 4];
  noisy = spreadMv > 80;
  // These limits are empirical guards, not accuracy guarantees. Keep ordinary
  // battery ripple; reject extremely unstable data and a clipped median.
  if (median > 3000 || iqr > (pin == PIN_BATTERY_VOLTAGE ? 300u : 220u)) return NAN;
  const int trim = n / 5;
  uint32_t sum = 0;
  for (int i = trim; i < n - trim; ++i) sum += v[i];
  // Median is more robust when the sample distribution is heavily contaminated.
  return noisy ? median / 1000.0f : sum / (1000.0f * (n - 2 * trim));
}

float smooth(float now, float previous) {
  if (!isfinite(now) || !isfinite(previous)) return now;
  // Fast response to real changes, smoothing only small noise.
  float alpha = fabsf(now - previous) > 0.20f ? 1.0f : 0.45f;
  return alpha * now + (1.0f - alpha) * previous;
}

float batteryVolts(float adc, float multiplier) {
  if (!isfinite(adc) || adc < 0.15f) return NAN;
  float v = adc * multiplier + BATTERY_VOLTAGE_OFFSET_V;
  return v >= 6.0f && v <= 18.0f ? v : NAN; // expose true low battery; not a protection threshold
}
float solarVolts(float adc, float multiplier) {
  if (!isfinite(adc)) return NAN;
  // At night, a physically connected pull-down divider reads zero. Below the ADC's
  // calibrated region report unknown, not an invented precise voltage.
  if (adc < 0.15f) return 0.0f; // below usable ADC range: no usable PV production
  float v = adc * multiplier + SOLAR_VOLTAGE_OFFSET_V;
  return v >= 0 && v <= 50.0f ? v : NAN;
}
float currentAmps(float adc, float zero, float sensitivity) {
  if (!isfinite(adc) || adc < 0.23f || adc > 2.28f || sensitivity <= 0) return NAN;
  float a = ACS_DIRECTION * (adc - zero) / sensitivity;
  if (!isfinite(a) || fabsf(a) > CURRENT_LIMIT_A) return NAN;
  return fabsf(a) < CURRENT_DEADBAND_A ? 0.0f : a;
}

void evaluateAutoLocked(Reading& r) {
  r.autoMode = autoMode;
  r.autoReady = AUTO_HARDWARE_COMMISSIONED;
  if (otaUpdating.load() || !autoMode || r.batteryNoisy || !isfinite(r.bv) || !isfinite(r.sp) || !isfinite(r.gv) || r.gv < 190 || r.gv > 255 ||
      !isfinite(r.gf) || r.gf < 47 || r.gf > 53) {
    candidate = -1;
    return;
  }
  int want = -1;
  if (r.bv <= AUTO_LOW_V && r.sp < 40) want = AUTO_CHARGER_RELAY_ON ? 1 : 0;
  if (r.bv >= AUTO_HIGH_V) want = AUTO_CHARGER_RELAY_ON ? 0 : 1;
  r.autoProposal = want;
  if (want < 0 || want == int(calibration.relay)) {
    candidate = -1;
    return;
  }
  uint32_t now = millis();
  if (candidate != want) {
    candidate = want;
    candidateSince = now;
    return;
  }
  if (AUTO_HARDWARE_COMMISSIONED && now - candidateSince >= AUTO_DWELL_MS && now - lastRelayChange >= AUTO_HOLD_MS) {
    applyRelayLocked(want == 1);
    candidate = -1;
  }
}

Reading snapshot() {
  xSemaphoreTake(dataLock, portMAX_DELAY);
  Reading r = reading;
  xSemaphoreGive(dataLock);
  return r;
}

void setNumber(JsonObject obj, const char* key, float value) {
  if (isfinite(value)) obj[key] = value;
  else obj[key] = nullptr;
}

void fields(JsonObject obj, const Reading& r) {
  setNumber(obj, "solar_voltage", r.sv);
  setNumber(obj, "solar_current", r.sc);
  setNumber(obj, "solar_power", r.sp);
  setNumber(obj, "battery_voltage", r.bv);
  setNumber(obj, "battery_current", r.bc);
  setNumber(obj, "battery_power", r.bp);
  setNumber(obj, "grid_voltage", r.gv);
  setNumber(obj, "grid_current", r.gc);
  setNumber(obj, "grid_power", r.gp);
  setNumber(obj, "grid_frequency", r.gf);
}

String liveJSON(const Reading& r) {
  StaticJsonDocument<2560> d;
  JsonObject obj = d.to<JsonObject>();
  fields(obj, r);
  obj["device_id"] = deviceID;
  obj["system_status"] = "ONLINE";
  obj["relay_status"] = r.relay;
  obj["auto_mode"] = r.autoMode;
  obj["auto_ready"] = r.autoReady;
  obj["auto_proposal"] = r.autoProposal;
  obj["wifi_connected"] = WiFi.status() == WL_CONNECTED;
  obj["wifi_rssi"] = WiFi.status() == WL_CONNECTED ? WiFi.RSSI() : 0;
  obj["grid_available"] = isfinite(r.gv) && isfinite(r.gc) && isfinite(r.gp) && isfinite(r.gf);
  setNumber(obj, "grid_energy", r.energy);
  setNumber(obj, "grid_power_factor", r.pf);
  obj["solar_session_kwh"] = r.solarSessionKWh;
  obj["grid_session_kwh"] = r.gridSessionKWh;
  obj["solar_lifetime_kwh"] = r.solarLifetimeKWh;
  obj["grid_lifetime_kwh"] = r.gridLifetimeKWh;
  setNumber(obj, "solar_avg_w", r.solarAvgW);
  setNumber(obj, "grid_avg_w", r.gridAvgW);
  obj["supabase_logging"] = cloudUploadOK.load() && millis() - lastUploadMs.load() < 60000;
  obj["supabase_config_ok"] = cloudConfigOK.load();
  obj["mqtt_connected"] = mqttOnline.load();
  obj["battery_sensor_valid"] = isfinite(r.bv);
  obj["firmware_version"] = FW_VERSION;
  obj["ota_available"] = otaAvailable;
  obj["battery_adc_spread_mv"] = r.batterySpreadMv;
  obj["battery_adc_noisy"] = r.batteryNoisy;
  setNumber(obj, "battery_adc_v", r.batteryAdcV);
  obj["current_adc_spread_mv"] = r.currentSpreadMv;
  setNumber(obj, "current_adc_v", r.currentAdcV);
  obj["solar_sensor_valid"] = isfinite(r.sv);
  obj["solar_peak_w"] = r.solarPeakW;
  obj["grid_peak_w"] = r.gridPeakW;
  obj["current_sensor_valid"] = r.currentValid;
  obj["panel_rated_w"] = PANEL_RATED_W;
  setNumber(obj, "solar_utilization_pct", isfinite(r.sp) ? 100.0f * r.sp / PANEL_RATED_W : NAN);
  obj["battery_nominal_kwh"] = BATTERY_AH * BATTERY_NOMINAL_V / 1000.0f;
  obj["solar_power_warning"] = isfinite(r.sp) && (r.sp > 1.15f * PANEL_RATED_W || r.sp < -10.0f);
  obj["sequence"] = r.seq;
  obj["boot_id"] = bootId;
  obj["sample_age_ms"] = millis() - r.sampledAt;
  String s;
  s.reserve(896);
  serializeJson(d, s);
  return s;
}

void publishBLE(const Reading& r) {
#if ENABLE_BLE
  if (!bleConnected || !bleTelemetry) return;
  String s = liveJSON(r);
  size_t n = s.length();
  size_t count = (n + 15) / 16;
  if (count > 255) return;
  for (size_t i = 0; i < count && bleConnected; i++) {
    uint8_t packet[20] = {0xA1, (uint8_t)r.seq, (uint8_t)i, (uint8_t)count};
    size_t len = std::min((size_t)16, n - i * 16);
    memcpy(packet + 4, s.c_str() + i * 16, len);
    bleTelemetry->setValue(packet, len + 4);
    bleTelemetry->notify();
    delay(10);
  }
#else
  (void)r;
#endif
}

// BLE command processing is independent of WiFi, ADC, PZEM and notification transmission.
void controlTask(void*) {
  for (;;) {
    xSemaphoreTake(dataLock, portMAX_DELAY);
    int command = bleRequest.exchange(-1);
    if (command >= 0 && !otaUpdating.load()) {
      localOverride = true;
      selectModeLocked(command);
    }
    xSemaphoreGive(dataLock);
    vTaskDelay(pdMS_TO_TICKS(40));
  }
}

#if ENABLE_BLE
void bleTask(void*) {
  uint32_t lastSeq = 0;
  bool wasConnected = false;
  for (;;) {
    if (restartAdvertising.exchange(false)) NimBLEDevice::startAdvertising();
    bool connected = bleConnected.load();
    if (connected) {
      Reading r = snapshot();
      if (r.seq && millis() - r.sampledAt <= 30000 && (!wasConnected || r.seq != lastSeq)) {
        lastSeq = r.seq;
        publishBLE(r);
      }
    }
    wasConnected = connected;
    vTaskDelay(pdMS_TO_TICKS(100));
  }
}
#endif

void sensorTask(void*) {
  TickType_t next = xTaskGetTickCount();
  uint32_t seq = 0, lastSave = millis(), lastDiag = millis();
  Reading previous;
  RollingPower solarRolling, gridRolling;
  // NVS lifetime counters start at the last successful checkpoint, not at factory installation.
  const double initialSolar = savedSolarKWh, initialGrid = savedGridKWh;
  for (;;) {
    Calibration c;
    xSemaphoreTake(dataLock, portMAX_DELAY);
    c = calibration;
    xSemaphoreGive(dataLock);

    Reading r;
    r.seq = ++seq;
    r.solarAdcV = SOLAR_V_SENSOR_CONNECTED ? adcVoltage(PIN_SOLAR_VOLTAGE, r.solarSpreadMv, r.solarNoisy) : NAN;
    r.batteryAdcV = BATTERY_V_SENSOR_CONNECTED ? adcVoltage(PIN_BATTERY_VOLTAGE, r.batterySpreadMv, r.batteryNoisy) : NAN;
    r.currentAdcV = CURRENT_SENSOR_CONNECTED ? adcVoltage(PIN_CURRENT_SENSOR, r.currentSpreadMv, r.currentNoisy) : NAN;
    float sv = solarVolts(r.solarAdcV, c.solar);
    float bv = batteryVolts(r.batteryAdcV, c.battery);
    float current = currentAmps(r.currentAdcV, c.offset, c.sensitivity);
    // A small reverse indication near zero is normally offset/noise on a PV sensor.
    // Keep substantial reverse readings invalid rather than using abs().
    if (SENSOR_ON_SOLAR_SIDE && isfinite(current) && current < 0 && current >= -NEGATIVE_NOISE_TOLERANCE_A) current = 0;
    r.sv = smooth(sv, previous.sv);
    r.bv = smooth(bv, previous.bv);
    r.currentValid = isfinite(current);
    if (SENSOR_ON_SOLAR_SIDE) {
      // Negative beyond the noise floor is a direction/wiring fault for a solar input.
      if (isfinite(current) && current >= 0 && isfinite(sv)) {
        r.sc = current;
        // Same-window, calibrated voltage and current. Do not multiply by smoothed stale voltage.
        r.sp = sv * current;
        if (r.sp > 450.0f || (sv == 0 && current > CURRENT_DEADBAND_A)) r.sp = NAN;
      } else if (isfinite(current) && current < 0) r.currentValid = false;
    } else {
      r.bc = current;
      if (isfinite(bv) && isfinite(current)) r.bp = bv * current;
    }

    if (PZEM_CONNECTED) {
      // First call triggers a Modbus read; others use its cached register values.
      // If voltage read fails, don't consume stale cached values or make six retries.
      float v = pzem.voltage();
      if (isfinite(v) && v >= 80 && v <= 280) {
        r.gv = v;
        r.gc = pzem.current(); r.gp = pzem.power(); r.gf = pzem.frequency();
        r.energy = pzem.energy(); r.pf = pzem.pf();
        if (!isfinite(r.gc) || r.gc < 0 || r.gc > 100) r.gc = NAN;
        if (!isfinite(r.gp) || r.gp < 0 || r.gp > 28000) r.gp = NAN;
        if (!isfinite(r.gf) || r.gf < 45 || r.gf > 65) r.gf = NAN;
        if (!isfinite(r.pf) || r.pf < 0 || r.pf > 1) r.pf = NAN;
        if (!isfinite(r.energy) || r.energy < 0) r.energy = NAN;
      }
    }

    r.sampledAt = millis();
    uint32_t dt = r.sampledAt - previous.sampledAt;
    r.solarSessionKWh = previous.solarSessionKWh;
    r.gridSessionKWh = previous.gridSessionKWh;
    r.solarPeakW = previous.solarPeakW;
    r.gridPeakW = previous.gridPeakW;
    if (previous.seq) {
      r.solarSessionKWh += integrateKWh(previous.sp, r.sp, dt);
      r.gridSessionKWh += integrateKWh(previous.gp, r.gp, dt);
    }
    r.solarLifetimeKWh = initialSolar + r.solarSessionKWh;
    r.gridLifetimeKWh = initialGrid + r.gridSessionKWh;
    if (isfinite(r.sp) && r.sp > r.solarPeakW) r.solarPeakW = r.sp;
    if (isfinite(r.gp) && r.gp > r.gridPeakW) r.gridPeakW = r.gp;
    r.solarAvgW = solarRolling.add(r.sp);
    r.gridAvgW = gridRolling.add(r.gp);
    previous = r;

    xSemaphoreTake(dataLock, portMAX_DELAY);
    evaluateAutoLocked(r);
    r.relay = calibration.relay;
    reading = r;
    xSemaphoreGive(dataLock);

    // Checkpoint only when energy changed. A sudden outage can lose up to one checkpoint interval.
    if (energyPrefsReady && !otaUpdating.load() && r.sampledAt - lastSave >= ENERGY_SAVE_MS) {
      lastSave = r.sampledAt;
      if (r.solarLifetimeKWh - savedSolarKWh >= 0.0001 &&
          energyPrefs.putDouble("solar_kwh", r.solarLifetimeKWh) == sizeof(double)) savedSolarKWh = r.solarLifetimeKWh;
      if (r.gridLifetimeKWh - savedGridKWh >= 0.0001 &&
          energyPrefs.putDouble("grid_kwh", r.gridLifetimeKWh) == sizeof(double)) savedGridKWh = r.gridLifetimeKWh;
    }
    if (SERIAL_CAL_DIAGNOSTICS && r.sampledAt - lastDiag >= 5000) {
      lastDiag = r.sampledAt;
      Serial.printf("CAL: PVadc=%.4f V PV=%.3f V (x%.4f) | BATadc=%.4f V BAT=%.3f V (x%.4f) | ACSadc=%.4f V I=%.3f A | PV=%.2f W GRID=%.2f W\n",
          r.solarAdcV, sv, c.solar, r.batteryAdcV, bv, c.battery, r.currentAdcV, current, r.sp, r.gp);
      Serial.printf("ADC spread mV: PV=%u BAT=%u ACS=%u | BAT noisy=%d valid=%d | zero=%.4f V gain=%.4f V/A\n",
          (unsigned)r.solarSpreadMv, (unsigned)r.batterySpreadMv, (unsigned)r.currentSpreadMv,
          int(r.batteryNoisy), int(isfinite(bv)), c.offset, c.sensitivity);
    }
    // Scheduler yield; not hardware sleep. Reset schedule on overruns rather than busy-catching-up.
    if (xTaskGetTickCount() - next >= pdMS_TO_TICKS(SAMPLE_MS)) next = xTaskGetTickCount();
    vTaskDelayUntil(&next, pdMS_TO_TICKS(SAMPLE_MS));
  }
}

void headers(HTTPClient& http) {
  http.addHeader("apikey", supabaseKey);
  if (strlen(deviceJWT)) http.addHeader("Authorization", String("Bearer ") + deviceJWT);
  http.addHeader("Content-Type", "application/json");
}

void ensureHeapForSupabase() {
  if (mqttClient.connected() && ESP.getMaxAllocHeap() < 42000) {
    mqttClient.disconnect();
    mqttTLS.stop();
    mqttOnline = false;
    delay(50);
  }
}

void pushToSupabase() {
  Reading r = snapshot();
  if (!r.seq || millis() - r.sampledAt > 30000) return;

  StaticJsonDocument<1024> d;
  JsonObject obj = d.to<JsonObject>();
  fields(obj, r);
  obj["device_id"] = deviceID;
  obj["wifi_rssi"] = WiFi.RSSI();
  if (ENABLE_EXTRA_DB_FIELDS) {
    setNumber(obj, "grid_energy", r.energy);
    setNumber(obj, "grid_power_factor", r.pf);
  }
  String body;
  body.reserve(512);
  serializeJson(d, body);

  ensureHeapForSupabase();

  WiFiClientSecure tls;
  tls.setInsecure();
  tls.setHandshakeTimeout(4);

  HTTPClient http;
  http.setConnectTimeout(4000);
  http.setTimeout(4000);
  http.setReuse(false);
  if (!http.begin(tls, supabaseUrlTelemetry)) { cloudUploadOK = false; return; }

  headers(http);
  http.addHeader("Prefer", "return=minimal");
  int code = http.POST(body);
  if (code >= 200 && code < 300) {
    lastUploadMs = millis(); cloudUploadOK = true;
    Serial.printf("Supabase POST OK %d (heap=%u, largest=%u)\n",
                  code, (unsigned)ESP.getFreeHeap(), (unsigned)ESP.getMaxAllocHeap());
  } else {
    cloudUploadOK = false;
    Serial.printf("Supabase POST %d: %s (heap=%u, largest=%u)\n",
                  code,
                  code < 0 ? HTTPClient::errorToString(code).c_str() : http.getString().c_str(),
                  (unsigned)ESP.getFreeHeap(), (unsigned)ESP.getMaxAllocHeap());
  }
  http.end();
  tls.stop();
}

float validCal(JsonVariantConst v, float old, float lo, float hi) {
  if (!v.is<float>()) return old;
  float n = v.as<float>();
  return isfinite(n) && n >= lo && n <= hi ? n : old;
}

void fetchConfig() {
  cloudConfigOK = false;
  uint32_t commandEpochAtStart = bleCommandEpoch.load();
  ensureHeapForSupabase();

  WiFiClientSecure tls;
  tls.setInsecure();
  tls.setHandshakeTimeout(4);

  HTTPClient http;
  http.setConnectTimeout(4000);
  http.setTimeout(4000);
  http.setReuse(false);
  if (!http.begin(tls, supabaseUrlConfig)) return;

  headers(http);
  int code = http.GET();
  if (code == 200) {
    StaticJsonDocument<1536> d;
    if (!deserializeJson(d, http.getString()) && d.is<JsonArray>() && d.size()) {
      JsonObjectConst o = d[0].as<JsonObjectConst>();
      xSemaphoreTake(dataLock, portMAX_DELAY);
      if (USE_CLOUD_VOLTAGE_CALIBRATION) {
        calibration.solar = validCal(o["solar_voltage_multiplier"], calibration.solar, 12, 20);
        calibration.battery = validCal(o["battery_voltage_multiplier"], calibration.battery, 5, 8);
      }
      if (USE_CLOUD_CURRENT_CALIBRATION) {
        calibration.offset = validCal(o["current_sensor_offset"], calibration.offset, 1.0, 1.5);
        calibration.sensitivity = validCal(o["current_sensor_divisor"], calibration.sensitivity, 0.025, 0.045);
      }
      if (o["grid_relay_active"].is<bool>()) {
        bool target = o["grid_relay_active"].as<bool>();
        bool requestedAuto = strcmp(o["control_mode"] | "manual", "auto") == 0;
        String revision = o["control_revision"] | "";
        bool changed = cloudSeen && (revision != lastCloudRevision || target != lastCloudRelay || requestedAuto != lastCloudAuto);
        // A BLE request issued during this GET wins over the in-flight cloud response.
        bool bleIntervened = bleCommandEpoch.load() != commandEpochAtStart || bleRequest.load() >= 0;
        if (!bleIntervened && (changed || (!cloudSeen && !localOverride))) {
          localOverride = false;
          selectModeLocked(requestedAuto ? 2 : (target ? 1 : 0));
        }
        cloudSeen = true;
        lastCloudRevision = revision;
        lastCloudRelay = target;
        lastCloudAuto = requestedAuto;
      }
      xSemaphoreGive(dataLock);
      cloudConfigOK = true;
    }
    Serial.printf("Supabase GET OK 200 (heap=%u, largest=%u)\n",
                  (unsigned)ESP.getFreeHeap(), (unsigned)ESP.getMaxAllocHeap());
  } else {
    Serial.printf("Supabase GET %d: %s (heap=%u, largest=%u)\n",
                  code,
                  code < 0 ? HTTPClient::errorToString(code).c_str() : http.getString().c_str(),
                  (unsigned)ESP.getFreeHeap(), (unsigned)ESP.getMaxAllocHeap());
  }
  http.end();
  tls.stop();
}

void publishMQTT() {
  if (mqttClient.connected()) {
    Reading r = snapshot();
    if (!r.seq || millis() - r.sampledAt > 30000) return;
    String s = liveJSON(r);
    if (!mqttClient.publish(mqtt_topic, s.c_str())) Serial.println("MQTT publish failed");
  }
}

void configureOTA() {
  const esp_partition_t* next = esp_ota_get_next_update_partition(nullptr);
  otaAvailable = next != nullptr;
  if (!otaAvailable) {
    Serial.println("OTA unavailable: USB upload with dual-OTA partition scheme required");
    return;
  }
  Serial.printf("OTA slot: %lu bytes, flash: %lu bytes\n", (unsigned long)next->size, (unsigned long)ESP.getFlashChipSize());
  ArduinoOTA.setHostname(OTA_HOSTNAME);
  ArduinoOTA.setPort(OTA_PORT);
  ArduinoOTA.setPassword(OTA_PASSWORD);
  ArduinoOTA.onStart([]() {
    otaUpdating = true;
    bleRequest.store(-1);
    // Stop cloud traffic and reclaim TLS heap. Sensor/BLE tasks continue as
    // flash operations permit. Keep relay unchanged until normal reboot.
    mqttClient.disconnect();
    mqttTLS.stop();
    mqttOnline = false;
    Serial.println("OTA started; cloud uploads paused");
  });
  ArduinoOTA.onProgress([](unsigned int done, unsigned int total) {
    static unsigned int last = 101;
    unsigned int pct = total ? (unsigned int)(100ULL * done / total) : 0;
    if (pct != last && pct % 10 == 0) { last = pct; Serial.printf("OTA %u%%\n", pct); }
  });
  ArduinoOTA.onEnd([]() { Serial.println("OTA complete; restarting"); });
  ArduinoOTA.onError([](ota_error_t error) {
    otaUpdating = false;
    Serial.printf("OTA error: %u; normal operation resumes\n", unsigned(error));
  });
}

// ArduinoOTA.handle() blocks during a transfer, intentionally keeping REST
// and MQTT out of the flash write path. Repeated calls between network actions
// avoid starving discovery/handshake during normal operation.
void serviceOTA() {
  if (otaStarted && WiFi.status() == WL_CONNECTED) ArduinoOTA.handle();
}

void setup() {
  Serial.begin(115200);
  bootId = esp_random();
  Serial.println("Keravolt Continuous V5 starting (WiFi OTA, no sleep)");
  configureOTA();

  pinMode(PIN_GRID_RELAY, OUTPUT);
  digitalWrite(PIN_GRID_RELAY, relayLevel(false));
  lastRelayChange = millis();
  pinMode(PIN_WIFI_LED, OUTPUT);
  digitalWrite(PIN_WIFI_LED, HIGH);

  analogReadResolution(12);
  analogSetPinAttenuation(PIN_SOLAR_VOLTAGE, ADC_11db);
  analogSetPinAttenuation(PIN_BATTERY_VOLTAGE, ADC_11db);
  analogSetPinAttenuation(PIN_CURRENT_SENSOR, ADC_11db);

  dataLock = xSemaphoreCreateMutex();
  if (!dataLock) abort();

  energyPrefsReady = energyPrefs.begin("kv-energy", false);
  if (energyPrefsReady) {
    savedSolarKWh = energyPrefs.getDouble("solar_kwh", 0);
    savedGridKWh = energyPrefs.getDouble("grid_kwh", 0);
    if (!isfinite(savedSolarKWh) || savedSolarKWh < 0) savedSolarKWh = 0;
    if (!isfinite(savedGridKWh) || savedGridKWh < 0) savedGridKWh = 0;
  }
  WiFi.mode(WIFI_STA);
  WiFi.setSleep(false);
  WiFi.setAutoReconnect(false);
  WiFi.begin(ssids[0], passwords[0]);

  // Preserved existing home-mode TLS behavior: encrypted, but server identity NOT verified.
  mqttTLS.setInsecure();
  mqttTLS.setHandshakeTimeout(4);
  mqttClient.setServer(mqtt_server, 8883);
  mqttClient.setBufferSize(2560);
  mqttClient.setSocketTimeout(4);
  mqttClient.setKeepAlive(30);

#if ENABLE_BLE
  setupBLE();
#endif

  if (xTaskCreatePinnedToCore(sensorTask, "sensors", 6144, nullptr, 1, nullptr, 1) != pdPASS) {
    Serial.println("Sensor task failed");
    abort();
  }
  if (xTaskCreatePinnedToCore(controlTask, "control", 3072, nullptr, 2, nullptr, 1) != pdPASS) abort();
#if ENABLE_BLE
  if (xTaskCreatePinnedToCore(bleTask, "bleLive", 6144, nullptr, 1, nullptr, 1) != pdPASS) abort();
#endif
  Serial.printf("Boot ready (heap=%u, largest=%u)\n",
                (unsigned)ESP.getFreeHeap(), (unsigned)ESP.getMaxAllocHeap());
}

void loop() {
  static uint32_t wifiAttempt = millis(), mqttAttempt = 0, configAt = 0, telemetryAt = 0, mqttAt = 0;
  static uint32_t mqttRetryMs = 5000;
  static unsigned wifiIndex = 0;
  static bool wasOnline = false, preferConfig = true;
  uint32_t now = millis();
  if (WiFi.status() != WL_CONNECTED) {
    if (otaStarted) { ArduinoOTA.end(); otaStarted = false; }
    digitalWrite(PIN_WIFI_LED, HIGH);
    mqttOnline = false; cloudUploadOK = false; cloudConfigOK = false;
    if (wasOnline) {
      mqttClient.disconnect(); mqttTLS.stop(); wasOnline = false;
      wifiAttempt = now; WiFi.begin(ssids[wifiIndex], passwords[wifiIndex]);
    }
    if (now - wifiAttempt >= 15000) {
      wifiAttempt = now; wifiIndex = (wifiIndex + 1) % 2;
      WiFi.disconnect(); WiFi.begin(ssids[wifiIndex], passwords[wifiIndex]);
    }
    delay(20); return;
  }
  digitalWrite(PIN_WIFI_LED, LOW);
  if (!wasOnline) {
    WiFi.setSleep(false);
    Serial.printf("WiFi connected: %s (heap=%u, largest=%u)\n", WiFi.localIP().toString().c_str(),
       (unsigned)ESP.getFreeHeap(), (unsigned)ESP.getMaxAllocHeap());
    if (otaAvailable && !otaStarted) {
      ArduinoOTA.begin();
      otaStarted = true;
      Serial.printf("OTA ready: %s.local:%u | IP %s\n", OTA_HOSTNAME, OTA_PORT, WiFi.localIP().toString().c_str());
    }
    wasOnline = true; configAt = now - CONFIG_INTERVAL_MS; telemetryAt = now - TELEMETRY_INTERVAL_MS;
    mqttAttempt = now - 5000; mqttRetryMs = 5000;
  }
  serviceOTA();
  if (mqttClient.connected()) {
    mqttClient.loop();
    if (now - mqttAt >= MQTT_PUBLISH_MS) { mqttAt = now; publishMQTT(); }
  }
  mqttOnline = mqttClient.connected();
  // Only one potentially blocking HTTP transaction per loop. Alternate when both are due.
  bool configDue = now - configAt >= CONFIG_INTERVAL_MS;
  bool telemetryDue = now - telemetryAt >= TELEMETRY_INTERVAL_MS;
  if (configDue && (!telemetryDue || preferConfig)) {
    fetchConfig(); configAt = millis(); preferConfig = false;
  } else if (telemetryDue) {
    pushToSupabase(); telemetryAt = millis(); preferConfig = true;
  }
  serviceOTA();
  now = millis();
  if (WiFi.status() == WL_CONNECTED && !mqttClient.connected() && now - mqttAttempt >= mqttRetryMs) {
    String id = String(deviceID) + "-" + String(bootId, HEX);
    if (mqttClient.connect(id.c_str(), mqtt_user, mqtt_password)) {
      mqttRetryMs = 5000; mqttOnline = true;
      Serial.println("MQTT connected"); publishMQTT(); mqttAt = millis();
    } else {
      Serial.printf("MQTT failed: %d (heap=%u, largest=%u)\n", mqttClient.state(),
          (unsigned)ESP.getFreeHeap(), (unsigned)ESP.getMaxAllocHeap());
      mqttTLS.stop(); mqttRetryMs = std::min(uint32_t(60000), mqttRetryMs * 2);
    }
    mqttAttempt = millis();
  }
  mqttOnline = mqttClient.connected();
  serviceOTA();
  delay(20);
}
