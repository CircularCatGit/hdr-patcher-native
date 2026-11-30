@echo off
echo Setting up Native RTX 2080 HDR Patcher files...
if not exist "js" mkdir "js"

powershell -NoProfile -Command "$ErrorActionPreference='Stop'; ^
Set-Content -Encoding UTF8 -Path 'package.json' -Value @'
{
  "name": "hdr-patcher-native",
  "version": "1.0.0",
  "description": "Native Windows SDR to HDR10 Converter (NVENC GPU Accelerated)",
  "main": "electron-main.js",
  "scripts": {
    "start": "electron .",
    "build": "electron-builder --win"
  },
  "devDependencies": {
    "electron": "^33.2.0"
  }
}
'@; ^
Set-Content -Encoding UTF8 -Path 'electron-main.js' -Value @'
const { app, BrowserWindow, ipcMain, dialog, shell } = require('electron');
const path = require('path');
const fs = require('fs');
const os = require('os');
const { pathToFileURL } = require('url');
const { spawn } = require('child_process');

app.commandLine.appendSwitch('disable-gpu-shader-disk-cache');

let activeProcess = null;
let mainWindow = null;

function createWindow() {
  mainWindow = new BrowserWindow({
    width: 1120,
    height: 880,
    backgroundColor: '#0e0e11',
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
      webSecurity: false
    }
  });

  mainWindow.loadFile('index.html');

  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    shell.openExternal(url);
    return { action: 'deny' };
  });
}

app.whenReady().then(createWindow);

app.on('window-all-closed', () => {
  if (activeProcess) activeProcess.kill('SIGKILL');
  app.quit();
});

ipcMain.handle('pick-video-file', async () => {
  const result = await dialog.showOpenDialog(mainWindow, {
    title: 'Select a Video File',
    properties: ['openFile'],
    filters: [
      { name: 'Videos', extensions: ['mp4', 'mkv', 'mov', 'webm', 'avi', 'm4v', 'ts'] },
      { name: 'All Files', extensions: ['*'] }
    ]
  });
  if (result.canceled || !result.filePaths.length) return null;
  const filePath = result.filePaths[0];
  const stats = fs.statSync(filePath);
  return {
    filePath,
    fileUrl: pathToFileURL(filePath).href,
    name: path.basename(filePath),
    size: stats.size
  };
});

ipcMain.handle('probe-video', async (_, filePath) => {
  return new Promise((resolve, reject) => {
    const args = [
      '-v', 'quiet',
      '-print_format', 'json',
      '-show_format',
      '-show_streams',
      filePath
    ];

    const proc = spawn('ffprobe', args);
    let stdout = '';
    let stderr = '';

    proc.stdout.on('data', (d) => (stdout += d.toString()));
    proc.stderr.on('data', (d) => (stderr += d.toString()));

    proc.on('error', (err) => {
      reject(new Error('Could not start ffprobe. Make sure FFmpeg is installed in PATH. (' + err.message + ')'));
    });

    proc.on('close', (code) => {
      if (code !== 0) return reject(new Error('FFprobe failed: ' + (stderr || 'Unsupported file')));
      try {
        resolve(JSON.parse(stdout));
      } catch (e) {
        reject(new Error('Failed to parse video metadata.'));
      }
    });
  });
});

