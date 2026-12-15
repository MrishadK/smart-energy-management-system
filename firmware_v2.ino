/*
 * KeraVolt Energy Monitor — ESP32 Firmware
 * v2.0.0 — BLE Provisioning + Cloud Telemetry
 *
 * Features:
 *  - BLE GATT server for WiFi provisioning from mobile app
 *  - MQTT live stream to HiveMQ Cloud
 *  - Supabase REST telemetry push + config pull
 *  - Remote OTA firmware updates via MQTT command
 *  - ArduinoOTA for local network updates
 *  - Calibrated ADC readings using ESP32 eFuse Vref
 *  - NVS persistent WiFi credentials
 */

#include <WiFi.h>
#include <HTTPClient.h>
#include <ArduinoJson.h>
#include <PZEM004Tv30.h>
#include <WiFiClientSecure.h>
#include <PubSubClient.h>
#include <ESPmDNS.h>
#include <ArduinoOTA.h>
#include <HTTPUpdate.h>
#include <Preferences.h>

// BLE Provisioning
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>

// ─── BLE UUIDs (must match mobile app) ─────────────────────
#define WIFI_PROV_SERVICE_UUID    "4fafc201-1fb5-459e-8fcc-c5c9c331914b"
#define WIFI_SSID_CHAR_UUID       "beb5483e-36e1-4688-b7f5-ea07361b26a8"
#define WIFI_PASS_CHAR_UUID       "beb5483f-36e1-4688-b7f5-ea07361b26a8"
#define WIFI_STATUS_CHAR_UUID     "beb54840-36e1-4688-b7f5-ea07361b26a8"
#define WIFI_CMD_CHAR_UUID        "beb54841-36e1-4688-b7f5-ea07361b26a8"

// ─── Supabase Configuration ────────────────────────────────
const char* supabaseUrlConfig = "https://bhnvknbfimtalosfczcf.supabase.co/rest/v1/device_config?device_id=eq.ESP32_MAIN_GATEWAY&select=*";
const char* supabaseUrlTelemetry = "https://bhnvknbfimtalosfczcf.supabase.co/rest/v1/telemetry_data";
const char* supabaseKey = "sb_publishable_mawijktJzll6vYXXxFQcoA_dvUapj30";
const String deviceID = "ESP32_MAIN_GATEWAY";

// ─── MQTT (HiveMQ) Configuration ──────────────────────────
const char* mqtt_server = "YOUR_MQTT_BROKER_HOST";
const int mqtt_port = 8883;
const char* mqtt_user = "YOUR_MQTT_USERNAME";
const char* mqtt_password = "YOUR_MQTT_PASSWORD";
const char* mqtt_topic = "keravolt/live";
const char* mqtt_command_topic = "keravolt/command";

// ─── Hardware Pins ─────────────────────────────────────────
const int PIN_SOLAR_VOLTAGE = 35;
const int PIN_BATTERY_VOLTAGE = 34;
const int PIN_CURRENT_SENSOR = 32;
const int PIN_GRID_RELAY = 4;
const int PIN_WIFI_LED = 2;

const int PZEM_RX_PIN = 16;
const int PZEM_TX_PIN = 17;
HardwareSerial pzemSerial(2);
PZEM004Tv30 pzem(pzemSerial, PZEM_RX_PIN, PZEM_TX_PIN);

WiFiClientSecure espClient;
PubSubClient mqttClient(espClient);
Preferences preferences;

// ─── Calibration Defaults ──────────────────────────────────
float solarMultiplier = 16.0000;
float batteryMultiplier = 6.6000;
float currentOffset = 1.6500;
float currentDivisor = 0.0400;

bool gridRelayActive = false;
String systemStatus = "BOOTING";

// ─── Telemetry Globals ─────────────────────────────────────
float g_solarVoltage = 0.0, g_solarCurrent = 0.0, g_solarPower = 0.0;
float g_batteryVoltage = 0.0, g_batteryCurrent = 0.0, g_batteryPower = 0.0;
float g_gridVoltage = 0.0, g_gridCurrent = 0.0, g_gridPower = 0.0, g_gridFrequency = 0.0;

// ─── Timers ────────────────────────────────────────────────
unsigned long lastConfigPull = 0;
unsigned long lastTelemetryPush = 0;
unsigned long lastWifiRetry = 0;
unsigned long lastSensorRead = 0;
unsigned long bootTime = 0;

