// zimacube-fan: ESP32-C3 controller for two 40 mm fans inside a ZimaCube Pro NAS.
//   Fan 1 "NIC":  Noctua NF-A4x20 5V PWM blowing straight onto the 10G NIC module's heatsink.
//   Fan 2 "NVMe": Noctua NF-A4x10 5V PWM blowing over the 4 bay NVMe drives.
//   Swap them by swapping the plugs; each fan follows its own temperature.
//
// Board:     ESP32-C3 (e.g. SuperMini), Arduino-ESP32 core 3.x.
//            Tools > USB CDC On Boot = Enabled (Serial = the native USB port).
//            Or PlatformIO: platformio.ini in this folder (pioarduino platform = core 3.x).
// Libraries: Adafruit SSD1306, Adafruit GFX (Library Manager).
// Power:     both fans from the C3's 5V pin (USB VBUS); together well under 0.5 A.
//
// Wiring per fan (Noctua colours):
//   black  GND   -> GND
//   yellow +5V   -> 5V
//   green  tach  -> tach pin, plus 10k pull-up to 3V3
//   blue   PWM   -> PWM pin through a 1k series resistor
//   Fan 1: PWM GPIO 6, tach GPIO 7.   Fan 2: PWM GPIO 5, tach GPIO 10.
//   OLED SSD1306 I2C: VCC 3V3, GND, SDA GPIO 3, SCL GPIO 4 (moved Dec 7).
//   Panel size: 0.91" 128x32 (OLED_HEIGHT=32, PlatformIO env c3) or 0.96" 128x64 (env c3_oled64;
//   also the default in the Arduino IDE).
//   Both answer the same on I2C, so the size can't be detected: build for the one you fit.
//
// Serial protocol (115200, lines end in \n):
//   host -> "T <nic> <nvme>"   temperatures in degrees C; -1 = unknown
//   host -> "?"                status only
//   host -> "VER?"             "VER <firmware version> oled=<32|64>"
//   host -> "C <fan> <tLow> <tHigh> <dutyMin> [<band>]"   set a fan's curve (fan 1 = NIC, 2 = NVMe):
//                              dutyMin % up to tLow C, rising to 100 % at tHigh C. band = dead band
//                              in C (default DEFAULT_BAND, 0 or 1 = off): the fan speeds up as soon as
//                              the temperature rises, but slows down only once it has fallen band C
//                              below the reading that set its speed, so a 1 C wobble keeps it steady.
//                              Answers "CURVE <fan> <tLow> <tHigh> <dutyMin> <band>" or "ERR <reason>".
//                              RAM only: after a reset the built-in curves apply again, so
//                              the host script sends its curves with every reading.
//   host -> "C?"               "CURVE 1 <tLow> <tHigh> <dutyMin> <band> 2 <tLow> <tHigh> <dutyMin> <band>"
//   host -> "I2C?"             bench: "I2C <addrs hex> oled=<addr|no>", re-inits the OLED
//                              (if empty, also scans with SDA/SCL swapped: "swapped:<addr>")
//   host -> "PINS?"            bench: "PINS sda=<0|1> scl=<0|1>" with internal pull-downs;
//                              1 = the OLED module's pull-up is there, i.e. it's connected and powered
//                              then "pullup: sda=<0|1> scl=<0|1>" with internal pull-ups; 0 = line held low
//   ESP  -> "OK <nic%> <nic_rpm> <nvme%> <nvme_rpm> <failsafe 0|1>"
//
// Safety: each fan runs at full speed at power-up until its first valid temperature,
// and again if none has arrived for DATA_TIMEOUT_MS. No fan goes below its curve's minimum.

#include <Wire.h>
#include <Adafruit_GFX.h>
#include <Adafruit_SSD1306.h>

#define FW_VERSION "1.3"