ipcMain.handle('convert-hdr', async (event, { inputPath, intensity, forceColorMetadata, durationSec }) => {
  const tempOut = path.join(os.tmpdir(), 'hdr_patcher_' + Date.now() + '.mp4');
  const npl = Math.round(100 + (Math.max(0, Math.min(100, Number(intensity) || 50)) / 100) * 900);

  const zscaleIn = forceColorMetadata
    ? 'zscale=tin=bt709:min=bt709:pin=bt709:rin=limited:t=linear:npl=' + npl
    : 'zscale=t=linear:npl=' + npl;

  const vf = zscaleIn + ',format=gbrpf32le,zscale=p=bt2020:t=smpte2084:m=bt2020nc:r=limited,format=yuv420p10le';

  const args = [
    '-y',
    '-i', inputPath,
    '-map', '0:v:0',
    '-map', '0:a?',
    '-vf', vf,
    '-c:v', 'hevc_nvenc',
    '-profile:v', 'main10',
    '-preset', 'p6',
    '-rc', 'vbr',
    '-cq', '18',
    '-b:v', '0',
    '-tag:v', 'hvc1',
    '-color_primaries', 'bt2020',
    '-color_trc', 'smpte2084',
    '-colorspace', 'bt2020nc',
    '-color_range', 'tv',
    '-c:a', 'aac',
    '-b:a', '192k',
    '-movflags', '+faststart',
    tempOut
  ];

  return new Promise((resolve, reject) => {
    const proc = spawn('ffmpeg', args);
    activeProcess = proc;
    let stderrTail = '';

    proc.stderr.on('data', (chunk) => {
      const text = chunk.toString();
      stderrTail = (stderrTail + text).slice(-2000);

      const match = text.match(/time=(\d+):(\d+):(\d+\.\d+)/);
      if (match && durationSec > 0) {
        const currentSec = Number(match[1]) * 3600 + Number(match[2]) * 60 + Number(match[3]);
        const ratio = Math.max(0, Math.min(1, currentSec / durationSec));
        event.sender.send('hdr-progress', { ratio });
      }
    });

    proc.on('error', (err) => {
      activeProcess = null;
      reject(new Error('FFmpeg failed to launch: ' + err.message));
    });

    proc.on('close', (code) => {
      activeProcess = null;
      if (code === 0 && fs.existsSync(tempOut)) {
        const stats = fs.statSync(tempOut);
        resolve({
          outputPath: tempOut,
          outputUrl: pathToFileURL(tempOut).href,
          byteLength: stats.size
        });
      } else {
        reject(new Error('NVENC encoding failed (code ' + code + '). Details: ' + stderrTail.slice(-300)));
      }
    });
  });
});

ipcMain.handle('cancel-hdr', async () => {
  if (activeProcess) {
    activeProcess.kill('SIGKILL');
    activeProcess = null;
  }
});

ipcMain.handle('delete-temp', async (_, filePath) => {
  if (filePath && fs.existsSync(filePath)) {
    try { fs.unlinkSync(filePath); } catch {}
  }
});
'@; ^
Set-Content -Encoding UTF8 -Path 'preload.js' -Value @'
const { contextBridge, ipcRenderer, webUtils } = require('electron');

contextBridge.exposeInMainWorld('nativeHDR', {
  pickVideoFile: () => ipcRenderer.invoke('pick-video-file'),
  getDroppedFileInfo: (file) => {
    const filePath = webUtils.getPathForFile(file);
    const fileUrl = 'file:///' + filePath.replace(/\\/g, '/').replace(/^\/+/, '');
    return { filePath, fileUrl, name: file.name, size: file.size };
  },
  probeVideo: (filePath) => ipcRenderer.invoke('probe-video', filePath),
  convertHDR: (opts) => ipcRenderer.invoke('convert-hdr', opts),
  cancelHDR: () => ipcRenderer.invoke('cancel-hdr'),
  deleteTemp: (filePath) => ipcRenderer.invoke('delete-temp', filePath),
  onProgress: (cb) => {
    const listener = (_, data) => cb(data);
    ipcRenderer.on('hdr-progress', listener);
    return () => ipcRenderer.removeListener('hdr-progress', listener);
  }
});
'@; ^
Set-Content -Encoding UTF8 -Path 'js\bootstrap.js' -Value @'
import("./app.js").catch((error) => {
  console.error("The application could not start.", error);
});
'@; ^
Set-Content -Encoding UTF8 -Path 'js\app.js' -Value @'
import {
  formatBytes,
  formatDuration,
  safeOutputBaseName,
} from "./utils.js";

