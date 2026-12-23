import * as THREE from './vendor/three.module.min.js';

// ---- Drive & safety constants (TurtleBot3 Waffle spec) ----
const DEADZONE = 0.1;
const MAX_LINEAR = 0.26; // m/s
const MAX_ANGULAR = 1.82; // rad/s
const CMD_INTERVAL_MS = 50; // 20 Hz while deadman is held

// ---- Head-tracking & pan/tilt camera constants ----
const PAN_LIMIT = 1.57; // rad (~±90°)
const TILT_LIMIT = 0.60; // rad (~±34°)
const HEAD_CMD_INTERVAL_MS = 34; // <=30 Hz (~29.4 Hz)
const HEAD_SMOOTH_TAU_S = 0.06; // exponential smoothing time constant
const HEAD_MIN_DELTA = 0.002; // rad
const DESKTOP_LOOK_SPEED = 1.2; // rad/s with I/J/K/L

// ---- UI references ----
const canvas = document.getElementById('xr-canvas');
const rosDot = document.getElementById('ros-dot');
const rosStatus = document.getElementById('ros-status');
const topicSelect = document.getElementById('topic-select');
const recenterBtn = document.getElementById('recenter-btn');
const enterVrBtn = document.getElementById('enter-vr-btn');
const xrHint = document.getElementById('xr-hint');
const wsUrlLabel = document.getElementById('ws-url');

const mRxFps = document.getElementById('m-rx-fps');
const mDispFps = document.getElementById('m-disp-fps');
const mDropped = document.getElementById('m-dropped');
const mDecode = document.getElementById('m-decode');
const mSize = document.getElementById('m-size');
const mDeadman = document.getElementById('m-deadman');
const mLin = document.getElementById('m-lin');
const mAng = document.getElementById('m-ang');
const mPan = document.getElementById('m-pan');
const mTilt = document.getElementById('m-tilt');

// ---- Connection configuration ----
const wsHost = window.location.hostname || 'localhost';
const wsUrl = `ws://${wsHost}:9090`;
wsUrlLabel.textContent = wsUrl;

// ---- Reusable offscreen video canvas & Three.js texture (low VRAM for Quadro P1000 / Quest 2) ----
const videoCanvas = document.createElement('canvas');
videoCanvas.width = 640;
videoCanvas.height = 480;
const videoCtx = videoCanvas.getContext('2d', { alpha: false, desynchronized: true });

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

// ---- In-VR status strip canvas (placed directly below video panel) ----
const statusCanvas = document.createElement('canvas');
statusCanvas.width = 512;
statusCanvas.height = 64;
const statusCtx = statusCanvas.getContext('2d');
const statusTexture = new THREE.CanvasTexture(statusCanvas);
statusTexture.colorSpace = THREE.SRGBColorSpace;
statusTexture.minFilter = THREE.LinearFilter;
statusTexture.magFilter = THREE.LinearFilter;
statusTexture.generateMipmaps = false;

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

const floorGrid = new THREE.GridHelper(16, 16, 0x2ea043, 0x1f2937);
floorGrid.position.y = 0;
scene.add(floorGrid);

// Comfort panel pivot: rotated to the camera's ACTUAL pan/tilt from /joint_states.
const panelPivot = new THREE.Group();
panelPivot.position.set(0, 1.5, 0);
panelPivot.rotation.order = 'YXZ';
scene.add(panelPivot);

const screenGeo = new THREE.PlaneGeometry(2.2, 1.65); // 4:3 matching 640x480
const screenMat = new THREE.MeshBasicMaterial({ map: videoTexture, toneMapped: false });
const screenMesh = new THREE.Mesh(screenGeo, screenMat);
screenMesh.position.set(0, 0, -2.0);
panelPivot.add(screenMesh);

const frameGeo = new THREE.PlaneGeometry(2.28, 1.73);
const frameMat = new THREE.MeshBasicMaterial({ color: 0x30363d });
const frameMesh = new THREE.Mesh(frameGeo, frameMat);
frameMesh.position.set(0, 0, -2.01);
panelPivot.add(frameMesh);

