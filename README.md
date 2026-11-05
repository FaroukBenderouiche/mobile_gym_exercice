# Gym Coach — Flutter + FastAPI live pose streaming

Android app that streams camera frames to a YOLO11 pose server on your PC and
draws the returned 17-keypoint skeleton on the camera preview.

The phone only captures and displays. All inference (and, in the next phase,
form scoring, rep counting and feedback) runs on the PC.

## How it works

```
Phone (Flutter)                         PC (FastAPI)
┌───────────────────────┐   JPEG/WS   ┌──────────────────────┐
│ Camera (YUV420)       │ ──────────► │ YOLO11n-pose (imgsz   │
│  → RGB → JPEG encode  │             │ 480) → 17 keypoints  │
│  → rotate upright     │ ◄────────── │ normalised 0..1      │
│ Skeleton overlay      │    JSON     └──────────────────────┘
└───────────────────────┘
```

- One frame in flight at a time; extra frames are dropped, never queued.
- The server returns `{"keypoints": [[x, y, confidence], ...]}` plus, when the
  coach server is used, `exercise`, `reps`, `phase`, `angles` and `feedback`.
- Coordinates are normalised, so the overlay fits any screen size.

## Project layout

```
lib/
 ├─ main.dart                  app entry point (portrait-locked)
 ├─ core/config.dart           WS URL, FPS limit, timeouts
 ├─ models/pose_result.dart    defensive JSON parsing
 ├─ services/
 │   ├─ ws_service.dart        single-frame WS client + auto-reconnect
 │   └─ frame_encoder.dart     YUV420 → JPEG on a background isolate
 ├─ widgets/skeleton_painter.dart
 └─ screens/live_screen.dart  camera, permissions, overlay, status
server/
 ├─ server.py                  FastAPI + Ultralytics YOLO11 pose
 └─ requirements.txt
```

## Prerequisites

- **Android phone** with USB debugging, on the same Wi-Fi as the PC.
  (Image streaming is not supported on Flutter web or Windows desktop.)
- Android SDK / Android Studio, plus the Visual Studio "Desktop development
  with C++" workload only if you also want Windows builds.
- Python 3.10+ and a webcam-free PC for the server. A CUDA build of PyTorch is
  strongly recommended; CPU works at a lower frame rate.

## 1. Start the server (PC)

Use the coach server in the data-science project (recommended, gives the
exercise name, reps, angle and feedback):

```powershell
cd D:\Datascience_Project_Esprit
.\venv\Scripts\python.exe -m uvicorn server_realtime:app --host 0.0.0.0 --port 8001
```

Or the minimal pose-only server bundled here (skeleton only):

```powershell
cd server
pip install -r requirements.txt
pip install torch --index-url https://download.pytorch.org/whl/cpu   # or the CUDA build
uvicorn server:app --host 0.0.0.0 --port 8001
```

- First run downloads `yolo11n-pose.pt` (or loads `yolo11m-pose.pt`).
- Check GPU: `python -c "import torch; print(torch.cuda.is_available())"`.
- Allow port 8001 through the firewall (admin terminal):

```powershell
netsh advfirewall firewall add rule name="gymcoach" dir=in action=allow protocol=TCP localport=8001
```

- Find the PC's IPv4 address with `ipconfig`, e.g. `192.168.1.20`.
- Verify from the phone's browser: `http://192.168.1.20:8001/health`.

## 2. Configure and run the app

The default URL is `ws://192.168.1.20:8001/ws`. Override it without editing
code:

```powershell
flutter pub get
flutter run --dart-define=WS_URL=ws://<YOUR_PC_IP>:8001/ws
```

Accept the camera permission. Expected: green **Connected** chip, a skeleton
following you, and a HUD with exercise, reps, phase, joint angle and feedback
(the HUD only appears when the coach server is used).

## Notes and deviations from the original task file

- The task file assumed `ImageFormatGroup.jpeg` would stream JPEG from Android.
  CameraX does **not** support that; it silently falls back to YUV420, so
  `planes[0].bytes` is a luma plane and `cv2.imdecode` would always fail.
  The app now converts YUV420 → RGB → JPEG itself (in an isolate).
- Because the app rotates frames upright using the camera sensor orientation,
  the server must use `ROTATE = None` (already set in `server/server.py`).
  Do not enable server-side rotation on top of the app rotation.
- Added robustness beyond the original draft: camera permission/no-camera
  errors, automatic reconnect with backoff, frame-reply timeout, defensive
  JSON parsing, and lifecycle handling.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Stays "Disconnected" | Wrong IP/URL, firewall rule missing, or phone on another network. Open `/health` in the phone browser. |
| "requires an Android or iOS device" | You are running on Windows/web. Use an Android phone. |
| Camera permission denied | Grant it in Settings, then tap **Try again**. |
| Skeleton offset or sideways | The phone has an unusual sensor orientation; check that the server did not also rotate (`ROTATE = None`). |
| Skeleton lags | Lower `imgsz` in `server.py` to 320, or reduce `AppConfig.maxFps`. |
| No keypoints | Make sure the whole body is in frame; check the server log for decode errors. |

## Next phase (not implemented)

The same JSON will gain `exercise`, `reps`, `angle`, `feedback` and `score`,
plus a HUD in the app and spoken cues via `flutter_tts`.
