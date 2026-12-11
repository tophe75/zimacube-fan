# zimacube-fan

Extra cooling for a **ZimaCube Pro** NAS (ZimaOS): two small 40 mm fans, one on the 10G network card and one
on the NVMe drive bay, driven by an ESP32-C3 board that follows the NAS's own temperature readings.

**Why:** the ZimaCube's 10G NIC and its NVMe drives run hot (the NIC reached 87 °C at idle), and a hot
10GBASE-T NIC drops its link. Two fans aimed straight at them fix that: with fan 1 under a printed vented
lid, blowing down a short duct onto the NIC heatsink, the NIC runs at 52–53 °C.

**How it works:**

```
 ZimaCube (ZimaOS)                         ESP32-C3 (inside the case)
+--------------------------+   USB cable   +--------------------------+
| zimacube-fan service     |-------------->| fan curve per fan        |--> fan 1 -> NIC heatsink
| reads NIC + NVMe temps   |  power and    | PWM speed + rpm readback |--> fan 2 -> NVMe bay
| once a minute            |<--------------| small OLED status screen |
| (optional: Uptime Kuma)  |   fan status  +--------------------------+
+--------------------------+
```

- The C3 is powered by a USB port of the NAS and talks to it over that cable. No Wi-Fi, no network.
- A small service on the NAS sends the temperatures once a minute. The C3 sets each fan's speed from its
  own curve and reports the speeds back. The service can push the values to an
  [Uptime Kuma](https://github.com/louislam/uptime-kuma) monitor.
- **Fail-safe:** the fans run at full speed if the C3 gets no temperatures for 3 minutes, and also if
  the C3 is unplugged or resetting.
- Everything site-specific (the curves, the Kuma URL, which NIC and drives to read) is in one config
  file on the NAS. The firmware has no settings.

| Fan | Model | Cools | Default curve |
|---|---|---|---|
| 1 | Noctua NF-A4x20 5V PWM | 10G NIC (M.2 module): sits under the printed lid and blows down a duct onto its heatsink | ≤ 45 °C → 30 %, rising to 100 % at 65 °C |
| 2 | Noctua NF-A4x10 5V PWM | 4-bay NVMe drives: mounted on the inside of the printed side panel | ≤ 45 °C → 30 %, rising to 100 % at 70 °C |

**Getting started:** buy the [parts](#1-parts), [build and wire](#2-build-and-wire) the controller, then
[install](#3-install) with one command on the NAS. If you use Uptime Kuma, [add a push monitor](#4-uptime-kuma-monitor-optional).
Everything after that is [reference](#reference).

## 1. Parts

| Qty | Part | Notes |
|---|---|---|
| 1 | ESP32-C3 SuperMini | any ESP32-C3 board with native USB works; pin positions differ |
| 1 | Noctua NF-A4x20 **5V** PWM | fan 1, NIC (the thicker one moves more air) |
| 1 | Noctua NF-A4x10 **5V** PWM | fan 2, NVMe bay. 12 V fans don't work: USB gives only 5 V |
| 1 | SSD1306 OLED 128×32, **I2C** (4 pins) | optional. 0.91"; address 0x3C (0x3D is found too). A 0.96" 128×64 works too: use its build |
| 2 | 1 kΩ resistor | in series in each PWM line |
| 2 | 10 kΩ resistor | tach pull-ups to 3V3 |
| 2 | 4-pin fan header (male, 2.54 mm) | to plug the fans in without cutting their leads |
| 1 | USB-C data cable | to the NAS; carries power and serial |

Plus a soldering iron, some wire and heat-shrink.

### Printed parts

In [`cad/`](cad/), as STL. They replace the ZimaCube's top lid and side panel.

| File | Part | Size (mm) |
|---|---|---|
| [`lid.stl`](cad/lid.stl) | top lid with a hex grille and a mount for fan 1 (four Ø3.4 holes on 32 mm, square frame around the fan); held by the ZimaCube's own metal brackets | 220 × 240 × 3.5 |
| [`lid-duct.stl`](cad/lid-duct.stl) | duct that hangs under fan 1 and narrows to a 23 × 25 mm outlet over the NIC heatsink; a 3 mm notch in the outlet steers the air across the fins | 42 × 57 × 44.5 |
| [`side-panel.stl`](cad/side-panel.stl) | side panel with a grille and mount for fan 2 (four Ø3.4 holes on 32 mm), a channel for the 0.91" OLED and a holder for the C3 with a cable channel | 220 × 216.5 × 15.5 |
| [`side-panel-clip.stl`](cad/side-panel-clip.stl) | clip that holds the C3 in the side panel's holder | 18 × 9 × 2 |

- **Material:** PETG (it sits in warm air; PLA softens at 55–60 °C). Printed on a Bambu P1S with 0.2 mm
  layers, 2 walls, 15 % infill, no supports.
- **Hardware:** 4 × M3 screws, about 25–30 mm, through the lid and fan 1 into the duct's flange.

## 2. Build and wire

![Wiring diagram](docs/wiring.svg)

### Wiring by C3 pin

| C3 pin | Goes to | Via |
|---|---|---|
| **5V** | fan 1 +5V (yellow), fan 2 +5V (yellow) | direct |
| **GND** | OLED GND, fan 1 GND (black), fan 2 GND (black) | direct |
| **3V3** | OLED VCC, fan 1 tach pull-up, fan 2 tach pull-up | the pull-ups are 10 kΩ |
| **GPIO 3** | OLED SDA | direct |
| **GPIO 4** | OLED SCL | direct |
| **GPIO 5** | fan 2 PWM (blue) | 1 kΩ in series |
| **GPIO 6** | fan 1 PWM (blue) | 1 kΩ in series |
| **GPIO 7** | fan 1 tach (green) | direct, plus 10 kΩ to 3V3 |
| **GPIO 10** | fan 2 tach (green) | direct, plus 10 kΩ to 3V3 |
| 0, 1, 2, 8, 9, 20, 21 | not used | leave free: 2, 8 and 9 are boot strapping pins, 8 is the onboard LED, 9 the BOOT button |

5V, GND and 3V3 each have only one pin, so join their two or three wires at that pin (solder them
together, or use a small terminal strip). Together the two fans draw well under 0.5 A from USB.

### Fan connectors (both fans the same)

The 4-pin PWM connector, in wire order (pin 1 = the black wire; the 3-pin part of the connector
holds pins 1–3, PWM is the extra 4th pin):

| Pin | Noctua wire | Signal | Fan 1 · NIC | Fan 2 · NVMe |
|---|---|---|---|---|
| 1 | black | GND | GND | GND |
| 2 | yellow | +5 V | 5V | 5V |
| 3 | green | tach (2 pulses per turn, open collector) | GPIO 7 + 10 kΩ to 3V3 | GPIO 10 + 10 kΩ to 3V3 |
| 4 | blue | PWM (25 kHz) | 1 kΩ → GPIO 6 | 1 kΩ → GPIO 5 |

- **Tach** is open collector: the fan only pulls it to GND, so the 10 kΩ pull-up to **3V3** sets
  the high level. Never pull it up to 5V: the C3's pins aren't 5 V tolerant.
- **PWM:** the fan pulls its PWM input up itself. The 1 kΩ limits the current into the C3 pin.
  Without a signal (C3 unplugged or resetting) the fan runs at full speed.

### OLED (optional)

| OLED pin | C3 pin |
|---|---|
| GND | GND |
| VCC | **3V3** (not 5V) |
| SCL | GPIO 4 |
| SDA | GPIO 3 |

Check the module's labels: some print the pins as `VCC GND SCL SDA` instead of `GND VCC SCL SDA`.
The modules have their own I2C pull-ups, so no resistors are needed. Without a display the fans work
the same.

**Panel size.** Both sizes answer the same on I2C, so the firmware can't tell them apart: there is a
build per size (0.91" 128×32 is the default, 0.96" 128×64 the other). A wrong pick only garbles the
screen. The 128×32 layout:

```
NIC  52C  44% 1820rpm
NVMe 40C  30% 1650rpm

data 12s ago
```

### Checking the wiring (optional, on a PC)

The installer in step 3 flashes the C3 for you, so you can wire it and go straight to the NAS. To test it
on the bench first, flash it with the **[web installer](https://tophe75.github.io/zimacube-fan/)**
(desktop Chrome or Edge), open its **Logs & Console** (or any serial monitor at 115200) and type:

| Command | Answer when it's right | If not |
|---|---|---|
| `VER?` | `VER 1.3 oled=32` | `oled=` doesn't match your display = flash the other build |
| `PINS?` | `PINS sda=1 scl=1 pullup: sda=1 scl=1` | `sda=0` with the pull-down = that line has no OLED pull-up (not connected / no power); `0` with the pull-up = the line is shorted to GND |
| `I2C?` | `I2C 3c oled=3c` (also restarts the OLED) | `none` = nothing answers; `swapped:3c` = SDA and SCL are swapped; many addresses = SDA is open |
| `T 40 40`, then `T 99 99` | rpm > 0 on both, clearly higher the second time | rpm stays 0 = check that fan's tach wire, its pull-up and the shared GND |
| `T 63 30` | NIC fan 93 % (66 % before 1.3), NVMe fan stays 30 % | the other fan speeds up = the fans are on each other's pins |

### Mounting

- **Fan 1 (NIC):** screw it under the printed [lid](#printed-parts), with the duct below it, so the duct's
  outlet sits over the NIC heatsink, then fit the lid in place of the stock one.
- **Fan 2 (NVMe):** on the inside of the printed [side panel](#printed-parts), over its grille.
- **The C3:** in the side panel's holder, held by the clip; the OLED goes in the panel's display channel.
  Insulate bare leads from the chassis metal, and plug the C3 into a USB port of the NAS.

## 3. Install

With the C3 plugged into the NAS, run this on the NAS (SSH, as a user that can sudo):

```sh
curl -fsSL https://raw.githubusercontent.com/tophe75/zimacube-fan/main/install.sh | sudo bash
```

It:

1. installs the service script, its config, `fan-view.sh`, `flash.sh` and `uninstall.sh` to `/DATA/zimacube-fan/`,
2. creates the config with the default curves and asks for an optional Uptime Kuma push URL
   (see [step 4](#4-uptime-kuma-monitor-optional); Enter skips it),
3. flashes the C3 with the latest firmware unless it already runs it (a blank C3 too: it asks which display),
4. runs the script as the systemd service `zimacube-fan`, which starts at boot and survives ZimaOS updates,
5. shows the C3's first answer.

That's it. To see it working: `sudo /DATA/zimacube-fan/fan-view.sh` (see
[Watching the C3 from the NAS](#watching-the-c3-from-the-nas)), or the OLED.

| To | Run |
|---|---|
| update (scripts and firmware) | the same install command again; your config is kept |
| change the curves or Kuma URL | edit `/DATA/zimacube-fan/zimacube-fan.conf`, then `sudo systemctl restart zimacube-fan` |
| uninstall | `sudo /DATA/zimacube-fan/uninstall.sh` (`--purge` also deletes the folder) |
| see the log | `journalctl -u zimacube-fan` |

Installer options (e.g. a given version, no flashing): see the top of [`install.sh`](install.sh), used as
`| sudo ZCF_NO_FLASH=1 bash`.

## 4. Uptime Kuma monitor (optional)

The service can report to [Uptime Kuma](https://github.com/louislam/uptime-kuma) once a minute. You
get the NIC temperature as a chart, both fans' speed in every heartbeat's message, and an alert if the
NIC gets too hot or the service stops reporting. Skip this if you don't use Kuma: the fans work the same.

1. In Kuma: **Add New Monitor**, Monitor Type **Push**.
2. **Friendly Name** e.g. `NAS fans`. **Heartbeat Interval** `120` (the service pushes every 60 s, so one
   missed push doesn't alert). **Retries** `1`.
3. Copy the **Push URL** it shows, something like
   `https://kuma.example.com/api/push/AbCdEf123?status=up&msg=OK&ping=`, add your notifications and
   **Save**.
4. Give the URL to the service:
   - **New install:** paste it when the installer asks (the input is hidden; the part from `?` on is
     cut off for you). Easiest is to create the monitor before running step 3.
   - **Already installed:** add it to the config, up to but not including the `?`, then restart:

     ```sh
     sudo nano /DATA/zimacube-fan/zimacube-fan.conf     # KUMA_URL='https://kuma.example.com/api/push/AbCdEf123'
     sudo systemctl restart zimacube-fan
     ```

The monitor turns green within a minute. What it shows:

| In Kuma | Is |
|---|---|
| status | **up**; **down** when the NIC reaches `DOWN_AT` (95 °C), or when no push arrives within the heartbeat interval (service stopped, NAS down) |
| response time chart | the NIC temperature in °C (Kuma labels it ms) |
| message | `NIC 57C 10000Mb eth0, NVMe 38C, fan NIC 49% 2520rpm NVMe 30% 1290rpm`; `FAILSAFE` is added when a fan runs at full speed for lack of data |

The Push URL contains a secret token: anyone with it can push to your monitor. The config file is
root-only (mode 600) for that reason; don't paste the URL into issues or logs.

## Reference

- [Settings](#settings)
- [Fan curves](#fan-curves)
- [Fail-safe behaviour](#fail-safe-behaviour)
- [Watching the C3 from the NAS](#watching-the-c3-from-the-nas)
- [Updating the firmware in the NAS](#updating-the-firmware-in-the-nas)
- [Other ways to flash](#other-ways-to-flash)
- [What runs on the NAS](#what-runs-on-the-nas)
- [Manual install](#manual-install)
- [Serial protocol](#serial-protocol)
- [Building the firmware](#building-the-firmware)

### Settings

All settings are in `/DATA/zimacube-fan/zimacube-fan.conf` and explained in
[`host/zimacube-fan.conf.example`](host/zimacube-fan.conf.example). The Kuma push URL contains a secret
token, so the file is root-owned with mode 600 (the script refuses one that others can write).
After a change: `sudo systemctl restart zimacube-fan`.

| Setting | Default | |
|---|---|---|
| `KUMA_URL` | empty = no push | the monitor's Push URL up to the `?` |
| `NIC_MAC` | first interface with a temperature sensor | set it if there are several |
| `NVME_PCI` | all NVMe drives | PCI device of the bay switch, to leave a boot drive out |
| `DOWN_AT` | 95 | Kuma "down" at this NIC °C |
| `INTERVAL` | 60 | seconds; the C3 goes to full speed after 180 s without data |
| `NIC_CURVE` | `45 65 30 2` | `<tLow> <tHigh> <dutyMin> [<band>]`, see [Fan curves](#fan-curves) |
| `NVME_CURVE` | `45 70 30 2` | the same for the NVMe fan |

What Kuma shows: see [Uptime Kuma monitor](#4-uptime-kuma-monitor-optional).

### Fan curves

A curve is four numbers, `<tLow> <tHigh> <dutyMin> <band>`, e.g. `45 65 30 2`:

| | Example | Meaning |
|---|---|---|
| `tLow` | 45 | up to this °C the fan stays at `dutyMin` |
| `tHigh` | 65 | at this °C and above the fan runs at 100 % |
| `dutyMin` | 30 | the lowest speed, in % |
| `band` | 2 | dead band in °C (firmware 1.2+, default 2; 0 = off) |

In between the speed rises in a straight line: `duty = dutyMin + (t − tLow) × (100 − dutyMin) / (tHigh − tLow)`,
here 3.5 % per °C. Steeper (lower `tHigh`) settles cooler but louder; flatter settles warmer and quieter.

**Dead band.** The sensors report whole degrees, so a temperature sitting on a boundary flips between two
values and the fan would follow every flip (more air cools it a degree, less air warms it again). With a
band, the fan speeds up as soon as the temperature rises, but slows down only once it has fallen `band` °C
below the reading that set its speed. With `band` 2, a 52 ↔ 53 °C wobble keeps the fan at its 53 °C speed;
at 51 °C it steps down to the 52 °C speed. The cost: the fan can run one step faster than strictly needed.

The service sends the curves along with every reading. The C3 keeps them in RAM only, so after a C3
reset it runs its built-in curves (the defaults above) for at most a minute. If the C3 rejects a curve or
doesn't know the command (firmware 1.0), the script logs it once to the journal.

### Fail-safe behaviour

- Full speed at power-up until the first valid temperature, and again for a fan whose temperature
  hasn't arrived for 3 minutes (service stopped, NAS hung, sensor unreadable). Never below the curve's
  minimum.
- A fan without a PWM signal (C3 unplugged or resetting) also runs at full speed: the fan pulls its
  PWM input high itself.

### Watching the C3 from the NAS

`sudo /DATA/zimacube-fan/fan-view.sh` ([`host/fan-view.sh`](host/fan-view.sh)) shows what the OLED shows,
refreshed every 5 s, plus the curves the C3 is using. Handy when the NAS is closed up:

```
NIC   53C  58% 3060rpm
NVMe  39C  30% 1350rpm
data ok
CURVE 1 45 65 30 2 2 45 70 30 2   08:41:05
```

The temperatures are the NAS's current readings; the fan % comes from the reading the script sent up to
a minute ago, with the dead band applied, so `52C 58%` is normal. The rpm moves in 30 rpm steps (2 tach
pulses per turn, counted over 1 s). It shares the port with the running script; a collision only costs
one retry there or one `--` refresh here.

### Updating the firmware in the NAS

The C3 can be flashed where it is, over the same USB cable: its native USB port puts it into the
bootloader on command, no button needed. Running the installer again does it, or
[`host/flash.sh`](host/flash.sh) on its own (as root):

```sh
/DATA/zimacube-fan/flash.sh latest       # latest release; display size taken from the C3's VER? answer
/DATA/zimacube-fan/flash.sh 1.3 oled64   # a given release and build
/DATA/zimacube-fan/flash.sh ./zimacube-fan-1.3-oled32.factory.bin   # a local file
```

It stops the `zimacube-fan` service (it holds the port), flashes, checks `VER?` and starts the service
again. The fans run at full speed for the minute or so this takes. It uses `esptool` if it's installed,
else a throwaway `python:3-slim` Docker container (ZimaOS has Docker but no Python). If a flash fails,
just run it again: the C3's ROM bootloader can't be overwritten.

### Other ways to flash

- The **[web installer](https://tophe75.github.io/zimacube-fan/)** (desktop Chrome or Edge, C3 plugged
  into the PC): pick the card for your display size.
- The `*.factory.bin` files from [Releases](https://github.com/tophe75/zimacube-fan/releases), written at
  offset 0: `esptool.py --chip esp32c3 write_flash 0 zimacube-fan-<version>-oled32.factory.bin`.

### What runs on the NAS

[`host/zimacube-fan.sh`](host/zimacube-fan.sh) runs as root, as the service `zimacube-fan`
([`host/zimacube-fan.service`](host/zimacube-fan.service)), and once a minute:

- reads the NIC temperature and the hottest NVMe drive's Sensor 2 (`temp3_input`; Sensor 1 on
  Samsung 980s sticks at 83–84 °C),
- writes the curves and `T <nic> <nvme>` to `/dev/serial/by-id/usb-Espressif*` and reads the C3's reply,
- optionally pushes the result to an Uptime Kuma push monitor.

**Where the files live.** The installer puts the scripts and the config in `/DATA/zimacube-fan/` and the
service unit in `/etc/systemd/system/`. On ZimaOS those are the places that survive OS updates: `/DATA`
is the data disk, and `/etc` is kept across updates (tested with ZimaOS 1.8.0 → 1.8.1). The rest of the
system comes from the OS image and may be replaced by an update, so don't move the scripts to e.g.
`/usr/local` or `/opt`.

The `trap "" HUP` at the top of the script matters: the C3's port becomes its controlling terminal, so a
C3 reset or re-plug would otherwise kill it with SIGHUP.

### Manual install

Without the installer: copy the files from `host/` to `/DATA/zimacube-fan/` (or another folder under
`/DATA`, see [What runs on the NAS](#what-runs-on-the-nas)), flash the C3 ([Other ways to flash](#other-ways-to-flash)
or `flash.sh latest`), then

```sh
cd /DATA/zimacube-fan && cp zimacube-fan.conf.example zimacube-fan.conf
chown root:root * && chmod 700 *.sh && chmod 600 zimacube-fan.conf
cp zimacube-fan.service /etc/systemd/system/   # fix ExecStart if the folder differs
systemctl daemon-reload && systemctl enable --now zimacube-fan
```

### Serial protocol

115200 baud, `\n`-terminated lines.

| Direction | Line | Meaning |
|---|---|---|
| host → C3 | `T <nic> <nvme>` | temperatures in °C; `-1` = unknown (that fan keeps its fail-safe timer running) |
| host → C3 | `?` | status only |
| C3 → host | `OK <nic%> <nic_rpm> <nvme%> <nvme_rpm> <failsafe>` | `failsafe` 1 = at least one fan has no fresh temperature |
| host → C3 | `VER?` | answers `VER <version> oled=<32\|64>` |
| host → C3 | `C <fan> <tLow> <tHigh> <dutyMin> [<band>]` | 1.1+: set fan 1 (NIC) or 2 (NVMe)'s curve (`band` 1.2+, default 2); answers `CURVE …` or `ERR …`. RAM only: a reset brings back the built-in curve |
| host → C3 | `C?` | 1.1+: answers `CURVE 1 <tLow> <tHigh> <dutyMin> <band> 2 …` (`<band>` 1.2+) |
| bench | `I2C?`, `PINS?` | wiring checks, see [Checking the wiring](#checking-the-wiring-optional-on-a-pc) |

### Building the firmware

PlatformIO, Arduino-ESP32 core **3.3.13** (pioarduino 55.03.313, pinned in `platformio.ini`).
On Windows the core's libs archive has paths over 260 characters, so use a short core dir
(or enable long paths):

```powershell
$env:PLATFORMIO_CORE_DIR = 'C:\pio'
pio run -t upload                  # 0.91" 128x32 build (env c3)
pio run -e c3_oled64 -t upload     # 0.96" 128x64 build
pio device monitor
```

Arduino IDE also works: board "ESP32C3 Dev Module", USB CDC On Boot = Enabled,
libraries Adafruit SSD1306 + Adafruit GFX. Set `OLED_HEIGHT` at the top of the sketch (it defaults to 64 there).

**Web installer:** `docs/` is the GitHub Pages site ([ESP Web Tools](https://esphome.github.io/esp-web-tools/)).
For a new version, copy each env's `.pio/build/<env>/firmware.factory.bin` to
`docs/firmware/zimacube-fan-<version>-oled32|oled64.factory.bin`, and update the paths and `version` in
`docs/manifest-oled32.json` / `manifest-oled64.json` and `FW_VERSION` in the sketch.