const elements = {
  dropzone: document.querySelector("#dropzone"),
  fileInput: document.querySelector("#file-input"),
  chooseButton: document.querySelector("#choose-button"),
  fileRow: document.querySelector("#file-row"),
  fileName: document.querySelector("#file-name"),
  fileSize: document.querySelector("#file-size"),
  removeFile: document.querySelector("#remove-file"),
  infoCard: document.querySelector("#info-card"),
  analysisStatus: document.querySelector("#analysis-status"),
  compatibilityNotice: document.querySelector("#compatibility-notice"),
  forceProcess: document.querySelector("#force-process"),
  intensity: document.querySelector("#intensity"),
  intensityValue: document.querySelector("#intensity-value"),
  originalPreview: document.querySelector("#original-preview"),
  hdrPreview: document.querySelector("#hdr-preview"),
  compareOverlay: document.querySelector("#compare-overlay"),
  compareRange: document.querySelector("#compare-range"),
  compareDivider: document.querySelector("#compare-divider"),
  compareNote: document.querySelector("#compare-note"),
  previewEmpty: document.querySelector("#preview-empty"),
  playToggle: document.querySelector("#play-toggle"),
  startButton: document.querySelector("#start-button"),
  cancelButton: document.querySelector("#cancel-button"),
  processStatus: document.querySelector("#process-status-text"),
  statusDot: document.querySelector("#status-dot"),
  progressValue: document.querySelector("#progress-value"),
  progressFill: document.querySelector("#progress-fill"),
  progressTrack: document.querySelector("#progress-track"),
  processMessage: document.querySelector("#process-message"),
  elapsedTime: document.querySelector("#elapsed-time"),
  exportCard: document.querySelector("#export-card"),
  exportPreview: document.querySelector("#export-preview"),
  outputName: document.querySelector("#output-name"),
  outputStats: document.querySelector("#output-stats"),
  downloadButton: document.querySelector("#download-button"),
  toast: document.querySelector("#toast"),
};

const metadataElements = {
  resolution: document.querySelector("#meta-resolution"),
  fps: document.querySelector("#meta-fps"),
  duration: document.querySelector("#meta-duration"),
  codec: document.querySelector("#meta-codec"),
  bitrate: document.querySelector("#meta-bitrate"),
  color: document.querySelector("#meta-color"),
  pixfmt: document.querySelector("#meta-pixfmt"),
  audio: document.querySelector("#meta-audio"),
};

const state = {
  fileInfo: null,
  metadata: null,
  outputUrl: null,
  outputTempPath: null,
  busy: false,
  generation: 0,
  startedAt: null,
  timer: null,
  toastTimer: null,
  syncingPreview: false,
};

function showToast(message) {
  elements.toast.textContent = message;
  elements.toast.classList.remove("hidden");
  clearTimeout(state.toastTimer);
  state.toastTimer = setTimeout(() => elements.toast.classList.add("hidden"), 7000);
}

function setStatus(message, mode = "idle") {
  elements.processStatus.textContent = message;
  elements.statusDot.className = "status-dot" + (mode === "active" ? " active" : mode === "success" ? " success" : "");
}

function setProgress(percent) {
  const clamped = Math.max(0, Math.min(100, percent));
  elements.progressFill.style.width = clamped + "%";
  elements.progressTrack.setAttribute("aria-valuenow", String(Math.round(clamped)));
  elements.progressValue.textContent = Math.round(clamped) + "%";
}

function setIndeterminateProgress() {
  elements.progressFill.style.width = "35%";
  elements.progressFill.classList.add("indeterminate");
  elements.progressTrack.removeAttribute("aria-valuenow");
  elements.progressValue.textContent = "…";
}

function clearIndeterminateProgress() {
  elements.progressFill.classList.remove("indeterminate");
  elements.progressFill.style.width = "0";
  elements.progressTrack.setAttribute("aria-valuenow", "0");
  elements.progressValue.textContent = "—";
}

function updateElapsed() {
  if (!state.startedAt) return;
  elements.elapsedTime.textContent = formatDuration((Date.now() - state.startedAt) / 1000);
}

function setBusy(busy) {
  state.busy = busy;
  elements.startButton.disabled = busy || !isConvertible();
  elements.chooseButton.disabled = busy;
  elements.removeFile.disabled = busy;
  elements.forceProcess.disabled = busy || !state.metadata;
  elements.cancelButton.classList.toggle("hidden", !busy);
  if (busy) {
    state.startedAt = Date.now();
    clearInterval(state.timer);
    state.timer = setInterval(updateElapsed, 250);
  } else {
    clearInterval(state.timer);
    state.timer = null;
    state.startedAt = null;
  }
}