const int PIN_SDA = 3;
const int PIN_SCL = 4;
const unsigned long DATA_TIMEOUT_MS = 180000UL;   // 3 min without data -> full speed
const int PULSES_PER_REV = 2;
const uint32_t PWM_FREQ = 25000;                   // Intel 4-pin spec
const uint8_t  PWM_BITS = 8;
const int DEFAULT_BAND = 2;                        // dead band in C, see "C" above

struct Fan {
  const char *name;
  int pinPwm, pinTach;
  int tLow, tHigh;          // curve: tLow -> dutyMin, tHigh -> 100 %
  int dutyMin;
  int band;                 // dead band in C; <= 1 = off
  // state
  volatile uint32_t pulses;
  volatile uint32_t lastPulseUs;
  int temp;                 // last reading (shown on the OLED)
  int tCurve;               // temperature the curve uses: temp held by the dead band
  bool gotData;
  unsigned long lastDataMs;
  int duty;
  int rpm;
};

// Built-in curves (the host can replace them with "C"): the NIC throttles/flaps in the 80s;
// the Samsung 980s throttle around 80 C.
Fan fans[2] = {
  {"NIC",  6, 7,  45, 65, 30, DEFAULT_BAND},
  {"NVMe", 5, 10, 45, 70, 30, DEFAULT_BAND},
};

#ifndef OLED_HEIGHT
#define OLED_HEIGHT 64                          // 32 for the 0.91" panel (Arduino IDE: change it here)
#endif
Adafruit_SSD1306 oled(128, OLED_HEIGHT, &Wire, -1);
bool haveOled = false;
uint8_t oledAddr = 0;
String line;

static inline void countPulse(Fan &f) {
  uint32_t now = micros();
  if (now - f.lastPulseUs > 2000) {   // debounce PWM noise (max ~5000 rpm = 6 ms/pulse)
    f.pulses = f.pulses + 1;
    f.lastPulseUs = now;
  }
}
// No IRAM_ATTR: in core 3.x GPIO ISRs only need IRAM with CONFIG_ARDUINO_ISR_IRAM (off by default,
// micros() itself is in flash), and this sketch never writes flash. The .ino preprocessor
// would also drop the attribute, since its generated prototypes do not carry it.
void onTach0() { countPulse(fans[0]); }
void onTach1() { countPulse(fans[1]); }

bool failsafe(const Fan &f) {
  return !f.gotData || (millis() - f.lastDataMs > DATA_TIMEOUT_MS);
}

int curve(const Fan &f) {
  if (f.tCurve <= f.tLow)  return f.dutyMin;
  if (f.tCurve >= f.tHigh) return 100;
  return f.dutyMin + (f.tCurve - f.tLow) * (100 - f.dutyMin) / (f.tHigh - f.tLow);
}

void applyDuty(Fan &f) {
  f.duty = failsafe(f) ? 100 : curve(f);
  ledcWrite(f.pinPwm, (uint32_t)f.duty * ((1u << PWM_BITS) - 1) / 100);
}

void setTemp(Fan &f, int t) {
  if (t > 0 && t < 150) {
    // Dead band: keep tCurve within [t, t + band - 1]. Rising follows at once; falling only
    // moves it once t is band C below. Fresh start (or back from the fail-safe): tCurve = t.
    int top = t + (f.band > 1 ? f.band - 1 : 0);
    if (failsafe(f) || f.tCurve < t) f.tCurve = t;
    else if (f.tCurve > top)         f.tCurve = top;
    f.temp = t;
    f.gotData = true;
    f.lastDataMs = millis();
  }
  applyDuty(f);
}

void reply() {
  Serial.printf("OK %d %d %d %d %d\n",
                fans[0].duty, fans[0].rpm, fans[1].duty, fans[1].rpm,
                (failsafe(fans[0]) || failsafe(fans[1])) ? 1 : 0);
}

