# Xiaomi Surge MCA Bypass Charging Module

[![GitHub Release](https://img.shields.io/github/v/release/cramqin/Xiaomi17BypassChargingModule?style=flat-square)](https://github.com/cramqin/Xiaomi17BypassChargingModule/releases)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPLv3-blue.svg?style=flat-square)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-Android%20%7C%20KernelSU%20%7C%20Magisk%20%7C%20APatch-green.svg?style=flat-square)](#)

> **True hardware bypass charging for Xiaomi 17, Xiaomi 15 series, and modern devices powered by Snapdragon 8 Elite / Xiaomi Surge MCA charging architecture.**

---

<div align="center">
  <table>
    <tr>
      <th align="center">⚡ Bypass Active (True 0 mA Pass-Through)</th>
      <th align="center">🔋 Normal Fast Charging</th>
    </tr>
    <tr>
      <td><img src="assets/screenshot_bypass_active.jpg" width="340" alt="Bypass Active"></td>
      <td><img src="assets/screenshot_fast_charging.jpg" width="340" alt="Fast Charging"></td>
    </tr>
    <tr>
      <th colspan="2" align="center">🧊 Smart Automation & Thermal Cooldown</th>
    </tr>
    <tr>
      <td colspan="2" align="center"><img src="assets/screenshot_smart_automation.jpg" width="340" alt="Smart Automation"></td>
    </tr>
  </table>
</div>

---

## ⚡ The Breakthrough: Why Traditional Bypass Methods Failed

On standard Qualcomm or generic Android devices, traditional power management methods attempt to stop charging by writing `0` to legacy nodes:
```bash
echo 0 > /sys/class/power_supply/battery/charging_enabled
echo 1 > /sys/class/power_supply/battery/input_suspend
```

On modern Xiaomi flagships (such as the **Xiaomi 17** series running HyperOS and the Snapdragon 8 Elite platform), these generic methods **do not work**. Xiaomi replaced standard Linux battery drivers with a proprietary **Surge MCA (Multi-Cell Architecture)** subsystem:
* Kernel modules: `mca_charge_interface.ko`, `mca_voter.ko`, `mca_strategy_buckchg.ko`, `mca_quick_charge.ko`
* Native AIDL HAL: `vendor.xiaomi.hardware.micharge-service`

### The MCA Voter Architecture
Instead of single integer toggles, Xiaomi MCA drivers use an internal arbiter voting matrix. Writes without a voter name and target type are discarded. 

By disassembling `mca_charge_interface.ko` and inspecting the voter arbitration tables, we discovered the exact voting protocol accepted by the kernel:

```text
[voter_client] [target_subsystem] [state]
```

* **Voter Client:** Any identifier (e.g. `bypass`, `test`, `user`)
* **Target Subsystems:** `all`, `buck`, `main_buck`, `aux_buck`, `quick`, `quick_main`, `quick_aux`, `div1`, `div2`, `div4`
* **State:** `0` (Disable charging / Pass-through mode), `1` (Enable charging)

### Hardware Bypass Command
```bash
# Activate pure hardware bypass (Zero battery current, power direct from USB):
echo "bypass all 0" > /sys/class/xm_power/charger/charge_interface/charge_enable

# Restore normal fast charging:
echo "bypass all 1" > /sys/class/xm_power/charger/charge_interface/charge_enable
```

---

## 📊 Live Verification & Benchmarks

Tested and verified live on **Xiaomi 17** connected to a high-wattage smart charger:

| Metric | Normal Fast Charging | True Bypass Mode (`bypass all 0`) |
| :--- | :--- | :--- |
| **Battery Current (`current_now`)** | `-2,274,000 µA` (~2.3A - 4.5A) | **`0 µA` (0.00 mA)** |
| **Battery Level (`capacity`)** | Rapidly climbs | **Frozen (Exact percentage held)** |
| **Wall Charger Power** | 25W – 65W+ | **~2.5W – 4.0W** (Idle) / **~6W – 10W** (Gaming load) |
| **Battery Heat** | Rises quickly (37°C – 43°C+) | **Cools down to ambient temperature** |

> **Result:** The battery is completely bypassed. 100% of device operational power (screen, CPU, GPU, modem, RAM) is drawn directly from the USB cable without putting a single milliampere into or taking energy out of the battery cells.

---

## 🚀 Features

- **True Hardware Pass-Through:** Eliminates battery heat and degradation during gaming or heavy workloads by drawing power directly from USB.
- **🎨 Integrated WebUI Dashboard:** Responsive dark dashboard integrated into KernelSU and APatch module view (and accessible in any browser via `su -c xm-bypass web`).
- **🧊 Zero-Wakelock Smart Automation (`bypass_daemon.sh`):**
  - **Auto Game Detection:** Automatically detects foreground games (e.g. Genshin Impact, MLBB, PUBG, etc.) and engages bypass immediately.
  - **Thermal Cutoff & Cooldown Recovery:** Automatically triggers bypass if battery temp hits your cutoff (e.g. `42°C`), and resumes charging once cooled down to recovery threshold (e.g. `38°C`).
  - **Battery Level Pass-Through:** Automatically locks into pass-through mode when battery hits your target (e.g. `80%`). Operates even with screen OFF to protect battery health and prevent overnight degradation!
  - **Screen-State Independent:** Bypass engages and holds regardless of whether the screen is on or locked.
  - **Plug/Unplug Watchdog:** Automatically releases bypass votes when USB is unplugged.
- **Root Manager Compatibility:** Works seamlessly on **KernelSU**, **Magisk**, and **APatch**.
- **CLI Utility (`xm-bypass`):** Control via terminal (`xm-bypass status|target|temp|game-add|web`). Manual `on/off` toggles were removed in v1.7.0 — bypass is fully automatic.
- **Zero-Install Standalone Option:** Includes `scripts/standalone_bypass.sh` for direct execution via ADB/Shizuku/Termux without flashing.

---

## 📦 Installation

### Method 1: Magisk / KernelSU / APatch (Recommended)
1. Download the latest `Xiaomi-Surge-MCA-Bypass-v*.zip` from [Releases](https://github.com/cramqin/Xiaomi17BypassChargingModule/releases).
2. Open your root manager app (**KernelSU**, **Magisk**, or **APatch**).
3. Navigate to **Modules** -> **Install from storage**.
4. Select the `.zip` file and reboot your device.

### Method 2: Standalone Shell Script
If you do not want to install a systemless module, you can run the standalone script directly:
```bash
su -c 'sh /path/to/scripts/standalone_bypass.sh on'    # Turn ON bypass
su -c 'sh /path/to/scripts/standalone_bypass.sh off'   # Resume charging
su -c 'sh /path/to/scripts/standalone_bypass.sh status'# View status
```

---

## 💻 CLI Usage (`xm-bypass`)

Once installed, execute `xm-bypass` in any terminal with root:

```bash
# Check current status, current draw, temperature, and voter state:
su -c xm-bypass status

# Immediately activate hardware bypass mode:
su -c xm-bypass on

# Restore normal fast charging:
su -c xm-bypass off

# Set thermal protection cutoff (42°C) and cooldown recovery (38°C):
su -c xm-bypass temp 42 38

# Set battery percentage pass-through target (e.g. 80%, works with screen off):
su -c xm-bypass target 80

# Background daemon management:
su -c xm-bypass daemon status
su -c xm-bypass daemon restart
su -c xm-bypass log
```

### Example Status Output:
```text
=============================================
  Xiaomi Surge MCA Bypass Charging Status
=============================================
  Device Battery:     52% (Charging)
  Temperature:        36.8°C
  Battery Voltage:    3.98 V
  USB Power Supply:   ONLINE (Connected)
---------------------------------------------
  Current Flow:       0 mA [TRUE BYPASS ACTIVE]
---------------------------------------------
  MCA Voter Matrix:
    buck eff_client:bypass 0
    quick eff_client:bypass 0
---------------------------------------------
  Daemon Status:      RUNNING (PID 2410)
  Thermal Limit:      42.0°C (Resume at 38.0°C)
  Battery Target:     80% (Pass-through active)
=============================================
```

---

## ⚙️ Configuration (`xm_bypass.conf`)

Configuration is stored at `/data/adb/xm_bypass/xm_bypass.conf`:

```ini
# 1 = Enable automatic daemon monitoring, 0 = Manual control only
AUTO_BYPASS_ENABLED=1

# Thermal cutoff (in tenths of °C: 420 = 42.0°C)
TEMP_LIMIT=420

# Thermal recovery threshold to resume charging (380 = 38.0°C)
TEMP_RESUME=380

# 1 = Battery level pass-through enabled (works even with screen OFF)
BATTERY_BYPASS_ENABLED=1

# Target battery percentage to engage pass-through (e.g. 80%)
BATTERY_BYPASS_LEVEL=80

# Check intervals in seconds
CHECK_INTERVAL_CHARGING=3
CHECK_INTERVAL_DISCHARGING=30
```

---

## 📱 Hardware & Device Compatibility

| Device | Platform | Status |
| :--- | :--- | :--- |
| **Xiaomi 17** | Snapdragon 8 Elite (SM8750) | **Fully Verified & Tested** |
| **Xiaomi 17 Pro / Pro Max / Ultra** | Snapdragon 8 Elite | Supported (Surge MCA) |
| **Xiaomi 15 / 15 Pro / 15 Ultra** | Snapdragon 8 Elite | Supported (Surge MCA) |
| **Redmi K80 / K80 Pro** | Snapdragon 8 Gen 3 / 8 Elite | Supported (Surge MCA) |

---

## ⚖️ License

This project is licensed under the **GNU General Public License v3.0** (GPL-3.0). See [LICENSE](LICENSE) for details.

Developed by **cramqin** with AI-assisted kernel reverse engineering and live hardware verification.