function isConvertible() {
  const { width, height } = state.metadata || {};
  return Boolean(
    state.fileInfo
    && state.metadata
    && (state.metadata.isSDR || elements.forceProcess.checked)
    && Number.isInteger(width)
    && width > 0
    && width % 2 === 0
    && Number.isInteger(height)
    && height > 0
    && height % 2 === 0,
  );
}

function hasSupportedDimensions(metadata) {
  return Number.isInteger(metadata.width)
    && metadata.width > 0
    && metadata.width % 2 === 0
    && Number.isInteger(metadata.height)
    && metadata.height > 0
    && metadata.height % 2 === 0;
}

function clearOutput() {
  if (state.outputTempPath) {
    window.nativeHDR.deleteTemp(state.outputTempPath);
    state.outputTempPath = null;
  }
  state.outputUrl = null;
  elements.exportPreview.removeAttribute("src");
  elements.exportPreview.load();
  elements.downloadButton.removeAttribute("href");
  elements.exportCard.classList.add("hidden");
}

function parseProbeMetadata(probe) {
  const video = (probe.streams || []).find((s) => s.codec_type === "video");
  if (!video) throw new Error("No video stream found in this file.");
  const audio = (probe.streams || []).find((s) => s.codec_type === "audio");

  const width = Number(video.width) || 0;
  const height = Number(video.height) || 0;
  const durationSec = Number(video.duration || (probe.format && probe.format.duration) || 0);

  let fpsNum = 0;
  if (video.r_frame_rate && video.r_frame_rate.includes("/")) {
    const parts = video.r_frame_rate.split("/").map(Number);
    if (parts[1] > 0) fpsNum = parts[0] / parts[1];
  }

  const primaries = (video.color_primaries || "").toLowerCase();
  const transfer = (video.color_transfer || "").toLowerCase();

  const isHDR = primaries === "bt2020" || transfer === "smpte2084" || transfer === "arib-std-b67";
  const isExplicitBT709 = primaries === "bt709" && transfer === "bt709";
  const isUntaggedOrInferred = !isHDR && (!primaries || primaries === "unknown" || primaries === "bt709");

  const bitrateRaw = Number(video.bit_rate || (probe.format && probe.format.bit_rate) || 0);

  return {
    width,
    height,
    durationSec,
    isSDR: !isHDR && (isExplicitBT709 || isUntaggedOrInferred),
    colorMetadataInferred: !isHDR && !isExplicitBT709 && isUntaggedOrInferred,
    display: {
      resolution: width && height ? width + " × " + height : "Unknown",
      fps: fpsNum ? fpsNum.toFixed(2).replace(/\.00$/, "") + " fps" : "Unknown",
      duration: durationSec ? formatDuration(durationSec) : "Unknown",
      codec: (video.codec_name || "Unknown").toUpperCase(),
      bitrate: bitrateRaw ? (bitrateRaw / 1000000).toFixed(1) + " Mbps" : "Variable",
      color: (primaries || "untagged") + " / " + (transfer || "untagged"),
      pixfmt: video.pix_fmt || "Unknown",
      audio: audio ? audio.codec_name.toUpperCase() + " (" + (audio.channels || 2) + "ch)" : "None",
    },
  };
}

function renderMetadata(metadata) {
  Object.entries(metadata.display).forEach(([key, value]) => {
    if (metadataElements[key]) metadataElements[key].textContent = value;
  });
  elements.analysisStatus.textContent = "ANALYSIS COMPLETE";
  updateCompatibilityState();
}