const statusGeo = new THREE.PlaneGeometry(2.2, 0.22);
const statusMat = new THREE.MeshBasicMaterial({ map: statusTexture, toneMapped: false });
const statusMesh = new THREE.Mesh(statusGeo, statusMat);
statusMesh.position.set(0, -0.98, -2.0);
panelPivot.add(statusMesh);

window.addEventListener('resize', () => {
  if (renderer.xr.isPresenting) return;
  camera.aspect = window.innerWidth / window.innerHeight;
  camera.updateProjectionMatrix();
  renderer.setSize(window.innerWidth, window.innerHeight, false);
});

// ---- ROS handles ----
let ros = null;
let imageSub = null;
let jointStatesSub = null;
let cmdVelPub = null;
let panCmdPub = null;
let tiltCmdPub = null;
let reconnectTimer = null;

// ---- Drive state ----
let rosConnected = false;
let wasDriving = false;
let pendingReconnectStop = false;
let lastCmdSentMs = 0;
let curLinear = 0;
let curAngular = 0;
let curDeadman = false;
let lastStatusDrawMs = 0;
let lastStatusKey = '';
let latestDispFps = 0;

// ---- Head-tracking state ----
const _headEuler = new THREE.Euler(0, 0, 0, 'YXZ');
const _headQuat = new THREE.Quaternion();
let refYaw = 0;
let refPitch = 0;
let hasHeadRef = false;
let prevAButton = false;
let targetPan = 0;
let targetTilt = 0;
let smoothPan = 0;
let smoothTilt = 0;
let lastSentPan = 0;
let lastSentTilt = 0;
let lastHeadSentMs = 0;
let lastLoopMs = performance.now();
let actualPan = 0;
let actualTilt = 0;
let hasJointFeedback = false;

function clamp(v, lo, hi) {
  return Math.max(lo, Math.min(hi, v));
}

function wrapAngle(a) {
  while (a > Math.PI) a -= Math.PI * 2;
  while (a < -Math.PI) a += Math.PI * 2;
  return a;
}

function applyDeadzone(raw, dz = DEADZONE) {
  const a = Math.abs(raw);
  if (!Number.isFinite(raw) || a < dz) return 0;
  const scaled = (a - dz) / (1 - dz);
  return clamp(Math.sign(raw) * scaled, -1, 1);
}

function makeTwist(linearX, angularZ) {
  return new window.ROSLIB.Message({
    linear: { x: linearX, y: 0.0, z: 0.0 },
    angular: { x: 0.0, y: 0.0, z: angularZ },
  });
}

function publishCmdVel(linearX, angularZ) {
  if (!rosConnected || !cmdVelPub) return false;
  cmdVelPub.publish(makeTwist(linearX, angularZ));
  return true;
}

function publishPanTilt(panRad, tiltRad, force = false) {
  if (!rosConnected || !panCmdPub || !tiltCmdPub) return false;
  if (!force &&
      Math.abs(panRad - lastSentPan) < HEAD_MIN_DELTA &&
      Math.abs(tiltRad - lastSentTilt) < HEAD_MIN_DELTA) {
    return false;
  }
  panCmdPub.publish(new window.ROSLIB.Message({ data: panRad }));
  tiltCmdPub.publish(new window.ROSLIB.Message({ data: tiltRad }));
  lastSentPan = panRad;
  lastSentTilt = tiltRad;
  return true;
}

function sendZeroStop(reason) {
  const hadMotion = wasDriving || curLinear !== 0 || curAngular !== 0;
  wasDriving = false;
  curDeadman = false;
  curLinear = 0;
  curAngular = 0;
  if (hadMotion) {
    if (!publishCmdVel(0, 0)) {
      pendingReconnectStop = true;
    } else if (reason) {
      console.info(`[VR Drive] Zero Twist sent (${reason})`);
    }
  }
  updateDriveHud(true);
}

