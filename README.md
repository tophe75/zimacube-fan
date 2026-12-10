# zimacube-fan

ESP32-C3 controller for two 40 mm 5 V PWM fans inside a ZimaCube Pro (ZimaOS).
The C3 is powered by the NAS's USB port and talks to it over USB serial (no Wi-Fi).
The NAS sends the temperatures once a minute; the C3 runs each fan on its own curve.

| Fan | Model | Cools | Built-in curve |
|---|---|---|---|
| 1 | Noctua NF-A4x20 5V PWM | 10G NIC (M.2 module), blowing straight onto its heatsink | ≤ 50 °C → 30 %, rising to 100 % at 75 °C |
| 2 | Noctua NF-A4x10 5V PWM | 4 bay NVMe drives | ≤ 45 °C → 30 %, rising to 100 % at 70 °C |

The curves can be changed in the NAS's config file (firmware 1.1+), see [Host side](#host-side).

## Install

- **Firmware:** flash it from the browser with the **[web installer](https://tophe75.github.io/zimacube-fan/)**
  (desktop Chrome or Edge, C3 on a USB-C data cable). Pick the build for your display. The binaries are
  also on the [Releases](https://github.com/tophe75/zimacube-fan/releases) page (`*.factory.bin`, flash at
  offset 0, e.g. `esptool.py --chip esp32c3 write_flash 0 zimacube-fan-1.2-oled32.factory.bin`).
  To update a C3 that's already in the NAS, see [Updating the firmware in the NAS](#updating-the-firmware-in-the-nas).
- **NAS side:** the host script and its config file, see [Host side](#host-side).

The firmware has no settings and no network: everything site-specific (the Kuma push URL and token,
which NIC and drives to read) lives in a config file on the NAS.

## Parts

| Qty | Part | Notes |
|---|---|---|
| 1 | ESP32-C3 SuperMini | any ESP32-C3 board with native USB works; pin positions differ |
| 1 | Noctua NF-A4x20 **5V** PWM | fan 1, NIC (the thicker one moves more air) |
| 1 | Noctua NF-A4x10 **5V** PWM | fan 2, NVMe bay. 12 V fans don't work: USB gives only 5 V |
| 1 | SSD1306 OLED 128×32, **I2C** (4 pins) | 0.91"; address 0x3C (0x3D is found too). A 0.96" 128×64 works too: use its build |
| 2 | 1 kΩ resistor | in series in each PWM line |
| 2 | 10 kΩ resistor | tach pull-ups to 3V3 |
| 2 | 4-pin fan header (male, 2.54 mm) | to plug the fans in without cutting their leads |
| 1 | USB-C data cable | to the NAS; carries power and serial |

## Wiring

![Wiring diagram](docs/wiring.svg)

### By C3 pin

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

### OLED

| OLED pin | C3 pin |
|---|---|
| GND | GND |
| VCC | **3V3** (not 5V) |
| SCL | GPIO 4 |
| SDA | GPIO 3 |

Check the module's labels: some print the pins as `VCC GND SCL SDA` instead of `GND VCC SCL SDA`.
The modules have their own I2C pull-ups, so no resistors are needed. The display is optional: without
it, the fans work the same.

**Panel size.** Both sizes answer the same on I2C, so the firmware can't tell them apart: there is a
build per size (web installer: pick the card; PlatformIO: env `c3` = 0.91" 128×32, the default, or
`c3_oled64` = 0.96" 128×64). A wrong pick only garbles the screen. The 128×32 layout:

```
NIC  52C  44% 1820rpm
NVMe 40C  30% 1650rpm

data 12s ago
```

### Checking the wiring

With the C3 on a PC, open a serial monitor at 115200 (e.g. `pio device monitor`) and type:

(The web installer's **Logs & Console** works too.)

| Command | Answer when it's right | If not |
|---|---|---|
| `VER?` | `VER 1.2 oled=32` | `oled=` doesn't match your display = flash the other build |
| `PINS?` | `PINS sda=1 scl=1 pullup: sda=1 scl=1` | `sda=0` with the pull-down = that line has no OLED pull-up (not connected / no power); `0` with the pull-up = the line is shorted to GND |
| `I2C?` | `I2C 3c oled=3c` (also restarts the OLED) | `none` = nothing answers; `swapped:3c` = SDA and SCL are swapped; many addresses = SDA is open |
| `T 40 40`, then `T 99 99` | rpm > 0 on both, clearly higher the second time | rpm stays 0 = check that fan's tach wire, its pull-up and the shared GND |
| `T 63 30` | NIC fan 66 %, NVMe fan stays 30 % | the other fan speeds up = the fans are on each other's pins |

## Behaviour

- Full speed at power-up until the first valid temperature, and again for a fan whose temperature
  hasn't arrived for 3 minutes. Never below the curve's minimum.
- A fan without a PWM signal (C3 unplugged or resetting) also runs at full speed: the fan pulls its
  PWM input high itself.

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

## Serial protocol (115200, `\n`-terminated)

| Direction | Line | Meaning |
|---|---|---|
| host → C3 | `T <nic> <nvme>` | temperatures in °C; `-1` = unknown (that fan keeps its fail-safe timer running) |
| host → C3 | `?` | status only |
| C3 → host | `OK <nic%> <nic_rpm> <nvme%> <nvme_rpm> <failsafe>` | `failsafe` 1 = at least one fan has no fresh temperature |
| host → C3 | `VER?` | answers `VER <version> oled=<32\|64>` |
| host → C3 | `C <fan> <tLow> <tHigh> <dutyMin> [<band>]` | 1.1+: set fan 1 (NIC) or 2 (NVMe)'s curve (`band` 1.2+, default 2); answers `CURVE …` or `ERR …`. RAM only: a reset brings back the built-in curve |
| host → C3 | `C?` | 1.1+: answers `CURVE 1 <tLow> <tHigh> <dutyMin> <band> 2 …` (`<band>` 1.2+) |
| bench | `I2C?`, `PINS?` | wiring checks, see [Checking the wiring](#checking-the-wiring) |

## Build and flash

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

## Host side

The C3 has no network and no settings: everything site-specific lives on the NAS.

[`host/kuma-nic-temp.sh`](host/kuma-nic-temp.sh) runs as root on the NAS (e.g. `/DATA/kuma-nic-temp.sh`)
and once a minute:

- reads the NIC temperature and the hottest NVMe drive's Sensor 2 (`temp3_input`; Sensor 1 on
  Samsung 980s sticks at 83–84 °C),
- writes `T <nic> <nvme>` to `/dev/serial/by-id/usb-Espressif*` and reads the C3's reply,
- optionally pushes `NIC 57C 10000Mb eth0, NVMe 38C, fan NIC 49% 2520rpm NVMe 30% 1290rpm` to an
  Uptime Kuma push monitor (the ping value = NIC °C).

Its settings go in `kuma-nic-temp.conf` next to the script, never in the script itself; start from
[`host/kuma-nic-temp.conf.example`](host/kuma-nic-temp.conf.example). The Kuma push URL contains a
secret token, so the file must be root-owned with mode 600 (the script refuses one that others can write).
Without a config file it runs with defaults: fan control only, no Kuma push.

| Setting | Default | |
|---|---|---|
| `KUMA_URL` | empty = no push | the monitor's Push URL up to the `?` |
| `NIC_MAC` | first interface with a temperature sensor | set it if there are several |
| `NVME_PCI` | all NVMe drives | PCI device of the bay switch, to leave a boot drive out |
| `DOWN_AT` | 95 | Kuma "down" at this NIC °C |
| `INTERVAL` | 60 | seconds; the C3 goes to full speed after 180 s without data |
| `NIC_CURVE` | empty = built-in `50 75 30 2` | `<tLow> <tHigh> <dutyMin> [<band>]`, see [Fan curves](#fan-curves) (firmware 1.1+; `band` 1.2+) |
| `NVME_CURVE` | empty = built-in `45 70 30 2` | the same for the NVMe fan |

The curves are sent along with every reading, so a change applies after a restart of the script, and a
C3 reset can't leave it on the built-in curve for more than a minute. If the C3 rejects a curve or doesn't
know the command (firmware 1.0), the script logs it once to the journal (`journalctl -u kuma-nic-temp`).

Install:

```sh
cp kuma-nic-temp.sh kuma-nic-temp.conf.example flash.sh fan-view.sh /DATA/
cd /DATA && cp kuma-nic-temp.conf.example kuma-nic-temp.conf
chown root:root kuma-nic-temp.* flash.sh fan-view.sh && chmod 700 kuma-nic-temp.sh flash.sh fan-view.sh && chmod 600 kuma-nic-temp.conf
# edit kuma-nic-temp.conf, then run it as a service, e.g.:
systemd-run --unit=kuma-nic-temp --collect /DATA/kuma-nic-temp.sh
```

The `trap "" HUP` at the top matters: the C3's port becomes the service's controlling terminal, so
a C3 reset or re-plug would otherwise kill it with SIGHUP.

### Watching the C3 from the NAS

[`host/fan-view.sh`](host/fan-view.sh) (as root, next to `kuma-nic-temp.sh`) shows what the OLED shows,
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
bootloader on command, no button needed. [`host/flash.sh`](host/flash.sh) (as root) does it all:

```sh
/DATA/flash.sh 1.2          # download v1.2 from Releases; display size taken from the C3's VER? answer
/DATA/flash.sh 1.2 oled64   # or name the build
/DATA/flash.sh ./zimacube-fan-1.2-oled32.factory.bin   # or flash a local file
```

It stops the `kuma-nic-temp` service (it holds the port), flashes, checks `VER?` and starts the service
again (a `systemd-run` unit is started the same way, from `kuma-nic-temp.sh` next to `flash.sh`). The
fans run at full speed for the minute or so this takes. It uses `esptool` if it's installed, else a
throwaway `python:3-slim` Docker container (ZimaOS has Docker but no Python). If a flash fails, just run
it again: the C3's ROM bootloader can't be overwritten.