const unsigned long configInterval = 5000;
const unsigned long telemetryInterval = 5000;
const unsigned long wifiRetryInterval = 5000;
const unsigned long sensorReadInterval = 1000;

bool otaInitialized = false;
bool otaInProgress = false;
bool bleProvisioning = false;

// ─── BLE Provisioning Variables ────────────────────────────
String bleWifiSSID = "";
String bleWifiPass = "";
bool bleConnectRequested = false;
BLECharacteristic* pStatusChar = nullptr;
BLECharacteristic* pCmdChar = nullptr;
BLEServer* pBLEServer = nullptr;
bool bleClientConnected = false;

// ─── NVS WiFi Storage ──────────────────────────────────────
String savedSSID = "";
String savedPassword = "";

void loadSavedWifi() {
  preferences.begin("wifi", true);
  savedSSID = preferences.getString("ssid", "");
  savedPassword = preferences.getString("pass", "");
  preferences.end();
}

void saveWifi(String ssid, String pass) {
  preferences.begin("wifi", false);
  preferences.putString("ssid", ssid);
  preferences.putString("pass", pass);
  preferences.end();
  savedSSID = ssid;
  savedPassword = pass;
}

// ─── BLE Callbacks ─────────────────────────────────────────

class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer* server) {
    bleClientConnected = true;
    Serial.println("BLE: App connected");
  }

  void onDisconnect(BLEServer* server) {
    bleClientConnected = false;
    Serial.println("BLE: App disconnected");
    // Restart advertising so app can reconnect
    if (bleProvisioning) {
      server->getAdvertising()->start();
    }
  }
};

class SSIDCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* c) {
    bleWifiSSID = c->getValue().c_str();
    Serial.println("BLE: SSID received = " + bleWifiSSID);
  }
};

class PassCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* c) {
    bleWifiPass = c->getValue().c_str();
    Serial.println("BLE: Password received");
  }
};

class CmdCallback : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* c) {
    String cmd = c->getValue().c_str();
    Serial.println("BLE: Command = " + cmd);

    if (cmd == "CONNECT") {
      bleConnectRequested = true;
    } else if (cmd == "GET_ID") {
      // Respond with device ID via status characteristic
      if (pStatusChar) {
        pStatusChar->setValue(deviceID.c_str());
        pStatusChar->notify();
      }
    }
  }
};

// ─── Start BLE Provisioning Server ─────────────────────────
void startBLEProvisioning() {
  bleProvisioning = true;
  systemStatus = "PROVISIONING";
  Serial.println("Starting BLE Provisioning...");

  BLEDevice::init("Keravolt_Monitor");
  pBLEServer = BLEDevice::createServer();
  pBLEServer->setCallbacks(new ServerCallbacks());

  BLEService* pService = pBLEServer->createService(WIFI_PROV_SERVICE_UUID);

  // SSID characteristic (write)
  BLECharacteristic* pSSIDChar = pService->createCharacteristic(
    WIFI_SSID_CHAR_UUID,
    BLECharacteristic::PROPERTY_WRITE
  );
  pSSIDChar->setCallbacks(new SSIDCallback());

  // Password characteristic (write)
  BLECharacteristic* pPassChar = pService->createCharacteristic(
    WIFI_PASS_CHAR_UUID,
    BLECharacteristic::PROPERTY_WRITE
  );
  pPassChar->setCallbacks(new PassCallback());

  // Status characteristic (read + notify)
  pStatusChar = pService->createCharacteristic(
    WIFI_STATUS_CHAR_UUID,
    BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_NOTIFY
  );
  pStatusChar->addDescriptor(new BLE2902());
  pStatusChar->setValue("IDLE");

  // Command characteristic (write)
  pCmdChar = pService->createCharacteristic(
    WIFI_CMD_CHAR_UUID,
    BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_READ
  );
  pCmdChar->setCallbacks(new CmdCallback());

  pService->start();

  BLEAdvertising* pAdvertising = BLEDevice::getAdvertising();
  pAdvertising->addServiceUUID(WIFI_PROV_SERVICE_UUID);
  pAdvertising->setScanResponse(true);
  pAdvertising->setMinPreferred(0x06);
  pAdvertising->setMinPreferred(0x12);
  BLEDevice::startAdvertising();

  Serial.println("BLE: Advertising as 'Keravolt_Monitor'");

  // Blink LED fast to indicate provisioning mode
  for (int i = 0; i < 6; i++) {
    digitalWrite(PIN_WIFI_LED, !digitalRead(PIN_WIFI_LED));
    delay(200);
  }
}

