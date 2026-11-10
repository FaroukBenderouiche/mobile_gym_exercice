# Gym Coach — live AI form coaching from your phone

Android app that streams the phone camera to a YOLO11 pose server on your PC and
shows a live skeleton, exercise classification, rep count, form score, posture
alerts, spoken cues and a session summary.

The phone only captures, encodes and displays. All inference (pose, exercise
classification, rep counting, form scoring, feedback) runs on the PC.

**Status:** `flutter analyze` clean, 27/27 unit tests passing. The current
workspace has no Android device attached, so the on-device path is not verified
here — see [Limitations](#limitations).

## Contents

- [Features](#features)
- [How it works](#how-it-works)
- [Quick start](#quick-start)
- [Requirements](#requirements)
- [1. Server setup](#1-server-setup)
- [2. Run the app](#2-run-the-app)
- [3. Using the app](#3-using-the-app)
- [WebSocket protocol](#websocket-protocol)
- [Configuration](#configuration)
- [Project structure](#project-structure)
- [Testing and quality](#testing-and-quality)
- [Troubleshooting](#troubleshooting)
- [Privacy and data](#privacy-and-data)
- [Limitations](#limitations)
- [Roadmap](#roadmap)
- [Related docs](#related-docs)

## Features

| Area | What you get |
|---|---|
| Setup screen | Exercise picker (auto + 7 classes), camera view, placement hint, editable server address, **Test connection** |
| Live skeleton | 17 COCO keypoints, green body, red joints, orange joints/lines for active posture issues |
| Exercise coaching | Exercise name, rep counter, phase chip, main joint angle, feedback cue |
| Form score | 0–100 gauge with `good` / `needs_work` / `bad` chip, plus a last-rep badge (rep, ROM°, quality) |
| Instant posture alerts | Banner from `live_alerts`, green/red frame border from `live_ok`, highlights refresh every reply |
| Rep corrections | Up to 2 lines shown for 4 s after each completed rep, then faded out |
| Spoken cues | One cue per rep, alert speech with throttling, mute toggle remembered between sessions |
| Session summary | Duration, total reps, average score, best/worst rep, top 3 corrections, exercise and view |
| Robust transport | One frame in flight, frame dropping, 15 FPS cap, 2 s reply timeout, auto-reconnect with backoff |
| No recording | Frames live in RAM only; nothing is saved, recorded or uploaded |

The two HUD behaviours that are easy to miss:

- If the server sends keypoints only (the minimal pose server), the coaching HUD
  stays hidden and you still get the skeleton.
- If the server omits any optional field, the app simply does not show that
  widget; it never crashes on missing or malformed data.

## How it works

```
┌──────────────────────────── Phone (Flutter) ─────────────────────────────┐
│  Camera (YUV420)                                                        │
│    → rotate upright (sensor orientation)                                │
│    → RGB → JPEG in a background isolate                                 │
│    → one frame in flight over WebSocket (extra frames dropped)          │
│                                                                         │
│  CameraPreview + skeleton overlay + coaching HUD + TTS                  │
│  Setup screen (address, exercise, view) · Summary screen (in memory)    │
└───────────────────────────────┬─────────────────────────────────────────┘
                                │  ws://<PC_IP>:8001/ws
                                │  binary JPEG + JSON text control messages
┌───────────────────────────────▼─────────────────────────────────────────┐
│  Coach server (FastAPI, server_realtime.py)                             │
│    YOLO11m-pose (17 COCO keypoints, normalised 0..1)                    │
│    exercise classifier (7 classes)                                      │
│    live form scorer: reps, phases, form score, corrections, alerts      │
│    rule-based instant feedback + spoken cue text                        │
└─────────────────────────────────────────────────────────────────────────┘
```

Frame flow: the phone encodes one JPEG, sends it, waits for the JSON reply, then
sends the next captured frame. While waiting, newer frames are dropped, so the
HUD never accumulates latency.

## Quick start

```powershell
# 1. Start the coach server (PC)
cd D:\Datascience_Project_Esprit
.\venv\Scripts\python.exe -m uvicorn server_realtime:app --host 0.0.0.0 --port 8001

# 2. Allow the port once (admin PowerShell)
netsh advfirewall firewall add rule name="gymcoach" dir=in action=allow protocol=TCP localport=8001

# 3. Confirm the server from the PC
Invoke-RestMethod http://127.0.0.1:8001/health

# 4. Run the phone app
cd D:\flutter-workspace\flutter_data_science_app
flutter pub get
flutter devices
flutter run -d <device-id>
```

On the setup screen, enter the PC's Wi-Fi IPv4 address as `IP:port`
(for example `172.18.5.211:8001`), tap **Test connection**, choose the exercise
and view, then **Start session**.

## Requirements

### Phone

- Android phone on the **same Wi-Fi network** as the PC.
- USB debugging enabled for `flutter run` (or a built APK installed manually).
- Camera permission.
- A TTS engine for spoken cues (most phones have one; the app stays silent if
  none is installed).
- iOS is supported by the code path but has not been verified.

Image streaming (`startImageStream`) is **not supported on Flutter web or
Windows desktop**; those builds show an explicit message instead of the camera.

### PC

- Windows PC that can run the coach server in
  `D:\Datascience_Project_Esprit`.
- Python 3.10+ with the project virtual environment (`venv`).
- Optional but strongly recommended: a CUDA build of PyTorch. CPU works at a
  lower frame rate.
- Port **8001** free and allowed through Windows Firewall.

### Toolchain

| Tool | Verified version |
|---|---|
| Flutter | 3.47.9 (stable) |
| Dart | 3.13.7 |
| Android SDK | Required to build/install; not present in this workspace at the last check |
| Python | 3.10+ |

## 1. Server setup

Two servers can drive the app. Use the coach server for the full experience.

### A. Coach server (recommended)

Gives exercise classification, reps, form score, corrections, alerts and voice
cues.

```powershell
cd D:\Datascience_Project_Esprit

# first time only
.\venv\Scripts\python.exe -m pip install -r requirements.txt

# start
.\venv\Scripts\python.exe -m uvicorn server_realtime:app --host 0.0.0.0 --port 8001
```

Startup takes ~5–10 s: it loads `yolo11m-pose.pt`, the form-model artifacts and
warms the pose model up. Wait for:

```
Uvicorn running on http://0.0.0.0:8001
```

Health check:

```powershell
Invoke-RestMethod http://127.0.0.1:8001/health
```

Expected shape:

```json
{
  "ok": true,
  "device": "cpu",
  "model": "yolo11m-pose.pt",
  "artifacts": "form_model.joblib",
  "imgsz": 480,
  "exercise_classifier": "ready"
}
```

Optional: test with a recorded video before using the phone.

```powershell
.\venv\Scripts\python.exe test_server_realtime.py path\to\video.mp4
.\venv\Scripts\python.exe test_server_realtime.py path\to\video.mp4 60   # first 60 frames
```

### B. Pose-only server (skeleton fallback)

Bundled in this repository. It returns keypoints only, so the coaching HUD is
hidden. Useful for checking the camera and network path.

```powershell
cd D:\flutter-workspace\flutter_data_science_app\server
pip install -r requirements.txt
pip install torch --index-url https://download.pytorch.org/whl/cpu   # or a CUDA build
uvicorn server:app --host 0.0.0.0 --port 8001
```

Its `/health` response is smaller:

```json
{"ok": true, "device": "cpu", "model": "yolo11n-pose.pt"}
```

### Firewall and address

Allow the port once from an **Administrator** PowerShell:

```powershell
netsh advfirewall firewall add rule name="gymcoach" dir=in action=allow protocol=TCP localport=8001
```

Find the PC's Wi-Fi IPv4 address:

```powershell
Get-NetIPAddress -AddressFamily IPv4 |
  Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
  Select-Object IPAddress, InterfaceAlias
```

Use the address on the **Wi-Fi** row. Ignore VMware/VirtualBox adapters and
`169.254.*` addresses. The address is assigned by DHCP and can change; the app
lets you edit it without rebuilding.

From the phone browser, open:

```
http://<PC_IP>:8001/health
```

If that does not load, the phone is on another network, the address is wrong,
or the firewall rule is missing.

### Which server am I talking to?

| `/health` shows | Server | App behaviour |
|---|---|---|
| `yolo11m-pose.pt`, `exercise_classifier: ready` | Coach server | Skeleton + full HUD, score, alerts, voice |
| `yolo11n-pose.pt` only | Pose-only server | Skeleton only, HUD hidden |

## 2. Run the app

```powershell
cd D:\flutter-workspace\flutter_data_science_app
flutter pub get
flutter devices
flutter run -d <device-id>
```

The setup screen is the first screen. On a fresh install it starts with the
address from `--dart-define=WS_URL` when present, otherwise the default in
`lib/core/config.dart`. After the first **Start**, the saved address wins.

You can still pass the address at build/run time:

```powershell
flutter run -d <device-id> --dart-define=WS_URL=ws://<PC_IP>:8001/ws
```

The address and the last exercise/view choices are saved with
`shared_preferences`. When DHCP gives the PC a new IP, edit the field on the
setup screen — no rebuild needed.

## 3. Using the app

```
Setup                    Live                         Summary
┌──────────────┐         ┌──────────────────┐         ┌──────────────┐
│ Server IP    │         │ camera           │         │ exercise     │
│ Test         │  Start  │ + skeleton       │  Stop   │ duration     │
│ Exercise     │ ──────► │ + HUD            │ ──────► │ reps / score │
│ View + hint  │         │ Reset · Stop     │         │ best / worst │
│ Start        │         │ mute             │         │ corrections  │
└──────────────┘         └──────────────────┘         └──────────────┘
```

### Setup screen

- **Server address** — `IP:port`, for example `172.18.5.211:8001`. The port is
  `8001` unless you changed the server command.
- **Test connection** — opens the WebSocket and reports OK or the error. The
  server does not need to send frames for this test.
- **Exercise** — Auto-detect, Squat, Push-up, Bicep curl, Tricep, Shoulder, Abs,
  Back.
- **Camera view** — Side (default), Front, Diagonal.
- **Placement hint** — one line for the selected exercise/view, e.g. “Phone at
  hip height, 2 to 3 m away, whole body in frame, side-on.”

### Live screen legend

| Element | Meaning |
|---|---|
| Status chip | `Connected`, `Connecting…` or `Disconnected` |
| Exercise + reps | Server classification and session rep count |
| Phase chip | `UP`, `DOWN` or `MOVING` (transition) |
| Joint angle | Main joint for the exercise, e.g. `KNEE 92°` |
| Score gauge | 0–100; green `good`, orange `needs_work`, red `bad` |
| `Do 2+ reps to get a score` | The server has not produced a form score yet |
| `Detecting exercise…` | Auto mode has not locked an exercise yet |
| Last-rep badge | `LAST #4 · 96° · GOOD` |
| Correction lines | Up to 2, visible for 4 s after a rep |
| Alert banner | Active `live_alerts` while they last |
| Frame border | Green when `live_ok`, red when a posture issue is active |
| Mute icon | Toggles spoken cues; remembered between sessions |

### Buttons

- **Reset** — sends `{"type":"reset"}`, clears local stats and the correction
  window, and resets rep tracking.
- **Stop** — ends the session and opens the summary. The camera, WebSocket, TTS
  and wakelock are released when the live screen is disposed.

The screen stays awake during a session (`wakelock_plus`).

### Spoken cues

- `voice` is spoken **once per completed rep** (detected by `last_rep.rep`
  changing).
- No two utterances overlap; at least **3 s** between cues.
- Repeating the immediately previous cue within **10 s** is skipped.
- A live alert is spoken at most once per active period and at most once per
  **5 s** per alert id, and only after it has cleared and come back.
- Muting stops any current utterance and persists the preference.

### Session summary

**Stop** shows:

- duration,
- total reps,
- average score (per-rep scores reported by the server),
- best and worst rep (score, or ROM° as fallback),
- the 3 most frequent corrections,
- exercise and view used.

The summary is an in-memory object. Leaving the screen discards it.

## WebSocket protocol

Endpoint: `ws://<PC_IP>:8001/ws` (plain `ws://`, not `wss://`).

### Phone → PC

**Text control messages** (sent after every connect/reconnect):

```json
{"type": "config", "exercise": "auto", "view": "side"}
{"type": "reset"}
```

- `exercise`: `auto`, `squat`, `push_up`, `bicep_curl`, `tricep`, `shoulder`,
  `abs`, `back`.
- `view`: `side`, `front`, `diagonal`. The coach model was trained with all
  three (`view_side`, `view_front`, `view_diagonal`), so each is a valid choice.
- The coach server acknowledges with `{"status":"configured", ...}` or
  `{"status":"reset"}`. The app ignores those acks for rendering and does not
  let them release an in-flight frame.

**Binary messages**: one JPEG frame per message, already rotated upright.

### PC → Phone

Abridged reply: `keypoints` normally holds all 17 `[x, y, confidence]` triples
(x/y normalised to 0..1); two are shown here.

```json
{
  "keypoints": [
    [0.51, 0.42, 0.98],
    [0.49, 0.55, 0.96]
  ],
  "exercise": "push_up",
  "exercise_locked": true,
  "view": "side",
  "reps": 5,
  "angles": {"elbow_left": 92.1, "knee_left": 171.0},
  "phase": "down",
  "feedback": "Keep your back straight",
  "form": {
    "score": 78.4,
    "label": "good",
    "p_good": 0.81,
    "rom_score": 0.92,
    "reps_scored": 3
  },
  "last_rep": {"rep": 5, "rom_deg": 96.2, "seconds": 2.1, "quality": "good"},
  "corrections": ["Go through full range"],
  "voice": "Go through full range",
  "live_alerts": [
    {"id": "trunk_lean", "text": "Keep your back straight", "severity": "warn", "kp": [5, 6, 11, 12]}
  ],
  "live_ok": true,
  "highlight_kp": [5, 6, 11, 12],
  "rep_highlight_kp": [7, 9],
  "fps": 14.2
}
```

Field reference:

| Field | Type | Required | App use |
|---|---|---|---|
| `keypoints` | 17 × `[x, y, confidence]` | Yes (may be empty) | Skeleton overlay |
| `exercise` | string | No | Exercise name; `detecting`/`unknown` supported |
| `exercise_locked` | bool | No | Auto-mode detection state |
| `view` | string | No | Session metadata |
| `reps` | int | No | Rep counter |
| `angles` | `{joint_side: degrees}` | No | Main joint angle |
| `phase` | `up` / `down` / `transition` / `unknown` | No | Phase chip |
| `feedback` | string | No | Amber coaching cue |
| `form` | object or `null` | No | Score gauge |
| `last_rep` | object or `null` | No | Last-rep badge + rep detection |
| `corrections` | string[] | No | 4 s correction lines |
| `voice` | string | No | Spoken cue |
| `live_alerts` | `{id, text, …}[]` | No | Alert banner + alert speech |
| `live_ok` | bool | No | Green/red frame border |
| `highlight_kp` | int[] | No | Orange joints/lines (missing = none) |
| `rep_highlight_kp` | int[] | No | Reserved for per-rep display |
| `fps` | number | No | Currently not displayed |
| `error` | string | No | Ignored by the app (debug note); the reply still carries `keypoints` |

An old server that sends only `keypoints` still works: the skeleton renders and
the HUD stays hidden.

### Transport guarantees

- One frame in flight; newer frames are dropped, never queued.
- 15 FPS capture/send cap; JPEG quality 75.
- If no reply arrives within 2 s, the in-flight frame is abandoned.
- Automatic reconnect with exponential backoff (0.5 s doubling, capped at 8 s).
- All JSON parsing is defensive: wrong types, NaN and missing fields are
  ignored, never thrown on the camera callback.
- Config is re-sent after every reconnect.

## Configuration

### App (`lib/core/config.dart`)

| Setting | Default | Purpose |
|---|---|---|
| `wsUrl` | `WS_URL` from `--dart-define`, else `ws://172.18.5.211:8001/ws` | First-run server address |
| `maxFps` | 15 | Upper bound on frames sent per second |
| `frameTimeout` | 2 s | Reply timeout before dropping the in-flight frame |
| `jpegQuality` | 75 | Encoded frame quality |

### Saved preferences

| Key | Example | Set by |
|---|---|---|
| `server_address` | `172.18.5.211:8001` | Setup screen, on **Start** |
| `exercise_selection` | `squat` | Setup screen, on **Start** |
| `view_selection` | `side` | Setup screen, on **Start** |
| `tts_muted` | `false` | Live screen mute toggle |

Clear the app data (or uninstall) to reset them.

### Server

| Variable | Default | Purpose |
|---|---|---|
| `GYM_IMGSZ` | `480` | YOLO inference size; lower is faster |

The server reads its weights and artifacts from its own folder:
`yolo11m-pose.pt` and `artifacts/form_model.joblib`.

## Project structure

```
flutter_data_science_app/
├─ lib/
│  ├─ main.dart                    portrait lock + SetupScreen
│  ├─ core/
│  │  ├─ config.dart               endpoint, FPS, timeout, JPEG quality
│  │  └─ server_address.dart       IP:port validation + ws:// URL builder
│  ├─ models/
│  │  ├─ pose_result.dart          defensive parsing of every server field
│  │  ├─ session_stats.dart        reps, scores, corrections aggregation
│  │  └─ correction_window.dart    4 s correction display window
│  ├─ services/
│  │  ├─ ws_service.dart           single-frame WS + config/reset + reconnect
│  │  ├─ frame_encoder.dart        YUV420 → JPEG on a background isolate
│  │  └─ tts_service.dart          spoken cues, throttling, mute
│  ├─ widgets/
│  │  └─ skeleton_painter.dart     17-keypoint skeleton + highlight colours
│  └─ screens/
│     ├─ setup_screen.dart         address/exercise/view + test connection
│     ├─ live_screen.dart          camera, HUD, alerts, TTS, reset/stop
│     └─ summary_screen.dart       end-of-session stats
├─ test/
│  ├─ pose_result_test.dart        all fields, old server, malformed input
│  ├─ session_stats_test.dart      aggregation and top corrections
│  ├─ correction_window_test.dart  4 s fade window
│  ├─ server_address_test.dart     address validation and URL building
│  └─ frame_encoder_test.dart      YUV→JPEG round-trip + rotation
├─ server/
│  ├─ server.py                    minimal pose-only FastAPI server
│  ├─ requirements.txt
│  └─ yolo11n-pose.pt
├─ android/                        manifest: CAMERA, INTERNET, cleartext, TTS query
├─ ios/                            camera usage description
├─ README.md                       this file
├─ RECAP.txt                       implementation reference and status log
└─ gym_coach_integration.md        original task brief (historical, port 8000)
```

The coach server and the trained models live in the sibling project
`D:\Datascience_Project_Esprit`.

## Testing and quality

```powershell
cd D:\flutter-workspace\flutter_data_science_app
dart format lib test
flutter analyze
flutter test
```

Current results:

```
flutter analyze  → No issues found
flutter test     → 27/27 tests passed
```

The tests cover:

- parsing with every new field, with none of them (old server), and with
  malformed values,
- score clamping and missing-field defaults,
- session aggregation (average, best/worst, top 3 corrections, duplicate reps),
- the 4 s correction window,
- address normalisation and WebSocket URL building,
- YUV420 → JPEG encoding and sensor-orientation rotation.

There are no widget/integration tests for the camera or TTS plugins; those need
a real device.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Stays `Connecting…` / `Disconnected` | Wrong address, firewall rule missing, or phone on another network. Use **Test connection** and open `/health` in the phone browser. |
| **Test connection** fails | Use the PC's Wi-Fi IPv4 and port 8001. Check the server is running and the firewall rule was added as Administrator. |
| Only skeleton, no HUD | You are on the pose-only server (`yolo11n-pose.pt`) or an old APK. Check `/health`, start `server_realtime.py`, rebuild with `flutter run`. |
| HUD shows `DETECTING…` forever | Auto mode needs ~15 frames (~1 s) and the whole body visible in decent light. Walk back or pick the exercise explicitly. |
| Reps stay at 0 | Phase detection needs the tracked joint (knee for squat; elbow for push-up/curl/tricep) to cross both thresholds. Do full-range reps. |
| Score stays hidden | The server has not produced `form` yet (often fewer than 2 scored reps), or the server is old and omits the field. |
| No corrections | The server sends `corrections` only after a completed rep with a detected issue. |
| No spoken cues | Check the mute icon, media volume, and Android **Settings → Text-to-speech**. Cues also obey the 3 s gap and 10 s duplicate window. |
| Skeleton offset or sideways | The app rotates frames using the sensor orientation; the server must not rotate again (`ROTATE = None`). |
| Low update rate | CPU-only PyTorch. Lower `GYM_IMGSZ` (480 → 320) or `AppConfig.maxFps`, or use a CUDA build. |
| Camera permission denied | Grant it in Android Settings, then tap **Try again**. |
| `No Android SDK found` | Install Android Studio / the Android SDK, then rerun `flutter run`. |
| Gradle “Could not close incremental caches” | `kotlin.incremental=false` is already set in `android/gradle.properties`; if it still fails, run `flutter clean` and rebuild. |
| Port 8001 already in use | `Get-NetTCPConnection -LocalPort 8001`, then `taskkill /PID <pid> /T /F`. |
| `ModuleNotFoundError: coach` | Start uvicorn from `D:\Datascience_Project_Esprit` so `coach.py` and `live_form.py` are importable. |
| `ModuleNotFoundError: fastapi` | `.\venv\Scripts\python.exe -m pip install -r requirements.txt`. |
| `InconsistentVersionWarning` for scikit-learn | The classifier bundle was pickled with a different version. Align scikit-learn in the coach server venv with the bundle, or re-export the model. |
| New screens/HUD missing after an update | The installed APK is old. Reinstall with `flutter run`. The setup screen appearing first confirms the new build is installed. |

## Privacy and data

**Nothing is recorded, saved or uploaded.**

| Stage | What happens | Saved? |
|---|---|---|
| Camera | Frames captured in memory via `startImageStream` | No |
| Encoder isolate | YUV420 → RGB → JPEG `Uint8List` | No |
| WebSocket | JPEG sent to the PC, then discarded | No |
| PC server | Frame decoded and processed in RAM | No |
| Phone HUD | Keypoints and numbers drawn on screen | No |
| **Stop** | Summary built from an in-memory object | No |

The only persisted data is four preferences in Android's app-private storage:
server address, exercise, view and TTS mute. Uninstalling the app clears them.
There is no gallery entry, no video file, no JSON report, no analytics and no
network destination other than your own PC.

The coach server does not write frames either: it decodes each JPEG, runs
inference and returns JSON.

## Limitations

- **On-device verification is pending** in this workspace. The code analyzes and
  unit-tests cleanly, but it has not been run on a physical phone here.
- **CPU performance.** The current PyTorch install is CPU-only; expect roughly
  5–10 FPS end-to-end with `yolo11m-pose.pt`. CUDA would be much faster.
- **One person per frame.** The most confident detection is used.
- **Portrait only.** The app locks portrait and rotates frames upright.
- **No recording/export.** By design, frames and summaries are not persisted.
- **Live score depends on the server.** The phone displays `form`; it does not
  compute the score. The server's trained model and thresholds decide it.
- **Rep counting is threshold-based** for the live HUD and can miss fast or
  partial reps. The offline `main.py` pipeline still provides detailed reports.
- **Classifier version risk.** If predictions look odd, check the
  scikit-learn version warning from the server.
- **TTS needs an OS engine.** Missing engines fail silently.
- **Local network only.** The app uses plain `ws://` and cleartext traffic; do
  not expose port 8001 to the internet.
- **iOS is untested.** `NSCameraUsageDescription` is configured, but no iOS
  build has been verified.
- **Windows/web cannot stream.** Use an Android phone.

## Roadmap

Optional next steps:

- Export the session summary as JSON or share it.
- Optional video/report recording (explicitly off today).
- CUDA build and a lower `GYM_IMGSZ` for higher FPS.
- Smoother rep segmentation using the offline pipeline's rolling buffer.
- More exercises and richer per-rep fault breakdowns.
- Widget tests around the setup/summary screens and the TTS gating rules.

## Related docs

- [`RECAP.txt`](RECAP.txt) — implementation reference, current status and
  troubleshooting log.
- `D:\Datascience_Project_Esprit\README_realtime.md` — coach server setup and
  video-file test client.
- `D:\Datascience_Project_Esprit\server_realtime.py` — server contract and
  implementation.
- [`gym_coach_integration.md`](gym_coach_integration.md) — original task brief.
  Historical: it still mentions port 8000 and direct JPEG streaming, both of
  which are obsolete.

## License

No license file is included. This is an educational/private project; add a
license before publishing or redistributing it.