function readHeadYawPitch(xrFrame) {
  if (!activeSession) return null;
  if (xrFrame) {
    const refSpace = renderer.xr.getReferenceSpace();
    if (refSpace) {
      const pose = xrFrame.getViewerPose(refSpace);
      if (pose && pose.transform && pose.transform.orientation) {
        const o = pose.transform.orientation;
        _headQuat.set(o.x, o.y, o.z, o.w);
        _headEuler.setFromQuaternion(_headQuat, 'YXZ');
        return { yaw: _headEuler.y, pitch: _headEuler.x };
      }
    }
  }
  const xrCam = renderer.xr.getCamera(camera);
  if (xrCam) {
    xrCam.getWorldQuaternion(_headQuat);
    _headEuler.setFromQuaternion(_headQuat, 'YXZ');
    return { yaw: _headEuler.y, pitch: _headEuler.x };
  }
  return null;
}

function recenterHead(xrFrame) {
  if (activeSession) {
    const pose = readHeadYawPitch(xrFrame);
    if (pose) {
      refYaw = pose.yaw;
      refPitch = pose.pitch;
      hasHeadRef = true;
    } else {
      hasHeadRef = false;
    }
  }
  targetPan = 0;
  targetTilt = 0;
  smoothPan = 0;
  smoothTilt = 0;
  publishPanTilt(0, 0, true);
  updateDriveHud(true);
}

recenterBtn.addEventListener('click', () => recenterHead(null));

// ---- Desktop Shift + WASD (drive), I/J/K/L (look), R (recenter) ----
const keysDown = new Set();
window.addEventListener('keydown', (e) => {
  keysDown.add(e.code);
  if (e.code === 'KeyR' && !e.repeat) {
    recenterHead(null);
  }
});
window.addEventListener('keyup', (e) => {
  keysDown.delete(e.code);
  if (!e.shiftKey || e.code === 'ShiftLeft' || e.code === 'ShiftRight') {
    if (wasDriving && !activeSession) sendZeroStop('shift released');
  }
});

// Safety stops on focus loss, hide, or unload
window.addEventListener('blur', () => {
  keysDown.clear();
  sendZeroStop('window blur');
});
window.addEventListener('pagehide', () => sendZeroStop('pagehide'));
window.addEventListener('beforeunload', () => sendZeroStop('beforeunload'));
document.addEventListener('visibilitychange', () => {
  if (document.hidden) {
    keysDown.clear();
    sendZeroStop('tab hidden');
  }
});

function readRightController(session) {
  if (!session || !session.inputSources) {
    return { found: false, grip: false, aButton: false, linear: 0, angular: 0 };
  }
  for (const src of session.inputSources) {
    if (src.handedness !== 'right' || !src.gamepad) continue;
    const gp = src.gamepad;
    const gripBtn = gp.buttons && gp.buttons.length > 1 ? gp.buttons[1] : null;
    const grip = Boolean(gripBtn && (gripBtn.pressed || gripBtn.value > 0.5));
    // xr-standard Quest 2 mapping: buttons[4] is the A button on the right controller.
    const aBtn = gp.buttons && gp.buttons.length > 4 ? gp.buttons[4] : null;
    const aButton = Boolean(aBtn && aBtn.pressed);
    let ax = 0;
    let ay = 0;
    if (gp.axes && gp.axes.length >= 4) {
      ax = gp.axes[2];
      ay = gp.axes[3];
    } else if (gp.axes && gp.axes.length >= 2) {
      ax = gp.axes[0];
      ay = gp.axes[1];
    }
    const linear = -applyDeadzone(ay) * MAX_LINEAR;
    const angular = -applyDeadzone(ax) * MAX_ANGULAR;
    return { found: true, grip, aButton, linear, angular };
  }
  return { found: false, grip: false, aButton: false, linear: 0, angular: 0 };
}

function readDesktopDrive() {
  const shift = keysDown.has('ShiftLeft') || keysDown.has('ShiftRight');
  if (!shift) return { found: true, grip: false, aButton: false, linear: 0, angular: 0 };
  let lin = 0;
  let ang = 0;
  if (keysDown.has('KeyW') || keysDown.has('ArrowUp')) lin += 1;
  if (keysDown.has('KeyS') || keysDown.has('ArrowDown')) lin -= 1;
  if (keysDown.has('KeyA') || keysDown.has('ArrowLeft')) ang += 1;
  if (keysDown.has('KeyD') || keysDown.has('ArrowRight')) ang -= 1;
  return {
    found: true,
    grip: true,
    aButton: false,
    linear: lin * MAX_LINEAR,
    angular: ang * MAX_ANGULAR,
  };
}

