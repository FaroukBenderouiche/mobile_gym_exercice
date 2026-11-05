"""Pose WebSocket server for the Flutter gym-coach app.

Contract
--------
Client -> server : one binary JPEG frame per message.
Server -> client : {"keypoints": [[x, y, confidence], ...]} with 17 COCO
                   keypoints, x/y normalised to 0..1 of the received frame.

The Flutter app rotates every frame upright before sending it, so this server
must NOT rotate frames again (ROTATE = None). Change it only if you bypass the
Flutter encoder.

Run (from this folder):
    uvicorn server:app --host 0.0.0.0 --port 8001
"""

import asyncio

import cv2
import numpy as np
import torch
from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from ultralytics import YOLO

app = FastAPI(title="Gym Coach Pose Server")

DEVICE = 0 if torch.cuda.is_available() else "cpu"
MODEL_NAME = "yolo11n-pose.pt"
# Frames are already upright; keep this disabled.
ROTATE = None

model = YOLO(MODEL_NAME)
# Warm up so the first real frame is not slow.
model.predict(np.zeros((480, 640, 3), np.uint8), device=DEVICE, verbose=False)


def infer(data: bytes) -> dict:
    frame = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
    if frame is None:
        return {"keypoints": []}

    if ROTATE is not None:
        frame = cv2.rotate(frame, ROTATE)

    results = model.predict(
        frame,
        device=DEVICE,
        half=DEVICE != "cpu",
        imgsz=480,
        verbose=False,
    )[0]

    if results.keypoints is None or results.boxes is None or len(results.boxes) == 0:
        return {"keypoints": []}

    # Most confident person in the frame.
    index = int(results.boxes.conf.argmax())
    xyn = results.keypoints.xyn[index].cpu().numpy()  # (17, 2), normalised
    conf = results.keypoints.conf[index].cpu().numpy()  # (17,)

    keypoints = [
        [float(x), float(y), float(c)] for (x, y), c in zip(xyn, conf)
    ]
    return {"keypoints": keypoints}


@app.get("/health")
def health():
    return {"ok": True, "device": str(DEVICE), "model": MODEL_NAME}


@app.websocket("/ws")
async def websocket_endpoint(websocket: WebSocket):
    await websocket.accept()
    try:
        while True:
            data = await websocket.receive_bytes()
            result = await asyncio.to_thread(infer, data)
            await websocket.send_json(result)
    except WebSocketDisconnect:
        pass
