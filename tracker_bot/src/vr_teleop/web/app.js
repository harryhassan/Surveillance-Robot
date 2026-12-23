import * as THREE from './vendor/three.module.min.js';

// ---- UI references ----
const canvas = document.getElementById('xr-canvas');
const rosDot = document.getElementById('ros-dot');
const rosStatus = document.getElementById('ros-status');
const topicSelect = document.getElementById('topic-select');
const enterVrBtn = document.getElementById('enter-vr-btn');
const xrHint = document.getElementById('xr-hint');
const wsUrlLabel = document.getElementById('ws-url');

const mRxFps = document.getElementById('m-rx-fps');
const mDispFps = document.getElementById('m-disp-fps');
const mDropped = document.getElementById('m-dropped');
const mDecode = document.getElementById('m-decode');
const mSize = document.getElementById('m-size');

// ---- Connection configuration ----
const wsHost = window.location.hostname || 'localhost';
const wsUrl = `ws://${wsHost}:9090`;
wsUrlLabel.textContent = wsUrl;

// ---- Reusable offscreen video canvas & Three.js texture (low VRAM for Quadro P1000 / Quest 2) ----
const videoCanvas = document.createElement('canvas');
videoCanvas.width = 640;
videoCanvas.height = 480;
const videoCtx = videoCanvas.getContext('2d', { alpha: false, desynchronized: true });

// Initial placeholder frame so the panel is clearly visible before the first ROS image.
videoCtx.fillStyle = '#161b22';
videoCtx.fillRect(0, 0, 640, 480);
videoCtx.fillStyle = '#8b949e';
videoCtx.font = 'bold 28px sans-serif';
videoCtx.textAlign = 'center';
videoCtx.fillText('Waiting for robot camera…', 320, 232);
videoCtx.font = '18px monospace';
videoCtx.fillText(topicSelect.value, 320, 268);

const videoTexture = new THREE.CanvasTexture(videoCanvas);
videoTexture.colorSpace = THREE.SRGBColorSpace;
videoTexture.minFilter = THREE.LinearFilter;
videoTexture.magFilter = THREE.LinearFilter;
videoTexture.generateMipmaps = false;

// ---- Three.js WebXR scene ----
const renderer = new THREE.WebGLRenderer({
  canvas,
  antialias: false,
  powerPreference: 'high-performance',
});
renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 1.5));
renderer.setSize(window.innerWidth, window.innerHeight, false);
renderer.xr.enabled = true;

const scene = new THREE.Scene();
scene.background = new THREE.Color(0x0d1117);

const camera = new THREE.PerspectiveCamera(
  65,
  window.innerWidth / window.innerHeight,
  0.05,
  50
);
camera.position.set(0, 1.5, 0);

// Subtle grounding grid for VR comfort.
const floorGrid = new THREE.GridHelper(16, 16, 0x2ea043, 0x1f2937);
floorGrid.position.y = 0;
scene.add(floorGrid);

// panelPivot will follow actual camera pan/tilt from /joint_states in Milestone 3.
const panelPivot = new THREE.Group();
panelPivot.position.set(0, 1.5, 0);
scene.add(panelPivot);

const screenGeo = new THREE.PlaneGeometry(2.2, 1.65); // 4:3 matching 640x480
const screenMat = new THREE.MeshBasicMaterial({ map: videoTexture, toneMapped: false });
const screenMesh = new THREE.Mesh(screenGeo, screenMat);
screenMesh.position.set(0, 0, -2.0);
panelPivot.add(screenMesh);

// Thin border frame behind the video panel for spatial depth cues.
const frameGeo = new THREE.PlaneGeometry(2.28, 1.73);
const frameMat = new THREE.MeshBasicMaterial({ color: 0x30363d });
const frameMesh = new THREE.Mesh(frameGeo, frameMat);
frameMesh.position.set(0, 0, -2.01);
panelPivot.add(frameMesh);

window.addEventListener('resize', () => {
  if (renderer.xr.isPresenting) return;
  camera.aspect = window.innerWidth / window.innerHeight;
  camera.updateProjectionMatrix();
  renderer.setSize(window.innerWidth, window.innerHeight, false);
});

renderer.setAnimationLoop(() => {
  renderer.render(scene, camera);
});

// ---- WebXR session handling ----
let activeSession = null;

async function initWebXr() {
  if (!navigator.xr) {
    enterVrBtn.disabled = true;
    enterVrBtn.textContent = 'WebXR Unavailable (Preview Mode)';
    xrHint.textContent = 'Desktop preview active. Open http://localhost:8088/ inside Meta Quest Browser over USB adb reverse for VR.';
    return;
  }
  try {
    const supported = await navigator.xr.isSessionSupported('immersive-vr');
    if (supported) {
      enterVrBtn.disabled = false;
      enterVrBtn.textContent = 'Enter VR';
      xrHint.textContent = 'WebXR ready. Click Enter VR to view the live robot camera in the headset.';
    } else {
      enterVrBtn.disabled = true;
      enterVrBtn.textContent = 'VR Not Supported on Device';
      xrHint.textContent = 'No immersive-vr headset detected. Previewing on desktop canvas.';
    }
  } catch (err) {
    enterVrBtn.disabled = true;
    enterVrBtn.textContent = 'WebXR Check Failed';
    xrHint.textContent = `WebXR error: ${err}`;
  }
}