function tickHeadTracking(nowMs, dtSec, xrFrame, aPressed) {
  if (aPressed && !prevAButton) {
    recenterHead(xrFrame);
  }
  prevAButton = aPressed;

  if (activeSession) {
    const pose = readHeadYawPitch(xrFrame);
    if (pose) {
      if (!hasHeadRef) {
        refYaw = pose.yaw;
        refPitch = pose.pitch;
        hasHeadRef = true;
      }
      const deltaYaw = wrapAngle(pose.yaw - refYaw);
      const deltaPitch = pose.pitch - refPitch;
      // +yaw in ROS/Three turns left; +pitch in ROS Y-axis looks down, so invert pitch.
      targetPan = clamp(deltaYaw, -PAN_LIMIT, PAN_LIMIT);
      targetTilt = clamp(-deltaPitch, -TILT_LIMIT, TILT_LIMIT);
    }
  } else {
    // Desktop preview: I/K tilt up/down, J/L pan left/right.
    if (keysDown.has('KeyJ')) targetPan = clamp(targetPan + DESKTOP_LOOK_SPEED * dtSec, -PAN_LIMIT, PAN_LIMIT);
    if (keysDown.has('KeyL')) targetPan = clamp(targetPan - DESKTOP_LOOK_SPEED * dtSec, -PAN_LIMIT, PAN_LIMIT);
    if (keysDown.has('KeyI')) targetTilt = clamp(targetTilt - DESKTOP_LOOK_SPEED * dtSec, -TILT_LIMIT, TILT_LIMIT);
    if (keysDown.has('KeyK')) targetTilt = clamp(targetTilt + DESKTOP_LOOK_SPEED * dtSec, -TILT_LIMIT, TILT_LIMIT);
  }

  const alpha = 1 - Math.exp(-Math.max(0, dtSec) / HEAD_SMOOTH_TAU_S);
  smoothPan += (targetPan - smoothPan) * alpha;
  smoothTilt += (targetTilt - smoothTilt) * alpha;

  if (nowMs - lastHeadSentMs >= HEAD_CMD_INTERVAL_MS) {
    lastHeadSentMs = nowMs;
    publishPanTilt(smoothPan, smoothTilt, false);
  }

  // Place the comfort panel at the camera's ACTUAL pan/tilt angle (from /joint_states)
  // so head/camera latency does not drag the world violently across the eyes.
  const dispPan = hasJointFeedback ? actualPan : smoothPan;
  const dispTilt = hasJointFeedback ? actualTilt : smoothTilt;
  panelPivot.rotation.y = dispPan;
  panelPivot.rotation.x = -dispTilt;
}

function drawInVrStatus(force = false) {
  const now = performance.now();
  const panDeg = ((hasJointFeedback ? actualPan : smoothPan) * 180) / Math.PI;
  const tiltDeg = ((hasJointFeedback ? actualTilt : smoothTilt) * 180) / Math.PI;
  const key = `${rosConnected}|${curDeadman}|${curLinear.toFixed(2)}|${curAngular.toFixed(2)}|${panDeg.toFixed(0)}|${tiltDeg.toFixed(0)}|${latestDispFps.toFixed(0)}`;
  if (!force && key === lastStatusKey && (now - lastStatusDrawMs) < 250) return;
  lastStatusKey = key;
  lastStatusDrawMs = now;

  statusCtx.fillStyle = '#161b22';
  statusCtx.fillRect(0, 0, 512, 64);
  statusCtx.strokeStyle = curDeadman ? '#2ea043' : '#30363d';
  statusCtx.lineWidth = 3;
  statusCtx.strokeRect(2, 2, 508, 60);

  statusCtx.fillStyle = rosConnected ? '#3fb950' : '#f85149';
  statusCtx.beginPath();
  statusCtx.arc(20, 32, 7, 0, Math.PI * 2);
  statusCtx.fill();

  statusCtx.fillStyle = '#e6edf3';
  statusCtx.font = 'bold 17px monospace';
  statusCtx.textBaseline = 'middle';
  statusCtx.fillText(rosConnected ? 'ROS' : 'OFF', 34, 33);

  statusCtx.fillStyle = curDeadman ? '#3fb950' : '#f59e0b';
  statusCtx.fillText(curDeadman ? 'DRIVE' : 'GRIP', 84, 33);

  statusCtx.fillStyle = '#2dd4bf';
  statusCtx.fillText(`v:${curLinear.toFixed(2)}`, 154, 33);
  statusCtx.fillText(`w:${curAngular.toFixed(2)}`, 238, 33);
  statusCtx.fillText(`P:${panDeg.toFixed(0)}°`, 326, 33);
  statusCtx.fillText(`T:${tiltDeg.toFixed(0)}°`, 392, 33);

  statusCtx.fillStyle = '#8b949e';
  statusCtx.fillText(`${latestDispFps.toFixed(0)}f`, 464, 33);

  statusTexture.needsUpdate = true;
}