function updateCompatibilityState() {
  const metadata = state.metadata;
  if (!metadata) return;
  elements.compatibilityNotice.classList.add("hidden");
  if (!hasSupportedDimensions(metadata)) {
    elements.compatibilityNotice.textContent =
      "This video needs known, even dimensions for 10-bit 4:2:0 HEVC. The converter will not resize the source video.";
    elements.compatibilityNotice.classList.remove("hidden");
  } else if (!metadata.isSDR && elements.forceProcess.checked) {
    elements.compatibilityNotice.textContent =
      "Forced processing assumes BT.709 SDR input. If this video is HDR or uses another color format, its converted colors and brightness may be incorrect.";
    elements.compatibilityNotice.classList.remove("hidden");
  } else if (!metadata.isSDR) {
    elements.compatibilityNotice.textContent =
      "This video is HDR already, uses an unsupported color space, or has incomplete SDR metadata. Enable force processing only if you know the source is SDR.";
    elements.compatibilityNotice.classList.remove("hidden");
  } else if (metadata.colorMetadataInferred) {
    elements.compatibilityNotice.textContent =
      "The file omits explicit BT.709 primaries/transfer tags. Missing tags are treated as BT.709 SDR; confirm this matches the source.";
    elements.compatibilityNotice.classList.remove("hidden");
  }
  elements.startButton.disabled = state.busy || !isConvertible();
  if (state.busy) return;
  if (!isConvertible()) {
    setStatus(!hasSupportedDimensions(metadata) ? "Unsupported dimensions" : "Unsupported input");
    elements.processMessage.textContent = !hasSupportedDimensions(metadata)
      ? "10-bit 4:2:0 HEVC requires known, even video dimensions; the source will not be resized."
      : "Only BT.709 SDR input can be converted unless force processing is enabled.";
  } else if (!metadata.isSDR) {
    setStatus("Ready to force convert");
    elements.processMessage.textContent = "Forced conversion will interpret the source color metadata as BT.709 SDR.";
  } else {
    setStatus("Ready to convert");
    elements.processMessage.textContent = "Ready to convert natively using zscale and your RTX 2080 (hevc_nvenc Main 10).";
  }
}

function clearFileState() {
  elements.forceProcess.checked = false;
  elements.forceProcess.disabled = true;
  state.fileInfo = null;
  state.metadata = null;
  if (elements.fileInput) elements.fileInput.value = "";
  elements.fileRow.classList.add("hidden");
  elements.infoCard.classList.add("hidden");
  elements.originalPreview.removeAttribute("src");
  elements.hdrPreview.removeAttribute("src");
  elements.originalPreview.load();
  elements.hdrPreview.load();
  elements.previewEmpty.classList.remove("hidden");
  elements.playToggle.disabled = true;
  elements.compareRange.disabled = true;
  elements.compareNote.textContent = "Complete a conversion to compare";
  elements.compareDivider.classList.add("hidden");
  elements.compareOverlay.style.clipPath = "inset(0 0 0 50%)";
  clearOutput();
  elements.compatibilityNotice.classList.add("hidden");
  elements.startButton.disabled = true;
  clearIndeterminateProgress();
  setStatus("Ready when you are");
  elements.processMessage.textContent = "Native GPU acceleration enabled via NVIDIA NVENC.";
  elements.elapsedTime.textContent = "00:00";
}

async function handleSelectedFileInfo(fileInfo) {
  if (!fileInfo || !fileInfo.filePath) return;
  if (state.busy) {
    showToast("Wait for the current video operation to finish or cancel it first.");
    return;
  }

  clearFileState();
  const generation = ++state.generation;
  state.fileInfo = fileInfo;

  elements.fileName.textContent = fileInfo.name;
  elements.fileSize.textContent = formatBytes(fileInfo.size);
  elements.fileRow.classList.remove("hidden");
  elements.infoCard.classList.remove("hidden");
  elements.analysisStatus.textContent = "ANALYZING LOCALLY";
  elements.originalPreview.src = fileInfo.fileUrl;
  elements.previewEmpty.classList.add("hidden");
  elements.playToggle.disabled = false;
  elements.playToggle.innerHTML = '<span aria-hidden="true">▶</span> Play video';
  elements.startButton.disabled = true;
  elements.processMessage.textContent = "Inspecting video stream with native FFprobe...";
  setIndeterminateProgress();
  setStatus("Analyzing video", "active");
  setBusy(true);

  try {
    const probe = await window.nativeHDR.probeVideo(fileInfo.filePath);
    if (generation !== state.generation) return;
    const metadata = parseProbeMetadata(probe);
    state.metadata = metadata;
    renderMetadata(metadata);
    clearIndeterminateProgress();
  } catch (error) {
    if (generation !== state.generation) return;
    elements.analysisStatus.textContent = "ANALYSIS FAILED";
    elements.compatibilityNotice.textContent = error.message;
    elements.compatibilityNotice.classList.remove("hidden");
    elements.startButton.disabled = true;
    setStatus("Could not analyze video");
    elements.processMessage.textContent = "Check that FFmpeg/FFprobe is installed in your Windows PATH.";
    clearIndeterminateProgress();
    showToast(error.message);
  } finally {
    if (generation === state.generation) {
      setBusy(false);
      if (state.metadata) updateCompatibilityState();
    }
  }
}