// ─── Handle BLE WiFi Connect Request ──────────────────────
void handleBLEConnect() {
  if (!bleConnectRequested) return;
  bleConnectRequested = false;

  if (bleWifiSSID.length() == 0) {
    pStatusChar->setValue("FAILED");
    pStatusChar->notify();
    return;
  }

  Serial.println("BLE: Attempting WiFi connection to " + bleWifiSSID);
  pStatusChar->setValue("CONNECTING");
  pStatusChar->notify();

  WiFi.disconnect();
  WiFi.begin(bleWifiSSID.c_str(), bleWifiPass.c_str());

  unsigned long startAttempt = millis();
  while (WiFi.status() != WL_CONNECTED && millis() - startAttempt < 15000) {
    delay(500);
    // Blink LED
    digitalWrite(PIN_WIFI_LED, !digitalRead(PIN_WIFI_LED));
  }

  if (WiFi.status() == WL_CONNECTED) {
    Serial.println("BLE: WiFi connected! IP = " + WiFi.localIP().toString());

    // Save to NVS
    saveWifi(bleWifiSSID, bleWifiPass);

    // Notify app
    pStatusChar->setValue("CONNECTED");
    pStatusChar->notify();

    // Give app time to read status
    delay(3000);

    // Stop BLE and switch to normal mode
    bleProvisioning = false;
    BLEDevice::deinit(true);

    systemStatus = "ONLINE";
    digitalWrite(PIN_WIFI_LED, LOW);

    // Setup cloud connections
    setupOTA();
    otaInitialized = true;
    fetchSupabaseConfig();

  } else {
    Serial.println("BLE: WiFi connection failed");
    pStatusChar->setValue("FAILED");
    pStatusChar->notify();

    WiFi.disconnect();
    // Stay in provisioning mode for retry
  }
}

// ─── Sensor Readings ───────────────────────────────────────
float readCalibratedVoltage(int pin, int samples = 10) {
  long sum = 0;
  for (int i = 0; i < samples; i++) {
    sum += analogReadMilliVolts(pin);
    delay(2);
  }
  return (sum / (float)samples) / 1000.0;
}

void updateSensorReadings() {
  float vPinSolar = readCalibratedVoltage(PIN_SOLAR_VOLTAGE);
  float vPinBattery = readCalibratedVoltage(PIN_BATTERY_VOLTAGE);
  float vPinCurrent = readCalibratedVoltage(PIN_CURRENT_SENSOR);

  g_solarVoltage = vPinSolar * solarMultiplier;
  g_batteryVoltage = vPinBattery * batteryMultiplier;

  g_solarCurrent = (vPinCurrent - currentOffset) / currentDivisor;
  if (g_solarCurrent < 0.0) g_solarCurrent = 0.0;
  if (g_solarCurrent < 0.3) g_solarCurrent = 0.0;

  g_batteryCurrent = g_solarCurrent;
  g_solarPower = g_solarVoltage * g_solarCurrent;
  g_batteryPower = g_batteryVoltage * g_batteryCurrent;

  g_gridVoltage = pzem.voltage();
  g_gridCurrent = pzem.current();
  g_gridPower = pzem.power();
  g_gridFrequency = pzem.frequency();

  if (isnan(g_gridVoltage)) g_gridVoltage = 0.0;
  if (isnan(g_gridCurrent)) g_gridCurrent = 0.0;
  if (isnan(g_gridPower)) g_gridPower = 0.0;
  if (isnan(g_gridFrequency)) g_gridFrequency = 0.0;
}

// ─── Communications ────────────────────────────────────────
void publishMQTTLiveStream() {
  if (!mqttClient.connected()) return;

  StaticJsonDocument<512> doc;
  doc["system_status"] = systemStatus;
  doc["solar_voltage"] = g_solarVoltage;
  doc["solar_current"] = g_solarCurrent;
  doc["solar_power"] = g_solarPower;
  doc["battery_voltage"] = g_batteryVoltage;
  doc["battery_current"] = g_batteryCurrent;
  doc["battery_power"] = g_batteryPower;
  doc["grid_voltage"] = g_gridVoltage;
  doc["grid_current"] = g_gridCurrent;
  doc["grid_power"] = g_gridPower;
  doc["grid_frequency"] = g_gridFrequency;
  doc["relay_status"] = gridRelayActive;
  doc["uptime_s"] = (millis() - bootTime) / 1000;

  String payload;
  serializeJson(doc, payload);
  mqttClient.publish(mqtt_topic, payload.c_str());
}

