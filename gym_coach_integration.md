# TASK FOR THE CODING AGENT: Gym Coach live pose app (Flutter + FastAPI)

## Goal
Flutter Android app (already created with `flutter create gym_coach_app`) that streams live camera frames (JPEG) over WebSocket to a FastAPI server on my Windows PC (GPU, YOLO11 pose). The server returns 17 normalized keypoints as JSON, and the app draws a skeleton overlay on the camera preview.

Rules:
- Phone only captures and displays. All intelligence stays on the PC.
- The phone sends one frame at a time and DROPS frames while waiting for a reply (no queueing).
- Server returns normalized coordinates (0..1) so the overlay fits any screen.
- Do not change the JSON contract. Later only the server internals change (angles, rep counter, form model, feedback will be added to the same JSON).

Do exactly the steps below, in order. After finishing, run `flutter analyze` and fix any errors.

---

## STEP 1: Dependencies

From the Flutter project root:

```
flutter pub add camera web_socket_channel
```

## STEP 2: Android configuration

**`android/app/src/main/AndroidManifest.xml`**
Add these two lines above the `<application>` tag:

```xml
<uses-permission android:name="android.permission.CAMERA"/>
<uses-permission android:name="android.permission.INTERNET"/>
```

Inside the `<application ...>` tag add this attribute (needed for `ws://` on the LAN):

```xml
android:usesCleartextTraffic="true"
```

**`android/app/build.gradle` or `build.gradle.kts`**
Make sure minSdk is at least 21 (use `minSdk = 21` in Kotlin DSL, or `minSdkVersion 21` in Groovy). If `flutter.minSdkVersion` is already >= 21, leave it.

## STEP 3: Create these files under `lib/`

Final structure:

```
lib/
 ├─ main.dart
 ├─ core/config.dart
 ├─ models/pose_result.dart
 ├─ services/ws_service.dart
 ├─ widgets/skeleton_painter.dart
 └─ screens/live_screen.dart
```

### `lib/core/config.dart`

```dart
class AppConfig {
  // Replace with the PC's IPv4 address from `ipconfig`
  static const wsUrl = 'ws://192.168.1.20:8000/ws';
}
```

### `lib/models/pose_result.dart`

```dart
import 'dart:ui';

class PoseResult {
  final List<Offset> points; // normalized 0..1
  final List<double> confidence;

  PoseResult(this.points, this.confidence);

  factory PoseResult.fromJson(Map<String, dynamic> json) {
    final kps = (json['keypoints'] as List?) ?? [];
    final pts = <Offset>[];
    final conf = <double>[];
    for (final k in kps) {
      pts.add(Offset((k[0] as num).toDouble(), (k[1] as num).toDouble()));
      conf.add((k[2] as num).toDouble());
    }
    return PoseResult(pts, conf);
  }

  bool get isEmpty => points.isEmpty;
}
```

### `lib/services/ws_service.dart`

```dart
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../models/pose_result.dart';

class WsService {
  WebSocketChannel? _channel;
  bool _busy = false;
  final _controller = StreamController<PoseResult>.broadcast();
  final connected = StreamController<bool>.broadcast();

  Stream<PoseResult> get results => _controller.stream;

  void connect(String url) {
    _channel = WebSocketChannel.connect(Uri.parse(url));
    _channel!.ready.then((_) => connected.add(true)).catchError((_) {
      connected.add(false);
    });
    _channel!.stream.listen(
      (msg) {
        _busy = false;
        _controller.add(PoseResult.fromJson(jsonDecode(msg as String)));
      },
      onError: (_) {
        _busy = false;
        connected.add(false);
      },
      onDone: () {
        _busy = false;
        connected.add(false);
      },
    );
  }

  /// Drops the frame if the server has not answered the previous one.
  void sendFrame(Uint8List jpeg) {
    if (_busy || _channel == null) return;
    _busy = true;
    _channel!.sink.add(jpeg);
  }

  void close() {
    _channel?.sink.close();
    _controller.close();
    connected.close();
  }
}
```

### `lib/widgets/skeleton_painter.dart`

```dart
import 'package:flutter/material.dart';
import '../models/pose_result.dart';

// COCO 17 keypoint skeleton edges
const _edges = [
  [5, 7], [7, 9], [6, 8], [8, 10],        // arms
  [5, 6], [11, 12], [5, 11], [6, 12],     // torso
  [11, 13], [13, 15], [12, 14], [14, 16], // legs
  [0, 1], [0, 2], [1, 3], [2, 4],         // face
];

class SkeletonPainter extends CustomPainter {
  final PoseResult? pose;
  SkeletonPainter(this.pose);

  @override
  void paint(Canvas canvas, Size size) {
    final p = pose;
    if (p == null || p.isEmpty) return;

    final line = Paint()
      ..color = Colors.greenAccent
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    final dot = Paint()..color = Colors.redAccent;

    Offset pt(int i) =>
        Offset(p.points[i].dx * size.width, p.points[i].dy * size.height);
    bool ok(int i) => p.confidence[i] > 0.4;

    for (final e in _edges) {
      if (ok(e[0]) && ok(e[1])) canvas.drawLine(pt(e[0]), pt(e[1]), line);
    }
    for (var i = 0; i < p.points.length; i++) {
      if (ok(i)) canvas.drawCircle(pt(i), 6, dot);
    }
  }

  @override
  bool shouldRepaint(covariant SkeletonPainter old) => old.pose != pose;
}
```

### `lib/screens/live_screen.dart`