void handleLine(String s) {
  s.trim();
  if (s.startsWith("T ")) {
    int nic = -1, nvme = -1;
    sscanf(s.c_str() + 2, "%d %d", &nic, &nvme);
    setTemp(fans[0], nic);
    setTemp(fans[1], nvme);
    reply();
  } else if (s == "?") {
    reply();
  } else if (s == "C?") {
    Serial.printf("CURVE 1 %d %d %d %d 2 %d %d %d %d\n",
                  fans[0].tLow, fans[0].tHigh, fans[0].dutyMin, fans[0].band,
                  fans[1].tLow, fans[1].tHigh, fans[1].dutyMin, fans[1].band);
  } else if (s.startsWith("C ")) {
    int n = 0, lo = 0, hi = 0, dmin = 0, band = DEFAULT_BAND;
    if (sscanf(s.c_str() + 2, "%d %d %d %d %d", &n, &lo, &hi, &dmin, &band) < 4) {
      Serial.println("ERR usage: C <fan 1|2> <tLow> <tHigh> <dutyMin> [<band>]");
    } else if (n < 1 || n > 2) {
      Serial.println("ERR fan must be 1 (NIC) or 2 (NVMe)");
    } else if (lo < 1 || hi > 125 || lo >= hi || dmin < 0 || dmin > 100 || band < 0 || band > 10) {
      Serial.println("ERR need 1 <= tLow < tHigh <= 125, 0 <= dutyMin <= 100, 0 <= band <= 10");
    } else {
      Fan &f = fans[n - 1];
      f.tLow = lo; f.tHigh = hi; f.dutyMin = dmin;
      if (band != f.band) { f.band = band; f.tCurve = f.temp; }   // restart the band from the reading
      applyDuty(f);
      Serial.printf("CURVE %d %d %d %d %d\n", n, lo, hi, dmin, band);
    }
  } else if (s == "VER?") {
    Serial.printf("VER %s oled=%d\n", FW_VERSION, OLED_HEIGHT);
  } else if (s == "I2C?") {                     // bench: scan the bus, (re)start the OLED
    String r = "I2C";
    for (uint8_t a = 1; a < 127; a++) {
      Wire.beginTransmission(a);
      if (Wire.endTransmission() == 0) r += String(" ") + String(a, HEX);
    }
    if (r == "I2C") {                           // nothing: try the lines swapped, to diagnose wiring
      r += " none";
      Wire.end(); Wire.begin(PIN_SCL, PIN_SDA);
      for (uint8_t a = 1; a < 127; a++) {
        Wire.beginTransmission(a);
        if (Wire.endTransmission() == 0) r += String(" swapped:") + String(a, HEX);
      }
      Wire.end(); Wire.begin(PIN_SDA, PIN_SCL);
    }
    initOled();
    Serial.printf("%s oled=%s\n", r.c_str(), haveOled ? String(oledAddr, HEX).c_str() : "no");
  } else if (s == "PINS?") {                    // bench: 1 = a powered module's pull-up holds the line high
    Wire.end();
    pinMode(PIN_SDA, INPUT_PULLDOWN); pinMode(PIN_SCL, INPUT_PULLDOWN);
    delay(5);
    int sda = digitalRead(PIN_SDA), scl = digitalRead(PIN_SCL);
    pinMode(PIN_SDA, INPUT_PULLUP); pinMode(PIN_SCL, INPUT_PULLUP);
    delay(5);
    int sdaUp = digitalRead(PIN_SDA), sclUp = digitalRead(PIN_SCL);   // 0 here = held low (short to GND)
    Wire.begin(PIN_SDA, PIN_SCL);
    initOled();
    Serial.printf("PINS sda=%d scl=%d pullup: sda=%d scl=%d\n", sda, scl, sdaUp, sclUp);
  }
}