function updateDriveHud(force = false) {
  const dispPanDeg = ((hasJointFeedback ? actualPan : smoothPan) * 180) / Math.PI;
  const dispTiltDeg = ((hasJointFeedback ? actualTilt : smoothTilt) * 180) / Math.PI;
  mDeadman.textContent = curDeadman ? 'DRIVING' : 'HOLD GRIP';
  mDeadman.className = curDeadman ? 'metric-val driving' : 'metric-val idle';
  mLin.textContent = curLinear.toFixed(2);
  mAng.textContent = curAngular.toFixed(2);
  mPan.textContent = `${dispPanDeg.toFixed(0)}°`;
  mTilt.textContent = `${dispTiltDeg.toFixed(0)}°`;
  drawInVrStatus(force);
}

function tickDriveControl(nowMs, input) {
  if (!input.found || !input.grip) {
    if (wasDriving) {
      sendZeroStop(input.found ? 'grip released' : 'right controller lost');
    } else {
      curDeadman = false;
      curLinear = 0;
      curAngular = 0;
    }
    return;
  }

  curDeadman = true;
  curLinear = Math.abs(input.linear) < 1e-4 ? 0 : input.linear;
  curAngular = Math.abs(input.angular) < 1e-4 ? 0 : input.angular;
  wasDriving = true;

  if (nowMs - lastCmdSentMs >= CMD_INTERVAL_MS) {
    lastCmdSentMs = nowMs;
    publishCmdVel(curLinear, curAngular);
  }
}

// ---- WebXR session handling ----
let activeSession = null;

async function initWebXr() {
  if (!navigator.xr) {
    enterVrBtn.disabled = true;
    enterVrBtn.textContent = 'WebXR Unavailable (Preview Mode)';
    xrHint.textContent = 'Desktop preview: Shift+WASD drive · I/J/K/L pan/tilt · R recenter';
    return;
  }
  try {
    const supported = await navigator.xr.isSessionSupported('immersive-vr');
    if (supported) {
      enterVrBtn.disabled = false;
      enterVrBtn.textContent = 'Enter VR';
      xrHint.textContent = 'WebXR ready: Hold Right Grip + Stick to drive · Move head to pan/tilt · A to recenter';
    } else {
      enterVrBtn.disabled = true;
      enterVrBtn.textContent = 'VR Not Supported on Device';
      xrHint.textContent = 'No headset detected · Desktop preview: Shift+WASD drive · I/J/K/L look · R recenter';
    }
  } catch (err) {
    enterVrBtn.disabled = true;
    enterVrBtn.textContent = 'WebXR Check Failed';
    xrHint.textContent = `WebXR error: ${err}`;
  }
}

enterVrBtn.addEventListener('click', async () => {
  if (activeSession) {
    sendZeroStop('exit VR click');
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
    hasHeadRef = false;
    session.addEventListener('end', () => {
      sendZeroStop('XR session end');
      targetPan = 0;
      targetTilt = 0;
      smoothPan = 0;
      smoothTilt = 0;
      hasHeadRef = false;
      prevAButton = false;
      publishPanTilt(0, 0, true);
      activeSession = null;
      enterVrBtn.textContent = 'Enter VR';
    });
    await renderer.xr.setSession(session);
    enterVrBtn.textContent = 'Exit VR';
  } catch (err) {
    xrHint.textContent = `Failed to enter VR: ${err.message || err}`;
  }
});