```dart
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import '../core/config.dart';
import '../models/pose_result.dart';
import '../services/ws_service.dart';
import '../widgets/skeleton_painter.dart';

class LiveScreen extends StatefulWidget {
  final List<CameraDescription> cameras;
  const LiveScreen({super.key, required this.cameras});

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  CameraController? _cam;
  final _ws = WsService();
  PoseResult? _pose;
  bool _connected = false;
  int _lastSent = 0;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final cam = CameraController(
      widget.cameras.first, // back camera
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg, // stream frames as JPEG
    );
    await cam.initialize();

    _ws.connected.stream.listen((c) {
      if (mounted) setState(() => _connected = c);
    });
    _ws.results.listen((r) {
      if (mounted) setState(() => _pose = r);
    });
    _ws.connect(AppConfig.wsUrl);

    await cam.startImageStream(_onFrame);
    if (mounted) setState(() => _cam = cam);
  }

  void _onFrame(CameraImage img) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastSent < 66) return; // max ~15 fps
    _lastSent = now;
    _ws.sendFrame(img.planes[0].bytes);
  }

  @override
  void dispose() {
    _cam?.stopImageStream();
    _cam?.dispose();
    _ws.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cam = _cam;
    return Scaffold(
      backgroundColor: Colors.black,
      body: cam == null
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: Stack(
                children: [
                  Center(
                    child: AspectRatio(
                      aspectRatio: 1 / cam.value.aspectRatio,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          CameraPreview(cam),
                          CustomPaint(painter: SkeletonPainter(_pose)),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 12,
                    left: 12,
                    child: Chip(
                      label: Text(_connected ? 'Connected' : 'Disconnected'),
                      backgroundColor:
                          _connected ? Colors.green : Colors.red,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
```

### `lib/main.dart` (replace the whole file)

```dart
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'screens/live_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final cameras = await availableCameras();
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true),
    home: LiveScreen(cameras: cameras),
  ));
}
```

---

## STEP 4: Server (Windows PC), minimal version to test the app

Install:

```
pip install fastapi "uvicorn[standard]" ultralytics opencv-python numpy
```

PyTorch must be the CUDA build. Check: `python -c "import torch; print(torch.cuda.is_available())"` should print `True`.

### `server.py`

```python
import asyncio
import cv2
import numpy as np
import torch
from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from ultralytics import YOLO

app = FastAPI()
DEVICE = 0 if torch.cuda.is_available() else "cpu"
model = YOLO("yolo11n-pose.pt")
model.predict(np.zeros((480, 640, 3), np.uint8), device=DEVICE, verbose=False)  # warm-up

# Android back-camera frames usually arrive rotated; change if skeleton looks sideways.
# Options: cv2.ROTATE_90_CLOCKWISE, cv2.ROTATE_90_COUNTERCLOCKWISE, cv2.ROTATE_180, None
ROTATE = cv2.ROTATE_90_CLOCKWISE


def infer(data: bytes) -> dict:
    frame = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
    if frame is None:
        return {"keypoints": []}
    if ROTATE is not None:
        frame = cv2.rotate(frame, ROTATE)

    r = model.predict(frame, device=DEVICE, half=DEVICE != "cpu",
                      imgsz=480, verbose=False)[0]
    if r.keypoints is None or len(r.boxes) == 0:
        return {"keypoints": []}

    i = int(r.boxes.conf.argmax())            # most confident person
    xyn = r.keypoints.xyn[i].cpu().numpy()    # (17, 2) normalized
    conf = r.keypoints.conf[i].cpu().numpy()  # (17,)
    kps = [[float(x), float(y), float(c)] for (x, y), c in zip(xyn, conf)]
    return {"keypoints": kps}


@app.get("/health")
def health():
    return {"ok": True, "device": str(DEVICE)}


@app.websocket("/ws")
async def ws(websocket: WebSocket):
    await websocket.accept()
    try:
        while True:
            data = await websocket.receive_bytes()
            result = await asyncio.to_thread(infer, data)
            await websocket.send_json(result)
    except WebSocketDisconnect:
        pass
```

Run:

```
uvicorn server:app --host 0.0.0.0 --port 8000
```

Windows firewall (admin terminal):

```
netsh advfirewall firewall add rule name="gymcoach" dir=in action=allow protocol=TCP localport=8000
```

Find the PC IP with `ipconfig` (IPv4) and put it in `lib/core/config.dart`.
Test: open `http://<PC_IP>:8000/health` in the phone's browser. It should return JSON.

---

## STEP 5: Run

1. Start the server on the PC.
2. Phone on the same Wi-Fi, USB debugging on, then `flutter run`.
3. Accept the camera permission. Expected: green "Connected" chip and a skeleton following the person.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Stays "Disconnected" | Wrong IP in config.dart, firewall rule missing, or phone on a different network. Re-test `/health` in the phone browser. |
| Skeleton rotated or offset | Change `ROTATE` in server.py (try `ROTATE_90_COUNTERCLOCKWISE` or `None`). |
| Skeleton lags | Lower `imgsz` to 320 or raise the 66 ms throttle in `_onFrame` to 100. |
| No keypoints ever | The camera plugin may not deliver JPEG on this phone. Report it so we switch to YUV420 to JPEG conversion in the app. |
| Build error about minSdk | Set minSdk to 21 or higher. |

## Definition of done for this task

- `flutter analyze` has no errors.
- App runs on the Android phone, shows camera preview and connection status.
- Skeleton overlay follows the person in real time against the PC server.

## NEXT PHASE (do NOT implement now)

The server will be extended to return, in the same JSON: `exercise`, `reps`, `angle`, `feedback`, `score`. It will use the existing `coach.py` logic (angles) with a streaming rep counter (state machine with hysteresis), causal smoothing (One Euro filter), and the trained sklearn form model. The app will then show a HUD (reps, score, feedback) and speak cues with `flutter_tts`.