enterVrBtn.addEventListener('click', async () => {
  if (activeSession) {
    await activeSession.end();
    return;
  }
  try {
    let session;
    try {
      session = await navigator.xr.requestSession('immersive-vr', {
        optionalFeatures: ['local-floor'],
      });
    } catch (_) {
      session = await navigator.xr.requestSession('immersive-vr');
    }
    activeSession = session;
    session.addEventListener('end', () => {
      activeSession = null;
      enterVrBtn.textContent = 'Enter VR';
    });
    await renderer.xr.setSession(session);
    enterVrBtn.textContent = 'Exit VR';
  } catch (err) {
    xrHint.textContent = `Failed to enter VR: ${err.message || err}`;
  }
});

// ---- Single-flight compressed image decoding (queue_length: 1, drop stale frames) ----
let decoding = false;
let pendingMsg = null;
let rxCount = 0;
let dispCount = 0;
let droppedCount = 0;
let decodeSumMs = 0;
let decodeSamples = 0;
let frameW = 0;
let frameH = 0;

function base64ToUint8Array(b64) {
  const binary = atob(b64);
  const len = binary.length;
  const bytes = new Uint8Array(len);
  for (let i = 0; i < len; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

function enqueueFrame(msg) {
  rxCount++;
  if (decoding) {
    if (pendingMsg !== null) {
      droppedCount++;
    }
    pendingMsg = msg;
    return;
  }
  decodeFrame(msg);
}

async function decodeFrame(msg) {
  if (!msg || !msg.data) return;
  decoding = true;
  const t0 = performance.now();
  try {
    const bytes = typeof msg.data === 'string'
      ? base64ToUint8Array(msg.data)
      : new Uint8Array(msg.data);
    const fmt = (msg.format || 'jpeg').toLowerCase();
    const mime = fmt.includes('png') ? 'image/png' : 'image/jpeg';
    const blob = new Blob([bytes], { type: mime });
    const bitmap = await createImageBitmap(blob);
    try {
      if (videoCanvas.width !== bitmap.width || videoCanvas.height !== bitmap.height) {
        videoCanvas.width = bitmap.width;
        videoCanvas.height = bitmap.height;
      }
      frameW = bitmap.width;
      frameH = bitmap.height;
      videoCtx.drawImage(bitmap, 0, 0);
      videoTexture.needsUpdate = true;
      dispCount++;
    } finally {
      bitmap.close();
    }
    decodeSumMs += performance.now() - t0;
    decodeSamples++;
  } catch (err) {
    // Ignore occasional malformed frame rather than stalling stream.
    console.warn('Frame decode error:', err);
  } finally {
    decoding = false;
    if (pendingMsg !== null) {
      const next = pendingMsg;
      pendingMsg = null;
      decodeFrame(next);
    }
  }
}

// ---- Metrics refresh every 500 ms ----
let lastMetricsTime = performance.now();
setInterval(() => {
  const now = performance.now();
  const dt = Math.max(0.1, (now - lastMetricsTime) / 1000);
  lastMetricsTime = now;
  mRxFps.textContent = (rxCount / dt).toFixed(1);
  mDispFps.textContent = (dispCount / dt).toFixed(1);
  mDropped.textContent = String(droppedCount);
  mDecode.textContent = decodeSamples > 0 ? (decodeSumMs / decodeSamples).toFixed(1) : '—';
  mSize.textContent = frameW > 0 ? `${frameW}x${frameH}` : '—';
  rxCount = 0;
  dispCount = 0;
  decodeSumMs = 0;
  decodeSamples = 0;
}, 500);

// ---- ROSBridge connection with auto-reconnect ----
let ros = null;
let imageSub = null;
let reconnectTimer = null;

function setRosState(state, text) {
  rosDot.className = state === 'ok' ? 'dot ok' : state === 'warn' ? 'dot warn' : 'dot';
  rosStatus.textContent = text;
}

function subscribeCamera(topicName) {
  if (!ros) return;
  if (imageSub) {
    imageSub.unsubscribe();
    imageSub = null;
  }
  imageSub = new window.ROSLIB.Topic({
    ros,
    name: topicName,
    messageType: 'sensor_msgs/msg/CompressedImage',
    queue_length: 1,
    throttle_rate: 0,
  });
  imageSub.subscribe(enqueueFrame);
}

topicSelect.addEventListener('change', () => {
  if (ros && ros.isConnected) {
    subscribeCamera(topicSelect.value);
  }
});

function connectRos() {
  if (reconnectTimer) {
    clearTimeout(reconnectTimer);
    reconnectTimer = null;
  }
  setRosState('warn', 'ROSBridge: connecting…');
  ros = new window.ROSLIB.Ros({ url: wsUrl });

  ros.on('connection', () => {
    setRosState('ok', `ROSBridge: connected (${wsHost}:9090)`);
    subscribeCamera(topicSelect.value);
  });

  ros.on('error', () => {
    setRosState('bad', 'ROSBridge: error (retrying…)');
  });

  ros.on('close', () => {
    setRosState('bad', 'ROSBridge: disconnected (retrying…)');
    if (imageSub) {
      imageSub.unsubscribe();
      imageSub = null;
    }
    reconnectTimer = setTimeout(connectRos, 2000);
  });
}

initWebXr();
connectRos();