// ---- Render loop (polls controller + head pose at XR/display frame rate) ----
renderer.setAnimationLoop((_time, xrFrame) => {
  const nowMs = performance.now();
  const dtSec = clamp((nowMs - lastLoopMs) / 1000, 0.001, 0.1);
  lastLoopMs = nowMs;

  const input = activeSession ? readRightController(activeSession) : readDesktopDrive();
  tickDriveControl(nowMs, input);
  tickHeadTracking(nowMs, dtSec, xrFrame, input.aButton);
  updateDriveHud(false);
  renderer.render(scene, camera);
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
  const dispFps = dispCount / dt;
  latestDispFps = dispFps;
  mRxFps.textContent = (rxCount / dt).toFixed(1);
  mDispFps.textContent = dispFps.toFixed(1);
  mDropped.textContent = String(droppedCount);
  mDecode.textContent = decodeSamples > 0 ? (decodeSumMs / decodeSamples).toFixed(1) : '—';
  mSize.textContent = frameW > 0 ? `${frameW}x${frameH}` : '—';
  rxCount = 0;
  dispCount = 0;
  decodeSumMs = 0;
  decodeSamples = 0;
  drawInVrStatus(false);
}, 500);

// ---- ROSBridge connection with auto-reconnect ----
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

function onJointState(msg) {
  if (!msg || !Array.isArray(msg.name) || !Array.isArray(msg.position)) return;
  let updated = false;
  for (let i = 0; i < msg.name.length; i++) {
    if (msg.name[i] === 'camera_pan_joint' && Number.isFinite(msg.position[i])) {
      actualPan = msg.position[i];
      updated = true;
    } else if (msg.name[i] === 'camera_tilt_joint' && Number.isFinite(msg.position[i])) {
      actualTilt = msg.position[i];
      updated = true;
    }
  }
  if (updated) hasJointFeedback = true;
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
    rosConnected = true;
    setRosState('ok', `ROSBridge: connected (${wsHost}:9090)`);

    cmdVelPub = new window.ROSLIB.Topic({
      ros,
      name: '/vr/cmd_vel',
      messageType: 'geometry_msgs/msg/Twist',
    });
    cmdVelPub.advertise();

    panCmdPub = new window.ROSLIB.Topic({
      ros,
      name: '/vr/camera_pan_cmd',
      messageType: 'std_msgs/msg/Float64',
    });
    panCmdPub.advertise();

    tiltCmdPub = new window.ROSLIB.Topic({
      ros,
      name: '/vr/camera_tilt_cmd',
      messageType: 'std_msgs/msg/Float64',
    });
    tiltCmdPub.advertise();

    jointStatesSub = new window.ROSLIB.Topic({
      ros,
      name: '/joint_states',
      messageType: 'sensor_msgs/msg/JointState',
      queue_length: 1,
      throttle_rate: 30,
    });
    jointStatesSub.subscribe(onJointState);

    if (pendingReconnectStop) {
      pendingReconnectStop = false;
      publishCmdVel(0, 0);
      console.info('[VR Drive] Sent safety zero Twist on reconnect');
    }
    subscribeCamera(topicSelect.value);
    drawInVrStatus(true);
  });

  ros.on('error', () => {
    if (wasDriving) pendingReconnectStop = true;
    rosConnected = false;
    setRosState('bad', 'ROSBridge: error (retrying…)');
    drawInVrStatus(true);
  });

  ros.on('close', () => {
    if (wasDriving) pendingReconnectStop = true;
    wasDriving = false;
    curDeadman = false;
    curLinear = 0;
    curAngular = 0;
    rosConnected = false;
    hasJointFeedback = false;
    cmdVelPub = null;
    panCmdPub = null;
    tiltCmdPub = null;
    setRosState('bad', 'ROSBridge: disconnected (retrying…)');
    if (imageSub) {
      imageSub.unsubscribe();
      imageSub = null;
    }
    if (jointStatesSub) {
      jointStatesSub.unsubscribe();
      jointStatesSub = null;
    }
    drawInVrStatus(true);
    reconnectTimer = setTimeout(connectRos, 2000);
  });
}

drawInVrStatus(true);
initWebXr();
connectRos();