// Use the OLED only if it ACKs at 0x3C or 0x3D. Writing to a missing display costs time every second.
void initOled() {
  haveOled = false;
  for (uint8_t a : {0x3C, 0x3D}) {
    Wire.beginTransmission(a);
    if (Wire.endTransmission() == 0) {
      oledAddr = a;
      // periphBegin = false: Wire already runs on our pins; don't let the library begin it again.
      haveOled = oled.begin(SSD1306_SWITCHCAPVCC, a, true, false);
      break;
    }
  }
}

void drawFan(const Fan &f, int y) {
  oled.setTextSize(1);
  oled.setCursor(0, y);
  oled.print(f.name);
  oled.setTextSize(2);
  oled.setCursor(28, y);                        // "100C" = 48 px, ends at x 76
  if (f.gotData) oled.printf("%2dC", f.temp);
  else           oled.print("--");
  oled.setTextSize(1);
  oled.setCursor(80, y);
  oled.printf("%3d%%", f.duty);
  oled.setCursor(80, y + 8);
  oled.printf("%4drpm", f.rpm);
}

// 128x32: one 8 px text line per fan, 21 characters ("NVMe 52C 100% 1820rpm").
void drawFanLine(const Fan &f, int y) {
  oled.setCursor(0, y);
  if (f.gotData) oled.printf("%-4s%3dC %3d%% %4drpm", f.name, f.temp, f.duty, f.rpm);
  else           oled.printf("%-4s --C %3d%% %4drpm", f.name, f.duty, f.rpm);
}

void drawOled() {
  if (!haveOled) return;
  oled.clearDisplay();
  oled.setTextColor(SSD1306_WHITE);
#if OLED_HEIGHT == 32
  oled.setTextSize(1);
  drawFanLine(fans[0], 0);
  drawFanLine(fans[1], 11);
  oled.setCursor(0, 24);
#else
  drawFan(fans[0], 0);
  drawFan(fans[1], 22);
  oled.setTextSize(1);
  oled.setCursor(0, 56);
#endif
  bool f0 = failsafe(fans[0]), f1 = failsafe(fans[1]);
  if (!fans[0].gotData && !fans[1].gotData) oled.print("NO DATA - FULL SPEED");
  else if (f0 || f1)                        oled.printf("DATA LOST:%s%s", f0 ? " NIC" : "", f1 ? " NVMe" : "");
  else {
    unsigned long last = max(fans[0].lastDataMs, fans[1].lastDataMs);
    oled.printf("data %lus ago", (millis() - last) / 1000);
  }
  oled.display();
}

void setup() {
  for (Fan &f : fans) {
    f.pulses = 0; f.lastPulseUs = 0; f.temp = -1; f.tCurve = -1; f.gotData = false;
    f.lastDataMs = 0; f.rpm = 0;
    ledcAttach(f.pinPwm, PWM_FREQ, PWM_BITS);
    applyDuty(f);                               // full speed straight away
    pinMode(f.pinTach, INPUT_PULLUP);
  }
  attachInterrupt(digitalPinToInterrupt(fans[0].pinTach), onTach0, FALLING);
  attachInterrupt(digitalPinToInterrupt(fans[1].pinTach), onTach1, FALLING);

  Serial.begin(115200);
  Serial.setTxTimeoutMs(0);                     // never block when no host is reading

  Wire.begin(PIN_SDA, PIN_SCL);
  initOled();
  drawOled();
}

void loop() {
  while (Serial.available()) {
    char c = Serial.read();
    if (c == '\n' || c == '\r') {
      if (line.length()) handleLine(line);
      line = "";
    } else if (line.length() < 32) {
      line += c;
    }
  }

  static unsigned long lastTick = 0;
  if (millis() - lastTick >= 1000) {
    lastTick = millis();
    for (Fan &f : fans) {
      noInterrupts();
      uint32_t p = f.pulses;
      f.pulses = 0;
      interrupts();
      f.rpm = p * 60 / PULSES_PER_REV;
      applyDuty(f);                             // also catches the data timeout
    }
    drawOled();
  }
}