async function openFileDialog() {
  if (state.busy) return;
  const fileInfo = await window.nativeHDR.pickVideoFile();
  if (fileInfo) await handleSelectedFileInfo(fileInfo);
}

async function startProcessing() {
  if (state.busy || !isConvertible()) return;
  const generation = ++state.generation;
  const fileInfo = state.fileInfo;
  const metadata = state.metadata;
  const intensity = Number(elements.intensity.value);

  clearOutput();
  setBusy(true);
  setIndeterminateProgress();
  setStatus("Encoding HDR10 on RTX 2080", "active");
  elements.processMessage.textContent = "Converting BT.709 SDR to 10-bit BT.2020 PQ using NVIDIA NVENC...";

  const unsubscribe = window.nativeHDR.onProgress(({ ratio }) => {
    if (generation !== state.generation) return;
    if (ratio !== null && ratio >= 0 && ratio <= 1) {
      clearIndeterminateProgress();
      setProgress(ratio * 100);
    }
  });

  try {
    const result = await window.nativeHDR.convertHDR({
      inputPath: fileInfo.filePath,
      intensity,
      forceColorMetadata: elements.forceProcess.checked,
      durationSec: metadata.durationSec,
    });
    if (generation !== state.generation) return;

    state.outputTempPath = result.outputPath;
    state.outputUrl = result.outputUrl;
    const outputFilename = safeOutputBaseName(fileInfo.name) + "_HDR10.mp4";

    elements.exportPreview.src = state.outputUrl;
    elements.outputName.textContent = outputFilename;
    elements.outputStats.textContent = formatBytes(result.byteLength) + " · " + metadata.display.resolution + " · " + metadata.display.fps;
    elements.downloadButton.href = state.outputUrl;
    elements.downloadButton.download = outputFilename;
    elements.exportCard.classList.remove("hidden");
    elements.hdrPreview.src = state.outputUrl;
    elements.hdrPreview.load();
    elements.compareRange.disabled = false;
    elements.compareDivider.classList.remove("hidden");
    elements.compareNote.textContent = "Drag to compare original and HDR10-compatible video";
    elements.playToggle.innerHTML = '<span aria-hidden="true">▶</span> Play preview';
    clearIndeterminateProgress();
    setProgress(100);
    setStatus("Completed", "success");
    const elapsedText = formatDuration((Date.now() - state.startedAt) / 1000);
    elements.processMessage.textContent =
      "Finished in " + elapsedText + " on NVIDIA NVENC. Encoded as 10-bit HEVC Main 10 with BT.2020/PQ signaling.";
    elements.elapsedTime.textContent = elapsedText;
    elements.playToggle.disabled = false;
    elements.exportCard.scrollIntoView({ behavior: "smooth", block: "nearest" });
  } catch (error) {
    if (generation !== state.generation) return;
    setStatus("Conversion failed");
    elements.processMessage.textContent = error.message;
    showToast(error.message);
  } finally {
    unsubscribe();
    if (generation === state.generation) {
      setBusy(false);
    }
  }
}

async function cancelProcessing() {
  if (!state.busy) return;
  state.generation += 1;
  await window.nativeHDR.cancelHDR();
  setBusy(false);
  clearIndeterminateProgress();
  setProgress(0);
  setStatus("Canceled");
  elements.processMessage.textContent = "GPU encoding was canceled. Start again to retry.";
  elements.elapsedTime.textContent = "00:00";
}

function updateIntensity() {
  const value = Number(elements.intensity.value);
  elements.intensityValue.textContent = String(value);
  elements.intensity.setAttribute("aria-valuetext", value + " percent");
  elements.intensity.style.background = "linear-gradient(90deg, var(--accent) 0%, var(--accent) " + value + "%, #303038 " + value + "%, #303038 100%)";
}