void startRemoteOTA(String firmwareUrl) {
  Serial.println("Starting Remote OTA...");
  otaInProgress = true;
  systemStatus = "UPDATING_FIRMWARE";

  publishMQTTLiveStream();
  mqttClient.loop();
  delay(1000);

  digitalWrite(PIN_WIFI_LED, HIGH);

  WiFiClientSecure client;
  client.setInsecure();

  t_httpUpdate_return ret = httpUpdate.update(client, firmwareUrl);

  switch (ret) {
    case HTTP_UPDATE_FAILED:
      Serial.printf("HTTP_UPDATE_FAILED Error (%d): %s\n", httpUpdate.getLastError(), httpUpdate.getLastErrorString().c_str());
      otaInProgress = false;
      systemStatus = "ONLINE";
      break;
    case HTTP_UPDATE_NO_UPDATES:
      otaInProgress = false;
      systemStatus = "ONLINE";
      break;
    case HTTP_UPDATE_OK:
      Serial.println("HTTP_UPDATE_OK - Rebooting...");
      break;
  }
}

void mqttCallback(char* topic, byte* payload, unsigned int length) {
  String message;
  for (int i = 0; i < length; i++) {
    message += (char)payload[i];
  }

  if (String(topic) == mqtt_command_topic) {
    StaticJsonDocument<512> doc;
    DeserializationError error = deserializeJson(doc, message);
    if (!error) {
      String cmd = doc["command"] | "";
      if (cmd == "update_firmware") {
        String url = doc["url"] | "";
        if (url != "") startRemoteOTA(url);
      }
    }
  }
}

void pushToSupabase() {
  StaticJsonDocument<1024> doc;
  doc["device_id"] = deviceID;
  doc["solar_voltage"] = g_solarVoltage;
  doc["solar_current"] = g_solarCurrent;
  doc["solar_power"] = g_solarPower;
  doc["battery_voltage"] = g_batteryVoltage;
  doc["battery_current"] = g_batteryCurrent;
  doc["battery_power"] = g_batteryPower;
  doc["grid_voltage"] = g_gridVoltage;
  doc["grid_current"] = g_gridCurrent;
  doc["grid_power"] = g_gridPower;
  doc["grid_frequency"] = g_gridFrequency;
  doc["wifi_rssi"] = WiFi.RSSI();

  String requestBody;
  serializeJson(doc, requestBody);

  HTTPClient http;
  http.begin(supabaseUrlTelemetry);
  http.addHeader("Content-Type", "application/json");
  http.addHeader("apikey", supabaseKey);
  http.addHeader("Authorization", "Bearer " + String(supabaseKey));
  http.addHeader("Prefer", "return=minimal");
  http.POST(requestBody);
  http.end();
}

void fetchSupabaseConfig() {
  HTTPClient http;
  http.begin(supabaseUrlConfig);
  http.addHeader("apikey", supabaseKey);
  http.addHeader("Authorization", "Bearer " + String(supabaseKey));

  if (http.GET() == 200) {
    String payload = http.getString();

    StaticJsonDocument<1024> doc;
    DeserializationError error = deserializeJson(doc, payload);

    if (!error && doc.size() > 0) {
      JsonObject config = doc[0];

      solarMultiplier = config["solar_voltage_multiplier"] | solarMultiplier;
      batteryMultiplier = config["battery_voltage_multiplier"] | batteryMultiplier;
      currentOffset = config["current_sensor_offset"] | currentOffset;
      currentDivisor = config["current_sensor_divisor"] | currentDivisor;

      bool newRelayState = config["grid_relay_active"] | gridRelayActive;
      if (newRelayState != gridRelayActive) {
        gridRelayActive = newRelayState;
        digitalWrite(PIN_GRID_RELAY, gridRelayActive ? LOW : HIGH);
        pushToSupabase();
        lastTelemetryPush = millis();
      }
    }
  }
  http.end();
}

