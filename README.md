# Smart Solar & Grid Monitoring and Control System

![Status](https://img.shields.io/badge/status-active%20development-orange) ![Flutter](https://img.shields.io/badge/Flutter-Dart-02569B?logo=flutter) ![ESP32](https://img.shields.io/badge/ESP32-Arduino-E7352C) ![Supabase](https://img.shields.io/badge/Supabase-PostgreSQL-3FCF8E?logo=supabase) ![MQTT](https://img.shields.io/badge/MQTT-Telemetry-660066) ![License](https://img.shields.io/badge/license-Proprietary-red)

An IoT-based energy monitoring and control system designed to provide real-time visibility into residential solar generation, battery conditions and AC electrical consumption. The system combines ESP32-based electrical sensing, a Flutter application, MQTT live telemetry, Bluetooth Low Energy connectivity and Supabase cloud storage.

The project aims to make small-scale hybrid energy systems easier to understand, monitor and manage, while providing a foundation for intelligent energy analytics and automated load control.

> **Project status:** Active development and hardware prototype testing. Monitoring and local Wi-Fi OTA initialization have been demonstrated. Automated electrical switching, measurement accuracy under all operating conditions and end-to-end wireless firmware updates require further validation.

## Contents

- [Overview](#overview)
- [Features](#features)
- [System architecture](#system-architecture)
- [Hardware](#hardware)
- [Firmware](#firmware)
- [Flutter application](#flutter-application)
- [Cloud backend](#cloud-backend)
- [Getting started](#getting-started)
- [OTA firmware updates](#ota-firmware-updates)
- [Energy calculations and measurement accuracy](#energy-calculations-and-measurement-accuracy)
- [Known limitations](#known-limitations)
- [Roadmap](#roadmap)
- [Safety and security](#safety-and-security)
- [License](#license)

## Overview

Residential solar and battery installations often expose limited historical information through inverter and charge-controller displays. This project provides a unified monitoring interface for solar input, battery voltage, AC electrical measurements, device connectivity and historical energy trends.

### Objectives

- Monitor DC solar generation and battery voltage alongside AC consumption.
- Provide live data through MQTT and local Bluetooth connectivity.
- Store historical telemetry in a cloud database.
- Support remote configuration and controlled relay operations.
- Improve visibility into energy usage, battery behaviour and sensor reliability.
- Support maintainable firmware updates and future intelligent energy-management features.

### Screenshot 
<img width="720" height="720" alt="WhatsApp Image 2026-12-20 at 12 21 00 PM" src="https://github.com/user-attachments/assets/52294e89-b476-4347-9b2b-d2978c23c9f8" />

## Features

| Feature | Current status |
| --- | --- |
| Solar voltage, current and power monitoring | Implemented; calibration and noise testing ongoing |
| Battery voltage monitoring | Implemented; load-dependent accuracy under investigation |
| AC voltage, current, active power and frequency | Implemented via PZEM |
| AC power factor | Supported by PZEM; verify exposure in each telemetry transport |
| Live MQTT dashboard | Implemented |
| Supabase historical telemetry and configuration | Implemented |
| BLE local connectivity | Implemented |
| Historical charts and energy analytics | Implemented; calculation improvements planned |
| Battery percentage and configuration | Implemented as an estimate |
| Authentication and device management | Present in Flutter source |
| Local battery/offline notifications | Present in Flutter source |
| Solar position and sunrise/sunset support | Present in Flutter source |
| Manual and automatic relay control | Software present; hardware commissioning required |
| Local Wi-Fi OTA firmware updates | Initialized on hardware; transfer validation pending |
| Firmware binary listing via cloud storage | Present in Flutter source |
| App-triggered remote OTA | Planned |
| Advanced battery runtime prediction and diagnostics | Planned |

## System architecture

```mermaid
flowchart LR
    PV[Solar array] --> MPPT[MPPT charge controller]
    MPPT --> BAT[12 V battery]
    BAT --> INV[Inverter]
    GRID[Utility supply] --> INV
    INV --> LOAD[Supported AC loads]
    PV -. DC voltage and current .-> ESP[ESP32]
    BAT -. Voltage sensing .-> ESP
    AC[Instrumented AC circuit] -. PZEM meter / UART .-> ESP
    ESP <--> MQTT[MQTT broker]
    ESP <--> DB[Supabase REST / configuration]
    ESP <--> BLE[Bluetooth LE]
    MQTT <--> APP[Flutter application]
    DB <--> APP
    BLE <--> APP
    ESP -. Commissioned control only .-> RELAY[Relay control interface]
```

This is a logical architecture diagram, not a wiring schematic. The PZEM monitors the AC circuit on which its voltage inputs and current transformer are installed. Its measurements are not automatically equivalent to utility import, inverter load or total household consumption. Those meanings depend on installation topology.

### Data flow

1. The ESP32 samples the DC voltage dividers, ACS712 current sensor and PZEM AC meter.
2. Sensor readings are filtered, calibrated and checked for validity.
3. Live telemetry is published to MQTT; periodic records are uploaded to Supabase.
4. The Flutter application displays live data and retrieves historical measurements.
5. BLE provides a local communication path with compatible firmware.
6. Configuration and control requests are processed subject to firmware safety restrictions.

## Hardware

### Prototype configuration

| Component | Specification / purpose |
| --- | --- |
| Microcontroller | ESP32 Dev Module, classic ESP32, 4 MB flash |
| Solar panels | 2 × 180 Wp, 360 Wp total, series configuration |
| MPPT controller | Ashapower NOVA-40 |
| Battery | 12 V, 100 Ah lead-acid |
| Inverter | 1350 VA |
| Solar current sensor | ACS712 30 A Hall-effect sensor |
| Solar voltage sensing | Resistive voltage divider |
| Battery voltage sensing | Resistive voltage divider |
| AC meter | PZEM-004T, 100 A CT variant |
| Control interface | GPIO-controlled relay driver; commissioning required |
| Connectivity | Wi-Fi and BLE |

### Solar array specifications

| Parameter | Per panel | Series array (nominal) |
| --- | ---: | ---: |
| Rated power | 180 Wp | 360 Wp |
| Maximum-power voltage (Vmp) | 20.0 V | 40.0 V |
| Maximum-power current (Imp) | 9.01 A | 9.01 A |
| Open-circuit voltage (Voc) | 22.5 V | 45.0 V |
| Short-circuit current (Isc) | 9.53 A | 9.53 A |

Values are nominal nameplate ratings, not guaranteed operating readings. Temperature, irradiance, shading, charge-controller behaviour and battery state affect actual output. Cold-weather Voc can exceed nominal Voc.

### ESP32 pin assignments (V5)

| Function | GPIO | Direction |
| --- | ---: | --- |
| Solar voltage | 35 | ADC input |
| Battery voltage | 34 | ADC input |
| ACS712 output | 32 | ADC input |
| Relay control | 4 | Digital output |
| Wi-Fi indicator | 2 | Digital output |
| PZEM UART RX | 16 | Input |
| PZEM UART TX | 17 | Output |

The ADC inputs use ADC1 channels, allowing Wi-Fi operation alongside analog sampling. Sensor conditioning must keep signals within the ESP32's permitted input range. These assignments describe the firmware, not a complete electrical installation guide.

## Firmware

The firmware is developed using the Arduino framework for ESP32. V5 incorporates continuous sensing, local networking, cloud synchronization, BLE and local Wi-Fi OTA support.

### Core functions

- Periodic ADC sampling and filtering.
- Voltage and current calibration.
- Sensor validity checking and unavailable-value handling.
- PZEM UART communication.
- MQTT telemetry publication.
- Supabase REST telemetry and configuration synchronization.
- BLE communication and control support.
- Persistent energy counters using ESP32 Preferences/NVS.
- Relay control with safety restrictions and timing rules.
- ArduinoOTA update service.

### Timing configuration

| Operation | Configured interval |
| --- | ---: |
| Sensor sampling | 1 second |
| MQTT publication | 2 seconds |
| Supabase telemetry upload | 10 seconds |
| Cloud configuration retrieval | 5 seconds |
| Energy counter persistence | 5 minutes |

Actual network delivery intervals vary with request latency, connectivity and scheduling. Observed cloud uploads have often been approximately 11–13 seconds apart. Analytics must not assume a fixed delivery interval.

### Firmware dependencies

- Arduino core for ESP32 (including WiFi, HTTPClient, WiFiClientSecure, Preferences and ArduinoOTA)
- ArduinoJson
- PubSubClient
- PZEM004Tv30
- NimBLE-Arduino (compatible with the firmware's NimBLE API)

## Flutter application

The application uses Flutter and Riverpod to organize presentation, domain models, data services and shared state.

### Application modules

| Module | Purpose |
| --- | --- |
| Dashboard | Live solar, battery and AC readings |
| Energy flow | Visual representation of measured and estimated power flow |
| Analytics | Historical telemetry and energy charts |
| Battery | Voltage, configuration and estimated state of charge |
| Home control | Relay and control-mode settings |
| Insights | Energy-related summaries and recommendations |
| Device tools | Device configuration and firmware-related utilities |
| Authentication | Sign-in, registration and account management |
| Notifications | Local battery and offline alerts |
| Settings | Device, account and application preferences |

### Source layout

The supplied application source follows this structure:

```text
lib/
├── main.dart
└── src/
    ├── data/
    │   ├── providers/
    │   └── services/
    │       ├── auth_service.dart
    │       ├── ble_service.dart
    │       ├── device_service.dart
    │       ├── firmware_service.dart
    │       ├── home_ble_service.dart
    │       ├── network_service.dart
    │       ├── notification_service.dart
    │       ├── sun_tracking_service.dart
    │       ├── supabase_service.dart
    │       └── websocket_service.dart
    ├── domain/
    │   └── models/
    │       ├── device.dart
    │       └── solar_telemetry.dart
    └── presentation/
        ├── screens/
        ├── themes/
        └── widgets/
```

### Technology stack

| Layer | Technology |
| --- | --- |
| Mobile application | Flutter / Dart |
| State management | flutter_riverpod |
| Backend | Supabase / PostgreSQL |
| Live messaging | mqtt_client |
| Local connectivity | flutter_blue_plus |
| Authentication | supabase_flutter |
| Local preferences | shared_preferences |
| Notifications | flutter_local_notifications |
| Location and solar calculations | geolocator, sunrise_sunset_calc |
| Network information | network_info_plus |
| Permissions | permission_handler |
| WebSocket support | web_socket_channel |
| Typography and formatting | google_fonts, intl |

## Cloud backend

Supabase stores historical device telemetry and configuration. MQTT provides the live messaging channel; cloud storage is also used for firmware binary discovery in the application.

### Existing database entities

| Entity | Purpose |
| --- | --- |
| `telemetry_data` | Historical electrical measurements and connectivity information |
| `device_config` | Device configuration, calibration and control settings |
| `firmware` storage bucket | Firmware binary storage/listing |

### Representative telemetry fields

| Field | Unit / meaning |
| --- | --- |
| `created_at` | Record timestamp |
| `solar_voltage` | V |
| `solar_current` | A, PV-side current |
| `solar_power` | W |
| `battery_voltage` | V |
| `battery_current` | A, nullable; requires actual battery-current sensing |
| `battery_power` | W, nullable; requires appropriate measurements |
| `grid_voltage` | V, measured AC circuit |
| `grid_current` | A, measured AC circuit |
| `grid_power` | W, measured AC active power |
| `grid_frequency` | Hz |
| `wifi_rssi` | dBm |

The `grid_` field names are legacy schema names and do not independently establish the AC source. Missing measurements should remain null rather than be presented as genuine zero values.

### Configuration

Device configuration supports solar and battery voltage multipliers, current sensor offset and sensitivity, control mode, relay request state and control revisions. Calibrate against independently verified measurements; do not copy calibration constants between devices without validation.

## Getting started

> The project is proprietary. Installation and development instructions are intended for the copyright holder and explicitly authorized collaborators. They do not grant a license to reuse the software.

### Prerequisites

- Flutter SDK and Dart compatible with the full project's `pubspec.yaml`.
- Android SDK and platform tooling for Android builds.
- Arduino IDE with the ESP32 board package and required libraries.
- Authorized Supabase project and MQTT broker access.
- Correctly assembled and safely commissioned sensing hardware.

### Application setup

From the root of the complete Flutter project:

```bash
flutter doctor
flutter pub get
flutter analyze
flutter test
flutter run
```

To generate an Android release APK after configuring signing and production settings:

```bash
flutter build apk --release
```

The supplied `lib` source alone is not a standalone Flutter project. A complete checkout must include `pubspec.yaml`, platform directories, any required assets, and project configuration. Dependency versions and build commands should be verified against that checkout.

### Backend setup

1. Provision an authorized Supabase project.
2. Apply the project's reviewed database schema and migration files, when available.
3. Configure authentication, device ownership, row-level security and storage access policies.
4. Provision a restricted MQTT identity and appropriate topic permissions.
5. Configure the application and firmware with their respective authorized connection settings.
6. Verify telemetry ingestion and device-specific access before enabling control.

Do not publish real credentials, tokens, broker passwords, OTA passwords or Wi-Fi passwords. Keep server-side secrets outside client applications. Public Supabase publishable keys still require properly configured RLS.

### Firmware setup

1. Open the V5 firmware sketch in Arduino IDE.
2. Install the required ESP32 libraries and select **ESP32 Dev Module**.
3. Configure the device's authorized Wi-Fi, MQTT, backend and OTA settings locally.
4. Keep `partitions.csv` beside the sketch and select the Custom partition scheme on the 4 MB prototype.
5. Verify that the compiled binary fits the actual OTA application slot.
6. Flash via USB initially, with controlled electrical outputs safely isolated.
7. Open Serial Monitor at 115200 baud and confirm boot, sensor status, connectivity and OTA initialization.
8. Validate sensor measurements independently before enabling any control features.

## OTA firmware updates

V5 uses ArduinoOTA for firmware transfer over a reachable local Wi-Fi network. The prototype uses a custom 4 MB partition layout:

| Partition | Offset | Size |
| --- | --- | --- |
| NVS | `0x9000` | `0x5000` |
| OTA metadata | `0xE000` | `0x2000` |
| Application slot 0 | `0x10000` | `0x1F0000` |
| Application slot 1 | `0x200000` | `0x1F0000` |
| Core dump | `0x3F0000` | `0x10000` |

Each application slot has 2,031,616 bytes (1,984 KiB) of capacity. The V5 prototype compiled to approximately 1.37 MB and reported the expected flash and OTA slot sizes at runtime.

After the initial USB upload, an authorized computer on the same reachable network can attempt upload using the Arduino IDE network port and the configured OTA password. If discovery fails, check local connectivity and mDNS discovery before investigating the firmware.

**Current verification status:** OTA service initialization and partition layout were confirmed on hardware. A successful wireless firmware transfer has not yet been established in the available test record. Cloud-triggered and mobile-app-triggered firmware installation are not confirmed implemented features.

## Energy calculations and measurement accuracy

### Electrical quantities

```text
DC solar power (W) = solar voltage (V) × solar current (A)
AC apparent power (VA) = RMS voltage (V) × RMS current (A)
AC active power (W) = apparent power (VA) × power factor
```

Use the PZEM's measured active power when valid. Do not substitute VA for W. The ACS712 measures PV-side current, not net battery current. MPPT battery-side charging current may be higher than PV-side current because the controller converts higher PV voltage to lower battery voltage.

### Energy integration target

Energy analytics should integrate power using actual elapsed time. For consecutive valid samples:

```text
Energy (kWh) = ((P_previous + P_current) / 2) × elapsed_seconds / 3,600,000
```

A constant 100 W for one hour equals 0.100 kWh. Long communication gaps and invalid measurements should be excluded or explicitly represented as missing coverage. Historical estimates should not imply full coverage when measurements are unavailable.

Timestamp-based integration and server-side historical aggregation are improvement targets; verify their implementation in the current branch before relying on calculated billing or savings figures.

### Battery estimation

The nominal battery energy is 12 V × 100 Ah = 1.2 kWh. Actual usable energy depends on battery condition, discharge rate, safe depth of discharge, temperature and inverter losses. Voltage-derived SoC is an estimate, particularly under charging or load. Accurate net current and runtime estimation require additional battery-side sensing and a validated operating-mode model.

## Known limitations

- Intermittent invalid solar measurements have been observed during inverter battery operation; the underlying cause is not yet confirmed.
- Battery voltage can fluctuate under AC load. Independent measurement is needed to distinguish genuine voltage sag from ADC or grounding interference.
- A voltage threshold alone cannot reliably distinguish utility supply from inverter output.
- The prototype does not have a confirmed dedicated bidirectional battery-current sensor.
- Historical energy totals may be inaccurate where the current app assumes a fixed sample interval or retrieves incomplete history.
- Local OTA discovery may fail across isolated Wi-Fi clients or separate routers.
- Automatic relay operation is deliberately not hardware-commissioned in the supplied V5 firmware.
- The supplied application archive contains Dart source only; a complete Flutter build and regression test have not been performed for this README.

## Roadmap

### Accuracy and analytics

- [ ] Timestamp-based energy integration and coverage reporting.
- [ ] Paginated history and server-side time-bucket aggregation.
- [ ] Improved lead-acid SoC estimates with confidence indicators.
- [ ] Separate measured power, estimated energy flows and unavailable values.

### Reliability and control

- [ ] Coordinated MQTT/Supabase/BLE source selection and adaptive polling.
- [ ] Improved reconnection, message deduplication and data freshness.
- [ ] Acknowledged relay commands with timeout and applied-state tracking.
- [ ] Complete local OTA transfer testing and safe rollback strategy.
- [ ] Authenticated app-triggered firmware updates with integrity verification.

### Intelligent monitoring

- [ ] Battery runtime ranges and net-discharge monitoring.
- [ ] Weather-aware solar performance estimates.
- [ ] System health dashboard with firmware and sensor diagnostics.
- [ ] Persistent anomaly alerts with debounce, hysteresis and recovery states.
- [ ] Expanded automated tests and hardware-in-the-loop verification.

Roadmap items describe planned or unverified enhancements, not promises of current functionality. Review against the latest branch before updating their status.

## Safety and security

**Electrical safety:** This is a development-stage monitoring and control project, not a certified electrical protection system. Mains wiring, CT installation, battery connections and relay switching must be designed and commissioned by a qualified person. Use appropriate isolation, fuses, enclosures, cable ratings and independent electrical protection. Never rely on software alone for overload, battery or transfer-switch protection. Do not switch utility and inverter sources without appropriately rated, interlocked transfer equipment.

**Security:** Keep Wi-Fi and OTA credentials private, enforce TLS certificate validation, restrict MQTT topics, apply device-scoped database RLS, and review authentication and authorization before deployment. Local OTA should not be exposed directly to the public internet. Review the firmware and app for embedded secrets and rotate any credentials previously exposed before publishing. These are deployment requirements, not a claim that all protections have been implemented.

## License

**Copyright © 2026 Muhammed Rishad K. All rights reserved.**

This project is proprietary software. No permission is granted to use, reproduce, modify, redistribute, incorporate or commercially exploit the copyright holder's original software without prior written authorization, except as permitted by applicable law or GitHub's Terms of Service.

Public visibility does not constitute an open-source license. Third-party libraries and components remain governed by their respective licenses. See the repository's `LICENSE` file for the applicable proprietary terms; include that file before publishing.

For collaboration or licensing inquiries, contact the repository owner. Contributions and redistribution require prior authorization.

## Author

**Muhammed Rishad K.** — Project design, embedded firmware, Flutter application and IoT integration.

---

*Built to improve visibility into residential energy systems through connected sensing, reliable telemetry and intelligent energy management.*