function updateComparison() {
  const split = Number(elements.compareRange.value);
  elements.compareOverlay.style.clipPath = "inset(0 0 0 " + split + "%)";
  elements.compareDivider.style.left = split + "%";
}

async function togglePreviewPlayback() {
  if (elements.originalPreview.paused) {
    try {
      await elements.originalPreview.play();
      if (state.outputUrl) {
        elements.hdrPreview.currentTime = elements.originalPreview.currentTime;
        await elements.hdrPreview.play();
      }
      elements.playToggle.innerHTML = state.outputUrl
        ? '<span aria-hidden="true">Ⅱ</span> Pause preview'
        : '<span aria-hidden="true">Ⅱ</span> Pause video';
    } catch (error) {
      showToast("Preview playback failed: " + error.message);
    }
  } else {
    elements.originalPreview.pause();
    elements.hdrPreview.pause();
    elements.playToggle.innerHTML = state.outputUrl
      ? '<span aria-hidden="true">▶</span> Play preview'
      : '<span aria-hidden="true">▶</span> Play video';
  }
}

elements.forceProcess.disabled = true;
elements.chooseButton.addEventListener("click", (e) => {
  e.stopPropagation();
  openFileDialog();
});
elements.dropzone.addEventListener("click", (event) => {
  if (event.target.closest("button")) return;
  openFileDialog();
});
elements.dropzone.addEventListener("keydown", (event) => {
  if (event.key === "Enter" || event.key === " ") {
    event.preventDefault();
    openFileDialog();
  }
});
elements.removeFile.addEventListener("click", () => {
  if (state.busy) return;
  state.generation += 1;
  clearFileState();
});
elements.startButton.addEventListener("click", startProcessing);
elements.cancelButton.addEventListener("click", cancelProcessing);
elements.forceProcess.addEventListener("change", updateCompatibilityState);
elements.intensity.addEventListener("input", updateIntensity);
elements.compareRange.addEventListener("input", updateComparison);
elements.playToggle.addEventListener("click", togglePreviewPlayback);
elements.originalPreview.addEventListener("timeupdate", () => {
  if (state.syncingPreview || elements.hdrPreview.readyState < 2) return;
  if (Math.abs(elements.hdrPreview.currentTime - elements.originalPreview.currentTime) > 0.12) {
    state.syncingPreview = true;
    elements.hdrPreview.currentTime = elements.originalPreview.currentTime;
    state.syncingPreview = false;
  }
});
elements.originalPreview.addEventListener("ended", () => {
  elements.hdrPreview.pause();
  elements.playToggle.innerHTML = state.outputUrl
    ? '<span aria-hidden="true">▶</span> Play preview'
    : '<span aria-hidden="true">▶</span> Play video';
});
elements.originalPreview.addEventListener("error", () => {
  if (state.fileInfo) showToast("Preview codec unsupported by Chromium, but native FFmpeg can still convert it.");
});
elements.originalPreview.addEventListener("play", () => {
  if (state.outputUrl) elements.hdrPreview.play().catch(() => {});
});
elements.originalPreview.addEventListener("pause", () => elements.hdrPreview.pause());
elements.dropzone.addEventListener("dragover", (event) => {
  event.preventDefault();
  elements.dropzone.classList.add("drag-over");
});
elements.dropzone.addEventListener("dragleave", (event) => {
  if (!elements.dropzone.contains(event.relatedTarget)) elements.dropzone.classList.remove("drag-over");
});
elements.dropzone.addEventListener("drop", (event) => {
  event.preventDefault();
  elements.dropzone.classList.remove("drag-over");
  const [file] = event.dataTransfer.files;
  if (file) {
    const info = window.nativeHDR.getDroppedFileInfo(file);
    handleSelectedFileInfo(info);
  }
});
window.addEventListener("beforeunload", () => {
  clearInterval(state.timer);
  if (state.outputTempPath) window.nativeHDR.deleteTemp(state.outputTempPath);
  window.nativeHDR.cancelHDR();
});

updateIntensity();
updateComparison();
'@; ^
Write-Host 'All 5 files written cleanly!'"
echo Launching HDR Patcher...
call npm.cmd start
