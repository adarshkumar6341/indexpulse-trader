<p align="center">
  <img src="assets/logo.png" alt="IndexPulse logo" width="128" height="128">
</p>

# IndexPulse (macOS Market Signals Menu Bar App)

A lightweight, native macOS menu bar app (`Swift` / `AppKit`) for tracking **NIFTY 50**, **BANK NIFTY**, **SENSEX**, and **XAU/USD (Gold)** with live intraday charts, technical signals, and optional Dhan API integration.

## Features

- **Menu bar index tracking:** Monitors `NIFTY 50` (NSE), `BANK NIFTY` (NSE), `SENSEX` (BSE), and `XAU/USD` spot gold.
- **Technical signal engine (`SignalEngine`):** Computes **EMA Cross (9/15)** crossovers, **Traditional Floor Pivots (Auto)** from the previous IST session, **Session VWAP (`hlc3`)**, and optional option-chain **OI profile** summaries.
- **Custom chart dashboard:** Renders candlestick/indicator charts and directional indicator votes inside a compact popover/dashboard UI.
- **Dual data feed support:** Uses public market data feeds out of the box, with optional **Dhan API** credentials (`DhanClient` / `DhanSettingsWindow`) stored locally in `UserDefaults` for live OHLC, candles, and OI profiles.
- **Native macOS notifications:** Uses `UserNotifications` for signal alerts.

## Requirements

- macOS 12.0+
- Xcode Command Line Tools (`swiftc`)
- Optional: Dhan API Client ID & JWT Access Token (entered inside app Settings — never hardcoded)

## Build & Run

```bash
./build.sh
open build/IndexPulse.app
```

`build.sh` compiles the Swift sources in `Sources/`, generates `AppIcon.icns` via `scripts/make_icon.swift`, packages `build/IndexPulse.app`, and ad-hoc code-signs the bundle.

## Project Structure

- `Sources/AppDelegate.swift` & `Sources/main.swift` — menu bar lifecycle and notifications
- `Sources/Models.swift` — index symbols, timeframes, settings, and analysis models
- `Sources/SignalEngine.swift` — EMA 9/15 cross, Floor Pivots, VWAP, and indicator votes
- `Sources/MarketDataClient.swift` — fallback market data fetcher
- `Sources/DhanClient.swift` & `Sources/DhanSettingsWindow.swift` — optional Dhan API integration and settings UI
- `Sources/ChartView.swift` & `Sources/DashboardViewController.swift` — chart and dashboard views
- `scripts/make_icon.swift` — app icon generator
- `build.sh` — builds and signs `build/IndexPulse.app`