void reconnectMQTT() {
  if (!mqttClient.connected()) {
    String clientId = "ESP32Client-";
    clientId += String(random(0xffff), HEX);

    if (mqttClient.connect(clientId.c_str(), mqtt_user, mqtt_password)) {
      Serial.println("MQTT Connected");
      mqttClient.subscribe(mqtt_command_topic);
    }
  }
}

void setupOTA() {
  ArduinoOTA.setHostname("Keravolt_Gateway");

  ArduinoOTA.onStart([]() {
    otaInProgress = true;
    if (mqttClient.connected()) mqttClient.disconnect();
  });

  ArduinoOTA.onEnd([]() {
    digitalWrite(PIN_WIFI_LED, LOW);
  });

  ArduinoOTA.onProgress([](unsigned int progress, unsigned int total) {
    digitalWrite(PIN_WIFI_LED, (progress / (total / 100)) % 2);
  });

  ArduinoOTA.onError([](ota_error_t error) {
    otaInProgress = false;
    ESP.restart();
  });

  ArduinoOTA.begin();
}

// ─── SETUP ─────────────────────────────────────────────────
void setup() {
  Serial.begin(115200);
  bootTime = millis();

  pinMode(PIN_GRID_RELAY, OUTPUT);
  pinMode(PIN_WIFI_LED, OUTPUT);
  digitalWrite(PIN_GRID_RELAY, HIGH);
  digitalWrite(PIN_WIFI_LED, HIGH);

  WiFi.mode(WIFI_STA);
  espClient.setInsecure();
  mqttClient.setServer(mqtt_server, mqtt_port);
  mqttClient.setCallback(mqttCallback);

  // Try loading saved WiFi from NVS
  loadSavedWifi();

  bool wifiConnected = false;

  if (savedSSID.length() > 0) {
    // Try saved credentials first
    Serial.println("Trying saved WiFi: " + savedSSID);
    WiFi.begin(savedSSID.c_str(), savedPassword.c_str());
    unsigned long startAttempt = millis();
    while (WiFi.status() != WL_CONNECTED && millis() - startAttempt < 10000) {
      delay(500);
    }
    if (WiFi.status() == WL_CONNECTED) {
      wifiConnected = true;
      Serial.println("WiFi connected via NVS! IP: " + WiFi.localIP().toString());
    }
  }

  if (wifiConnected) {
    // Normal operation mode
    systemStatus = "ONLINE";
    digitalWrite(PIN_WIFI_LED, LOW);
    setupOTA();
    otaInitialized = true;
    fetchSupabaseConfig();
  } else {
    // No saved WiFi or connection failed → BLE Provisioning mode
    Serial.println("No WiFi → Starting BLE Provisioning");
    startBLEProvisioning();
  }
}

// ─── LOOP ──────────────────────────────────────────────────
void loop() {
  // BLE Provisioning mode
  if (bleProvisioning) {
    handleBLEConnect();
    delay(100);
    return;
  }

  // Normal operation
  if (WiFi.status() == WL_CONNECTED) {
    if (!otaInitialized) {
      setupOTA();
      otaInitialized = true;
    }
    ArduinoOTA.handle();
  }

  if (otaInProgress) return;

  unsigned long currentMillis = millis();

  if (WiFi.status() != WL_CONNECTED) {
    digitalWrite(PIN_WIFI_LED, HIGH);
    systemStatus = "RECONNECTING";

    if (currentMillis - lastWifiRetry >= wifiRetryInterval) {
      lastWifiRetry = currentMillis;

      // Try saved credentials
      if (savedSSID.length() > 0) {
        WiFi.disconnect();
        WiFi.begin(savedSSID.c_str(), savedPassword.c_str());
      } else {
        // No credentials — re-enter provisioning
        startBLEProvisioning();
        return;
      }
    }
  } else {
    digitalWrite(PIN_WIFI_LED, LOW);
    if (systemStatus == "RECONNECTING") systemStatus = "ONLINE";

    if (!mqttClient.connected()) reconnectMQTT();
    mqttClient.loop();

    if (currentMillis - lastSensorRead >= sensorReadInterval) {
      lastSensorRead = currentMillis;
      updateSensorReadings();
      publishMQTTLiveStream();
    }

    if (currentMillis - lastConfigPull >= configInterval) {
      lastConfigPull = currentMillis;
      fetchSupabaseConfig();
    }

    if (currentMillis - lastTelemetryPush >= telemetryInterval) {
      lastTelemetryPush = currentMillis;
      pushToSupabase();
    }
  }
}
