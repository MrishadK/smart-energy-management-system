# Smart Solar & Grid Monitoring and Control System

![Status](https://img.shields.io/badge/status-active%20development-orange) ![Flutter](https://img.shields.io/badge/Flutter-Dart-02569B?logo=flutter) ![ESP32](https://img.shields.io/badge/ESP32-IoT%20Gateway-E7352C) ![Supabase](https://img.shields.io/badge/Supabase-PostgreSQL-3FCF8E?logo=supabase) ![BLE](https://img.shields.io/badge/BLE-Local%20Sync-0082FC?logo=bluetooth) ![License](https://img.shields.io/badge/license-Proprietary-red)

An IoT-based energy monitoring and control system providing real-time visibility into residential solar generation, battery status, and AC electrical consumption. The platform pairs an embedded ESP32 sensing gateway with a Flutter mobile application, Supabase cloud backend, and local Bluetooth Low Energy (BLE) connectivity.

> **Project status:** Active development. Live monitoring, cloud sync, BLE connectivity, historical analytics, and firmware update workflows are actively maintained. Automated switching and hardware-specific configurations are kept private.

## Contents

- [Overview](#overview)
- [Screenshot](#screenshot)
- [Features](#features)
- [System Architecture](#system-architecture)
- [Hardware (High-Level)](#hardware-high-level)
- [Flutter Application](#flutter-application)
- [Cloud Backend](#cloud-backend)
- [Security & Redacted Details](#security--redacted-details)
- [Getting Started](#getting-started)
- [Energy Calculations](#energy-calculations)
- [Roadmap](#roadmap)
- [Safety Notice](#safety-notice)
- [License](#license)

## Overview

Residential solar and battery setups rarely expose rich historical analytics or remote diagnostics on built-in inverter displays. This project delivers a unified mobile interface for tracking solar generation, battery health, AC load behaviour, tariff-aware cost estimates, and device reliability.

### Objectives

- Monitor DC solar input, battery state, and AC output in one dashboard.
- Provide responsive cloud sync (Supabase Realtime) alongside direct local BLE access.
- Track daily and historical energy trends with timestamp-based calculations.
- Support remote configuration, calibration, and safely gated control workflows.
- Surface device health, connectivity diagnostics, and smart anomaly alerts.

## Screenshot

<img width="320" height="720" alt="Keravolt Mobile App Screenshot" src="https://github.com/user-attachments/assets/52294e89-b476-4347-9b2b-d2978c23c9f8" />

## Features

| Feature | Status |
| --- | --- |
| Live solar, battery, and AC telemetry dashboard | Implemented |
| Dynamic energy-flow visualization | Implemented |
| Supabase Realtime cloud updates | Implemented |
| Direct Bluetooth Low Energy (BLE) live stream | Implemented |
| Historical charts & calendar navigation | Implemented |
| Tariff-aware electricity cost estimation | Implemented |
| Weather & astronomical solar production estimation | Implemented |
| Battery state-of-charge & health estimation | Implemented (estimated) |
| Authentication & device management | Implemented |
| System health & connectivity diagnostics | Implemented |
| Smart alerts (voltage anomalies, peak-load nudges, fault checks) | Implemented |
| Local foreground live-notification service | Implemented |
| Firmware update management (BLE / local OTA workflows) | Implemented |
| Relay control interface (manual / auto modes) | Implemented (commissioning gated) |

## System Architecture

```mermaid
flowchart LR
    PV[Solar Array] --> MPPT[MPPT Controller]
    MPPT --> BAT[Battery Bank]
    BAT --> INV[Inverter]
    GRID[Utility Grid] --> INV
    INV --> LOAD[AC Loads]
    PV -. DC Sensing .-> GW[IoT Gateway]
    BAT -. Voltage Sensing .-> GW
    LOAD -. AC Metering .-> GW
    GW <--> CLOUD[Cloud Backend]
    GW <--> BLE[Bluetooth LE]
    CLOUD <--> APP[Flutter App]
    BLE <--> APP
    GW -. Gated Control .-> RELAY[Isolated Relay Interface]
```

*This is a high-level logical diagram, not a wiring schematic.*

### Data Flow

1. The embedded gateway samples DC and AC electrical parameters with filtering and validity checks.
2. Telemetry is uploaded securely to the cloud backend and streamed locally over BLE when connected.
3. The Flutter app subscribes to live cloud updates and displays historical analytics, estimates, and diagnostics.
4. Authorized configuration and control requests are validated before being applied on the device.

## Hardware (High-Level)

Specific component models, ratings, wiring topologies, GPIO pin assignments, partition tables, and calibration constants are intentionally omitted from this public repository.

| Subsystem | Role |
| --- | --- |
| Embedded gateway | Wi-Fi & BLE microcontroller running custom firmware |
| Solar subsystem | PV array with MPPT charge controller |
| Storage subsystem | Rechargeable DC battery bank |
| AC subsystem | Hybrid inverter and instrumented AC circuit |
| Sensing layer | Isolated/conditioned DC voltage, DC current, and AC energy sensors |
| Control layer | Gated relay driver interface (isolated from mains) |

## Flutter Application

Built with Flutter and Riverpod using a layered structure (domain models/services, data providers/services, and presentation screens/widgets).

### Application Modules

| Module | Purpose |
| --- | --- |
| Overview | Live power readings, weather context, and energy flow |
| Graphs & Energy | Historical trends, calendar date picker, and energy totals |
| Solar Performance | Astronomical sunlight tracking and expected vs actual yield |
| Battery | Estimated SoC, voltage trends, and health score |
| Home Control | Relay status and control-mode management |
| Insights | Tariff estimates, savings, and smart recommendations |
| System Health | Device status, sensor quality, and connectivity diagnostics |
| Firmware & Device Tools | Device info, calibration, and update management |
| Auth & Settings | Account sign-in, preferences, notifications, and app updates |

### Technology Stack

| Layer | Technology |
| --- | --- |
| Mobile App | Flutter / Dart |
| State Management | `flutter_riverpod` |
| Backend & Auth | `supabase_flutter` (PostgreSQL, Realtime, Storage) |
| Local Connectivity | `flutter_blue_plus` |
| Local Storage | `shared_preferences` |
| Notifications | `flutter_local_notifications` |
| Optional Messaging | `mqtt_client`, `web_socket_channel` |
| Location & Solar Math | `geolocator`, `sunrise_sunset_calc` |
| UI & Formatting | `google_fonts`, `intl` |

## Cloud Backend

The cloud layer provides:

- **Time-series telemetry storage** with automated aggregation and retention policies.
- **Device configuration & calibration storage** protected by row-level security (RLS).
- **Realtime subscriptions** for low-latency dashboard updates.
- **Authenticated user access** with device-scoped permissions.
- **Private artifact storage** for firmware management workflows.

*Schema definitions, table/bucket names, RLS policies, endpoints, and project identifiers are excluded from public documentation.*

## Security & Redacted Details

To protect the physical installation and cloud infrastructure, the following items are **intentionally excluded** from this public repository:

- Embedded firmware source files (`*.ino` and private headers).
- Exact hardware models, panel/battery/inverter ratings, wiring details, and GPIO pin maps.
- Calibration offsets, sensor multipliers, and internal firmware thresholds.
- OTA partition layouts, authentication keys, BLE secrets, Wi-Fi/MQTT credentials, and cloud endpoints.
- Production database identifiers, deployment scripts, and signing keys.

All runtime secrets are stored locally outside version control.

## Getting Started

> This project is proprietary. The notes below are for the copyright holder and authorized collaborators only.

### Prerequisites

- Flutter SDK and Dart matching `pubspec.yaml`
- Android SDK for Android builds
- Authorized backend project credentials and local environment configuration

### Run the App

```bash
flutter doctor
flutter pub get
flutter analyze
flutter test
flutter run
```

To build split Android release APKs once signing and configuration are set up:

```bash
flutter build apk --release --split-per-abi
```

## Energy Calculations

- Energy totals use **trapezoidal integration over actual sample timestamps** rather than assuming fixed delivery intervals:
  ```text
  Energy (kWh) = ((P_previous + P_current) / 2) × elapsed_seconds / 3,600,000
  ```
- Invalid readings and excessive communication gaps are excluded from totals and surfaced transparently as unavailable/missing data.
- Battery state-of-charge and runtime figures are voltage/model-based **estimates** and are clearly distinguished from directly measured values.

## Roadmap

- [ ] Continued sensor accuracy and calibration refinement
- [ ] Enhanced battery aging and runtime modeling
- [ ] Expanded automated test coverage across analytics and billing modules
- [ ] Further reliability improvements for offline buffering and reconnection

## Safety Notice

This repository contains monitoring and control software for a residential energy prototype. It is **not** a certified electrical protection system. Any mains wiring, DC high-current connections, battery installations, and relay switching must be designed and commissioned by a qualified professional with proper isolation, fusing, and independent hardware protection.

## License

**Copyright © 2026 Muhammed Rishad K. All rights reserved.**

This project is proprietary software. No permission is granted to use, reproduce, modify, redistribute, or commercially exploit the original software without prior written authorization, except as permitted by applicable law or GitHub's Terms of Service. Third-party dependencies remain governed by their respective licenses.

## Author

**Muhammed Rishad K.** — System design, embedded integration, Flutter application, and cloud architecture.
