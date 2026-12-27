# Smart Solar & Grid Monitoring and Control System

![Status](https://img.shields.io/badge/status-active%20development-orange) ![Platform](https://img.shields.io/badge/platform-Android-3DDC84?logo=android&logoColor=white) ![License](https://img.shields.io/badge/license-Proprietary-red)

**See your home's solar generation, battery and electricity use in one Android app.**

A private IoT energy-monitoring platform for residential solar, with live data, history, smart alerts and gated control modes, available through both cloud and local access.

> [!NOTE]
> This repository is a **project showcase only**. Source code, firmware, hardware designs and backend configurations are maintained privately for proprietary and deployment-specific reasons.

[Features](#features) · [Screenshots](#screenshots) · [Architecture](#architecture) · [Status](#status) · [Safety](#safety) · [License](#license)

## Features

| Area | What you get |
|---|---|
| **Live monitoring** | Real-time solar generation, battery state and household AC load |
| **Energy flow** | A dynamic view of power moving between solar, battery, grid and home |
| **History** | Calendar-based daily summaries and interactive trend charts |
| **Solar & weather** | Live generation compared with local weather and daylight conditions |
| **Costs** | Daily running costs, shown separately from billing-cycle estimates |
| **Alerts** | Quiet notifications for anomalies, peak-tariff loads and connectivity issues |
| **Access** | Remote access through the cloud, and direct local access when offline |
| **Health & control** | Device diagnostics and gated control modes |

## Screenshots

### Monitoring

<table>
  <tr>
    <td align="center"><img src="screenshots/01_overview.png" width="210" alt="Overview screen" /><br/><sub><b>Overview</b></sub></td>
    <td align="center"><img src="screenshots/05_solar.png" width="210" alt="Solar performance screen" /><br/><sub><b>Solar Performance</b></sub></td>
    <td align="center"><img src="screenshots/06_battery.png" width="210" alt="Battery bank screen" /><br/><sub><b>Battery Bank</b></sub></td>
    <td align="center"><img src="screenshots/02_graphs.png" width="210" alt="Energy and graphs screen" /><br/><sub><b>Energy & Graphs</b></sub></td>
  </tr>
</table>

### Insights and control

<table>
  <tr>
    <td align="center"><img src="screenshots/04_insights.png" width="210" alt="Energy insights screen" /><br/><sub><b>Energy Insights</b></sub></td>
    <td align="center"><img src="screenshots/03_control.png" width="210" alt="Grid control screen" /><br/><sub><b>Grid Control</b></sub></td>
    <td align="center"><img src="screenshots/07_notifications.png" width="210" alt="Notifications screen" /><br/><sub><b>Notifications</b></sub></td>
    <td align="center"><img src="screenshots/08_system_health.png" width="210" alt="System health screen" /><br/><sub><b>System Health</b></sub></td>
  </tr>
</table>

## Architecture

```mermaid
flowchart LR
    SOLAR[Solar & Storage] --> GW[IoT Gateway]
    HOME[Home AC Power] --> GW
    GW --> CLOUD[Cloud Sync]
    GW --> LOCAL[Local Access]
    CLOUD --> APP[Android App]
    LOCAL --> APP
```

## Status

🚧 **Active personal development.**

Up and running today:

- Live monitoring and analytics
- Weather-aware solar insights
- Smart alerts
- Local and cloud synchronization

## Safety

> [!WARNING]
> This is a monitoring and prototype control system, **not a certified electrical protection device**. All electrical work and protection must follow standard professional safety practices. For this reason, the circuit design is not shared.

## License

**Copyright © 2026 Muhammed Rishad K. All rights reserved.**

This is proprietary software. No permission is granted to copy, modify, redistribute or use any part of this project without prior written authorization.
