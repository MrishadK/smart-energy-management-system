# Smart Solar & Grid Monitoring and Control System

![Status](https://img.shields.io/badge/status-active%20development-orange) ![Platform](https://img.shields.io/badge/platform-Android-3DDC84?logo=android&logoColor=white) ![License](https://img.shields.io/badge/license-Proprietary-red)

A private IoT energy-monitoring platform that brings real-time visibility to residential solar generation, battery status, and home electricity usage—all in a single mobile dashboard.

> **Source code availability:** This repository serves as a project overview only. The full source code, firmware, hardware designs, and backend configurations are intentionally not shared here, as they are maintained privately for proprietary and deployment-specific reasons.

## Screenshot

<img width="320" height="720" alt="Keravolt Mobile App" src="https://github.com/user-attachments/assets/52294e89-b476-4347-9b2b-d2978c23c9f8" />

## What It Does

- **Live Monitoring:** Tracks solar generation, battery state, and household AC load in real time.
- **Dynamic Energy Flow:** Visualizes how power moves between solar, battery, grid, and home loads.
- **Historical Analytics:** Calendar-based daily summaries and interactive charts for spotting trends.
- **Solar & Weather Insights:** Compares live generation against local weather and daylight conditions.
- **Tariff & Cost Awareness:** Separates daily running costs from billing-cycle estimates.
- **Smart Alerts & Notifications:** Sends quiet, useful alerts for anomalies, peak-tariff loads, and connectivity issues.
- **Direct Local & Cloud Access:** Works seamlessly both remotely and locally when offline.
- **System Health & Control:** Displays device health diagnostics and supports gated control modes.

## High-Level Flow

```mermaid
flowchart LR
    SOLAR[Solar & Storage] --> GW[IoT Gateway]
    HOME[Home AC Power] --> GW
    GW --> CLOUD[Cloud Sync]
    GW --> LOCAL[Local Access]
    CLOUD --> APP[Mobile App]
    LOCAL --> APP
```

## Status

Active personal development. Live monitoring, analytics, weather-aware solar insights, smart alerts, and local/cloud synchronization are up and running.

## Safety

This project is a monitoring and prototype control system—not a certified electrical protection device. All electrical work and protection must follow standard professional safety practices.

## License

**Copyright © 2026 Muhammed Rishad K. All rights reserved.**

Proprietary software. No permission is granted to copy, modify, redistribute, or use any part of this project without prior written authorization.
